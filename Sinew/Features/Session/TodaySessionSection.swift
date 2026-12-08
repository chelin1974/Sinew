import SwiftUI
import SinewKit

/// Today's session on the Today tab: what's planned, or what Sinew still needs to plan it,
/// and the button to start or resume it.
struct TodaySessionSection: View {
    @Environment(AppModel.self) private var model
    @State private var isAnsweringAboutYou = false
    @State private var isPlaying = false
    private let units = BodyUnits.current

    var body: some View {
        Group {
            if let session = model.sessions.active {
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
                    }
                case .success(.training(let exercises)):
                    plannedSection(exercises)
                }
            }
        }
        .sheet(isPresented: $isAnsweringAboutYou) {
            AboutYouView()
        }
        .fullScreenCover(isPresented: $isPlaying) {
            SessionPlayerView()
        }
    }

    @ViewBuilder
    private func plannedSection(_ exercises: [PlannedExercise]) -> some View {
        Section {
            if model.sessions.trained(on: model.today) {
                Label("You've trained today. Another session is optional.", systemImage: "checkmark.seal")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(exercises, id: \.exerciseID) { planned in
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.exerciseName(planned.exerciseID))
                    Text(model.equipmentText(planned.exerciseID))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(doseText(planned.dose))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                Task {
                    await model.startSession(exercises)
                    isPlaying = true
                }
            } label: {
                Label("Start session", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(exercises.isEmpty)
        } header: {
            Text("Today's session")
        } footer: {
            Text("About \(SessionBuilder.estimatedMinutes(exercises)) minutes. You can change sets, reps, weights and exercises as you go.")
        }
    }

    /// "3 × 8–12 reps · 40 kg · Rest 1:30"
    private func doseText(_ dose: Dose) -> String {
        var parts = ["\(dose.sets) × \(dose.reps) reps"]
        if let load = dose.loadKg {
            parts.append(units.weightText(load))
        } else if dose.isCalibration {
            parts.append("find a weight that feels moderate")
        }
        parts.append("Rest \(WorkoutFormat.elapsed(TimeInterval(dose.restSeconds)))")
        return parts.joined(separator: " · ")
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
