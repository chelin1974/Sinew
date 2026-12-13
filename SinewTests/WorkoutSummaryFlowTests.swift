import Foundation
import Testing
@testable import Sinew
import SinewKit

/// Records advice requests and answers with `result`.
private actor FakeAdviceService: WorkoutAdviceService {
    private(set) var requests: [WorkoutAdviceRequest] = []
    let result: Result<WorkoutAdvice, any Error>

    init(_ result: Result<WorkoutAdvice, any Error>) {
        self.result = result
    }

    func advise(_ request: WorkoutAdviceRequest) async throws -> WorkoutAdvice {
        requests.append(request)
        return try result.get()
    }
}

/// Keeps notifications to itself instead of showing them.
private final class QuietNotifications: NotificationScheduling, @unchecked Sendable {
    func requestAuthorization() async -> Bool { true }
    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool { true }
    func cancel(identifier: String) {}
}

private let advice = WorkoutAdvice(
    headline: "A steady ride.",
    nextSession: .init(intensity: .asPlanned, note: "Keep to your plan."),
    recovery: ["Drink some water."],
    stretches: [.init(name: "Standing calf stretch", target: "Calves", seconds: 30, note: "Lean into a wall.")],
    nutrition: ["Have some protein in the next couple of hours."]
)

@Suite("Workout summary on the iPhone")
@MainActor
struct WorkoutSummaryFlowTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func model(advice service: (any WorkoutAdviceService)? = nil) throws -> AppModel {
        let library = try ExerciseLibrary.bundled()
        let items = try #require(library.preset("commercial-gym")).equipment
        let gym = Gym(name: "Main gym", equipment: Dictionary(uniqueKeysWithValues: items.map { ($0, .available) }))
        let model = AppModel.preview(gyms: [gym], notifications: QuietNotifications(), adviceService: service)
        model.selectGym(gym.id)
        model.setAgeAndExperience(age: 40, experience: .intermediate)
        return model
    }

    /// Heart rate and calories every 5 seconds, as the watch sends them.
    private func watchReports(to model: AppModel, from: TimeInterval, to: TimeInterval, bpm: Double) {
        for second in stride(from: from, through: to, by: 5) {
            let report = WatchWorkoutReport(
                workoutStartedAt: start, activeEnergyKcal: second / 6, heartRate: bpm, reportedAt: start + second
            )
            model.receiveWatchReport(report, now: start + second)
        }
    }

    private func startStrength(_ model: AppModel) async throws {
        guard case .success(.training(let exercises)) = model.todaysPlan() else {
            Issue.record("Expected a training plan")
            return
        }
        await model.startSession(exercises)
        // Warm-ups aren't kept: complete them, then a working set.
        while model.sessions.active?.currentSet?.set.isWarmUp == true {
            await model.completeCurrentSet()
        }
        await model.completeCurrentSet()
    }

    @Test func cardioOnItsOwnIsSummedUpWithTheWatchsNumbersAndAdvice() async throws {
        let service = FakeAdviceService(.success(advice))
        let model = try model(advice: service)
        let plan = model.cardioPlan(machine: .bike, goal: .steady, minutes: 15, isFinisher: false)
        await model.startCardio(plan, isFinisher: false, now: start)
        watchReports(to: model, from: 5, to: 600, bpm: 140)
        model.finishCardio(effort: .right, now: start + 600)

        let summary = try #require(model.takeFinishedSummary())
        #expect(model.finishedSummaryID == nil)
        #expect(summary.cardio?.machine == .bike)
        #expect(summary.strength == nil)
        #expect(summary.activeEnergyKcal == 100)
        #expect(summary.heartRate?.averageBPM == 140)
        // Age 40: a maximum of 180, so 140 bpm is zone 3.
        #expect(summary.heartRate?.secondsInZones[2] ?? 0 > 0)
        #expect(model.summaries.latest(on: CalendarDay(start, calendar: model.calendar))?.id == summary.id)

        await model.loadAdvice(for: summary.id)
        #expect(model.summaries.summary(summary.id)?.advice == advice)
        let request = try #require(await service.requests.first)
        #expect(request.cardio?.felt == .right)
        #expect(request.experience == .intermediate)
        #expect(request.sessionsLast7Days == 1)
        #expect(request.heartRate?.averageBPM == 140)
    }

    @Test func aFinisherJoinsTheStrengthSessionsSummary() async throws {
        let model = try model()
        try await startStrength(model)
        let plan = model.cardioPlan(machine: .rower, goal: .steady, minutes: 10, isFinisher: true)
        await model.startCardio(plan, isFinisher: true)
        // Nothing to show yet: the workout goes on.
        #expect(model.finishedSummaryID == nil)
        #expect(model.summaries.pendingStrength != nil)

        model.finishCardio(effort: .hard)
        let summary = try #require(model.takeFinishedSummary())
        #expect(summary.strength?.sessionID == model.sessions.history.sessions.last?.id)
        #expect(summary.cardio?.isFinisher == true)
        #expect(model.summaries.pendingStrength == nil)
        #expect(model.summaries.summaries.count == 1)
    }

    @Test func droppingAFinisherSumsUpTheStrengthOnItsOwn() async throws {
        let model = try model()
        try await startStrength(model)
        let plan = model.cardioPlan(machine: .bike, goal: .steady, minutes: 10, isFinisher: true)
        await model.startCardio(plan, isFinisher: true)
        model.discardCardio()

        let summary = try #require(model.takeFinishedSummary())
        #expect(summary.strength != nil)
        #expect(summary.cardio == nil)
    }

    @Test func strengthOnItsOwnIsSummedUpWhenItEnds() async throws {
        let model = try model()
        try await startStrength(model)
        model.finishSession()
        let summary = try #require(model.takeFinishedSummary())
        #expect(summary.strength?.workingSets == 1)
    }

    @Test func readingsOutsideAWorkoutArentKept() throws {
        let model = try model()
        model.receiveWatchReport(WatchWorkoutReport(workoutStartedAt: start, activeEnergyKcal: 10, heartRate: 90, reportedAt: start))
        #expect(model.watchWorkout != nil)
        #expect(model.summaries.vitals.samples.isEmpty)
    }

    @Test func saysWhyAdviceCouldntLoad() async throws {
        let model = try model(advice: FakeAdviceService(.failure(WorkoutAdviceServiceError.server(status: 502, code: "advice_unavailable"))))
        let plan = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 15, isFinisher: false)
        await model.startCardio(plan, isFinisher: false, now: start)
        model.finishCardio(effort: nil, now: start + 600)
        let summary = try #require(model.takeFinishedSummary())

        await model.loadAdvice(for: summary.id)
        #expect(model.summaries.summary(summary.id)?.advice == nil)
        #expect(model.adviceErrors[summary.id] == "The advice couldn't be written just now. Try again shortly.")
        #expect(!model.adviceLoading.contains(summary.id))
    }

    @Test func withoutAServerThereIsNoAdvice() async throws {
        let model = try model()
        let plan = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 15, isFinisher: false)
        await model.startCardio(plan, isFinisher: false, now: start)
        model.finishCardio(effort: nil, now: start + 600)
        let summary = try #require(model.takeFinishedSummary())
        await model.loadAdvice(for: summary.id)
        #expect(model.summaries.summary(summary.id)?.advice == nil)
        #expect(model.adviceErrors.isEmpty)
    }

    @Test func summariesAreKeptOnTheDevice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("summaries-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = SummaryStore(directory: directory)
        let summary = WorkoutSummary(day: CalendarDay(start), finishedAt: start, activeEnergyKcal: 200)
        store.add(summary, now: start)
        store.update(summary.id) { $0.advice = advice }
        store.setPendingStrength(.init(sessionID: UUID(), finishedAt: start))

        let reloaded = SummaryStore(directory: directory)
        #expect(reloaded.summary(summary.id)?.advice == advice)
        #expect(reloaded.pendingStrength != nil)
    }
}
