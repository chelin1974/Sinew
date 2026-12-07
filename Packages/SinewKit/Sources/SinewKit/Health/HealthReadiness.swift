import Foundation

/// A value for one calendar day, such as steps or last night's sleep.
public struct DailyValue: Codable, Sendable, Hashable {
    public var day: CalendarDay
    public var value: Double

    public init(day: CalendarDay, value: Double) {
        self.day = day
        self.value = value
    }
}

/// The user's usual level of a measure, from their own recent days. See docs/SPEC.md section 3.10.
public struct PersonalBaseline: Sendable, Hashable {
    public var mean: Double
    public var standardDeviation: Double
    /// How many days it's based on.
    public var days: Int

    /// Days of history the baseline uses.
    public static let window = 30
    /// Fewer days than this and there's no baseline yet.
    public static let minimumDays = 7

    /// The baseline from the `window` days before `day`, not counting `day` itself.
    public static func make(from values: [DailyValue], before day: CalendarDay) -> PersonalBaseline? {
        let history = values
            .filter { $0.day < day && $0.day.days(until: day) <= window }
            .map(\.value)
        guard history.count >= minimumDays else { return nil }
        let mean = history.reduce(0, +) / Double(history.count)
        let variance = history.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(history.count)
        return PersonalBaseline(mean: mean, standardDeviation: variance.squareRoot(), days: history.count)
    }
}

/// How one measure today compares with the user's own usual.
public struct ReadinessSignal: Sendable, Hashable, Identifiable {
    public enum Metric: String, Sendable, Hashable, CaseIterable {
        case sleep
        case restingHeartRate
        case heartRateVariability
    }

    public enum Status: String, Sendable, Hashable {
        /// Better recovered than usual.
        case better
        case usual
        /// Less recovered than usual.
        case worse
    }

    public var metric: Metric
    public var value: Double
    public var baseline: PersonalBaseline
    public var status: Status

    public var id: Metric { metric }

    /// For example "Resting heart rate 61 bpm, usually 55".
    public var description: String {
        switch metric {
        case .sleep:
            "Slept \(Self.hours(value)), usually \(Self.hours(baseline.mean))"
        case .restingHeartRate:
            "Resting heart rate \(Int(value.rounded())) bpm, usually \(Int(baseline.mean.rounded()))"
        case .heartRateVariability:
            "Heart rate variability \(Int(value.rounded())) ms, usually \(Int(baseline.mean.rounded()))"
        }
    }

    private static func hours(_ value: Double) -> String {
        let minutes = Int((value * 60).rounded())
        return "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) min"
    }
}

/// Compares today's sleep, resting heart rate and heart rate variability with the user's
/// own baselines. Never with population norms, and never a diagnosis: it only nudges the
/// readiness check (docs/SPEC.md section 3.6).
public enum ReadinessSignals {
    /// The smallest change that counts, so day-to-day noise doesn't trigger anything.
    public static let minimumSleepChange = 0.75 // hours
    public static let minimumRestingHeartRateChange = 3.0 // bpm
    public static let minimumVariabilityChange = 0.10 // fraction of the usual value

    /// - Parameters:
    ///   - sleep: Hours asleep, keyed by the day the user woke up.
    ///   - restingHeartRate: Daily averages, in bpm.
    ///   - variability: Daily averages of HRV (SDNN), in ms.
    public static func assess(
        sleep: [DailyValue],
        restingHeartRate: [DailyValue],
        variability: [DailyValue],
        on day: CalendarDay
    ) -> [ReadinessSignal] {
        [
            signal(.sleep, sleep, day, higherIsBetter: true) { _ in minimumSleepChange },
            signal(.restingHeartRate, restingHeartRate, day, higherIsBetter: false) { _ in minimumRestingHeartRateChange },
            signal(.heartRateVariability, variability, day, higherIsBetter: true) { $0.mean * minimumVariabilityChange },
        ].compactMap { $0 }
    }

    /// Whether to suggest going a little easier: two or more measures worse than usual.
    public static func suggestsEasierSession(_ signals: [ReadinessSignal]) -> Bool {
        signals.filter { $0.status == .worse }.count >= 2
    }

    private static func signal(
        _ metric: ReadinessSignal.Metric,
        _ values: [DailyValue],
        _ day: CalendarDay,
        higherIsBetter: Bool,
        minimumChange: (PersonalBaseline) -> Double
    ) -> ReadinessSignal? {
        guard let today = values.last(where: { $0.day == day }),
              let baseline = PersonalBaseline.make(from: values, before: day)
        else { return nil }
        let threshold = max(minimumChange(baseline), baseline.standardDeviation)
        let difference = today.value - baseline.mean
        let status: ReadinessSignal.Status
        if abs(difference) < threshold {
            status = .usual
        } else {
            status = (difference > 0) == higherIsBetter ? .better : .worse
        }
        return ReadinessSignal(metric: metric, value: today.value, baseline: baseline, status: status)
    }
}

/// Sleep from Apple Health, which can hold overlapping records from the iPhone, the watch
/// and other apps for the same night.
public enum SleepNights {
    /// Hours asleep per night, keyed by the day the user woke up. Overlapping intervals are
    /// counted once. An interval belongs to the day it ends on, counting anything that
    /// starts after midday as the next night (a late nap counts towards that night).
    public static func hours(asleep intervals: [DateInterval], calendar: Calendar = .current) -> [DailyValue] {
        var byNight: [CalendarDay: [DateInterval]] = [:]
        for interval in intervals where interval.duration > 0 {
            let night = CalendarDay(interval.start.addingTimeInterval(12 * 3600), calendar: calendar)
            byNight[night, default: []].append(interval)
        }
        return byNight
            .map { night, intervals in DailyValue(day: night, value: mergedDuration(intervals) / 3600) }
            .sorted { $0.day < $1.day }
    }

    /// Total time covered by `intervals`, counting overlaps once.
    static func mergedDuration(_ intervals: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var current: DateInterval?
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let open = current, interval.start <= open.end {
                current = DateInterval(start: open.start, end: max(open.end, interval.end))
            } else {
                total += current?.duration ?? 0
                current = interval
            }
        }
        return total + (current?.duration ?? 0)
    }
}
