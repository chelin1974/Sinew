import Foundation

/// What the Apple Watch tells the iPhone while it tracks a workout: the active energy burned so
/// far, and the heart rate. The phone records the difference between two reports as a set's
/// calories.
public struct WatchWorkoutReport: Codable, Sendable, Hashable {
    /// Identifies the workout, so energy from different workouts isn't subtracted.
    public var workoutStartedAt: Date
    /// Active energy since the workout started.
    public var activeEnergyKcal: Double
    /// Beats per minute, once the watch has a reading.
    public var heartRate: Double?
    public var reportedAt: Date

    public init(workoutStartedAt: Date, activeEnergyKcal: Double, heartRate: Double? = nil, reportedAt: Date) {
        self.workoutStartedAt = workoutStartedAt
        self.activeEnergyKcal = activeEnergyKcal
        self.heartRate = heartRate
        self.reportedAt = reportedAt
    }

    /// The message key. Empty data means the watch's workout has ended.
    public static let messageKey = "workout"

    /// Reports older than this aren't used: the watch has probably stopped tracking.
    public static let maximumAge: TimeInterval = 60

    public func isCurrent(at now: Date) -> Bool {
        now.timeIntervalSince(reportedAt) <= Self.maximumAge
    }

    public static func messageValue(_ report: WatchWorkoutReport?) -> Data {
        guard let report else { return Data() }
        return (try? JSONEncoder().encode(report)) ?? Data()
    }

    /// The report in a received message: `.some(nil)` when the workout ended, nil when the
    /// message isn't about the workout at all.
    public static func report(in message: [String: Any]) -> WatchWorkoutReport?? {
        guard let data = message[messageKey] as? Data else { return nil }
        guard !data.isEmpty else { return .some(nil) }
        return .some(try? JSONDecoder().decode(WatchWorkoutReport.self, from: data))
    }
}
