import SwiftUI

/// The app's top-level navigation.
struct RootView: View {
    enum Tab: Hashable, CaseIterable {
        case today, plan, coach, progress, profile
    }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: Tab = .today

    var body: some View {
        TabView(selection: $selection) {
            TodayView()
                .tabItem { Label("Today", systemImage: "figure.strengthtraining.traditional") }
                .tag(Tab.today)

            PlanView()
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(Tab.plan)

            CoachView()
                .tabItem { Label("Coach", systemImage: "bubble.left.and.bubble.right") }
                .tag(Tab.coach)

            ProgressDashboardView()
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(Tab.progress)

            ProfileView()
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
                .tag(Tab.profile)
        }
        // Hide health data and photos from the app switcher's snapshot.
        .overlay {
            if scenePhase != .active {
                PrivacyCover()
            }
        }
        .task { await model.rescheduleCheckInReminder() }
    }
}

/// Covers the app while it's in the background or the app switcher.
private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        }
        .ignoresSafeArea()
    }
}

#Preview {
    RootView()
        .environment(AppModel.preview())
        .environment(AccountModel(store: InMemoryAccountStore(userID: "preview")))
}
