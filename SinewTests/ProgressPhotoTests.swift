import Foundation
import Testing
import UIKit
@testable import Sinew
import SinewKit

/// A solid-colour test image, `width` by `height` points at scale 1.
@MainActor
private func testImage(width: CGFloat = 300, height: CGFloat = 400, color: UIColor = .systemTeal) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
        color.setFill()
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
}

private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID().uuidString)", isDirectory: true)
}

/// Records what would have been scheduled.
@MainActor
private final class FakeNotifications: NotificationScheduling {
    var allow = true
    var scheduled: [String: DateComponents] = [:]
    var permissionRequests = 0

    func requestAuthorization() async -> Bool {
        permissionRequests += 1
        return allow
    }

    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool {
        scheduled[identifier] = components
        return true
    }

    func cancel(identifier: String) {
        scheduled[identifier] = nil
    }
}

@Suite("Photo vault")
@MainActor
struct PhotoVaultTests {
    @Test func savesAndReloadsCheckIns() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let vault = PhotoVault(directory: directory)
        let checkIn = try vault.add(
            photos: [.front: testImage(), .back: testImage()],
            measurements: BodyMeasurements(weightKg: 80),
            takenAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        #expect(checkIn.poses == [.front, .back])

        let reloaded = PhotoVault(directory: directory)
        #expect(reloaded.checkIns == [checkIn])
        #expect(reloaded.image(checkIn.id, .front) != nil)
        #expect(reloaded.image(checkIn.id, .side) == nil)
        #expect(reloaded.thumbnail(checkIn.id, .back) != nil)
    }

    @Test func keepsTheFolderOutOfBackups() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = PhotoVault(directory: directory)
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func newestFirst() throws {
        let vault = PhotoVault(directory: nil)
        let old = try vault.add(photos: [.front: testImage()], measurements: .init(), takenAt: Date(timeIntervalSince1970: 1_000))
        let new = try vault.add(photos: [.front: testImage()], measurements: .init(), takenAt: Date(timeIntervalSince1970: 2_000))
        #expect(vault.checkIns.map(\.id) == [new.id, old.id])
        #expect(vault.latest?.id == new.id)
    }

    @Test func rejectsEmptyOrImplausibleCheckIns() {
        let vault = PhotoVault(directory: nil)
        #expect(throws: PhotoVault.VaultError.noPhotos) {
            try vault.add(photos: [:], measurements: .init())
        }
        #expect(throws: PhotoVault.VaultError.invalidMeasurements) {
            try vault.add(photos: [.front: testImage()], measurements: BodyMeasurements(weightKg: 900))
        }
        #expect(vault.checkIns.isEmpty)
    }

    @Test func deletingRemovesPhotos() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let vault = PhotoVault(directory: directory)
        let checkIn = try vault.add(photos: [.front: testImage()], measurements: .init())
        let folder = directory.appendingPathComponent(checkIn.id.uuidString)
        #expect(FileManager.default.fileExists(atPath: folder.path))

        vault.delete(checkIn.id)
        #expect(vault.checkIns.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(PhotoVault(directory: directory).checkIns.isEmpty)
    }

    @Test func scheduleIsSaved() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vault = PhotoVault(directory: directory)
        vault.updateSchedule { $0.setInterval(weeks: 6) }
        #expect(PhotoVault(directory: directory).schedule.intervalWeeks == 6)
    }

    @Test func downscalesLargePhotos() throws {
        let large = testImage(width: 3000, height: 4000)
        let data = try #require(PhotoVault.encode(large))
        let decoded = try #require(UIImage(data: data))
        #expect(max(decoded.size.width, decoded.size.height) * decoded.scale == PhotoVault.maxPixelSize)
        #expect(decoded.size.width / decoded.size.height == 0.75)
    }

    @Test func keepsSmallPhotosTheirSize() throws {
        let data = try #require(PhotoVault.encode(testImage(width: 300, height: 400)))
        let decoded = try #require(UIImage(data: data))
        #expect(decoded.size.width * decoded.scale == 300)
    }
}

