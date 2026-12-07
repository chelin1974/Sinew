import Foundation

/// What the app should show for "where are you training today?".
public enum GymSuggestion: Sendable, Hashable {
    /// The user has no gyms saved yet.
    case noGyms
    /// Location recognised the gym; show it with an option to change.
    case detected(Gym)
    /// Ask the user, from `options`, with `preselected` chosen by default.
    case choose(options: [Gym], preselected: Gym?)

    /// Decides what to show.
    /// - Parameters:
    ///   - match: The location match, or nil if location isn't available (no permission, no fix).
    ///   - gyms: All saved gyms.
    ///   - lastUsedGymID: The gym used most recently, if any.
    public static func make(match: GymMatch?, gyms: [Gym], lastUsedGymID: UUID?) -> GymSuggestion {
        guard !gyms.isEmpty else { return .noGyms }
        let lastUsed = gyms.first { $0.id == lastUsedGymID }

        switch match {
        case .at(let gym, _):
            return .detected(gym)
        case .ambiguous(let candidates):
            let preselected = candidates.first { $0.id == lastUsedGymID } ?? candidates.first
            return .choose(options: candidates, preselected: preselected)
        case .noMatch, .unreliable, nil:
            return .choose(options: gyms, preselected: lastUsed ?? gyms.first)
        }
    }

    /// The gym to use if the user doesn't change anything.
    public var gym: Gym? {
        switch self {
        case .noGyms: nil
        case .detected(let gym): gym
        case .choose(_, let preselected): preselected
        }
    }
}
