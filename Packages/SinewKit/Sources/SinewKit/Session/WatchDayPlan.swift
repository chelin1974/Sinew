import Foundation

/// Today's session as the Apple Watch shows it outside a session, on the watch face
/// complication: what it trains and whether it's done. The phone works it out and sends it in
/// the WatchConnectivity application context. See docs/SPEC.md section 3.10.
public struct WatchDayPlan: Codable, Sendable, Hashable {
    public enum Status: String, Codable, Sendable, Hashable {
        /// A session is planned and not started.
        case planned
        case inProgress
        case done
        case restDay
        /// Sinew can't plan yet: the profile or the gym is missing on the phone.
        case notReady
    }

    /// The day the plan is for. On any other day the watch shows nothing planned.
    public var day: CalendarDay
    public var status: Status
    /// What the session trains, for example "Full body" or "Push".
    public var title: String?
    public var exerciseCount: Int

    public init(day: CalendarDay, status: Status, title: String? = nil, exerciseCount: Int = 0) {
        self.day = day
        self.status = status
        self.title = title
        self.exerciseCount = exerciseCount
    }

    /// The application-context key.
    public static let contextKey = "dayPlan"

    /// Two lines for the complication: "Full body" and "6 exercises", "In progress" or "Done".
    /// A plan for another day says nothing about today.
    public func lines(on date: Date, calendar: Calendar = .current) -> (headline: String, detail: String?) {
        guard CalendarDay(date, calendar: calendar) == day else { return ("Sinew", nil) }
        let title = title ?? "Session"
        switch status {
        case .planned: return (title, exerciseCount == 1 ? "1 exercise" : "\(exerciseCount) exercises")
        case .inProgress: return (title, "In progress")
        case .done: return (title, "Done")
        case .restDay: return ("Rest day", nil)
        case .notReady: return ("Sinew", "Set up on iPhone")
        }
    }

    /// One short line, for the inline complication: "Full body", "Full body done" or "Rest day".
    public func inlineText(on date: Date, calendar: Calendar = .current) -> String {
        let (headline, _) = lines(on: date, calendar: calendar)
        return status == .done && CalendarDay(date, calendar: calendar) == day ? "\(headline) done" : headline
    }

    public var data: Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    public init?(data: Data) {
        guard let plan = try? JSONDecoder().decode(WatchDayPlan.self, from: data) else { return nil }
        self = plan
    }

    /// The plan in a received context, or nil if it doesn't have one.
    public static func plan(in context: [String: Any]) -> WatchDayPlan? {
        (context[contextKey] as? Data).flatMap(WatchDayPlan.init(data:))
    }
}

/// What the watch needs from the user's profile: their age, for heart-rate zones.
public enum WatchProfile {
    public static let ageKey = "age"

    /// The context value: the age, or 0 when it isn't known.
    public static func contextValue(age: Int?) -> Int {
        age ?? 0
    }

    /// The age in a received context: `.some(nil)` when the phone doesn't know it, nil when the
    /// context doesn't say.
    public static func age(in context: [String: Any]) -> Int?? {
        guard let value = context[ageKey] as? Int else { return nil }
        return .some(value > 0 ? value : nil)
    }
}
