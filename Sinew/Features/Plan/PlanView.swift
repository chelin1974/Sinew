import SwiftUI

/// The current training block, week by week.
struct PlanView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "No plan yet",
                systemImage: "calendar",
                description: Text("Your training block will appear here.")
            )
            .navigationTitle("Plan")
        }
    }
}

#Preview {
    PlanView()
}
