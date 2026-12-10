import Foundation
import Testing
@testable import Sinew
import SinewKit

/// Records notifications instead of scheduling them.
private final class RecordingNotifications: NotificationScheduling, @unchecked Sendable {
    var scheduled: [String: (body: String, at: DateComponents)] = [:]
    var permissionRequests = 0

    func requestAuthorization() async -> Bool {
        permissionRequests += 1
        return true
    }

    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool {
        scheduled[identifier] = (body, components)
        return true
    }

    func cancel(identifier: String) {
        scheduled[identifier] = nil
    }
}

/// Counts watch launches instead of opening the watch app.
private final class RecordingWatchLauncher: WatchAppLaunching, @unchecked Sendable {
    var launches = 0

    func launchWatchApp() async -> Bool {
        launches += 1
        return true
    }
}

@Suite("Session player")
@MainActor
struct SessionPlayerTests {
    private let notifications = RecordingNotifications()
    private let watch = RecordingWatchLauncher()

    private func commercialGym() throws -> Gym {
        let library = try ExerciseLibrary.bundled()
        let items = try #require(library.preset("commercial-gym")).equipment
        return Gym(name: "Main gym", equipment: Dictionary(uniqueKeysWithValues: items.map { ($0, .available) }))
    }

    private func model(sessions: SessionStore = SessionStore(directory: nil), withProfile: Bool = true) throws -> AppModel {
        let gym = try commercialGym()
        let model = AppModel.preview(gyms: [gym], notifications: notifications, sessions: sessions, watchLauncher: watch)
        model.selectGym(gym.id)
        if withProfile { model.setAgeAndExperience(age: 40, experience: .intermediate) }
        return model
    }

    /// Completes the current exercise's warm-up sets, so the next set is a working set.
    private func completeWarmUps(_ model: AppModel) async {
        while model.sessions.active?.currentSet?.set.isWarmUp == true {
            await model.completeCurrentSet()
        }
        model.skipRest()
    }

    private func plannedExercises(_ model: AppModel) throws -> [PlannedExercise] {
        guard case .success(.training(let exercises)) = model.todaysPlan() else {
            Issue.record("Expected a training plan")
            return []
        }
        return exercises
    }

    @Test func asksForAgeAndExperienceBeforePlanning() throws {
        let model = try model(withProfile: false)
        #expect(model.todaysPlan() == .failure(.needsProfile))
        model.setAgeAndExperience(age: 40, experience: .intermediate)
        #expect(try plannedExercises(model).count == 6)
    }

    @Test func needsAGym() {
        let model = AppModel.preview(notifications: notifications)
        model.setAgeAndExperience(age: 40, experience: .beginner)
        #expect(model.todaysPlan() == .failure(.needsGym))
    }

    @Test func completingASetStartsRestOnPhoneAndWatch() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        #expect(notifications.permissionRequests == 1)
        let session = try #require(model.sessions.active)
        let first = try #require(session.exercises.first?.sets.first)

        model.sessions.update { $0.changeReps(by: 2, for: first.id) }
        await model.completeCurrentSet()

        let active = try #require(model.sessions.active)
        #expect(active.rest.isRunning)
        let alert = try #require(notifications.scheduled[AppModel.restNotificationID])
        #expect(alert.body.hasPrefix("Next: \(model.exerciseName(active.exercises[0].exerciseID))"))

        let snapshot = try #require(model.watchSnapshot(units: BodyUnits(metric: true)))
        #expect(snapshot.title == "Full body")
        #expect(snapshot.weightUnit == .kg)
        #expect(snapshot.exercises.map(\.name) == active.exercises.map { model.exerciseName($0.exerciseID) })
        #expect(snapshot.exercises[0].setsCompleted == 1)
        #expect(snapshot.exercises[0].sets[0].reps == first.reps + 2)
        #expect(snapshot.currentExerciseID == active.exercises[0].id)
        #expect(snapshot.lastExerciseID == active.exercises[0].id)
        #expect(snapshot.restEndsAt == active.rest.endsAt)
        #expect(snapshot.canUndo)

