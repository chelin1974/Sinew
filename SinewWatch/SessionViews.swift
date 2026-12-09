import SinewKit
import SwiftUI
import WatchKit

/// The session running on the iPhone, run from the watch:
/// 1. Today's exercises, with heart rate and calories.
/// 2. An exercise's sets, with reps and weights to adjust, and Complete.
/// 3. After Complete, the rest countdown. When it's over, the next set is up; when the
///    exercise's last set is done, it's back to the exercises.
struct SessionFlowView: View {
    @Environment(PhoneLink.self) private var phone
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            SessionHomeView { path = [$0] }
                .navigationDestination(for: UUID.self) { id in
                    ExerciseSetsView(exerciseID: id)
                }
        }
        .alert("Not saved", isPresented: commandFailed) {
            Button("OK") {}
        } message: {
            Text(phone.commandError ?? "")
        }
    }

    private var commandFailed: Binding<Bool> {
        Binding { phone.commandError != nil } set: { if !$0 { phone.commandError = nil } }
    }
}

// MARK: 1. Today's exercises

struct SessionHomeView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WorkoutManager.self) private var workout
    /// Opens an exercise's sets.
    let open: (UUID) -> Void

    var body: some View {
        if let session = phone.session {
            List {
                Section {
                    WorkoutMetricsRow()
                    if session.restEndsAt != nil {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Label("Rest \(WorkoutFormat.countdown(session.restRemaining(at: context.date) ?? 0))", systemImage: "timer")
                                .font(.system(.body, design: .rounded).monospacedDigit())
                                .foregroundStyle(.green)
                        }
                    }
                }
                Section {
                    ForEach(session.exercises) { exercise in
                        Button {
                            start(exercise, in: session)
                        } label: {
                            ExerciseRow(exercise: exercise, unit: session.weightUnit, isCurrent: exercise.id == session.currentExerciseID)
                        }
                        .disabled(exercise.isFinished)
                    }
                } footer: {
                    Text("\(session.setsCompleted) of \(session.totalSets) sets done")
                }
                if session.isFinished {
                    Button {
                        phone.send(.finish)
                    } label: {
                        Label("Finish session", systemImage: "flag.checkered")
                    }
                    .tint(.green)
                }
            }
            .navigationTitle(session.title)
        }
    }

    /// Makes `exercise` the next one, starts tracking heart rate and calories if they aren't
    /// yet, and opens its sets.
    private func start(_ exercise: WatchSessionSnapshot.Exercise, in session: WatchSessionSnapshot) {
        if exercise.id != session.currentExerciseID {
            phone.send(.doNext(exercise: exercise.id))
        }
        if workout.phase == .idle {
            Task { await workout.start() }
        }
        open(exercise.id)
    }
}

/// Heart rate and active calories from the workout the watch tracks.
private struct WorkoutMetricsRow: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(WatchToday.self) private var today

    var body: some View {
        HStack {
            metric(heartRateText, unit: "bpm", systemImage: "heart.fill", color: .red)
            Spacer()
            metric(workout.isActive ? "\(Int(workout.activeEnergyKcal.rounded()))" : "—", unit: "kcal", systemImage: "flame.fill", color: .orange)
        }
    }

    private func metric(_ value: String, unit: String, systemImage: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(value)
                .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
            Text(unit)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var heartRateText: String {
        (workout.heartRate ?? today.heartRate).map { "\(Int($0.rounded()))" } ?? "—"
    }
}

private struct ExerciseRow: View {
    let exercise: WatchSessionSnapshot.Exercise
    let unit: WatchSessionSnapshot.WeightUnit
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: exercise.isFinished ? "checkmark.circle.fill" : isCurrent ? "play.circle.fill" : "circle")
                .foregroundStyle(exercise.isFinished || isCurrent ? .green : .secondary)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name)
                    .font(.headline)
                    .lineLimit(2)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(exercise.isFinished ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    /// "1 of 3 sets · 10 × 24 kg", or "3 sets done".
    private var detail: String {
        if exercise.isFinished { return "\(exercise.sets.count) sets done" }
        let sets = "\(exercise.setsCompleted) of \(exercise.sets.count) sets"
        guard let next = exercise.currentSet else { return sets }
        return "\(sets) · \(SetText.numbers(next, unit: unit))"
    }
}

