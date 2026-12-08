import Foundation
import SinewKit
import WatchConnectivity

/// Tells the Apple Watch app whether the user is signed in on the iPhone. The state goes in the
/// WatchConnectivity application context, so the watch gets the latest one even if it was off.
@MainActor
final class WatchSync: NSObject {
    private let session: WCSession?
    private var signedIn: Bool?

    override init() {
        session = WCSession.isSupported() ? .default : nil
        super.init()
        session?.delegate = self
        session?.activate()
    }

    func update(signedIn: Bool) {
        self.signedIn = signedIn
        send()
    }

    private func send() {
        guard let session, session.activationState == .activated, let signedIn else { return }
        // Fails when no watch is paired or the watch app isn't installed; nothing to tell then.
        try? session.updateApplicationContext(WatchSignIn.context(signedIn: signedIn))
    }
}

extension WatchSync: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in self.send() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched to another watch: start talking to it.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
