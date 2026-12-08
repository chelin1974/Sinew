/// A range of repetitions, for example 6–12.
public struct RepRange: Codable, Sendable, Hashable, CustomStringConvertible {
    public let lower: Int
    public let upper: Int

    public init(_ lower: Int, _ upper: Int) {
        precondition(lower > 0 && lower <= upper, "Invalid rep range \(lower)–\(upper)")
        self.lower = lower
        self.upper = upper
    }

    public func contains(_ reps: Int) -> Bool { reps >= lower && reps <= upper }

    public var description: String { lower == upper ? "\(lower)" : "\(lower)–\(upper)" }
}

/// A target effort as reps in reserve (RIR): how many more reps the user could have done.
/// 0 means taken to failure.
public struct RIRTarget: Codable, Sendable, Hashable, CustomStringConvertible {
    /// The highest RIR the engine prescribes. Above this, a set barely trains anything.
    public static let maximum = 5

    public let lower: Int
    public let upper: Int

    public init(_ lower: Int, _ upper: Int) {
        precondition(lower >= 0 && lower <= upper, "Invalid RIR target \(lower)–\(upper)")
        self.lower = min(lower, Self.maximum)
        self.upper = min(upper, Self.maximum)
    }

    /// The target made easier by `amount` RIR, capped at `maximum`.
    public func easier(by amount: Int) -> RIRTarget {
        RIRTarget(lower + amount, upper + amount)
    }

    public var description: String { lower == upper ? "RIR \(lower)" : "RIR \(lower)–\(upper)" }
}

/// How an exercise is used in a session. Sets the dose rules that apply.
public enum ExerciseRole: String, Codable, Sendable, Hashable {
    /// Heavy compound lifts that a session is built around.
    case main
    /// Supporting and isolation work.
    case accessory
    /// Therapeutic work for a health condition.
    case rehab
}

/// What the engine prescribes for one exercise in one session.
public struct Dose: Codable, Sendable, Hashable {
    public var sets: Int
    public var reps: RepRange
    public var effort: RIRTarget
    public var restSeconds: Int
    /// The working load in kilograms, or nil when the user should find a starting load
    /// (calibration) or the exercise is bodyweight.
    public var loadKg: Double?
    /// True for the first exposures to an exercise, when the user picks a conservative load.
    /// See docs/SPEC.md section 4.1 (starting loads).
    public var isCalibration: Bool

    public init(
        sets: Int,
        reps: RepRange,
        effort: RIRTarget,
        restSeconds: Int,
        loadKg: Double? = nil,
        isCalibration: Bool = false
    ) {
        self.sets = sets
        self.reps = reps
        self.effort = effort
        self.restSeconds = restSeconds
        self.loadKg = loadKg
        self.isCalibration = isCalibration
    }

    /// Scales the number of sets, rounding to the nearest whole set and keeping at least one.
    public func scalingSets(by factor: Double) -> Dose {
        var copy = self
        copy.sets = max(1, Int((Double(sets) * factor).rounded()))
        return copy
    }
}

/// One logged working set.
public struct LoggedSet: Codable, Sendable, Hashable {
    public var loadKg: Double
    public var reps: Int
    /// Reps in reserve as reported by the user, if they gave it.
    public var rir: Int?
    /// Active energy burned for this set and the rest before it, from the watch. Nil without one.
    public var activeEnergyKcal: Double?

    public init(loadKg: Double, reps: Int, rir: Int? = nil, activeEnergyKcal: Double? = nil) {
        self.loadKg = loadKg
        self.reps = reps
        self.rir = rir
        self.activeEnergyKcal = activeEnergyKcal
    }

    /// Estimated one-rep max (Epley), counting reps in reserve as reps the user could have done.
    public var estimatedOneRepMax: Double {
        let effectiveReps = Double(reps + (rir ?? 0))
        guard effectiveReps > 1 else { return loadKg }
        return loadKg * (1 + effectiveReps / 30)
    }
}
