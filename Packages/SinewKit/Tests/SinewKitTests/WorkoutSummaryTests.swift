import Foundation
import Testing
@testable import SinewKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let day = CalendarDay("2026-12-12")!

private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

private func report(_ seconds: TimeInterval, bpm: Double?, kcal: Double, workout: TimeInterval = 0) -> WatchWorkoutReport {
    WatchWorkoutReport(workoutStartedAt: at(workout), activeEnergyKcal: kcal, heartRate: bpm, reportedAt: at(seconds))
}

private let squat = ExerciseID(rawValue: "back-squat")
private let row = ExerciseID(rawValue: "cable-row")
private let dose = Dose(sets: 3, reps: RepRange(6, 10), effort: RIRTarget(1, 3), restSeconds: 120, loadKg: 100)

private func exercise(_ id: ExerciseID, _ sets: [LoggedSet]) -> TrainingHistory.ExerciseRecord {
    TrainingHistory.ExerciseRecord(exerciseID: id, role: .main, dose: dose, sets: sets, nextLoadKg: nil)
}

private func session(_ day: String, _ exercises: [TrainingHistory.ExerciseRecord], minutes: Double = 50) -> TrainingHistory.SessionRecord {
    TrainingHistory.SessionRecord(id: UUID(), day: CalendarDay(day)!, duration: minutes * 60, exercises: exercises)
}

@Suite("Workout vitals")
struct WorkoutVitalsTests {
    @Test func weightsEachReadingByHowLongItLasted() throws {
        var vitals = WorkoutVitals()
        vitals.add(report(0, bpm: 100, kcal: 0))
        vitals.add(report(10, bpm: 160, kcal: 5))
        vitals.add(report(15, bpm: 130, kcal: 8))
        // 100 for 10 s, 160 for 5 s, and 130 for 5 s as the last reading.
        let stats = try #require(vitals.heartRate(from: at(0), to: at(60), zones: nil))
        #expect(stats.averageBPM == 123)
        #expect(stats.peakBPM == 160)
        #expect(stats.secondsInZones == [0, 0, 0, 0, 0])
    }

    @Test func aGapCountsForAtMostFifteenSeconds() throws {
        var vitals = WorkoutVitals()
        vitals.add(report(0, bpm: 100, kcal: 0))
        vitals.add(report(300, bpm: 150, kcal: 30))
        let stats = try #require(vitals.heartRate(from: at(0), to: at(400), zones: nil))
        // 100 for 15 s, then 150 for 5 s.
        #expect(stats.averageBPM == 113)
    }

    @Test func countsTimeInZones() throws {
        var vitals = WorkoutVitals()
        let zones = HeartRateZones(maximum: 200)
        for second in stride(from: 0.0, to: 60, by: 5) {
            vitals.add(report(second, bpm: second < 30 ? 110 : 170, kcal: second / 5))
        }
        let stats = try #require(vitals.heartRate(from: at(0), to: at(60), zones: zones))
        // 110 is 55% of the maximum (zone 1), 170 is 85% (zone 4).
        #expect(stats.secondsInZones == [30, 0, 0, 30, 0])
        #expect(stats.minutesInZones == [1, 0, 0, 1, 0])
    }

    @Test func noReadingsMeansNoHeartRate() {
        var vitals = WorkoutVitals()
        vitals.add(report(0, bpm: nil, kcal: 2))
        #expect(vitals.heartRate(from: at(0), to: at(60), zones: nil) == nil)
        #expect(WorkoutVitals().activeEnergy(from: at(0), to: at(60)) == nil)
    }

    @Test func ignoresReportsOutOfOrder() {
        var vitals = WorkoutVitals()
        vitals.add(report(10, bpm: 120, kcal: 3))
        vitals.add(report(5, bpm: 90, kcal: 1))
        vitals.add(report(10, bpm: 90, kcal: 1))
        #expect(vitals.samples.count == 1)
    }

    @Test func energyLeavesOutWhatTheSameWatchWorkoutBurnedBefore() throws {
        var vitals = WorkoutVitals()
        vitals.add(report(0, bpm: 90, kcal: 40))
        vitals.add(report(100, bpm: 120, kcal: 50))
        vitals.add(report(600, bpm: 130, kcal: 110))
        #expect(try #require(vitals.activeEnergy(from: at(50), to: at(700))) == 70)
    }

    @Test func energyAddsUpSeparateWatchWorkouts() throws {
        var vitals = WorkoutVitals()
        vitals.add(report(0, bpm: 90, kcal: 0))
        vitals.add(report(600, bpm: 120, kcal: 80))
        vitals.add(report(700, bpm: 110, kcal: 5, workout: 690))
        vitals.add(report(900, bpm: 140, kcal: 40, workout: 690))
        #expect(try #require(vitals.activeEnergy(from: at(0), to: at(1000))) == 120)
    }

