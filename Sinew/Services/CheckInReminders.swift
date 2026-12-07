import Foundation
import SinewKit
import UserNotifications

/// Local notifications, behind a protocol so tests can pass a fake.
@MainActor
protocol NotificationScheduling {
    /// Asks permission to send notifications. Returns whether it was granted.
    func requestAuthorization() async -> Bool
    /// Schedules a one-off notification, replacing any pending one with the same identifier.
    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool
    func cancel(identifier: String)
}

/// The real notification centre.
struct SystemNotifications: NotificationScheduling {
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    func cancel(identifier: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}

/// The "photo check-in due" notification (docs/SPEC.md section 3.9).
@MainActor
struct CheckInReminders {
    static let identifier = "photo-check-in-due"
    static let title = "Time for a progress check-in"
    /// Deliberately vague: the lock screen may be visible to others.
    static let body = "Take a few minutes for your photos in Sinew."

    let notifications: any NotificationScheduling
    var calendar: Calendar = .current

    func requestPermission() async -> Bool {
        await notifications.requestAuthorization()
    }

    /// Replaces any pending reminder with one for the next due check-in, if there should be one.
    /// Returns the time it's scheduled for.
    @discardableResult
    func reschedule(_ schedule: CheckInSchedule, lastCheckIn: Date?, now: Date = Date()) async -> Date? {
        notifications.cancel(identifier: Self.identifier)
        guard let date = schedule.reminderDate(after: lastCheckIn, now: now, calendar: calendar) else { return nil }
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let scheduled = await notifications.schedule(
            identifier: Self.identifier, title: Self.title, body: Self.body, at: components
        )
        return scheduled ? date : nil
    }
}