@Suite("Check-in reminders")
@MainActor
struct CheckInReminderTests {
    @Test func schedulesTheNextDueDate() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let notifications = FakeNotifications()
        let reminders = CheckInReminders(notifications: notifications, calendar: calendar)
        let last = CalendarDay("2026-12-07")!.startDate(in: calendar).addingTimeInterval(12 * 3600)
        let schedule = CheckInSchedule(intervalWeeks: 2, remindersEnabled: true)

        let date = await reminders.reschedule(schedule, lastCheckIn: last, now: last)
        #expect(date == CalendarDay("2026-12-21")!.startDate(in: calendar).addingTimeInterval(9 * 3600))
        let components = try #require(notifications.scheduled[CheckInReminders.identifier])
        #expect(components.year == 2026 && components.month == 12 && components.day == 21 && components.hour == 9)
    }

    @Test func turningRemindersOffCancels() async {
        let notifications = FakeNotifications()
        let reminders = CheckInReminders(notifications: notifications)
        await reminders.reschedule(CheckInSchedule(remindersEnabled: true), lastCheckIn: Date())
        #expect(notifications.scheduled.count == 1)
        await reminders.reschedule(CheckInSchedule(remindersEnabled: false), lastCheckIn: Date())
        #expect(notifications.scheduled.isEmpty)
    }

    @Test func reminderTextDoesNotMentionTheBody() {
        let text = (CheckInReminders.title + " " + CheckInReminders.body).lowercased()
        for word in ["body", "weight", "naked", "shirt", "fat"] {
            #expect(!text.contains(word))
        }
    }

    @Test func appTurnsRemindersOnOnlyWithPermission() async throws {
        let notifications = FakeNotifications()
        let model = AppModel.preview(notifications: notifications)
        try await model.saveCheckIn(photos: [.front: testImage()], measurements: .init())

        notifications.allow = false
        #expect(await model.setCheckInRemindersEnabled(true) == false)
        #expect(!model.photoVault.schedule.remindersEnabled)
        #expect(notifications.scheduled.isEmpty)

        notifications.allow = true
        #expect(await model.setCheckInRemindersEnabled(true))
        #expect(model.photoVault.schedule.remindersEnabled)
        #expect(notifications.scheduled[CheckInReminders.identifier] != nil)

        await model.setCheckInRemindersEnabled(false)
        #expect(notifications.scheduled.isEmpty)
        #expect(notifications.permissionRequests == 2, "turning off doesn't ask")
    }

    @Test func newCheckInMovesTheReminder() async throws {
        let notifications = FakeNotifications()
        let model = AppModel.preview(notifications: notifications)
        _ = await model.setCheckInRemindersEnabled(true)
        #expect(notifications.scheduled.isEmpty, "nothing to remind about before the first check-in")

        try await model.saveCheckIn(photos: [.front: testImage()], measurements: .init())
        #expect(notifications.scheduled[CheckInReminders.identifier] != nil)

        let id = try #require(model.photoVault.latest?.id)
        await model.deleteCheckIn(id)
        #expect(notifications.scheduled.isEmpty)
    }
}

@Suite("Body units")
struct BodyUnitsTests {
    @Test func metric() {
        let units = BodyUnits(metric: true)
        #expect(units.parseWeight("82.5") == 82.5)
        #expect(units.parseWeight("") == nil)
        #expect(units.parseWeight("abc") == nil)
        #expect(units.weightUnit == "kg" && units.waistUnit == "cm")
    }

    @Test func imperialConvertsToMetric() throws {
        let units = BodyUnits(metric: false)
        let kg = try #require(units.parseWeight("180"))
        #expect(abs(kg - 81.65) < 0.01)
        let cm = try #require(units.parseWaist("34"))
        #expect(abs(cm - 86.36) < 0.01)
        #expect(abs(units.displayWeight(kg) - 180) < 0.001)
    }

    @Test func changesAreSigned() {
        let units = BodyUnits(metric: true)
        #expect(units.weightChangeText(-2.5).hasPrefix("\u{2212}"))
        #expect(units.weightChangeText(1).hasPrefix("+"))
        #expect(units.weightChangeText(0.01).hasPrefix("±"))
    }
}
