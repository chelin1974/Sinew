import Foundation
import Testing
@testable import SinewKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let monday = CalendarDay("2026-12-07")!.startDate(in: utc).addingTimeInterval(9 * 3600)

private func gym(_ preset: String, in library: ExerciseLibrary) throws -> Gym {
    let items = try #require(library.preset(preset)).equipment
    return Gym(name: preset, equipment: Dictionary(uniqueKeysWithValues: items.map { ($0, .available) }))
}

private func exercises(in plan: SessionPlan) -> [PlannedExercise] {
    guard case .training(let exercises) = plan else { return [] }
    return exercises
}

@Suite("Session builder")
struct SessionBuilderTests {
    let library: ExerciseLibrary
    let builder: SessionBuilder
    let profile = AthleteProfile(age: 35, experience: .intermediate, primaryGoal: .strength)

    init() throws {
        library = try ExerciseLibrary.bundled()
        builder = SessionBuilder(library: library)
    }

    private func plan(
        gym: Gym,
        profile: AthleteProfile? = nil,
        conditions: [HealthCondition] = [],
        adjustment: SessionAdjustment? = nil,
        history: TrainingHistory = TrainingHistory()
    ) -> [PlannedExercise] {
        exercises(in: builder.plan(
            profile: profile ?? self.profile, gym: gym, conditions: conditions,
            adjustment: adjustment, history: history, on: monday, calendar: utc
        ))
    }

    private func pattern(_ planned: PlannedExercise) -> MovementPattern? {
        library.exercise(planned.exerciseID)?.pattern
    }

    @Test func buildsAFullBodySessionWithMainLiftsFirst() throws {
        let session = plan(gym: try gym("commercial-gym", in: library))
        #expect(session.count == 6)
        #expect(session.prefix(3).map(pattern) == [.squat, .horizontalPush, .horizontalPull])
        #expect(session.prefix(3).allSatisfy { $0.role == .main })
        #expect(session.allSatisfy { $0.dose.sets > 0 && $0.dose.restSeconds > 0 })
        #expect(Set(session.map(\.exerciseID)).count == session.count, "no exercise twice")
    }

    @Test func alternatesBetweenTheTwoSessions() throws {
        let commercial = try gym("commercial-gym", in: library)
        var history = TrainingHistory()
        let first = plan(gym: commercial)
        history.record(.init(id: UUID(), day: CalendarDay("2026-12-05")!, duration: 3600, exercises: first.map {
            .init(exerciseID: $0.exerciseID, role: $0.role, dose: $0.dose, sets: [LoggedSet(loadKg: 20, reps: 5)], nextLoadKg: 20)
        }))
        let second = plan(gym: commercial, history: history)
        #expect(second.prefix(3).map(pattern) == [.hinge, .verticalPush, .verticalPull])
    }

    @Test func usesOnlyWhatTheGymHas() throws {
        let home = try gym("bodyweight-only", in: library)
        let session = plan(gym: home)
        #expect(!session.isEmpty)
        #expect(session.allSatisfy { library.exercise($0.exerciseID)?.isBodyweight == true })
    }

    @Test func keepsBeginnersToBeginnerExercises() throws {
        let beginner = AthleteProfile(age: 30, experience: .beginner, primaryGoal: .generalHealth)
        let session = plan(gym: try gym("commercial-gym", in: library), profile: beginner)
        #expect(session.allSatisfy { library.exercise($0.exerciseID)?.difficulty == .beginner })
    }

    @Test func aRestDayHasNoSession() throws {
        let rest = SessionAdjustment(day: CalendarDay(monday, calendar: utc), intensity: .rest, reason: "Tired")
        let result = builder.plan(
            profile: profile, gym: try gym("commercial-gym", in: library), conditions: [],
            adjustment: rest, history: TrainingHistory(), on: monday, calendar: utc
        )
        #expect(result == .restDay)
    }

