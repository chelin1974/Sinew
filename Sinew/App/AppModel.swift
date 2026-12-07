import Foundation
import Observation
import SinewKit
import UIKit

/// App-wide state shared through the SwiftUI environment.
@MainActor
@Observable
final class AppModel {
    /// The curated exercise library. Nil only if the bundled data is broken,
    /// which the SinewKit tests guard against.
    let library: ExerciseLibrary?
    let gymStore: GymStore
    let profileStore: ProfileStore
    let location: LocationService
    let coach: CoachModel
    let photoVault: PhotoVault
    @ObservationIgnored let reminders: CheckInReminders

    /// What to show for "where are you training today?".
    private(set) var gymSuggestion: GymSuggestion = .noGyms
    /// The gym chosen for today's session.
    private(set) var selectedGymID: UUID?
    private(set) var isDetectingGym = false

    @ObservationIgnored private let matcher = GymMatcher()
    @ObservationIgnored private let calendar: Calendar

    init(
        library: ExerciseLibrary?,
        gymStore: GymStore,
        profileStore: ProfileStore,
        location: LocationService,
        coachService: (any CoachService)?,
        redFlagGate: RedFlagGate?,
        photoVault: PhotoVault,
        notifications: any NotificationScheduling,
        calendar: Calendar = .current
    ) {
        self.library = library
        self.gymStore = gymStore
        self.profileStore = profileStore
        self.location = location
        self.calendar = calendar
        self.photoVault = photoVault
        reminders = CheckInReminders(notifications: notifications, calendar: calendar)
        coach = CoachModel(service: coachService, gate: redFlagGate)
        coach.host = self
    }

    /// The real app: bundled library, data saved on disk, device location.
    static func live() -> AppModel {
        AppModel(
            library: try? ExerciseLibrary.bundled(),
            gymStore: GymStore(fileURL: GymStore.defaultFileURL()),
            profileStore: ProfileStore(fileURL: ProfileStore.defaultFileURL()),
            location: LocationService(),
            coachService: CoachServerSettings.load()?.client,
            redFlagGate: try? RedFlagGate.bundled(),
            photoVault: PhotoVault(directory: PhotoVault.defaultDirectory()),
            notifications: SystemNotifications()
        )
    }

    /// Previews and tests: everything in memory.
    static func preview(
        gyms: [Gym] = [],
        coachService: (any CoachService)? = nil,
        notifications: (any NotificationScheduling)? = nil
    ) -> AppModel {
        let store = GymStore(fileURL: nil)
        gyms.forEach(store.add)
        return AppModel(
            library: try? ExerciseLibrary.bundled(),
            gymStore: store,
            profileStore: ProfileStore(fileURL: nil),
            location: LocationService(),
            coachService: coachService,
            redFlagGate: try? RedFlagGate.bundled(),
            photoVault: PhotoVault(directory: nil),
            notifications: notifications ?? SystemNotifications()
        )
    }

    var selectedGym: Gym? { gymStore.gym(selectedGymID) }

    var today: CalendarDay { CalendarDay(Date(), calendar: calendar) }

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

    // MARK: Progress photos

    /// Saves a check-in and moves the reminder on to the next one.
    @discardableResult
    func saveCheckIn(photos: [PhotoPose: UIImage], measurements: BodyMeasurements) async throws(PhotoVault.VaultError) -> PhotoCheckIn {
        let checkIn = try photoVault.add(photos: photos, measurements: measurements)
        await rescheduleCheckInReminder()
        return checkIn
    }

    func deleteCheckIn(_ id: UUID) async {
        photoVault.delete(id)
        await rescheduleCheckInReminder()
    }

    func setCheckInInterval(weeks: Int) async {
        photoVault.updateSchedule { $0.setInterval(weeks: weeks) }
        await rescheduleCheckInReminder()
    }

    /// Turns check-in reminders on or off. Turning them on asks for notification permission;
    /// returns false, leaving them off, if it's refused.
    @discardableResult
    func setCheckInRemindersEnabled(_ enabled: Bool) async -> Bool {
        if enabled, !(await reminders.requestPermission()) {
            photoVault.updateSchedule { $0.remindersEnabled = false }
            await rescheduleCheckInReminder()
            return false
        }
        photoVault.updateSchedule { $0.remindersEnabled = enabled }
        await rescheduleCheckInReminder()
        return true
    }

    func rescheduleCheckInReminder() async {
        await reminders.reschedule(photoVault.schedule, lastCheckIn: photoVault.latest?.takenAt)
    }

    // MARK: Coach

    /// Connects the coach to a server, or disconnects it with nil.
    func updateCoachServer(_ settings: CoachServerSettings?) {
        CoachServerSettings.save(settings)
        coach.configure(service: settings?.client)
    }

    var coachState: CoachState {
        CoachState(
            profile: profileStore.profile,
            conditions: profileStore.conditions,
            gyms: gymStore.gyms,
            sessionAdjustment: profileStore.sessionAdjustment
        )
    }

    func equipmentName(_ id: EquipmentID) -> String? {
        library?.equipment(id)?.name
    }
}

extension AppModel: CoachHost {
    func coachContext(now: Date) -> CoachContext {
        CoachContext(state: coachState, currentGymID: selectedGymID, now: now, calendar: calendar)
    }

    func summary(of action: CoachAction) -> String {
        action.summary(in: coachState, equipmentName: equipmentName)
    }

    /// Applies a confirmed coach action and saves the result.
    func apply(_ action: CoachAction, now: Date) throws(CoachActionError) {
        var state = coachState
        let equipment = library.map { Set($0.equipment.map(\.id)) }
        try action.apply(to: &state, today: CalendarDay(now, calendar: calendar), equipment: equipment, calendar: calendar)

        profileStore.update(profile: state.profile, conditions: state.conditions, sessionAdjustment: state.sessionAdjustment)
        for gym in state.gyms where gym != gymStore.gym(gym.id) {
            gymStore.update(gym)
        }
    }
}
