/// What the user is training for. See docs/SPEC.md section 3.1.
public struct TrainingProfile: Codable, Sendable, Hashable {
    /// Most important first.
    public var goals: [Goal]
    /// For example "a hike in the Alps".
    public var targetEvent: String?
    public var targetDate: CalendarDay?
    /// Optional. Used only for the eating-risk screen (`EatingRiskScreen`).
    public var heightCm: Double?
    /// Asked once before the first session; the engine needs it for volume and recovery.
    public var age: Int?
    public var experience: ExperienceLevel?

    public init(
        goals: [Goal] = [.generalHealth],
        targetEvent: String? = nil,
        targetDate: CalendarDay? = nil,
        heightCm: Double? = nil,
        age: Int? = nil,
        experience: ExperienceLevel? = nil
    ) {
        self.goals = goals
        self.targetEvent = targetEvent
        self.targetDate = targetDate
        self.heightCm = heightCm
        self.age = age
        self.experience = experience
    }

    /// Ages Sinew plans sessions for.
    public static let ageRange = 13...100

    /// What the engine needs to plan a session, or nil until age and experience are known.
    public var athleteProfile: AthleteProfile? {
        guard let age, Self.ageRange.contains(age), let experience else { return nil }
        return AthleteProfile(age: age, experience: experience, primaryGoal: goals.first ?? .generalHealth)
    }
}