    @Test func aTimeLimitTrimsAccessoriesFirst() throws {
        let commercial = try gym("commercial-gym", in: library)
        let full = plan(gym: commercial)
        let short = SessionAdjustment(day: CalendarDay(monday, calendar: utc), maxMinutes: 20, reason: "Busy")
        let session = plan(gym: commercial, adjustment: short)
        #expect(SessionBuilder.estimatedMinutes(session) <= 20 || session.allSatisfy { $0.dose.sets == 1 })
        #expect(session.allSatisfy { $0.role == .main })
        #expect(session.count <= full.count)
    }

    @Test func aLighterDayHasFewerSets() throws {
        let commercial = try gym("commercial-gym", in: library)
        let lighter = SessionAdjustment(day: CalendarDay(monday, calendar: utc), intensity: .lighter, reason: "Sore")
        let normalSets = plan(gym: commercial).reduce(0) { $0 + $1.dose.sets }
        let lighterSets = plan(gym: commercial, adjustment: lighter).reduce(0) { $0 + $1.dose.sets }
        #expect(lighterSets < normalSets)
    }

    @Test func leavesOutMovementsThatAggravateAConditionAndAddsRehab() throws {
        let knee = HealthCondition(
            kind: .injury, region: .knee, side: .right, description: "Sore knee", severity: 2,
            aggravatingMovements: [.squat, .lunge], status: .recovering
        )
        let session = plan(gym: try gym("commercial-gym", in: library), conditions: [knee])
        #expect(!session.contains { [.squat, .lunge].contains(pattern($0)) })
        #expect(session.first?.role == .rehab, "rehab comes first")
    }

    @Test func avoidsRegionsLeftOutForToday() throws {
        let noShoulder = SessionAdjustment(day: CalendarDay(monday, calendar: utc), avoidRegions: [.shoulder], reason: "Tweaked it")
        let session = plan(gym: try gym("commercial-gym", in: library), adjustment: noShoulder)
        #expect(!session.isEmpty)
        #expect(session.allSatisfy { library.exercise($0.exerciseID)?.load(on: .shoulder) == nil })
    }

    @Test func keepsTheExerciseDoneLastTime() throws {
        let commercial = try gym("commercial-gym", in: library)
        let goblet = try #require(library.exercise("goblet-squat"))
        let dose = Dose(sets: 3, reps: RepRange(8, 12), effort: RIRTarget(1, 3), restSeconds: 90)
        var history = TrainingHistory()
        for day in ["2026-11-30", "2026-12-02"] {
            history.record(.init(id: UUID(), day: CalendarDay(day)!, duration: 3600, exercises: [
                .init(exerciseID: goblet.id, role: .main, dose: dose, sets: [LoggedSet(loadKg: 20, reps: 10)], nextLoadKg: 22),
            ]))
        }
        let session = plan(gym: commercial, history: history)
        let squat = try #require(session.first { pattern($0) == .squat })
        #expect(squat.exerciseID == goblet.id)
        #expect(squat.dose.loadKg != nil, "loads carry on from last time")
    }

    @Test func offersAlternativesTheGymCanDo() throws {
        let home = try gym("home-dumbbells", in: library)
        let alternatives = builder.alternatives(to: "barbell-back-squat", gym: home, conditions: [], on: monday)
        #expect(!alternatives.isEmpty)
        #expect(alternatives.allSatisfy { home.hasAll($0.equipment, at: monday) })
    }
}

@Suite("Workout session")
struct WorkoutSessionTests {
    let dose = Dose(sets: 3, reps: RepRange(8, 12), effort: RIRTarget(1, 3), restSeconds: 90, loadKg: 40)

