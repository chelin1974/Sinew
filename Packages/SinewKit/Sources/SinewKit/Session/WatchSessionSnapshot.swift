import Foundation

/// The session running on the iPhone, as the Apple Watch shows and changes it: what it trains,
/// every exercise with its sets' reps and weights, and the rest countdown.
///
/// The phone owns the session. The watch sends it `WatchSessionCommand`s and shows their effect
/// straight away with `applying(_:at:)`, until a snapshot from the phone that has
/// `acknowledged` them takes over.
public struct WatchSessionSnapshot: Codable, Sendable, Hashable {
    public struct SetRow: Codable, Sendable, Hashable, Identifiable {
        public let id: UUID
        public var reps: Int
        /// Nil for bodyweight, or a weight not entered yet.
        public var loadKg: Double?
        public var isCompleted: Bool
        /// Reps in reserve, once the user gives it.
        public var rir: Int?
        /// A lighter set before the working sets, with a short rest.
        public var isWarmUp: Bool

        public init(id: UUID, reps: Int, loadKg: Double?, isCompleted: Bool, rir: Int? = nil, isWarmUp: Bool = false) {
            self.id = id
            self.reps = reps
            self.loadKg = loadKg
            self.isCompleted = isCompleted
            self.rir = rir
            self.isWarmUp = isWarmUp
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            reps = try container.decode(Int.self, forKey: .reps)
            loadKg = try container.decodeIfPresent(Double.self, forKey: .loadKg)
            isCompleted = try container.decode(Bool.self, forKey: .isCompleted)
            rir = try container.decodeIfPresent(Int.self, forKey: .rir)
            // From a phone running a version without warm-ups.
            isWarmUp = try container.decodeIfPresent(Bool.self, forKey: .isWarmUp) ?? false
        }
    }

    public struct Exercise: Codable, Sendable, Hashable, Identifiable {
        /// The session's entry for the exercise.
        public let id: UUID
        public var name: String
        /// The smallest weight change, in kg. 0 for bodyweight, which has no weight to set.
        public var increment: Double
        public var restSeconds: Int
        /// The effort the engine prescribed, as reps in reserve.
        public var effort: RIRTarget?
        public var sets: [SetRow]
        /// The first coaching cue, a reminder of how to do it. The full instructions are on the phone.
        public var cue: String?
        /// The muscles it mainly works.
        public var muscles: [Muscle]?

        public init(id: UUID, name: String, increment: Double, restSeconds: Int, effort: RIRTarget? = nil, sets: [SetRow], cue: String? = nil, muscles: [Muscle]? = nil) {
            self.id = id
            self.name = name
            self.increment = increment
            self.restSeconds = restSeconds
            self.effort = effort
            self.sets = sets
            self.cue = cue
            self.muscles = muscles
        }

        public var setsCompleted: Int { sets.filter(\.isCompleted).count }
        public var isFinished: Bool { !sets.isEmpty && sets.allSatisfy(\.isCompleted) }
        public var isWeighted: Bool { increment > 0 }
        /// The set Complete records next.
        public var currentSet: SetRow? { sets.first { !$0.isCompleted } }
        /// Sets that count, without warm-ups.
        public var workingSetCount: Int { sets.filter { !$0.isWarmUp }.count }

        /// Warm-ups and working sets are numbered separately, from 1.
        public func number(of set: SetRow) -> Int {
            (sets.filter { $0.isWarmUp == set.isWarmUp }.firstIndex { $0.id == set.id } ?? 0) + 1
        }
    }

    /// Weights are kept in kg and shown in the user's unit, as on the phone.
    public enum WeightUnit: String, Codable, Sendable, Hashable {
        case kg, lb

        public static let poundsPerKilogram = 2.204_622_62

        public func value(_ kg: Double) -> Double {
            self == .kg ? kg : kg * Self.poundsPerKilogram
        }

        /// "24", "22.5" or "53": the number without the unit.
        public func number(_ kg: Double) -> String {
            ((value(kg) * 10).rounded() / 10).formatted(.number.precision(.fractionLength(0...1)))
        }

        /// "24 kg"
        public func text(_ kg: Double) -> String {
            "\(number(kg)) \(rawValue)"
        }
    }

    /// What the session trains, for example "Full body" or "Push".
    public var title: String
    public var exercises: [Exercise]
    /// The exercise Complete records next, unless the user picks another.
    public var currentExerciseID: UUID?
    /// The exercise of the last completed set: the rest that's running follows it.
    public var lastExerciseID: UUID?
    public var restEndsAt: Date?
    public var restDuration: TimeInterval
    /// Whether the last Complete can still be undone.
    public var canUndo: Bool
    public var weightUnit: WeightUnit
    /// The last watch command the phone has applied.
    public var acknowledged: Int

    public init(
        title: String,
        exercises: [Exercise],
        currentExerciseID: UUID?,
        lastExerciseID: UUID? = nil,
        restEndsAt: Date? = nil,
        restDuration: TimeInterval = 0,
        canUndo: Bool = false,
        weightUnit: WeightUnit = .kg,
        acknowledged: Int = 0
    ) {
        self.title = title
        self.exercises = exercises
        self.currentExerciseID = currentExerciseID
        self.lastExerciseID = lastExerciseID
        self.restEndsAt = restEndsAt
        self.restDuration = restDuration
        self.canUndo = canUndo
        self.weightUnit = weightUnit
        self.acknowledged = acknowledged
    }

    /// The application-context key. A missing or empty value means no session is running.
    public static let contextKey = "session"

    public func exercise(_ id: UUID) -> Exercise? {
        exercises.first { $0.id == id }
    }

