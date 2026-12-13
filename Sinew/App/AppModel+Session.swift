import Foundation
import SinewKit

/// Today's session: planning it, running it, and telling the watch where the user is.
/// See docs/SPEC.md sections 3.5, 3.6 and 3.10.
extension AppModel {
    /// What's missing before Sinew can plan a session.
    enum SessionBlocker: Error, Equatable {
        /// Age and training experience aren't known yet.
        case needsProfile
        case needsGym
        case libraryUnavailable
    }

    /// The identifier of the "rest is over" notification, which iOS also shows on the watch.
    static let restNotificationID = "rest-over"

    private var builder: SessionBuilder? {
        library.map { SessionBuilder(library: $0) }
    }

    /// What Sinew suggests training today, and for how long, from the training history, how
    /// recovered each muscle group is, workouts from other apps and Apple Health's readiness.
    /// Nil until Sinew knows enough to plan.
    func sessionRecommendation(now: Date = Date()) -> SessionRecommendation? {
        guard let library, let athlete = profileStore.profile.athleteProfile else { return nil }
        return SessionRecommender(library: library).recommend(
            profile: athlete,
            history: sessions.history,
            externalWorkouts: health.recentWorkouts,
            healthSuggestsEasier: health.suggestsEasierSession,
            adjustment: profileStore.adjustment(on: CalendarDay(now, calendar: calendar)),
            now: now,
            calendar: calendar
        )
    }

    /// Today's plan for a focus and length, or why there isn't one yet. Without a focus, the
    /// recommended one; without minutes, the standard dose with no time limit (other than the coach's).
    func todaysPlan(focus: SessionFocus? = nil, minutes: Int? = nil, now: Date = Date()) -> Result<SessionPlan, SessionBlocker> {
        guard let builder else { return .failure(.libraryUnavailable) }
        guard let athlete = profileStore.profile.athleteProfile else { return .failure(.needsProfile) }
        guard let gym = selectedGym else { return .failure(.needsGym) }
        let recommendation = sessionRecommendation(now: now)
        return .success(builder.plan(
            profile: athlete,
            gym: gym,
            conditions: profileStore.conditions,
            adjustment: profileStore.adjustment(on: CalendarDay(now, calendar: calendar)),
            history: sessions.history,
            focus: focus ?? recommendation?.focus ?? .fullBody,
            minutes: minutes,
            readiness: recommendation?.readiness,
            on: now,
            calendar: calendar
        ))
    }

    func setAgeAndExperience(age: Int, experience: ExperienceLevel) {
        var profile = profileStore.profile
        profile.age = age
        profile.experience = experience
        profileStore.update(profile: profile, conditions: profileStore.conditions, sessionAdjustment: profileStore.sessionAdjustment)
    }

    // MARK: Running a session

    func startSession(_ plan: [PlannedExercise], now: Date = Date()) async {
        beginSession(plan, now: now)
        await sessionStarted()
    }

    /// What follows starting a session, which the player doesn't wait for: Sinew opens on the
    /// watch and starts tracking the workout, and notifications are allowed, asked once, so the
    /// rest alert can reach a locked phone and the watch.
    func sessionStarted() async {
        async let launched = watchLauncher.launchWatchApp()
        _ = await notifications.requestAuthorization()
        _ = await launched
    }

    func beginSession(_ plan: [PlannedExercise], now: Date = Date()) {
        sessions.start(WorkoutSession(
            day: CalendarDay(now, calendar: calendar),
            gymID: selectedGymID,
            startedAt: now,
            exercises: plan.map(entry(for:))
        ))
    }

    /// Records the current set with the reps and weight the user entered, and the watch's
    /// calories if it's tracking the workout, then starts the rest countdown. The set is final.
    func completeCurrentSet(now: Date = Date()) async {
        let report = watchWorkout
        sessions.update { $0.completeCurrentSet(at: now, watch: report) }
        await scheduleRestAlert()
    }

