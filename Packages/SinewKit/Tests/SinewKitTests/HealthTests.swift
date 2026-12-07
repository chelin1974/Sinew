import Foundation
import Testing
@testable import SinewKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let today = CalendarDay("2026-12-07")!

/// `count` days of `value` ending the day before `today`, plus `todayValue` on `today`.
private func history(_ values: [Double], today todayValue: Double?) -> [DailyValue] {
    var result = values.enumerated().map { index, value in
        DailyValue(day: day(offset: index - values.count), value: value)
    }
    if let todayValue { result.append(DailyValue(day: today, value: todayValue)) }
    return result
}

private func day(offset: Int) -> CalendarDay {
    CalendarDay(utc.date(byAdding: .day, value: offset, to: today.startDate(in: utc))!, calendar: utc)
}

private func time(_ day: String, _ hour: Double) -> Date {
    CalendarDay(day)!.startDate(in: utc).addingTimeInterval(hour * 3600)
}

@Suite("Personal baselines")
struct PersonalBaselineTests {
    @Test func needsAWeekOfHistory() {
        #expect(PersonalBaseline.make(from: history(Array(repeating: 55, count: 6), today: 55), before: today) == nil)
        let baseline = PersonalBaseline.make(from: history(Array(repeating: 55, count: 7), today: 70), before: today)
        #expect(baseline?.mean == 55 && baseline?.days == 7 && baseline?.standardDeviation == 0)
    }

    @Test func usesOnlyTheLastThirtyDaysBeforeToday() {
        let old = (0..<10).map { DailyValue(day: day(offset: -40 - $0), value: 100) }
        let recent = history(Array(repeating: 50, count: 30), today: 999)
        let baseline = PersonalBaseline.make(from: old + recent, before: today)
        #expect(baseline?.mean == 50 && baseline?.days == 30)
    }
}

@Suite("Readiness signals")
struct ReadinessSignalTests {
    private let steadyHeart = history(Array(repeating: 55, count: 14), today: 55)
    private let steadyHRV = history(Array(repeating: 60, count: 14), today: 60)
    private let steadySleep = history(Array(repeating: 7.5, count: 14), today: 7.5)

    @Test func usualDaysAreUsual() {
        let signals = ReadinessSignals.assess(sleep: steadySleep, restingHeartRate: steadyHeart, variability: steadyHRV, on: today)
        #expect(signals.map(\.metric) == [.sleep, .restingHeartRate, .heartRateVariability])
        #expect(signals.allSatisfy { $0.status == .usual })
        #expect(!ReadinessSignals.suggestsEasierSession(signals))
    }

    @Test func smallChangesAreNoise() {
        let signals = ReadinessSignals.assess(
            sleep: history(Array(repeating: 7.5, count: 14), today: 7.0),
            restingHeartRate: history(Array(repeating: 55, count: 14), today: 57),
            variability: history(Array(repeating: 60, count: 14), today: 56),
            on: today
        )
        #expect(signals.allSatisfy { $0.status == .usual })
    }

    @Test func higherRestingHeartRateIsWorseAndHigherHRVIsBetter() {
        let signals = ReadinessSignals.assess(
            sleep: history(Array(repeating: 7.5, count: 14), today: 5.5),
            restingHeartRate: history(Array(repeating: 55, count: 14), today: 62),
            variability: history(Array(repeating: 60, count: 14), today: 70),
            on: today
        )
        #expect(signals.map(\.status) == [.worse, .worse, .better])
        #expect(ReadinessSignals.suggestsEasierSession(signals))
    }

    @Test func noisyBaselinesNeedBiggerChanges() {
        // Resting heart rate that swings ±6 bpm day to day.
        let noisy = history((0..<14).map { $0.isMultiple(of: 2) ? 49 : 61 }, today: 60)
        let signals = ReadinessSignals.assess(sleep: [], restingHeartRate: noisy, variability: [], on: today)
        #expect(signals.map(\.status) == [.usual])
    }

    @Test func skipsMeasuresWithNoValueToday() {
        let signals = ReadinessSignals.assess(
            sleep: history(Array(repeating: 7.5, count: 14), today: nil),
            restingHeartRate: steadyHeart,
            variability: [],
            on: today
        )
        #expect(signals.map(\.metric) == [.restingHeartRate])
    }

