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
    /// Set when a change made on the watch couldn't reach the phone.
    var commandError: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let connection: WCSession?
    @ObservationIgnored private var restAlert: Task<Void, Never>?
    @ObservationIgnored private var lastReport: Date?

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

    /// Sends the workout's active energy to the phone, which records each set's calories from it.
    /// At most every few seconds while it changes; straight away when the workout ends.
    func report(workoutStartedAt: Date?, activeEnergyKcal: Double, now: Date = .now) {
        guard let connection, connection.activationState == .activated, connection.isReachable else { return }
        let report = workoutStartedAt.map {
            WatchWorkoutReport(workoutStartedAt: $0, activeEnergyKcal: activeEnergyKcal, reportedAt: now)
        }
        if report != nil, let lastReport, now.timeIntervalSince(lastReport) < Self.reportInterval { return }
        lastReport = report == nil ? nil : now
        connection.sendMessage([WatchWorkoutReport.messageKey: WatchWorkoutReport.messageValue(report)], replyHandler: nil)
    }

    private static let reportInterval: TimeInterval = 5

    /// Asks the phone to make `entryID` the next exercise. The phone sends back the session with
    /// it selected. Returns false when the phone can't be reached.
    @discardableResult
    func doNext(_ entryID: UUID) -> Bool {
        guard let connection, connection.activationState == .activated, connection.isReachable else {
            commandError = Self.unreachable
            return false
        }
        let command = WatchSessionCommand.doNext(entryID)
        connection.sendMessage([WatchSessionCommand.messageKey: command.messageValue], replyHandler: nil) { _ in
            Task { @MainActor in self.commandError = Self.unreachable }
        }
        return true
    }

    private static let unreachable = "Couldn't reach your iPhone. Bring it closer and try again, or change it on the phone."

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
