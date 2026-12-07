import SwiftUI
import SinewKit

/// Goals, health conditions, gyms and settings.
struct ProfileView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Goals") {
                    ForEach(Goal.allCases, id: \.self) { goal in
                        Text(goal.displayName)
                    }
                }
                Section("Gyms") {
                    Text("Add a gym to get started")
                        .foregroundStyle(.secondary)
                }
                Section("Health") {
                    Text("No injuries or conditions recorded")
                        .foregroundStyle(.secondary)
                }
                Section {
                    Text("Sinew is a fitness app, not a medical device. It does not diagnose or treat injuries or illnesses.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Profile")
        }
    }
}

#Preview {
    ProfileView()
}
