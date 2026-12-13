import SwiftUI

@main
struct SinewApp: App {
    @State private var model = AppModel.live()
    @State private var account = AccountModel()
    @State private var watchSync = WatchSync()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch account.status {
                case .checking:
                    ProgressView()
                case .signedOut:
                    SignInView()
                case .signedIn:
                    RootView()
                        .environment(model)
                }
            }
            .environment(account)
            .task { await account.start() }
            .task {
                watchSync.onWorkoutReport = { model.receiveWatchReport($0) }
                // Every change to the session reaches the watch: exercises swapped, added or
                // removed, sets, reps and weights.
                model.sessions.onChange = { watchSync.update(session: model.watchSnapshot(), cardio: model.sessions.activeCardio) }
                watchSync.onCommand = { command in
                    Task {
                        await model.apply(command)
                        // The phone app may be in the background, so answer the watch now.
                        watchSync.update(session: model.watchSnapshot(), cardio: model.sessions.activeCardio)
                    }
                }
            }
            // The watch follows the phone's sign-in, once the saved one has been checked.
            .onChange(of: account.status, initial: true) { _, status in
                if status != .checking {
                    watchSync.update(signedIn: account.isSignedIn)
                }
            }
            // The watch shows the session in progress: exercise, sets done, reps, weight and rest.
            .onChange(of: model.watchSnapshot(), initial: true) { _, snapshot in
                watchSync.update(session: snapshot, cardio: model.sessions.activeCardio)
            }
            // And the cardio session: segment, settings and time.
            .onChange(of: model.sessions.activeCardio) { _, cardio in
                watchSync.update(session: model.watchSnapshot(), cardio: cardio)
            }
            // The watch face shows today's plan, and heart-rate zones come from the user's age.
            .onChange(of: model.watchDayPlan(), initial: true) { _, plan in
                watchSync.update(dayPlan: plan)
            }
            .onChange(of: model.watchAge, initial: true) { _, age in
                watchSync.update(age: age)
            }
            // A new day has a new plan.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { watchSync.update(dayPlan: model.watchDayPlan()) }
            }
        }
    }
}
