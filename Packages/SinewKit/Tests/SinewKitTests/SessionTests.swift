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
    let workoutStart = monday.addingTimeInterval(-600)

    private func session(sets: Int = 3, previous: [LoggedSet] = []) -> WorkoutSession {
        var dose = dose
        dose.sets = sets
        let squat = PlannedExercise(exerciseID: "goblet-squat", role: .main, dose: dose)
        let row = PlannedExercise(exerciseID: "dumbbell-row", role: .main, dose: Dose(sets: 2, reps: RepRange(8, 12), effort: RIRTarget(1, 3), restSeconds: 60, loadKg: 20))
        let curl = PlannedExercise(exerciseID: "dumbbell-curl", role: .accessory, dose: Dose(sets: 1, reps: RepRange(10, 15), effort: RIRTarget(1, 3), restSeconds: 60, loadKg: 10))
        return WorkoutSession(
            day: CalendarDay(monday, calendar: utc), gymID: nil, startedAt: monday,
            exercises: [
                WorkoutSession.entry(for: squat, increment: 2, previous: previous),
                WorkoutSession.entry(for: row, increment: 2, previous: []),
                WorkoutSession.entry(for: curl, increment: 1, previous: []),
            ]
        )
    }

    private func report(_ kcal: Double, at date: Date = monday) -> WatchWorkoutReport {
        WatchWorkoutReport(workoutStartedAt: workoutStart, activeEnergyKcal: kcal, reportedAt: date)
    }

    @Test func preFillsTheTargetAndLastTimesReps() {
        let fresh = session()
        #expect(fresh.exercises[0].sets.map(\.reps) == [8, 8, 8])
        #expect(fresh.exercises[0].sets.map(\.loadKg) == [40, 40, 40])

        let returning = session(previous: [LoggedSet(loadKg: 40, reps: 11), LoggedSet(loadKg: 40, reps: 6)])
        #expect(returning.exercises[0].sets.map(\.reps) == [11, 8, 8], "never below the range")
    }

    @Test func completeRecordsTheCurrentSetAndStartsRest() throws {
        var workout = session()
        let first = try #require(workout.currentSet?.set)
        workout.setReps(10, for: first.id)
        workout.completeCurrentSet(at: monday)

        #expect(workout.exercises[0].sets[0].isCompleted)
        #expect(workout.exercises[0].sets[0].reps == 10)
        #expect(workout.rest.remaining(at: monday.addingTimeInterval(30)) == 60)
        #expect(workout.currentSet?.set.id == workout.exercises[0].sets[1].id)
        #expect(workout.lastCompletedSet?.set.reps == 10)
        #expect(workout.setsCompleted == 1)
    }

    @Test func completedSetsAreFinal() throws {
        var workout = session()
        let first = try #require(workout.currentSet?.set)
        workout.completeCurrentSet(at: monday)

        workout.setReps(12, for: first.id)
        workout.changeLoad(by: 5, for: first.id)
        workout.removeSet(first.id)
        workout.remove(workout.exercises[0].id)
        #expect(workout.exercises[0].sets[0].reps == first.reps)
        #expect(workout.exercises[0].sets[0].loadKg == first.loadKg)
        #expect(workout.exercises[0].sets.count == 3)
        #expect(workout.exercises.count == 3)
    }

    @Test func onlyTheLastCompleteCanBeUndone() throws {
        var workout = session()
        workout.completeCurrentSet(at: monday, watch: report(20))
        let second = try #require(workout.currentSet?.set)
        workout.setReps(5, for: second.id)
        workout.completeCurrentSet(at: monday.addingTimeInterval(120), watch: report(35, at: monday.addingTimeInterval(120)))
        #expect(workout.exercises[0].sets[2].loadKg == 38, "missed reps lowered the last set")

        workout.undoLastComplete()
        #expect(!workout.exercises[0].sets[1].isCompleted)
        #expect(workout.exercises[0].sets[1].activeEnergyKcal == nil)
        #expect(workout.exercises[0].sets[2].loadKg == 40, "the weight it lowered is put back")
        #expect(workout.currentSet?.set.id == second.id)
        #expect(workout.rest.remaining(at: monday.addingTimeInterval(30)) == 60, "the rest from the first set is back")
        #expect(!workout.canUndo)

        workout.undoLastComplete()
        #expect(workout.exercises[0].sets[0].isCompleted, "earlier sets can't be undone")

        // Calories carry on from the first set's mark.
        workout.completeCurrentSet(at: monday.addingTimeInterval(150), watch: report(40, at: monday.addingTimeInterval(150)))
        #expect(workout.exercises[0].sets[1].activeEnergyKcal == 20)
    }

    @Test func recordsCaloriesFromTheWatch() {
        var workout = session()
        workout.completeCurrentSet(at: monday, watch: report(18))
        workout.completeCurrentSet(at: monday.addingTimeInterval(150), watch: report(30.5, at: monday.addingTimeInterval(150)))
        #expect(workout.exercises[0].sets[0].activeEnergyKcal == 18, "from the start of the watch workout")
        #expect(workout.exercises[0].sets[1].activeEnergyKcal == 12.5)
        #expect(workout.activeEnergyKcal == 30.5)

        // An old report means the watch stopped tracking: no calories.
        workout.completeCurrentSet(at: monday.addingTimeInterval(600), watch: report(40, at: monday.addingTimeInterval(150)))
        #expect(workout.exercises[0].sets[2].activeEnergyKcal == nil)

        let record = workout.record(at: monday)
        #expect(record.exercises[0].sets.map(\.activeEnergyKcal) == [18, 12.5, nil])
    }

    @Test func theUserCanDoAnotherExerciseAndComeBack() throws {
        var workout = session()
        workout.completeCurrentSet(at: monday)
        let squat = workout.exercises[0]
        let row = workout.exercises[1]

        // The rack is taken: do the rows first.
        #expect(workout.otherUnfinishedExercises.map(\.id) == [row.id, workout.exercises[2].id])
        workout.select(row.id)
        #expect(workout.currentExercise?.id == row.id)
        workout.completeCurrentSet(at: monday.addingTimeInterval(100))
        #expect(workout.rest.remaining(at: monday.addingTimeInterval(100)) == 60, "the row's rest")
        workout.completeCurrentSet(at: monday.addingTimeInterval(200))
        #expect(workout.exercises[1].isFinished)

        // Back to the squat, where the user left off.
        #expect(workout.currentExercise?.id == squat.id)
        #expect(workout.currentSet?.set.id == squat.sets[1].id)
    }

    @Test func finishedExercisesCantBeSelected() {
        var workout = session(sets: 1)
        workout.completeCurrentSet(at: monday)
        workout.select(workout.exercises[0].id)
        #expect(workout.currentExercise?.id == workout.exercises[1].id)
    }

    @Test func theLastSetDoesNotStartARest() {
        var workout = session(sets: 1)
        for minute in 0..<4 {
            workout.completeCurrentSet(at: monday.addingTimeInterval(Double(minute) * 60))
        }
        #expect(workout.currentSet == nil)
        #expect(workout.currentExercise == nil)
        #expect(!workout.rest.isRunning)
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
    }

    @Test func aWeightCarriesToTheLaterSetsThatHadTheSame() {
        var workout = session()
        let sets = workout.exercises[0].sets
        workout.setLoad(45, for: sets[2].id)
        workout.setLoad(42.5, for: sets[0].id)
        #expect(workout.exercises[0].sets.map(\.loadKg) == [42.5, 42.5, 45], "a different later weight is kept")

        var fresh = WorkoutSession(day: CalendarDay(monday, calendar: utc), gymID: nil, startedAt: monday, exercises: [
            WorkoutSession.entry(for: PlannedExercise(exerciseID: "barbell-back-squat", role: .main,
                                                      dose: Dose(sets: 3, reps: RepRange(6, 12), effort: RIRTarget(3, 4), restSeconds: 120)),
                                 increment: 2.5, previous: []),
        ])
        fresh.setLoad(60, for: fresh.exercises[0].sets[0].id)
        #expect(fresh.exercises[0].sets.map(\.loadKg) == [60, 60, 60], "a new exercise's weight is entered once")
    }

    @Test func missedRepsLowerTheRestOfTheExercisesSets() {
        var workout = session()
        let sets = workout.exercises[0].sets
        workout.setLoad(45, for: sets[2].id)
        workout.setReps(5, for: sets[0].id)
        workout.completeCurrentSet(at: monday)
        #expect(workout.exercises[0].sets[1].loadKg == 38)
        #expect(workout.exercises[0].sets[2].loadKg == 45, "a weight the user chose is kept")
    }

    @Test func repsInReserveCorrectTheNextSetsWeight() throws {
        var workout = session()
        let sets = workout.exercises[0].sets
        workout.completeCurrentSet(at: monday)
        #expect(workout.exercises[0].sets.map(\.loadKg) == [40, 40, 40], "8 reps is in range")

        workout.setRIR(5, for: sets[0].id)
        #expect(workout.exercises[0].sets[0].rir == 5)
        #expect(workout.exercises[0].sets.map(\.loadKg) == [40, 42, 42], "much too easy: up one increment")

        workout.setRIR(2, for: sets[0].id)
        #expect(workout.exercises[0].sets.map(\.loadKg) == [40, 40, 40], "on target: the change is put back")

        workout.setRIR(5, for: sets[0].id)
        workout.setLoad(50, for: sets[2].id)
        workout.setRIR(2, for: sets[0].id)
        #expect(workout.exercises[0].sets.map(\.loadKg) == [40, 40, 50], "a weight the user chose is kept")

        workout.setRIR(99, for: sets[0].id)
        #expect(workout.exercises[0].sets[0].rir == WorkoutSession.rirRange.upperBound)
    }

    @Test func repsInReserveCanBeGivenUntilTheNextComplete() throws {
        var workout = session()
        let sets = workout.exercises[0].sets
        workout.setRIR(3, for: sets[1].id)
        #expect(workout.exercises[0].sets[1].rir == 3, "a set not done yet can have it")

        workout.completeCurrentSet(at: monday)
        workout.setRIR(2, for: sets[0].id)
        #expect(workout.canSetRIR(for: sets[0].id))
        workout.completeCurrentSet(at: monday.addingTimeInterval(120))
        #expect(!workout.canSetRIR(for: sets[0].id))
        workout.setRIR(4, for: sets[0].id)
        #expect(workout.exercises[0].sets[0].rir == 2, "earlier sets are final")

        workout.undoLastComplete()
        #expect(workout.exercises[0].sets[1].rir == nil, "undo clears what the set recorded")
    }

    @Test func undoPutsBackAWeightChangedByRepsInReserve() {
        var workout = session()
        let sets = workout.exercises[0].sets
        workout.completeCurrentSet(at: monday)
        workout.setRIR(5, for: sets[0].id)
        workout.undoLastComplete()
        #expect(workout.exercises[0].sets.map(\.loadKg) == [40, 40, 40])
        #expect(workout.exercises[0].sets[0].rir == nil)
        #expect(!workout.exercises[0].sets[0].isCompleted)
    }

    @Test func recordsRepsInReserve() {
        var workout = session()
        let first = workout.exercises[0].sets[0].id
        workout.completeCurrentSet(at: monday)
        workout.setRIR(2, for: first)
        let record = workout.record(at: monday)
        #expect(record.exercises[0].sets.first?.rir == 2)
    }

    @Test func restCanBeChangedAndSkipped() {
        var workout = session()
        workout.completeCurrentSet(at: monday)
        workout.extendRest(by: 15)
        #expect(workout.rest.remaining(at: monday) == 105)
        workout.skipRest()
        #expect(!workout.rest.isRunning)
    }

    @Test func onlyUnstartedExercisesCanBeSwapped() {
        var workout = session()
        let replacement = WorkoutSession.entry(
            for: PlannedExercise(exerciseID: "leg-press", role: .main, dose: dose), increment: 2.5, previous: []
        )
        workout.completeCurrentSet(at: monday)
        workout.replace(workout.exercises[0].id, with: replacement)
        #expect(workout.exercises[0].exerciseID == "goblet-squat")
        workout.replace(workout.exercises[2].id, with: replacement)
        #expect(workout.exercises[2].exerciseID == "leg-press")
        workout.remove(workout.exercises[2].id)
        #expect(workout.exercises.count == 2)
    }

    @Test func recordsCompletedSetsAndNextLoad() {
        var workout = session()
        for set in workout.exercises[0].sets {
            workout.setReps(12, for: set.id)
            workout.completeCurrentSet(at: monday)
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
        workout.completeCurrentSet(at: monday, watch: report(10))
        workout.select(workout.exercises[2].id)
        let again = try JSONDecoder().decode(WorkoutSession.self, from: JSONEncoder().encode(workout))
        #expect(again == workout)
        #expect(again.canUndo)
        #expect(again.currentExercise?.id == workout.exercises[2].id)
    }
}

