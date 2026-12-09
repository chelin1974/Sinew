import Foundation

/// The rest timer between sets, as the watch shows it. See docs/SPEC.md section 3.10.
///
/// It stores when rest started rather than counting down, so it stays right when the
/// screen sleeps or the app is suspended.
public struct RestTimer: Sendable, Hashable, Codable {
    /// Rest lengths offered on the watch, in seconds.
    public static let presets: [TimeInterval] = [60, 90, 120, 180]
    public static let defaultDuration: TimeInterval = 90

    public private(set) var duration: TimeInterval
    public private(set) var startedAt: Date?

    public init(duration: TimeInterval = RestTimer.defaultDuration) {
        self.duration = max(0, duration)
    }

    public var isRunning: Bool { startedAt != nil }

    /// When rest ends, if it's running.
    public var endsAt: Date? { startedAt?.addingTimeInterval(duration) }

    /// Seconds left, never negative. Nil when not running.
    public func remaining(at now: Date) -> TimeInterval? {
        endsAt.map { max(0, $0.timeIntervalSince(now)) }
    }

    public func isFinished(at now: Date) -> Bool {
        remaining(at: now) == 0
    }

    /// Fraction of the rest done, from 0 to 1. Nil when not running.
    public func progress(at now: Date) -> Double? {
        guard let remaining = remaining(at: now) else { return nil }
        guard duration > 0 else { return 1 }
        return 1 - remaining / duration
    }

    public mutating func start(at now: Date, duration: TimeInterval? = nil) {
        if let duration { self.duration = max(0, duration) }
        startedAt = now
    }

    /// Adds (or with a negative value, removes) time from a running rest.
    public mutating func extend(by seconds: TimeInterval) {
        guard isRunning else { return }
        duration = max(0, duration + seconds)
    }

    public mutating func stop() {
        startedAt = nil
    }
}

/// Heart-rate zones as a share of maximum heart rate. Shown as effort only, never as a
/// warning: Apple's own heart rate notifications cover that (docs/SPEC.md section 3.10).
public struct HeartRateZones: Sendable, Hashable {
    public let maximum: Double

    /// Lower bounds of zones 1–5, as a fraction of maximum.
    public static let lowerBounds: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9]

    public init(maximum: Double) {
        self.maximum = maximum
    }

    /// Zones from an estimated maximum (Tanaka: 208 − 0.7 × age). Nil for ages outside 13–100.
    public init?(age: Int) {
        guard (13...100).contains(age) else { return nil }
        self.init(maximum: 208 - 0.7 * Double(age))
    }

    /// The zone, 1 to 5, or nil below zone 1.
    public func zone(for heartRate: Double) -> Int? {
        guard maximum > 0 else { return nil }
        let fraction = heartRate / maximum
        guard let index = Self.lowerBounds.lastIndex(where: { fraction >= $0 }) else { return nil }
        return index + 1
    }

    /// "Zone 3", or nil below zone 1. Effort only: never a warning.
    public func label(for heartRate: Double) -> String? {
        zone(for: heartRate).map { "Zone \($0)" }
    }
}

/// Text for live workout numbers.
public enum WorkoutFormat {
    /// "4:05", or "1:02:05" from an hour.
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let (hours, minutes, secs) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    /// A countdown: rounded up, so it shows "0:01" until rest is really over.
    public static func countdown(_ seconds: TimeInterval) -> String {
        elapsed(max(0, seconds).rounded(.up))
    }
}

/// What the watch shows when a workout ends.
public struct WorkoutSummary: Sendable, Hashable, Codable {
    public var duration: TimeInterval
    public var activeEnergyKcal: Double?
    public var averageHeartRate: Double?

    public init(duration: TimeInterval, activeEnergyKcal: Double? = nil, averageHeartRate: Double? = nil) {
        self.duration = duration
        self.activeEnergyKcal = activeEnergyKcal
        self.averageHeartRate = averageHeartRate
    }

    /// One line per number, leaving out what wasn't measured.
    public var lines: [String] {
        var lines = ["Time \(WorkoutFormat.elapsed(duration))"]
        if let activeEnergyKcal { lines.append("\(Int(activeEnergyKcal.rounded())) kcal active") }
        if let averageHeartRate { lines.append("Average \(Int(averageHeartRate.rounded())) bpm") }
        return lines
    }
}