    @Test func forgetsOldSamples() {
        var vitals = WorkoutVitals()
        vitals.add(report(0, bpm: 90, kcal: 0))
        vitals.add(report(100, bpm: 90, kcal: 1))
        vitals.removeSamples(before: at(50))
        #expect(vitals.samples.map { $0.date } == [at(100)])
    }
}

@Suite("Workout summary")
struct WorkoutSummaryTests {
    @Test func addsUpWhatWasLifted() throws {
        let today = session("2026-12-12", [
            exercise(squat, [LoggedSet(loadKg: 100, reps: 8, rir: 2), LoggedSet(loadKg: 100, reps: 7, rir: 2)]),
            exercise(row, [LoggedSet(loadKg: 0, reps: 12)]),
        ])
        let history = TrainingHistory(sessions: [today])
        let summary = WorkoutSummary.make(session: today, cardio: nil, history: history, exercise: { _ in nil }, finishedAt: at(3000), day: day)
        let strength = try #require(summary.strength)
        #expect(summary.id == today.id)
        #expect(strength.totalVolumeKg == 1500)
        #expect(strength.workingSets == 3)
        #expect(strength.exercises.map { $0.topLoadKg } == [100, nil])
        #expect(strength.exercises.map { $0.reps } == [15, 12])
        #expect(strength.exercises[0].name == "back-squat")
        #expect(summary.duration == 3000)
        #expect(summary.startedAt == at(0))
    }

    @Test func aRecordBeatsEveryEarlierEstimate() {
        let earlier = session("2026-12-05", [exercise(squat, [LoggedSet(loadKg: 95, reps: 8, rir: 2)])])
        let today = session("2026-12-12", [exercise(squat, [LoggedSet(loadKg: 100, reps: 8, rir: 2)])])
        let history = TrainingHistory(sessions: [earlier, today])
        let summary = WorkoutSummary.make(session: today, cardio: nil, history: history, exercise: { _ in nil }, finishedAt: at(0), day: day)
        #expect(summary.records.map { $0.exerciseID } == [squat])
        #expect(summary.records.first?.estimatedOneRepMaxKg == 100 * (1 + 10.0 / 30))
    }

    @Test func matchingTheBestIsntARecordAndNeitherIsAFirstTime() {
        let earlier = session("2026-12-05", [exercise(squat, [LoggedSet(loadKg: 100, reps: 8, rir: 2)])])
        let today = session("2026-12-12", [
            exercise(squat, [LoggedSet(loadKg: 100, reps: 8, rir: 2)]),
            exercise(row, [LoggedSet(loadKg: 60, reps: 10, rir: 2)]),
        ])
        let history = TrainingHistory(sessions: [earlier, today])
        let summary = WorkoutSummary.make(session: today, cardio: nil, history: history, exercise: { _ in nil }, finishedAt: at(0), day: day)
        #expect(summary.records.isEmpty)
    }

    @Test(arguments: [
        ([0, 0, 1], WorkoutSummary.Effort.harder),
        ([1, 0], .asPlanned),
        ([2, 3], .asPlanned),
        ([4, 4], .easier),
        ([], .asPlanned),
    ])
    func comparesRepsInReserveWithTheTarget(rir: [Int], expected: WorkoutSummary.Effort) {
        let sets = rir.map { LoggedSet(loadKg: 100, reps: 8, rir: $0) } + [LoggedSet(loadKg: 100, reps: 8)]
        #expect(WorkoutSummary.effort(sets, target: RIRTarget(1, 3)) == expected)
    }

    @Test func aFinisherJoinsTheStrengthSession() {
        let today = session("2026-12-12", [exercise(squat, [LoggedSet(loadKg: 100, reps: 8, rir: 2)])], minutes: 40)
        let cardio = CardioRecord(day: day, machine: .bike, goal: .steady, duration: 600, segments: [], effort: .right, isFinisher: true)
        let summary = WorkoutSummary.make(
            session: today, cardio: cardio, history: TrainingHistory(sessions: [today], cardio: [cardio]),
            exercise: { _ in nil }, finishedAt: at(3000), day: day
        )
        #expect(summary.duration == 3000)
        #expect(summary.cardio?.isFinisher == true)
    }

