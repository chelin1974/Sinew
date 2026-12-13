import Foundation

/// One exercise in today's plan, with the engine's dose.
public struct PlannedExercise: Codable, Sendable, Hashable {
    public var exerciseID: ExerciseID
    public var role: ExerciseRole
    public var dose: Dose
    /// Lighter sets before the working sets. See `WarmUp`.
    public var warmUps: [WarmUpSet]

    public init(exerciseID: ExerciseID, role: ExerciseRole, dose: Dose, warmUps: [WarmUpSet] = []) {
        self.exerciseID = exerciseID
        self.role = role
        self.dose = dose
        self.warmUps = warmUps
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exerciseID = try container.decode(ExerciseID.self, forKey: .exerciseID)
        role = try container.decode(ExerciseRole.self, forKey: .role)
        dose = try container.decode(Dose.self, forKey: .dose)
        warmUps = try container.decodeIfPresent([WarmUpSet].self, forKey: .warmUps) ?? []
    }
}

/// Today's session, before it starts.
public enum SessionPlan: Sendable, Hashable {
    case training([PlannedExercise])
    /// The user asked for a rest day.
    case restDay
}

/// Builds today's session from what the user's gym has: the focus they picked (full body by
/// default), shaped by their goals, experience, conditions and today's change, dosed by
/// `Prescriber`, with sets set by this week's volume and the time they have, and warm-ups
/// for the heavy lifts. See docs/SPEC.md sections 3.5 and 4.1.
///
/// It's rules-based and deterministic: each slot gets the best exercise the gym can do,
/// preferring what the user did there last time so loads keep progressing. Full-body
/// sessions alternate between two.
public struct SessionBuilder: Sendable {
    /// A place in the session: the movement pattern it trains and how heavy it is.
    public struct Slot: Sendable, Hashable {
        public var pattern: MovementPattern
        public var role: ExerciseRole
        /// For isolation slots: the exercise must mainly work one of these. Nil for any.
        public var muscles: Set<Muscle>?

        public init(_ pattern: MovementPattern, _ role: ExerciseRole, muscles: Set<Muscle>? = nil) {
            self.pattern = pattern
            self.role = role
            self.muscles = muscles
        }

        func accepts(_ exercise: Exercise) -> Bool {
            guard exercise.pattern == pattern else { return false }
            guard let muscles else { return true }
            return !muscles.isDisjoint(with: exercise.primaryMuscles)
        }
    }

    /// The two alternating sessions: main lifts first, then accessories.
    public static let rotation: [[Slot]] = [
        [
            Slot(.squat, .main), Slot(.horizontalPush, .main), Slot(.horizontalPull, .main),
            Slot(.lunge, .accessory), Slot(.isolation, .accessory), Slot(.coreAntiExtension, .accessory),
        ],
        [
            Slot(.hinge, .main), Slot(.verticalPush, .main), Slot(.verticalPull, .main),
            Slot(.carry, .accessory), Slot(.isolation, .accessory), Slot(.coreAntiRotation, .accessory),
        ],
    ]

    /// What a session trains, from its exercises' movement patterns: "Push", "Pull", "Legs",
    /// "Upper body" or "Full body". Core, carries and isolation work don't change it; a session
    /// of only those is "Core", "Isolation" or "Mobility".
    public static func focus(of patterns: [MovementPattern]) -> String {
        enum Group { case push, pull, legs }
        let groups = Set(patterns.compactMap { pattern -> Group? in
            switch pattern {
            case .horizontalPush, .verticalPush: .push
            case .horizontalPull, .verticalPull: .pull
            case .squat, .hinge, .lunge: .legs
            case .carry, .coreAntiExtension, .coreAntiRotation, .isolation, .mobility, .rehab: nil
            }
        })
        switch groups {
        case [.push]: return "Push"
        case [.pull]: return "Pull"
        case [.legs]: return "Legs"
        case [.push, .pull]: return "Upper body"
        case []:
            guard !patterns.isEmpty else { return "Accessories" }
            if patterns.allSatisfy({ $0 == .mobility || $0 == .rehab }) { return "Mobility" }
            if patterns.allSatisfy({ [.coreAntiExtension, .coreAntiRotation, .carry].contains($0) }) { return "Core" }
            if patterns.allSatisfy({ $0 == .isolation }) { return "Isolation" }
            return "Accessories"
        default: return "Full body"
        }
    }

    /// Seconds a working set takes, for estimating how long a session runs.
    static let secondsPerSet = 45

    public let library: ExerciseLibrary
    public var increments: LoadIncrements

    public init(library: ExerciseLibrary, increments: LoadIncrements = .standard) {
        self.library = library
        self.increments = increments
    }

    /// Most sets one exercise gets when there's time to spare.
    static let maxSets: [ExerciseRole: Int] = [.main: 5, .accessory: 4, .rehab: 3]
    /// Sessions keep at least this many exercises when trimmed to fit.
    static let minimumExercises = 2

