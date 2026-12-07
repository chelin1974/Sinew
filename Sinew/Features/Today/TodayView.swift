import SwiftUI

/// Today's session: readiness check, then the session player.
struct TodayView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "No session yet",
                systemImage: "figure.strengthtraining.traditional",
                description: Text("Finish setting up your profile and Sinew will build your first session.")
            )
            .navigationTitle("Today")
        }
    }
}

#Preview {
    TodayView()
}
