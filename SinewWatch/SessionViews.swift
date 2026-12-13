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
            if phone.session == nil, phone.cardio != nil {
                WatchCardioView()
            } else {
                SessionHomeView { path = [$0] }
                    .navigationDestination(for: UUID.self) { id in
                        ExerciseSetsView(exerciseID: id)
                    }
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
                    if phone.isWaitingForPhone {
                        Label("Saved here. Waiting for your iPhone", systemImage: "iphone.slash")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let last = session.lastCompletedSet, let exercise = session.lastExerciseID.flatMap(session.exercise) {
                        RIRButton(exercise: exercise, set: last)
                    }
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
                DoneExercisingButton(isFinished: session.isFinished)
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

/// Heart rate, its zone, and active calories from the workout the watch tracks.
private struct WorkoutMetricsRow: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(WatchToday.self) private var today
    @Environment(PhoneLink.self) private var phone

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                metric(heartRateText, unit: "bpm", systemImage: "heart.fill", color: .red)
                Spacer()
                metric(workout.isActive ? "\(Int(workout.activeEnergyKcal.rounded()))" : "—", unit: "kcal", systemImage: "flame.fill", color: .orange)
            }
            if let heartRate = workout.heartRate, let zones = phone.zones {
                HeartRateZoneLabel(zones: zones, heartRate: heartRate)
            }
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
                if let muscles = exercise.muscles, !muscles.isEmpty {
                    Text(muscles.map(\.displayName).joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                if let cue = exercise.cue {
                    Text(cue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Text("Set")
                        Text("Reps")
                        Text(exercise.isWeighted ? unit.rawValue : "")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    ForEach(exercise.sets) { set in
                        row(set, number: exercise.number(of: set))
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

    /// "Set 2 of 3", or "Warm-up 1"
    private var title: String {
        guard let current = exercise.currentSet else { return "Done" }
        let number = exercise.number(of: current)
        return current.isWarmUp ? "Warm-up \(number)" : "Set \(number) of \(exercise.workingSetCount)"
    }

    @ViewBuilder
    private func row(_ set: WatchSessionSnapshot.SetRow, number: Int) -> some View {
        let isNext = set.id == exercise.currentSet?.id
        GridRow {
            Group {
                if set.isCompleted {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(set.isWarmUp ? Color.secondary : Color.green)
                        .accessibilityLabel("\(set.isWarmUp ? "Warm-up" : "Set") \(number) done")
                } else {
                    Text(set.isWarmUp ? "W\(number)" : "\(number)")
                        .foregroundStyle(isNext ? Color.green : set.isWarmUp ? Color.secondary : Color.primary)
                        .accessibilityLabel(set.isWarmUp ? "Warm-up \(number)" : "Set \(number)")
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
        enum Field { case reps, weight, rir }
        let exercise: WatchSessionSnapshot.Exercise
        let set: WatchSessionSnapshot.SetRow
        let number: Int
        let field: Field
        var id: String { "\(set.id)-\(field)" }

        /// What the editor starts at: reps, kg, or reps in reserve.
        var initialValue: Double {
            switch field {
            case .reps: Double(set.reps)
            case .weight: set.loadKg ?? 0
            // Starts at the top of the target, so one tap on Done confirms an on-target set.
            case .rir: Double(set.rir ?? exercise.effort?.upper ?? 2)
            }
        }

        var range: ClosedRange<Double> {
            switch field {
            case .reps: Double(WorkoutSession.repsRange.lowerBound)...Double(WorkoutSession.repsRange.upperBound)
            case .weight: 0...500
            case .rir: Double(WorkoutSession.rirRange.lowerBound)...Double(WorkoutSession.rirRange.upperBound)
            }
        }

        /// One rep; the exercise's smallest jump in kg, or 5 lb.
        func step(in unit: WatchSessionSnapshot.WeightUnit) -> Double {
            switch field {
            case .reps, .rir: 1
            case .weight: unit == .kg ? exercise.increment : 5 / WatchSessionSnapshot.WeightUnit.poundsPerKilogram
            }
        }

        /// One step up or down, kept in range.
        func adjusted(_ value: Double, by steps: Int, in unit: WatchSessionSnapshot.WeightUnit) -> Double {
            min(range.upperBound, max(range.lowerBound, value + Double(steps) * step(in: unit)))
        }

        func valueText(_ value: Double, in unit: WatchSessionSnapshot.WeightUnit) -> String {
            switch field {
            case .reps, .rir: "\(Int(value.rounded()))"
            case .weight: value > 0.001 ? unit.number(value) : "—"
            }
        }

        /// The change to send to the phone when the editor closes on `value`; nil if nothing changed.
        func change(to value: Double) -> WatchSessionCommand.Action? {
            switch field {
            case .reps:
                let reps = Int(value.rounded())
                return reps == set.reps ? nil : WatchSessionCommand.Action.setReps(set: set.id, reps: reps)
            case .weight:
                let kg = value > 0.001 ? (value * 1000).rounded() / 1000 : nil
                return kg == set.loadKg ? nil : WatchSessionCommand.Action.setLoad(set: set.id, kg: kg)
            case .rir:
                let rir = Int(value.rounded())
                return rir == set.rir ? nil : WatchSessionCommand.Action.setRIR(set: set.id, rir: rir)
            }
        }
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
        _value = State(initialValue: target.initialValue)
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button {
                    value = target.adjusted(value, by: -1, in: unit)
                } label: {
                    Image(systemName: "minus")
                }
                .accessibilityLabel("Less")
                VStack(spacing: 0) {
                    Text(target.valueText(value, in: unit))
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(unitText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 70)
                .focusable()
                .digitalCrownRotation($value, from: target.range.lowerBound, through: target.range.upperBound, by: target.step(in: unit),
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                Button {
                    value = target.adjusted(value, by: 1, in: unit)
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

    private var title: String {
        switch target.field {
        case .reps: "Set \(target.number) reps"
        case .weight: "Set \(target.number) weight"
        case .rir: "Set \(target.number): how many more could you do?"
        }
    }

    private var unitText: String {
        switch target.field {
        case .reps: "reps"
        case .weight: unit.rawValue
        case .rir: target.exercise.effort.map { "in reserve · aim \($0.lower)–\($0.upper)" } ?? "in reserve"
        }
    }

    private func save() {
        if let change = target.change(to: value) { phone.send(change) }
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

                if let last = session.lastCompletedSet {
                    RIRButton(exercise: exercise, set: last)
                }

                if let next = exercise.currentSet {
                    Text("Next: \(next.isWarmUp ? "warm-up" : "set") \(exercise.number(of: next)) · \(SetText.numbers(next, unit: session.weightUnit))")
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

/// How hard the set just completed was, as reps in reserve: tap, turn the Digital Crown, Done.
/// Much too easy or hard changes the weight of the exercise's next sets.
private struct RIRButton: View {
    let exercise: WatchSessionSnapshot.Exercise
    let set: WatchSessionSnapshot.SetRow
    @State private var isEditing = false

    var body: some View {
        Button {
            isEditing = true
        } label: {
            HStack {
                Label("Reps left", systemImage: "gauge.with.dots.needle.67percent")
                Spacer()
                Text(set.rir.map { "\($0)" } ?? "—")
                    .font(.system(.body, design: .rounded).monospacedDigit().weight(.semibold))
                    .foregroundStyle(set.rir == nil ? Color.secondary : Color.green)
            }
            .font(.footnote)
        }
        .accessibilityLabel("Reps in reserve for the last set")
        .accessibilityValue(set.rir.map { "\($0)" } ?? "Not given")
        .sheet(isPresented: $isEditing) {
            SetValueEditor(target: .init(exercise: exercise, set: set, number: number, field: .rir), unit: .kg)
        }
    }

    private var number: Int {
        (exercise.sets.firstIndex { $0.id == set.id } ?? 0) + 1
    }
}

/// "Zone 3", as effort only: Apple's own notifications cover high and low heart rate.
struct HeartRateZoneLabel: View {
    let zones: HeartRateZones
    let heartRate: Double

    var body: some View {
        if let zone = zones.zone(for: heartRate) {
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { index in
                    Capsule()
                        .fill(index <= zone ? Self.color(for: zone) : Color.gray.opacity(0.3))
                        .frame(width: 10, height: 4)
                }
                Text("Zone \(zone)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Self.color(for: zone))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate zone \(zone) of 5")
        }
    }

    /// Calm colours, with no red: a zone is effort, not a warning.
    static func color(for zone: Int) -> Color {
        switch zone {
        case 1: .blue
        case 2: .teal
        case 3: .green
        case 4: .yellow
        default: .orange
        }
    }
}

enum SetText {
    /// "10 × 24 kg", or "10 reps" without a weight.
    static func numbers(_ set: WatchSessionSnapshot.SetRow, unit: WatchSessionSnapshot.WeightUnit) -> String {
        guard let load = set.loadKg else {
            if set.isWarmUp { return "\(set.reps) × light" }
            return set.reps == 1 ? "1 rep" : "\(set.reps) reps"
        }
        return "\(set.reps) × \(unit.text(load))"
    }
}

#if DEBUG
extension WatchSessionSnapshot {
    /// Previews: a full-body session with the first exercise under way.
    static func preview(resting: Bool) -> WatchSessionSnapshot {
        let squat = Exercise(id: UUID(), name: "Barbell back squat", increment: 2.5, restSeconds: 120, effort: RIRTarget(1, 3), sets: [
            .init(id: UUID(), reps: 8, loadKg: 60, isCompleted: true, rir: 2),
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

#Preview("Reps in reserve") {
    let session = WatchSessionSnapshot.preview(resting: true)
    let squat = session.exercises[0]
    SetValueEditor(target: .init(exercise: squat, set: squat.sets[0], number: 1, field: .rir), unit: .kg)
        .environment(PhoneLink.preview(session: session))
}

#Preview("Edit weight") {
    let session = WatchSessionSnapshot.preview(resting: false)
    let squat = session.exercises[0]
    SetValueEditor(target: .init(exercise: squat, set: squat.sets[1], number: 2, field: .weight), unit: .kg)
        .environment(PhoneLink.preview(session: session))
}
#endif

// MARK: Done exercising

/// Hands the session back to the phone, which starts and ends every session: the user
/// finishes there, or adds a cardio finisher.
struct DoneExercisingButton: View {
    @Environment(PhoneLink.self) private var phone
    /// Everything planned is done, so this is the next step rather than stopping early.
    var isFinished = false

    var body: some View {
        if phone.isHandedBack {
            Label("Finish on your iPhone, or add cardio there", systemImage: "iphone")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Button {
                phone.doneExercising()
            } label: {
                Label("Done exercising", systemImage: "flag.checkered")
            }
            .tint(isFinished ? .green : nil)
        }
    }
}
