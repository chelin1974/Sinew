import SwiftUI

/// The app's top-level navigation.
struct RootView: View {
    enum Tab: Hashable, CaseIterable {
        case today, plan, coach, progress, profile
    }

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
    }
}

#Preview {
    RootView()
        .environment(AppModel.preview())
}