// MARK: 2. An exercise's sets

struct ExerciseSetsView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(\.dismiss) private var dismiss
    let exerciseID: UUID

    var body: some View {
        Group {
            if let session = phone.session, let exercise = session.exercise(exerciseID) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    // Rest after this exercise's set; when it's over, the next set is up.
                    if session.lastExerciseID == exerciseID, let remaining = session.restRemaining(at: context.date), remaining > 0 {
                        RestView(session: session, exercise: exercise, remaining: remaining, progress: session.restProgress(at: context.date) ?? 0)
                    } else {
                        SetsMatrixView(exercise: exercise, unit: session.weightUnit)
                    }
                }
            }
        }
        // Every set done: back to the exercises.
        .onChange(of: phone.session?.exercise(exerciseID)?.isFinished ?? true) { _, finished in
            if finished { dismiss() }
        }
    }
}

/// Every set of the exercise: done ones locked, open ones with reps and weight to tap and
/// change with the Digital Crown, and Complete for the next one.
private struct SetsMatrixView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WorkoutManager.self) private var workout
    let exercise: WatchSessionSnapshot.Exercise
    let unit: WatchSessionSnapshot.WeightUnit
    @State private var editing: SetValueEditor.Target?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(exercise.name)
                    .font(.headline)
                    .lineLimit(2)
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Text("Set")
                        Text("Reps")
                        Text(exercise.isWeighted ? unit.rawValue : "")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                        row(set, number: index + 1)
                    }
                }
            }
        }
        .navigationTitle(title)
        // Always in reach, however far the sets scroll.
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    complete()
                } label: {
                    Label("Complete", systemImage: "checkmark")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .tint(.green)
                .buttonStyle(.borderedProminent)
                .disabled(exercise.currentSet == nil)
            }
        }
        .sheet(item: $editing) { target in
            SetValueEditor(target: target, unit: unit)
        }
    }

    /// "Set 2 of 3"
    private var title: String {
        guard let current = exercise.currentSet,
              let index = exercise.sets.firstIndex(where: { $0.id == current.id }) else { return "Done" }
        return "Set \(index + 1) of \(exercise.sets.count)"
    }

    @ViewBuilder
    private func row(_ set: WatchSessionSnapshot.SetRow, number: Int) -> some View {
        let isNext = set.id == exercise.currentSet?.id
        GridRow {
            Group {
                if set.isCompleted {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Set \(number) done")
                } else {
                    Text("\(number)")
                        .foregroundStyle(isNext ? .green : .primary)
                }
            }
            .font(.system(.body, design: .rounded).weight(.semibold))
            ValueCell(text: "\(set.reps)", isNext: isNext, isLocked: set.isCompleted) {
                editing = .init(exercise: exercise, set: set, number: number, field: .reps)
            }
            .accessibilityLabel("Set \(number), \(set.reps) reps")
            if exercise.isWeighted {
                ValueCell(text: set.loadKg.map(unit.number) ?? "—", isNext: isNext, isLocked: set.isCompleted) {
                    editing = .init(exercise: exercise, set: set, number: number, field: .weight)
                }
                .accessibilityLabel("Set \(number), \(set.loadKg.map(unit.text) ?? "no weight")")
            } else {
                Text("BW")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Bodyweight")
            }
        }
    }

    private func complete() {
        guard let set = exercise.currentSet else { return }
        phone.send(.complete(exercise: exercise.id, set: set.id, workout: workout.report()))
        WKInterfaceDevice.current().play(.success)
    }
}

/// A rep count or weight in the matrix. Open sets' values can be tapped to change.
private struct ValueCell: View {
    let text: String
    let isNext: Bool
    let isLocked: Bool
    let edit: () -> Void

