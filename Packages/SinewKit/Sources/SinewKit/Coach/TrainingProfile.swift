/// What the user is training for. See docs/SPEC.md section 3.1.
public struct TrainingProfile: Codable, Sendable, Hashable {
    /// Most important first.
    public var goals: [Goal]
    /// For example "a hike in the Alps".
    public var targetEvent: String?
    public var targetDate: CalendarDay?
    /// Optional. Used only for the eating-risk screen (`EatingRiskScreen`).
    public var heightCm: Double?

    public init(goals: [Goal] = [.generalHealth], targetEvent: String? = nil, targetDate: CalendarDay? = nil, heightCm: Double? = nil) {
        self.goals = goals
        self.targetEvent = targetEvent
        self.targetDate = targetDate
        self.heightCm = heightCm
    }
}