    /// Completes the next set of a particular exercise, which becomes the one being done.
    func completeNextSet(of entryID: WorkoutSession.ExerciseEntry.ID, now: Date = Date()) async {
        sessions.update { $0.select(entryID) }
        guard sessions.active?.currentSet?.exercise.id == entryID else { return }
        await completeCurrentSet(now: now)
    }

    /// Undoes the last Complete, for a mis-tap.
    func undoLastComplete() async {
        sessions.update { $0.undoLastComplete() }
        await scheduleRestAlert()
    }

    /// Makes another exercise the next one, for example when a machine is taken.
    func doNext(_ entryID: WorkoutSession.ExerciseEntry.ID) async {
        sessions.update { $0.select(entryID) }
        await scheduleRestAlert()
    }

    func extendRest(by seconds: TimeInterval) async {
        sessions.update { $0.extendRest(by: seconds) }
        await scheduleRestAlert()
    }

    func skipRest() {
        sessions.update { $0.skipRest() }
        notifications.cancel(identifier: Self.restNotificationID)
    }

    func finishSession(now: Date = Date()) {
        let record = sessions.finish(at: now)
        workoutEnded(strength: record, cardio: nil, now: now)
        notifications.cancel(identifier: Self.restNotificationID)
        watchDoneExercising = false
    }

    func discardSession() {
        sessions.discard()
        notifications.cancel(identifier: Self.restNotificationID)
        watchDoneExercising = false
    }

    /// The identifier of the "Done on your watch" notification.
    static let watchDoneNotificationID = "watch-done"

