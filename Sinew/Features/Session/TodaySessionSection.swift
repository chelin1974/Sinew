import SwiftUI
import SinewKit

/// Today's session on the Today tab: what's planned, or what Sinew still needs to plan it,
/// and the button to start or resume it.
struct TodaySessionSection: View {
    @Environment(AppModel.self) private var model
    @State private var isAnsweringAboutYou = false
    @State private var isPlaying = false
    @State private var isSettingUp = false
    @State private var isPlanningCardio = false
    /// The setup sheet started a session: open the player once the sheet has gone.
    @State private var playAfterSetup = false
    /// The workout summary on show: opened when a workout ends, or from today's card.
    @State private var shownSummary: WorkoutSummary?

    var body: some View {
        Group {
            if model.sessions.active == nil, let cardio = model.sessions.activeCardio {
                Section(cardio.isFinisher ? "Cardio finisher in progress" : "Cardio in progress") {
                    LabeledContent(cardio.plan.machine.displayName, value: cardio.plan.goal.displayName)
                    Button {
                        isPlaying = true
                    } label: {
                        Label("Resume cardio", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if let session = model.sessions.active {
                Section("Session in progress") {
                    LabeledContent(model.exerciseName(session.currentExercise?.exerciseID ?? ""),
                                   value: "\(session.setsCompleted) of \(session.totalSets) sets")
                    Button {
                        isPlaying = true
                    } label: {
                        Label("Resume session", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                if let summary = model.summaries.latest(on: model.today) {
                    Section("Today's workout") {
                        WorkoutSummaryRow(summary: summary) { shownSummary = summary }
                    }
                }
                switch model.todaysPlan() {
                case .failure(.needsProfile):
                    Section("Today's session") {
                        Text("Sinew needs your age and training experience to plan your sessions.")
                            .foregroundStyle(.secondary)
                        Button("Tell Sinew about you") { isAnsweringAboutYou = true }
                    }
                case .failure(.needsGym):
                    Section("Today's session") {
                        Text("Add or choose the gym you're training at, and Sinew will plan a session from its equipment.")
                            .foregroundStyle(.secondary)
                    }
                case .failure(.libraryUnavailable):
                    Section("Today's session") {
                        Text("The exercise library couldn't be loaded.")
                            .foregroundStyle(.secondary)
                    }
                case .success(.restDay):
                    Section("Today's session") {
                        Label("Rest day", systemImage: "bed.double")
                        cardioButton(footnote: "Easy cardio is fine on a rest day.")
                    }
                case .success(.training):
                    plannedSection()
                }
            }
        }
        .sheet(isPresented: $isAnsweringAboutYou) {
            AboutYouView()
        }
        .sheet(isPresented: $isSettingUp, onDismiss: {
            if playAfterSetup {
                playAfterSetup = false
                isPlaying = true
            }
        }) {
            SessionSetupView { playAfterSetup = true }
        }
        .sheet(isPresented: $isPlanningCardio, onDismiss: {
            if playAfterSetup {
                playAfterSetup = false
                isPlaying = true
            }
        }) {
            CardioSetupView(isFinisher: false) { playAfterSetup = true }
        }
        .fullScreenCover(isPresented: $isPlaying, onDismiss: {
            // The workout just ended: show what was done, and the coach's advice.
            if let summary = model.takeFinishedSummary() { shownSummary = summary }
        }) {
            SessionPlayerView()
        }
        .sheet(item: $shownSummary) { summary in
            WorkoutSummaryView(summaryID: summary.id)
        }
    }

    /// Cardio on its own, if the gym has a treadmill, bike or rower.
    @ViewBuilder
    private func cardioButton(footnote: String?) -> some View {
        if !model.cardioMachines().isEmpty {
            Button {
                isPlanningCardio = true
            } label: {
                Label("Plan cardio", systemImage: "figure.run.treadmill")
            }
            if let footnote {
                Text(footnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Sinew's suggestion for today, and the button that asks what to train and for how long.
    @ViewBuilder
    private func plannedSection() -> some View {
        Section {
            if model.sessions.trained(on: model.today) {
                Label("You've trained today. Another session is optional.", systemImage: "checkmark.seal")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let recommendation = model.sessionRecommendation() {
                VStack(alignment: .leading, spacing: 4) {
                    Label("\(recommendation.focus.displayName) · \(recommendation.minutes) min", systemImage: recommendation.focus.systemImage)
                        .font(.headline)
                    if let reason = recommendation.reasons.first {
                        Text(reason)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button {
                isSettingUp = true
            } label: {
                Label("Plan and start", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            cardioButton(footnote: nil)
        } header: {
            Text("Today's session")
        } footer: {
            Text("Choose what to train and how long you have; Sinew suggests both, and sets every set's weight from your progress.")
        }
    }
}

#Preview("Planned") {
    List { TodaySessionSection() }
        .environment(AppModel.previewWithSession(started: false))
}

#Preview("Needs profile") {
    List { TodaySessionSection() }
        .environment(AppModel.preview())
}
