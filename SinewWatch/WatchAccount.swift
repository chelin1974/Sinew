import Foundation
import Observation
import SinewKit
import WatchConnectivity

/// Whether the user is signed in on their iPhone. The watch can't sign in by itself, so it
/// follows what the phone last sent, and remembers it for when the phone isn't nearby.
@MainActor
@Observable
final class WatchAccount: NSObject {
    private(set) var isSignedIn: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: WCSession?

    private static let signedInKey = "signedInOnPhone"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isSignedIn = defaults.bool(forKey: Self.signedInKey)
        session = WCSession.isSupported() ? .default : nil
        super.init()
        session?.delegate = self
        session?.activate()
    }

    fileprivate func update(signedIn: Bool) {
        isSignedIn = signedIn
        defaults.set(signedIn, forKey: Self.signedInKey)
    }
}

extension WatchAccount: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        // The latest context the phone sent while the watch app wasn't running.
        guard let signedIn = WatchSignIn.signedIn(in: session.receivedApplicationContext) else { return }
        Task { @MainActor in self.update(signedIn: signedIn) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let signedIn = WatchSignIn.signedIn(in: context) else { return }
        Task { @MainActor in self.update(signedIn: signedIn) }
    }
}
