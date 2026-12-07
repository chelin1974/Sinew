import Foundation
import Testing
@testable import Sinew
import SinewKit

@Suite("Gym store")
@MainActor
struct GymStoreTests {
    let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("gyms-\(UUID().uuidString).json")

    @Test func savesAndReloadsGymsAndLastUsed() {
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let store = GymStore(fileURL: fileURL)
        let main = Gym(
            name: "Main",
            location: GymLocation(coordinate: GeoCoordinate(latitude: 59.33, longitude: 18.07))
        )
        let office = Gym(name: "Office")
        store.add(main)
        store.add(office)
        store.markUsed(office.id)

        let reloaded = GymStore(fileURL: fileURL)
        #expect(reloaded.gyms == [main, office])
        #expect(reloaded.lastUsedGymID == office.id)
    }

    @Test func deletingLastUsedGymClearsIt() {
        let store = GymStore(fileURL: nil)
        let gym = Gym(name: "Main")
        store.add(gym)
        store.markUsed(gym.id)
        store.delete(gym.id)
        #expect(store.gyms.isEmpty)
        #expect(store.lastUsedGymID == nil)
    }

    @Test func markUsedIgnoresUnknownGym() {
        let store = GymStore(fileURL: nil)
        store.markUsed(UUID())
        #expect(store.lastUsedGymID == nil)
    }

    @Test func updateReplacesGym() {
        let store = GymStore(fileURL: nil)
        var gym = Gym(name: "Main")
        store.add(gym)
        gym.name = "Main gym"
        store.update(gym)
        #expect(store.gyms.map(\.name) == ["Main gym"])
    }

    @Test func unreadableFileIsSetAsideNotOverwritten() throws {
        defer {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: fileURL.appendingPathExtension("unreadable"))
        }
        try Data("not json".utf8).write(to: fileURL)

        let store = GymStore(fileURL: fileURL)
        #expect(store.gyms.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fileURL.appendingPathExtension("unreadable").path))
    }
}