    private func session(sets: Int = 3, previous: [LoggedSet] = []) -> WorkoutSession {
        var dose = dose
        dose.sets = sets
        let planned = PlannedExercise(exerciseID: "goblet-squat", role: .main, dose: dose)
        let curl = PlannedExercise(exerciseID: "dumbbell-curl", role: .accessory, dose: Dose(sets: 1, reps: RepRange(10, 15), effort: RIRTarget(1, 3), restSeconds: 60, loadKg: 10))
        return WorkoutSession(
            day: CalendarDay(monday, calendar: utc), gymID: nil, startedAt: monday,
            exercises: [
                WorkoutSession.entry(for: planned, increment: 2, previous: previous),
                WorkoutSession.entry(for: curl, increment: 1, previous: []),
            ]
        )
    }

    @Test func preFillsTheTargetAndLastTimesReps() {
        let fresh = session()
        #expect(fresh.exercises[0].sets.map(\.reps) == [8, 8, 8])
        #expect(fresh.exercises[0].sets.map(\.loadKg) == [40, 40, 40])

        let returning = session(previous: [LoggedSet(loadKg: 40, reps: 11), LoggedSet(loadKg: 40, reps: 6)])
        #expect(returning.exercises[0].sets.map(\.reps) == [11, 8, 8], "never below the range")
    }

    @Test func addsAndRemovesSets() throws {
        var workout = session()
        let squat = workout.exercises[0]
        workout.changeReps(by: 2, for: squat.sets[2].id)
        workout.addSet(to: squat.id)
        #expect(workout.exercises[0].sets.count == 4)
        #expect(workout.exercises[0].sets[3].reps == 10, "copies the last set")
        workout.removeSet(workout.exercises[0].sets[0].id)
        #expect(workout.exercises[0].sets.count == 3)
        #expect(workout.totalSets == 4)
    }

    @Test func clampsRepsAndWeight() {
        var workout = session()
        let set = workout.exercises[0].sets[0].id
        workout.changeReps(by: -50, for: set)
        #expect(workout.exercises[0].sets[0].reps == 0)
        workout.changeLoad(by: 2.5, for: set)
        #expect(workout.exercises[0].sets[0].loadKg == 42.5)
        workout.changeLoad(by: -100, for: set)
        #expect(workout.exercises[0].sets[0].loadKg == nil, "down to bodyweight")
        workout.changeLoad(by: 2, for: set)
        #expect(workout.exercises[0].sets[0].loadKg == 2)
    }

    @Test func completingASetStartsTheExercisesRest() {
        var workout = session()
        let first = workout.exercises[0].sets[0].id
        workout.setReps(10, for: first)
        workout.complete(first, at: monday)
        #expect(workout.exercises[0].sets[0].isCompleted)
        #expect(workout.rest.isRunning)
        #expect(workout.rest.remaining(at: monday.addingTimeInterval(30)) == 60)
        #expect(workout.nextSet?.set.id == workout.exercises[0].sets[1].id)
        #expect(workout.lastCompletedSet?.set.reps == 10)
        #expect(workout.setsCompleted == 1)
    }

    @Test func theLastSetDoesNotStartARest() {
        var workout = session(sets: 1)
        workout.complete(workout.exercises[0].sets[0].id, at: monday)
        #expect(workout.rest.isRunning)
        workout.complete(workout.exercises[1].sets[0].id, at: monday.addingTimeInterval(120))
        #expect(!workout.rest.isRunning)
        #expect(workout.nextSet == nil)
    }

    @Test func missedRepsLowerTheRestOfTheExercisesSets() {
        var workout = session()
        let sets = workout.exercises[0].sets
        workout.setLoad(45, for: sets[2].id)
        workout.setReps(5, for: sets[0].id)
        workout.complete(sets[0].id, at: monday)
        #expect(workout.exercises[0].sets[1].loadKg == 38)
        #expect(workout.exercises[0].sets[2].loadKg == 45, "a weight the user chose is kept")
    }

    @Test func restCanBeChangedAndSkipped() {
        var workout = session()
        workout.complete(workout.exercises[0].sets[0].id, at: monday)
        workout.extendRest(by: 15)
        #expect(workout.rest.remaining(at: monday) == 105)
        workout.skipRest()
        #expect(!workout.rest.isRunning)
    }

