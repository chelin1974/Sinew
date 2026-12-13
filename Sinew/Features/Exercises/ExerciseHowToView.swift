import SinewKit
import SwiftUI

/// How to do an exercise: the animation, the muscles it works, the steps, common mistakes and
/// when to take care. Opened from the plan and from the session.
struct ExerciseHowToView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let exerciseID: ExerciseID

    var body: some View {
        NavigationStack {
            Group {
                if let exercise = model.library?.exercise(exerciseID) {
                    content(exercise)
                        .navigationTitle(exercise.name)
                } else {
                    ContentUnavailableView("No instructions for this exercise", systemImage: "questionmark.circle")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func content(_ exercise: Exercise) -> some View {
        List {
            if let motion = MotionLibrary.bundled?.motion(for: exercise.id) {
                Section {
                    ExerciseAnimationView(motion: motion, exercise: exercise)
                        .frame(maxWidth: .infinity)
                        .frame(height: 300)
                        .padding(.vertical, 8)
                } footer: {
                    Text("Tap the animation to pause it.")
                }
            }

            Section("Works") {
                LabeledContent {
                    Text(names(exercise.primaryMuscles))
                        .foregroundStyle(MotionCanvas.muscleColor)
                        .multilineTextAlignment(.trailing)
                } label: {
                    Text("Mainly")
                }
                if !exercise.secondaryMuscles.isEmpty {
                    LabeledContent {
                        Text(names(exercise.secondaryMuscles))
                            .foregroundStyle(MotionCanvas.muscleColor.opacity(0.7))
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Text("Helped by")
                    }
                }
                LabeledContent("Equipment", value: model.equipmentText(exercise.id))
            }

            Section {
                Text(exercise.summary)
            }

            Section("How to do it") {
                ForEach(Array(exercise.cues.enumerated()), id: \.offset) { index, cue in
                    Label {
                        Text(cue)
                    } icon: {
                        Text("\(index + 1)")
                            .font(.callout.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.accentColor))
                    }
                }
            }

            if !exercise.commonMistakes.isEmpty {
                Section("Common mistakes") {
                    ForEach(exercise.commonMistakes, id: \.self) { mistake in
                        Label(mistake, systemImage: "xmark.circle")
                    }
                }
            }

            if !exercise.cautions.isEmpty {
                Section("Take care") {
                    ForEach(exercise.cautions, id: \.self) { caution in
                        Label(caution, systemImage: "exclamationmark.triangle")
                    }
                }
            }

            if !exercise.regressions.isEmpty || !exercise.progressions.isEmpty {
                Section("Variations") {
                    if !exercise.regressions.isEmpty {
                        LabeledContent("Easier", value: exercise.regressions.map { model.exerciseName($0) }.joined(separator: ", "))
                    }
                    if !exercise.progressions.isEmpty {
                        LabeledContent("Harder", value: exercise.progressions.map { model.exerciseName($0) }.joined(separator: ", "))
                    }
                }
            }
        }
    }

    private func names(_ muscles: [Muscle]) -> String {
        muscles.map(\.displayName).joined(separator: ", ")
    }
}

/// The exercise shown in a how-to sheet.
struct HowToTarget: Identifiable {
    let id: ExerciseID
}
