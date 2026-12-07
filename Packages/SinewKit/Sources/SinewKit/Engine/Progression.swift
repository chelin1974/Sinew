import Foundation

/// The smallest sensible load jumps, in kilograms. See docs/SPEC.md section 4.2.
public struct LoadIncrements: Sendable, Hashable {
    public var barbell: Double
    /// Per dumbbell.
    public var dumbbell: Double
    public var kettlebell: Double
    /// Machines and cables. Real stack steps vary by gym.
    public var machine: Double

    public init(barbell: Double = 2.5, dumbbell: Double = 2, kettlebell: Double = 4, machine: Double = 2.5) {
        self.barbell = barbell
        self.dumbbell = dumbbell
        self.kettlebell = kettlebell
        self.machine = machine
    }

    public static let standard = LoadIncrements()

    static let barbellEquipment: Set<EquipmentID> = ["barbell", "trap-bar", "ez-bar", "smith-machine"]
    static let machineEquipment: Set<EquipmentID> = [
        "leg-press", "hack-squat-machine", "leg-extension-machine", "leg-curl-machine",
        "calf-raise-machine", "chest-press-machine", "shoulder-press-machine", "pec-deck",
        "seated-row-machine", "lat-pulldown", "cable-stack",
    ]

    /// The load jump for `exercise`, or 0 for bodyweight and band exercises, which
    /// progress by reps and harder variations instead.
    public func increment(for exercise: Exercise) -> Double {
        let equipment = Set(exercise.equipment)
        if !equipment.isDisjoint(with: Self.barbellEquipment) { return barbell }
        if equipment.contains("dumbbells") { return dumbbell }
        if equipment.contains("kettlebell") { return kettlebell }
        if !equipment.isDisjoint(with: Self.machineEquipment) { return machine }
        return 0
    }
}

/// What to do with an exercise's load next session.
public enum ProgressionDecision: Sendable, Hashable {
    case increaseLoad(to: Double)
    case keepLoad(Double)
    case decreaseLoad(to: Double)
    /// Bodyweight work that reached the top of its rep range: move to the harder variation
    /// if the library has one, or keep adding reps.
    case advanceVariation(to: ExerciseID?)
    /// Nothing was logged; repeat the same dose.
    case noData
}

/// Double progression and related rules. See docs/SPEC.md section 4.2.
public enum Progression {
    /// Decides next session's load from the sets logged this session.
    ///
    /// - Every set at the top of the rep range, no harder than the effort target: go up.
    /// - Most sets below the bottom of the range: come down.
    /// - Otherwise: keep the load and aim for more reps.
    public static func decide(
        logged sets: [LoggedSet],
        dose: Dose,
        increment: Double,
        harderVariation: ExerciseID? = nil
    ) -> ProgressionDecision {
        guard let first = sets.first else { return .noData }
        let load = first.loadKg

        let allAtTop = sets.allSatisfy { set in reachedTop(set, of: dose) }
        if allAtTop {
            if increment <= 0 { return .advanceVariation(to: harderVariation) }
            return .increaseLoad(to: roundToIncrement(load + increment, increment: increment))
        }

        let belowRange = sets.filter { $0.reps < dose.reps.lower }.count
        if increment > 0, belowRange * 2 > sets.count {
            let lower = roundToIncrement(load - increment, increment: increment)
            return .decreaseLoad(to: max(lower, 0))
        }
        return .keepLoad(load)
    }

    /// The set hit the top of the rep range without going harder than the effort target.
    static func reachedTop(_ set: LoggedSet, of dose: Dose) -> Bool {
        guard set.reps >= dose.reps.upper else { return false }
        guard let rir = set.rir else { return true }
        return rir >= dose.effort.lower
    }

    /// Adjusts the load for the next set in the same session when the last set was far
    /// from target. See docs/SPEC.md section 3.6.
    public static func nextSetLoad(after set: LoggedSet, dose: Dose, increment: Double) -> Double {
        guard increment > 0 else { return set.loadKg }
        let missedReps = set.reps < dose.reps.lower
        var muchTooHard = false
        var muchTooEasy = false
        if let rir = set.rir {
            muchTooHard = rir < dose.effort.lower - 1
            muchTooEasy = rir > dose.effort.upper + 1
        }
        if missedReps || muchTooHard {
            return max(0, roundToIncrement(set.loadKg - increment, increment: increment))
        }
        if muchTooEasy {
            return roundToIncrement(set.loadKg + increment, increment: increment)
        }
        return set.loadKg
    }

    /// Rounds to the nearest multiple of `increment`. Returns `load` unchanged if `increment` is 0.
    public static func roundToIncrement(_ load: Double, increment: Double) -> Double {
        guard increment > 0 else { return load }
        return (load / increment).rounded() * increment
    }

    /// Rounds down to a multiple of `increment`, so a reduced load is never heavier than intended.
    public static func roundDownToIncrement(_ load: Double, increment: Double) -> Double {
        guard increment > 0 else { return load }
        return (load / increment + 1e-9).rounded(.down) * increment
    }

    // MARK: Plateaus

    /// Sessions without progress before the engine suggests a change.
    public static let plateauSessions = 3

    /// True when the best estimated 1RM of the last `plateauSessions` sessions is no better
    /// (within 1%) than the best before them. `sessionBests` is in chronological order.
    public static func isPlateaued(sessionBests: [Double]) -> Bool {
        guard sessionBests.count > plateauSessions else { return false }
        let recent = sessionBests.suffix(plateauSessions)
        let earlier = sessionBests.dropLast(plateauSessions)
        guard let recentBest = recent.max(), let earlierBest = earlier.max() else { return false }
        return recentBest <= earlierBest * 1.01
    }

    /// The best estimated 1RM among a session's sets.
    public static func sessionBest(_ sets: [LoggedSet]) -> Double? {
        sets.map(\.estimatedOneRepMax).max()
    }

    // MARK: Breaks

    /// How much of the previous load to use after `daysOff` days without training.
    /// See docs/SPEC.md section 4.2.
    public static func returnFactor(daysOff: Int) -> Double {
        switch daysOff {
        case ..<8: 1.0
        case 8...14: 0.9
        case 15...27: 0.85
        default: 0.75
        }
    }

    /// The load to use on return from a break, rounded down to a usable increment.
    public static func returnLoad(previous: Double, daysOff: Int, increment: Double) -> Double {
        roundDownToIncrement(previous * returnFactor(daysOff: daysOff), increment: increment)
    }
}
