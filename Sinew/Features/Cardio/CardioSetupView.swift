import SwiftUI
import SinewKit

/// Before cardio: the machine, steady or intervals, and how long, then the plan segment by
/// segment with what to set the machine to. As a finisher, its length is chosen here, apart
/// from the strength session's.
struct CardioSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let isFinisher: Bool
    /// Called after cardio has started, to open the player.
    let onStart: () -> Void

    @State private var machine: CardioMachine?
    @State private var goal: CardioGoal = .steady
    @State private var minutes = CardioPlanner.defaultSessionMinutes
    @State private var isStarting = false

    var body: some View {
        NavigationStack {
            Form {
                let machines = model.cardioMachines()
                if machines.isEmpty {
                    Section {
                        Text("This gym has no treadmill, bike or rower. Add one in the gym's equipment to plan cardio.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    machineSection(machines)
                    goalSection
                    lengthSection
                    if let machine {
                        planSection(model.cardioPlan(machine: machine, goal: goal, minutes: minutes, isFinisher: isFinisher))
                    }
                }
            }
            .navigationTitle(isFinisher ? "Cardio finisher" : "Cardio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let machine {
                    Button {
                        start(machine)
                    } label: {
                        Text(isFinisher ? "Finish strength and start" : "Start")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isStarting)
                    .padding()
                    .background(.bar)
                }
            }
            .onAppear {
                if machine == nil { machine = model.cardioMachines().first }
                minutes = isFinisher ? CardioPlanner.defaultFinisherMinutes : CardioPlanner.defaultSessionMinutes
            }
        }
    }

    private func start(_ machine: CardioMachine) {
        isStarting = true
        let plan = model.cardioPlan(machine: machine, goal: goal, minutes: minutes, isFinisher: isFinisher)
        Task {
            await model.startCardio(plan, isFinisher: isFinisher)
            onStart()
            dismiss()
        }
    }

    // MARK: Questions

    private func machineSection(_ machines: [CardioMachine]) -> some View {
        Section("Machine") {
            Picker("Machine", selection: $machine) {
                ForEach(machines) { option in
                    Label(option.displayName, systemImage: option.systemImage)
                        .tag(Optional(option))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var goalSection: some View {
        Section("Kind") {
            Picker("Kind", selection: $goal) {
                ForEach(CardioGoal.allCases) { option in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.displayName)
                        Text(option.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var lengthSection: some View {
        Section {
            Picker("Minutes", selection: $minutes) {
                ForEach(isFinisher ? CardioPlanner.finisherMinutes : CardioPlanner.sessionMinutes, id: \.self) { option in
                    Text("\(option) min").tag(option)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("How long?")
        } footer: {
            if isFinisher {
                Text("On top of your strength session, which is saved when the finisher starts.")
            }
        }
    }

    private func planSection(_ plan: CardioPlan) -> some View {
        Section {
            ForEach(CardioSegmentGroup.groups(of: plan.segments)) { group in
                CardioSegmentRow(group: group, machine: plan.machine)
            }
        } header: {
            Text("Plan · \(WorkoutFormat.elapsed(plan.duration))")
        } footer: {
            Text(plan.reason ?? "Settings are a starting point: change them on the machine if they feel wrong, and say how it felt at the end. Next time follows from that.")
        }
    }
}

/// Segments to show as one row: a run of intervals reads as "6 × Hard 1:00 / Easy 1:30".
struct CardioSegmentGroup: Identifiable {
    var id: UUID { segments[0].id }
    var segments: [CardioSegment]
    var rounds: Int

    static func groups(of segments: [CardioSegment]) -> [CardioSegmentGroup] {
        var groups: [CardioSegmentGroup] = []
        var index = 0
        while index < segments.count {
            let segment = segments[index]
            if segment.kind == .work, index + 1 < segments.count, segments[index + 1].kind == .recover {
                var rounds = 1
                var next = index + 2
                while next + 1 < segments.count, segments[next].kind == .work, segments[next + 1].kind == .recover {
                    rounds += 1
                    next += 2
                }
                groups.append(CardioSegmentGroup(segments: [segment, segments[index + 1]], rounds: rounds))
                index = next
            } else {
                groups.append(CardioSegmentGroup(segments: [segment], rounds: 1))
                index += 1
            }
        }
        return groups
    }
}

/// A segment, or a run of intervals, with its settings and zones.
struct CardioSegmentRow: View {
    let group: CardioSegmentGroup
    let machine: CardioMachine

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
            ForEach(group.segments) { segment in
                Text("\(group.segments.count > 1 ? segment.kind.displayName + ": " : "")\(segment.settings.text(on: machine)) · \(segment.zonesText)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    /// "Warm up · 4:30", or "6 × Hard 1:00 / Easy 1:30".
    private var title: String {
        if group.segments.count > 1 {
            let parts = group.segments.map { "\($0.kind.displayName) \(WorkoutFormat.elapsed($0.duration))" }
            return "\(group.rounds) × \(parts.joined(separator: " / "))"
        }
        let segment = group.segments[0]
        return "\(segment.kind.displayName) · \(WorkoutFormat.elapsed(segment.duration))"
    }
}

#Preview("Cardio") {
    CardioSetupView(isFinisher: false) {}
        .environment(AppModel.previewWithSession(started: false))
}

#Preview("Finisher") {
    CardioSetupView(isFinisher: true) {}
        .environment(AppModel.previewWithSession())
}
