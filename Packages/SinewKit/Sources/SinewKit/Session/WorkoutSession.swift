import Foundation

/// A session in progress: each exercise's sets with the reps and weight the user is aiming for,
/// which they adjust and then mark completed. Completing a set starts the rest countdown.
/// See docs/SPEC.md section 3.6.
///
/// It's a plain value so the app can save it after every change and pick up where the user
/// left off if the app is closed mid-session.
public struct WorkoutSession: Codable, Sendable, Hashable, Identifiable {
    /// One set: the numbers start as the target and become what the user actually did.
    public struct SetEntry: Codable, Sendable, Hashable, Identifiable {
        public let id: UUID
        public var reps: Int
        /// Nil for bodyweight, or until the user picks a weight for a new exercise.
        public var loadKg: Double?
        public var completedAt: Date?

        public init(id: UUID = UUID(), reps: Int, loadKg: Double?, completedAt: Date? = nil) {
            self.id = id
            self.reps = reps
            self.loadKg = loadKg
            self.completedAt = completedAt
        }

        public var isCompleted: Bool { completedAt != nil }
    }

    /// One exercise and its sets.
    public struct ExerciseEntry: Codable, Sendable, Hashable, Identifiable {
        public let id: UUID
        public var exerciseID: ExerciseID
        public var role: ExerciseRole
        /// What the engine prescribed: the rep range, effort and rest.
        public var dose: Dose
        /// The smallest load change for this exercise, in kg. 0 for bodyweight.
        public var increment: Double
        public var sets: [SetEntry]

        public init(id: UUID = UUID(), exerciseID: ExerciseID, role: ExerciseRole, dose: Dose, increment: Double, sets: [SetEntry]) {
            self.id = id
            self.exerciseID = exerciseID
            self.role = role
            self.dose = dose
            self.increment = increment
            self.sets = sets
        }

        public var setsCompleted: Int { sets.filter(\.isCompleted).count }
        public var isFinished: Bool { !sets.isEmpty && sets.allSatisfy(\.isCompleted) }
        public var hasStarted: Bool { sets.contains(where: \.isCompleted) }
    }

    /// Reps a set can be set to.
    public static let repsRange = 0...100

    public let id: UUID
    public let day: CalendarDay
    public var gymID: UUID?
    public let startedAt: Date
    public private(set) var exercises: [ExerciseEntry]
    public private(set) var rest = RestTimer()
    public private(set) var finishedAt: Date?

    public init(id: UUID = UUID(), day: CalendarDay, gymID: UUID?, startedAt: Date, exercises: [ExerciseEntry]) {
        self.id = id
        self.day = day
        self.gymID = gymID
        self.startedAt = startedAt
        self.exercises = exercises
    }

    /// An entry for a planned exercise, its sets pre-filled with the engine's load and last
    /// time's reps (or the bottom of the rep range).
    public static func entry(for planned: PlannedExercise, increment: Double, previous: [LoggedSet]) -> ExerciseEntry {
        let sets = (0..<max(planned.dose.sets, 1)).map { index in
            let before = previous.indices.contains(index) ? previous[index] : previous.last
            return SetEntry(
                reps: before.map { max($0.reps, planned.dose.reps.lower) } ?? planned.dose.reps.lower,
                loadKg: planned.dose.loadKg ?? (increment > 0 ? before?.loadKg : nil)
            )
        }
        return ExerciseEntry(exerciseID: planned.exerciseID, role: planned.role, dose: planned.dose, increment: increment, sets: sets)
    }

    // MARK: Where the user is

    public var isFinished: Bool { finishedAt != nil }
    public var setsCompleted: Int { exercises.reduce(0) { $0 + $1.setsCompleted } }
    public var totalSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    /// The next set to do: the first one not completed.
    public var nextSet: (exercise: ExerciseEntry, set: SetEntry)? {
        for exercise in exercises {
            if let set = exercise.sets.first(where: { !$0.isCompleted }) { return (exercise, set) }
        }
        return nil
    }

    /// The most recently completed set.
    public var lastCompletedSet: (exercise: ExerciseEntry, set: SetEntry)? {
        exercises
            .flatMap { exercise in exercise.sets.compactMap { set in set.completedAt.map { (exercise, set, $0) } } }
            .max { $0.2 < $1.2 }
            .map { ($0.0, $0.1) }
    }

    /// The exercise the user is on: the one with the next set, or the last one when all are done.
    public var currentExercise: ExerciseEntry? {
        nextSet?.exercise ?? exercises.last
    }

    // MARK: Changing sets

    public mutating func addSet(to exerciseID: ExerciseEntry.ID) {
        update(exerciseID) { exercise in
            let template = exercise.sets.last ?? SetEntry(reps: exercise.dose.reps.lower, loadKg: exercise.dose.loadKg)
            exercise.sets.append(SetEntry(reps: template.reps, loadKg: template.loadKg))
        }
    }

    public mutating func removeSet(_ setID: SetEntry.ID) {
        for index in exercises.indices {
            exercises[index].sets.removeAll { $0.id == setID }
        }
    }

    public mutating func setReps(_ reps: Int, for setID: SetEntry.ID) {
        updateSet(setID) { $0.reps = min(max(reps, Self.repsRange.lowerBound), Self.repsRange.upperBound) }
    }