    @Test func describesInPlainWords() {
        let signals = ReadinessSignals.assess(
            sleep: history(Array(repeating: 7.5, count: 14), today: 5.25),
            restingHeartRate: history(Array(repeating: 55, count: 14), today: 61.4),
            variability: [],
            on: today
        )
        #expect(signals.map(\.description) == ["Slept 5 h 15 min, usually 7 h 30 min", "Resting heart rate 61 bpm, usually 55"])
    }
}

@Suite("Sleep nights")
struct SleepNightTests {
    @Test func countsOverlappingRecordsOnce() {
        // The watch and the iPhone both recorded the same night, with a gap at 03:00.
        let intervals = [
            DateInterval(start: time("2026-12-06", 23), end: time("2026-12-07", 3)),
            DateInterval(start: time("2026-12-06", 23.5), end: time("2026-12-07", 2)),
            DateInterval(start: time("2026-12-07", 3.5), end: time("2026-12-07", 7)),
        ]
        #expect(SleepNights.hours(asleep: intervals, calendar: utc) == [DailyValue(day: today, value: 7.5)])
    }

    @Test func assignsEachNightToTheMorningAfter() {
        let intervals = [
            DateInterval(start: time("2026-12-05", 22), end: time("2026-12-06", 6)),
            DateInterval(start: time("2026-12-07", 0.5), end: time("2026-12-07", 7.5)),
            DateInterval(start: time("2026-12-07", 14), end: time("2026-12-07", 14.5)), // a nap, counted towards the next night
        ]
        #expect(SleepNights.hours(asleep: intervals, calendar: utc) == [
            DailyValue(day: CalendarDay("2026-12-06")!, value: 8),
            DailyValue(day: today, value: 7),
            DailyValue(day: CalendarDay("2026-12-08")!, value: 0.5),
        ])
    }

    @Test func ignoresEmptyIntervals() {
        #expect(SleepNights.hours(asleep: [DateInterval(start: time("2026-12-07", 1), duration: 0)], calendar: utc).isEmpty)
    }
}

@Suite("Workouts from other apps")
struct ExternalWorkoutTests {
    @Test func countsRecentLegHeavyMinutes() {
        let now = time("2026-12-07", 18)
        let workouts = [
            ExternalWorkout(kind: .running, start: time("2026-12-06", 7), end: time("2026-12-06", 7.75)),
            ExternalWorkout(kind: .swimming, start: time("2026-12-06", 12), end: time("2026-12-06", 13)),
            ExternalWorkout(kind: .cycling, start: time("2026-12-04", 7), end: time("2026-12-04", 9)),
            ExternalWorkout(kind: .hiit, start: time("2026-12-07", 17), end: time("2026-12-07", 17.5)),
        ]
        #expect(workouts[0].minutes == 45)
        #expect(ExternalWorkout.recentLegMinutes(workouts, now: now) == 75)
    }
}

@Suite("Eating-risk screen with Health weights")
struct EatingRiskWeighInTests {
    private func weighIn(_ day: String, _ kg: Double) -> EatingRiskScreen.WeighIn {
        .init(day: CalendarDay(day)!, weightKg: kg)
    }

    @Test func comparesWithAWeighInAtLeastTwoWeeksEarlier() {
        // Daily weights: the latest two are a day apart, so they alone can't show a rate.
        let weighIns = [
            weighIn("2026-11-03", 78), weighIn("2026-11-20", 75),
            weighIn("2026-11-30", 72.2), weighIn("2026-12-01", 72),
        ]
        #expect(EatingRiskScreen.assess(goals: [.fatLoss], heightCm: nil, weighIns: weighIns.shuffled()) == [.rapidWeightLoss])
    }

    @Test func tooShortAHistoryShowsNoRate() {
        let weighIns = [weighIn("2026-11-25", 80), weighIn("2026-12-01", 74)]
        #expect(EatingRiskScreen.assess(goals: [.fatLoss], heightCm: nil, weighIns: weighIns).isEmpty)
    }

    @Test func mergesCheckInsWithHealthWeights() {
        let checkIn = PhotoCheckIn(
            takenAt: time("2026-11-03", 12), poses: [.front], measurements: BodyMeasurements(weightKg: 60)
        )
        let reasons = EatingRiskScreen.assess(
            goals: [.strength], heightCm: 170, checkIns: [checkIn], otherWeighIns: [weighIn("2026-12-01", 50)], calendar: utc
        )
        #expect(reasons == [.veryLowWeight, .rapidWeightLoss])
    }

    @Test func noWeighInsNoReasons() {
        #expect(EatingRiskScreen.assess(goals: [.fatLoss], heightCm: 170, weighIns: []).isEmpty)
    }
}
