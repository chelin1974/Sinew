import Foundation
import Testing
@testable import SinewKit

private let library: ExerciseLibrary = {
    do { return try ExerciseLibrary.bundled() } catch { fatalError("Bundled library failed to load: \(error)") }
}()

private func exercise(_ id: ExerciseID) -> Exercise {
    guard let exercise = library.exercise(id) else { fatalError("Missing exercise \(id)") }
    return exercise
}

private let adult = AthleteProfile(age: 30, experience: .intermediate, primaryGoal: .muscleGain)

private func condition(_ region: BodyRegion, _ status: HealthCondition.Status, severity: Int = 3) -> HealthCondition {
    HealthCondition(kind: .injury, region: region, description: "test", severity: severity, status: status)
}

// MARK: - Starting dose

@Suite("Dose guidelines")
struct DoseGuidelinesTests {
    @Test func repRangesFollowTheSpecTable() {
        #expect(DoseGuidelines.repRange(for: .strength, role: .main) == RepRange(3, 6))
        #expect(DoseGuidelines.repRange(for: .strength, role: .accessory) == RepRange(6, 12))
        #expect(DoseGuidelines.repRange(for: .muscleGain, role: .main) == RepRange(6, 12))
        #expect(DoseGuidelines.repRange(for: .muscleGain, role: .accessory) == RepRange(8, 20))
        #expect(DoseGuidelines.repRange(for: .fatLoss, role: .accessory) == RepRange(10, 20))
        #expect(DoseGuidelines.repRange(for: .endurance, role: .main) == RepRange(12, 20))
        #expect(DoseGuidelines.repRange(for: .endurance, role: .accessory) == RepRange(15, 25))
        #expect(DoseGuidelines.repRange(for: .strength, role: .rehab) == RepRange(10, 15))
    }

    @Test func effortTargets() {
        #expect(DoseGuidelines.effort(for: .muscleGain, role: .main) == RIRTarget(0, 3))
        #expect(DoseGuidelines.effort(for: .strength, role: .main) == RIRTarget(1, 3))
        #expect(DoseGuidelines.effort(for: .returnFromInjury, role: .main) == RIRTarget(2, 3))
        #expect(DoseGuidelines.effort(for: .strength, role: .rehab) == RIRTarget(3, 5))
    }

    @Test(arguments: [
        (ExperienceLevel.beginner, 6...10),
        (.intermediate, 10...14),
        (.advanced, 12...20),
    ])
    func weeklySetRanges(experience: ExperienceLevel, expected: ClosedRange<Int>) {
        #expect(DoseGuidelines.weeklySetRange(for: experience) == expected)
    }

    @Test func startingWeeklySets() {
        #expect(DoseGuidelines.startingWeeklySets(for: AthleteProfile(age: 25, experience: .beginner, primaryGoal: .strength)) == 6)
        #expect(DoseGuidelines.startingWeeklySets(for: adult) == 12)
        // Older adults start at the bottom of their range, regardless of experience.
        #expect(DoseGuidelines.startingWeeklySets(for: AthleteProfile(age: 58, experience: .advanced, primaryGoal: .strength)) == 12)
    }

    @Test func olderAdultsGetLongerRest() {
        let young = DoseGuidelines.startingDose(for: adult, role: .main)
        let older = DoseGuidelines.startingDose(for: AthleteProfile(age: 62, experience: .intermediate, primaryGoal: .muscleGain), role: .main)
        #expect(older.restSeconds == young.restSeconds + 30)
    }

    @Test func balanceWorkFrom65() {
        #expect(!AthleteProfile(age: 64, experience: .beginner, primaryGoal: .generalHealth).needsBalanceWork)
        #expect(AthleteProfile(age: 65, experience: .beginner, primaryGoal: .generalHealth).needsBalanceWork)
    }

    @Test func rirTargetCapsWhenEased() {
        #expect(RIRTarget(3, 5).easier(by: 2) == RIRTarget(5, 5))
    }
}

// MARK: - Progression

@Suite("Double progression")
struct ProgressionTests {
    let dose = Dose(sets: 3, reps: RepRange(6, 12), effort: RIRTarget(1, 3), restSeconds: 120, loadKg: 100)