    @Test func takesCaloriesAndHeartRateFromTheWatch() throws {
        let cardio = CardioRecord(day: day, machine: .rower, goal: .intervals, duration: 120, segments: [])
        var summary = WorkoutSummary.make(
            session: nil, cardio: cardio, history: TrainingHistory(cardio: [cardio]),
            exercise: { _ in nil }, finishedAt: at(120), day: day
        )
        var vitals = WorkoutVitals()
        vitals.add(report(-600, bpm: 80, kcal: 0, workout: -600))
        for second in stride(from: 0.0, through: 120, by: 5) {
            vitals.add(report(second, bpm: 150, kcal: second / 4, workout: 0))
        }
        summary.addVitals(vitals, zones: HeartRateZones(maximum: 200))
        #expect(summary.activeEnergyKcal == 30)
        #expect(summary.heartRate?.averageBPM == 150)
        #expect(summary.id == cardio.id)
    }
}

@Suite("Workout advice request")
struct WorkoutAdviceRequestTests {
    private func summary() -> WorkoutSummary {
        let today = session("2026-12-12", [exercise(squat, [LoggedSet(loadKg: 100, reps: 8, rir: 0)])], minutes: 52)
        var workout = WorkoutSummary.make(
            session: today, cardio: nil, history: TrainingHistory(sessions: [today]),
            exercise: { _ in nil }, finishedAt: at(0), day: day
        )
        workout.activeEnergyKcal = 312.4
        workout.heartRate = HeartRateStats(averageBPM: 118, peakBPM: 164, secondsInZones: [600, 1200, 300, 90, 0])
        return workout
    }

    @Test func describesTheWorkout() throws {
        let knee = HealthCondition(kind: .injury, region: .knee, description: "Sore", severity: 3, status: .recovering)
        let resolved = HealthCondition(kind: .illness, description: "Cold", severity: 1, status: .resolved)
        let request = summary().adviceRequest(
            goals: [.strength], experience: .beginner, conditions: [knee, resolved], sessionsLast7Days: 3,
            nextSession: CalendarDay("2026-12-14"), latestWeighIn: (CalendarDay("2026-12-10")!, 80),
            earlierWeighIn: (CalendarDay("2026-11-10")!, 81), heightCm: 178
        )
        let strength = try #require(request.strength)
        #expect(strength.minutes == 52)
        #expect(strength.exercises.map { $0.effort } == [.harder])
        #expect(request.activeEnergyKcal == 312)
        #expect(request.heartRate?.minutesInZones == [10, 20, 5, 2, 0])
        #expect(request.conditions == [.init(kind: .injury, region: .knee, status: .recovering)])
        #expect(request.nextSession == CalendarDay("2026-12-14"))
        #expect(request.bodyWeightKg == 80)
        #expect(request.earlierWeighedOn == CalendarDay("2026-11-10"))
        #expect(request.heightCm == 178)
    }

    @Test func leavesOutWhatTheContractWouldntAccept() {
        var workout = summary()
        workout.heartRate = HeartRateStats(averageBPM: 0, peakBPM: 0, secondsInZones: [0, 0, 0, 0, 0])
        let request = workout.adviceRequest(
            goals: [.strength], experience: .advanced, conditions: [], sessionsLast7Days: 0,
            nextSession: day, latestWeighIn: (CalendarDay("2026-12-20")!, 80),
            earlierWeighIn: (CalendarDay("2026-11-10")!, 81), heightCm: 20
        )
        #expect(request.heartRate == nil)
        #expect(request.sessionsLast7Days == 1)
        #expect(request.nextSession == nil)
        // A weigh-in after the workout isn't sent, and without it neither is the earlier one.
        #expect(request.bodyWeightKg == nil)
        #expect(request.earlierWeightKg == nil)
        #expect(request.heightCm == nil)
    }
}

@Suite("Weigh-ins to compare")
struct WeighInsToCompareTests {
    private func weighIn(_ day: String, _ kg: Double) -> EatingRiskScreen.WeighIn {
        EatingRiskScreen.WeighIn(day: CalendarDay(day)!, weightKg: kg)
    }

    @Test func takesTheLatestAndOneAtLeastTwoWeeksBefore() {
        let pair = EatingRiskScreen.weighInsToCompare([
            weighIn("2026-12-10", 80), weighIn("2026-11-01", 82), weighIn("2026-11-20", 81), weighIn("2026-12-01", 80.5),
        ])
        #expect(pair.latest == weighIn("2026-12-10", 80))
        #expect(pair.earlier == weighIn("2026-11-20", 81))
    }

    @Test func leavesOutWeighInsAfterTheDay() {
        let pair = EatingRiskScreen.weighInsToCompare(
            [weighIn("2026-12-20", 79), weighIn("2026-12-10", 80), weighIn("2026-11-01", 82)],
            upTo: CalendarDay("2026-12-12")
        )
        #expect(pair.latest == weighIn("2026-12-10", 80))
        #expect(pair.earlier == weighIn("2026-11-01", 82))
    }
}
