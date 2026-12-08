import SwiftUI

/// The Apple Watch companion. See docs/SPEC.md section 3.10.
@main
struct SinewWatchApp: App {
    @State private var workout = WorkoutManager()
    @State private var today = WatchToday()
    @State private var account = WatchAccount()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(workout)
                .environment(today)
                .environment(account)
        }
    }
}
