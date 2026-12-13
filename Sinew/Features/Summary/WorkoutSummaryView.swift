import SwiftUI
import SinewKit

/// The summary of a finished workout: the numbers straight away, then the coach's advice on rest,
/// stretches and food when it arrives.
struct WorkoutSummaryView: View {
    let summaryID: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let summary = model.summaries.summary(summaryID) {
                    List {
                        WorkoutNumbersSection(summary: summary)
                        if let heartRate = summary.heartRate {
                            HeartRateSection(heartRate: heartRate, hasZones: model.profileStore.profile.age != nil)
                        }
                        HighlightsSection(summary: summary)
                        AdviceSections(summary: summary)
                        if let strength = summary.strength {
                            ExercisesSection(strength: strength)
                        }
                    }
                } else {
                    ContentUnavailableView("Workout not found", systemImage: "questionmark.circle")
                }
            }
            .navigationTitle("Workout done")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await model.loadAdvice(for: summaryID) }
    }
}

// MARK: - Numbers

private struct WorkoutNumbersSection: View {
    let summary: WorkoutSummary

    private var units: BodyUnits { .current }

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 16) {
                StatTile(title: "Time", value: SummaryText.duration(summary.duration), systemImage: "clock")
                if let kcal = summary.activeEnergyKcal {
                    StatTile(title: "Active calories", value: "\(Int(kcal.rounded())) kcal", systemImage: "flame")
                }
                if let strength = summary.strength, strength.totalVolumeKg > 0 {
                    StatTile(title: "Lifted", value: SummaryText.volume(strength.totalVolumeKg, units: units), systemImage: "scalemass")
                }
                if let strength = summary.strength {
                    StatTile(title: "Working sets", value: "\(strength.workingSets)", systemImage: "list.number")
                }
                if let heartRate = summary.heartRate {
                    StatTile(title: "Average heart rate", value: "\(heartRate.averageBPM) bpm", systemImage: "heart")
                    StatTile(title: "Peak heart rate", value: "\(heartRate.peakBPM) bpm", systemImage: "heart.fill")
                }
            }
            .padding(.vertical, 4)
            if let cardio = summary.cardio {
                LabeledContent {
                    Text(SummaryText.cardio(cardio))
                } label: {
                    Label(cardio.isFinisher ? "Cardio finisher" : cardio.machine.displayName, systemImage: cardio.machine.systemImage)
                }
            }
        } header: {
            Text(summary.finishedAt, format: .dateTime.weekday(.wide).day().month().hour().minute())
        } footer: {
            if summary.activeEnergyKcal == nil && summary.heartRate == nil {
                Text("Wear your Apple Watch with Sinew open on it to see calories and heart rate here.")
            }
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct HeartRateSection: View {
    let heartRate: HeartRateStats
    let hasZones: Bool

    private static let colors: [Color] = [.gray, .blue, .green, .orange, .red]

    var body: some View {
        if hasZones, heartRate.secondsInZones.reduce(0, +) > 0 {
            Section("Time in heart-rate zones") {
                let longest = max(heartRate.secondsInZones.max() ?? 0, 1)
                ForEach(Array(heartRate.secondsInZones.enumerated()), id: \.offset) { index, seconds in
                    HStack {
                        Text("Zone \(index + 1)")
                            .frame(width: 64, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(Self.colors[index % Self.colors.count].gradient)
                                .frame(width: max(4, proxy.size.width * seconds / longest))
                        }
                        .frame(height: 10)
                        Text(SummaryText.minutes(seconds))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Zone \(index + 1): \(SummaryText.minutes(seconds))")
                }
            }
        }
    }
}

private struct HighlightsSection: View {
    let summary: WorkoutSummary

    private var units: BodyUnits { .current }

    var body: some View {
        if !summary.records.isEmpty || !summary.harderThanPlanned.isEmpty || !summary.easierThanPlanned.isEmpty {
            Section("Highlights") {
                ForEach(summary.records) { line in
                    Label {
                        VStack(alignment: .leading) {
                            Text("New best: \(line.name)")
                            if let estimate = line.estimatedOneRepMaxKg {
                                Text("Estimated one-rep max \(units.weightText(estimate))")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    }
                }
                if !summary.harderThanPlanned.isEmpty {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Harder than planned")
                            Text(summary.harderThanPlanned.map(\.name).formatted(.list(type: .and)))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.up.circle.fill").foregroundStyle(.orange)
                    }
                }
                if !summary.easierThanPlanned.isEmpty {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Easier than planned")
                            Text(summary.easierThanPlanned.map(\.name).formatted(.list(type: .and)))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
                    }
                }
            }
        }
    }
}

private struct ExercisesSection: View {
    let strength: WorkoutSummary.Strength

    private var units: BodyUnits { .current }

    var body: some View {
        Section("Exercises") {
            ForEach(strength.exercises) { line in
                LabeledContent {
                    Text(SummaryText.exercise(line, units: units))
                        .monospacedDigit()
                } label: {
                    Text(line.name)
                    if line.isRecord {
                        Text("New best").foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}

// MARK: - Advice

private struct AdviceSections: View {
    let summary: WorkoutSummary

    @Environment(AppModel.self) private var model

    var body: some View {
        if let advice = summary.advice {
            Section {
                Text(advice.headline)
                    .font(.headline)
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SummaryText.nextSession(advice.nextSession.intensity))
                        if !advice.nextSession.note.isEmpty {
                            Text(advice.nextSession.note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: SummaryText.nextSessionImage(advice.nextSession.intensity))
                }
            } header: {
                Text("From your coach")
            }

            if !advice.recovery.isEmpty {
                Section("Rest and recovery") {
                    ForEach(advice.recovery, id: \.self) { tip in
                        Label(tip, systemImage: "bed.double")
                    }
                }
            }

            if !advice.stretches.isEmpty {
                Section("Stretches") {
                    ForEach(advice.stretches, id: \.self) { stretch in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(stretch.name).font(.body.weight(.semibold))
                                Spacer()
                                Text("\(stretch.seconds) s")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Text(stretch.target)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(stretch.note)
                                .font(.footnote)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            if !advice.nutrition.isEmpty {
                Section("Food and drink") {
                    ForEach(advice.nutrition, id: \.self) { tip in
                        Label(tip, systemImage: "fork.knife")
                    }
                }
            }
        } else if model.adviceLoading.contains(summary.id) {
            Section("From your coach") {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Your coach is looking at this workout…")
                        .foregroundStyle(.secondary)
                }
            }
        } else if let error = model.adviceErrors[summary.id] {
            Section("From your coach") {
                Text(error).foregroundStyle(.secondary)
                Button("Try again") {
                    Task { await model.loadAdvice(for: summary.id) }
                }
            }
        } else if model.adviceService == nil {
            Section("From your coach") {
                Text("Connect a coach server in Profile to get advice on rest, stretches and food after each workout.")
                    .foregroundStyle(.secondary)
            }
        } else if model.profileStore.profile.experience == nil {
            Section("From your coach") {
                Text("Tell Sinew about your training experience to get advice after each workout.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Text

enum SummaryText {
    /// "52 min", or "1 h 5 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    /// "12 min", or "<1 min" for a few seconds.
    static func minutes(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "0 min" }
        let minutes = Int((seconds / 60).rounded())
        return minutes == 0 ? "<1 min" : "\(minutes) min"
    }

    /// "8,420 kg".
    static func volume(_ kg: Double, units: BodyUnits) -> String {
        "\(Int(units.displayWeight(kg).rounded()).formatted()) \(units.weightUnit)"
    }

    /// "3 × 8 · top 100 kg", or "3 sets · 36 reps" for bodyweight work.
    static func exercise(_ line: WorkoutSummary.ExerciseLine, units: BodyUnits) -> String {
        let sets = line.sets == 1 ? "1 set" : "\(line.sets) sets"
        let reps = "\(line.reps) reps"
        guard let top = line.topLoadKg else { return "\(sets) · \(reps)" }
        return "\(sets) · \(reps) · top \(units.weightText(top))"
    }

    /// "Bike, steady · 10 min · felt right".
    static func cardio(_ record: CardioRecord) -> String {
        var parts = ["\(record.goal.displayName) · \(duration(record.duration))"]
        if let distance = record.distanceKm { parts.append(distance.formatted(.number.precision(.fractionLength(0...2))) + " km") }
        if let effort = record.effort { parts.append("felt \(effort.displayName.lowercased())") }
        return parts.joined(separator: " · ")
    }

    static func nextSession(_ intensity: SessionAdjustment.Intensity) -> String {
        switch intensity {
        case .asPlanned: "Next session: as planned"
        case .lighter: "Next session: go lighter"
        case .rest: "Next: take a rest day"
        }
    }

    static func nextSessionImage(_ intensity: SessionAdjustment.Intensity) -> String {
        switch intensity {
        case .asPlanned: "calendar.badge.checkmark"
        case .lighter: "tortoise"
        case .rest: "bed.double"
        }
    }
}

#Preview {
    let model = AppModel.preview()
    let summary = WorkoutSummary(
        day: CalendarDay(Date()),
        finishedAt: Date(),
        strength: .init(sessionID: UUID(), duration: 52 * 60, totalVolumeKg: 8420, exercises: [
            .init(exerciseID: ExerciseID(rawValue: "back-squat"), name: "Back squat", pattern: .squat, sets: 4, reps: 24,
                  topLoadKg: 100, volumeKg: 2400, effort: .harder, isRecord: false),
            .init(exerciseID: ExerciseID(rawValue: "romanian-deadlift"), name: "Romanian deadlift", pattern: .hinge, sets: 3,
                  reps: 30, topLoadKg: 80, volumeKg: 2400, effort: .asPlanned, isRecord: true, estimatedOneRepMaxKg: 105),
        ]),
        activeEnergyKcal: 486,
        heartRate: HeartRateStats(averageBPM: 118, peakBPM: 164, secondsInZones: [840, 1440, 1020, 360, 60]),
        advice: WorkoutAdvice(
            headline: "A strong lower-body day, with a new best on the Romanian deadlift.",
            nextSession: .init(intensity: .asPlanned, note: "With a rest day before Monday you should be ready to go as planned."),
            recovery: ["Aim for a full night's sleep tonight."],
            stretches: [.init(name: "Kneeling hip flexor stretch", target: "Hip flexors", seconds: 40,
                              note: "Kneel on one knee and shift forward until you feel the front of the hip.")],
            nutrition: ["Have a meal with 30 to 40 g of protein in the next couple of hours."]
        )
    )
    model.summaries.add(summary)
    return WorkoutSummaryView(summaryID: summary.id)
        .environment(model)
}

/// Today's finished workout on the Today tab. Tapping it opens the summary.
struct WorkoutSummaryRow: View {
    let summary: WorkoutSummary
    let open: () -> Void

    @Environment(AppModel.self) private var model

    private var numbers: String {
        var parts = [SummaryText.duration(summary.duration)]
        if let kcal = summary.activeEnergyKcal { parts.append("\(Int(kcal.rounded())) kcal") }
        if let volume = summary.strength?.totalVolumeKg, volume > 0 { parts.append(SummaryText.volume(volume, units: .current)) }
        if let heartRate = summary.heartRate { parts.append("\(heartRate.averageBPM) bpm") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Workout done", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                Text(numbers)
                    .font(.subheadline)
                    .monospacedDigit()
                if !summary.records.isEmpty {
                    Label(summary.records.count == 1 ? "1 new best" : "\(summary.records.count) new bests", systemImage: "trophy.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if let advice = summary.advice {
                    Text(advice.headline)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if model.adviceLoading.contains(summary.id) {
                    Text("Your coach is looking at this workout…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("See recovery, stretches and food")
                    .font(.footnote)
                    .foregroundStyle(.tint)
            }
            .foregroundStyle(.primary)
        }
    }
}
