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

    /// Today's plan, or why there isn't one yet.
    func todaysPlan(now: Date = Date()) -> Result<SessionPlan, SessionBlocker> {
        guard let builder else { return .failure(.libraryUnavailable) }
        guard let athlete = profileStore.profile.athleteProfile else { return .failure(.needsProfile) }
        guard let gym = selectedGym else { return .failure(.needsGym) }
        return .success(builder.plan(
            profile: athlete,
            gym: gym,
            conditions: profileStore.conditions,
            adjustment: profileStore.adjustment(on: CalendarDay(now, calendar: calendar)),
            history: sessions.history,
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
        // Asked once, so the rest alert can reach a locked phone and the watch.
        _ = await notifications.requestAuthorization()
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
        sessions.finish(at: now)
        notifications.cancel(identifier: Self.restNotificationID)
    }

    func discardSession() {
        sessions.discard()
        notifications.cancel(identifier: Self.restNotificationID)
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

    /// What the watch shows: the current exercise, its sets done, the next set and the rest, and
    /// the other exercises left, to pick on the watch when the current machine is taken.
    func watchSnapshot(units: BodyUnits = .current) -> WatchSessionSnapshot? {
        guard let session = sessions.active,
              let exercise = session.currentExercise ?? session.lastCompletedSet?.exercise
        else { return nil }
        func numbers(_ set: WorkoutSession.SetEntry) -> WatchSessionSnapshot.SetNumbers {
            .init(reps: set.reps, weight: set.loadKg.map(units.weightText))
        }
        let next = exercise.sets.first { !$0.isCompleted }
        let last = session.lastCompletedSet.map(\.set)
        return WatchSessionSnapshot(
            exerciseName: exerciseName(exercise.exerciseID),
            setsCompleted: exercise.setsCompleted,
            setsTotal: exercise.sets.count,
            next: next.map(numbers),
            last: last.map(numbers),
            restEndsAt: session.rest.endsAt,
            restDuration: session.rest.duration,
            choices: session.otherUnfinishedExercises.map { other in
                .init(
                    id: other.id,
                    name: exerciseName(other.exerciseID),
                    setsLeft: other.sets.count - other.setsCompleted,
                    next: other.sets.first { !$0.isCompleted }.map(numbers)
                )
            }
        )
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
        return PlannedExercise(exerciseID: exercise.id, role: role, dose: dose)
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
