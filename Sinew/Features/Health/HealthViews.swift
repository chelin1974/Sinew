import SinewKit
import SwiftUI
import UIKit

/// Profile → Apple Health: connect, choose what's written, and see what's read.
struct HealthSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var isConnecting = false
    @State private var connectFailed = false

    private var health: HealthModel { model.health }

    var body: some View {
        Form {
            if !health.isAvailable {
                Section {
                    Text("Apple Health isn't available on this device.")
                        .foregroundStyle(.secondary)
                }
            } else if health.isConnected {
                Section {
                    Toggle("Save check-in weight to Health", isOn: Binding(
                        get: { health.savesWeight },
                        set: { health.setSavesWeight($0) }
                    ))
                } footer: {
                    Text("Sinew sessions will also be saved as workouts, so they show in the Fitness app and count towards your rings, once session logging is built.")
                }

                Section {
                    Button("Change what Sinew can read") {
                        // Health permissions live in the Health app; Settings is the closest place Sinew can open.
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Button("Stop using Apple Health", role: .destructive) {
                        health.disconnect()
                    }
                } footer: {
                    Text("To change permissions, open the Health app, tap your profile picture, then Apps → Sinew. Stopping here makes Sinew forget what it read; nothing is deleted from Health.")
                }
            } else {
                Section {
                    Button {
                        Task {
                            isConnecting = true
                            connectFailed = !(await health.connect())
                            isConnecting = false
                        }
                    } label: {
                        if isConnecting {
                            ProgressView()
                        } else {
                            Label("Connect Apple Health", systemImage: "heart.fill")
                        }
                    }
                    .disabled(isConnecting)
                    if connectFailed {
                        Text("Apple Health couldn't be connected. Try again.")
                            .foregroundStyle(.red)
                    }
                } footer: {
                    Text("Apple asks you about each type of data. Sinew works without any of them.")
                }
            }

            Section("What Sinew reads") {
                Label("Steps and active energy, for your daily activity", systemImage: "figure.walk")
                Label("Sleep, resting heart rate and heart rate variability, compared with your own usual levels before a session", systemImage: "bed.double")
                Label("Workouts from other apps, so a hard run counts as training", systemImage: "figure.run")
                Label("Body weight, to pre-fill check-ins", systemImage: "scalemass")
            }

            Section {
                Text("Health data stays on this phone. It's never sent to the Sinew server or the AI coach, never used for advertising and never sold.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Apple Health")
    }
}

/// Today's activity and readiness from Apple Health. Shows nothing until Health is connected.
struct HealthTodaySection: View {
    @Environment(AppModel.self) private var model

    private var health: HealthModel { model.health }

    var body: some View {
        if health.isConnected {
            Section {
                if !health.readiness.isEmpty {
                    ForEach(health.readiness) { signal in
                        Label {
                            Text(signal.description)
                        } icon: {
                            Image(systemName: icon(signal.status))
                                .foregroundStyle(color(signal.status))
                        }
                        .accessibilityValue(statusText(signal.status))
                    }
                    if health.suggestsEasierSession {
                        Text("Your body may still be recovering. Consider going a little lighter today.")
                            .font(.footnote)
                    }
                }

                HStack {
                    metric("Steps today", health.todaySteps.map { Int($0).formatted() })
                    Divider()
                    metric("Active energy", health.todayActiveEnergy.map { "\(Int($0)) kcal" })
                    Divider()
                    metric("Steps, 7-day average", health.weeklyAverageSteps.map { Int($0).formatted() })
                }

                ForEach(health.recentWorkouts) { workout in
                    Label {
                        VStack(alignment: .leading) {
                            Text("\(workout.kind.displayName), \(workout.minutes) min")
                            Text(workout.start.formatted(.relative(presentation: .named)))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: workout.kind.systemImage)
                    }
                }
            } header: {
                Text("From Apple Health")
            } footer: {
                if health.readiness.isEmpty {
                    Text("Sleep and heart rate comparisons appear after about a week of data from an Apple Watch or sleep tracker.")
                }
            }
        }
    }

    private func metric(_ title: String, _ value: String?) -> some View {
        VStack(spacing: 2) {
            Text(value ?? "–")
                .font(.headline)
                .monospacedDigit()
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func icon(_ status: ReadinessSignal.Status) -> String {
        switch status {
        case .better: "arrow.up.circle.fill"
        case .usual: "equal.circle.fill"
        case .worse: "arrow.down.circle.fill"
        }
    }

    private func color(_ status: ReadinessSignal.Status) -> Color {
        switch status {
        case .better: .green
        case .usual: .secondary
        case .worse: .orange
        }
    }

    private func statusText(_ status: ReadinessSignal.Status) -> String {
        switch status {
        case .better: "Better than usual"
        case .usual: "About usual"
        case .worse: "Less recovered than usual"
        }
    }
}
