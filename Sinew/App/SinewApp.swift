import SwiftUI

@main
struct SinewApp: App {
    @State private var model = AppModel.live()
    @State private var account = AccountModel()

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
        }
    }
}
