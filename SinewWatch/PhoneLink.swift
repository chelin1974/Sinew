import Foundation
import Observation
import SinewKit
import WatchConnectivity
import WatchKit

/// What the watch knows from the iPhone: whether the user is signed in there, and the session
/// running in the iPhone app. The watch can't sign in by itself, so it follows the phone, and
/// remembers the sign-in for when the phone isn't nearby.
@MainActor
@Observable
final class PhoneLink: NSObject {
    private(set) var isSignedIn: Bool
    /// The session in progress on the phone: exercise, sets done, reps, weight and rest.
    private(set) var session: WatchSessionSnapshot?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let connection: WCSession?
    @ObservationIgnored private var restAlert: Task<Void, Never>?

    private static let signedInKey = "signedInOnPhone"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isSignedIn = defaults.bool(forKey: Self.signedInKey)
        connection = WCSession.isSupported() ? .default : nil
        super.init()
        connection?.delegate = self
        connection?.activate()
    }

    #if DEBUG
    /// Previews: signed in, with `session` running on the phone.
    static func preview(session: WatchSessionSnapshot?) -> PhoneLink {
        let link = PhoneLink(defaults: UserDefaults(suiteName: "preview-\(UUID().uuidString)")!)
        link.isSignedIn = true
        link.session = session
        return link
    }
    #endif

    fileprivate func apply(signedIn: Bool?, session: WatchSessionSnapshot?) {
        if let signedIn {
            isSignedIn = signedIn
            defaults.set(signedIn, forKey: Self.signedInKey)
        }
        guard session != self.session else { return }
        self.session = session
        scheduleRestAlert()
    }

    /// A tap on the wrist when rest is over, while the watch app is open. When it isn't, the
    /// phone's "Rest over" notification reaches the watch instead.
    private func scheduleRestAlert() {
        restAlert?.cancel()
        guard let remaining = session?.restRemaining(at: .now), remaining > 0 else { return }
        restAlert = Task {
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        // The latest context the phone sent while the watch app wasn't running.
        receive(session.receivedApplicationContext)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        receive(context)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    /// Reads what the phone sent here, so nothing that isn't Sendable crosses to the main actor.
    private nonisolated func receive(_ context: [String: Any]) {
        guard !context.isEmpty else { return }
        let signedIn = WatchSignIn.signedIn(in: context)
        let session = WatchSessionSnapshot.snapshot(in: context)
        Task { @MainActor in self.apply(signedIn: signedIn, session: session) }
    }
}
