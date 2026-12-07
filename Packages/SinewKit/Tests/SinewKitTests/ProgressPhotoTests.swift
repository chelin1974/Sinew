import Foundation
import Testing
@testable import SinewKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// Noon UTC on `day`, as "YYYY-MM-DD".
private func date(_ day: String, hour: Int = 12) -> Date {
    CalendarDay(day)!.startDate(in: utc).addingTimeInterval(Double(hour) * 3600)
}

@Suite("Check-in schedule")
struct CheckInScheduleTests {
    @Test func firstCheckInIsDueNow() {
        let schedule = CheckInSchedule()
        #expect(schedule.nextDue(after: nil, calendar: utc) == nil)
        #expect(schedule.isDue(after: nil, now: date("2026-12-07"), calendar: utc))
        #expect(schedule.daysUntilDue(after: nil, now: date("2026-12-07"), calendar: utc) == nil)
    }

    @Test func dueEveryFourWeeksByDefault() {
        let schedule = CheckInSchedule()
        let last = date("2026-12-07", hour: 18)
        #expect(schedule.nextDue(after: last, calendar: utc) == date("2027-01-04", hour: 9))
        #expect(!schedule.isDue(after: last, now: date("2027-01-03", hour: 23), calendar: utc))
        #expect(schedule.isDue(after: last, now: date("2027-01-04", hour: 0), calendar: utc), "due all of the due day")
        #expect(schedule.daysUntilDue(after: last, now: date("2026-12-28"), calendar: utc) == 7)
        #expect(schedule.daysUntilDue(after: last, now: date("2027-01-06"), calendar: utc) == -2)
    }

    @Test(arguments: [(1, 2), (2, 2), (6, 6), (8, 8), (20, 8), (-3, 2)])
    func intervalIsClamped(_ requested: Int, _ expected: Int) {
        #expect(CheckInSchedule(intervalWeeks: requested).intervalWeeks == expected)
        var schedule = CheckInSchedule()
        schedule.setInterval(weeks: requested)
        #expect(schedule.intervalWeeks == expected)
    }

    @Test func reminderHourIsClamped() {
        #expect(CheckInSchedule(reminderHour: 30).reminderHour == 23)
        #expect(CheckInSchedule(reminderHour: -1).reminderHour == 0)
    }

    @Test func reminderOnlyWhenEnabledAndInTheFuture() {
        let last = date("2026-12-07")
        let off = CheckInSchedule(intervalWeeks: 2)
        #expect(off.reminderDate(after: last, now: date("2026-12-08"), calendar: utc) == nil)

        let on = CheckInSchedule(intervalWeeks: 2, remindersEnabled: true, reminderHour: 8)
        #expect(on.reminderDate(after: last, now: date("2026-12-08"), calendar: utc) == date("2026-12-21", hour: 8))
        #expect(on.reminderDate(after: last, now: date("2026-12-21", hour: 10), calendar: utc) == nil, "already past")
        #expect(on.reminderDate(after: nil, now: date("2026-12-08"), calendar: utc) == nil, "no check-in yet")
    }

    @Test func decodingClampsValues() throws {
        let json = #"{"intervalWeeks": 12, "remindersEnabled": true, "reminderHour": 7}"#
        let schedule = try JSONDecoder().decode(CheckInSchedule.self, from: Data(json.utf8))
        #expect(schedule == CheckInSchedule(intervalWeeks: 8, remindersEnabled: true, reminderHour: 7))
        let again = try JSONDecoder().decode(CheckInSchedule.self, from: JSONEncoder().encode(schedule))
        #expect(again == schedule)
    }
}

@Suite("Photo check-ins")
struct PhotoCheckInTests {
    @Test func posesAreOrderedAndUnique() {
        let checkIn = PhotoCheckIn(takenAt: date("2026-12-07"), poses: [.back, .front, .back])
        #expect(checkIn.poses == [.front, .back])
        #expect(checkIn.has(.front) && !checkIn.has(.side))
    }

    @Test func removingAPose() {
        var checkIn = PhotoCheckIn(takenAt: date("2026-12-07"), poses: PhotoPose.allCases)
        checkIn.remove(.side)
        #expect(checkIn.poses == [.front, .back])
    }

    @Test func roundTripsAndToleratesMissingMeasurements() throws {
        let checkIn = PhotoCheckIn(
            takenAt: date("2026-12-07"), poses: [.side, .front],
            measurements: BodyMeasurements(weightKg: 82.5, waistCm: 90)
        )
        let again = try JSONDecoder().decode(PhotoCheckIn.self, from: JSONEncoder().encode(checkIn))
        #expect(again == checkIn)

        let json = #"{"id": "6F9A1C2E-3B4D-4E5F-8A7B-9C0D1E2F3A4B", "takenAt": 0, "poses": ["back", "front"]}"#
        let old = try JSONDecoder().decode(PhotoCheckIn.self, from: Data(json.utf8))
        #expect(old.poses == [.front, .back])
        #expect(old.measurements.isEmpty)
    }

    @Test func measurementChange() {
        let before = BodyMeasurements(weightKg: 85, waistCm: 94)
        let after = BodyMeasurements(weightKg: 82.5, waistCm: nil)
        let change = after.change(since: before)
        #expect(change.weightKg == -2.5)
        #expect(change.waistCm == nil, "only values in both")
    }

    @Test func measurementValidation() {
        #expect(BodyMeasurements().isValid)
        #expect(BodyMeasurements(weightKg: 70, waistCm: 80).isValid)
        #expect(!BodyMeasurements(weightKg: 700).isValid)
        #expect(!BodyMeasurements(waistCm: 5).isValid)
    }

    @Test func instructionsForEveryPose() {
        #expect(PhotoPose.allCases.allSatisfy { !$0.instructions.isEmpty && !$0.displayName.isEmpty })
    }
}

@Suite("Comparing check-ins")
struct CheckInComparisonTests {
    @Test func needsTwoCheckIns() {
        #expect(CheckInComparison.defaultPair([]) == nil)
        #expect(CheckInComparison.defaultPair([PhotoCheckIn(takenAt: date("2026-12-07"), poses: [.front])]) == nil)
    }

    @Test func comparesFirstWithLatest() throws {
        let first = PhotoCheckIn(takenAt: date("2026-10-01"), poses: PhotoPose.allCases)
        let middle = PhotoCheckIn(takenAt: date("2026-11-01"), poses: PhotoPose.allCases)
        let latest = PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front])
        let pair = try #require(CheckInComparison.defaultPair([latest, first, middle]))
        #expect(pair.before == first && pair.after == latest)
    }

    @Test func skipsEarlierCheckInsWithNoPoseInCommon() throws {
        let sideOnly = PhotoCheckIn(takenAt: date("2026-10-01"), poses: [.side])
        let front = PhotoCheckIn(takenAt: date("2026-11-01"), poses: [.front, .back])
        let latest = PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front])
        let pair = try #require(CheckInComparison.defaultPair([sideOnly, front, latest]))
        #expect(pair.before == front)
        #expect(pair.before.commonPoses(with: pair.after) == [.front])
    }

    @Test func ordersAPair() {
        let a = PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front])
        let b = PhotoCheckIn(takenAt: date("2026-10-01"), poses: [.front])
        let pair = CheckInComparison.ordered(a, b)
        #expect(pair.before == b && pair.after == a)
    }
}