@Suite("Watch workout report")
struct WatchWorkoutReportTests {
    @Test func travelsInAMessage() {
        let report = WatchWorkoutReport(workoutStartedAt: monday, activeEnergyKcal: 42, reportedAt: monday.addingTimeInterval(60))
        #expect(WatchWorkoutReport.report(in: [WatchWorkoutReport.messageKey: WatchWorkoutReport.messageValue(report)]) == .some(report))
        #expect(WatchWorkoutReport.report(in: [WatchWorkoutReport.messageKey: WatchWorkoutReport.messageValue(nil)]) == .some(nil))
        #expect(WatchWorkoutReport.report(in: [:]) == nil)
        #expect(report.isCurrent(at: monday.addingTimeInterval(100)))
        #expect(!report.isCurrent(at: monday.addingTimeInterval(200)))
    }
}

@Suite("Watch session snapshot")
struct WatchSessionSnapshotTests {
    let squat = WatchSessionSnapshot.Exercise(id: UUID(), name: "Goblet squat", increment: 2, restSeconds: 90, sets: [
        .init(id: UUID(), reps: 10, loadKg: 24, isCompleted: false),
        .init(id: UUID(), reps: 10, loadKg: 24, isCompleted: false),
    ])
    let row = WatchSessionSnapshot.Exercise(id: UUID(), name: "Cable row", increment: 5, restSeconds: 60, sets: [
        .init(id: UUID(), reps: 12, loadKg: 35, isCompleted: false),
    ])

