import SwiftUI
import SinewKit

/// The session in progress. The user adjusts the current set's reps and weight, presses
/// Complete, and rests; the countdown runs on the phone and the watch. A completed set is final,
/// apart from undoing the last Complete. If a machine is taken, the user can choose another
/// exercise to do next and come back later. See docs/SPEC.md section 3.6.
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
                    ScrollViewReader { proxy in
                        List {
                            Section {
                                SessionProgress(session: session)
                            }
                            ForEach(session.exercises) { entry in
                                ExerciseSection(entry: entry, isCurrent: entry.id == session.currentExercise?.id, swapping: $swapping)
                                    .id(entry.id)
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
                            SessionControls(session: session, finish: { isConfirmingFinish = true })
                        }
                        .onChange(of: session.currentExercise?.id) { _, id in
                            if let id { withAnimation { proxy.scrollTo(id, anchor: .top) } }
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

/// Sets done so far, calories from the watch, and the time since the session started.
private struct SessionProgress: View {
    let session: WorkoutSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack {
                Label("\(session.setsCompleted) of \(session.totalSets) sets", systemImage: "checklist")
                Spacer()
                if let kcal = session.activeEnergyKcal {
                    Label("\(Int(kcal.rounded())) kcal", systemImage: "flame")
                    Spacer()
                }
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
    let isCurrent: Bool
    @Binding var swapping: WorkoutSession.ExerciseEntry?

    var body: some View {
        Section {
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                SetRow(entry: entry, set: set, number: index + 1, isCurrent: isCurrent && set.id == firstOpenSetID)
            }
            HStack {
                Button {
                    model.sessions.update { $0.addSet(to: entry.id) }
                } label: {
                    Label("Add set", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                Spacer()
                if !isCurrent && !entry.isFinished {
                    Button("Do this next") {
                        Task { await model.doNext(entry.id) }
                    }
                    .buttonStyle(.bordered)
                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.exerciseName(entry.exerciseID))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if isCurrent {
                            Text("Now")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.tint, in: .capsule)
                                .foregroundStyle(.white)
                        } else if entry.isFinished {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .accessibilityLabel("Done")
                        }
                    }
                    Text(model.equipmentText(entry.exerciseID))
                    Text(targetText)
                }
                .textCase(nil)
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
                    .disabled(entry.hasStarted)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Exercise options")
            }
        }
    }

    private var firstOpenSetID: WorkoutSession.SetEntry.ID? {
        entry.sets.first { !$0.isCompleted }?.id
    }

    /// "8–12 reps · 1–3 in reserve · Rest 1:30"
    private var targetText: String {
        "\(entry.dose.reps) reps · \(entry.dose.effort.inReserveText) · Rest \(WorkoutFormat.elapsed(TimeInterval(entry.dose.restSeconds)))"
    }
}

/// One set. Completed sets are final and show what was recorded; the others have reps and
/// weight to adjust before they're done.
private struct SetRow: View {
    @Environment(AppModel.self) private var model
    let entry: WorkoutSession.ExerciseEntry
    let set: WorkoutSession.SetEntry
    let number: Int
    /// The set Complete will record.
    let isCurrent: Bool
    private let units = BodyUnits.current
    @State private var isEnteringWeight = false
    @State private var weightInput = ""

    var body: some View {
        if set.isCompleted {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("Set \(number)")
                    .font(.headline)
                Spacer()
                Text(recordedText)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Set \(number) done, \(recordedText)")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Set \(number)")
                        .font(.headline)
                    if isCurrent {
                        Text("Next")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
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
            .listRowBackground(isCurrent ? Color.accentColor.opacity(0.08) : nil)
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
            }
        }
    }

    /// "10 reps · 40 kg · 12 kcal"
    private var recordedText: String {
        var parts = [set.reps == 1 ? "1 rep" : "\(set.reps) reps"]
        if let load = set.loadKg { parts.append(units.weightText(load)) }
        if let kcal = set.activeEnergyKcal { parts.append("\(Int(kcal.rounded())) kcal") }
        return parts.joined(separator: " · ")
    }

    /// The exercise's smallest jump in kg, or 5 lb for imperial units.
    private var weightStep: Double {
        guard units.metric else { return 5 / BodyUnits.poundsPerKilogram }
        return entry.increment > 0 ? entry.increment : 2.5
    }
}

/// The bottom of the screen: the rest countdown, undo, what's next (and changing it), and the
/// one Complete button.
private struct SessionControls: View {
    @Environment(AppModel.self) private var model
    let session: WorkoutSession
    let finish: () -> Void
    private let units = BodyUnits.current

    var body: some View {
        VStack(spacing: 12) {
            if session.rest.isRunning {
                RestPanel(session: session)
                Divider()
            }

            if session.canUndo, let last = session.lastCompletedSet {
                HStack {
                    Label("\(model.exerciseName(last.exercise.exerciseID)) set done", systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Undo") { Task { await model.undoLastComplete() } }
                        .font(.footnote)
                }
            }

            if let current = session.currentSet {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.exerciseName(current.exercise.exerciseID))
                            .font(.headline)
                            .lineLimit(1)
                        Text(currentText(current))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !session.otherUnfinishedExercises.isEmpty {
                        Menu {
                            ForEach(session.otherUnfinishedExercises) { entry in
                                Button(model.exerciseName(entry.exerciseID)) {
                                    Task { await model.doNext(entry.id) }
                                }
                            }
                        } label: {
                            Label("Change", systemImage: "arrow.left.arrow.right")
                        }
                        .accessibilityHint("Do another exercise next, for example if this machine is taken")
                    }
                }
                Button {
                    Task { await model.completeCurrentSet() }
                } label: {
                    Text("Complete")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button(action: finish) {
                    Text("All sets done: Finish")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding()
        .background(.bar)
    }

    /// "Set 2 of 3 · 10 reps · 40 kg"
    private func currentText(_ current: (exercise: WorkoutSession.ExerciseEntry, set: WorkoutSession.SetEntry)) -> String {
        let number = (current.exercise.sets.firstIndex { $0.id == current.set.id } ?? 0) + 1
        var parts = ["Set \(number) of \(current.exercise.sets.count)", "\(current.set.reps) reps"]
        if let load = current.set.loadKg { parts.append(units.weightText(load)) }
        return parts.joined(separator: " · ")
    }
}

/// The countdown to the next set, with a tap when it's over.
private struct RestPanel: View {
    @Environment(AppModel.self) private var model
    let session: WorkoutSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = session.rest.remaining(at: context.date) ?? 0
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(remaining > 0 ? "Rest" : "Rest over")
                        .font(.subheadline.weight(.semibold))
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
                    Button(remaining > 0 ? "Skip rest" : "Dismiss") { model.skipRest() }
                }
                .buttonStyle(.bordered)
            }
            .sensoryFeedback(.success, trigger: remaining == 0)
        }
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
