import SwiftUI
import SinewKit

/// Cardio in progress: the current segment, what to set the machine to, the heart-rate zone to
/// aim for, and the time left; what comes next; and how far through the plan. The user can
/// pause, move on early, or make it a step easier or harder. Finishing asks how it felt, which
/// sets next time's settings.
struct CardioPlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isFinishing = false

    var body: some View {
        NavigationStack {
            Group {
                if let session = model.sessions.activeCardio {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        CardioNowView(
                            session: session,
                            now: context.date,
                            heartRate: model.watchHeartRate,
                            zones: model.watchAge.flatMap(HeartRateZones.init(age:))
                        )
                    }
                    .navigationTitle("\(session.plan.machine.displayName) · \(session.plan.goal.displayName)")
                } else {
                    ContentUnavailableView("No cardio in progress", systemImage: "figure.run.treadmill")
                        .navigationTitle("Cardio")
                }
            }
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
                    Button("Finish") { isFinishing = true }
                        .disabled(model.sessions.activeCardio == nil)
                }
            }
            // Done exercising on the watch: say how it felt here.
            .onChange(of: model.watchDoneExercising, initial: true) { _, done in
                if done, model.sessions.activeCardio != nil { isFinishing = true }
            }
            .sheet(isPresented: $isFinishing) {
                CardioFinishView { dismiss() }
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/// The player's content at one moment.
private struct CardioNowView: View {
    @Environment(AppModel.self) private var model
    let session: CardioSession
    let now: Date
    let heartRate: Double?
    let zones: HeartRateZones?

    var body: some View {
        let position = session.position(at: now)
        ScrollView {
            VStack(spacing: 20) {
                overall
                if let position {
                    current(position)
                    controls(position)
                    if let next = position.next {
                        Label("Next: \(next.kind.displayName) \(WorkoutFormat.elapsed(next.duration)) · \(next.settings.text(on: session.plan.machine))",
                              systemImage: "arrow.turn.down.right")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    planDone
                }
            }
            .padding()
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: position?.index)
        .sensoryFeedback(.success, trigger: position == nil)
    }

    /// The whole plan: how far through, and what's left.
    private var overall: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: min(session.planTime(at: now), session.plan.duration), total: max(session.plan.duration, 1))
            HStack {
                Label(WorkoutFormat.elapsed(session.activeTime(at: now)), systemImage: "clock")
                Spacer()
                if session.isPaused {
                    Label("Paused", systemImage: "pause.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                }
                Text("\(WorkoutFormat.countdown(session.remaining(at: now))) left")
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func current(_ position: CardioSession.Position) -> some View {
        let segment = position.segment
        return VStack(spacing: 10) {
            Text(segment.kind.displayName)
                .font(.title2.weight(.semibold))
                .foregroundStyle(segment.kind.isMain ? Color.orange : Color.green)
            Text(WorkoutFormat.countdown(position.remaining))
                .font(.system(size: 72, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText(countsDown: true))
                .accessibilityLabel("\(Int(position.remaining.rounded(.up))) seconds left")
            Text(segment.settings.text(on: session.plan.machine))
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            heartRateLine(segment)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    /// "Aim for zone 2 · 132 bpm, zone 3". Effort only: a nudge, never a warning.
    private func heartRateLine(_ segment: CardioSegment) -> some View {
        var text = "Aim for \(segment.zonesText.lowercased())"
        var above = false
        if let heartRate {
            text += " · \(Int(heartRate.rounded())) bpm"
            if let zone = zones?.zone(for: heartRate) {
                text += ", zone \(zone)"
                above = zone > segment.zones.upperBound
            }
        }
        return VStack(spacing: 2) {
            Label(text, systemImage: "heart.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if above {
                Text("Above the target: ease off a step if you can't talk.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func controls(_ position: CardioSession.Position) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    model.stepCardio(by: -1)
                } label: {
                    Label("Easier", systemImage: "minus")
                        .frame(maxWidth: .infinity)
                }
                Button {
                    model.stepCardio(by: 1)
                } label: {
                    Label("Harder", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .disabled(session.isPaused)
            HStack(spacing: 12) {
                Button {
                    if session.isPaused {
                        model.resumeCardio()
                    } else {
                        model.pauseCardio()
                    }
                } label: {
                    Label(session.isPaused ? "Resume" : "Pause", systemImage: session.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.skipCardioSegment()
                } label: {
                    Label(position.next == nil ? "End plan" : "Next segment", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(session.isPaused)
            }
            .controlSize(.large)
            Text("Easier and Harder change this \(position.segment.kind.displayName.lowercased()) stretch and the ones like it after it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var planDone: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("Plan done")
                .font(.title2.weight(.semibold))
            Text("Keep going as long as you like, then tap Finish.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

/// How it felt, and the distance from the machine if the user wants to keep it.
struct CardioFinishView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Called once the session is saved or discarded, to close the player.
    let onDone: () -> Void

    @State private var distance = ""
    @State private var isConfirmingDiscard = false
    private let units = BodyUnits.current

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(CardioEffort.allCases, id: \.self) { effort in
                        Button {
                            finish(effort)
                        } label: {
                            Label(effort.displayName, systemImage: icon(effort))
                        }
                    }
                } header: {
                    Text("How did that feel?")
                } footer: {
                    Text("Next time on this machine is a step harder if it was too easy, a step easier if it was too hard.")
                }
                Section {
                    TextField("Optional", text: $distance)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Distance from the machine (\(units.metric ? "km" : "mi"))")
                }
                Section {
                    Button("Save without saying") { finish(nil) }
                    Button("Discard", role: .destructive) { isConfirmingDiscard = true }
                }
            }
            .navigationTitle("Finish cardio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Keep going") { dismiss() }
                }
            }
            .confirmationDialog("Discard this cardio session?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    model.discardCardio()
                    close()
                }
            }
        }
    }

    private func icon(_ effort: CardioEffort) -> String {
        switch effort {
        case .easy: "tortoise"
        case .right: "hand.thumbsup"
        case .hard: "flame"
        }
    }

    /// The distance typed, in km.
    private var distanceKm: Double? {
        let text = distance.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Double(text), value > 0 else { return nil }
        return units.metric ? value : value * 1.609_344
    }

    private func finish(_ effort: CardioEffort?) {
        model.finishCardio(effort: effort, distanceKm: distanceKm)
        close()
    }

    private func close() {
        dismiss()
        onDone()
    }
}

#if DEBUG
#Preview("Cardio") {
    let model = AppModel.previewWithSession(started: false)
    let plan = model.cardioPlan(machine: .treadmill, goal: .intervals, minutes: 20, isFinisher: false)
    model.sessions.startCardio(CardioSession(day: model.today, startedAt: Date().addingTimeInterval(-200), plan: plan))
    return CardioPlayerView()
        .environment(model)
}
#endif