    public var isFinished: Bool { exercises.allSatisfy(\.isFinished) }

    /// The set the last Complete recorded, while its reps in reserve can still be given.
    public var lastCompletedSet: SetRow? {
        guard canUndo, let lastExerciseID,
              let set = exercise(lastExerciseID)?.sets.last(where: \.isCompleted),
              !set.isWarmUp  // Warm-ups are meant to be easy, so they aren't asked.
        else { return nil }
        return set
    }
    public var setsCompleted: Int { exercises.reduce(0) { $0 + $1.setsCompleted } }
    public var totalSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    /// Seconds of rest left, or nil when not resting.
    public func restRemaining(at now: Date) -> TimeInterval? {
        restEndsAt.map { max(0, $0.timeIntervalSince(now)) }
    }

    /// Whether rest is counting down, at `now`.
    public func isResting(at now: Date) -> Bool {
        (restRemaining(at: now) ?? 0) > 0
    }

    /// Fraction of the rest done, from 0 to 1, or nil when not resting.
    public func restProgress(at now: Date) -> Double? {
        guard let remaining = restRemaining(at: now) else { return nil }
        guard restDuration > 0 else { return 1 }
        return 1 - remaining / restDuration
    }

    /// The snapshot as an application-context value: JSON data, or empty data for no session.
    public static func contextValue(_ snapshot: WatchSessionSnapshot?) -> Data {
        guard let snapshot else { return Data() }
        return (try? JSONEncoder().encode(snapshot)) ?? Data()
    }

    /// The snapshot in a received context, or nil if no session is running.
    public static func snapshot(in context: [String: Any]) -> WatchSessionSnapshot? {
        guard let data = context[contextKey] as? Data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(WatchSessionSnapshot.self, from: data)
    }

    // MARK: Showing a change before the phone confirms it

    /// The snapshot as it will look once the phone applies `action`, sent at `now`. It follows
    /// `WorkoutSession`'s rules, apart from what only the phone knows: weights that change after
    /// a short, too easy or too hard set, and undoing. The phone's next snapshot has the full result.
    public func applying(_ action: WatchSessionCommand.Action, at now: Date) -> WatchSessionSnapshot {
        var copy = self
        switch action {
        case .doNext(let exerciseID):
            if exercise(exerciseID)?.isFinished == false { copy.currentExerciseID = exerciseID }
        case .setReps(let setID, let reps):
            copy.updateOpenSet(setID) { set in
                set.reps = min(max(reps, WorkoutSession.repsRange.lowerBound), WorkoutSession.repsRange.upperBound)
            }
        case .setLoad(let setID, let kg):
            copy.setLoad(kg.map { max(0, $0) }, for: setID)
        case .setRIR(let setID, let rir):
            let clamped = rir.map { min(max($0, WorkoutSession.rirRange.lowerBound), WorkoutSession.rirRange.upperBound) }
            let lastID = lastCompletedSet?.id
            for e in copy.exercises.indices {
                for s in copy.exercises[e].sets.indices where copy.exercises[e].sets[s].id == setID
                    && (!copy.exercises[e].sets[s].isCompleted || setID == lastID) {
                    copy.exercises[e].sets[s].rir = clamped
                }
            }
        case .complete(let exerciseID, let setID, _):
            copy.complete(setID, of: exerciseID, at: now)
        case .extendRest(let seconds):
            if let endsAt = restEndsAt {
                let duration = max(0, restDuration + seconds)
                copy.restEndsAt = endsAt.addingTimeInterval(duration - restDuration)
                copy.restDuration = duration
            }
        case .skipRest:
            copy.restEndsAt = nil
        case .undo, .finish, .doneExercising, .cardioPause, .cardioResume, .cardioSkip, .cardioStep:
            break
        }
        return copy
    }

    private mutating func updateOpenSet(_ setID: UUID, _ change: (inout SetRow) -> Void) {
        for e in exercises.indices {
            if let s = exercises[e].sets.firstIndex(where: { $0.id == setID && !$0.isCompleted }) {
                change(&exercises[e].sets[s])
            }
        }
    }

    /// Later open sets with the same weight follow, as on the phone.
    private mutating func setLoad(_ kg: Double?, for setID: UUID) {
        for e in exercises.indices {
            guard let s = exercises[e].sets.firstIndex(where: { $0.id == setID && !$0.isCompleted }) else { continue }
            let old = exercises[e].sets[s].loadKg
            let isWarmUp = exercises[e].sets[s].isWarmUp
            for index in exercises[e].sets.indices where index >= s {
                let set = exercises[e].sets[index]
                if index == s || (!isWarmUp && !set.isWarmUp && !set.isCompleted && set.loadKg == old) {
                    exercises[e].sets[index].loadKg = kg
                }
            }
        }
    }

    private mutating func complete(_ setID: UUID, of exerciseID: UUID, at now: Date) {
        guard let e = exercises.firstIndex(where: { $0.id == exerciseID }),
              exercises[e].currentSet?.id == setID,
              let s = exercises[e].sets.firstIndex(where: { $0.id == setID })
        else { return }
        exercises[e].sets[s].isCompleted = true
        lastExerciseID = exerciseID
        canUndo = true
        currentExerciseID = exercises[e].isFinished ? exercises.first { !$0.isFinished }?.id : exerciseID
        if currentExerciseID != nil {
            let restSeconds = exercises[e].sets[s].isWarmUp
                ? min(WarmUp.restSeconds, exercises[e].restSeconds)
                : exercises[e].restSeconds
            restDuration = TimeInterval(restSeconds)
            restEndsAt = now.addingTimeInterval(restDuration)
        } else {
            restEndsAt = nil
        }
    }
}
