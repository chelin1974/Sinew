import SwiftUI

/// Chat with the AI coach: report injuries, ask questions, change constraints.
struct CoachView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "Coach coming soon",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Tell your coach about injuries, goals or a missing machine.")
            )
            .navigationTitle("Coach")
        }
    }
}

#Preview {
    CoachView()
}
