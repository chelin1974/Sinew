import Foundation

/// The cardio session in progress, as the watch gets it: in the same WatchConnectivity
/// application context as the strength session, so the watch works out the current segment
/// with the same code as the phone.
extension CardioSession {
    /// The application-context key. A missing or empty value means no cardio is running.
    public static let contextKey = "cardio"

    /// The session as an application-context value: JSON data, or empty data for none.
    public static func contextValue(_ session: CardioSession?) -> Data {
        guard let session else { return Data() }
        return (try? JSONEncoder().encode(session)) ?? Data()
    }

    /// The cardio session in a received context, or nil if none is running.
    public static func session(in context: [String: Any]) -> CardioSession? {
        guard let data = context[contextKey] as? Data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(CardioSession.self, from: data)
    }
}

/// What Apple Health records a cardio session as. The apps map it to HealthKit's activity types.
public enum CardioActivity: String, Sendable, Hashable {
    case walking
    case running
    case cycling
    case rowing
}

extension CardioPlan {
    /// Treadmill sessions are runs from 7 km/h, walks below.
    public var activity: CardioActivity {
        switch machine {
        case .treadmill: (mainSettings?.speedKmh ?? 0) >= 7 ? .running : .walking
        case .bike: .cycling
        case .rower: .rowing
        }
    }
}
