import SinewKit
import SwiftUI

struct WatchRootView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(PhoneLink.self) private var phone

    var body: some View {
        NavigationStack {
            switch workout.phase {
            // A workout that's under way carries on even if the phone signs out.
            case .idle where !phone.isSignedIn:
                SignInOnPhoneView()
            case .idle where phone.session != nil:
                PhoneSessionView(showsTrackButton: true)
            case .idle, .starting:
                WatchHomeView()
            case .running, .paused, .ending:
                WorkoutPagesView()
            case .finished(let summary):
                WorkoutSummaryView(summary: summary)
            case .failed(let message):
                WorkoutFailedView(message: message)
            }
        }
    }
}

/// Shown until the user signs in on their iPhone.
struct SignInOnPhoneView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "iphone")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Sign in on your iPhone")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Open Sinew on your iPhone and sign in with Apple to use it here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top)
        }
    }
}

/// Today's steps and heart rate, and the button to start a workout.
struct WatchHomeView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(WatchToday.self) private var today
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Button {
                    Task { await workout.start() }
                } label: {
                    Label("Start strength workout", systemImage: "dumbbell.fill")
                }
                .disabled(workout.phase == .starting)
            }
            Section("Today") {
                LabeledContent {
                    Text(today.steps.map { "\(Int($0))" } ?? "—")
                } label: {
                    Label("Steps", systemImage: "figure.walk")
                }
                LabeledContent {
                    Text(today.heartRate.map { "\(Int($0.rounded())) bpm" } ?? "—")
                } label: {
                    Label("Heart rate", systemImage: "heart.fill")
                }
                if let date = today.heartRateDate {
                    Text(date, style: .relative)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Sinew")
        .task { await today.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await today.refresh() } }
        }
    }
}

/// Swipe between live numbers, the rest timer and the controls. When a session is running on
/// the iPhone, its sets and rest come first.
struct WorkoutPagesView: View {
    @Environment(PhoneLink.self) private var phone
    @State private var page = 1

    var body: some View {
        TabView(selection: $page) {
            WorkoutControlsView().tag(0)
            if phone.session != nil {
                PhoneSessionView(showsTrackButton: false).tag(1)
                LiveMetricsView().tag(2)
            } else {
                LiveMetricsView().tag(1)
                RestTimerView().tag(2)
            }
        }
        .tabViewStyle(.verticalPage)
    }
}

