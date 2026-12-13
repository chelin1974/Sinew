import Foundation

/// A lighter set before an exercise's working sets. It isn't logged for progression.
public struct WarmUpSet: Codable, Sendable, Hashable {
    /// Nil when the working weight isn't known yet: "about half your working weight".
    public var loadKg: Double?
    public var reps: Int

    public init(loadKg: Double?, reps: Int) {
        self.loadKg = loadKg
        self.reps = reps
    }
}

/// Warm-up sets: a short ramp to the working weight for heavy lifts, so the first working set
/// isn't the first time the movement is loaded. See docs/SPEC.md section 4.1.
public enum WarmUp {
    /// Rest after a warm-up set, in seconds: just long enough to load the next weight.
    public static let restSeconds = 60
    /// Seconds a warm-up set takes, for estimating session length.
    static let secondsPerSet = 30

    /// One step of the ramp: a share of the working weight, for some reps.
    struct Step: Equatable {
        var fraction: Double
        var reps: Int
    }

    /// The ramp for heavy, low-rep work (top of the range 6 or fewer) and for everything else.
    static let heavyRamp = [Step(fraction: 0.4, reps: 8), Step(fraction: 0.6, reps: 5), Step(fraction: 0.8, reps: 3)]
    static let moderateRamp = [Step(fraction: 0.5, reps: 8), Step(fraction: 0.75, reps: 4)]
    /// For a main lift whose muscles an earlier lift already warmed up.
    static let feederRamp = [Step(fraction: 0.6, reps: 5)]

    /// The warm-up sets for one exercise.
    ///
    /// - Only main lifts with a weight get warm-ups; accessories, rehab and bodyweight work don't.
    /// - Without a working weight yet (the first sessions of an exercise), one light set.
    /// - The first lift for a muscle group gets the full ramp; later ones a single feeder set.
    /// - Each weight is rounded down to the exercise's increment and never below the empty
    ///   bar (or machine). Steps that would land on the empty bar twice, or within one
    ///   increment of the working weight, are left out. A working weight barely above the
    ///   empty bar needs no warm-up.
    ///
    /// - Parameters:
    ///   - emptyLoad: The lightest weight the exercise can be done with, such as a 20 kg bar.
    ///   - musclesWarm: An earlier lift in the session already worked the same muscles.
    public static func sets(
        role: ExerciseRole,
        workingLoad: Double?,
        reps: RepRange,
        increment: Double,
        emptyLoad: Double,
        musclesWarm: Bool = false
    ) -> [WarmUpSet] {
        guard role == .main, increment > 0 else { return [] }
        guard let workingLoad else {
            return musclesWarm ? [] : [WarmUpSet(loadKg: nil, reps: 10)]
        }
        let floor = max(emptyLoad, increment)
        guard workingLoad >= floor + 2 * increment else { return [] }

        let ramp = musclesWarm ? feederRamp : reps.upper <= 6 ? heavyRamp : moderateRamp
        var result: [WarmUpSet] = []
        for step in ramp {
            let load = max(floor, Progression.roundDownToIncrement(workingLoad * step.fraction, increment: increment))
            guard load <= workingLoad - increment + 1e-9 else { continue }
            if let last = result.last, let lastLoad = last.loadKg, load <= lastLoad + 1e-9 { continue }
            result.append(WarmUpSet(loadKg: load, reps: step.reps))
        }
        return result
    }
}

extension LoadIncrements {
    /// The lightest weight `exercise` can be loaded with: the bar for barbell lifts, otherwise
    /// one increment (the lightest dumbbell or stack plate).
    public func emptyLoad(for exercise: Exercise) -> Double {
        let equipment = Set(exercise.equipment)
        if equipment.contains("ez-bar") { return 10 }
        if equipment.contains("barbell") || equipment.contains("trap-bar") { return 20 }
        return increment(for: exercise)
    }
}
