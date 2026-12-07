import SwiftUI
import SinewKit

/// Today's session: where you're training, then the readiness check and session player.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var isAddingGym = false

    var body: some View {
        NavigationStack {
            List {
                Section("Training at") {
                    gymRow
                }

                if let adjustment = model.profileStore.adjustment(on: model.today) {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.summary(of: .adjustSession(adjustment)))
                            Text(adjustment.reason)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button("Back to the normal plan") {
                            model.profileStore.clearSessionAdjustment()
                        }
                    } header: {
                        Text("Change for today")
                    }
                }

                HealthTodaySection()

                Section {
                    ContentUnavailableView(
                        "No session yet",
                        systemImage: "figure.strengthtraining.traditional",
                        description: Text("Finish setting up your profile and Sinew will build your first session.")
                    )
                }
            }
            .navigationTitle("Today")
            .sheet(isPresented: $isAddingGym) {
                GymFormView(mode: .add)
            }
            .task {
                async let gym: Void = model.detectGym()
                async let health: Void = model.health.refresh()
                _ = await (gym, health)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await model.detectGym() }
                    Task { await model.health.refresh() }
                }
            }
            .refreshable {
                async let gym: Void = model.detectGym()
                async let health: Void = model.health.refresh()
                _ = await (gym, health)
            }
        }
    }

    @ViewBuilder
    private var gymRow: some View {
        let gyms = model.gymStore.gyms
        if gyms.isEmpty {
            Button {
                isAddingGym = true
            } label: {
                Label("Add your gym", systemImage: "plus.circle")
            }
        } else {
            Picker(selection: selection) {
                ForEach(gyms) { gym in
                    Text(gym.name).tag(Optional(gym.id))
                }
            } label: {
                Label(statusText, systemImage: statusIcon)
                    .foregroundStyle(model.gymWasDetected ? Color.accentColor : .secondary)
            }
            .pickerStyle(.menu)

            if model.isDetectingGym {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Checking your location…")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
        }
    }

    private var selection: Binding<UUID?> {
        Binding(
            get: { model.selectedGymID },
            set: { id in
                if let id { model.selectGym(id) }
            }
        )
    }

    private var statusText: String {
        switch model.gymSuggestion {
        case .detected where model.gymWasDetected: "Recognised from your location"
        case .choose(let options, _) where options.count < model.gymStore.gyms.count: "Which of these gyms are you at?"
        default: "Gym"
        }
    }

    private var statusIcon: String {
        model.gymWasDetected ? "location.fill" : "dumbbell"
    }
}

#Preview("With gyms") {
    TodayView()
        .environment(AppModel.preview(gyms: [Gym(name: "Main gym"), Gym(name: "Office gym")]))
}

#Preview("No gyms") {
    TodayView()
        .environment(AppModel.preview())
}
