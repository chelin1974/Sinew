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
    let health: HealthModel
    /// What the coach remembers about the user.
    let coachNotes: CoachNotesStore
    /// The session in progress and finished sessions.
    let sessions: SessionStore
    /// Summaries of finished workouts, and the watch's readings for the one in progress.
    let summaries: SummaryStore
    /// The summary of the workout that just ended, to open when the player closes.
    var finishedSummaryID: UUID?
    /// Summaries whose advice is being asked for.
    var adviceLoading: Set<UUID> = []
    /// Why advice couldn't be loaded, by summary.
    var adviceErrors: [UUID: String] = [:]
    /// The watch's latest workout energy and heart rate, while it tracks a workout. Sets record
    /// calories from it.
    var watchWorkout: WatchWorkoutReport?
    /// The last session change from the watch that's been applied, which the watch is told.
    var watchAcknowledged = 0
    /// The user pressed Done exercising on the watch: the phone asks whether to add a cardio
    /// finisher or finish. Cleared when the session ends.
    var watchDoneExercising = false
    /// Watch changes already applied, so one that arrives twice is applied once.
    @ObservationIgnored var watchApplied: Set<Int> = []
    @ObservationIgnored let reminders: CheckInReminders
    @ObservationIgnored let notifications: any NotificationScheduling
    /// Opens Sinew on the watch when a session starts.
    @ObservationIgnored let watchLauncher: any WatchAppLaunching
    /// Nil until a server is set up.
    private(set) var photoReviewService: (any PhotoReviewService)?
    /// Nil until a server is set up.
    private(set) var adviceService: (any WorkoutAdviceService)?

    /// What to show for "where are you training today?".
    private(set) var gymSuggestion: GymSuggestion = .noGyms
    /// The gym chosen for today's session.
    private(set) var selectedGymID: UUID?
    private(set) var isDetectingGym = false

    @ObservationIgnored private let matcher = GymMatcher()
    @ObservationIgnored let calendar: Calendar

    init(
        library: ExerciseLibrary?,
        gymStore: GymStore,
        profileStore: ProfileStore,
        location: LocationService,
        coachService: (any CoachService)?,
        redFlagGate: RedFlagGate?,
        photoVault: PhotoVault,
        notifications: any NotificationScheduling,
        photoReviewService: (any PhotoReviewService)? = nil,
        healthSource: (any HealthDataSource)? = nil,
        healthDefaults: UserDefaults = .standard,
        coachNotes: CoachNotesStore = CoachNotesStore(fileURL: nil),
        coachConversationURL: URL? = nil,
        sessions: SessionStore = SessionStore(directory: nil),
        summaries: SummaryStore = SummaryStore(directory: nil),
        adviceService: (any WorkoutAdviceService)? = nil,
        watchLauncher: any WatchAppLaunching = NoWatchLauncher(),
        calendar: Calendar = .current
    ) {
        self.library = library
        self.gymStore = gymStore
        self.profileStore = profileStore
        self.location = location
        self.calendar = calendar
        self.photoVault = photoVault
        self.photoReviewService = photoReviewService
        health = HealthModel(source: healthSource, defaults: healthDefaults, calendar: calendar)
        reminders = CheckInReminders(notifications: notifications, calendar: calendar)
        self.notifications = notifications
        self.sessions = sessions
        self.summaries = summaries
        self.adviceService = adviceService
        self.watchLauncher = watchLauncher
        self.coachNotes = coachNotes
        coach = CoachModel(service: coachService, gate: redFlagGate, conversationURL: coachConversationURL)
        coach.host = self
    }

    /// The real app: bundled library, data saved on disk, device location.
    static func live() -> AppModel {
        let server = CoachServerSettings.load()
        return AppModel(
            library: try? ExerciseLibrary.bundled(),
            gymStore: GymStore(fileURL: GymStore.defaultFileURL()),
            profileStore: ProfileStore(fileURL: ProfileStore.defaultFileURL()),
            location: LocationService(),
            coachService: server?.client,
            redFlagGate: try? RedFlagGate.bundled(),
            photoVault: PhotoVault(directory: PhotoVault.defaultDirectory()),
            notifications: SystemNotifications(),
            photoReviewService: server?.photoReviewClient,
            healthSource: HealthKitSource(),
            coachNotes: CoachNotesStore(fileURL: CoachNotesStore.defaultFileURL()),
            coachConversationURL: CoachModel.defaultConversationURL(),
            sessions: SessionStore(directory: SessionStore.defaultDirectory()),
            summaries: SummaryStore(directory: SessionStore.defaultDirectory()),
            adviceService: server?.adviceClient,
            watchLauncher: HealthKitWatchLauncher()
        )
    }

    /// Previews and tests: everything in memory.
    static func preview(
        gyms: [Gym] = [],
        coachService: (any CoachService)? = nil,
        notifications: (any NotificationScheduling)? = nil,
        photoReviewService: (any PhotoReviewService)? = nil,
        healthSource: (any HealthDataSource)? = nil,
        sessions: SessionStore? = nil,
        summaries: SummaryStore? = nil,
        adviceService: (any WorkoutAdviceService)? = nil,
        watchLauncher: any WatchAppLaunching = NoWatchLauncher(),
        calendar: Calendar = .current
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
            notifications: notifications ?? SystemNotifications(),
            photoReviewService: photoReviewService,
            healthSource: healthSource,
            // Previews and tests never touch the real settings.
            healthDefaults: UserDefaults(suiteName: "preview-\(UUID().uuidString)")!,
            sessions: sessions ?? SessionStore(directory: nil),
            summaries: summaries ?? SummaryStore(directory: nil),
            adviceService: adviceService,
            watchLauncher: watchLauncher,
            calendar: calendar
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
        await health.saveWeightIfEnabled(measurements.weightKg, at: checkIn.takenAt)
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

    // MARK: AI photo review

    enum PhotoReviewFailure: Error, Equatable {
        case notConfigured
        case photosUnavailable
        case service(String)

        var message: String {
            switch self {
            case .notConfigured: "AI review needs a Sinew server. Set one up in Profile first."
            case .photosUnavailable: "These photos couldn't be read."
            case .service(let message): message
            }
        }
    }

    var canReviewPhotos: Bool { photoReviewService != nil }

    /// The check-in a review of `id` would compare with.
    func reviewBaseline(for id: UUID) -> PhotoCheckIn? {
        guard let checkIn = photoVault.checkIn(id) else { return nil }
        return CheckInComparison.reviewBaseline(for: checkIn, in: photoVault.checkIns, calendar: calendar)
    }

    /// Sends a check-in (and the one it's compared with) for AI notes, then keeps the notes
    /// with the check-in. Only call this after the user has agreed for this check-in.
    @discardableResult
    func requestPhotoReview(for id: UUID, now: Date = Date()) async throws(PhotoReviewFailure) -> StoredPhotoReview {
        guard let service = photoReviewService else { throw .notConfigured }
        guard let checkIn = photoVault.checkIn(id) else { throw .photosUnavailable }
        let baseline = reviewBaseline(for: id)

        // Read on the main actor; downscale off it.
        let currentData = checkIn.poses.compactMap { pose in photoVault.photoData(id, pose).map { (pose, $0) } }
        let earlierData = baseline.map { earlier in
            earlier.commonPoses(with: checkIn).compactMap { pose in photoVault.photoData(earlier.id, pose).map { (pose, $0) } }
        } ?? []
        let (current, earlier) = await Task.detached(priority: .userInitiated) {
            (Self.reviewPhotos(currentData), Self.reviewPhotos(earlierData))
        }.value
        guard !current.isEmpty, baseline == nil || !earlier.isEmpty else { throw .photosUnavailable }

        let profile = profileStore.profile
        let request = PhotoReviewRequest(
            current: PhotoReviewRequest.CheckIn(
                takenOn: CalendarDay(checkIn.takenAt, calendar: calendar), photos: current, measurements: checkIn.measurements
            ),
            earlier: baseline.map {
                PhotoReviewRequest.CheckIn(takenOn: CalendarDay($0.takenAt, calendar: calendar), photos: earlier, measurements: $0.measurements)
            },
            goals: profile.goals,
            heightCm: profile.heightCm
        )

        let review: PhotoReview
        do {
            review = try await service.review(request)
        } catch let error as PhotoReviewServiceError {
            throw .service(error.message)
        } catch {
            throw .service("Couldn't reach the Sinew server. Check your connection and try again.")
        }
        let stored = StoredPhotoReview(review: review, reviewedAt: now, comparedWith: baseline?.id)
        photoVault.setReview(stored, for: id)
        return stored
    }

    func deletePhotoReview(for id: UUID) {
        photoVault.setReview(nil, for: id)
    }

    private nonisolated static func reviewPhotos(_ photos: [(PhotoPose, Data)]) -> [PhotoReviewRequest.Photo] {
        photos.compactMap { pose, data in
            PhotoVault.reviewJPEG(from: data).map { PhotoReviewRequest.Photo(pose: pose, jpeg: $0) }
        }
    }

    // MARK: Wellbeing

    /// Signs of disordered-eating risk from the user's own numbers. See `EatingRiskScreen`.
    var eatingRiskReasons: [EatingRiskScreen.Reason] {
        EatingRiskScreen.assess(
            goals: profileStore.profile.goals,
            heightCm: profileStore.profile.heightCm,
            checkIns: photoVault.checkIns,
            otherWeighIns: health.weighIns,
            calendar: calendar
        )
    }

    func setHeight(_ heightCm: Double?) {
        var profile = profileStore.profile
        profile.heightCm = heightCm
        profileStore.update(profile: profile, conditions: profileStore.conditions, sessionAdjustment: profileStore.sessionAdjustment)
    }

    // MARK: Coach

    /// Connects the coach to a server, or disconnects it with nil.
    func updateCoachServer(_ settings: CoachServerSettings?) {
        CoachServerSettings.save(settings)
        coach.configure(service: settings?.client)
        photoReviewService = settings?.photoReviewClient
        adviceService = settings?.adviceClient
    }

    var coachState: CoachState {
        CoachState(
            profile: profileStore.profile,
            conditions: profileStore.conditions,
            gyms: gymStore.gyms,
            sessionAdjustment: profileStore.sessionAdjustment,
            supportiveMode: !eatingRiskReasons.isEmpty
        )
    }

    func equipmentName(_ id: EquipmentID) -> String? {
        library?.equipment(id)?.name
    }
}

extension AppModel: CoachHost {
    func coachContext(now: Date) -> CoachContext {
        CoachContext(state: coachState, currentGymID: selectedGymID, now: now, notes: coachNotes.notes, calendar: calendar)
    }

    func applyMemory(_ change: CoachMemoryChange) -> CoachMemoryChange.Outcome? {
        coachNotes.apply(change)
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
