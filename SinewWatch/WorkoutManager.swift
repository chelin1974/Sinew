import Foundation
@preconcurrency import HealthKit
import Observation
import SinewKit
import WatchKit

/// Runs a strength workout on the watch: live heart rate and energy, a rest timer, and the
/// finished workout saved to Apple Health so it shows in Fitness and counts towards the rings.
/// See docs/SPEC.md section 3.10.
@MainActor @Observable
final class WorkoutManager: NSObject {
    enum Phase: Equatable {
        case idle
        case starting
        case running
        case paused
        case ending
        case finished(WorkoutSummary)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var heartRate: Double?
    private(set) var activeEnergyKcal: Double = 0
    /// When the current workout started; nil when there isn't one.
    private(set) var startedAt: Date?
    /// The phone ended the session this workout tracked, so the phone has its summary and advice.
    private(set) var endedFromPhone = false
    /// What the workout records right now: strength, or the cardio after it.
    private(set) var activityType: HKWorkoutActivityType = .traditionalStrengthTraining
    private(set) var rest = RestTimer()
    var restDuration: TimeInterval = RestTimer.defaultDuration

    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var restAlert: Task<Void, Never>?

    var isActive: Bool { phase == .running || phase == .paused }

    /// What the phone records each set's calories from; nil when there's no workout.
    func report(at now: Date = .now) -> WatchWorkoutReport? {
        startedAt.map { WatchWorkoutReport(workoutStartedAt: $0, activeEnergyKcal: activeEnergyKcal, heartRate: heartRate, reportedAt: now) }
    }

    /// Time in the workout, not counting pauses.
    func elapsed(at date: Date) -> TimeInterval {
        builder?.elapsedTime(at: date) ?? 0
    }

    // MARK: Workout

    /// Starts tracking, as strength training or, for cardio on its own, a walk, run, ride or row.
    func start(activityType: HKWorkoutActivityType = .traditionalStrengthTraining) async {
        guard phase == .idle || isFinishedOrFailed else { return }
        self.activityType = activityType
        phase = .starting
        heartRate = nil
        activeEnergyKcal = 0
        endedFromPhone = false
        do {
            guard WatchHealth.isAvailable else { throw WorkoutError.healthUnavailable }
            try await WatchHealth.requestAuthorization()

            let configuration = HKWorkoutConfiguration()
            configuration.activityType = activityType
            configuration.locationType = .indoor

            let session = try HKWorkoutSession(healthStore: WatchHealth.store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(
                healthStore: WatchHealth.store,
                workoutConfiguration: configuration
            )
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder

            let startDate = Date()
            startedAt = startDate
            session.startActivity(with: startDate)
            try await builder.beginCollection(at: startDate)
            phase = .running
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Picks up a workout that was running when the app quit or crashed: watchOS relaunches
    /// the app and keeps the workout going, so the heart rate, calories and time carry on and
    /// it's still saved to Apple Health at the end.
    func recover() {
        guard phase == .idle else { return }
        WatchHealth.store.recoverActiveWorkoutSession { [weak self] session, _ in
            // HKWorkoutSession isn't Sendable; it's only used on the main actor from here.
            let recovered = session.map(RecoveredSession.init)
            Task { @MainActor in self?.resume(recovered?.session) }
        }
    }

    private func resume(_ session: HKWorkoutSession?) {
        guard let session, phase == .idle else { return }
        let builder = session.associatedWorkoutBuilder()
        if builder.dataSource == nil {
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: WatchHealth.store, workoutConfiguration: session.workoutConfiguration)
        }
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        startedAt = builder.startDate ?? session.startDate ?? .now
        heartRate = builder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: WatchHealth.beatsPerMinute)
        activeEnergyKcal = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
        switch session.state {
        case .paused:
            phase = .paused
        case .ended, .stopped:
            // It ended while the app was down: save it now.
            phase = .ending
            finish(at: session.endDate ?? .now)
        default:
            phase = .running
        }
    }

    /// A cardio finisher after strength: the same workout carries on, recorded from here as
    /// `activityType`, so Health keeps the strength and the cardio parts apart.
    func beginActivity(_ activityType: HKWorkoutActivityType, at date: Date = .now) {
        guard isActive, let session, activityType != self.activityType else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = .indoor
        session.beginNewActivity(configuration: configuration, date: date, metadata: nil)
        self.activityType = activityType
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    /// Ends the workout because the session it tracked ended on the phone.
    func endFromPhone() {
        guard isActive else { return }
        endedFromPhone = true
        end()
    }

    func end() {
        guard isActive else { return }
        stopRest()
        phase = .ending
        session?.end()
    }

    /// Back to the start screen after the summary.
    func reset() {
        guard isFinishedOrFailed else { return }
        session = nil
        builder = nil
        startedAt = nil
        endedFromPhone = false
        phase = .idle
    }

    private var isFinishedOrFailed: Bool {
        switch phase {
        case .finished, .failed: true
        default: false
        }
    }

    private func fail(_ message: String) {
        stopRest()
        builder?.discardWorkout()
        session?.end()
        phase = .failed(message)
    }

    private func sessionChanged(to state: HKWorkoutSessionState, at date: Date) {
        switch state {
        case .running where phase == .paused: phase = .running
        case .paused where phase == .running: phase = .paused
        case .ended: finish(at: date)
        default: break
        }
    }

    private func finish(at date: Date) {
        guard let builder, !isFinishedOrFailed else { return }
        builder.endCollection(withEnd: date) { [weak self] _, _ in
            Task { @MainActor in self?.saveWorkout(endedAt: date) }
        }
    }

    private func saveWorkout(endedAt date: Date) {
        guard let builder, !isFinishedOrFailed else { return }
        let fallback = WorkoutSummary(duration: builder.elapsedTime(at: date), activeEnergyKcal: activeEnergyKcal)
        builder.finishWorkout { [weak self] workout, error in
            // Read what we need here: HKWorkout isn't Sendable.
            let summary = workout.map(Self.summary(of:)) ?? fallback
            let failure = workout == nil ? error?.localizedDescription : nil
            Task { @MainActor in
                if let failure {
                    self?.phase = .failed("The workout couldn't be saved to Apple Health. \(failure)")
                } else {
                    self?.phase = .finished(summary)
                }
            }
        }
    }

    private nonisolated static func summary(of workout: HKWorkout) -> WorkoutSummary {
        let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))?
            .averageQuantity()?.doubleValue(for: WatchHealth.beatsPerMinute)
        return WorkoutSummary(duration: workout.duration, activeEnergyKcal: energy, averageHeartRate: heartRate)
    }

