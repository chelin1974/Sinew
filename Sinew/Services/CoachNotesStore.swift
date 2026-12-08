import Foundation
import Observation
import SinewKit

/// What the coach remembers about the user, stored on the device only.
/// The coach saves and forgets notes as it chats; the user can delete them in Profile.
@MainActor
@Observable
final class CoachNotesStore {
    /// Oldest first.
    private(set) var notes: [CoachNote] = []

    @ObservationIgnored private let file: PersistedFile<[CoachNote]>

    /// - Parameter fileURL: Where to save. `nil` keeps everything in memory (previews and tests).
    init(fileURL: URL?) {
        // Personal details: readable only while the phone is unlocked or the file is already open.
        file = PersistedFile(url: fileURL, protection: .completeFileProtectionUnlessOpen)
        notes = file.load() ?? []
    }

    /// The default location: `coach-notes.json` in Application Support.
    nonisolated static func defaultFileURL() -> URL? {
        PersistedFile<Data>.applicationSupport("coach-notes.json")
    }

    /// Applies a change from the coach. Returns what happened, or nil if nothing changed.
    func apply(_ change: CoachMemoryChange) -> CoachMemoryChange.Outcome? {
        guard let outcome = change.apply(to: &notes) else { return nil }
        file.save(notes)
        return outcome
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        file.save(notes)
    }
}
