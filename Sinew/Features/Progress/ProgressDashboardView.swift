import SinewKit
import SwiftUI

/// Strength trends, weekly volume, consistency and photo check-ins.
/// Named `ProgressDashboardView` to avoid clashing with SwiftUI's `ProgressView`.
struct ProgressDashboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var isCheckingIn = false
    @State private var notificationsRefused = false

    private var vault: PhotoVault { model.photoVault }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    dueStatus
                    Button {
                        isCheckingIn = true
                    } label: {
                        Label("Take check-in photos", systemImage: "camera")
                    }
                    if CheckInComparison.defaultPair(vault.checkIns) != nil {
                        NavigationLink {
                            CompareView()
                        } label: {
                            Label("Compare", systemImage: "rectangle.split.2x1")
                        }
                    }
                } header: {
                    Text("Photo check-ins")
                } footer: {
                    Text("Photos stay on this phone. They're encrypted, left out of backups and never added to your photo library.")
                }

                if !vault.checkIns.isEmpty {
                    Section("History") {
                        ForEach(vault.checkIns) { checkIn in
                            NavigationLink {
                                CheckInDetailView(checkInID: checkIn.id)
                            } label: {
                                CheckInRow(checkIn: checkIn)
                            }
                        }
                    }
                }

                Section {
                    Stepper(value: intervalBinding, in: CheckInSchedule.intervalRange) {
                        Text("Every \(vault.schedule.intervalWeeks) weeks")
                    }
                    Toggle("Remind me when it's due", isOn: remindersBinding)
                } header: {
                    Text("Schedule")
                } footer: {
                    Text("The reminder doesn't mention photos, in case others can see your lock screen.")
                }

                Section("Training") {
                    Text("Log a few sessions and your strength and volume trends will show up here.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Progress")
            .fullScreenCover(isPresented: $isCheckingIn) {
                CheckInFlowView()
            }
            .alert("Notifications are off", isPresented: $notificationsRefused) {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text("To get check-in reminders, allow notifications for Sinew in Settings.")
            }
        }
    }

    @ViewBuilder
    private var dueStatus: some View {
        let last = vault.latest?.takenAt
        if let days = vault.schedule.daysUntilDue(after: last, now: Date()) {
            switch days {
            case ..<0:
                Label("Your check-in was due \(dayCount(-days)) ago", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            case 0:
                Label("Your check-in is due today", systemImage: "camera.badge.clock")
                    .foregroundStyle(Color.accentColor)
            default:
                Label("Next check-in in \(dayCount(days))", systemImage: "calendar")
                    .foregroundStyle(.secondary)
            }
        } else {
            Label("Take your first check-in to start tracking", systemImage: "camera.viewfinder")
                .foregroundStyle(.secondary)
        }
    }

    private func dayCount(_ days: Int) -> String {
        days == 1 ? "1 day" : "\(days) days"
    }

    private var intervalBinding: Binding<Int> {
        Binding(
            get: { vault.schedule.intervalWeeks },
            set: { weeks in Task { await model.setCheckInInterval(weeks: weeks) } }
        )
    }

    private var remindersBinding: Binding<Bool> {
        Binding(
            get: { vault.schedule.remindersEnabled },
            set: { enabled in
                Task {
                    if !(await model.setCheckInRemindersEnabled(enabled)) {
                        notificationsRefused = true
                    }
                }
            }
        )
    }
}

/// A check-in in the history list.
private struct CheckInRow: View {
    @Environment(AppModel.self) private var model
    let checkIn: PhotoCheckIn

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let pose = checkIn.poses.first, let image = model.photoVault.thumbnail(checkIn.id, pose) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 48, height: 64)
            .clipShape(.rect(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(checkIn.takenAt.formatted(date: .abbreviated, time: .omitted))
                Text(MeasurementSummary.text(checkIn.measurements) ?? "\(checkIn.poses.count) photos")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

enum MeasurementSummary {
    /// For example "82.5 kg · 90 cm waist", or nil with no measurements.
    static func text(_ measurements: BodyMeasurements, units: BodyUnits = .current) -> String? {
        var parts: [String] = []
        if let weight = measurements.weightKg { parts.append(units.weightText(weight)) }
        if let waist = measurements.waistCm { parts.append("\(units.waistText(waist)) waist") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// For example "−2.5 kg · −3 cm waist", for values in both.
    static func change(from before: BodyMeasurements, to after: BodyMeasurements, units: BodyUnits = .current) -> String? {
        let change = after.change(since: before)
        var parts: [String] = []
        if let weight = change.weightKg { parts.append(units.weightChangeText(weight)) }
        if let waist = change.waistCm { parts.append("\(units.waistChangeText(waist)) waist") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

#Preview {
    ProgressDashboardView()
        .environment(AppModel.preview())
}
