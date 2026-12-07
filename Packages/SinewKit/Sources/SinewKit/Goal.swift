/// What the user is training for. See docs/SPEC.md section 3.1.
public enum Goal: String, Codable, Sendable, CaseIterable, Hashable {
    case strength
    case muscleGain
    case fatLoss
    case endurance
    case mobility
    case generalHealth
    case returnFromInjury
    case sportSpecific

    public var displayName: String {
        switch self {
        case .strength: "Strength"
        case .muscleGain: "Muscle gain"
        case .fatLoss: "Fat loss"
        case .endurance: "Endurance"
        case .mobility: "Mobility and flexibility"
        case .generalHealth: "General health"
        case .returnFromInjury: "Return from injury"
        case .sportSpecific: "Sport-specific"
        }
    }
}

/// Training age, used to set starting volume. See docs/SPEC.md section 4.1.
public enum ExperienceLevel: String, Codable, Sendable, CaseIterable, Hashable {
    /// Less than 1 year of consistent training.
    case beginner
    /// 1–3 years.
    case intermediate
    /// More than 3 years.
    case advanced
}