    var snapshot: WatchSessionSnapshot {
        WatchSessionSnapshot(title: "Full body", exercises: [squat, row], currentExerciseID: squat.id)
    }

    @Test func travelsInTheApplicationContext() {
        let context: [String: Any] = [WatchSessionSnapshot.contextKey: WatchSessionSnapshot.contextValue(snapshot)]
        #expect(WatchSessionSnapshot.snapshot(in: context) == snapshot)
        #expect(WatchSessionSnapshot.snapshot(in: [WatchSessionSnapshot.contextKey: WatchSessionSnapshot.contextValue(nil)]) == nil)
        #expect(WatchSessionSnapshot.snapshot(in: [:]) == nil)
    }

    @Test func showsWeightsInTheUsersUnit() {
        #expect(WatchSessionSnapshot.WeightUnit.kg.text(22.5) == "22.5 kg")
        #expect(WatchSessionSnapshot.WeightUnit.kg.text(24) == "24 kg")
        #expect(WatchSessionSnapshot.WeightUnit.lb.number(20) == "44.1")
    }

    @Test func showsRest() {
        var resting = snapshot
        resting.restEndsAt = monday.addingTimeInterval(60)
        resting.restDuration = 120
        #expect(resting.restRemaining(at: monday) == 60)
        #expect(resting.restProgress(at: monday) == 0.5)
        #expect(resting.isResting(at: monday))
        #expect(!resting.isResting(at: monday.addingTimeInterval(60)))
    }

