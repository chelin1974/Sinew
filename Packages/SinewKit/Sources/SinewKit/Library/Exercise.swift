/// Identifies an exercise in the library, for example "goblet-squat".
/// Encodes as a plain string.
public struct ExerciseID: RawRepresentable, Codable, CodingKeyRepresentable, Sendable, Hashable,
    ExpressibleByStringLiteral, CustomStringConvertible
{
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// How hard an exercise is to learn and perform safely.
public enum Difficulty: String, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case beginner, intermediate, advanced

    var rank: Int {
        switch self {
        case .beginner: 0
        case .intermediate: 1
        case .advanced: 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// How much an exercise loads a body region. Used to filter exercises for injuries.
public enum JointLoad: String, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case low, moderate, high

    var rank: Int {
        switch self {
        case .low: 1
        case .moderate: 2
        case .high: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// Stages of a rehab progression, in order. See docs/SPEC.md section 3.3.
public enum RehabStage: String, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case isometric
    case rangeOfMotion
    case loading
    case returnToSport

    var rank: Int {
        switch self {
        case .isometric: 0
        case .rangeOfMotion: 1
        case .loading: 2
        case .returnToSport: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// How an exercise is used in rehab for one body region.
public struct RehabUse: Codable, Sendable, Hashable {
    public var region: BodyRegion
    public var stage: RehabStage
    /// A default dose, for example "3 × 10 slow reps". The engine may adjust it.
    public var dosage: String

    public init(region: BodyRegion, stage: RehabStage, dosage: String) {
        self.region = region
        self.stage = stage
        self.dosage = dosage
    }
}

/// An exercise in the curated library. The AI planner may only choose exercises
/// from the library, by ID. See docs/SPEC.md section 6.4.
public struct Exercise: Identifiable, Codable, Sendable, Hashable {
    public enum Mechanics: String, Codable, Sendable, Hashable {
        case compound, isolation
    }

    public enum Laterality: String, Codable, Sendable, Hashable {
        case bilateral, unilateral
    }

    /// Whether the content has been checked by a qualified professional.
    /// Rehab content must be reviewed before launch.
    public enum ReviewStatus: String, Codable, Sendable, Hashable {
        case draft, reviewed
    }

    public let id: ExerciseID
    public var name: String
    /// A short, plain description of how to do the exercise and what it's for.
    public var summary: String
    public var aliases: [String]
    public var pattern: MovementPattern
    public var mechanics: Mechanics
    public var laterality: Laterality
    public var primaryMuscles: [Muscle]
    public var secondaryMuscles: [Muscle]
    /// Everything required. Empty means bodyweight only.
    public var equipment: [EquipmentID]
    public var difficulty: Difficulty
    /// Regions this exercise loads, and how much. Regions not listed are not meaningfully loaded.
    public var jointLoads: [BodyRegion: JointLoad]
    /// Easier variations.
    public var regressions: [ExerciseID]
    /// Harder variations.
    public var progressions: [ExerciseID]
    public var cues: [String]
    public var commonMistakes: [String]
    /// Situations where the exercise needs care, in plain words.
    public var cautions: [String]
    /// Rehab uses. Every exercise with the `rehab` pattern has at least one.
    public var rehab: [RehabUse]
    public var reviewStatus: ReviewStatus

    public init(
        id: ExerciseID,
        name: String,
        summary: String,
        aliases: [String] = [],
        pattern: MovementPattern,
        mechanics: Mechanics,
        laterality: Laterality = .bilateral,
        primaryMuscles: [Muscle],
        secondaryMuscles: [Muscle] = [],
        equipment: [EquipmentID] = [],
        difficulty: Difficulty,
        jointLoads: [BodyRegion: JointLoad] = [:],
        regressions: [ExerciseID] = [],
        progressions: [ExerciseID] = [],
        cues: [String],
        commonMistakes: [String] = [],
        cautions: [String] = [],
        rehab: [RehabUse] = [],
        reviewStatus: ReviewStatus = .draft
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.aliases = aliases
        self.pattern = pattern
        self.mechanics = mechanics
        self.laterality = laterality
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.equipment = equipment
        self.difficulty = difficulty
        self.jointLoads = jointLoads
        self.regressions = regressions
        self.progressions = progressions
        self.cues = cues
        self.commonMistakes = commonMistakes
        self.cautions = cautions
        self.rehab = rehab
        self.reviewStatus = reviewStatus
    }

    public var isBodyweight: Bool { equipment.isEmpty }

    /// Muscle groups the exercise mainly targets, in a stable order.
    public var primaryGroups: [MuscleGroup] { MuscleGroup.groups(of: primaryMuscles) }

    /// Muscle groups the exercise also works, excluding the primary ones.
    public var secondaryGroups: [MuscleGroup] {
        let primary = Set(primaryGroups)
        return MuscleGroup.groups(of: secondaryMuscles).filter { !primary.contains($0) }
    }

    /// How much this exercise loads `region`, or nil if it doesn't meaningfully load it.
    public func load(on region: BodyRegion) -> JointLoad? { jointLoads[region] }

    /// Whether every region's load is at or below the given limits.
    /// A limit of `nil` for a region means the exercise must not load it at all.
    public func fits(loadLimits: [BodyRegion: JointLoad?]) -> Bool {
        loadLimits.allSatisfy { region, limit in
            guard let load = jointLoads[region] else { return true }
            guard let limit else { return false }
            return load <= limit
        }
    }
}
