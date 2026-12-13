import Foundation

// MARK: Machines and goals

/// A cardio machine Sinew plans for. Each has its own settings: speed and incline on the
/// treadmill, resistance level and cadence on the bike, damper and pace on the rower.
public enum CardioMachine: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case treadmill
    case bike
    case rower

    public var id: String { rawValue }

    /// The machine in the equipment catalogue.
    public var equipmentID: EquipmentID {
        switch self {
        case .treadmill: "treadmill"
        case .bike: "stationary-bike"
        case .rower: "rowing-machine"
        }
    }

    public var displayName: String {
        switch self {
        case .treadmill: "Treadmill"
        case .bike: "Bike"
        case .rower: "Rower"
        }
    }

    public var systemImage: String {
        switch self {
        case .treadmill: "figure.run.treadmill"
        case .bike: "figure.indoor.cycle"
        case .rower: "figure.rower"
        }
    }

    /// The machines `gym` has working at `date`, in the usual order.
    public static func available(in gym: Gym, at date: Date = Date()) -> [CardioMachine] {
        allCases.filter { gym.isAvailable($0.equipmentID, at: date) }
    }
}

/// What a cardio session is for.
public enum CardioGoal: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    /// One steady effort in zone 2: easy enough to talk in short sentences.
    case steady
    /// Hard stretches in zone 4 with easy ones between.
    case intervals

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .steady: "Steady"
        case .intervals: "Intervals"
        }
    }

    public var summary: String {
        switch self {
        case .steady: "One even effort, easy enough to talk"
        case .intervals: "Hard stretches with easy ones between"
        }
    }
}

// MARK: Settings

/// What to set on the machine. Only the values that machine has are set.
public struct CardioSettings: Codable, Sendable, Hashable {
    /// Treadmill belt speed.
    public var speedKmh: Double?
    /// Treadmill incline.
    public var inclinePercent: Double?
    /// The bike's resistance level, or the rower's damper.
    public var level: Int?
    /// Bike pedalling speed.
    public var cadenceRPM: Int?
    /// Rower pace: seconds per 500 m.
    public var splitSeconds: Int?

    public init(speedKmh: Double? = nil, inclinePercent: Double? = nil, level: Int? = nil, cadenceRPM: Int? = nil, splitSeconds: Int? = nil) {
        self.speedKmh = speedKmh
        self.inclinePercent = inclinePercent
        self.level = level
        self.cadenceRPM = cadenceRPM
        self.splitSeconds = splitSeconds
    }

    public static let speedRange = 1.0...25.0
    public static let inclineRange = 0.0...15.0
    public static let levelRange = 1...25
    public static let cadenceRange = 40...130
    public static let splitRange = 80...300

    /// "5.5 km/h · 3 % incline", "Level 7 · 85 rpm" or "Damper 4 · 2:20 /500 m".
    public func text(on machine: CardioMachine) -> String {
        var parts: [String] = []
        if let speedKmh { parts.append(String(format: "%.1f km/h", speedKmh)) }
        if let inclinePercent { parts.append(String(format: "%.0f %% incline", inclinePercent)) }
        if let level { parts.append(machine == .rower ? "Damper \(level)" : "Level \(level)") }
        if let cadenceRPM { parts.append("\(cadenceRPM) rpm") }
        if let splitSeconds { parts.append("\(Self.split(splitSeconds)) /500 m") }
        return parts.joined(separator: " · ")
    }

