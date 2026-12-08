import SwiftUI
import SinewKit

/// Goals, health conditions, gyms and settings.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Environment(AccountModel.self) private var account
    @State private var isAddingGym = false
    @State private var editingGym: Gym?
    @State private var isEditingAboutYou = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.profileStore.profile.goals, id: \.self) { goal in
                        Text(goal.displayName)
                    }
                    if let event = model.profileStore.profile.targetEvent {
                        LabeledContent("Training for", value: targetText(event: event))
                    }
                    Button {
                        isEditingAboutYou = true
                    } label: {
                        LabeledContent("Age and experience", value: aboutYouText)
                            .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Goals")
                } footer: {
                    Text("Tell your coach if your goals change.")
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

                Section {
                    let conditions = model.profileStore.conditions
                    if conditions.isEmpty {
                        Text("No injuries or conditions recorded")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(conditions) { condition in
                        ConditionRow(condition: condition)
                    }
                    .onDelete { offsets in
                        offsets.map { conditions[$0].id }.forEach(model.profileStore.deleteCondition)
                    }
                } header: {
                    Text("Health")
                } footer: {
                    Text("Tell your coach about an injury or illness and it'll appear here once you confirm it.")
                }

                Section {
                    let notes = model.coachNotes.notes
                    if notes.isEmpty {
                        Text("Nothing yet")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(notes) { note in
                        Text(note.text)
                    }
                    .onDelete { offsets in
                        offsets.map { notes[$0].id }.forEach(model.coachNotes.delete)
                    }
                } header: {
                    Text("What the coach remembers")
                } footer: {
                    Text("The coach notes your preferences and routine as you chat, and sees these notes in every conversation. They're kept on this phone. Swipe to delete one.")
                }

                Section {
                    NavigationLink {
                        HealthSettingsView()
                    } label: {
                        LabeledContent {
                            Text(model.health.isConnected ? "Connected" : "Off")
                        } label: {
                            Label("Apple Health", systemImage: "heart.fill")
                        }
                    }
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        account.signOut()
                    }
                } header: {
                    Text("Account")
                }

                #if DEBUG
                Section {
                    NavigationLink("Coach server") {
                        CoachServerView()
                    }
                } header: {
                    Text("Developer")
                }
                #endif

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
            .sheet(isPresented: $isEditingAboutYou) {
                AboutYouView()
            }
        }
    }

    /// "42, 1–3 years", or "Not set".
    private var aboutYouText: String {
        let profile = model.profileStore.profile
        guard let age = profile.age, let experience = profile.experience else { return "Not set" }
        return "\(age), \(experience.title)"
    }

    private func targetText(event: String) -> String {
        guard let date = model.profileStore.profile.targetDate else { return event }
        return "\(event), \(date.startDate().formatted(date: .abbreviated, time: .omitted))"
    }
}

/// A health condition in the profile list.
private struct ConditionRow: View {
    let condition: HealthCondition

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text("Pain \(condition.severity)/10 · \(condition.status.displayName)")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(condition.description)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private var title: String {
        guard let region = condition.region else { return condition.kind.displayName }
        switch condition.side {
        case .left: return "Left \(region.displayName.lowercased())"
        case .right: return "Right \(region.displayName.lowercased())"
        case .both: return "Both \(region.pluralDisplayName.lowercased())"
        case .notApplicable: return region.displayName
        }
    }
}

#Preview {
    ProfileView()
        .environment(AppModel.preview(gyms: [Gym(name: "Main gym"), Gym(name: "Hotel")]))
        .environment(AccountModel(store: InMemoryAccountStore(userID: "preview")))
}
