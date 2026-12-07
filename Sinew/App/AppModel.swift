import Foundation
import Observation
import SinewKit

/// App-wide state shared through the SwiftUI environment.
@MainActor
@Observable
final class AppModel {
    /// The curated exercise library. Nil only if the bundled data is broken,
    /// which the SinewKit tests guard against.
    let library: ExerciseLibrary?
    let gymStore: GymStore
    let location: LocationService

    /// What to show for "where are you training today?".
    private(set) var gymSuggestion: GymSuggestion = .noGyms
    /// The gym chosen for today's session.
    private(set) var selectedGymID: UUID?
    private(set) var isDetectingGym = false

    @ObservationIgnored private let matcher = GymMatcher()

    init(library: ExerciseLibrary?, gymStore: GymStore, location: LocationService) {
        self.library = library
        self.gymStore = gymStore
        self.location = location
    }

    /// The real app: bundled library, gyms saved on disk, device location.
    static func live() -> AppModel {
        AppModel(
            library: try? ExerciseLibrary.bundled(),
            gymStore: GymStore(fileURL: GymStore.defaultFileURL()),
            location: LocationService()
        )
    }

    /// Previews: in-memory gyms.
    static func preview(gyms: [Gym] = []) -> AppModel {
        let store = GymStore(fileURL: nil)
        gyms.forEach(store.add)
        return AppModel(library: try? ExerciseLibrary.bundled(), gymStore: store, location: LocationService())
    }

    var selectedGym: Gym? { gymStore.gym(selectedGymID) }

    // MARK: Gym detection

    /// Works out which gym the user is at. Only asks for location if at least one
    /// saved gym has a location, so users who never save one are never prompted.
    func detectGym() async {
        guard !isDetectingGym else { return }
        isDetectingGym = true
        defer { isDetectingGym = false }

        let gyms = gymStore.gyms
        var match: GymMatch?
        if gyms.contains(where: { $0.location != nil }), let fix = await location.currentFix() {
            match = matcher.match(fix, gyms: gyms)
        }
        gymSuggestion = GymSuggestion.make(match: match, gyms: gymStore.gyms, lastUsedGymID: gymStore.lastUsedGymID)
        if let gym = gymSuggestion.gym {
            selectGym(gym.id)
        } else {
            selectedGymID = nil
        }
    }

    func selectGym(_ id: UUID) {
        selectedGymID = id
        gymStore.markUsed(id)
    }

    /// Whether the current suggestion came from location.
    var gymWasDetected: Bool {
        if case .detected(let gym) = gymSuggestion { return gym.id == selectedGymID }
        return false
    }

    // MARK: Saving a gym's location

    enum LocationCaptureResult: Equatable {
        case captured(GymLocation)
        case denied
        case unavailable
        case inaccurate(metres: Int)
    }

    /// Readings less accurate than this aren't saved as a gym's location.
    static let maximumCaptureAccuracy = 100.0

    /// Reads the current location to save as a gym's location.
    func captureLocationForGym() async -> LocationCaptureResult {
        guard await location.requestAuthorizationIfNeeded() == .authorized else { return .denied }
        guard let fix = await location.currentFix() else { return .unavailable }
        guard fix.accuracy >= 0, fix.accuracy <= Self.maximumCaptureAccuracy else {
            return .inaccurate(metres: Int(fix.accuracy.rounded()))
        }
        return .captured(GymLocation(coordinate: fix.coordinate))
    }
}
