import Foundation

/// How often the user takes progress photos, and when to remind them. See docs/SPEC.md section 3.7.
public struct CheckInSchedule: Codable, Sendable, Hashable {
    public static let intervalRange = 2...8
    public static let defaultInterval = 4
    public static let defaultReminderHour = 9

    /// Weeks between check-ins.
    public private(set) var intervalWeeks: Int
    public var remindersEnabled: Bool
    /// Hour of the day (0–23) the reminder goes out on the due day.
    public private(set) var reminderHour: Int

    public init(
        intervalWeeks: Int = CheckInSchedule.defaultInterval,
        remindersEnabled: Bool = false,
        reminderHour: Int = CheckInSchedule.defaultReminderHour
    ) {
        self.intervalWeeks = Self.clampInterval(intervalWeeks)
        self.remindersEnabled = remindersEnabled
        self.reminderHour = Self.clampHour(reminderHour)
    }

    private enum CodingKeys: String, CodingKey {
        case intervalWeeks, remindersEnabled, reminderHour
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            intervalWeeks: try container.decode(Int.self, forKey: .intervalWeeks),
            remindersEnabled: try container.decode(Bool.self, forKey: .remindersEnabled),
            reminderHour: try container.decode(Int.self, forKey: .reminderHour)
        )
    }

    public mutating func setInterval(weeks: Int) {
        intervalWeeks = Self.clampInterval(weeks)
    }

    public mutating func setReminderHour(_ hour: Int) {
        reminderHour = Self.clampHour(hour)
    }

    /// The day the next check-in is due: `intervalWeeks` after the last one, at the reminder hour.
    /// Nil before the first check-in, which is due straight away.
    public func nextDue(after lastCheckIn: Date?, calendar: Calendar = .current) -> Date? {
        guard let lastCheckIn else { return nil }
        let day = calendar.startOfDay(for: lastCheckIn)
        guard let due = calendar.date(byAdding: .day, value: intervalWeeks * 7, to: day) else { return nil }
        return calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: due)
    }

    /// Whether a check-in is due at `now`. Always true before the first one.
    public func isDue(after lastCheckIn: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let due = nextDue(after: lastCheckIn, calendar: calendar) else { return true }
        return calendar.startOfDay(for: now) >= calendar.startOfDay(for: due)
    }

    /// Whole days until the next check-in is due: 0 on the day, negative when overdue.
    public func daysUntilDue(after lastCheckIn: Date?, now: Date, calendar: Calendar = .current) -> Int? {
        guard let due = nextDue(after: lastCheckIn, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day
    }

    /// When to send the reminder, or nil for none: reminders are off, there's no check-in
    /// yet, or the due time has already passed (the Progress tab shows that instead).
    public func reminderDate(after lastCheckIn: Date?, now: Date, calendar: Calendar = .current) -> Date? {
        guard remindersEnabled, let due = nextDue(after: lastCheckIn, calendar: calendar), due > now else { return nil }
        return due
    }

    private static func clampInterval(_ weeks: Int) -> Int {
        min(max(weeks, intervalRange.lowerBound), intervalRange.upperBound)
    }

    private static func clampHour(_ hour: Int) -> Int {
        min(max(hour, 0), 23)
    }
}
