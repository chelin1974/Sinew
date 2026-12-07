import SwiftUI
import SinewKit

/// Goals, health conditions, gyms and settings.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @State private var isAddingGym = false
    @State private var editingGym: Gym?

    var body: some View {
        NavigationStack {
            List {
                Section("Goals") {
                    ForEach(Goal.allCases, id: \.self) { goal in
                        Text(goal.displayName)
                    }
                }

                Section {
                    ForEach(model.gymStore.gyms) { gym in
                        Button {
                            editingGym = gym
                        } label: {
                            HStack {
                                Text(gym.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if gym.location != nil {
                                    Image(systemName: "location.fill")
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Location saved")
                                }
                            }
                        }
                    }
                    Button {
                        isAddingGym = true
                    } label: {
                        Label("Add gym", systemImage: "plus")
                    }
                } header: {
                    Text("Gyms")
                } footer: {
                    Text("Save a gym's location and Sinew will recognise it when you open the app.")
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
            .sheet(isPresented: $isAddingGym) {
                GymFormView(mode: .add)
            }
            .sheet(item: $editingGym) { gym in
                GymFormView(mode: .edit(gym))
            }
        }
    }
}

#Preview {
    ProfileView()
        .environment(AppModel.preview(gyms: [Gym(name: "Main gym"), Gym(name: "Hotel")]))
}
