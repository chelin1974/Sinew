import Foundation
import Testing
@testable import SinewKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// Monday 7 December 2026, 9:00 UTC.
private let monday = CalendarDay("2026-12-07")!.startDate(in: utc).addingTimeInterval(9 * 3600)

private func gym(_ preset: String, in library: ExerciseLibrary) throws -> Gym {
    let items = try #require(library.preset(preset)).equipment
    return Gym(name: preset, equipment: Dictionary(uniqueKeysWithValues: items.map { ($0, .available) }))
}

private func exercises(in plan: SessionPlan) -> [PlannedExercise] {
    guard case .training(let exercises) = plan else { return [] }
    return exercises
}

/// A finished session on `day` with `sets` logged sets of each exercise.
private func session(
    _ day: String, _ ids: [ExerciseID], sets: Int = 3, loadKg: Double = 40, reps: Int = 8, minutes: Double = 60
) -> TrainingHistory.SessionRecord {
    let dose = Dose(sets: sets, reps: RepRange(3, 6), effort: RIRTarget(1, 3), restSeconds: 120)
    return .init(id: UUID(), day: CalendarDay(day)!, duration: minutes * 60, exercises: ids.map { id in
        .init(exerciseID: id, role: .main, dose: dose,
              sets: Array(repeating: LoggedSet(loadKg: loadKg, reps: reps), count: sets), nextLoadKg: loadKg)
    })
}

private func makeHistory(_ sessions: TrainingHistory.SessionRecord...) -> TrainingHistory {
    var history = TrainingHistory()
    for session in sessions { history.record(session) }
    return history
}

// MARK: - Warm-ups

@Suite("Warm-up sets")
struct WarmUpTests {
    @Test func rampsUpToAHeavyWorkingWeight() {
        let sets = WarmUp.sets(role: .main, workingLoad: 100, reps: RepRange(3, 6), increment: 2.5, emptyLoad: 20)
        #expect(sets == [WarmUpSet(loadKg: 40, reps: 8), WarmUpSet(loadKg: 60, reps: 5), WarmUpSet(loadKg: 80, reps: 3)])
    }

    @Test func usesAShorterRampForModerateReps() {
        let sets = WarmUp.sets(role: .main, workingLoad: 40, reps: RepRange(8, 12), increment: 2, emptyLoad: 2)
        #expect(sets == [WarmUpSet(loadKg: 20, reps: 8), WarmUpSet(loadKg: 30, reps: 4)])
    }

    @Test func roundsDownToTheIncrementAndNeverGoesBelowTheBar() {
        let sets = WarmUp.sets(role: .main, workingLoad: 60, reps: RepRange(3, 6), increment: 2.5, emptyLoad: 20)
        #expect(sets.map(\.loadKg) == [22.5, 35, 47.5])
        let light = WarmUp.sets(role: .main, workingLoad: 25, reps: RepRange(3, 6), increment: 2.5, emptyLoad: 20)
        #expect(light == [WarmUpSet(loadKg: 20, reps: 8)], "the empty bar once, not three times")
    }

    @Test func aWeightBarelyAboveTheBarNeedsNone() {
        #expect(WarmUp.sets(role: .main, workingLoad: 22.5, reps: RepRange(3, 6), increment: 2.5, emptyLoad: 20).isEmpty)
    }

    @Test func onlyMainLiftsWithAWeightGetThem() {
        #expect(WarmUp.sets(role: .accessory, workingLoad: 100, reps: RepRange(8, 12), increment: 2.5, emptyLoad: 20).isEmpty)
        #expect(WarmUp.sets(role: .rehab, workingLoad: 100, reps: RepRange(10, 15), increment: 2.5, emptyLoad: 20).isEmpty)
        #expect(WarmUp.sets(role: .main, workingLoad: nil, reps: RepRange(6, 12), increment: 0, emptyLoad: 0).isEmpty, "bodyweight")
    }

    @Test func withoutAWeightYetOneLightSet() {
        let sets = WarmUp.sets(role: .main, workingLoad: nil, reps: RepRange(6, 12), increment: 2.5, emptyLoad: 20)
        #expect(sets == [WarmUpSet(loadKg: nil, reps: 10)])
    }

