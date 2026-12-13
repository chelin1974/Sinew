import Foundation
import HealthKit
import SinewKit

/// Opens Sinew on the Apple Watch, so the watch is ready when a session starts on the phone.
protocol WatchAppLaunching: Sendable {
    /// Launches or wakes the watch app. Returns false when there's no paired watch with Sinew
    /// on it, or the system refused; the session runs on the phone either way.
    func launchWatchApp() async -> Bool
    /// Launches the watch app for cardio on its own, which it records as this activity.
    func launchWatchApp(for activity: CardioActivity) async -> Bool
}

extension WatchAppLaunching {
    func launchWatchApp(for activity: CardioActivity) async -> Bool {
        await launchWatchApp()
    }
}

extension CardioActivity {
    var workoutType: HKWorkoutActivityType {
        switch self {
        case .walking: .walking
        case .running: .running
        case .cycling: .cycling
        case .rowing: .rowing
        }
    }
}

/// The real launcher: HealthKit starts the watch app with a strength-training workout, which
/// the watch app begins as soon as it opens.
struct HealthKitWatchLauncher: WatchAppLaunching {
    func launchWatchApp() async -> Bool {
        await launch(.traditionalStrengthTraining)
    }

    func launchWatchApp(for activity: CardioActivity) async -> Bool {
        await launch(activity.workoutType)
    }

    /// The watch app starts its workout as `activityType`.
    private func launch(_ activityType: HKWorkoutActivityType) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = .indoor
        return await withCheckedContinuation { continuation in
            HKHealthStore().startWatchApp(with: configuration) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

/// Previews and tests: no watch.
struct NoWatchLauncher: WatchAppLaunching {
    func launchWatchApp() async -> Bool { false }
}
