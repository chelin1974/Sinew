import Foundation

/// A problem found when checking library data.
public enum LibraryIssue: Hashable, Sendable, CustomStringConvertible {
    case duplicateEquipment(EquipmentID)
    case duplicateExercise(ExerciseID)
    case unknownEquipment(exercise: ExerciseID, equipment: EquipmentID)
    case unknownPresetEquipment(preset: String, equipment: EquipmentID)
    case unknownLinkedExercise(exercise: ExerciseID, linked: ExerciseID)
    case linksToItself(ExerciseID)
    case missingPrimaryMuscles(ExerciseID)
    case missingCues(ExerciseID)
    case missingSummary(ExerciseID)
    case rehabExerciseWithoutRehabUse(ExerciseID)

    public var description: String {
        switch self {
        case .duplicateEquipment(let id): "Duplicate equipment ID '\(id.rawValue)'"
        case .duplicateExercise(let id): "Duplicate exercise ID '\(id)'"
        case .unknownEquipment(let exercise, let equipment):
            "Exercise '\(exercise)' needs unknown equipment '\(equipment.rawValue)'"
        case .unknownPresetEquipment(let preset, let equipment):
            "Preset '\(preset)' lists unknown equipment '\(equipment.rawValue)'"
        case .unknownLinkedExercise(let exercise, let linked):
            "Exercise '\(exercise)' links to unknown exercise '\(linked)'"
        case .linksToItself(let id): "Exercise '\(id)' lists itself as a regression or progression"
        case .missingPrimaryMuscles(let id): "Exercise '\(id)' has no primary muscles"
        case .missingCues(let id): "Exercise '\(id)' has no coaching cues"
        case .missingSummary(let id): "Exercise '\(id)' has no summary"
        case .rehabExerciseWithoutRehabUse(let id): "Rehab exercise '\(id)' has no rehab use"
        }
    }
}

/// Thrown when library data fails validation.
public struct LibraryValidationError: Error, CustomStringConvertible {
    public let issues: [LibraryIssue]
    public var description: String {
        "Exercise library has \(issues.count) problem(s):\n" + issues.map { "- \($0)" }.joined(separator: "\n")
    }
}

/// The curated exercise library: equipment catalogue, gym presets and exercises.
/// It is the single source of truth for what Sinew may prescribe. See docs/SPEC.md section 6.4.
public struct ExerciseLibrary: Sendable {
    public let equipment: [Equipment]
    public let presets: [GymPreset]
    /// All exercises, sorted by name.
    public let exercises: [Exercise]

    private let equipmentByID: [EquipmentID: Equipment]
    private let exercisesByID: [ExerciseID: Exercise]

    /// Builds a library and checks that the data is consistent.
    /// - Throws: `LibraryValidationError` listing every problem found.
    public init(equipment: [Equipment], presets: [GymPreset] = [], exercises: [Exercise]) throws {
        let issues = Self.validate(equipment: equipment, presets: presets, exercises: exercises)
        guard issues.isEmpty else { throw LibraryValidationError(issues: issues) }
        self.equipment = equipment
        self.presets = presets
        self.exercises = exercises.sorted { $0.name < $1.name }
        self.equipmentByID = Dictionary(uniqueKeysWithValues: equipment.map { ($0.id, $0) })
        self.exercisesByID = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
    }

    // MARK: Lookup

    public func exercise(_ id: ExerciseID) -> Exercise? { exercisesByID[id] }

    public func equipment(_ id: EquipmentID) -> Equipment? { equipmentByID[id] }

    public func preset(_ id: String) -> GymPreset? { presets.first { $0.id == id } }

    public func exercises(for pattern: MovementPattern) -> [Exercise] {
        exercises.filter { $0.pattern == pattern }
    }

    /// Exercises with a rehab use for `region`, ordered by rehab stage.
    public func rehabExercises(for region: BodyRegion, upTo stage: RehabStage = .returnToSport) -> [Exercise] {
        var staged: [(exercise: Exercise, stage: RehabStage)] = []
        for exercise in exercises {
            let stages: [RehabStage] = exercise.rehab
                .filter { $0.region == region && $0.stage <= stage }
                .map(\.stage)
            if let earliest = stages.min() {
                staged.append((exercise: exercise, stage: earliest))
            }
        }
        staged.sort { lhs, rhs in
            if lhs.stage != rhs.stage { return lhs.stage < rhs.stage }
            return lhs.exercise.name < rhs.exercise.name
        }
        return staged.map(\.exercise)
    }

    // MARK: Gyms and substitutes

    /// Exercises whose equipment is all available at `gym` on `date`.
    public func available(at gym: Gym, on date: Date = Date()) -> [Exercise] {
        exercises.filter { gym.hasAll($0.equipment, at: date) }
    }

