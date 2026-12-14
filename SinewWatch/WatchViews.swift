import HealthKit
import SinewKit
import SwiftUI

struct WatchRootView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(PhoneLink.self) private var phone

    var body: some View {
        Group {
            if showsPhoneSession {
                SessionFlowView()
            } else {
                NavigationStack {
                    switch workout.phase {
                    // A workout that's under way carries on even if the phone signs out.
                    case .idle where !phone.isSignedIn:
                        SignInOnPhoneView()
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
        // Everything is finished on the phone: the workout tracking it ends too. A finisher
        // starts before the strength session ends, so the workout carries on into it.
        .onChange(of: phone.session == nil && phone.cardio == nil) { _, ended in
            if ended && workout.isActive { workout.endFromPhone() }
        }
        // Cardio started: tracked as a walk, run, ride or row from here.
        .onChange(of: phone.cardio?.id, initial: true) { _, id in
            guard id != nil, let cardio = phone.cardio else { return }
            let activityType = cardio.plan.activity.workoutType
            if workout.phase == .idle {
                Task { await workout.start(activityType: activityType) }
            } else {
                workout.beginActivity(activityType)
            }
        }
    }

    /// A session is running on the phone, and the workout's summary or error isn't showing.
    private var showsPhoneSession: Bool {
        guard phone.session != nil || phone.cardio != nil else { return false }
        switch workout.phase {
        case .finished, .failed: return false
        default: return true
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

/// Swipe between live numbers, the rest timer and the controls.
struct WorkoutPagesView: View {
    @State private var page = 1

    var body: some View {
        TabView(selection: $page) {
            WorkoutControlsView().tag(0)
            LiveMetricsView().tag(1)
            RestTimerView().tag(2)
        }
        .tabViewStyle(.verticalPage)
    }
}

struct LiveMetricsView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(PhoneLink.self) private var phone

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
                if let heartRate = workout.heartRate, let zones = phone.zones {
                    HeartRateZoneLabel(zones: zones, heartRate: heartRate)
                }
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
                if workout.endedFromPhone {
                    Label("See details on iPhone", systemImage: "iphone")
                        .font(.footnote)
                        .foregroundStyle(.tint)
                    Text("Records, heart-rate zones and your coach's advice on rest, stretches and food.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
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

#Preview("Not signed in") {
    NavigationStack {
        SignInOnPhoneView()
    }
}