    /// Today's plan. `history` keeps the exercises and loads the user has been progressing,
    /// decides which full-body session comes next, and sets how many sets each muscle group
    /// still has room for this week.
    ///
    /// - Parameters:
    ///   - focus: What the user wants to train.
    ///   - minutes: The time they have. Sets are added or trimmed to fit; a coach limit for
    ///     today also applies. Nil keeps the standard dose.
    ///   - readiness: How ready they are today, for example from Apple Health.
    public func plan(
        profile: AthleteProfile,
        gym: Gym,
        conditions: [HealthCondition],
        adjustment: SessionAdjustment?,
        history: TrainingHistory,
        focus: SessionFocus = .fullBody,
        minutes: Int? = nil,
        readiness: ReadinessLevel? = nil,
        on date: Date,
        calendar: Calendar = .current
    ) -> SessionPlan {
        if adjustment?.intensity == .rest { return .restDay }

        let day = CalendarDay(date, calendar: calendar)
        let active = conditions.filter { $0.status != .resolved }
        let context = SessionContext(
            profile: profile,
            conditions: active,
            // A "lighter" day cuts volume and eases effort, as poor readiness does.
            readiness: adjustment?.intensity == .lighter ? .poor : readiness,
            increments: increments
        )
        let avoided = Set(adjustment?.avoidRegions ?? [])
        let aggravating = Set(active.flatMap(\.aggravatingMovements))
        let available = library.available(at: gym, on: date)
        let allowed = Self.allowedDifficulty(for: profile.experience)

        var used = Set<ExerciseID>()
        var planned: [PlannedExercise] = []

        func dose(_ exercise: Exercise, _ role: ExerciseRole) -> Dose? {
            Prescriber.prescribe(exercise, role: role, history: history.exerciseHistory(for: exercise.id, on: day), context: context).dose
        }

        func suits(_ exercise: Exercise) -> Bool {
            !used.contains(exercise.id)
                && exercise.difficulty <= allowed
                && !aggravating.contains(exercise.pattern)
                && avoided.allSatisfy { exercise.load(on: $0) == nil }
        }

        for slot in focus.slots(completedSessions: history.completedSessions) {
            let candidates = available
                .filter { slot.accepts($0) && suits($0) }
                .sorted { rank($0, $1, slot: slot, history: history, profile: profile) }
            for exercise in candidates {
                if let dose = dose(exercise, slot.role) {
                    planned.append(PlannedExercise(exerciseID: exercise.id, role: slot.role, dose: dose))
                    used.insert(exercise.id)
                    break
                }
            }
        }

        // One rehab exercise per condition with a body region, at the start of the session.
        var rehab: [PlannedExercise] = []
        for region in Set(active.compactMap(\.region)).sorted(by: { $0.rawValue < $1.rawValue }) {
            let options = library.rehabExercises(for: region).filter { gym.hasAll($0.equipment, at: date) && !used.contains($0.id) }
            if let exercise = options.first, let dose = dose(exercise, .rehab) {
                rehab.append(PlannedExercise(exerciseID: exercise.id, role: .rehab, dose: dose))
                used.insert(exercise.id)
            }
        }

        let weekly = SessionRecommender(library: library).weeklySets(history, on: day)
        let weeklyLimit = DoseGuidelines.weeklySetRange(for: profile.experience).upperBound
        planned = planned.map { exercise in
            // A muscle group at the top of its weekly range gets one set fewer.
            guard groups(of: exercise.exerciseID).contains(where: { weekly[$0, default: 0] >= weeklyLimit }) else { return exercise }
            var lighter = exercise
            lighter.dose.sets = max(1, exercise.dose.sets - 1)
            return lighter
        }

        var session = addingWarmUps(to: rehab + planned)
        let limits = [minutes, adjustment?.maxMinutes].compactMap { $0 }
        if let limit = limits.min() {
            session = Self.fit(session, into: limit)
            session = fill(session, into: limit, weekly: weekly, weeklyLimit: weeklyLimit)
        }
        return .training(session)
    }

    /// The muscle groups an exercise mainly works.
    private func groups(of exerciseID: ExerciseID) -> [MuscleGroup] {
        library.exercise(exerciseID).map { MuscleGroup.groups(of: $0.primaryMuscles) } ?? []
    }

    /// Warm-up sets for each main lift: the full ramp for the first lift of a muscle group,
    /// a feeder set for later ones. Also for an exercise swapped or added mid-session.
    public func addingWarmUps(to exercises: [PlannedExercise]) -> [PlannedExercise] {
        var warm = Set<MuscleGroup>()
        return exercises.map { planned in
            guard let exercise = library.exercise(planned.exerciseID) else { return planned }
            let groups = Set(MuscleGroup.groups(of: exercise.primaryMuscles))
            var result = planned
            result.warmUps = WarmUp.sets(
                role: planned.role,
                workingLoad: planned.dose.loadKg,
                reps: planned.dose.reps,
                increment: increments.increment(for: exercise),
                emptyLoad: increments.emptyLoad(for: exercise),
                musclesWarm: !groups.isEmpty && groups.isSubset(of: warm)
            )
            if planned.role == .main { warm.formUnion(groups) }
            return result
        }
    }