    @Test func incrementsByEquipment() {
        let increments = LoadIncrements.standard
        #expect(increments.increment(for: exercise("barbell-back-squat")) == 2.5)
        #expect(increments.increment(for: exercise("goblet-squat")) == 2)
        #expect(increments.increment(for: exercise("kettlebell-swing")) == 4)
        #expect(increments.increment(for: exercise("leg-press")) == 2.5)
        #expect(increments.increment(for: exercise("lat-pulldown")) == 2.5)
        #expect(increments.increment(for: exercise("push-up")) == 0)
        #expect(increments.increment(for: exercise("band-pull-apart")) == 0)
    }

    @Test func allSetsAtTopIncreasesLoad() {
        let sets = Array(repeating: LoggedSet(loadKg: 100, reps: 12, rir: 2), count: 3)
        #expect(Progression.decide(logged: sets, dose: dose, increment: 2.5) == .increaseLoad(to: 102.5))
    }

    @Test func topRepsButHarderThanTargetKeepsLoad() {
        let sets = Array(repeating: LoggedSet(loadKg: 100, reps: 12, rir: 0), count: 3)
        #expect(Progression.decide(logged: sets, dose: dose, increment: 2.5) == .keepLoad(100))
    }

    @Test func withinRangeKeepsLoad() {
        let sets = [LoggedSet(loadKg: 100, reps: 12), LoggedSet(loadKg: 100, reps: 10), LoggedSet(loadKg: 100, reps: 9)]
        #expect(Progression.decide(logged: sets, dose: dose, increment: 2.5) == .keepLoad(100))
    }

    @Test func mostSetsBelowRangeDecreasesLoad() {
        let sets = [LoggedSet(loadKg: 100, reps: 5), LoggedSet(loadKg: 100, reps: 4), LoggedSet(loadKg: 100, reps: 8)]
        #expect(Progression.decide(logged: sets, dose: dose, increment: 2.5) == .decreaseLoad(to: 97.5))
    }

    @Test func bodyweightAdvancesToHarderVariation() {
        let pushUp = exercise("push-up")
        let sets = Array(repeating: LoggedSet(loadKg: 0, reps: 12, rir: 2), count: 3)
        let decision = Progression.decide(logged: sets, dose: dose, increment: 0, harderVariation: pushUp.progressions.first)
        #expect(decision == .advanceVariation(to: "dips"))
    }

    @Test func noSetsMeansNoData() {
        #expect(Progression.decide(logged: [], dose: dose, increment: 2.5) == .noData)
    }

    @Test func inSessionAdjustment() {
        #expect(Progression.nextSetLoad(after: LoggedSet(loadKg: 100, reps: 12, rir: 6), dose: dose, increment: 2.5) == 102.5)
        #expect(Progression.nextSetLoad(after: LoggedSet(loadKg: 100, reps: 5, rir: 0), dose: dose, increment: 2.5) == 97.5)
        #expect(Progression.nextSetLoad(after: LoggedSet(loadKg: 100, reps: 8, rir: 2), dose: dose, increment: 2.5) == 100)
        #expect(Progression.nextSetLoad(after: LoggedSet(loadKg: 0, reps: 30, rir: 6), dose: dose, increment: 0) == 0)
    }

    @Test func rounding() {
        #expect(Progression.roundToIncrement(101.2, increment: 2.5) == 100)
        #expect(Progression.roundToIncrement(101.3, increment: 2.5) == 102.5)
        #expect(Progression.roundDownToIncrement(91, increment: 2.5) == 90)
        #expect(Progression.roundDownToIncrement(90, increment: 2.5) == 90)
        #expect(Progression.roundToIncrement(7.3, increment: 0) == 7.3)
    }

    @Test func estimatedOneRepMaxCountsRepsInReserve() {
        #expect(LoggedSet(loadKg: 100, reps: 1).estimatedOneRepMax == 100)
        #expect(abs(LoggedSet(loadKg: 100, reps: 8, rir: 2).estimatedOneRepMax - 133.33) < 0.01)
    }

    @Test func plateauDetection() {
        #expect(Progression.isPlateaued(sessionBests: [100, 105, 104, 105, 105.5]))
        #expect(!Progression.isPlateaued(sessionBests: [100, 102, 104, 106]))
        #expect(!Progression.isPlateaued(sessionBests: [100, 100, 100]))
    }