    @Test func showsChangesBeforeThePhoneConfirmsThem() {
        let first = squat.sets[0].id
        var shown = snapshot.applying(.setReps(set: first, reps: 8), at: monday)
        shown = shown.applying(.setLoad(set: first, kg: 26), at: monday)
        #expect(shown.exercises[0].sets[0].reps == 8)
        #expect(shown.exercises[0].sets.map(\.loadKg) == [26, 26], "later sets follow the weight")

        shown = shown.applying(.doNext(exercise: row.id), at: monday)
        #expect(shown.currentExerciseID == row.id)
    }

    @Test func completingStartsRestAndMovesOn() {
        let shown = snapshot.applying(.complete(exercise: squat.id, set: squat.sets[0].id, workout: nil), at: monday)
        #expect(shown.exercises[0].setsCompleted == 1)
        #expect(shown.currentExerciseID == squat.id)
        #expect(shown.lastExerciseID == squat.id)
        #expect(shown.restEndsAt == monday.addingTimeInterval(90))
        #expect(shown.canUndo)

        let again = shown.applying(.complete(exercise: squat.id, set: squat.sets[0].id, workout: nil), at: monday)
        #expect(again.exercises[0].setsCompleted == 1, "a repeated tap records one set")

        let done = shown.applying(.complete(exercise: squat.id, set: squat.sets[1].id, workout: nil), at: monday)
        #expect(done.exercises[0].isFinished)
        #expect(done.currentExerciseID == row.id, "on to the next unfinished exercise")

        let all = done.applying(.complete(exercise: row.id, set: row.sets[0].id, workout: nil), at: monday)
        #expect(all.isFinished)
        #expect(all.restEndsAt == nil, "no rest after the last set")
    }

