/// Who the dose is for.
public struct AthleteProfile: Codable, Sendable, Hashable {
    public var age: Int
    public var experience: ExperienceLevel
    public var primaryGoal: Goal

    public init(age: Int, experience: ExperienceLevel, primaryGoal: Goal) {
        self.age = age
        self.experience = experience
        self.primaryGoal = primaryGoal
    }

    /// 50 and over: start lower on volume and recover longer. See docs/SPEC.md section 4.1.
    public var isOlderAdult: Bool { age >= 50 }

    /// 65 and over: add a balance and fall-prevention block.
    public var needsBalanceWork: Bool { age >= 65 }
}

/// Evidence-based starting points for sets, reps, effort and rest.
/// These are the tables in docs/SPEC.md section 4.1.
public enum DoseGuidelines {
    /// The goals the dose tables are written for. Other goals map onto one of these.
    enum DoseGoal {
        case strength, muscleGain, generalHealth, endurance, conservative
    }

    static func doseGoal(for goal: Goal) -> DoseGoal {
        switch goal {
        case .strength, .sportSpecific: .strength
        case .muscleGain: .muscleGain
        case .fatLoss, .generalHealth: .generalHealth
        case .endurance: .endurance
        // Mobility work and returning from injury favour moderate reps with plenty in reserve.
        case .mobility, .returnFromInjury: .conservative
        }
    }

    public static func repRange(for goal: Goal, role: ExerciseRole) -> RepRange {
        switch (role, doseGoal(for: goal)) {
        case (.rehab, _): RepRange(10, 15)
        case (.main, .strength): RepRange(3, 6)
        case (.main, .muscleGain), (.main, .generalHealth), (.main, .conservative): RepRange(6, 12)
        case (.main, .endurance): RepRange(12, 20)
        case (.accessory, .strength): RepRange(6, 12)
        case (.accessory, .muscleGain): RepRange(8, 20)
        case (.accessory, .generalHealth), (.accessory, .conservative): RepRange(10, 20)
        case (.accessory, .endurance): RepRange(15, 25)
        }
    }

    public static func effort(for goal: Goal, role: ExerciseRole) -> RIRTarget {
        if role == .rehab { return RIRTarget(3, 5) }
        switch doseGoal(for: goal) {
        case .muscleGain: return RIRTarget(0, 3)
        case .conservative: return RIRTarget(2, 3)
        case .strength, .generalHealth, .endurance: return RIRTarget(1, 3)
        }
    }

    public static func restSeconds(for goal: Goal, role: ExerciseRole) -> Int {
        switch (role, doseGoal(for: goal)) {
        case (.rehab, _): 45
        case (.main, .strength): 180
        case (.main, .endurance): 60
        case (.main, _): 120
        case (.accessory, .endurance): 45
        case (.accessory, _): 75
        }
    }

    /// Default sets for one exercise in one session.
    public static func setsPerExercise(role: ExerciseRole, experience: ExperienceLevel) -> Int {
        switch role {
        case .rehab: 2
        case .main: experience == .beginner ? 3 : 4
        case .accessory: experience == .beginner ? 2 : 3
        }
    }

    /// Hard sets per muscle group per week: the full range for this training age.
    public static func weeklySetRange(for experience: ExperienceLevel) -> ClosedRange<Int> {
        switch experience {
        case .beginner: 6...10
        case .intermediate: 10...14
        case .advanced: 12...20
        }
    }

    /// Where weekly volume starts for a new user. Beginners and older adults start at the
    /// bottom of the range; others a little above it. Progression adds sets from here.
    public static func startingWeeklySets(for profile: AthleteProfile) -> Int {
        let range = weeklySetRange(for: profile.experience)
        if profile.experience == .beginner || profile.isOlderAdult { return range.lowerBound }
        return min(range.lowerBound + 2, range.upperBound)
    }

    /// The starting dose for an exercise, before readiness, conditions or deloads.
    public static func startingDose(for profile: AthleteProfile, role: ExerciseRole) -> Dose {
        Dose(
            sets: setsPerExercise(role: role, experience: profile.experience),
            reps: repRange(for: profile.primaryGoal, role: role),
            effort: effort(for: profile.primaryGoal, role: role),
            restSeconds: restSeconds(for: profile.primaryGoal, role: role)
                + (profile.isOlderAdult && role != .rehab ? 30 : 0)
        )
    }

    /// Effort for calibration sessions, when the user is finding a starting load.
    public static let calibrationEffort = RIRTarget(3, 4)
}
