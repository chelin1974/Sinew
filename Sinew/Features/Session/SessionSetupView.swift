import SwiftUI
import SinewKit

/// Before a session: what the user wants to train and how long they have, with Sinew's
/// recommendation picked to start with, then the plan set by set, warm-ups included.
/// See docs/SPEC.md section 3.5.
struct SessionSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Called after the session has started, to open the player.
    let onStart: () -> Void

    @State private var focus: SessionFocus?
    @State private var minutes: Int?
    private let units = BodyUnits.current

    var body: some View {
        NavigationStack {
            Form {
                let recommendation = model.sessionRecommendation()
                if let recommendation {
                    recommendationSection(recommendation)
                }
                focusSection(recommended: recommendation?.focus)
                lengthSection(recommended: recommendation?.minutes)
                planSections(recommendation: recommendation)
            }
            .navigationTitle("Today's session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                let recommendation = model.sessionRecommendation()
                if focus == nil { focus = recommendation?.focus ?? .fullBody }
                if minutes == nil { minutes = recommendation?.minutes ?? 45 }
            }
        }
    }

    // MARK: Questions

    private func recommendationSection(_ recommendation: SessionRecommendation) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("\(recommendation.focus.displayName) · \(recommendation.minutes) min", systemImage: "sparkles")
                    .font(.headline)
                ForEach(recommendation.reasons, id: \.self) { reason in
                    Text(reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            if focus != recommendation.focus || minutes != recommendation.minutes {
                Button("Use the recommendation") {
                    focus = recommendation.focus
                    minutes = recommendation.minutes
                }
            }
        } header: {
            Text("Recommended")
        }
    }

    private func focusSection(recommended: SessionFocus?) -> some View {
        Section("What are you training?") {
            ForEach(SessionFocus.allCases) { option in
                Button {
                    focus = option
                } label: {
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(option.displayName)
                                        .foregroundStyle(Color.primary)
                                    if option == recommended {
                                        RecommendedBadge()
                                    }
                                }
                                Text(option.summary)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: option.systemImage)
                        }
                        Spacer()
                        if option == focus {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(option == focus ? .isSelected : [])
            }
        }
    }

    private func lengthSection(recommended: Int?) -> some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SessionLength.options, id: \.self) { option in
                        Button {
                            minutes = option
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(option)")
                                    .font(.headline.monospacedDigit())
                                Text(option == recommended ? "min ✦" : "min")
                                    .font(.caption2)
                            }
                            .frame(minWidth: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(option == minutes ? Color.accentColor : Color.secondary)
                        .accessibilityLabel("\(option) minutes\(option == recommended ? ", recommended" : "")")
                        .accessibilityAddTraits(option == minutes ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("How long do you have?")
        } footer: {
            if let recommended {
                Text("✦ Recommended: \(recommended) minutes.")
            }
        }
    }

    // MARK: The plan

    @ViewBuilder
    private func planSections(recommendation: SessionRecommendation?) -> some View {
        switch model.todaysPlan(focus: focus, minutes: minutes) {
        case .success(.training(let exercises)) where !exercises.isEmpty:
            Section {
                ForEach(exercises, id: \.exerciseID) { planned in
                    PlannedExerciseRow(planned: planned, units: units)
                }
            } header: {
                Text("Your plan")
            } footer: {
                Text(planFooter(exercises, recommendation: recommendation))
            }
            Section {
                Button {
                    model.beginSession(exercises)
                    dismiss()
                    onStart()
                    Task { await model.sessionStarted() }
                } label: {
                    Label("Start session", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        case .success(.training):
            Section {
                Text("Nothing for \(focus?.displayName.lowercased() ?? "this") fits your gym and conditions today. Try another focus.")
                    .foregroundStyle(.secondary)
            }
        case .success(.restDay):
            Section {
                Label("Today is a rest day.", systemImage: "bed.double")
            }
        case .failure:
            Section {
                Text("Sinew can't plan a session yet. Add your gym and tell Sinew about you on the Today tab.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func planFooter(_ exercises: [PlannedExercise], recommendation: SessionRecommendation?) -> String {
        var parts = ["About \(SessionBuilder.estimatedMinutes(exercises)) minutes."]
        if exercises.contains(where: { !$0.warmUps.isEmpty }) {
            parts.append("Warm-up sets come before the heavy lifts; they don't count towards your progress.")
        }
        if exercises.contains(where: \.dose.isCalibration) {
            parts.append("Where there's no weight yet, pick one you could lift a few more times than asked; Sinew sets the next from what you log.")
        }
        if recommendation?.readiness != nil {
            parts.append("Effort is eased a little today.")
        }
        parts.append("You can change sets, reps, weights and exercises as you go.")
        return parts.joined(separator: " ")
    }
}

/// One planned exercise: its target, then each set, warm-ups first.
private struct PlannedExerciseRow: View {
    @Environment(AppModel.self) private var model
    let planned: PlannedExercise
    let units: BodyUnits
    @State private var howTo: HowToTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.exerciseName(planned.exerciseID))
                    .font(.headline)
                Spacer()
                Button {
                    howTo = HowToTarget(id: planned.exerciseID)
                } label: {
                    Label("How to", systemImage: "play.circle")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("How to do \(model.exerciseName(planned.exerciseID))")
            }
            Text(model.equipmentText(planned.exerciseID))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("\(planned.dose.reps) reps · \(planned.dose.effort.inReserveText) · Rest \(WorkoutFormat.elapsed(TimeInterval(planned.dose.restSeconds)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(planned.warmUps.enumerated()), id: \.offset) { index, warmUp in
                    setLine(label: "Warm-up \(index + 1)", reps: warmUp.reps, load: warmUp.loadKg, isWarmUp: true)
                }
                ForEach(0..<planned.dose.sets, id: \.self) { index in
                    setLine(label: "Set \(index + 1)", reps: planned.dose.reps.lower, load: planned.dose.loadKg, isWarmUp: false)
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 2)
        .sheet(item: $howTo) { target in
            ExerciseHowToView(exerciseID: target.id)
        }
    }

    private func setLine(label: String, reps: Int, load: Double?, isWarmUp: Bool) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(isWarmUp ? Color.secondary : Color.primary)
            Spacer()
            Text(numbers(reps: reps, load: load, isWarmUp: isWarmUp))
                .monospacedDigit()
                .foregroundStyle(isWarmUp ? Color.secondary : Color.primary)
        }
        .font(.subheadline)
    }

    /// "8 × 60 kg", "10 × light", "8 reps" or "8 × your choice".
    private func numbers(reps: Int, load: Double?, isWarmUp: Bool) -> String {
        if let load { return "\(reps) × \(units.weightText(load))" }
        if isWarmUp { return "\(reps) × light" }
        if planned.dose.isCalibration { return "\(reps) × your choice" }
        return "\(reps) reps"
    }
}

private struct RecommendedBadge: View {
    var body: some View {
        Text("Recommended")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
            .foregroundStyle(.tint)
    }
}

#Preview {
    SessionSetupView(onStart: {})
        .environment(AppModel.previewWithSession(started: false))
}
