import SwiftUI
import SinewKit

/// The session in progress, in three steps, as on the watch:
/// 1. Today's exercises, with what's done, calories and heart rate from the watch.
/// 2. An exercise's sets, with reps and weight to adjust, and one Complete button. A completed
///    set is final, apart from undoing the last Complete.
/// 3. After Complete, the rest countdown, on the phone and the watch. When it's over the next
///    set is up; when the exercise's last set is done, it's back to the exercises.
/// If a machine is taken, the user picks another exercise and comes back later.
/// See docs/SPEC.md section 3.6.
struct SessionPlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [WorkoutSession.ExerciseEntry.ID] = []
    @State private var swapping: WorkoutSession.ExerciseEntry?
    @State private var isAddingExercise = false
    @State private var isConfirmingFinish = false
    @State private var isAddingFinisher = false

    var body: some View {
        // A cardio finisher takes over once it starts, which also ends the strength session.
        if model.sessions.active == nil, model.sessions.activeCardio != nil {
            CardioPlayerView()
        } else {
            strengthPlayer
        }
    }

    private var strengthPlayer: some View {
        NavigationStack(path: $path) {
            Group {
                if let session = model.sessions.active {
                    List {
                        Section {
                            SessionProgress(session: session, heartRate: model.watchHeartRate)
                            if session.rest.isRunning {
                                RestBanner(session: session)
                            }
                        }
                        Section("Exercises") {
                            ForEach(session.exercises) { entry in
                                exerciseRow(entry, in: session)
                            }
                            Button {
                                isAddingExercise = true
                            } label: {
                                Label("Add exercise", systemImage: "plus")
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        if session.currentSet == nil || model.watchDoneExercising {
                            VStack(spacing: 8) {
                                if model.watchDoneExercising && session.currentSet != nil {
                                    Label("Done on your watch", systemImage: "applewatch")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                if !model.cardioMachines().isEmpty {
                                    Button {
                                        isAddingFinisher = true
                                    } label: {
                                        Label("Add a cardio finisher", systemImage: "figure.run.treadmill")
                                            .font(.headline)
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                }
                                Button {
                                    isConfirmingFinish = true
                                } label: {
                                    Text(session.currentSet == nil ? "All sets done: Finish" : "Finish")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .controlSize(.large)
                            .padding()
                            .background(.bar)
                        }
                    }
                    .navigationTitle(model.sessionTitle(session))
                } else {
                    ContentUnavailableView("No session in progress", systemImage: "figure.strengthtraining.traditional")
                        .navigationTitle("Session")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: WorkoutSession.ExerciseEntry.ID.self) { id in
                ExerciseSetsView(entryID: id)
            }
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
                if !model.cardioMachines().isEmpty {
                    Button("Add a cardio finisher") { isAddingFinisher = true }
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
            .sheet(isPresented: $isAddingFinisher) {
                CardioSetupView(isFinisher: true) {}
            }
        }
    }

    /// Opens the exercise's sets and makes it the one being done.
    private func exerciseRow(_ entry: WorkoutSession.ExerciseEntry, in session: WorkoutSession) -> some View {
        Button {
            if entry.id != session.currentExercise?.id {
                Task { await model.doNext(entry.id) }
            }
            path = [entry.id]
        } label: {
            ExerciseRow(entry: entry, isCurrent: entry.id == session.currentExercise?.id)
        }
        .disabled(entry.isFinished)
        .swipeActions {
            if !entry.hasStarted {
                Button(role: .destructive) {
                    model.sessions.update { $0.remove(entry.id) }
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                Button {
                    swapping = entry
                } label: {
                    Label("Swap", systemImage: "arrow.triangle.2.circlepath")
                }
                .tint(.blue)
            }
        }
    }
}

/// Sets done so far, calories and heart rate from the watch, and the time since the session
/// started.
private struct SessionProgress: View {
    let session: WorkoutSession
    let heartRate: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack {
                Label("\(session.setsCompleted) of \(session.totalSets) sets", systemImage: "checklist")
                Spacer()
                if let heartRate {
                    Label("\(Int(heartRate.rounded()))", systemImage: "heart.fill")
                        .accessibilityLabel("\(Int(heartRate.rounded())) beats per minute")
                    Spacer()
                }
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

/// Rest after an exercise's last set, before the next exercise: shown on the list.
private struct RestBanner: View {
    @Environment(AppModel.self) private var model
    let session: WorkoutSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = session.rest.remaining(at: context.date) ?? 0
            HStack {
                Label(remaining > 0 ? "Rest \(WorkoutFormat.countdown(remaining))" : "Rest over", systemImage: "timer")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.green)
                Spacer()
                if session.canUndo {
                    Button("Undo") { Task { await model.undoLastComplete() } }
                        .buttonStyle(.borderless)
                }
                Button(remaining > 0 ? "Skip" : "Dismiss") { model.skipRest() }
                    .buttonStyle(.borderless)
            }
            .sensoryFeedback(.success, trigger: remaining == 0)
        }
    }
}

/// An exercise in the list: done, being done, or to do, with its next set.
private struct ExerciseRow: View {
    @Environment(AppModel.self) private var model
    let entry: WorkoutSession.ExerciseEntry
    let isCurrent: Bool
    private let units = BodyUnits.current

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.isFinished ? "checkmark.circle.fill" : isCurrent ? "play.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(entry.isFinished || isCurrent ? Color.green : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.exerciseName(entry.exerciseID))
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text(model.equipmentText(entry.exerciseID))
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            if !entry.isFinished {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .opacity(entry.isFinished ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    /// "1 of 3 sets · 10 × 40 kg", or "3 sets done · 42 kcal".
    private var detail: String {
        if entry.isFinished {
            let kcal = entry.activeEnergyKcal.map { " · \(Int($0.rounded())) kcal" } ?? ""
            return "\(entry.sets.count) sets done\(kcal)"
        }
        let sets = "\(entry.setsCompleted) of \(entry.sets.count) sets"
        guard let next = entry.sets.first(where: { !$0.isCompleted }) else { return sets }
        let numbers = next.loadKg.map { "\(next.reps) × \(units.weightText($0))" } ?? "\(next.reps) reps"
        return "\(sets) · \(numbers)"
    }
}

/// One exercise's sets, and Complete for the next one. After Complete, the rest countdown;
/// after the last set, back to the list.
private struct ExerciseSetsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let entryID: WorkoutSession.ExerciseEntry.ID
    @State private var howTo: HowToTarget?

    var body: some View {
        Group {
            if let session = model.sessions.active, let entry = session.exercises.first(where: { $0.id == entryID }) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if session.lastCompletedSet?.exercise.id == entryID, let remaining = session.rest.remaining(at: context.date), remaining > 0 {
                        RestScreen(session: session, entry: entry, remaining: remaining, progress: session.rest.progress(at: context.date) ?? 0)
                    } else {
                        setsList(entry)
                    }
                }
                .navigationTitle(model.exerciseName(entry.exerciseID))
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            howTo = HowToTarget(id: entry.exerciseID)
                        } label: {
                            Label("How to", systemImage: "play.circle")
                        }
                    }
                }
            }
        }
        .sheet(item: $howTo) { target in
            ExerciseHowToView(exerciseID: target.id)
        }
        .onChange(of: isFinished) { _, finished in
            if finished { dismiss() }
        }
    }

    private var isFinished: Bool {
        model.sessions.active?.exercises.first { $0.id == entryID }?.isFinished ?? true
    }

    /// Warm-ups and working sets are numbered separately: "Warm-up 2", "Set 1".
    static func number(of set: WorkoutSession.SetEntry, in entry: WorkoutSession.ExerciseEntry) -> Int {
        let sameKind = entry.sets.filter { $0.isWarmUp == set.isWarmUp }
        return (sameKind.firstIndex { $0.id == set.id } ?? 0) + 1
    }

    private func setsList(_ entry: WorkoutSession.ExerciseEntry) -> some View {
        let next = entry.sets.first { !$0.isCompleted }
        return List {
            Section {
                ForEach(entry.sets) { set in
                    SetRow(entry: entry, set: set, number: Self.number(of: set, in: entry), isCurrent: set.id == next?.id)
                }
                Button {
                    model.sessions.update { $0.addSet(to: entry.id) }
                } label: {
                    Label("Add set", systemImage: "plus.circle")
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.equipmentText(entry.exerciseID))
                    Text("\(entry.dose.reps.description) reps · \(entry.dose.effort.inReserveText) · Rest \(WorkoutFormat.elapsed(TimeInterval(entry.dose.restSeconds)))")
                }
                .textCase(nil)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await model.completeNextSet(of: entry.id) }
            } label: {
                Text("Complete")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.large)
            .disabled(next == nil)
            .padding()
            .background(.bar)
        }
    }
}

/// The countdown to the next set, with a tap when it's over.
private struct RestScreen: View {
    @Environment(AppModel.self) private var model
    let session: WorkoutSession
    let entry: WorkoutSession.ExerciseEntry
    let remaining: TimeInterval
    let progress: Double
    private let units = BodyUnits.current

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            ZStack {
                Circle()
                    .stroke(.green.opacity(0.2), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: 1 - progress)
                    .stroke(.green, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 4) {
                    Text("Rest")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(WorkoutFormat.countdown(remaining))
                        .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                }
            }
            .frame(width: 240, height: 240)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Rest, \(WorkoutFormat.countdown(remaining)) left")

            if let text = nextText {
                Text(text)
                    .font(.title3)
            }

            HStack(spacing: 12) {
                Button("−15 s") { Task { await model.extendRest(by: -15) } }
                Button("+15 s") { Task { await model.extendRest(by: 15) } }
                Button("Skip rest") { model.skipRest() }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            if session.canUndo {
                Button("Undo Complete") { Task { await model.undoLastComplete() } }
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    /// "Next: set 2 · 10 × 40 kg"
    private var nextText: String? {
        guard let set = entry.sets.first(where: { !$0.isCompleted }) else { return nil }
        let numbers = set.loadKg.map { "\(set.reps) × \(units.weightText($0))" } ?? "\(set.reps) reps"
        let number = ExerciseSetsView.number(of: set, in: entry)
        return "Next: \(set.isWarmUp ? "warm-up" : "set") \(number) · \(numbers)"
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
                Text(title)
                    .font(.headline)
                    .foregroundStyle(set.isWarmUp ? Color.secondary : Color.primary)
                Spacer()
                Text(recordedText)
                    .foregroundStyle(.secondary)
                if canSetRIR {
                    rirMenu
                }
            }
            .accessibilityElement(children: canSetRIR ? .contain : .combine)
            .accessibilityLabel("\(title) done, \(recordedText)")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(set.isWarmUp ? Color.secondary : Color.primary)
                    if set.isWarmUp, set.loadKg == nil {
                        Text("About half your working weight")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
            .alert("Weight for \(title.lowercased())", isPresented: $isEnteringWeight) {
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

    /// "Set 2" or "Warm-up 1".
    private var title: String {
        self.set.isWarmUp ? "Warm-up \(number)" : "Set \(number)"
    }

    /// The set was just completed: the user can say how hard it was, until the next Complete.
    /// Warm-ups are meant to be easy, so they aren't asked.
    private var canSetRIR: Bool {
        !set.isWarmUp && (model.sessions.active?.canSetRIR(for: set.id) ?? false)
    }

    /// How many more reps the user could have done. Much too easy or hard changes the weight
    /// of the exercise's next sets.
    private var rirMenu: some View {
        Menu {
            Picker("Reps in reserve", selection: Binding(
                get: { set.rir },
                set: { rir in model.sessions.update { $0.setRIR(rir, for: set.id) } }
            )) {
                ForEach(0...5, id: \.self) { rir in
                    Text(rir == 0 ? "0, couldn't do another" : rir == 5 ? "5 or more" : "\(rir) more").tag(Int?.some(rir))
                }
            }
        } label: {
            Text(set.rir.map { "RIR \($0)" } ?? "RIR?")
                .font(.callout.weight(.semibold))
        }
        .accessibilityLabel("Reps in reserve for \(title.lowercased())")
        .accessibilityValue(set.rir.map { "\($0)" } ?? "Not given")
    }

    /// "10 reps · 40 kg · RIR 2 · 12 kcal"
    private var recordedText: String {
        var parts = [set.reps == 1 ? "1 rep" : "\(set.reps) reps"]
        if let load = set.loadKg { parts.append(units.weightText(load)) }
        if let rir = set.rir, !canSetRIR { parts.append("RIR \(rir)") }
        if let kcal = set.activeEnergyKcal { parts.append("\(Int(kcal.rounded())) kcal") }
        return parts.joined(separator: " · ")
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

#Preview("1. Exercises") {
    SessionPlayerView()
        .environment(AppModel.previewWithSession())
}

#Preview("2. Sets") {
    let model = AppModel.previewWithSession()
    model.skipRest()
    return NavigationStack {
        ExerciseSetsView(entryID: model.sessions.active!.exercises[0].id)
    }
    .environment(model)
}

#Preview("3. Rest") {
    let model = AppModel.previewWithSession()
    return NavigationStack {
        ExerciseSetsView(entryID: model.sessions.active!.exercises[0].id)
    }
    .environment(model)
}

extension RIRTarget {
    /// "1–3 in reserve": how many more reps the user could have done.
    var inReserveText: String {
        lower == upper ? "\(lower) in reserve" : "\(lower)–\(upper) in reserve"
    }
}