    @Test(arguments: [(3, 1.0), (7, 1.0), (8, 0.9), (14, 0.9), (20, 0.85), (28, 0.75), (90, 0.75)])
    func returnFromBreak(daysOff: Int, factor: Double) {
        #expect(Progression.returnFactor(daysOff: daysOff) == factor)
    }

    @Test func returnLoadRoundsDown() {
        #expect(Progression.returnLoad(previous: 100, daysOff: 10, increment: 2.5) == 90)
        #expect(Progression.returnLoad(previous: 61, daysOff: 30, increment: 2.5) == 45)
    }
}

// MARK: - Readiness and deloads

@Suite("Readiness and deloads")
struct ReadinessTests {
    let dose = Dose(sets: 4, reps: RepRange(6, 12), effort: RIRTarget(1, 3), restSeconds: 120, loadKg: 100)

    @Test func readinessLevels() {
        #expect(ReadinessCheck(sleep: 5, energy: 5, soreness: 1, stress: 1).level == .good)
        #expect(ReadinessCheck(sleep: 2, energy: 3, soreness: 3, stress: 3).level == .reduced)
        #expect(ReadinessCheck(sleep: 1, energy: 1, soreness: 5, stress: 5).level == .poor)
        #expect(ReadinessCheck(sleep: 9, energy: 0, soreness: 1, stress: 1).score == 16)
    }

    @Test func readinessAdjustsDose() {
        #expect(ReadinessLevel.good.adjust(dose) == dose)

        let reduced = ReadinessLevel.reduced.adjust(dose)
        #expect(reduced.sets == 4)
        #expect(reduced.effort == RIRTarget(2, 4))

        let poor = ReadinessLevel.poor.adjust(dose)
        #expect(poor.sets == 3)
        #expect(poor.effort == RIRTarget(3, 5))
        #expect(poor.loadKg == 100)
    }

    @Test func deloadDueOnSchedule() {
        #expect(!DeloadPolicy.isDeloadDue(weeksSinceLastDeload: 3, recentReadiness: [.good, .good, .good]))
        #expect(!DeloadPolicy.isDeloadDue(weeksSinceLastDeload: 5, recentReadiness: [.good, .good, .good]))
        #expect(DeloadPolicy.isDeloadDue(weeksSinceLastDeload: 6, recentReadiness: [.good]))
        #expect(DeloadPolicy.isDeloadDue(weeksSinceLastDeload: 4, recentReadiness: [.good, .poor, .good]))
    }

    @Test func deloadComesEarlyWhenReadinessTrendsDown() {
        let low: [ReadinessLevel] = [.reduced, .poor, .reduced, .good]
        #expect(DeloadPolicy.isDeloadDue(weeksSinceLastDeload: 2, recentReadiness: low))
        #expect(!DeloadPolicy.isDeloadDue(weeksSinceLastDeload: 1, recentReadiness: low))
        #expect(!DeloadPolicy.isTrendingDown([.poor, .poor]))
    }

    @Test func deloadHalvesSetsAndKeepsLoad() {
        let deload = DeloadPolicy.apply(to: dose)
        #expect(deload.sets == 2)
        #expect(deload.effort == RIRTarget(2, 4))
        #expect(deload.loadKg == 100)
        #expect(DeloadPolicy.apply(to: Dose(sets: 3, reps: RepRange(8, 12), effort: RIRTarget(1, 3), restSeconds: 60)).sets == 2)
        #expect(DeloadPolicy.apply(to: Dose(sets: 1, reps: RepRange(8, 12), effort: RIRTarget(1, 3), restSeconds: 60)).sets == 1)
    }
}

// MARK: - Pain monitoring

@Suite("Pain monitoring")
struct PainMonitorTests {
    @Test func lowPainContinuesThenProgresses() {
        #expect(PainMonitor.decide(during: 2) == .continueAsIs)
        #expect(PainMonitor.decide(during: 3, previousLowPainSessions: 1) == .progress)
    }

    @Test func moderatePainRegresses() {
        #expect(PainMonitor.decide(during: 4) == .regress)
        #expect(PainMonitor.decide(during: 5, previousLowPainSessions: 5) == .regress)
    }