    /// "2:05".
    public static func split(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Harder by `steps` (easier when negative), by the machine's usual step: 0.3 km/h on the
    /// treadmill, a level on the bike, 3 seconds per 500 m on the rower.
    public func stepped(_ steps: Int, on machine: CardioMachine) -> CardioSettings {
        guard steps != 0 else { return self }
        var copy = self
        switch machine {
        case .treadmill:
            copy.speedKmh = speedKmh.map { Self.clamp(($0 + 0.3 * Double(steps)) * 10, Self.speedRange.lowerBound * 10, Self.speedRange.upperBound * 10).rounded() / 10 }
        case .bike:
            copy.level = level.map { min(max($0 + steps, Self.levelRange.lowerBound), Self.levelRange.upperBound) }
        case .rower:
            copy.splitSeconds = splitSeconds.map { min(max($0 - 3 * steps, Self.splitRange.lowerBound), Self.splitRange.upperBound) }
        }
        return copy
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}

// MARK: Plan

/// One part of a cardio session: how long, what to set the machine to, and the heart-rate
/// zones to aim for.
public struct CardioSegment: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case warmUp
        case steady
        case work
        case recover
        case coolDown

        public var displayName: String {
            switch self {
            case .warmUp: "Warm up"
            case .steady: "Steady"
            case .work: "Hard"
            case .recover: "Easy"
            case .coolDown: "Cool down"
            }
        }

        /// Where the effort is: steady and hard stretches. Their settings are the ones that
        /// progress from session to session.
        public var isMain: Bool { self == .steady || self == .work }
    }

    public let id: UUID
    public var kind: Kind
    public var duration: TimeInterval
    public var settings: CardioSettings
    /// Heart-rate zones to stay in, 1 to 5. See `HeartRateZones`.
    public var zones: ClosedRange<Int>

    public init(id: UUID = UUID(), kind: Kind, duration: TimeInterval, settings: CardioSettings, zones: ClosedRange<Int>) {
        self.id = id
        self.kind = kind
        self.duration = duration
        self.settings = settings
        self.zones = zones
    }

    /// "Zone 2", or "Zones 1–2".
    public var zonesText: String {
        zones.lowerBound == zones.upperBound ? "Zone \(zones.lowerBound)" : "Zones \(zones.lowerBound)–\(zones.upperBound)"
    }
}

/// A planned cardio session, on its own or as a finisher after strength.
public struct CardioPlan: Codable, Sendable, Hashable {
    public var machine: CardioMachine
    public var goal: CardioGoal
    public var segments: [CardioSegment]
    /// Why the settings are what they are, for example "Up a step: last time felt easy."
    public var reason: String?

    public init(machine: CardioMachine, goal: CardioGoal, segments: [CardioSegment], reason: String? = nil) {
        self.machine = machine
        self.goal = goal
        self.segments = segments
        self.reason = reason
    }

    public var duration: TimeInterval { segments.reduce(0) { $0 + $1.duration } }

    /// The settings of the first steady or hard stretch.
    public var mainSettings: CardioSettings? { segments.first { $0.kind.isMain }?.settings }
}

// MARK: Record

/// How a cardio session felt, asked when it ends. It sets next time's settings.
public enum CardioEffort: String, Codable, Sendable, CaseIterable, Hashable {
    case easy
    case right
    case hard

    public var displayName: String {
        switch self {
        case .easy: "Too easy"
        case .right: "About right"
        case .hard: "Too hard"
        }
    }

    /// Steps to change the settings by next time.
    var nextSteps: Int {
        switch self {
        case .easy: 1
        case .right: 0
        case .hard: -1
        }
    }
}

/// A finished cardio session, kept in `TrainingHistory`.
public struct CardioRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var day: CalendarDay
    public var machine: CardioMachine
    public var goal: CardioGoal
    /// Time on the machine, without pauses.
    public var duration: TimeInterval
    /// The segments as done: the settings the user ended on, and how long each lasted.
    public var segments: [CardioSegment]
    public var effort: CardioEffort?
    public var averageHeartRate: Double?
    public var activeEnergyKcal: Double?
    /// From the machine's display, if the user entered it.
    public var distanceKm: Double?
    /// Done after strength work in the same session.
    public var isFinisher: Bool

    public init(
        id: UUID = UUID(), day: CalendarDay, machine: CardioMachine, goal: CardioGoal, duration: TimeInterval,
        segments: [CardioSegment], effort: CardioEffort? = nil, averageHeartRate: Double? = nil,
        activeEnergyKcal: Double? = nil, distanceKm: Double? = nil, isFinisher: Bool = false
    ) {
        self.id = id
        self.day = day
        self.machine = machine
        self.goal = goal
        self.duration = duration
        self.segments = segments
        self.effort = effort
        self.averageHeartRate = averageHeartRate
        self.activeEnergyKcal = activeEnergyKcal
        self.distanceKm = distanceKm
        self.isFinisher = isFinisher
    }
}