    @Test func showsRepsInReserveBeforeThePhoneConfirmsIt() {
        let first = squat.sets[0].id
        let second = squat.sets[1].id
        var shown = snapshot.applying(.setRIR(set: first, rir: 2), at: monday)
        #expect(shown.exercises[0].sets[0].rir == 2, "an open set")

        shown = shown.applying(.complete(exercise: squat.id, set: first, workout: nil), at: monday)
        #expect(shown.lastCompletedSet?.id == first)
        shown = shown.applying(.setRIR(set: first, rir: 1), at: monday)
        #expect(shown.exercises[0].sets[0].rir == 1, "the set just completed")

        shown = shown.applying(.complete(exercise: squat.id, set: second, workout: nil), at: monday)
        shown = shown.applying(.setRIR(set: first, rir: 4), at: monday)
        #expect(shown.exercises[0].sets[0].rir == 1, "not an earlier set")
    }

    @Test func restCanBeChanged() {
        let resting = snapshot.applying(.complete(exercise: squat.id, set: squat.sets[0].id, workout: nil), at: monday)
        let longer = resting.applying(.extendRest(seconds: 15), at: monday)
        #expect(longer.restEndsAt == monday.addingTimeInterval(105))
        #expect(longer.restDuration == 105)
        #expect(resting.applying(.skipRest, at: monday).restEndsAt == nil)
    }

    @Test func commandsTravelInAMessage() {
        let command = WatchSessionCommand(sequence: 7, action: .complete(
            exercise: UUID(), set: UUID(),
            workout: WatchWorkoutReport(workoutStartedAt: monday, activeEnergyKcal: 40, heartRate: 120, reportedAt: monday)
        ))
        #expect(WatchSessionCommand.command(in: [WatchSessionCommand.messageKey: command.messageValue]) == command)
        let rir = WatchSessionCommand(sequence: 8, action: .setRIR(set: UUID(), rir: 2))
        #expect(WatchSessionCommand.command(in: [WatchSessionCommand.messageKey: rir.messageValue]) == rir)
        #expect(WatchSessionCommand.command(in: [WatchWorkoutReport.messageKey: Data()]) == nil)
    }