    /// Up to `limit` replacements for `id`, best first, for when its equipment isn't
    /// available or it doesn't suit the user today. See docs/SPEC.md section 3.4.
    ///
    /// Candidates train the same movement pattern (or, for isolation work, the same
    /// primary muscle), can be done at `gym`, and respect `loadLimits`.
    public func substitutes(
        for id: ExerciseID,
        at gym: Gym,
        on date: Date = Date(),
        loadLimits: [BodyRegion: JointLoad?] = [:],
        limit: Int = 3
    ) -> [Exercise] {
        guard let original = exercise(id) else { return [] }
        let originalMuscles = Set(original.primaryMuscles)

        func isCandidate(_ candidate: Exercise) -> Bool {
            guard candidate.id != original.id,
                  gym.hasAll(candidate.equipment, at: date),
                  candidate.fits(loadLimits: loadLimits)
            else { return false }
            if original.pattern == .isolation {
                return !originalMuscles.isDisjoint(with: candidate.primaryMuscles)
            }
            return candidate.pattern == original.pattern
        }

        let scored: [ScoredExercise] = exercises
            .filter(isCandidate)
            .map { ScoredExercise(exercise: $0, score: Self.similarity(original, $0)) }
        let ranked: [ScoredExercise] = scored.sorted(by: ScoredExercise.isRankedBefore)
        return ranked.prefix(max(0, limit)).map(\.exercise)
    }

    private struct ScoredExercise {
        let exercise: Exercise
        let score: Double

        /// Higher score first; ties broken by name so results are stable.
        static func isRankedBefore(_ lhs: ScoredExercise, _ rhs: ScoredExercise) -> Bool {
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.exercise.name < rhs.exercise.name
        }
    }

    /// How good a replacement `candidate` is for `original`. Higher is better.
    static func similarity(_ original: Exercise, _ candidate: Exercise) -> Double {
        let a = Set(original.primaryMuscles)
        let b = Set(candidate.primaryMuscles)
        let union = a.union(b)
        let overlap = union.isEmpty ? 0 : Double(a.intersection(b).count) / Double(union.count)

        var score = overlap * 3
        if original.mechanics == candidate.mechanics { score += 1 }
        if original.laterality == candidate.laterality { score += 0.5 }
        score += 0.5 * Double(2 - abs(original.difficulty.rank - candidate.difficulty.rank))
        if original.regressions.contains(candidate.id) || original.progressions.contains(candidate.id) {
            score += 0.5
        }
        return score
    }

    // MARK: Validation

    static func validate(equipment: [Equipment], presets: [GymPreset], exercises: [Exercise]) -> [LibraryIssue] {
        var issues: [LibraryIssue] = []

        var equipmentIDs = Set<EquipmentID>()
        for item in equipment where !equipmentIDs.insert(item.id).inserted {
            issues.append(.duplicateEquipment(item.id))
        }

        for preset in presets {
            for item in preset.equipment where !equipmentIDs.contains(item) {
                issues.append(.unknownPresetEquipment(preset: preset.id, equipment: item))
            }
        }

        var exerciseIDs = Set<ExerciseID>()
        for exercise in exercises where !exerciseIDs.insert(exercise.id).inserted {
            issues.append(.duplicateExercise(exercise.id))
        }

        for exercise in exercises {
            for item in exercise.equipment where !equipmentIDs.contains(item) {
                issues.append(.unknownEquipment(exercise: exercise.id, equipment: item))
            }
            for linked in exercise.regressions + exercise.progressions {
                if linked == exercise.id {
                    issues.append(.linksToItself(exercise.id))
                } else if !exerciseIDs.contains(linked) {
                    issues.append(.unknownLinkedExercise(exercise: exercise.id, linked: linked))
                }
            }
            if exercise.primaryMuscles.isEmpty { issues.append(.missingPrimaryMuscles(exercise.id)) }
            if exercise.cues.isEmpty { issues.append(.missingCues(exercise.id)) }
            if exercise.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(.missingSummary(exercise.id))
            }
            if exercise.pattern == .rehab && exercise.rehab.isEmpty {
                issues.append(.rehabExerciseWithoutRehabUse(exercise.id))
            }
        }

        return issues
    }
}

// MARK: - Bundled data

extension ExerciseLibrary {
    /// Errors loading the bundled library files.
    public enum LoadError: Error {
        case missingResource(String)
    }

    private struct EquipmentFile: Decodable {
        let equipment: [Equipment]
        let presets: [GymPreset]
    }

    private struct ExercisesFile: Decodable {
        let exercises: [Exercise]
    }

    /// The library that ships with the app, from `equipment.json`, `exercises.json` and `rehab.json`.
    public static func bundled() throws -> ExerciseLibrary {
        let equipmentFile: EquipmentFile = try decodeResource("equipment")
        let main: ExercisesFile = try decodeResource("exercises")
        let rehab: ExercisesFile = try decodeResource("rehab")
        return try ExerciseLibrary(
            equipment: equipmentFile.equipment,
            presets: equipmentFile.presets,
            exercises: main.exercises + rehab.exercises
        )
    }

    private static func decodeResource<T: Decodable>(_ name: String) throws -> T {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw LoadError.missingResource("\(name).json")
        }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }
}
