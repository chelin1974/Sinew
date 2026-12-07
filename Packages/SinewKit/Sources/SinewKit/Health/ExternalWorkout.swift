import Foundation

/// A workout recorded by another app or device, read from Apple Health.
/// See docs/SPEC.md section 3.10.
public struct ExternalWorkout: Identifiable, Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable, CaseIterable {
        case running, cycling, walking, hiking, swimming, rowing, strength, hiit, yoga, other

        public var displayName: String {
            switch self {
            case .running: "Running"
            case .cycling: "Cycling"
            case .walking: "Walking"
            case .hiking: "Hiking"
            case .swimming: "Swimming"
            case .rowing: "Rowing"
            case .strength: "Strength"
            case .hiit: "HIIT"
            case .yoga: "Yoga"
            case .other: "Workout"
            }
        }

        public var systemImage: String {
            switch self {
            case .running: "figure.run"
            case .cycling: "figure.outdoor.cycle"
            case .walking: "figure.walk"
            case .hiking: "figure.hiking"
            case .swimming: "figure.pool.swim"
            case .rowing: "figure.rower"
            case .strength: "figure.strengthtraining.traditional"
            case .hiit: "figure.highintensity.intervaltraining"
            case .yoga: "figure.yoga"
            case .other: "figure.mixed.cardio"
            }
        }

        /// Whether it works the legs hard enough to matter for the next leg session.
        public var loadsLegs: Bool {
            switch self {
            case .running, .cycling, .hiking, .rowing, .hiit: true
            case .walking, .swimming, .strength, .yoga, .other: false
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    public var start: Date
    public var end: Date
    public var activeEnergyKcal: Double?

    public init(id: UUID = UUID(), kind: Kind, start: Date, end: Date, activeEnergyKcal: Double? = nil) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.activeEnergyKcal = activeEnergyKcal
    }

    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }

    /// Minutes of leg-heavy workouts that ended in the `hours` before `now`. The planner
    /// will use this to ease leg volume the day after a hard run or ride.
    public static func recentLegMinutes(_ workouts: [ExternalWorkout], now: Date, hours: Double = 36) -> Int {
        workouts
            .filter { $0.kind.loadsLegs && $0.end <= now && now.timeIntervalSince($0.end) <= hours * 3600 }
            .reduce(0) { $0 + $1.minutes }
    }
}