    var body: some View {
        if isLocked {
            Text(text)
                .font(.system(.body, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 32)
        } else {
            Button(action: edit) {
                Text(text)
                    .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
                    .foregroundStyle(isNext ? Color.black : Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(isNext ? Color.green : Color.gray.opacity(0.3), in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Double-tap to change")
        }
    }
}

/// Changes one set's reps or weight, with the Digital Crown or − and +.
struct SetValueEditor: View {
    struct Target: Identifiable {
        enum Field { case reps, weight }
        let exercise: WatchSessionSnapshot.Exercise
        let set: WatchSessionSnapshot.SetRow
        let number: Int
        let field: Field
        var id: String { "\(set.id)-\(field)" }
    }

    @Environment(PhoneLink.self) private var phone
    @Environment(\.dismiss) private var dismiss
    let target: Target
    let unit: WatchSessionSnapshot.WeightUnit
    /// Reps, or kg.
    @State private var value: Double

    init(target: Target, unit: WatchSessionSnapshot.WeightUnit) {
        self.target = target
        self.unit = unit
        switch target.field {
        case .reps: _value = State(initialValue: Double(target.set.reps))
        case .weight: _value = State(initialValue: target.set.loadKg ?? 0)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(target.field == .reps ? "Set \(target.number) reps" : "Set \(target.number) weight")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button {
                    value = max(range.lowerBound, value - step)
                } label: {
                    Image(systemName: "minus")
                }
                .accessibilityLabel("Less")
                VStack(spacing: 0) {
                    Text(valueText)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(target.field == .reps ? "reps" : unit.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 70)
                .focusable()
                .digitalCrownRotation($value, from: range.lowerBound, through: range.upperBound, by: step,
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                Button {
                    value = min(range.upperBound, value + step)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("More")
            }
            .buttonStyle(.bordered)
            Button("Done") { dismiss() }
                .tint(.green)
        }
        // Saved however the editor closes.
        .onDisappear(perform: save)
    }

    private var range: ClosedRange<Double> {
        switch target.field {
        case .reps: Double(WorkoutSession.repsRange.lowerBound)...Double(WorkoutSession.repsRange.upperBound)
        case .weight: 0...500
        }
    }

    /// One rep; the exercise's smallest jump in kg, or 5 lb.
    private var step: Double {
        switch target.field {
        case .reps: 1
        case .weight: unit == .kg ? target.exercise.increment : 5 / WatchSessionSnapshot.WeightUnit.poundsPerKilogram
        }
    }

    private var valueText: String {
        switch target.field {
        case .reps: "\(Int(value.rounded()))"
        case .weight: value > 0.001 ? unit.number(value) : "—"
        }
    }

    private func save() {
        switch target.field {
        case .reps:
            let reps = Int(value.rounded())
            if reps != target.set.reps { phone.send(.setReps(set: target.set.id, reps: reps)) }
        case .weight:
            let kg = value > 0.001 ? (value * 1000).rounded() / 1000 : nil
            if kg != target.set.loadKg { phone.send(.setLoad(set: target.set.id, kg: kg)) }
        }
    }
}

// MARK: 3. Rest

/// The countdown to the next set, which is up when it's over.
private struct RestView: View {
    @Environment(PhoneLink.self) private var phone
    let session: WatchSessionSnapshot
    let exercise: WatchSessionSnapshot.Exercise
    let remaining: TimeInterval
    let progress: Double

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(.green.opacity(0.25), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: 1 - progress)
                        .stroke(.green, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(WorkoutFormat.countdown(remaining))
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                }
                .frame(width: 110, height: 110)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rest, \(WorkoutFormat.countdown(remaining)) left")

                if let next = exercise.currentSet, let index = exercise.sets.firstIndex(where: { $0.id == next.id }) {
                    Text("Next: set \(index + 1) · \(SetText.numbers(next, unit: session.weightUnit))")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }

                HStack {
                    Button("−15") { phone.send(.extendRest(seconds: -15)) }
                        .accessibilityLabel("15 seconds less")
                    Button("+15") { phone.send(.extendRest(seconds: 15)) }
                        .accessibilityLabel("15 seconds more")
                    Button {
                        phone.send(.skipRest)
                    } label: {
                        Image(systemName: "forward.end.fill")
                    }
                    .accessibilityLabel("Skip rest")
                }
                .buttonStyle(.bordered)

                if session.canUndo {
                    Button("Undo Complete") { phone.send(.undo) }
                        .font(.footnote)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Rest")
    }
}

enum SetText {
    /// "10 × 24 kg", or "10 reps" without a weight.
    static func numbers(_ set: WatchSessionSnapshot.SetRow, unit: WatchSessionSnapshot.WeightUnit) -> String {
        guard let load = set.loadKg else { return set.reps == 1 ? "1 rep" : "\(set.reps) reps" }
        return "\(set.reps) × \(unit.text(load))"
    }
}

#if DEBUG
extension WatchSessionSnapshot {
    /// Previews: a full-body session with the first exercise under way.
    static func preview(resting: Bool) -> WatchSessionSnapshot {
        let squat = Exercise(id: UUID(), name: "Barbell back squat", increment: 2.5, restSeconds: 120, sets: [
            .init(id: UUID(), reps: 8, loadKg: 60, isCompleted: true),
            .init(id: UUID(), reps: 8, loadKg: 60, isCompleted: false),
            .init(id: UUID(), reps: 8, loadKg: 60, isCompleted: false),
        ])
        return WatchSessionSnapshot(
            title: "Full body",
            exercises: [
                squat,
                Exercise(id: UUID(), name: "Dumbbell bench press", increment: 2, restSeconds: 90, sets: [
                    .init(id: UUID(), reps: 10, loadKg: 20, isCompleted: false),
                    .init(id: UUID(), reps: 10, loadKg: 20, isCompleted: false),
                    .init(id: UUID(), reps: 10, loadKg: 20, isCompleted: false),
                ]),
                Exercise(id: UUID(), name: "Seated cable row", increment: 5, restSeconds: 90, sets: [
                    .init(id: UUID(), reps: 12, loadKg: 35, isCompleted: false),
                    .init(id: UUID(), reps: 12, loadKg: 35, isCompleted: false),
                ]),
                Exercise(id: UUID(), name: "Hanging knee raise", increment: 0, restSeconds: 60, sets: [
                    .init(id: UUID(), reps: 12, loadKg: nil, isCompleted: false),
                    .init(id: UUID(), reps: 12, loadKg: nil, isCompleted: false),
                ]),
            ],
            currentExerciseID: squat.id,
            lastExerciseID: squat.id,
            restEndsAt: resting ? Date().addingTimeInterval(84) : nil,
            restDuration: 120,
            canUndo: true
        )
    }
}

#Preview("1. Exercises") {
    NavigationStack {
        SessionHomeView { _ in }
    }
    .environment(PhoneLink.preview(session: .preview(resting: false)))
    .environment(WorkoutManager())
    .environment(WatchToday())
}

#Preview("2. Sets") {
    let session = WatchSessionSnapshot.preview(resting: false)
    NavigationStack {
        ExerciseSetsView(exerciseID: session.exercises[0].id)
    }
    .environment(PhoneLink.preview(session: session))
    .environment(WorkoutManager())
}

#Preview("3. Rest") {
    let session = WatchSessionSnapshot.preview(resting: true)
    NavigationStack {
        ExerciseSetsView(exerciseID: session.exercises[0].id)
    }
    .environment(PhoneLink.preview(session: session))
    .environment(WorkoutManager())
}

#Preview("Edit weight") {
    let session = WatchSessionSnapshot.preview(resting: false)
    let squat = session.exercises[0]
    SetValueEditor(target: .init(exercise: squat, set: squat.sets[1], number: 2, field: .weight), unit: .kg)
        .environment(PhoneLink.preview(session: session))
}
#endif
