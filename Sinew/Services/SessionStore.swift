import Foundation
import Observation
import SinewKit

/// The session in progress and the sessions the user has finished, stored on the device only.
/// The session in progress is saved after every change, so closing the app mid-workout loses nothing.
@MainActor
@Observable
final class SessionStore {
    private(set) var active: WorkoutSession?
    /// The cardio session in progress: on its own, or a finisher after `active` has ended.
    private(set) var activeCardio: CardioSession?
    private(set) var history = TrainingHistory()

    /// Called after every change to the session in progress, including starting and ending it,
    /// so the watch always has the latest, even while the app is in the background.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let activeFile: PersistedFile<WorkoutSession>
    @ObservationIgnored private let historyFile: PersistedFile<TrainingHistory>
    @ObservationIgnored private let cardioFile: PersistedFile<CardioSession>

    /// - Parameter directory: Where to save. `nil` keeps everything in memory (previews and tests).
    init(directory: URL?) {
        // Training logs can reveal health: readable only while the phone is unlocked or the file is open.
        activeFile = PersistedFile(url: directory?.appendingPathComponent("active-session.json"), protection: .completeFileProtectionUnlessOpen)
        historyFile = PersistedFile(url: directory?.appendingPathComponent("training-history.json"), protection: .completeFileProtectionUnlessOpen)
        cardioFile = PersistedFile(url: directory?.appendingPathComponent("active-cardio.json"), protection: .completeFileProtectionUnlessOpen)
        active = activeFile.load()
        activeCardio = cardioFile.load()
        history = historyFile.load() ?? TrainingHistory()
    }

    /// The default location: Application Support.
    nonisolated static func defaultDirectory() -> URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    /// Whether a session, strength or cardio, was finished on `day`.
    func trained(on day: CalendarDay) -> Bool {
        history.sessions.contains { $0.day == day } || history.cardio.contains { $0.day == day }
    }

    func start(_ session: WorkoutSession) {
        active = session
        activeFile.save(session)
        onChange?()
    }

    /// Changes the session in progress and saves it.
    func update(_ change: (inout WorkoutSession) -> Void) {
        guard var session = active else { return }
        change(&session)
        active = session
        activeFile.save(session)
        onChange?()
    }

    /// Ends the session in progress and keeps what was done.
    @discardableResult
    func finish(at now: Date) -> TrainingHistory.SessionRecord? {
        guard var session = active else { return nil }
        session.finish(at: now)
        let record = session.record(at: now)
        history.record(record)
        historyFile.save(history)
        discard()
        return record
    }

    /// Throws away the session in progress without keeping it.
    func discard() {
        active = nil
        activeFile.delete()
        onChange?()
    }

    // MARK: Cardio

    func startCardio(_ session: CardioSession) {
        activeCardio = session
        cardioFile.save(session)
        onChange?()
    }

    /// Changes the cardio session in progress and saves it.
    func updateCardio(_ change: (inout CardioSession) -> Void) {
        guard var session = activeCardio else { return }
        change(&session)
        activeCardio = session
        cardioFile.save(session)
        onChange?()
    }

    /// Ends the cardio session in progress and keeps it, with how it felt.
    @discardableResult
    func finishCardio(at now: Date, effort: CardioEffort?, distanceKm: Double? = nil) -> CardioRecord? {
        guard var session = activeCardio else { return nil }
        let record = session.finish(at: now, effort: effort, distanceKm: distanceKm)
        history.recordCardio(record)
        historyFile.save(history)
        discardCardio()
        return record
    }

    /// Throws away the cardio session in progress without keeping it.
    func discardCardio() {
        activeCardio = nil
        cardioFile.delete()
        onChange?()
    }
}