    @Test func worseNextDayRegresses() {
        #expect(PainMonitor.decide(during: 2, nextDay: 5, baseline: 2) == .regress)
        #expect(PainMonitor.decide(during: 2, nextDay: 3) == .continueAsIs)
        #expect(PainMonitor.decide(during: 2, nextDay: 4) == .regress)
    }

    @Test func highOrSharpPainStops() {
        #expect(PainMonitor.decide(during: 6) == .stop)
        #expect(PainMonitor.decide(during: 1, isSharpOrWorsening: true) == .stop)
        #expect(PainMonitor.decide(during: 42) == .stop)
    }
}

// MARK: - Safety boundaries

@Suite("Safety boundaries")
struct SafetyBoundaryTests {
    @Test func acuteRegionExcludesExercisesThatLoadIt() {
        let shoulder = [condition(.shoulder, .acute)]
        #expect(SafetyBoundaries.blockingAcuteCondition(for: exercise("barbell-overhead-press"), conditions: shoulder) != nil)
        #expect(SafetyBoundaries.blockingAcuteCondition(for: exercise("goblet-squat"), conditions: shoulder) == nil)
    }

    @Test func rehabExercisesForTheRegionAreAllowed() {
        let shoulder = [condition(.shoulder, .acute)]
        let rehab = exercise("isometric-external-rotation")
        #expect(SafetyBoundaries.blockingAcuteCondition(for: rehab, conditions: shoulder) == nil)
        #expect(SafetyBoundaries.exceededRegion(for: rehab, conditions: shoulder) == nil)
    }

    @Test func resolvedConditionsDontRestrict() {
        let resolved = [condition(.shoulder, .resolved)]
        #expect(SafetyBoundaries.loadLimits(for: resolved).isEmpty)
        #expect(SafetyBoundaries.volumeFactor(for: exercise("barbell-overhead-press"), conditions: resolved) == 1)
    }

    @Test func loadLimitsByStatusAndPain() {
        let limits = SafetyBoundaries.loadLimits(for: [
            condition(.knee, .acute),
            condition(.shoulder, .recovering, severity: 5),
            condition(.lowerBack, .recovering, severity: 2),
        ])
        #expect(limits.count == 3)
        #expect(limits[.knee] == .some(nil))
        #expect(limits[.shoulder] == .some(.low))
        #expect(limits[.lowerBack] == .some(.moderate))
    }

    @Test func strictestLimitWinsForTheSameRegion() {
        let limits = SafetyBoundaries.loadLimits(for: [
            condition(.knee, .recovering, severity: 2),
            condition(.knee, .recovering, severity: 6),
        ])
        #expect(limits[.knee] == .some(.low))
    }

    @Test func painfulRecoveringRegionExcludesModerateLoad() {
        let shoulder = [condition(.shoulder, .recovering, severity: 5)]
        #expect(SafetyBoundaries.exceededRegion(for: exercise("dumbbell-bench-press"), conditions: shoulder) == .shoulder)
        #expect(SafetyBoundaries.exceededRegion(for: exercise("one-arm-dumbbell-row"), conditions: shoulder) == nil)
    }

    @Test func recoveringRegionCutsVolume() {
        let shoulder = [condition(.shoulder, .recovering, severity: 2)]
        #expect(SafetyBoundaries.volumeFactor(for: exercise("dumbbell-bench-press"), conditions: shoulder) == 0.6)
        #expect(SafetyBoundaries.volumeFactor(for: exercise("face-pull"), conditions: shoulder) == 1)
        #expect(SafetyBoundaries.volumeFactor(for: exercise("goblet-squat"), conditions: shoulder) == 1)
    }

    @Test func neverRaiseLoadAndSetsTogether() {
        let before = Dose(sets: 3, reps: RepRange(6, 12), effort: RIRTarget(1, 3), restSeconds: 120, loadKg: 100)
        var both = before
        both.sets = 4
        both.loadKg = 102.5
        #expect(SafetyBoundaries.limitingWeeklyChange(from: before, to: both).sets == 3)

        var setsOnly = before
        setsOnly.sets = 4
        #expect(SafetyBoundaries.limitingWeeklyChange(from: before, to: setsOnly).sets == 4)
    }