    // MARK: Rest timer

    func startRest(at now: Date = .now) {
        rest.start(at: now, duration: restDuration)
        scheduleRestAlert()
    }

    func extendRest(by seconds: TimeInterval) {
        rest.extend(by: seconds)
        scheduleRestAlert()
    }

    func stopRest() {
        restAlert?.cancel()
        restAlert = nil
        rest.stop()
    }

    /// Taps the wrist when rest is over. The workout session keeps the app running with the
    /// screen down, so a sleeping task is enough.
    private func scheduleRestAlert() {
        restAlert?.cancel()
        guard let endsAt = rest.endsAt else { return }
        restAlert = Task { [weak self] in
            let wait = endsAt.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self else { return }
            WKInterfaceDevice.current().play(.stop)
            self.rest.stop()
        }
    }

    private func apply(heartRate: Double?, activeEnergyKcal: Double?) {
        if let heartRate { self.heartRate = heartRate }
        if let activeEnergyKcal { self.activeEnergyKcal = activeEnergyKcal }
    }
}

/// Carries a recovered workout session to the main actor.
private struct RecoveredSession: @unchecked Sendable {
    let session: HKWorkoutSession
}

enum WorkoutError: LocalizedError {
    case healthUnavailable

    var errorDescription: String? {
        "Apple Health isn't available on this watch."
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in self.sessionChanged(to: toState, at: date) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.fail(message) }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heartRateType = HKQuantityType(.heartRate)
        let energyType = HKQuantityType(.activeEnergyBurned)
        let heartRate = collectedTypes.contains(heartRateType)
            ? workoutBuilder.statistics(for: heartRateType)?.mostRecentQuantity()?.doubleValue(for: WatchHealth.beatsPerMinute)
            : nil
        let energy = collectedTypes.contains(energyType)
            ? workoutBuilder.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
            : nil
        Task { @MainActor in self.apply(heartRate: heartRate, activeEnergyKcal: energy) }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