    /// Done exercising on the watch: the phone, which ends every session, asks what's next.
    /// A notification reaches the phone in the user's pocket.
    private func watchSaysDone(now: Date = Date()) async {
        guard sessions.active != nil || sessions.activeCardio != nil else { return }
        watchDoneExercising = true
        notifications.cancel(identifier: Self.restNotificationID)
        let body = sessions.active != nil && !cardioMachines().isEmpty
            ? "Finish on your iPhone, or add a cardio finisher."
            : "Finish on your iPhone and say how it felt."
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now.addingTimeInterval(1))
        _ = await notifications.schedule(identifier: Self.watchDoneNotificationID, title: "Done on your watch", body: body, at: components)
    }

    // MARK: Changing exercises

    /// Exercises that could replace `entry` today.
    func alternatives(to entry: WorkoutSession.ExerciseEntry, now: Date = Date()) -> [Exercise] {
        guard let builder, let gym = currentGym else { return [] }
        return builder.alternatives(to: entry.exerciseID, gym: gym, conditions: profileStore.conditions, on: now)
    }

    /// Exercises the user could add: what the gym can do that isn't in the session already.
    func addableExercises(now: Date = Date()) -> [Exercise] {
        guard let library, let gym = currentGym else { return [] }
        let inSession = Set(sessions.active?.exercises.map(\.exerciseID) ?? [])
        return library.available(at: gym, on: now)
            .filter { !inSession.contains($0.id) && $0.pattern != .rehab }
            .sorted { $0.name < $1.name }
    }

    func swap(_ entryID: WorkoutSession.ExerciseEntry.ID, for exercise: Exercise, now: Date = Date()) {
        guard let current = sessions.active?.exercises.first(where: { $0.id == entryID }),
              let planned = planned(exercise, role: current.role, now: now)
        else { return }
        let replacement = entry(for: planned)
        sessions.update { $0.replace(entryID, with: replacement) }
    }

    func add(_ exercise: Exercise, now: Date = Date()) {
        let role: ExerciseRole = exercise.mechanics == .compound ? .main : .accessory
        guard let planned = planned(exercise, role: role, now: now) else { return }
        let added = entry(for: planned)
        sessions.update { $0.add(added) }
    }

    // MARK: Showing it

    func exerciseName(_ id: ExerciseID) -> String {
        library?.exercise(id)?.name ?? id.rawValue
    }

    /// "Dumbbells, flat bench", or "Bodyweight".
    func equipmentText(_ id: ExerciseID) -> String {
        guard let exercise = library?.exercise(id) else { return "" }
        if exercise.isBodyweight { return "Bodyweight" }
        let names = exercise.equipment.enumerated().map { index, id in
            let name = equipmentName(id) ?? id.rawValue
            return index == 0 ? name.capitalizingFirstLetter : name.lowercasingFirstLetter
        }
        return names.joined(separator: ", ")
    }

    /// The heart rate the watch reported last, while it's tracking the workout.
    var watchHeartRate: Double? {
        guard let watchWorkout, watchWorkout.isCurrent(at: Date()) else { return nil }
        return watchWorkout.heartRate
    }

    /// What the session trains, for example "Full body" or "Push".
    func sessionTitle(_ session: WorkoutSession) -> String {
        SessionBuilder.focus(of: session.exercises.compactMap { library?.exercise($0.exerciseID)?.pattern })
    }

    /// What the watch shows and changes: every exercise with its sets, the rest, and which of
    /// the watch's changes are in.
    func watchSnapshot(units: BodyUnits = .current) -> WatchSessionSnapshot? {
        guard let session = sessions.active else { return nil }
        return WatchSessionSnapshot(
            title: sessionTitle(session),
            exercises: session.exercises.map { entry in
                .init(
                    id: entry.id,
                    name: exerciseName(entry.exerciseID),
                    increment: entry.increment,
                    restSeconds: entry.dose.restSeconds,
                    effort: entry.dose.effort,
                    sets: entry.sets.map {
                        .init(id: $0.id, reps: $0.reps, loadKg: $0.loadKg, isCompleted: $0.isCompleted, rir: $0.rir, isWarmUp: $0.isWarmUp)
                    },
                    cue: library?.exercise(entry.exerciseID)?.cues.first,
                    muscles: library?.exercise(entry.exerciseID)?.primaryMuscles
                )
            },
            currentExerciseID: session.currentExercise?.id,
            lastExerciseID: session.lastCompletedSet?.exercise.id,
            restEndsAt: session.rest.endsAt,
            restDuration: session.rest.duration,
            canUndo: session.canUndo,
            weightUnit: units.metric ? .kg : .lb,
            acknowledged: watchAcknowledged
        )
    }

    /// Today's session for the watch face: planned, under way, done or a rest day.
    func watchDayPlan(now: Date = Date()) -> WatchDayPlan {
        let day = CalendarDay(now, calendar: calendar)
        if sessions.active == nil, let cardio = sessions.activeCardio {
            return WatchDayPlan(day: day, status: .inProgress, title: cardio.plan.machine.displayName, exerciseCount: 1)
        }
        if let session = sessions.active {
            return WatchDayPlan(day: day, status: .inProgress, title: sessionTitle(session), exerciseCount: session.exercises.count)
        }
        if let done = sessions.history.sessions.last(where: { $0.day == day }) {
            let title = SessionBuilder.focus(of: done.exercises.compactMap { library?.exercise($0.exerciseID)?.pattern })
            return WatchDayPlan(day: day, status: .done, title: title, exerciseCount: done.exercises.count)
        }
        switch todaysPlan(now: now) {
        case .success(.training(let plan)):
            let title = SessionBuilder.focus(of: plan.compactMap { library?.exercise($0.exerciseID)?.pattern })
            return WatchDayPlan(day: day, status: .planned, title: title, exerciseCount: plan.count)
        case .success(.restDay):
            return WatchDayPlan(day: day, status: .restDay)
        case .failure:
            return WatchDayPlan(day: day, status: .notReady)
        }
    }

    /// The user's age, for heart-rate zones on the watch.
    var watchAge: Int? {
        profileStore.profile.age
    }

    /// Applies a change the user made on the watch, as if made here. A command that arrives
    /// twice (sent, then queued again when the watch didn't hear back) is applied once.
    func apply(_ command: WatchSessionCommand, now: Date = Date()) async {
        guard watchApplied.insert(command.sequence).inserted else { return }
        switch command.action {
        case .doNext(let entryID):
            await doNext(entryID)
        case .setReps(let setID, let reps):
            sessions.update { $0.setReps(reps, for: setID) }
        case .setLoad(let setID, let kg):
            sessions.update { $0.setLoad(kg, for: setID) }
        case .setRIR(let setID, let rir):
            sessions.update { $0.setRIR(rir, for: setID) }
        case .complete(let entryID, let setID, let workout):
            // Only the set the watch showed as next, so a repeated tap records one set.
            sessions.update { $0.select(entryID) }
            guard sessions.active?.currentSet?.set.id == setID else { break }
            if let workout { receiveWatchReport(workout, now: now) }
            await completeCurrentSet(now: now)
        case .extendRest(let seconds):
            await extendRest(by: seconds)
        case .skipRest:
            skipRest()
        case .undo:
            await undoLastComplete()
        case .finish:
            finishSession(now: now)
        case .doneExercising:
            await watchSaysDone()
        case .cardioPause:
            pauseCardio(now: now)
        case .cardioResume:
            resumeCardio(now: now)
        case .cardioSkip:
            skipCardioSegment(now: now)
        case .cardioStep(let steps):
            stepCardio(by: steps, now: now)
        }
        watchAcknowledged = max(watchAcknowledged, command.sequence)
    }

    // MARK: Helpers

    private var currentGym: Gym? {
        let id = sessions.active?.gymID ?? selectedGymID
        return id.flatMap(gymStore.gym)
    }

    private func entry(for planned: PlannedExercise) -> WorkoutSession.ExerciseEntry {
        let increment = library?.exercise(planned.exerciseID).map { LoadIncrements.standard.increment(for: $0) } ?? 0
        return WorkoutSession.entry(for: planned, increment: increment, previous: sessions.history.previousSets(of: planned.exerciseID))
    }

    private func planned(_ exercise: Exercise, role: ExerciseRole, now: Date) -> PlannedExercise? {
        guard let builder, let athlete = profileStore.profile.athleteProfile,
              let dose = builder.dose(for: exercise, role: role, profile: athlete, conditions: profileStore.conditions,
                                      history: sessions.history, on: now, calendar: calendar)
        else { return nil }
        let planned = PlannedExercise(exerciseID: exercise.id, role: role, dose: dose)
        return builder.addingWarmUps(to: [planned]).first ?? planned
    }

    /// Schedules the "rest is over" alert for a locked phone (and the watch), or cancels it.
    private func scheduleRestAlert(units: BodyUnits = .current) async {
        guard let session = sessions.active, let endsAt = session.rest.endsAt, let next = session.currentSet else {
            notifications.cancel(identifier: Self.restNotificationID)
            return
        }
        var body = "Next: \(exerciseName(next.exercise.exerciseID)), \(next.set.reps) reps"
        if let load = next.set.loadKg { body += " at \(units.weightText(load))" }
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: endsAt)
        _ = await notifications.schedule(identifier: Self.restNotificationID, title: "Rest over", body: body, at: components)
    }
}

