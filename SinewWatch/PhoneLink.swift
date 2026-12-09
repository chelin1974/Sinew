import Foundation
import Observation
import SinewKit
import WatchConnectivity
import WatchKit

/// What the watch knows from the iPhone: whether the user is signed in there, and the session
/// running in the iPhone app. The watch can't sign in by itself, so it follows the phone, and
/// remembers the sign-in for when the phone isn't nearby.
///
/// The user can run the session from the watch too. Each change goes to the phone as a
/// command, and shows here straight away; the phone's next snapshot confirms it.
@MainActor
@Observable
final class PhoneLink: NSObject {
    private(set) var isSignedIn: Bool
    /// The session in progress on the phone, with the changes made here that it hasn't
    /// confirmed yet.
    private(set) var session: WatchSessionSnapshot?
    /// Set when a change made on the watch couldn't reach the phone.
    var commandError: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let connection: WCSession?
    @ObservationIgnored private var restAlert: Task<Void, Never>?
    @ObservationIgnored private var lastReport: Date?
    /// The session as the phone last sent it.
    @ObservationIgnored private var received: WatchSessionSnapshot?
    /// Commands sent that the phone hasn't acknowledged yet, with when they were sent.
    @ObservationIgnored private var pending: [(command: WatchSessionCommand, sentAt: Date)] = []
    /// Starts from the clock, so it keeps rising when the watch app restarts.
    @ObservationIgnored private var lastSequence = Int(Date().timeIntervalSince1970 * 1000)
    /// Set in previews: commands change the session here without a phone.
    @ObservationIgnored private var isPreview = false

    private static let signedInKey = "signedInOnPhone"
    /// A command the phone hasn't acknowledged by then is assumed lost, and stops showing.
    private static let pendingTimeout: TimeInterval = 10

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
        link.isPreview = true
        link.isSignedIn = true
        link.received = session
        link.session = session
        return link
    }
    #endif

    fileprivate func apply(signedIn: Bool?, session: WatchSessionSnapshot?) {
        if let signedIn {
            isSignedIn = signedIn
            defaults.set(signedIn, forKey: Self.signedInKey)
        }
        received = session
        refresh()
    }

    // MARK: Changing the session

    /// Sends a change to the phone and shows it straight away.
    func send(_ action: WatchSessionCommand.Action, now: Date = .now) {
        lastSequence += 1
        let command = WatchSessionCommand(sequence: lastSequence, action: action)
        if isPreview {
            received = received?.applying(action, at: now)
            refresh(now: now)
            return
        }
        guard let connection, connection.activationState == .activated, connection.isReachable else {
            commandError = Self.unreachable
            return
        }
        pending.append((command, now))
        refresh(now: now)
        connection.sendMessage([WatchSessionCommand.messageKey: command.messageValue], replyHandler: nil) { _ in
            Task { @MainActor in self.failed(command) }
        }
    }

    private static let unreachable = "Couldn't reach your iPhone. Keep it nearby and try again."

    private func failed(_ command: WatchSessionCommand) {
        pending.removeAll { $0.command == command }
        commandError = Self.unreachable
        refresh()
    }

    /// The phone's session with the changes it hasn't confirmed yet laid over it.
    private func refresh(now: Date = .now) {
        let acknowledged = received?.acknowledged ?? 0
        pending.removeAll { $0.command.sequence <= acknowledged || now.timeIntervalSince($0.sentAt) > Self.pendingTimeout }
        let shown = received.map { received in
            pending.reduce(received) { $0.applying($1.command.action, at: $1.sentAt) }
        }
        guard shown != session else { return }
        session = shown
        scheduleRestAlert()
    }

    // MARK: Workout energy

    /// Sends the workout's active energy and heart rate to the phone, which records each set's
    /// calories from it. At most every few seconds while it changes; straight away when the
    /// workout ends.
    func report(_ report: WatchWorkoutReport?, now: Date = .now) {
        guard let connection, connection.activationState == .activated, connection.isReachable else { return }
        if report != nil, let lastReport, now.timeIntervalSince(lastReport) < Self.reportInterval { return }
        lastReport = report == nil ? nil : now
        connection.sendMessage([WatchWorkoutReport.messageKey: WatchWorkoutReport.messageValue(report)], replyHandler: nil)
    }

    private static let reportInterval: TimeInterval = 5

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
