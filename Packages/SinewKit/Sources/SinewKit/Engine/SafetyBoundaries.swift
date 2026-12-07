/// The engine's hard limits. They live in code so nothing, including the AI planner,
/// can override them. See docs/SPEC.md sections 4.3 and 5.
public enum SafetyBoundaries {
    /// Share of normal sets for exercises that load a recovering region (spec: 50–70%).
    public static let recoveringVolumeFactor = 0.6

    /// Pain at or above this keeps a recovering region to low joint loads.
    public static let lowLoadPainThreshold = 4

    /// Conditions that still affect training.
    public static func active(_ conditions: [HealthCondition]) -> [HealthCondition] {
        conditions.filter { $0.status != .resolved }
    }

    /// Whether `exercise` is a rehab exercise for `region`.
    static func isRehab(_ exercise: Exercise, for region: BodyRegion) -> Bool {
        exercise.rehab.contains { $0.region == region }
    }

    /// The acute condition that rules `exercise` out, if any: it loads an acute region and
    /// isn't a rehab exercise for that region.
    public static func blockingAcuteCondition(for exercise: Exercise, conditions: [HealthCondition]) -> HealthCondition? {
        active(conditions).first { condition in
            guard condition.status == .acute, let region = condition.region else { return false }
            return exercise.load(on: region) != nil && !isRehab(exercise, for: region)
        }
    }

    /// The most load each affected region may take. `nil` means none at all.
    /// Acute: none. Recovering with pain 4 or more: low. Recovering otherwise: moderate.
    public static func loadLimits(for conditions: [HealthCondition]) -> [BodyRegion: JointLoad?] {
        var limits: [BodyRegion: JointLoad?] = [:]
        for condition in active(conditions) {
            guard let region = condition.region else { continue }
            let limit: JointLoad?
            switch condition.status {
            case .acute: limit = nil
            case .recovering: limit = condition.severity >= lowLoadPainThreshold ? .low : .moderate
            case .resolved: continue
            }
            let combined: JointLoad?
            if let existing = limits[region] {
                combined = stricter(existing, limit)
            } else {
                combined = limit
            }
            // updateValue stores a nil limit ("no load") instead of removing the key.
            limits.updateValue(combined, forKey: region)
        }
        return limits
    }

    static func stricter(_ a: JointLoad?, _ b: JointLoad?) -> JointLoad? {
        guard let a, let b else { return nil }
        return min(a, b)
    }

    /// The load limits that apply to `exercise`. A rehab exercise for a region is
    /// exempt from that region's limit, since it is designed for it.
    public static func loadLimits(for exercise: Exercise, conditions: [HealthCondition]) -> [BodyRegion: JointLoad?] {
        loadLimits(for: conditions).filter { region, _ in !isRehab(exercise, for: region) }
    }

    /// The first region whose limit `exercise` exceeds, if any.
    public static func exceededRegion(for exercise: Exercise, conditions: [HealthCondition]) -> BodyRegion? {
        let limits = loadLimits(for: exercise, conditions: conditions)
        for region in BodyRegion.allCases {
            guard let entry = limits[region] else { continue }
            if !exercise.fits(loadLimits: [region: entry]) { return region }
        }
        return nil
    }

    /// Share of normal sets for `exercise`, given recovering conditions.
    public static func volumeFactor(for exercise: Exercise, conditions: [HealthCondition]) -> Double {
        let affected = active(conditions).contains { condition in
            guard condition.status == .recovering, let region = condition.region else { return false }
            return exercise.load(on: region) != nil && !isRehab(exercise, for: region)
        }
        return affected ? recoveringVolumeFactor : 1
    }

    /// Never raise load and sets in the same week for the same movement.
    /// If `next` does both, its sets go back to `previous`.
    public static func limitingWeeklyChange(from previous: Dose, to next: Dose) -> Dose {
        let loadUp = (next.loadKg ?? 0) > (previous.loadKg ?? 0)
        guard loadUp, next.sets > previous.sets else { return next }
        var limited = next
        limited.sets = previous.sets
        return limited
    }
}

/// Weekly sets per muscle group over a training block. See docs/SPEC.md section 4.2.
public enum WeeklyVolume {
    /// Next week's sets for a muscle group: one more if it's progressing and recovery is good,
    /// never above the cap for the user's training age, and held when readiness is trending down.
    public static func next(
        current: Int,
        isProgressing: Bool,
        readiness: [ReadinessLevel],
        experience: ExperienceLevel
    ) -> Int {
        let range = DoseGuidelines.weeklySetRange(for: experience)
        let clamped = min(max(current, range.lowerBound), range.upperBound)
        guard isProgressing, !DeloadPolicy.isTrendingDown(readiness) else { return clamped }
        return min(clamped + 1, range.upperBound)
    }
}
