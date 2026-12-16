import Foundation
import Observation
import SinewKit
import WatchConnectivity
import WatchKit
import WidgetKit

/// What the watch knows from the iPhone: whether the user is signed in there, and the session
/// running in the iPhone app. The watch can't sign in by itself, so it follows the phone, and
/// remembers the sign-in for when the phone isn't nearby.
///
/// The user can run the session from the watch too. Each change goes to the phone as a
/// command, and shows here straight away; the phone's next snapshot confirms it. When the
/// phone is out of reach, changes queue up and reach it in order once it's back.
///
/// It also keeps today's plan for the watch face complication, and the user's age for
/// heart-rate zones.
@MainActor
@Observable
final class PhoneLink: NSObject {
    private(set) var isSignedIn: Bool
    /// The session in progress on the phone, with the changes made here that it hasn't
    /// confirmed yet.
    private(set) var session: WatchSessionSnapshot?
    /// Set when a change made on the watch couldn't reach the phone.
    var commandError: String?
    /// Changes made here are queued until the phone is back in reach.
    private(set) var isWaitingForPhone = false
    /// Heart-rate zones from the user's age, once the phone has sent it.
    private(set) var zones: HeartRateZones?
    /// Cardio running on the phone, on its own or as a finisher.
    private(set) var cardio: CardioSession?
    /// The user pressed Done exercising here: the phone finishes, or adds a cardio finisher.
    private(set) var isHandedBack = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let connection: WCSession?
    @ObservationIgnored private var restAlert: Task<Void, Never>?
    @ObservationIgnored private var lastReport: Date?
    /// The session as the phone last sent it.
    @ObservationIgnored private var received: WatchSessionSnapshot?
    /// Commands sent that the phone hasn't acknowledged yet.
    @ObservationIgnored private var pending: [PendingCommand] = []
    @ObservationIgnored private let complication = WatchComplicationStore()
    /// Starts from the clock, so it keeps rising when the watch app restarts.
    @ObservationIgnored private var lastSequence = Int(Date().timeIntervalSince1970 * 1000)
    /// Set in previews: commands change the session here without a phone.
    @ObservationIgnored private var isPreview = false

    private static let signedInKey = "signedInOnPhone"
    private static let ageKey = "ageOnPhone"
    /// A command sent straight away that the phone hasn't acknowledged by then is assumed
    /// lost, and stops showing.
    private static let pendingTimeout: TimeInterval = 10
    /// A queued command shows for this long at most, in case the phone never takes it.
    private static let queuedTimeout: TimeInterval = 3 * 3600

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isSignedIn = defaults.bool(forKey: Self.signedInKey)
        let age = defaults.integer(forKey: Self.ageKey)
        zones = age > 0 ? HeartRateZones(age: age) : nil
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
        link.zones = HeartRateZones(age: 42)
        link.received = session
        link.session = session
        return link
    }
    #endif

    /// Takes in what the phone sent. Not private, so the tests can call it.
    func apply(signedIn: Bool?, session: WatchSessionSnapshot?, age: Int??, dayPlan: WatchDayPlan?, cardio: CardioSession? = nil) {
        // Something new started on the phone, or everything ended: Done exercising no longer applies.
        if cardio?.id != self.cardio?.id || (session == nil) != (received == nil) {
            isHandedBack = false
        }
        self.cardio = cardio
        if let signedIn {
            isSignedIn = signedIn
            defaults.set(signedIn, forKey: Self.signedInKey)
        }
        if let age {
            defaults.set(age ?? 0, forKey: Self.ageKey)
            zones = age.flatMap(HeartRateZones.init(age:))
        }
        if let dayPlan, dayPlan != complication.dayPlan {
            complication.save(dayPlan: dayPlan)
            WidgetCenter.shared.reloadAllTimelines()
        }
        // The session ended on the phone: changes still queued for it no longer apply.
        if session == nil { pending.removeAll() }
        received = session
        refresh()
    }

    // MARK: Changing the session

    /// Done exercising: the phone takes over to finish, or to add a cardio finisher.
    func doneExercising() {
        isHandedBack = true
        send(.doneExercising)
    }

    /// Sends a change to the phone and shows it straight away.
    func send(_ action: WatchSessionCommand.Action, now: Date = .now) {
        lastSequence += 1
        let command = WatchSessionCommand(sequence: lastSequence, action: action)
        if isPreview {
            received = received?.applying(action, at: now)
            refresh(now: now)
            return
        }
        guard let connection, connection.activationState == .activated else {
            commandError = Self.unreachable
            return
        }
        // Once anything is queued, later changes queue behind it, so they arrive in order.
        let waits = !connection.isReachable || pending.contains(where: \.isQueued)
        pending.append(PendingCommand(command: command, sentAt: now, isQueued: waits))
        refresh(now: now)
        if waits {
            connection.transferUserInfo([WatchSessionCommand.messageKey: command.messageValue])
        } else {
            connection.sendMessage([WatchSessionCommand.messageKey: command.messageValue], replyHandler: nil) { _ in
                Task { @MainActor in self.queue(command) }
            }
        }
    }

    private static let unreachable = "Couldn't reach your iPhone. Open Sinew on your iPhone and try again."

    /// A change that didn't get through straight away waits for the phone instead. If it did
    /// get through after all, the phone applies it once.
    private func queue(_ command: WatchSessionCommand) {
        guard let connection, let index = pending.firstIndex(where: { $0.command == command }) else { return }
        pending[index].isQueued = true
        connection.transferUserInfo([WatchSessionCommand.messageKey: command.messageValue])
        refresh()
    }

    /// The phone's session with the changes it hasn't confirmed yet laid over it.
    private func refresh(now: Date = .now) {
        let acknowledged = received?.acknowledged ?? 0
        pending.removeAll { item in
            item.command.sequence <= acknowledged
                || now.timeIntervalSince(item.sentAt) > (item.isQueued ? Self.queuedTimeout : Self.pendingTimeout)
        }
        let waiting = pending.contains(where: \.isQueued)
        if waiting != isWaitingForPhone { isWaitingForPhone = waiting }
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

/// A change sent to the phone that it hasn't acknowledged yet.
private struct PendingCommand {
    let command: WatchSessionCommand
    let sentAt: Date
    /// Waiting for the phone to come back in reach, rather than sent straight away.
    var isQueued: Bool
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
        let age = WatchProfile.age(in: context)
        let dayPlan = WatchDayPlan.plan(in: context)
        let cardio = CardioSession.session(in: context)
        Task { @MainActor in self.apply(signedIn: signedIn, session: session, age: age, dayPlan: dayPlan, cardio: cardio) }
    }
}