    @Test func laterLiftsForWarmMusclesGetOneFeederSet() {
        let sets = WarmUp.sets(role: .main, workingLoad: 100, reps: RepRange(3, 6), increment: 2.5, emptyLoad: 20, musclesWarm: true)
        #expect(sets == [WarmUpSet(loadKg: 60, reps: 5)])
        #expect(WarmUp.sets(role: .main, workingLoad: nil, reps: RepRange(3, 6), increment: 2.5, emptyLoad: 20, musclesWarm: true).isEmpty)
    }

    @Test func knowsTheEmptyBar() throws {
        let library = try ExerciseLibrary.bundled()
        let increments = LoadIncrements.standard
        #expect(increments.emptyLoad(for: try #require(library.exercise("barbell-bench-press"))) == 20)
        #expect(increments.emptyLoad(for: try #require(library.exercise("dumbbell-bench-press"))) == 2)
        #expect(increments.emptyLoad(for: try #require(library.exercise("push-up"))) == 0)
    }

    @Test func countTowardsTheSessionLength() {
        let dose = Dose(sets: 3, reps: RepRange(5, 8), effort: RIRTarget(1, 3), restSeconds: 60)
        let plain = PlannedExercise(exerciseID: "x", role: .main, dose: dose)
        let warmed = PlannedExercise(exerciseID: "x", role: .main, dose: dose, warmUps: [.init(loadKg: 20, reps: 8), .init(loadKg: 30, reps: 5)])
        #expect(SessionBuilder.estimatedMinutes([plain]) == 6)   // 3 × 105 s
        #expect(SessionBuilder.estimatedMinutes([warmed]) == 9)  // + 2 × 90 s
    }

    @Test func plansSavedBeforeWarmUpsStillLoad() throws {
        let json = #"{"exerciseID":"goblet-squat","role":"main","dose":{"sets":3,"reps":{"lower":6,"upper":12},"effort":{"lower":1,"upper":3},"restSeconds":120,"isCalibration":false}}"#
        let planned = try JSONDecoder().decode(PlannedExercise.self, from: Data(json.utf8))
        #expect(planned.warmUps.isEmpty)
    }
}

// MARK: - Focus and length

@Suite("Planning by focus and time")
struct FocusPlanTests {
    let library: ExerciseLibrary
    let builder: SessionBuilder
    let profile = AthleteProfile(age: 35, experience: .intermediate, primaryGoal: .strength)

    init() throws {
        library = try ExerciseLibrary.bundled()
        builder = SessionBuilder(library: library)
    }

    private func plan(
        _ focus: SessionFocus, minutes: Int? = nil, history: TrainingHistory = TrainingHistory(),
        readiness: ReadinessLevel? = nil, gymPreset: String = "commercial-gym"
    ) throws -> [PlannedExercise] {
        exercises(in: builder.plan(
            profile: profile, gym: try gym(gymPreset, in: library), conditions: [], adjustment: nil,
            history: history, focus: focus, minutes: minutes, readiness: readiness, on: monday, calendar: utc
        ))
    }

    private func exercise(_ planned: PlannedExercise) -> Exercise? { library.exercise(planned.exerciseID) }

    private func groups(_ session: [PlannedExercise]) -> Set<MuscleGroup> {
        Set(session.flatMap { MuscleGroup.groups(of: exercise($0)?.primaryMuscles ?? []) })
    }

    @Test func everyFocusPlansSomethingAtACommercialGym() throws {
        for focus in SessionFocus.allCases {
            let session = try plan(focus)
            #expect(session.count >= 2, "\(focus)")
            #expect(Set(session.map(\.exerciseID)).count == session.count, "no exercise twice in \(focus)")
        }
    }

    @Test func legsAreLegs() throws {
        let session = try plan(.lowerBody)
        #expect(session.prefix(2).compactMap { exercise($0)?.pattern } == [.squat, .hinge])
        #expect(groups(session).isSubset(of: [.legs, .core, .back]))
    }

