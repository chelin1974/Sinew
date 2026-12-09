import Foundation

/// What the Apple Watch app leaves for its watch face complication, which runs in a separate
/// extension: today's plan from the phone and the step count the app last read. They share an
/// app group. See docs/SPEC.md section 3.10.
public struct WatchComplicationStore {
    public static let appGroup = "group.com.chelin1974.sinew"

    private static let dayPlanKey = "complication.dayPlan"
    private static let stepsKey = "complication.steps"
    private static let stepsDayKey = "complication.stepsDay"

    private let defaults: UserDefaults

    /// The app group's store, or `defaults` in tests.
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.appGroup) ?? .standard
    }

    public var dayPlan: WatchDayPlan? {
        defaults.data(forKey: Self.dayPlanKey).flatMap(WatchDayPlan.init(data:))
    }

    public func save(dayPlan: WatchDayPlan) {
        defaults.set(dayPlan.data, forKey: Self.dayPlanKey)
    }

    /// The steps last read for `day`, or nil if none were read that day.
    public func steps(on day: CalendarDay) -> Double? {
        guard defaults.string(forKey: Self.stepsDayKey) == day.description,
              defaults.object(forKey: Self.stepsKey) != nil
        else { return nil }
        return defaults.double(forKey: Self.stepsKey)
    }

    public func save(steps: Double, on day: CalendarDay) {
        defaults.set(steps, forKey: Self.stepsKey)
        defaults.set(day.description, forKey: Self.stepsDayKey)
    }
}
