import Foundation

/// A session in progress. The user works through it one set at a time: they adjust the current
/// set's reps and weight, press Complete, and rest. A completed set is final; only the last
/// Complete can be undone, to catch a mis-tap. See docs/SPEC.md section 3.6.
///
/// The user can choose which exercise comes next, for when a machine is taken; once it's done,
/// the session goes back to the first exercise that isn't finished.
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
        /// Active energy for this set and the rest before it, from the watch.
        public var activeEnergyKcal: Double?
        /// Reps in reserve, if the user said how hard the set was.
        public var rir: Int?
        /// A lighter set before the working sets. It's done like any other, but isn't kept for
        /// progression and only gets a short rest. See `WarmUp`.
        public var isWarmUp: Bool

        public init(
            id: UUID = UUID(), reps: Int, loadKg: Double?, completedAt: Date? = nil,
            activeEnergyKcal: Double? = nil, rir: Int? = nil, isWarmUp: Bool = false
        ) {
            self.id = id
            self.reps = reps
            self.loadKg = loadKg
            self.completedAt = completedAt
            self.activeEnergyKcal = activeEnergyKcal
            self.rir = rir
            self.isWarmUp = isWarmUp
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            reps = try container.decode(Int.self, forKey: .reps)
            loadKg = try container.decodeIfPresent(Double.self, forKey: .loadKg)
            completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
            activeEnergyKcal = try container.decodeIfPresent(Double.self, forKey: .activeEnergyKcal)
            rir = try container.decodeIfPresent(Int.self, forKey: .rir)
            // Sessions saved before warm-ups existed have none.
            isWarmUp = try container.decodeIfPresent(Bool.self, forKey: .isWarmUp) ?? false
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
        /// The sets that count: everything but warm-ups.
        public var workingSets: [SetEntry] { sets.filter { !$0.isWarmUp } }
        public var isFinished: Bool { !sets.isEmpty && sets.allSatisfy(\.isCompleted) }
        public var hasStarted: Bool { sets.contains(where: \.isCompleted) }
        public var activeEnergyKcal: Double? {
            let values = sets.compactMap(\.activeEnergyKcal)
            return values.isEmpty ? nil : values.reduce(0, +)
        }
    }

    /// The watch's energy total at the last Complete, to work out the next set's calories.
    struct EnergyMark: Codable, Sendable, Hashable {
        var workoutStartedAt: Date
        var activeEnergyKcal: Double
    }

    /// What the last Complete changed, so it can be undone exactly.
    struct Undo: Codable, Sendable, Hashable {
        var setID: SetEntry.ID
        var selectedExerciseID: ExerciseEntry.ID?
        var rest: RestTimer
        var energyMark: EnergyMark?
        /// Weights of later sets before the Complete changed them.
        var loads: [SetEntry.ID: Double?]
        /// The weight those sets were changed to.
        var adjustedLoad: Double?
    }

    /// Reps a set can be set to.
    public static let repsRange = 0...100
    /// Reps in reserve a set can be given. Above 5 the set barely trained anything, but the
    /// user may still say so.
    public static let rirRange = 0...10

    public let id: UUID
    public let day: CalendarDay
    public var gymID: UUID?
    public let startedAt: Date
    public private(set) var exercises: [ExerciseEntry]
    public private(set) var rest = RestTimer()
    public private(set) var finishedAt: Date?
    /// The exercise the user chose to do next, if it isn't the next one in order.
    private var selectedExerciseID: ExerciseEntry.ID?
    private var energyMark: EnergyMark?
    private var undo: Undo?

    public init(id: UUID = UUID(), day: CalendarDay, gymID: UUID?, startedAt: Date, exercises: [ExerciseEntry]) {
        self.id = id
        self.day = day
        self.gymID = gymID
        self.startedAt = startedAt
        self.exercises = exercises
    }

    /// An entry for a planned exercise: its warm-ups, then its working sets pre-filled with the
    /// engine's load and last time's reps (or the bottom of the rep range).
    public static func entry(for planned: PlannedExercise, increment: Double, previous: [LoggedSet]) -> ExerciseEntry {
        let warmUps = planned.warmUps.map { SetEntry(reps: $0.reps, loadKg: $0.loadKg, isWarmUp: true) }
        let working = (0..<max(planned.dose.sets, 1)).map { index in
            let before = previous.indices.contains(index) ? previous[index] : previous.last
            return SetEntry(
                reps: before.map { max($0.reps, planned.dose.reps.lower) } ?? planned.dose.reps.lower,
                loadKg: planned.dose.loadKg ?? (increment > 0 ? before?.loadKg : nil)
            )
        }
        return ExerciseEntry(exerciseID: planned.exerciseID, role: planned.role, dose: planned.dose, increment: increment, sets: warmUps + working)
    }

    // MARK: Where the user is

    public var isFinished: Bool { finishedAt != nil }
    public var setsCompleted: Int { exercises.reduce(0) { $0 + $1.setsCompleted } }
    public var totalSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    public var activeEnergyKcal: Double? {
        let values = exercises.compactMap(\.activeEnergyKcal)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    /// The exercise the user is on: the one they chose, or else the first that isn't finished.
    /// Nil when every set is done.
    public var currentExercise: ExerciseEntry? {
        if let selectedExerciseID,
           let selected = exercises.first(where: { $0.id == selectedExerciseID && !$0.isFinished }) {
            return selected
        }
        return exercises.first { !$0.isFinished }
    }

    /// The set Complete records: the current exercise's first set that isn't done.
    public var currentSet: (exercise: ExerciseEntry, set: SetEntry)? {
        guard let exercise = currentExercise, let set = exercise.sets.first(where: { !$0.isCompleted }) else { return nil }
        return (exercise, set)
    }

    /// Exercises the user could switch to: those not finished, other than the current one.
    public var otherUnfinishedExercises: [ExerciseEntry] {
        exercises.filter { !$0.isFinished && $0.id != currentExercise?.id }
    }

    /// The most recently completed set.
    public var lastCompletedSet: (exercise: ExerciseEntry, set: SetEntry)? {
        exercises
            .flatMap { exercise in exercise.sets.compactMap { set in set.completedAt.map { (exercise, set, $0) } } }
            .max { $0.2 < $1.2 }
            .map { ($0.0, $0.1) }
    }

    /// Whether the last Complete can still be undone.
    public var canUndo: Bool { undo != nil }

    // MARK: Choosing what's next

    /// Makes `exerciseID` the one to do next, for example when another machine is taken.
    public mutating func select(_ exerciseID: ExerciseEntry.ID) {
        guard exercises.contains(where: { $0.id == exerciseID && !$0.isFinished }) else { return }
        selectedExerciseID = exerciseID
    }

    // MARK: Changing sets that aren't done yet

    public mutating func addSet(to exerciseID: ExerciseEntry.ID) {
        update(exerciseID) { exercise in
            let template = exercise.workingSets.last ?? SetEntry(reps: exercise.dose.reps.lower, loadKg: exercise.dose.loadKg)
            exercise.sets.append(SetEntry(reps: template.reps, loadKg: template.loadKg))
        }
    }

    /// Removes a set that isn't done. Completed sets are final.
    public mutating func removeSet(_ setID: SetEntry.ID) {
        for index in exercises.indices {
            exercises[index].sets.removeAll { $0.id == setID && !$0.isCompleted }
        }
    }

    public mutating func setReps(_ reps: Int, for setID: SetEntry.ID) {
        updateOpenSet(setID) { $0.reps = min(max(reps, Self.repsRange.lowerBound), Self.repsRange.upperBound) }
    }

    public mutating func changeReps(by delta: Int, for setID: SetEntry.ID) {
        guard let set = set(setID) else { return }
        setReps(set.reps + delta, for: setID)
    }

    /// Sets the weight; nil means bodyweight. Never below 0. Later sets of the same exercise
    /// that had the same weight (or none yet) follow, so a weight is entered once per exercise.
    public mutating func setLoad(_ kg: Double?, for setID: SetEntry.ID) {
        guard let (exerciseIndex, setIndex) = position(of: setID),
              !exercises[exerciseIndex].sets[setIndex].isCompleted
        else { return }
        let old = exercises[exerciseIndex].sets[setIndex].loadKg
        let new = kg.map { max(0, $0) }
        let isWarmUp = exercises[exerciseIndex].sets[setIndex].isWarmUp
        for index in exercises[exerciseIndex].sets.indices where index >= setIndex {
            let set = exercises[exerciseIndex].sets[index]
            // A warm-up's weight is its own; working sets carry their weight to each other.
            if index == setIndex || (!isWarmUp && !set.isWarmUp && !set.isCompleted && set.loadKg == old) {
                exercises[exerciseIndex].sets[index].loadKg = new
            }
        }
    }

    /// Changes the weight by `deltaKg`, starting from 0 if none is set. Going to 0 or below
    /// clears it, for bodyweight.
    public mutating func changeLoad(by deltaKg: Double, for setID: SetEntry.ID) {
        guard let set = set(setID) else { return }
        let new = (set.loadKg ?? 0) + deltaKg
        setLoad(new > 0.001 ? (new * 1000).rounded() / 1000 : nil, for: setID)
    }

    /// Whether the set's reps in reserve can be given: before it's done, or right after, until
    /// the next Complete (which is when the user knows how hard it was).
    public func canSetRIR(for setID: SetEntry.ID) -> Bool {
        guard let set = set(setID) else { return false }
        return !set.isCompleted || undo?.setID == setID
    }

    /// Sets how many more reps the user could have done; nil clears it. Given right after
    /// Complete, it also corrects the weight of the exercise's next sets: a set that was much
    /// too easy or too hard moves them by one increment. See docs/SPEC.md section 3.6.
    public mutating func setRIR(_ rir: Int?, for setID: SetEntry.ID) {
        guard canSetRIR(for: setID), let (exerciseIndex, setIndex) = position(of: setID) else { return }
        exercises[exerciseIndex].sets[setIndex].rir = rir.map { min(max($0, Self.rirRange.lowerBound), Self.rirRange.upperBound) }
        guard exercises[exerciseIndex].sets[setIndex].isCompleted, var undo else { return }
        adjustLaterLoads(after: setID, undo: &undo)
        self.undo = undo
    }

    // MARK: Complete

    /// Records the current set as done, with its reps, weight and, if the watch is tracking the
    /// workout, the active energy since the last Complete. Then starts the exercise's rest,
    /// unless every set is done.
    ///
    /// If the reps fell short of the range, the next sets of the same exercise come down by one
    /// increment, as long as the user hasn't already changed their weight. See docs/SPEC.md section 3.6.
    @discardableResult
    public mutating func completeCurrentSet(at now: Date, watch report: WatchWorkoutReport? = nil) -> SetEntry.ID? {
        guard let (exercise, set) = currentSet,
              let exerciseIndex = exercises.firstIndex(where: { $0.id == exercise.id }),
              let setIndex = exercise.sets.firstIndex(where: { $0.id == set.id })
        else { return nil }

        var undo = Undo(setID: set.id, selectedExerciseID: selectedExerciseID, rest: rest, energyMark: energyMark, loads: [:])

        exercises[exerciseIndex].sets[setIndex].completedAt = now
        if let report, report.isCurrent(at: now) {
            let since = energyMark?.workoutStartedAt == report.workoutStartedAt ? energyMark?.activeEnergyKcal ?? 0 : 0
            exercises[exerciseIndex].sets[setIndex].activeEnergyKcal = max(0, report.activeEnergyKcal - since)
            energyMark = EnergyMark(workoutStartedAt: report.workoutStartedAt, activeEnergyKcal: report.activeEnergyKcal)
        }

        adjustLaterLoads(after: set.id, undo: &undo)

        // Once the chosen exercise is done, carry on from the first unfinished one in order.
        if exercises[exerciseIndex].isFinished { selectedExerciseID = nil }

        if currentSet != nil {
            let restSeconds = set.isWarmUp ? min(WarmUp.restSeconds, exercise.dose.restSeconds) : exercise.dose.restSeconds
            rest.start(at: now, duration: TimeInterval(restSeconds))
        } else {
            rest.stop()
        }
        self.undo = undo
        return set.id
    }

    /// Undoes the last Complete: the set is open again, with everything it changed put back.
    public mutating func undoLastComplete() {
        guard let undo, let (exerciseIndex, setIndex) = position(of: undo.setID) else { return }
        exercises[exerciseIndex].sets[setIndex].completedAt = nil
        exercises[exerciseIndex].sets[setIndex].activeEnergyKcal = nil
        exercises[exerciseIndex].sets[setIndex].rir = nil
        for (setID, load) in undo.loads {
            if let (e, s) = position(of: setID) { exercises[e].sets[s].loadKg = load }
        }
        selectedExerciseID = undo.selectedExerciseID ?? exercises[exerciseIndex].id
        rest = undo.rest
        energyMark = undo.energyMark
        self.undo = nil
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
        if selectedExerciseID == exerciseID { selectedExerciseID = entry.id }
    }

    /// Removes an exercise the user hasn't started. Completed sets are final.
    public mutating func remove(_ exerciseID: ExerciseEntry.ID) {
        exercises.removeAll { $0.id == exerciseID && !$0.hasStarted }
    }

    // MARK: Finishing

    public mutating func finish(at now: Date) {
        finishedAt = now
        rest.stop()
        undo = nil
    }

    /// What to keep in the history: each exercise's completed sets, and its load for next time.
    public func record(at now: Date) -> TrainingHistory.SessionRecord {
        let exercises = exercises.map { exercise -> TrainingHistory.ExerciseRecord in
            let logged = exercise.sets
                .filter { $0.isCompleted && !$0.isWarmUp }
                .map { LoggedSet(loadKg: $0.loadKg ?? 0, reps: $0.reps, rir: $0.rir, activeEnergyKcal: $0.activeEnergyKcal) }
            let loaded = exercise.sets.contains { $0.isCompleted && !$0.isWarmUp && $0.loadKg != nil }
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

    /// After a completed set that was short of the range, or much too easy or hard, the
    /// exercise's next sets with the same weight move by one increment, unless the user
    /// already changed their weight. A change made by an earlier call for the same set is put
    /// back first, so it can run again when the set's RIR arrives. `undo` keeps what changed.
    private mutating func adjustLaterLoads(after setID: SetEntry.ID, undo: inout Undo) {
        if let adjusted = undo.adjustedLoad {
            for (id, original) in undo.loads {
                if let (e, s) = position(of: id), !exercises[e].sets[s].isCompleted, exercises[e].sets[s].loadKg == adjusted {
                    exercises[e].sets[s].loadKg = original
                }
            }
        }
        undo.loads = [:]
        undo.adjustedLoad = nil

        guard let (exerciseIndex, setIndex) = position(of: setID) else { return }
        let exercise = exercises[exerciseIndex]
        let set = exercise.sets[setIndex]
        // Warm-ups are meant to be easy and aren't aimed at the rep range.
        guard !set.isWarmUp, let load = set.loadKg, exercise.increment > 0 else { return }
        let next = Progression.nextSetLoad(
            after: LoggedSet(loadKg: load, reps: set.reps, rir: set.rir), dose: exercise.dose, increment: exercise.increment
        )
        guard next != load else { return }
        for index in exercise.sets.indices where index > setIndex
            && !exercise.sets[index].isCompleted && !exercise.sets[index].isWarmUp && exercise.sets[index].loadKg == load {
            undo.loads[exercise.sets[index].id] = load
            exercises[exerciseIndex].sets[index].loadKg = next
        }
        if !undo.loads.isEmpty { undo.adjustedLoad = next }
    }

    private func position(of setID: SetEntry.ID) -> (Int, Int)? {
        for (exerciseIndex, exercise) in exercises.enumerated() {
            if let setIndex = exercise.sets.firstIndex(where: { $0.id == setID }) { return (exerciseIndex, setIndex) }
        }
        return nil
    }

    private func set(_ setID: SetEntry.ID) -> SetEntry? {
        position(of: setID).map { exercises[$0.0].sets[$0.1] }
    }

    /// Changes a set that isn't completed. Completed sets are final.
    private mutating func updateOpenSet(_ setID: SetEntry.ID, _ change: (inout SetEntry) -> Void) {
        guard let (exerciseIndex, setIndex) = position(of: setID),
              !exercises[exerciseIndex].sets[setIndex].isCompleted
        else { return }
        change(&exercises[exerciseIndex].sets[setIndex])
    }

    private mutating func update(_ exerciseID: ExerciseEntry.ID, _ change: (inout ExerciseEntry) -> Void) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        change(&exercises[index])
    }
}