    @Test func pushHasNoPulling() throws {
        let session = try plan(.push)
        #expect(session.prefix(2).compactMap { exercise($0)?.pattern } == [.horizontalPush, .verticalPush])
        #expect(!session.contains { [.horizontalPull, .verticalPull].contains(exercise($0)?.pattern) })
    }

    @Test func pullHasNoPushing() throws {
        let session = try plan(.pull)
        #expect(session.prefix(2).compactMap { exercise($0)?.pattern } == [.verticalPull, .horizontalPull])
        #expect(!session.contains { [.horizontalPush, .verticalPush].contains(exercise($0)?.pattern) })
    }

    @Test func armsAreIsolationWorkForArmsAndShoulders() throws {
        let session = try plan(.arms)
        #expect(session.allSatisfy { exercise($0)?.pattern == .isolation })
        #expect(groups(session).isSubset(of: [.arms, .shoulders, .back]))
        #expect(session.contains { exercise($0)?.primaryMuscles.contains(.biceps) == true })
        #expect(session.contains { exercise($0)?.primaryMuscles.contains(.triceps) == true })
    }

    @Test func coreIsCoreAndCarries() throws {
        let session = try plan(.core)
        #expect(session.allSatisfy { [.coreAntiExtension, .coreAntiRotation, .carry].contains(exercise($0)?.pattern) })
    }

    @Test func aShortSessionFitsAndKeepsTwoExercises() throws {
        for focus in SessionFocus.allCases {
            let session = try plan(focus, minutes: 20)
            #expect(session.count >= 2, "\(focus)")
            #expect(SessionBuilder.estimatedMinutes(session) <= 20 || session.allSatisfy { $0.dose.sets == 1 }, "\(focus)")
        }
    }

    @Test func moreTimeMeansMoreSetsMainLiftsFirst() throws {
        let standard = try plan(.fullBody)
        let long = try plan(.fullBody, minutes: 90)
        #expect(long.map(\.exerciseID) == standard.map(\.exerciseID))
        #expect(SessionBuilder.estimatedMinutes(long) <= 90)
        let sets = { (session: [PlannedExercise]) in session.reduce(0) { $0 + $1.dose.sets } }
        #expect(sets(long) > sets(standard))
        for (a, b) in zip(long, standard) {
            #expect(a.dose.sets <= b.dose.sets + 2, "at most two extra sets")
            #expect(a.dose.sets <= (SessionBuilder.maxSets[a.role] ?? 4))
        }
        #expect(long.filter { $0.role == .main }.allSatisfy { $0.dose.sets == SessionBuilder.maxSets[.main] }, "main lifts fill up first")
    }

    @Test func aMuscleGroupAtItsWeeklyLimitGetsASetFewer() throws {
        let fresh = try plan(.push)
        // 14 chest sets two days ago: the top of an intermediate's weekly range.
        let busy = try plan(.push, history: makeHistory(session("2026-12-05", ["barbell-bench-press"], sets: 14)))
        #expect(fresh.first?.exerciseID == "barbell-bench-press")
        #expect(busy.first?.exerciseID == "barbell-bench-press")
        #expect(busy.first?.dose.sets == (fresh.first?.dose.sets ?? 0) - 1)
    }

    @Test func extraTimeDoesNotPushAMuscleGroupPastItsWeeklyLimit() throws {
        let busy = try plan(.push, minutes: 90, history: makeHistory(session("2026-12-05", ["barbell-bench-press"], sets: 14)))
        let fresh = try plan(.push)
        #expect(busy.first?.dose.sets == (fresh.first?.dose.sets ?? 0) - 1)
    }

