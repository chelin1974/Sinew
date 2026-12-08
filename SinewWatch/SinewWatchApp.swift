import SwiftUI

/// The Apple Watch companion. See docs/SPEC.md section 3.10.
@main
struct SinewWatchApp: App {
    @State private var workout = WorkoutManager()
    @State private var today = WatchToday()
    @State private var phone = PhoneLink()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(workout)
                .environment(today)
                .environment(phone)
                // The phone records each set's calories from the watch's energy total.
                .onChange(of: workout.activeEnergyKcal) { _, energy in
                    phone.report(workoutStartedAt: workout.startedAt, activeEnergyKcal: energy)
                }
                .onChange(of: workout.startedAt) { _, started in
                    phone.report(workoutStartedAt: started, activeEnergyKcal: workout.activeEnergyKcal)
                }
        }
    }
}
