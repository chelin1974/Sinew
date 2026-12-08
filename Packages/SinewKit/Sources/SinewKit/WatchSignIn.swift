import Foundation

/// The iPhone's sign-in state as the Apple Watch app receives it, in the WatchConnectivity
/// application context. The watch can't sign in by itself, so it follows the phone.
public enum WatchSignIn {
    public static let contextKey = "signedIn"

    /// The application context the phone sends.
    public static func context(signedIn: Bool) -> [String: Any] {
        [contextKey: signedIn]
    }

    /// The state in a received context, or nil if it doesn't say.
    public static func signedIn(in context: [String: Any]) -> Bool? {
        context[contextKey] as? Bool
    }
}