    @Test func aCompletedSetCanBeReopened() {
        var workout = session()
        let first = workout.exercises[0].sets[0].id
        workout.complete(first, at: monday)
        workout.reopen(first)
        #expect(workout.setsCompleted == 0)
    }

    @Test func onlyUnstartedExercisesCanBeSwapped() {
        var workout = session()
        let replacement = WorkoutSession.entry(
            for: PlannedExercise(exerciseID: "leg-press", role: .main, dose: dose), increment: 2.5, previous: []
        )
        workout.complete(workout.exercises[0].sets[0].id, at: monday)
        workout.replace(workout.exercises[0].id, with: replacement)
        #expect(workout.exercises[0].exerciseID == "goblet-squat")
        workout.replace(workout.exercises[1].id, with: replacement)
        #expect(workout.exercises[1].exerciseID == "leg-press")
        workout.remove(workout.exercises[1].id)
        #expect(workout.exercises.count == 1)
    }

    @Test func recordsCompletedSetsAndNextLoad() {
        var workout = session()
        for set in workout.exercises[0].sets {
            workout.setReps(12, for: set.id)
            workout.complete(set.id, at: monday)
        }
        workout.finish(at: monday.addingTimeInterval(1800))
        let record = workout.record(at: monday)
        #expect(record.duration == 1800)
        #expect(record.exercises[0].sets.count == 3)
        #expect(record.exercises[0].nextLoadKg == 42, "every set at the top of the range: up one increment")
        #expect(record.exercises[1].sets.isEmpty)

        var history = TrainingHistory()
        history.record(record)
        #expect(history.sessions.first?.exercises.count == 1, "exercises with no sets aren't kept")
        let next = history.exerciseHistory(for: "goblet-squat", on: CalendarDay("2026-12-10")!)
        #expect(next.lastLoadKg == 42)
        #expect(next.daysSinceLastTrained == 3)
        #expect(next.completedSessions == 1)
    }

    @Test func survivesBeingSaved() throws {
        var workout = session()
        workout.complete(workout.exercises[0].sets[0].id, at: monday)
        let again = try JSONDecoder().decode(WorkoutSession.self, from: JSONEncoder().encode(workout))
        #expect(again == workout)
    }
}

@Suite("Watch session snapshot")
struct WatchSessionSnapshotTests {
    @Test func travelsInTheApplicationContext() {
        let snapshot = WatchSessionSnapshot(
            exerciseName: "Goblet squat", setsCompleted: 1, setsTotal: 3,
            next: .init(reps: 10, weight: "40 kg"), last: .init(reps: 8, weight: nil),
            restEndsAt: monday.addingTimeInterval(90), restDuration: 90
        )
        let context: [String: Any] = [WatchSessionSnapshot.contextKey: WatchSessionSnapshot.contextValue(snapshot)]
        #expect(WatchSessionSnapshot.snapshot(in: context) == snapshot)
        #expect(WatchSessionSnapshot.snapshot(in: [WatchSessionSnapshot.contextKey: WatchSessionSnapshot.contextValue(nil)]) == nil)
        #expect(WatchSessionSnapshot.snapshot(in: [:]) == nil)
    }

    @Test func showsSetNumbersAndRest() {
        #expect(WatchSessionSnapshot.SetNumbers(reps: 10, weight: "40 kg").text == "10 reps · 40 kg")
        #expect(WatchSessionSnapshot.SetNumbers(reps: 1, weight: nil).text == "1 rep")
        let snapshot = WatchSessionSnapshot(
            exerciseName: "Row", setsCompleted: 0, setsTotal: 3, next: nil, last: nil,
            restEndsAt: monday.addingTimeInterval(60), restDuration: 120
        )
        #expect(snapshot.restRemaining(at: monday) == 60)
        #expect(snapshot.restProgress(at: monday) == 0.5)
        #expect(snapshot.restRemaining(at: monday.addingTimeInterval(100)) == 0)
    }
}
