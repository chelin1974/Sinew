import SwiftUI

@main
struct SinewApp: App {
    @State private var model = AppModel.live()
    @State private var account = AccountModel()
    @State private var watchSync = WatchSync()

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
            .task { watchSync.onWorkoutReport = { model.watchWorkout = $0 } }
            // The watch follows the phone's sign-in, once the saved one has been checked.
            .onChange(of: account.status, initial: true) { _, status in
                if status != .checking {
                    watchSync.update(signedIn: account.isSignedIn)
                }
            }
            // The watch shows the session in progress: exercise, sets done, reps, weight and rest.
            .onChange(of: model.watchSnapshot(), initial: true) { _, snapshot in
                watchSync.update(session: snapshot)
            }
        }
    }
}
