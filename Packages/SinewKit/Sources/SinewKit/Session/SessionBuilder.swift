import Foundation

/// One exercise in today's plan, with the engine's dose.
public struct PlannedExercise: Codable, Sendable, Hashable {
    public var exerciseID: ExerciseID
    public var role: ExerciseRole
    public var dose: Dose

    public init(exerciseID: ExerciseID, role: ExerciseRole, dose: Dose) {
        self.exerciseID = exerciseID
        self.role = role
        self.dose = dose
    }
}

/// Today's session, before it starts.
public enum SessionPlan: Sendable, Hashable {
    case training([PlannedExercise])
    /// The user asked for a rest day.
    case restDay
}

/// Builds today's session: a full-body workout from what the user's gym has, shaped by their
/// goals, experience, conditions and today's change, and dosed by `Prescriber`.
/// See docs/SPEC.md sections 3.5 and 4.1.
///
/// It's rules-based and deterministic: two full-body sessions alternate, and each slot gets
/// the best exercise the gym can do, preferring what the user did there last time so loads
/// keep progressing.
public struct SessionBuilder: Sendable {
    /// A place in the session: the movement pattern it trains and how heavy it is.
    public struct Slot: Sendable, Hashable {
        public var pattern: MovementPattern
        public var role: ExerciseRole

        public init(_ pattern: MovementPattern, _ role: ExerciseRole) {
            self.pattern = pattern
            self.role = role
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
    /// "Upper body" or "Full body". Core, carries and isolation work don't change it.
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
        case []: return patterns.allSatisfy { $0 == .mobility || $0 == .rehab } && !patterns.isEmpty ? "Mobility" : "Accessories"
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

    /// Today's plan. `history` decides which of the two sessions comes next and keeps the
    /// exercises and loads the user has been progressing.
    public func plan(
        profile: AthleteProfile,
        gym: Gym,
        conditions: [HealthCondition],
        adjustment: SessionAdjustment?,
        history: TrainingHistory,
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
            readiness: adjustment?.intensity == .lighter ? .poor : nil,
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

        let slots = Self.rotation[history.completedSessions % Self.rotation.count]
        for slot in slots {
            let candidates = available
                .filter { $0.pattern == slot.pattern && suits($0) }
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

        var session = rehab + planned
        if let minutes = adjustment?.maxMinutes {
            session = Self.fit(session, into: minutes)
        }
        return .training(session)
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

    /// Estimated minutes for `exercises`: each set's work plus the rest after it.
    public static func estimatedMinutes(_ exercises: [PlannedExercise]) -> Int {
        let seconds = exercises.reduce(0) { total, exercise in
            total + exercise.dose.sets * (secondsPerSet + exercise.dose.restSeconds)
        }
        return Int((Double(seconds) / 60).rounded(.up))
    }

    /// Trims to fit `minutes`: accessories go first, from the end, then a set at a time from
    /// the longest exercises. Every exercise keeps at least one set. See docs/SPEC.md section 4.1.
    static func fit(_ exercises: [PlannedExercise], into minutes: Int) -> [PlannedExercise] {
        var session = exercises
        while estimatedMinutes(session) > minutes,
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
