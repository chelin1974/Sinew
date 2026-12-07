import Foundation
import Observation
import SinewKit

/// The user's goals, health conditions and today's session change, stored on the device only.
@MainActor
@Observable
final class ProfileStore {
    private(set) var profile = TrainingProfile()
    private(set) var conditions: [HealthCondition] = []
    /// Kept only for the day it was made; see `adjustment(on:)`.
    private(set) var sessionAdjustment: SessionAdjustment?

    @ObservationIgnored private let file: PersistedFile<Snapshot>

    private struct Snapshot: Codable {
        var profile: TrainingProfile
        var conditions: [HealthCondition]
        var sessionAdjustment: SessionAdjustment?
    }

    /// - Parameter fileURL: Where to save. `nil` keeps everything in memory (previews and tests).
    init(fileURL: URL?) {
        // Health data: readable only while the phone is unlocked or the file is already open.
        file = PersistedFile(url: fileURL, protection: .completeFileProtectionUnlessOpen)
        if let snapshot = file.load() {
            profile = snapshot.profile
            conditions = snapshot.conditions
            sessionAdjustment = snapshot.sessionAdjustment
        }
    }

    /// The default location: `profile.json` in Application Support.
    nonisolated static func defaultFileURL() -> URL? {
        PersistedFile<Data>.applicationSupport("profile.json")
    }

    /// Today's session change, if one was made today.
    func adjustment(on day: CalendarDay) -> SessionAdjustment? {
        sessionAdjustment?.day == day ? sessionAdjustment : nil
    }

    func update(profile: TrainingProfile, conditions: [HealthCondition], sessionAdjustment: SessionAdjustment?) {
        self.profile = profile
        self.conditions = conditions
        self.sessionAdjustment = sessionAdjustment
        save()
    }

    func deleteCondition(_ id: UUID) {
        conditions.removeAll { $0.id == id }
        save()
    }

    func clearSessionAdjustment() {
        sessionAdjustment = nil
        save()
    }

    private func save() {
        file.save(Snapshot(profile: profile, conditions: conditions, sessionAdjustment: sessionAdjustment))
    }
}