    @Test func heavyLiftsGetWarmUpsFromTheWorkingWeight() throws {
        let history = makeHistory(
            session("2026-12-03", ["barbell-bench-press"], loadKg: 80, reps: 5),
            session("2026-12-05", ["barbell-bench-press"], loadKg: 80, reps: 5)
        )
        let planned = try plan(.push, history: history)
        let bench = try #require(planned.first)
        #expect(bench.exerciseID == "barbell-bench-press")
        #expect(bench.dose.loadKg == 80)
        #expect(bench.warmUps == [WarmUpSet(loadKg: 30, reps: 8), WarmUpSet(loadKg: 47.5, reps: 5), WarmUpSet(loadKg: 62.5, reps: 3)])
        #expect(planned.filter { $0.role == .accessory }.allSatisfy { $0.warmUps.isEmpty })
    }

    @Test func newLiftsGetOneLightWarmUp() throws {
        let session = try plan(.lowerBody)
        let squat = try #require(session.first)
        #expect(squat.dose.isCalibration)
        #expect(squat.warmUps == [WarmUpSet(loadKg: nil, reps: 10)])
    }

    @Test func bodyweightSessionsHaveNoWarmUpSets() throws {
        let session = try plan(.fullBody, gymPreset: "bodyweight-only")
        #expect(session.allSatisfy { $0.warmUps.isEmpty })
    }

    @Test func readinessEasesEffort() throws {
        let normal = try plan(.push)
        let reduced = try plan(.push, readiness: .reduced)
        #expect(reduced.first?.dose.effort == normal.first?.dose.effort.easier(by: 1))
    }

    @Test func offersSensibleLengths() {
        #expect(SessionLength.option(fitting: 50) == 45)
        #expect(SessionLength.option(fitting: 10) == 20)
        #expect(SessionLength.nearestOption(to: 50) == 45)
        #expect(SessionLength.nearestOption(to: 55) == 60)
        #expect(SessionLength.nearestOption(to: 200) == 90)
    }
}

// MARK: - Recommendation

@Suite("Session recommendation")
struct SessionRecommenderTests {
    let library: ExerciseLibrary
    let recommender: SessionRecommender
    let profile = AthleteProfile(age: 35, experience: .intermediate, primaryGoal: .muscleGain)

    init() throws {
        library = try ExerciseLibrary.bundled()
        recommender = SessionRecommender(library: library)
    }

    private func recommend(
        _ history: TrainingHistory = TrainingHistory(),
        profile: AthleteProfile? = nil,
        workouts: [ExternalWorkout] = [],
        easier: Bool = false,
        adjustment: SessionAdjustment? = nil
    ) -> SessionRecommendation {
        recommender.recommend(
            profile: profile ?? self.profile, history: history, externalWorkouts: workouts,
            healthSuggestsEasier: easier, adjustment: adjustment, now: monday, calendar: utc
        )
    }

    @Test func startsNewUsersOnFullBody() {
        let recommendation = recommend()
        #expect(recommendation.focus == .fullBody)
        #expect(recommendation.minutes == 60)
        #expect(recommendation.readiness == nil)
        #expect(recommendation.reasons.first?.contains("Full-body") == true)
    }

    @Test func beginnersStartShorter() {
        let beginner = AthleteProfile(age: 30, experience: .beginner, primaryGoal: .generalHealth)
        #expect(recommend(profile: beginner).minutes == 45)
    }

    @Test func picksTheMostRecoveredMuscles() {
        let upperYesterday = makeHistory(session("2026-12-06", ["barbell-bench-press", "barbell-bent-over-row"]))
        let recommendation = recommend(upperYesterday)
        #expect(recommendation.focus == .lowerBody)
        #expect(recommendation.reasons.first?.contains("Legs") == true)
    }

    @Test func fullBodyAgainOnceEverythingHasRecovered() {
        let threeDaysAgo = makeHistory(session("2026-12-04", ["barbell-back-squat", "barbell-bench-press", "barbell-bent-over-row"]))
        let recommendation = recommend(threeDaysAgo)
        #expect(recommendation.focus == .fullBody)
        #expect(recommendation.reasons.first?.contains("3 days ago") == true)
    }

    @Test func coreWhenEverythingWasTrainedYesterday() {
        let yesterday = makeHistory(session("2026-12-06", ["barbell-back-squat", "barbell-bench-press", "barbell-bent-over-row"]))
        let recommendation = recommend(yesterday)
        #expect(recommendation.focus == .core)
        #expect(recommendation.minutes <= 30)
    }

