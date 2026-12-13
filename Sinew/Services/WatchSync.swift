import Foundation
import SinewKit
import WatchConnectivity

/// Tells the Apple Watch app whether the user is signed in on the iPhone, what the session in
/// progress looks like, today's plan for the watch face, and the user's age for heart-rate
/// zones. All of it goes in the WatchConnectivity application context, so the watch gets the
/// latest even if it was off; while the watch app is open, changes are also sent straight away.
@MainActor
final class WatchSync: NSObject {
    private let session: WCSession?
    private var signedIn: Bool?
    private var snapshot: WatchSessionSnapshot?
    private var cardio: CardioSession?
    private var dayPlan: WatchDayPlan?
    private var age: Int?
    /// Called with the watch's workout energy and heart rate while it tracks a workout, and nil
    /// when it ends.
    var onWorkoutReport: ((WatchWorkoutReport?) -> Void)?
    /// Called when the user changes the session on the watch: picks an exercise, changes reps or
    /// weight, completes a set or changes the rest.
    var onCommand: ((WatchSessionCommand) -> Void)?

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

    /// The strength session and the cardio session together, in one context, so the watch
    /// sees a finisher take over without a moment where neither is running.
    func update(session snapshot: WatchSessionSnapshot?, cardio: CardioSession?) {
        guard snapshot != self.snapshot || cardio != self.cardio else { return }
        self.snapshot = snapshot
        self.cardio = cardio
        send()
    }

    func update(dayPlan: WatchDayPlan) {
        guard dayPlan != self.dayPlan else { return }
        self.dayPlan = dayPlan
        send()
    }

    func update(age: Int?) {
        guard age != self.age else { return }
        self.age = age
        send()
    }

    private func send() {
        guard let session, session.activationState == .activated, let signedIn else { return }
        // The application context is replaced as a whole, so it always carries both.
        var context = WatchSignIn.context(signedIn: signedIn)
        context[WatchSessionSnapshot.contextKey] = WatchSessionSnapshot.contextValue(snapshot)
        context[CardioSession.contextKey] = CardioSession.contextValue(cardio)
        context[WatchProfile.ageKey] = WatchProfile.contextValue(age: age)
        if let dayPlan { context[WatchDayPlan.contextKey] = dayPlan.data }
        // Fails when no watch is paired or the watch app isn't installed; nothing to tell then.
        try? session.updateApplicationContext(context)
        if session.isReachable {
            session.sendMessage(context, replyHandler: nil)
        }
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

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    /// Changes the watch queued while the phone was out of reach, delivered in order.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }

    private nonisolated func receive(_ message: [String: Any]) {
        if let report = WatchWorkoutReport.report(in: message) {
            Task { @MainActor in self.onWorkoutReport?(report) }
        }
        if let command = WatchSessionCommand.command(in: message) {
            Task { @MainActor in self.onCommand?(command) }
        }
    }
}
