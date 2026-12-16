import HealthKit
import SwiftUI
import WatchKit

/// The Apple Watch companion. See docs/SPEC.md section 3.10.
@main
struct SinewWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var today = WatchToday()
    @State private var phone = PhoneLink()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(delegate.workout)
                .environment(today)
                .environment(phone)
                // The phone records each set's calories from the watch's energy total, and shows
                // the heart rate.
                .onChange(of: delegate.workout.activeEnergyKcal) { phone.report(delegate.workout.report()) }
                .onChange(of: delegate.workout.heartRate) { phone.report(delegate.workout.report()) }
                .onChange(of: delegate.workout.startedAt) { phone.report(delegate.workout.report()) }
        }
    }
}

/// Owns the workout, so it can start one when the iPhone opens the app for a session.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    let workout = WorkoutManager()

    /// Starting a session on the iPhone launches the app here (HealthKit's `startWatchApp`).
    /// The workout starts straight away, for heart rate and calories, and the session's
    /// exercises arrive from the phone.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        // Strength training, or cardio on its own as a walk, run, ride or row.
        let activityType = workoutConfiguration.activityType
        Task { await workout.start(activityType: activityType) }
    }

    /// watchOS relaunched the app during a workout, after it quit or crashed: carry on with it.
    func handleActiveWorkoutRecovery() {
        Task { await workout.recover() }
    }
}