    @Test func aRunYesterdayCountsAsLegWork() {
        let start = monday.addingTimeInterval(-24 * 3600)
        let run = ExternalWorkout(kind: .running, start: start, end: start.addingTimeInterval(45 * 60))
        let recommendation = recommend(workouts: [run])
        #expect(recommendation.focus == .upperBody)
        #expect(recommendation.reasons.contains { $0.contains("45 min running yesterday") })
    }

    @Test func aShortWalkDoesNotCount() {
        let start = monday.addingTimeInterval(-24 * 3600)
        let walk = ExternalWorkout(kind: .walking, start: start, end: start.addingTimeInterval(10 * 60))
        #expect(recommend(workouts: [walk]).focus == .fullBody)
    }

    @Test func suggestsTheUsersUsualLength() {
        let usual = makeHistory(
            session("2026-11-23", ["goblet-squat"], minutes: 50), session("2026-11-25", ["goblet-squat"], minutes: 48),
            session("2026-11-27", ["goblet-squat"], minutes: 52), session("2026-11-30", ["goblet-squat"], minutes: 50)
        )
        let recommendation = recommend(usual)
        #expect(recommendation.minutes == 45)
        #expect(recommendation.reasons.contains { $0.contains("about 50 minutes") })
    }

    @Test func goesShorterAndEasierWhenHealthSaysSo() {
        let recommendation = recommend(easier: true)
        #expect(recommendation.readiness == .reduced)
        #expect(recommendation.minutes == 45)
        #expect(recommendation.reasons.contains { $0.contains("sleep and heart rate") })
    }

    @Test func respectsTheCoachsTimeLimit() {
        let busy = SessionAdjustment(day: CalendarDay(monday, calendar: utc), maxMinutes: 35, reason: "Busy")
        let recommendation = recommend(adjustment: busy)
        #expect(recommendation.minutes == 30)
        #expect(recommendation.reasons.contains { $0.contains("35 minutes") })
    }

    @Test func countsThisWeeksSetsPerMuscleGroup() {
        let history = makeHistory(
            session("2026-11-29", ["barbell-bench-press"], sets: 5),  // 8 days ago: not this week
            session("2026-12-03", ["barbell-bench-press"], sets: 4),
            session("2026-12-07", ["barbell-back-squat"], sets: 3)
        )
        let weekly = recommender.weeklySets(history, on: CalendarDay(monday, calendar: utc))
        #expect(weekly[.chest] == 4)
        #expect(weekly[.arms] == 4, "bench press also works the triceps")
        #expect(weekly[.legs] == 3)
        #expect(weekly[.back] == nil)
    }

    @Test func knowsWhenEachGroupWasLastTrained() {
        let history = makeHistory(session("2026-12-03", ["barbell-bench-press"]), session("2026-12-05", ["barbell-back-squat"]))
        let days = recommender.daysSinceTrained(history, on: CalendarDay(monday, calendar: utc), calendar: utc)
        #expect(days[.chest] == 4)
        #expect(days[.legs] == 2)
        #expect(days[.back] == nil)
    }
}

// MARK: - Warm-ups in a session