    @Test func weeklyVolumeProgressionStaysInRange() {
        #expect(WeeklyVolume.next(current: 10, isProgressing: true, readiness: [.good], experience: .intermediate) == 11)
        #expect(WeeklyVolume.next(current: 14, isProgressing: true, readiness: [.good], experience: .intermediate) == 14)
        #expect(WeeklyVolume.next(current: 12, isProgressing: false, readiness: [.good], experience: .intermediate) == 12)
        #expect(WeeklyVolume.next(current: 12, isProgressing: true, readiness: [.poor, .reduced, .poor], experience: .intermediate) == 12)
        #expect(WeeklyVolume.next(current: 3, isProgressing: false, readiness: [], experience: .intermediate) == 10)
    }
}

// MARK: - Prescriber

@Suite("Prescriber")
struct PrescriberTests {
    let squat = exercise("barbell-back-squat")

    @Test func pausedTrainingPrescribesNothing() {
        let context = SessionContext(profile: adult, isPaused: true)
        #expect(Prescriber.prescribe(squat, role: .main, context: context) == .excluded(.trainingPaused))
    }

    @Test func newExerciseStartsWithCalibration() throws {
        let dose = try #require(Prescriber.prescribe(squat, role: .main, context: SessionContext(profile: adult)).dose)
        #expect(dose.isCalibration)
        #expect(dose.effort == DoseGuidelines.calibrationEffort)
        #expect(dose.loadKg == nil)
        #expect(dose.sets == 4)
        #expect(dose.reps == RepRange(6, 12))
    }

    @Test func afterCalibrationUsesLastLoad() throws {
        let history = ExerciseHistory(lastLoadKg: 100, daysSinceLastTrained: 3, completedSessions: 5)
        let dose = try #require(Prescriber.prescribe(squat, role: .main, history: history, context: SessionContext(profile: adult)).dose)
        #expect(!dose.isCalibration)
        #expect(dose.loadKg == 100)
        #expect(dose.effort == RIRTarget(0, 3))
    }

    @Test func returningFromABreakLowersTheLoad() throws {
        let history = ExerciseHistory(lastLoadKg: 100, daysSinceLastTrained: 35, completedSessions: 5)
        let dose = try #require(Prescriber.prescribe(squat, role: .main, history: history, context: SessionContext(profile: adult)).dose)
        #expect(dose.loadKg == 75)
    }

    @Test func bodyweightExercisesHaveNoLoadOrCalibration() throws {
        let dose = try #require(Prescriber.prescribe(exercise("push-up"), role: .accessory, context: SessionContext(profile: adult)).dose)
        #expect(dose.loadKg == nil)
        #expect(!dose.isCalibration)
    }

    @Test func acuteConditionExcludes() {
        let context = SessionContext(profile: adult, conditions: [condition(.knee, .acute)])
        #expect(Prescriber.prescribe(squat, role: .main, context: context) == .excluded(.acuteCondition(.knee)))
        if case .excluded = Prescriber.prescribe(exercise("wall-sit"), role: .rehab, context: context) {
            Issue.record("A knee rehab exercise should be allowed with an acute knee")
        }
    }

    @Test func jointLimitExcludes() {
        let context = SessionContext(profile: adult, conditions: [condition(.shoulder, .recovering, severity: 6)])
        #expect(Prescriber.prescribe(exercise("dumbbell-bench-press"), role: .main, context: context) == .excluded(.exceedsJointLoadLimit(.shoulder)))
    }

    @Test func recoveringConditionCutsSets() throws {
        let context = SessionContext(profile: adult, conditions: [condition(.shoulder, .recovering, severity: 2)])
        let dose = try #require(Prescriber.prescribe(exercise("dumbbell-bench-press"), role: .main, context: context).dose)
        #expect(dose.sets == 2)
    }

    @Test func deloadAndPoorReadinessStack() throws {
        let history = ExerciseHistory(lastLoadKg: 100, daysSinceLastTrained: 2, completedSessions: 8)
        let context = SessionContext(profile: adult, readiness: .poor, isDeloadWeek: true)
        let dose = try #require(Prescriber.prescribe(squat, role: .main, history: history, context: context).dose)
        // 4 sets -> deload 2 -> poor readiness 70% rounds to 1.
        #expect(dose.sets == 1)
        #expect(dose.effort == RIRTarget(3, 5))
        #expect(dose.loadKg == 100)
    }
}
