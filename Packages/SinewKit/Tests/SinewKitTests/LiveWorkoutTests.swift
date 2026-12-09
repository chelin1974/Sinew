import Foundation
import Testing
@testable import SinewKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)

@Suite("Rest timer")
struct RestTimerTests {
    @Test func isIdleUntilStarted() {
        let timer = RestTimer()
        #expect(!timer.isRunning)
        #expect(timer.remaining(at: start) == nil)
        #expect(timer.progress(at: start) == nil)
        #expect(!timer.isFinished(at: start))
    }

    @Test func countsDownFromTheStart() {
        var timer = RestTimer(duration: 90)
        timer.start(at: start)
        #expect(timer.remaining(at: start) == 90)
        #expect(timer.remaining(at: start + 30) == 60)
        #expect(timer.progress(at: start + 45) == 0.5)
        #expect(timer.endsAt == start + 90)
    }

    @Test func finishesAndNeverGoesNegative() {
        var timer = RestTimer(duration: 60)
        timer.start(at: start)
        #expect(!timer.isFinished(at: start + 59))
        #expect(timer.isFinished(at: start + 60))
        #expect(timer.remaining(at: start + 500) == 0)
        #expect(timer.progress(at: start + 500) == 1)
    }

    @Test func startCanChangeTheLength() {
        var timer = RestTimer(duration: 60)
        timer.start(at: start, duration: 180)
        #expect(timer.duration == 180)
        #expect(timer.remaining(at: start + 60) == 120)
    }

    @Test func extendsAndShortensButNotBelowZero() {
        var timer = RestTimer(duration: 60)
        timer.extend(by: 30)
        #expect(timer.duration == 60, "Extending does nothing while stopped")
        timer.start(at: start)
        timer.extend(by: 30)
        #expect(timer.remaining(at: start) == 90)
        timer.extend(by: -500)
        #expect(timer.duration == 0)
        #expect(timer.isFinished(at: start))
    }

    @Test func stopClearsIt() {
        var timer = RestTimer()
        timer.start(at: start)
        timer.stop()
        #expect(!timer.isRunning)
        #expect(timer.remaining(at: start) == nil)
    }

    @Test func negativeLengthsBecomeZero() {
        #expect(RestTimer(duration: -5).duration == 0)
    }

    @Test func zeroLengthIsDoneAtOnce() {
        var timer = RestTimer(duration: 0)
        timer.start(at: start)
        #expect(timer.progress(at: start) == 1)
    }

    @Test func presetsIncludeTheDefault() {
        #expect(RestTimer.presets.contains(RestTimer.defaultDuration))
    }
}

@Suite("Heart rate zones")
struct HeartRateZoneTests {
    @Test func estimatesMaximumFromAge() throws {
        let zones = try #require(HeartRateZones(age: 40))
        #expect(zones.maximum == 180)
    }

    @Test func refusesUnlikelyAges() {
        #expect(HeartRateZones(age: 5) == nil)
        #expect(HeartRateZones(age: 120) == nil)
    }

    @Test func placesHeartRatesInZones() {
        let zones = HeartRateZones(maximum: 200)
        #expect(zones.zone(for: 80) == nil)
        #expect(zones.zone(for: 100) == 1)
        #expect(zones.zone(for: 119) == 1)
        #expect(zones.zone(for: 120) == 2)
        #expect(zones.zone(for: 150) == 3)
        #expect(zones.zone(for: 170) == 4)
        #expect(zones.zone(for: 185) == 5)
        #expect(zones.zone(for: 230) == 5)
    }

    @Test func labelsTheZone() {
        let zones = HeartRateZones(maximum: 200)
        #expect(zones.label(for: 150) == "Zone 3")
        #expect(zones.label(for: 80) == nil)
    }

    @Test func zeroMaximumHasNoZones() {
        #expect(HeartRateZones(maximum: 0).zone(for: 120) == nil)
    }
}

@Suite("Workout formatting")
struct WorkoutFormatTests {
    @Test func formatsElapsedTime() {
        #expect(WorkoutFormat.elapsed(0) == "0:00")
        #expect(WorkoutFormat.elapsed(5.9) == "0:05")
        #expect(WorkoutFormat.elapsed(245) == "4:05")
        #expect(WorkoutFormat.elapsed(3725) == "1:02:05")
        #expect(WorkoutFormat.elapsed(-3) == "0:00")
    }

    @Test func roundsCountdownsUp() {
        #expect(WorkoutFormat.countdown(0.2) == "0:01")
        #expect(WorkoutFormat.countdown(59.5) == "1:00")
        #expect(WorkoutFormat.countdown(0) == "0:00")
        #expect(WorkoutFormat.countdown(-1) == "0:00")
    }

    @Test func summarisesWhatWasMeasured() {
        let full = WorkoutSummary(duration: 2730, activeEnergyKcal: 211.6, averageHeartRate: 118.4)
        #expect(full.lines == ["Time 45:30", "212 kcal active", "Average 118 bpm"])
        #expect(WorkoutSummary(duration: 60).lines == ["Time 1:00"])
    }
}
