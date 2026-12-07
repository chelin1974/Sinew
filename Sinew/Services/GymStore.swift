import Foundation
import Observation
import SinewKit

/// The user's saved gyms, stored in a file on the device only.
///
/// Gym locations never leave the phone (docs/SPEC.md section 8).
@MainActor
@Observable
final class GymStore {
    private(set) var gyms: [Gym] = []
    private(set) var lastUsedGymID: UUID?

    @ObservationIgnored private let file: PersistedFile<Snapshot>

    private struct Snapshot: Codable {
        var gyms: [Gym]
        var lastUsedGymID: UUID?
    }

    /// - Parameter fileURL: Where to save. `nil` keeps everything in memory (previews and tests).
    init(fileURL: URL?) {
        file = PersistedFile(url: fileURL)
        if let snapshot = file.load() {
            gyms = snapshot.gyms
            lastUsedGymID = snapshot.lastUsedGymID
        }
    }

    /// The default location: `gyms.json` in Application Support.
    nonisolated static func defaultFileURL() -> URL? {
        PersistedFile<Snapshot>.applicationSupport("gyms.json")
    }

    func gym(_ id: UUID?) -> Gym? {
        guard let id else { return nil }
        return gyms.first { $0.id == id }
    }

    func add(_ gym: Gym) {
        gyms.append(gym)
        save()
    }

    func update(_ gym: Gym) {
        guard let index = gyms.firstIndex(where: { $0.id == gym.id }) else { return }
        gyms[index] = gym
        save()
    }

    func delete(_ id: UUID) {
        gyms.removeAll { $0.id == id }
        if lastUsedGymID == id { lastUsedGymID = nil }
        save()
    }

    func markUsed(_ id: UUID) {
        guard lastUsedGymID != id, gyms.contains(where: { $0.id == id }) else { return }
        lastUsedGymID = id
        save()
    }

    // MARK: Persistence

    private func save() {
        file.save(Snapshot(gyms: gyms, lastUsedGymID: lastUsedGymID))
    }
}
