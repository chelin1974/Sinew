import SwiftUI

/// Strength trends, weekly volume, consistency and photo check-ins.
/// Named `ProgressDashboardView` to avoid clashing with SwiftUI's `ProgressView`.
struct ProgressDashboardView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "No progress yet",
                systemImage: "chart.line.uptrend.xyaxis",
                description: Text("Log a few sessions and your trends will show up here.")
            )
            .navigationTitle("Progress")
        }
    }
}

#Preview {
    ProgressDashboardView()
}
