import HealthKit
import SinewKit
import SwiftUI
import WatchKit

/// Cardio running on the phone, from the wrist: the segment, what to set on the machine, the
/// zone to aim for with the heart rate now, and the time left. A tap on the wrist at each new
/// segment. Easier, Harder, Pause and Next go to the phone, which runs the session.
struct WatchCardioView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        if let cardio = phone.cardio {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let position = cardio.position(at: context.date)
                ScrollView {
                    VStack(spacing: 6) {
                        if let position {
                            segment(position, in: cardio)
                        } else {
                            Label("Plan done", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.green)
                            Text("Keep going, or finish on your iPhone.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        controls(cardio, hasSegment: position != nil)
                        DoneExercisingButton()
                    }
                }
                .onChange(of: position?.index) { _, index in
                    if index != nil { WKInterfaceDevice.current().play(.directionUp) }
                }
            }
            .navigationTitle(cardio.plan.machine.displayName)
        }
    }

    private func segment(_ position: CardioSession.Position, in cardio: CardioSession) -> some View {
        VStack(spacing: 2) {
            Text(position.segment.kind.displayName)
                .font(.headline)
                .foregroundStyle(position.segment.kind.isMain ? .orange : .green)
            Text(WorkoutFormat.countdown(position.remaining))
                .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
            Text(position.segment.settings.text(on: cardio.plan.machine))
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                Text("Aim \(position.segment.zonesText.lowercased())")
                if let heartRate = workout.heartRate, let zones = phone.zones {
                    HeartRateZoneLabel(zones: zones, heartRate: heartRate)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if let next = position.next {
                Text("Next: \(next.kind.displayName) \(WorkoutFormat.elapsed(next.duration))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func controls(_ cardio: CardioSession, hasSegment: Bool) -> some View {
        VStack(spacing: 6) {
            if hasSegment && !cardio.isPaused {
                HStack {
                    Button {
                        phone.send(.cardioStep(steps: -1))
                    } label: {
                        Image(systemName: "minus")
                    }
                    .accessibilityLabel("Easier")
                    Button {
                        phone.send(.cardioStep(steps: 1))
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Harder")
                }
            }
            HStack {
                Button {
                    phone.send(cardio.isPaused ? .cardioResume : .cardioPause)
                } label: {
                    Image(systemName: cardio.isPaused ? "play.fill" : "pause.fill")
                }
                .accessibilityLabel(cardio.isPaused ? "Resume" : "Pause")
                if hasSegment && !cardio.isPaused {
                    Button {
                        phone.send(.cardioSkip)
                    } label: {
                        Image(systemName: "forward.end.fill")
                    }
                    .accessibilityLabel("Next segment")
                }
            }
        }
    }
}

extension CardioActivity {
    /// What Apple Health records it as.
    var workoutType: HKWorkoutActivityType {
        switch self {
        case .walking: .walking
        case .running: .running
        case .cycling: .cycling
        case .rowing: .rowing
        }
    }
}