/// The session running on the iPhone: the exercise, how many of its sets are done, the reps
/// and weight for the next set, and the countdown to it.
struct PhoneSessionView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WorkoutManager.self) private var workout
    /// Offers to track the session as a workout, for heart rate and the Activity rings.
    let showsTrackButton: Bool

    var body: some View {
        if let session = phone.session {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.exerciseName)
                            .font(.headline)
                            .lineLimit(2)
                        Text("\(session.setsCompleted) of \(session.setsTotal) sets done")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        if let remaining = session.restRemaining(at: context.date), remaining > 0 {
                            restRing(session, remaining: remaining, at: context.date)
                        } else if let next = session.next {
                            Text(next.text)
                                .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
                                .foregroundStyle(.green)
                                .padding(.vertical, 4)
                        }

                        if let last = session.last {
                            Label("Last: \(last.text)", systemImage: "checkmark.circle.fill")
                                .font(.footnote)
                        }
                        if session.restRemaining(at: context.date).map({ $0 > 0 }) == true, let next = session.next {
                            Label("Next: \(next.text)", systemImage: "arrow.forward.circle")
                                .font(.footnote)
                        }

                        if !session.choices.isEmpty {
                            NavigationLink {
                                ExerciseChoiceView()
                            } label: {
                                Label("Change exercise", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .padding(.top, 6)
                        }

                        if showsTrackButton {
                            Button {
                                Task { await workout.start() }
                            } label: {
                                Label("Track workout", systemImage: "heart.fill")
                            }
                            .disabled(workout.phase == .starting)
                            .padding(.top, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .navigationTitle("Session")
            .alert("Not changed", isPresented: commandFailed) {
                Button("OK") {}
            } message: {
                Text(phone.commandError ?? "")
            }
        }
    }

    private var commandFailed: Binding<Bool> {
        Binding { phone.commandError != nil } set: { if !$0 { phone.commandError = nil } }
    }

    private func restRing(_ session: WatchSessionSnapshot, remaining: TimeInterval, at now: Date) -> some View {
        ZStack {
            Circle()
                .stroke(.green.opacity(0.25), lineWidth: 6)
            Circle()
                .trim(from: 0, to: 1 - (session.restProgress(at: now) ?? 0))
                .stroke(.green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("Rest")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(WorkoutFormat.countdown(remaining))
                    .font(.system(.title2, design: .rounded).monospacedDigit().weight(.semibold))
            }
        }
        .frame(width: 84, height: 84)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Rest, \(WorkoutFormat.countdown(remaining)) left")
    }
}

/// The session's other exercises, to do one next when the current machine is taken. The
/// iPhone makes the change, as with "Do this next" there, and the watch follows it.
struct ExerciseChoiceView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(phone.session?.choices ?? []) { choice in
            Button {
                if phone.doNext(choice.id) { dismiss() }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(choice.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Do next")
    }
}

struct LiveMetricsView: View {
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(WorkoutFormat.elapsed(workout.elapsed(at: context.date)))
                    .font(.system(.title, design: .rounded).monospacedDigit())
                    .foregroundStyle(.yellow)
                Label(
                    workout.heartRate.map { "\(Int($0.rounded())) bpm" } ?? "— bpm",
                    systemImage: "heart.fill"
                )
                .foregroundStyle(.red)
                Label("\(Int(workout.activeEnergyKcal.rounded())) kcal", systemImage: "flame.fill")
                    .foregroundStyle(.orange)
                if let remaining = workout.rest.remaining(at: context.date) {
                    Label("Rest \(WorkoutFormat.countdown(remaining))", systemImage: "timer")
                        .foregroundStyle(.green)
                }
                if workout.phase == .paused {
                    Text("Paused").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .font(.system(.title3, design: .rounded).monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Strength")
    }
}

struct RestTimerView: View {
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        @Bindable var workout = workout
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let remaining = workout.rest.remaining(at: context.date) {
                VStack {
                    ZStack {
                        Circle().stroke(.green.opacity(0.25), lineWidth: 8)
                        Circle()
                            .trim(from: 0, to: 1 - (workout.rest.progress(at: context.date) ?? 0))
                            .stroke(.green, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(WorkoutFormat.countdown(remaining))
                            .font(.system(.title2, design: .rounded).monospacedDigit())
                    }
                    .padding(4)
                    HStack {
                        Button("−15") { workout.extendRest(by: -15) }
                        Button("+15") { workout.extendRest(by: 15) }
                        Button {
                            workout.stopRest()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Skip rest")
                    }
                }
            } else {
                VStack {
                    Picker("Rest", selection: $workout.restDuration) {
                        ForEach(RestTimer.presets, id: \.self) { seconds in
                            Text(WorkoutFormat.elapsed(seconds)).tag(seconds)
                        }
                    }
                    Button {
                        workout.startRest(at: context.date)
                    } label: {
                        Label("Start rest", systemImage: "timer")
                    }
                    .tint(.green)
                }
            }
        }
        .navigationTitle("Rest")
    }
}

struct WorkoutControlsView: View {
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        VStack(spacing: 12) {
            if workout.phase == .paused {
                Button {
                    workout.resume()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .tint(.green)
            } else {
                Button {
                    workout.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .tint(.yellow)
                .disabled(workout.phase != .running)
            }
            Button(role: .destructive) {
                workout.end()
            } label: {
                Label("End", systemImage: "xmark")
            }
            .disabled(workout.phase == .ending)
        }
    }
}

struct WorkoutSummaryView: View {
    @Environment(WorkoutManager.self) private var workout
    let summary: WorkoutSummary

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(summary.lines, id: \.self) { Text($0) }
                Text("Saved to Apple Health.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Done") { workout.reset() }
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Workout done")
    }
}

struct WorkoutFailedView: View {
    @Environment(WorkoutManager.self) private var workout
    let message: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                Button("OK") { workout.reset() }
            }
        }
        .navigationTitle("Workout")
    }
}

#Preview("Phone session, resting") {
    NavigationStack {
        PhoneSessionView(showsTrackButton: true)
    }
    .environment(PhoneLink.preview(session: WatchSessionSnapshot(
        exerciseName: "Goblet squat", setsCompleted: 1, setsTotal: 3,
        next: .init(reps: 10, weight: "24 kg"), last: .init(reps: 10, weight: "24 kg"),
        restEndsAt: Date().addingTimeInterval(72), restDuration: 90
    )))
    .environment(WorkoutManager())
}

#Preview("Phone session, ready") {
    NavigationStack {
        PhoneSessionView(showsTrackButton: true)
    }
    .environment(PhoneLink.preview(session: WatchSessionSnapshot(
        exerciseName: "Barbell back squat", setsCompleted: 2, setsTotal: 4,
        next: .init(reps: 8, weight: "60 kg"), last: .init(reps: 8, weight: "60 kg"),
        restEndsAt: nil, restDuration: 120, choices: previewChoices
    )))
    .environment(WorkoutManager())
}

#Preview("Choose next exercise") {
    NavigationStack {
        ExerciseChoiceView()
    }
    .environment(PhoneLink.preview(session: WatchSessionSnapshot(
        exerciseName: "Barbell back squat", setsCompleted: 2, setsTotal: 4,
        next: .init(reps: 8, weight: "60 kg"), last: .init(reps: 8, weight: "60 kg"),
        restEndsAt: nil, restDuration: 120, choices: previewChoices
    )))
}

#if DEBUG
private let previewChoices: [WatchSessionSnapshot.Choice] = [
    .init(id: UUID(), name: "Lat pulldown", setsLeft: 3, next: .init(reps: 10, weight: "45 kg")),
    .init(id: UUID(), name: "Dumbbell bench press", setsLeft: 3, next: .init(reps: 10, weight: "20 kg")),
    .init(id: UUID(), name: "Seated cable row", setsLeft: 2, next: .init(reps: 12, weight: "35 kg")),
]
#endif

#Preview("Not signed in") {
    NavigationStack {
        SignInOnPhoneView()
    }
}