#if DEBUG
extension AppModel {
    /// Previews: a commercial gym, a profile, and optionally a session in progress, resting
    /// after its first set.
    static func previewWithSession(started: Bool = true) -> AppModel {
        let library = try? ExerciseLibrary.bundled()
        let items = library?.preset("commercial-gym")?.equipment ?? []
        let gym = Gym(name: "Main gym", equipment: Dictionary(uniqueKeysWithValues: items.map { ($0, .available) }))
        let model = AppModel.preview(gyms: [gym])
        model.selectGym(gym.id)
        model.setAgeAndExperience(age: 42, experience: .intermediate)
        if started, case .success(.training(let plan)) = model.todaysPlan() {
            model.beginSession(plan)
            if let first = model.sessions.active?.exercises.first?.sets.first {
                let report = WatchWorkoutReport(workoutStartedAt: Date().addingTimeInterval(-300), activeEnergyKcal: 14, reportedAt: Date())
                model.sessions.update {
                    $0.changeReps(by: 2, for: first.id)
                    $0.setLoad(60, for: first.id)
                    $0.completeCurrentSet(at: Date(), watch: report)
                }
            }
        }
        return model
    }
}
#endif

private extension String {
    var capitalizingFirstLetter: String { prefix(1).uppercased() + dropFirst() }
    var lowercasingFirstLetter: String { prefix(1).lowercased() + dropFirst() }
}