        model.skipRest()
        #expect(notifications.scheduled[AppModel.restNotificationID] == nil)
        #expect(model.watchSnapshot()?.restEndsAt == nil)
    }

    @Test func finishingKeepsTheSessionAndPlansTheNextOne() async throws {
        let model = try model()
        let plan = try plannedExercises(model)
        await model.startSession(plan)
        let first = try #require(model.sessions.active?.exercises.first)
        for _ in first.sets {
            await model.completeCurrentSet()
        }
        model.finishSession()

        #expect(model.sessions.active == nil)
        #expect(model.watchSnapshot() == nil, "the watch stops showing it")
        #expect(model.sessions.history.completedSessions == 1)
        #expect(model.sessions.trained(on: model.today))
        let next = try plannedExercises(model)
        #expect(next.first?.exerciseID != plan.first?.exerciseID, "the other session comes next")
    }

    @Test func exercisesCanBeSwappedAndAdded() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        let entry = try #require(model.sessions.active?.exercises.first)

        let alternative = try #require(model.alternatives(to: entry).first)
        model.swap(entry.id, for: alternative)
        #expect(model.sessions.active?.exercises.first?.exerciseID == alternative.id)

        let count = model.sessions.active?.exercises.count ?? 0
        let extra = try #require(model.addableExercises().first)
        model.add(extra)
        #expect(model.sessions.active?.exercises.count == count + 1)
        #expect(model.sessions.active?.exercises.last?.exerciseID == extra.id)
    }

    @Test func setsRecordCaloriesFromTheWatch() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        let started = Date().addingTimeInterval(-600)
        model.watchWorkout = WatchWorkoutReport(workoutStartedAt: started, activeEnergyKcal: 25, reportedAt: Date())
        await model.completeCurrentSet()
        model.watchWorkout = WatchWorkoutReport(workoutStartedAt: started, activeEnergyKcal: 40, reportedAt: Date())
        await model.completeCurrentSet()

        let sets = try #require(model.sessions.active?.exercises.first?.sets)
        #expect(sets[0].activeEnergyKcal == 25)
        #expect(sets[1].activeEnergyKcal == 15)

        model.watchWorkout = nil
        await model.completeCurrentSet()
        #expect(model.sessions.active?.exercises.first?.sets[2].activeEnergyKcal == nil, "no watch, no calories")
    }

    @Test func theNextExerciseCanBeChangedAndCompleteUndone() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        let session = try #require(model.sessions.active)
        let other = session.exercises[2]

        await model.doNext(other.id)
        #expect(model.watchSnapshot()?.currentExerciseID == other.id, "the watch follows")
        await model.completeCurrentSet()
        #expect(model.sessions.active?.exercises[2].setsCompleted == 1)
        #expect(notifications.scheduled[AppModel.restNotificationID] != nil)

        await model.undoLastComplete()
        #expect(model.sessions.active?.setsCompleted == 0)
        #expect(model.sessions.active?.currentExercise?.id == other.id)
        #expect(notifications.scheduled[AppModel.restNotificationID] == nil, "no rest after an undone set")
    }

    @Test func theWatchCanRunTheSession() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        let session = try #require(model.sessions.active)
        let other = session.exercises[1]
        let set = try #require(other.sets.first)
        #expect(set.isWarmUp, "a new main lift starts with a light warm-up")

        await model.apply(WatchSessionCommand(sequence: 1, action: .doNext(exercise: other.id)))
        await model.apply(WatchSessionCommand(sequence: 2, action: .setReps(set: set.id, reps: 7)))
        await model.apply(WatchSessionCommand(sequence: 3, action: .setLoad(set: set.id, kg: 30)))
        #expect(model.watchSnapshot()?.acknowledged == 3, "the watch knows its changes are in")
        #expect(model.sessions.active?.currentExercise?.id == other.id)

        let report = WatchWorkoutReport(workoutStartedAt: Date().addingTimeInterval(-60), activeEnergyKcal: 9, heartRate: 118, reportedAt: Date())
        let complete = WatchSessionCommand(sequence: 4, action: .complete(exercise: other.id, set: set.id, workout: report))
        await model.apply(complete)
        await model.apply(complete)
        let recorded = try #require(model.sessions.active?.exercises[1])
        #expect(recorded.setsCompleted == 1, "a repeated Complete records one set")
        #expect(recorded.sets[0].reps == 7)
        #expect(recorded.sets[0].loadKg == 30)
        #expect(recorded.sets[0].activeEnergyKcal == 9, "calories from the moment of the tap")
        #expect(model.sessions.active?.rest.isRunning == true)

        await model.apply(WatchSessionCommand(sequence: 5, action: .extendRest(seconds: 15)))
        #expect(model.sessions.active?.rest.duration == TimeInterval(min(WarmUp.restSeconds, other.dose.restSeconds) + 15),
                "a warm-up's short rest, plus 15 seconds")
        await model.apply(WatchSessionCommand(sequence: 6, action: .skipRest))
        #expect(model.sessions.active?.rest.isRunning == false)
        await model.apply(WatchSessionCommand(sequence: 7, action: .undo))
        #expect(model.sessions.active?.setsCompleted == 0)

        await model.apply(WatchSessionCommand(sequence: 8, action: .finish))
        #expect(model.sessions.active == nil)
    }

    @Test func theWatchLogsRepsInReserve() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        await completeWarmUps(model)
        let first = try #require(model.sessions.active?.currentSet)
        #expect(!first.set.isWarmUp)

        await model.apply(WatchSessionCommand(sequence: 1, action: .complete(exercise: first.exercise.id, set: first.set.id, workout: nil)))
        await model.apply(WatchSessionCommand(sequence: 2, action: .setRIR(set: first.set.id, rir: 2)))
        let recorded = try #require(model.sessions.active?.exercises.first { $0.id == first.exercise.id })
        #expect(recorded.sets.first { $0.id == first.set.id }?.rir == 2)
        #expect(model.watchSnapshot()?.lastCompletedSet?.rir == 2, "the watch sees it")
        #expect(model.watchSnapshot()?.exercises.first?.effort == first.exercise.dose.effort)
    }

    @Test func aWatchChangeThatArrivesTwiceIsAppliedOnce() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        let set = try #require(model.sessions.active?.currentSet?.set)
        let more = WatchSessionCommand(sequence: 1, action: .setReps(set: set.id, reps: set.reps + 1))
        await model.apply(more)
        await model.apply(WatchSessionCommand(sequence: 2, action: .setReps(set: set.id, reps: set.reps + 3)))
        // The first one again, queued after it seemed not to get through.
        await model.apply(more)
        #expect(model.sessions.active?.currentSet?.set.reps == set.reps + 3)
    }

    @Test func theWatchFaceShowsTodaysPlan() async throws {
        let model = try model()
        let planned = model.watchDayPlan()
        #expect(planned.status == .planned)
        #expect(planned.exerciseCount == 6)
        #expect(planned.title != nil)

        await model.startSession(try plannedExercises(model))
        #expect(model.watchDayPlan().status == .inProgress)

        // Warm-ups alone aren't kept, so do a working set too.
        await completeWarmUps(model)
        let first = try #require(model.sessions.active?.currentSet)
        await model.apply(WatchSessionCommand(sequence: 1, action: .complete(exercise: first.exercise.id, set: first.set.id, workout: nil)))
        model.finishSession()
        #expect(model.watchDayPlan().status == .done)
    }

    @Test func startingASessionOpensTheWatchApp() async throws {
        let model = try model()
        await model.startSession(try plannedExercises(model))
        #expect(watch.launches == 1)
        #expect(notifications.permissionRequests == 1)
    }

    @Test func everyChangeToTheSessionReachesTheWatch() async throws {
        let sessions = SessionStore(directory: nil)
        let model = try model(sessions: sessions)
        var sent: [WatchSessionSnapshot?] = []
        sessions.onChange = { sent.append(model.watchSnapshot()) }

        await model.startSession(try plannedExercises(model))
        #expect(sent.last??.exercises.count == 6, "the session's exercises go to the watch")

        let entry = try #require(sessions.active?.exercises.first)
        let alternative = try #require(model.alternatives(to: entry).first)
        model.swap(entry.id, for: alternative)
        #expect(sent.last??.exercises.first?.name == alternative.name, "a swapped exercise")

        let extra = try #require(model.addableExercises().first)
        model.add(extra)
        #expect(sent.last??.exercises.last?.name == extra.name, "an added exercise")

        let last = try #require(sessions.active?.exercises.last)
        sessions.update { $0.remove(last.id) }
        #expect(sent.last??.exercises.count == 6, "a removed exercise")

        let first = try #require(sessions.active?.exercises.first)
        sessions.update { $0.addSet(to: first.id) }
        #expect(sent.last??.exercises.first?.sets.count == first.sets.count + 1, "an added set")

        model.discardSession()
        #expect(sent.last == .some(nil), "the session ends on the watch too")
    }

    @Test func aSessionInProgressSurvivesRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = SessionStore(directory: directory)
        let entry = WorkoutSession.entry(
            for: PlannedExercise(exerciseID: "goblet-squat", role: .main,
                                 dose: Dose(sets: 2, reps: RepRange(8, 12), effort: RIRTarget(1, 3), restSeconds: 90, loadKg: 20)),
            increment: 2, previous: []
        )
        store.start(WorkoutSession(day: CalendarDay(Date()), gymID: nil, startedAt: Date(), exercises: [entry]))
        store.update { $0.completeCurrentSet(at: Date()) }

        let reopened = SessionStore(directory: directory)
        #expect(reopened.active?.setsCompleted == 1)

        reopened.finish(at: Date())
        let again = SessionStore(directory: directory)
        #expect(again.active == nil)
        #expect(again.history.completedSessions == 1)
    }
}
