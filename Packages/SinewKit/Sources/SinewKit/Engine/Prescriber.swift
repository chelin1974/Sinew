/// Everything about today that affects the dose.
public struct SessionContext: Sendable, Hashable {
    public var profile: AthleteProfile
    public var conditions: [HealthCondition]
    /// Today's readiness, if the user did the check.
    public var readiness: ReadinessLevel?
    public var isDeloadWeek: Bool
    /// Training is paused for illness or after a red flag. Nothing is prescribed.
    public var isPaused: Bool
    public var increments: LoadIncrements

    public init(
        profile: AthleteProfile,
        conditions: [HealthCondition] = [],
        readiness: ReadinessLevel? = nil,
        isDeloadWeek: Bool = false,
        isPaused: Bool = false,
        increments: LoadIncrements = .standard
    ) {
        self.profile = profile
        self.conditions = conditions
        self.readiness = readiness
        self.isDeloadWeek = isDeloadWeek
        self.isPaused = isPaused
        self.increments = increments
    }
}

/// What the user has done before with this exercise.
public struct ExerciseHistory: Sendable, Hashable {
    /// The working load used last time.
    public var lastLoadKg: Double?
    /// Days since the exercise was last trained.
    public var daysSinceLastTrained: Int?
    /// Sessions in which the exercise was logged.
    public var completedSessions: Int

    public init(lastLoadKg: Double? = nil, daysSinceLastTrained: Int? = nil, completedSessions: Int = 0) {
        self.lastLoadKg = lastLoadKg
        self.daysSinceLastTrained = daysSinceLastTrained
        self.completedSessions = completedSessions
    }

    public static let none = ExerciseHistory()
}

public enum ExclusionReason: Sendable, Hashable {
    case trainingPaused
    case acuteCondition(BodyRegion)
    case exceedsJointLoadLimit(BodyRegion)
}

public enum Prescription: Sendable, Hashable {
    case dose(Dose)
    /// The exercise must not be done today. Pick a substitute or drop it.
    case excluded(ExclusionReason)

    public var dose: Dose? {
        if case .dose(let dose) = self { return dose }
        return nil
    }
}

/// Builds the dose for one exercise in today's session, applying every rule in order:
/// safety boundaries, the starting dose, load (calibration, progression, return from a break),
/// recovering conditions, deload and readiness. See docs/SPEC.md section 4.
public enum Prescriber {
    /// Sessions spent finding a starting load at a conservative effort.
    public static let calibrationSessions = 2

    public static func prescribe(
        _ exercise: Exercise,
        role: ExerciseRole,
        history: ExerciseHistory = .none,
        context: SessionContext
    ) -> Prescription {
        if context.isPaused { return .excluded(.trainingPaused) }

        if let condition = SafetyBoundaries.blockingAcuteCondition(for: exercise, conditions: context.conditions),
           let region = condition.region {
            return .excluded(.acuteCondition(region))
        }
        if let region = SafetyBoundaries.exceededRegion(for: exercise, conditions: context.conditions) {
            return .excluded(.exceedsJointLoadLimit(region))
        }

        var dose = DoseGuidelines.startingDose(for: context.profile, role: role)
        let increment = context.increments.increment(for: exercise)

        if increment > 0 {
            if let last = history.lastLoadKg, history.completedSessions >= calibrationSessions {
                let daysOff = history.daysSinceLastTrained ?? 0
                dose.loadKg = Progression.returnLoad(previous: last, daysOff: daysOff, increment: increment)
            } else {
                dose.isCalibration = true
                dose.effort = DoseGuidelines.calibrationEffort
                dose.loadKg = history.lastLoadKg
            }
        }

        dose = dose.scalingSets(by: SafetyBoundaries.volumeFactor(for: exercise, conditions: context.conditions))
        if context.isDeloadWeek { dose = DeloadPolicy.apply(to: dose) }
        if let readiness = context.readiness { dose = readiness.adjust(dose) }
        return .dose(dose)
    }
}