@Suite("Warm-ups in a session")
struct WarmUpSessionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func session() -> WorkoutSession {
        let dose = Dose(sets: 2, reps: RepRange(6, 10), effort: RIRTarget(1, 3), restSeconds: 180, loadKg: 60)
        let planned = PlannedExercise(exerciseID: "barbell-back-squat", role: .main, dose: dose,
                                      warmUps: [.init(loadKg: 30, reps: 8), .init(loadKg: 45, reps: 4)])
        let entry = WorkoutSession.entry(for: planned, increment: 2.5, previous: [])
        return WorkoutSession(day: CalendarDay("2026-12-07")!, gymID: nil, startedAt: start, exercises: [entry])
    }

    @Test func warmUpsComeFirst() {
        let sets = session().exercises[0].sets
        #expect(sets.map(\.isWarmUp) == [true, true, false, false])
        #expect(sets.map(\.loadKg) == [30, 45, 60, 60])
        #expect(sets.map(\.reps) == [8, 4, 6, 6])
        #expect(session().exercises[0].workingSets.count == 2)
    }

    @Test func aWarmUpGetsAShortRestAndDoesNotMoveTheWorkingWeight() {
        var session = session()
        let warmUp = session.exercises[0].sets[0].id
        session.setReps(2, for: warmUp)  // short of the working range, but it's a warm-up
        session.completeCurrentSet(at: start)
        #expect(session.rest.duration == TimeInterval(WarmUp.restSeconds))
        #expect(session.exercises[0].sets.map(\.loadKg) == [30, 45, 60, 60])
    }

    @Test func aWorkingSetGetsTheFullRest() {
        var session = session()
        for _ in 0..<3 { session.completeCurrentSet(at: start) }
        #expect(session.rest.duration == 180)
    }

    @Test func aWarmUpsWeightIsItsOwn() {
        var session = session()
        let first = session.exercises[0].sets[0].id
        session.setLoad(60, for: first)
        session.setLoad(40, for: first)
        #expect(session.exercises[0].sets.map(\.loadKg) == [40, 45, 60, 60], "working sets at 60 don't follow the warm-up")
        let working = session.exercises[0].sets[2].id
        session.setLoad(65, for: working)
        #expect(session.exercises[0].sets.map(\.loadKg) == [40, 45, 65, 65])
    }

    @Test func addSetCopiesAWorkingSet() {
        var session = session()
        session.addSet(to: session.exercises[0].id)
        let added = session.exercises[0].sets.last
        #expect(added?.isWarmUp == false)
        #expect(added?.loadKg == 60)
    }

    @Test func warmUpsAreNotRecorded() {
        var session = session()
        for _ in 0..<4 { session.completeCurrentSet(at: start) }
        session.finish(at: start.addingTimeInterval(1800))
        let record = session.record(at: start.addingTimeInterval(1800))
        #expect(record.exercises[0].sets.count == 2)
        #expect(record.exercises[0].sets.allSatisfy { $0.loadKg == 60 })
    }

    @Test func sessionsSavedBeforeWarmUpsStillLoad() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","reps":8,"loadKg":40}"#
        let set = try JSONDecoder().decode(WorkoutSession.SetEntry.self, from: Data(json.utf8))
        #expect(!set.isWarmUp)
        #expect(set.loadKg == 40)
    }

    @Test func theWatchShowsWarmUps() throws {
        let id = UUID()
        let warmUp = WatchSessionSnapshot.SetRow(id: UUID(), reps: 8, loadKg: 30, isCompleted: false, isWarmUp: true)
        let working = WatchSessionSnapshot.SetRow(id: UUID(), reps: 6, loadKg: 60, isCompleted: false)
        let working2 = WatchSessionSnapshot.SetRow(id: UUID(), reps: 6, loadKg: 60, isCompleted: false)
        let exercise = WatchSessionSnapshot.Exercise(id: id, name: "Squat", increment: 2.5, restSeconds: 180, sets: [warmUp, working, working2])
        let snapshot = WatchSessionSnapshot(title: "Legs", exercises: [exercise], currentExerciseID: id)
        #expect(exercise.number(of: warmUp) == 1)
        #expect(exercise.number(of: working2) == 2)
        #expect(exercise.workingSetCount == 2)

        let after = snapshot.applying(.complete(exercise: id, set: warmUp.id, workout: nil), at: start)
        #expect(after.restDuration == TimeInterval(WarmUp.restSeconds))
        #expect(after.lastCompletedSet == nil, "warm-ups aren't asked how hard they were")

        let changed = snapshot.applying(.setLoad(set: warmUp.id, kg: 60), at: start)
            .applying(.setLoad(set: warmUp.id, kg: 40), at: start)
        #expect(changed.exercises[0].sets.map(\.loadKg) == [40, 60, 60])

        let data = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(WatchSessionSnapshot.self, from: data) == snapshot)
    }
}
