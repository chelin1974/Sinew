import SwiftUI
import SinewKit

/// The session in progress: each exercise's sets with reps and weight to adjust, Completed to
/// record a set, and the rest countdown to the next one. See docs/SPEC.md section 3.6.
struct SessionPlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var swapping: WorkoutSession.ExerciseEntry?
    @State private var isAddingExercise = false
    @State private var isConfirmingFinish = false

    var body: some View {
        NavigationStack {
            Group {
                if let session = model.sessions.active {
                    List {
                        Section {
                            SessionProgress(session: session)
                        }
                        ForEach(session.exercises) { entry in
                            ExerciseSection(entry: entry, swapping: $swapping)
                        }
                        Section {
                            Button {
                                isAddingExercise = true
                            } label: {
                                Label("Add exercise", systemImage: "plus")
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        if session.rest.isRunning {
                            RestBar(session: session)
                        }
                    }
                } else {
                    ContentUnavailableView("No session in progress", systemImage: "figure.strengthtraining.traditional")
                }
            }
            .navigationTitle("Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Minimise", systemImage: "chevron.down")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { isConfirmingFinish = true }
                        .disabled(model.sessions.active == nil)
                }
            }
            .confirmationDialog("Finish this session?", isPresented: $isConfirmingFinish, titleVisibility: .visible) {
                Button("Finish and save") {
                    model.finishSession()
                    dismiss()
                }
                Button("Discard session", role: .destructive) {
                    model.discardSession()
                    dismiss()
                }
            } message: {
                Text("Completed sets are saved and set your weights for next time.")
            }
            .sheet(item: $swapping) { entry in
                SwapExerciseView(entry: entry)
            }
            .sheet(isPresented: $isAddingExercise) {
                AddExerciseView()
            }
        }
    }
}

/// Sets done so far and the time since the session started.
private struct SessionProgress: View {
    let session: WorkoutSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack {
                Label("\(session.setsCompleted) of \(session.totalSets) sets", systemImage: "checklist")
                Spacer()
                Label(WorkoutFormat.elapsed(context.date.timeIntervalSince(session.startedAt)), systemImage: "clock")
                    .monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }
}

/// One exercise: its equipment and target, then its sets.
private struct ExerciseSection: View {
    @Environment(AppModel.self) private var model
    let entry: WorkoutSession.ExerciseEntry
    @Binding var swapping: WorkoutSession.ExerciseEntry?