    public mutating func changeReps(by delta: Int, for setID: SetEntry.ID) {
        guard let set = set(setID) else { return }
        setReps(set.reps + delta, for: setID)
    }

    /// Sets the weight; nil means bodyweight. Never below 0.
    public mutating func setLoad(_ kg: Double?, for setID: SetEntry.ID) {
        updateSet(setID) { $0.loadKg = kg.map { max(0, $0) } }
    }

    /// Changes the weight by `deltaKg`, starting from 0 if none is set. Going to 0 or below
    /// clears it, for bodyweight.
    public mutating func changeLoad(by deltaKg: Double, for setID: SetEntry.ID) {
        guard let set = set(setID) else { return }
        let new = (set.loadKg ?? 0) + deltaKg
        setLoad(new > 0.001 ? (new * 1000).rounded() / 1000 : nil, for: setID)
    }

    /// Records the set as done with its reps and weight, and starts the rest countdown with the
    /// exercise's prescribed rest, unless it was the session's last set.
    ///
    /// If the reps fell short of the range, the next sets of the same exercise come down by one
    /// increment, as long as the user hasn't already changed their weight. See docs/SPEC.md section 3.6.
    public mutating func complete(_ setID: SetEntry.ID, at now: Date) {
        guard let (exerciseIndex, setIndex) = position(of: setID),
              !exercises[exerciseIndex].sets[setIndex].isCompleted
        else { return }
        exercises[exerciseIndex].sets[setIndex].completedAt = now

        let exercise = exercises[exerciseIndex]
        let done = exercise.sets[setIndex]
        if let load = done.loadKg, exercise.increment > 0 {
            let next = Progression.nextSetLoad(
                after: LoggedSet(loadKg: load, reps: done.reps), dose: exercise.dose, increment: exercise.increment
            )
            for index in exercise.sets.indices where index > setIndex
                && !exercise.sets[index].isCompleted && exercise.sets[index].loadKg == load {
                exercises[exerciseIndex].sets[index].loadKg = next
            }
        }

        if nextSet != nil {
            rest.start(at: now, duration: TimeInterval(exercise.dose.restSeconds))
        } else {
            rest.stop()
        }
    }

    /// Undoes a completed set so it can be corrected.
    public mutating func reopen(_ setID: SetEntry.ID) {
        updateSet(setID) { $0.completedAt = nil }
    }

    // MARK: Rest

    public mutating func extendRest(by seconds: TimeInterval) {
        rest.extend(by: seconds)
    }

    public mutating func skipRest() {
        rest.stop()
    }

    // MARK: Changing exercises

    public mutating func add(_ entry: ExerciseEntry) {
        exercises.append(entry)
    }

    /// Swaps an exercise the user hasn't started for another.
    public mutating func replace(_ exerciseID: ExerciseEntry.ID, with entry: ExerciseEntry) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }), !exercises[index].hasStarted else { return }
        exercises[index] = entry
    }

    public mutating func remove(_ exerciseID: ExerciseEntry.ID) {
        exercises.removeAll { $0.id == exerciseID }
    }

    // MARK: Finishing

    public mutating func finish(at now: Date) {
        finishedAt = now
        rest.stop()
    }

    /// What to keep in the history: each exercise's completed sets, and its load for next time.
    public func record(at now: Date) -> TrainingHistory.SessionRecord {
        let exercises = exercises.map { exercise -> TrainingHistory.ExerciseRecord in
            let logged = exercise.sets
                .filter(\.isCompleted)
                .map { LoggedSet(loadKg: $0.loadKg ?? 0, reps: $0.reps) }
            let loaded = exercise.sets.contains { $0.isCompleted && $0.loadKg != nil }
            var nextLoad: Double?
            if loaded {
                switch Progression.decide(logged: logged, dose: exercise.dose, increment: exercise.increment) {
                case .increaseLoad(let load), .decreaseLoad(let load), .keepLoad(let load): nextLoad = load
                case .advanceVariation, .noData: nextLoad = nil
                }
            }
            return TrainingHistory.ExerciseRecord(
                exerciseID: exercise.exerciseID, role: exercise.role, dose: exercise.dose, sets: logged, nextLoadKg: nextLoad
            )
        }
        return TrainingHistory.SessionRecord(
            id: id, day: day, duration: (finishedAt ?? now).timeIntervalSince(startedAt), exercises: exercises
        )
    }

    // MARK: Helpers

    private func position(of setID: SetEntry.ID) -> (Int, Int)? {
        for (exerciseIndex, exercise) in exercises.enumerated() {
            if let setIndex = exercise.sets.firstIndex(where: { $0.id == setID }) { return (exerciseIndex, setIndex) }
        }
        return nil
    }

    private func set(_ setID: SetEntry.ID) -> SetEntry? {
        position(of: setID).map { exercises[$0.0].sets[$0.1] }
    }

    private mutating func updateSet(_ setID: SetEntry.ID, _ change: (inout SetEntry) -> Void) {
        guard let (exerciseIndex, setIndex) = position(of: setID) else { return }
        change(&exercises[exerciseIndex].sets[setIndex])
    }

    private mutating func update(_ exerciseID: ExerciseEntry.ID, _ change: (inout ExerciseEntry) -> Void) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        change(&exercises[index])
    }
}