    /// Uses spare time: adds one set at a time, main lifts first, then to the exercise whose
    /// muscles have had the fewest sets this week, while it still fits. No exercise goes past
    /// two sets more than its dose or `maxSets`, and no muscle group past its weekly limit.
    func fill(_ exercises: [PlannedExercise], into minutes: Int, weekly: [MuscleGroup: Int], weeklyLimit: Int) -> [PlannedExercise] {
        var session = exercises
        var weekly = weekly
        let original = exercises.map(\.dose.sets)
        while true {
            let candidates = session.indices.filter { index in
                let exercise = session[index]
                guard exercise.role != .rehab,
                      exercise.dose.sets < min(original[index] + 2, Self.maxSets[exercise.role] ?? 4)
                else { return false }
                return groups(of: exercise.exerciseID).allSatisfy { weekly[$0, default: 0] < weeklyLimit }
            }
            let volume = { (index: Int) in groups(of: session[index].exerciseID).map { weekly[$0, default: 0] }.min() ?? 0 }
            guard let best = candidates.min(by: { a, b in
                let mainA = session[a].role == .main, mainB = session[b].role == .main
                if mainA != mainB { return mainA }
                if volume(a) != volume(b) { return volume(a) < volume(b) }
                return a < b
            }) else { break }
            var trial = session
            trial[best].dose.sets += 1
            guard Self.estimatedMinutes(trial) <= minutes else { break }
            session = trial
            for group in groups(of: session[best].exerciseID) { weekly[group, default: 0] += 1 }
        }
        return session
    }

    /// Other exercises the user could do instead of `exerciseID` today, best first.
    public func alternatives(
        to exerciseID: ExerciseID,
        gym: Gym,
        conditions: [HealthCondition],
        on date: Date,
        limit: Int = 5
    ) -> [Exercise] {
        let aggravating = Set(conditions.filter { $0.status != .resolved }.flatMap(\.aggravatingMovements))
        return library.substitutes(for: exerciseID, at: gym, on: date, limit: limit + 3)
            .filter { !aggravating.contains($0.pattern) }
            .prefix(limit)
            .map { $0 }
    }

    /// The dose for an exercise the user adds or swaps in, or nil if it isn't safe today.
    public func dose(
        for exercise: Exercise,
        role: ExerciseRole,
        profile: AthleteProfile,
        conditions: [HealthCondition],
        history: TrainingHistory,
        on date: Date,
        calendar: Calendar = .current
    ) -> Dose? {
        let context = SessionContext(
            profile: profile,
            conditions: conditions.filter { $0.status != .resolved },
            increments: increments
        )
        let exerciseHistory = history.exerciseHistory(for: exercise.id, on: CalendarDay(date, calendar: calendar))
        return Prescriber.prescribe(exercise, role: role, history: exerciseHistory, context: context).dose
    }

    // MARK: Choosing and trimming

    /// The hardest exercises a user at `experience` gets offered.
    static func allowedDifficulty(for experience: ExperienceLevel) -> Difficulty {
        switch experience {
        case .beginner: .beginner
        case .intermediate: .intermediate
        case .advanced: .advanced
        }
    }

    /// Whether `a` is a better choice than `b` for `slot`: what the user did last time first,
    /// then exercises that can be loaded for strength work, then the hardest the user is
    /// ready for, then by name so the order is stable.
    private func rank(_ a: Exercise, _ b: Exercise, slot: Slot, history: TrainingHistory, profile: AthleteProfile) -> Bool {
        let lastA = history.lastSession(of: a.id)
        let lastB = history.lastSession(of: b.id)
        if (lastA != nil) != (lastB != nil) { return lastA != nil }
        if let lastA, let lastB, lastA != lastB { return lastA > lastB }
        if slot.role == .main, a.isBodyweight != b.isBodyweight { return !a.isBodyweight }
        if a.difficulty != b.difficulty { return a.difficulty > b.difficulty }
        return a.name < b.name
    }

    /// Estimated minutes for `exercises`: each set's work plus the rest after it, warm-ups included.
    public static func estimatedMinutes(_ exercises: [PlannedExercise]) -> Int {
        let seconds = exercises.reduce(0) { total, exercise in
            total + exercise.dose.sets * (secondsPerSet + exercise.dose.restSeconds)
                + exercise.warmUps.count * (WarmUp.secondsPerSet + WarmUp.restSeconds)
        }
        return Int((Double(seconds) / 60).rounded(.up))
    }

    /// Trims to fit `minutes`: accessories go first, from the end, keeping at least
    /// `minimumExercises`, then a set at a time from the longest exercises. Every exercise keeps
    /// at least one set. See docs/SPEC.md section 4.1.
    static func fit(_ exercises: [PlannedExercise], into minutes: Int) -> [PlannedExercise] {
        var session = exercises
        while estimatedMinutes(session) > minutes, session.count > minimumExercises,
              let index = session.lastIndex(where: { $0.role == .accessory }) {
            session.remove(at: index)
        }
        while estimatedMinutes(session) > minutes,
              let index = session.indices.filter({ session[$0].dose.sets > 1 }).max(by: { session[$0].dose.sets < session[$1].dose.sets }) {
            session[index].dose.sets -= 1
        }
        return session
    }
}