    var body: some View {
        Section {
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                SetRow(entry: entry, set: set, number: index + 1)
            }
            Button {
                model.sessions.update { $0.addSet(to: entry.id) }
            } label: {
                Label("Add set", systemImage: "plus.circle")
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.exerciseName(entry.exerciseID))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .textCase(nil)
                    Text(model.equipmentText(entry.exerciseID))
                        .textCase(nil)
                    Text(targetText)
                        .textCase(nil)
                }
                Spacer()
                Menu {
                    Button {
                        swapping = entry
                    } label: {
                        Label("Swap exercise", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(entry.hasStarted)
                    Button(role: .destructive) {
                        model.sessions.update { $0.remove(entry.id) }
                    } label: {
                        Label("Remove exercise", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Exercise options")
            }
        }
    }

    /// "8–12 reps · 1–3 in reserve · Rest 1:30"
    private var targetText: String {
        "\(entry.dose.reps) reps · \(entry.dose.effort.inReserveText) · Rest \(WorkoutFormat.elapsed(TimeInterval(entry.dose.restSeconds)))"
    }
}

/// One set: reps and weight to adjust, then Completed.
private struct SetRow: View {
    @Environment(AppModel.self) private var model
    let entry: WorkoutSession.ExerciseEntry
    let set: WorkoutSession.SetEntry
    let number: Int
    private let units = BodyUnits.current
    @State private var isEnteringWeight = false
    @State private var weightInput = ""

    var body: some View {
        Group {
            if set.isCompleted {
                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text("Set \(number)")
                        .font(.headline)
                    Spacer()
                    Text(numbersText)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Set \(number) completed, \(numbersText)")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Set \(number)")
                            .font(.headline)
                        Spacer()
                        Button {
                            Task { await model.completeSet(set.id) }
                        } label: {
                            Label("Completed", systemImage: "checkmark")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    HStack(spacing: 24) {
                        ValueStepper(
                            value: "\(set.reps)",
                            unit: set.reps == 1 ? "rep" : "reps",
                            decrease: { model.sessions.update { $0.changeReps(by: -1, for: set.id) } },
                            increase: { model.sessions.update { $0.changeReps(by: 1, for: set.id) } }
                        )
                        ValueStepper(
                            value: set.loadKg.map { units.inputText(units.displayWeight($0)) } ?? "—",
                            unit: set.loadKg == nil && entry.increment == 0 ? "bodyweight" : units.weightUnit,
                            decrease: { model.sessions.update { $0.changeLoad(by: -weightStep, for: set.id) } },
                            increase: { model.sessions.update { $0.changeLoad(by: weightStep, for: set.id) } },
                            edit: {
                                weightInput = units.inputText(set.loadKg.map(units.displayWeight))
                                isEnteringWeight = true
                            }
                        )
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .alert("Weight for set \(number)", isPresented: $isEnteringWeight) {
            TextField(units.weightUnit, text: $weightInput)
                .keyboardType(.decimalPad)
            Button("Save") {
                let kg = units.parseWeight(weightInput)
                model.sessions.update { $0.setLoad(kg, for: set.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(entry.increment > 0 ? "In \(units.weightUnit)." : "In \(units.weightUnit), for added weight. Leave empty for bodyweight.")
        }
        .swipeActions {
            Button(role: .destructive) {
                model.sessions.update { $0.removeSet(set.id) }
            } label: {
                Label("Remove set", systemImage: "trash")
            }
            if set.isCompleted {
                Button {
                    model.sessions.update { $0.reopen(set.id) }
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .tint(.orange)
            }
        }
    }

    private var numbersText: String {
        let reps = set.reps == 1 ? "1 rep" : "\(set.reps) reps"
        return set.loadKg.map { "\(reps) · \(units.weightText($0))" } ?? reps
    }

    /// The exercise's smallest jump in kg, or 5 lb for imperial units.
    private var weightStep: Double {
        guard units.metric else { return 5 / BodyUnits.poundsPerKilogram }
        return entry.increment > 0 ? entry.increment : 2.5
    }
}

/// A value with large − and + buttons. With `edit`, tapping the value lets the user type it.
private struct ValueStepper: View {
    let value: String
    let unit: String?
    let decrease: () -> Void
    let increase: () -> Void
    var edit: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Button(action: decrease) {
                Image(systemName: "minus.circle.fill")
            }
            .accessibilityLabel("Less")
            if let edit {
                Button(action: edit) { label }
                    .accessibilityHint("Double-tap to type a value")
            } else {
                label
            }
            Button(action: increase) {
                Image(systemName: "plus.circle.fill")
            }
            .accessibilityLabel("More")
        }
        .font(.title)
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
    }

    private var label: some View {
        VStack(spacing: 0) {
            // Explicit colours: inside a button, .primary would take the tint.
            Text(value)
                .font(.title3.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let unit {
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(minWidth: 64)
    }
}

/// The countdown to the next set, with a tap when it's over.
private struct RestBar: View {
    @Environment(AppModel.self) private var model
    let session: WorkoutSession
    private let units = BodyUnits.current

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = session.rest.remaining(at: context.date) ?? 0
            VStack(spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(remaining > 0 ? "Rest" : "Rest over")
                            .font(.subheadline.weight(.semibold))
                        if let next = session.nextSet {
                            Text(nextText(next))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Text(WorkoutFormat.countdown(remaining))
                        .font(.largeTitle.monospacedDigit().weight(.semibold))
                        .contentTransition(.numericText(countsDown: true))
                }
                ProgressView(value: session.rest.progress(at: context.date) ?? 1)
                HStack {
                    Button("−15 s") { Task { await model.extendRest(by: -15) } }
                    Button("+15 s") { Task { await model.extendRest(by: 15) } }
                    Spacer()
                    Button(remaining > 0 ? "Skip" : "Done") { model.skipRest() }
                        .buttonStyle(.borderedProminent)
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .background(.bar)
            .sensoryFeedback(.success, trigger: remaining == 0)
        }
    }

    /// "Next: Goblet squat, 10 reps · 40 kg"
    private func nextText(_ next: (exercise: WorkoutSession.ExerciseEntry, set: WorkoutSession.SetEntry)) -> String {
        var text = "Next: \(model.exerciseName(next.exercise.exerciseID)), \(next.set.reps) reps"
        if let load = next.set.loadKg { text += " · \(units.weightText(load))" }
        return text
    }
}

/// Other exercises that train the same thing, for a machine that's taken or doesn't suit today.
private struct SwapExerciseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entry: WorkoutSession.ExerciseEntry

    var body: some View {
        NavigationStack {
            let options = model.alternatives(to: entry)
            List(options) { exercise in
                Button {
                    model.swap(entry.id, for: exercise)
                    dismiss()
                } label: {
                    ExerciseLabel(exercise: exercise)
                }
            }
            .overlay {
                if options.isEmpty {
                    ContentUnavailableView("Nothing else fits", systemImage: "arrow.triangle.2.circlepath",
                                           description: Text("Your gym doesn't have another exercise for this movement."))
                }
            }
            .navigationTitle("Swap \(model.exerciseName(entry.exerciseID))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// Any exercise the gym can do, to add to the session.
private struct AddExerciseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let options = model.addableExercises().filter {
                search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
            }
            List(options) { exercise in
                Button {
                    model.add(exercise)
                    dismiss()
                } label: {
                    ExerciseLabel(exercise: exercise)
                }
            }
            .searchable(text: $search)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

private struct ExerciseLabel: View {
    @Environment(AppModel.self) private var model
    let exercise: Exercise

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(exercise.name)
                .foregroundStyle(.primary)
            Text(model.equipmentText(exercise.id))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview("Resting") {
    SessionPlayerView()
        .environment(AppModel.previewWithSession())
}

extension RIRTarget {
    /// "1–3 in reserve": how many more reps the user could have done.
    var inReserveText: String {
        lower == upper ? "\(lower) in reserve" : "\(lower)–\(upper) in reserve"
    }
}
