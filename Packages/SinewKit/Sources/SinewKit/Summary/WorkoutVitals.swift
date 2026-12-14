import Foundation

/// Heart rate over a workout, from the watch's reports.
public struct HeartRateStats: Codable, Sendable, Hashable {
    public var averageBPM: Int
    public var peakBPM: Int
    /// Seconds in heart-rate zones 1 to 5. Time below zone 1 isn't counted.
    public var secondsInZones: [TimeInterval]

    public init(averageBPM: Int, peakBPM: Int, secondsInZones: [TimeInterval]) {
        self.averageBPM = averageBPM
        self.peakBPM = peakBPM
        self.secondsInZones = secondsInZones
    }

    /// Whole minutes in zones 1 to 5, rounded.
    public var minutesInZones: [Int] { secondsInZones.map { Int(($0 / 60).rounded()) } }
}

/// What the watch reported while the user trained: heart rate and active energy, every few
/// seconds. The phone keeps these while a workout runs, to sum them up when it ends.
public struct WorkoutVitals: Codable, Sendable, Hashable {
    public struct Sample: Codable, Sendable, Hashable {
        public var date: Date
        public var heartRate: Double?
        /// Which watch workout the energy belongs to.
        public var workoutStartedAt: Date
        /// Active energy since that workout started.
        public var activeEnergyKcal: Double

        public init(date: Date, heartRate: Double?, workoutStartedAt: Date, activeEnergyKcal: Double) {
            self.date = date
            self.heartRate = heartRate
            self.workoutStartedAt = workoutStartedAt
            self.activeEnergyKcal = activeEnergyKcal
        }
    }

    /// A sample counts for the time until the next one, but at most this long: a longer gap
    /// means the watch wasn't reporting, and nothing is known about it.
    public static let longestGap: TimeInterval = 15
    /// How long the last sample counts for. The watch reports every 5 seconds.
    public static let lastSampleCounts: TimeInterval = 5

    /// Oldest first.
    public private(set) var samples: [Sample]

    public init(samples: [Sample] = []) {
        self.samples = samples.sorted { $0.date < $1.date }
    }

    /// Adds a report from the watch. A report older than the newest sample is ignored.
    public mutating func add(_ report: WatchWorkoutReport) {
        if let last = samples.last, report.reportedAt <= last.date { return }
        samples.append(Sample(
            date: report.reportedAt,
            heartRate: report.heartRate,
            workoutStartedAt: report.workoutStartedAt,
            activeEnergyKcal: report.activeEnergyKcal
        ))
    }

    /// Forgets samples before `date`, to keep the log small.
    public mutating func removeSamples(before date: Date) {
        samples.removeAll { $0.date < date }
    }

    /// Heart rate between `start` and `end`, each sample weighted by how long it lasted. Nil
    /// without any readings. Zones need `zones`; without them, every zone is 0.
    public func heartRate(from start: Date, to end: Date, zones: HeartRateZones?) -> HeartRateStats? {
        let inRange = samples.enumerated().filter { $0.element.date >= start && $0.element.date <= end }
        var weighted = 0.0
        var total: TimeInterval = 0
        var peak = 0.0
        var inZones = [TimeInterval](repeating: 0, count: HeartRateZones.lowerBounds.count)
        for (index, sample) in inRange {
            guard let bpm = sample.heartRate, bpm > 0 else { continue }
            let next = index + 1 < samples.count ? samples[index + 1].date : nil
            let lasts = next.map { min($0.timeIntervalSince(sample.date), Self.longestGap) } ?? Self.lastSampleCounts
            let counted = min(lasts, max(0, end.timeIntervalSince(sample.date)))
            weighted += bpm * counted
            total += counted
            peak = max(peak, bpm)
            if let zone = zones?.zone(for: bpm) {
                inZones[zone - 1] += counted
            }
        }
        guard peak > 0 else { return nil }
        let average = total > 0 ? weighted / total : peak
        return HeartRateStats(averageBPM: Int(average.rounded()), peakBPM: Int(peak.rounded()), secondsInZones: inZones)
    }

    /// Active energy burned between `start` and `end`, over every watch workout in that time.
    /// Nil without any reports.
    public func activeEnergy(from start: Date, to end: Date) -> Double? {
        let inRange = samples.filter { $0.date >= start && $0.date <= end }
        guard !inRange.isEmpty else { return nil }
        var total = 0.0
        for workout in Set(inRange.map(\.workoutStartedAt)) {
            let reports = inRange.filter { $0.workoutStartedAt == workout }
            let latest = reports.map(\.activeEnergyKcal).max() ?? 0
            // Energy the same watch workout had burned before `start` isn't part of this one.
            let before = samples.last { $0.workoutStartedAt == workout && $0.date < start }?.activeEnergyKcal ?? 0
            total += max(0, latest - before)
        }
        return total
    }
}