    @Test func namesWhatTheSessionTrains() {
        #expect(SessionBuilder.focus(of: [.horizontalPush, .verticalPush, .isolation]) == "Push")
        #expect(SessionBuilder.focus(of: [.verticalPull, .horizontalPull, .coreAntiRotation]) == "Pull")
        #expect(SessionBuilder.focus(of: [.squat, .hinge, .lunge]) == "Legs")
        #expect(SessionBuilder.focus(of: [.horizontalPush, .horizontalPull]) == "Upper body")
        #expect(SessionBuilder.focus(of: SessionBuilder.rotation[0].map(\.pattern)) == "Full body")
        #expect(SessionBuilder.focus(of: [.mobility]) == "Mobility")
        #expect(SessionBuilder.focus(of: [.coreAntiExtension, .carry]) == "Core")
        #expect(SessionBuilder.focus(of: [.isolation, .isolation]) == "Isolation")
        #expect(SessionBuilder.focus(of: []) == "Accessories")
    }
}

@Suite("Watch day plan")
struct WatchDayPlanTests {
    let today = CalendarDay(monday, calendar: utc)

    private func text(_ plan: WatchDayPlan, on date: Date) -> [String?] {
        let lines = plan.lines(on: date, calendar: utc)
        return [lines.headline, lines.detail]
    }

    @Test func describesTodaysSession() {
        let planned = WatchDayPlan(day: today, status: .planned, title: "Full body", exerciseCount: 6)
        #expect(text(planned, on: monday) == ["Full body", "6 exercises"])
        #expect(planned.inlineText(on: monday, calendar: utc) == "Full body")

        let done = WatchDayPlan(day: today, status: .done, title: "Push", exerciseCount: 5)
        #expect(text(done, on: monday) == ["Push", "Done"])
        #expect(done.inlineText(on: monday, calendar: utc) == "Push done")

        #expect(text(WatchDayPlan(day: today, status: .restDay), on: monday) == ["Rest day", nil])
        #expect(WatchDayPlan(day: today, status: .inProgress, title: "Legs").lines(on: monday, calendar: utc).detail == "In progress")
        #expect(WatchDayPlan(day: today, status: .notReady).lines(on: monday, calendar: utc).detail == "Set up on iPhone")
    }

    @Test func saysNothingAboutAnotherDay() {
        let plan = WatchDayPlan(day: today, status: .done, title: "Push", exerciseCount: 5)
        let tomorrow = monday.addingTimeInterval(86_400)
        #expect(text(plan, on: tomorrow) == ["Sinew", nil])
        #expect(plan.inlineText(on: tomorrow, calendar: utc) == "Sinew")
    }

    @Test func travelsInTheApplicationContext() {
        let plan = WatchDayPlan(day: today, status: .planned, title: "Full body", exerciseCount: 6)
        #expect(WatchDayPlan.plan(in: [WatchDayPlan.contextKey: plan.data]) == plan)
        #expect(WatchDayPlan.plan(in: [:]) == nil)
        #expect(WatchDayPlan(data: plan.data) == plan)
    }

    @Test func carriesTheAgeForHeartRateZones() {
        #expect(WatchProfile.age(in: [WatchProfile.ageKey: WatchProfile.contextValue(age: 42)]) == .some(42))
        #expect(WatchProfile.age(in: [WatchProfile.ageKey: WatchProfile.contextValue(age: nil)]) == .some(nil))
        #expect(WatchProfile.age(in: [:]) == nil)
    }
}

@Suite("Watch complication store")
struct WatchComplicationStoreTests {
    private func store() -> WatchComplicationStore {
        WatchComplicationStore(defaults: UserDefaults(suiteName: "complication-\(UUID().uuidString)"))
    }

    @Test func keepsTodaysPlan() {
        let store = store()
        #expect(store.dayPlan == nil)
        let plan = WatchDayPlan(day: CalendarDay("2026-12-07")!, status: .planned, title: "Push", exerciseCount: 5)
        store.save(dayPlan: plan)
        #expect(store.dayPlan == plan)
    }

    @Test func keepsStepsForTheDayTheyWereRead() {
        let store = store()
        let monday = CalendarDay("2026-12-07")!
        #expect(store.steps(on: monday) == nil)
        store.save(steps: 4210, on: monday)
        #expect(store.steps(on: monday) == 4210)
        #expect(store.steps(on: CalendarDay("2026-12-08")!) == nil, "yesterday's steps aren't today's")
    }
}
