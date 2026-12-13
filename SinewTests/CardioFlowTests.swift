import Foundation
import Testing
@testable import Sinew
import SinewKit

/// Keeps the notifications scheduled instead of showing them.
private final class QuietNotifications: NotificationScheduling, @unchecked Sendable {
    var scheduled: [String: String] = [:]
    func requestAuthorization() async -> Bool { true }
    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool {
        scheduled[identifier] = body
        return true
    }
    func cancel(identifier: String) { scheduled[identifier] = nil }
}

/// Counts watch launches instead of opening the watch app.
private final class CountingWatchLauncher: WatchAppLaunching, @unchecked Sendable {
    var launches = 0

    func launchWatchApp() async -> Bool {
        launches += 1
        return true
    }
}

@Suite("Cardio on the iPhone")
@MainActor
struct CardioFlowTests {
    private let watch = CountingWatchLauncher()
    private let notifications = QuietNotifications()

    private func model(sessions: SessionStore = SessionStore(directory: nil)) throws -> AppModel {
        let library = try ExerciseLibrary.bundled()
        let items = try #require(library.preset("commercial-gym")).equipment
        let gym = Gym(name: "Main gym", equipment: Dictionary(uniqueKeysWithValues: items.map { ($0, .available) }))
        let model = AppModel.preview(gyms: [gym], notifications: notifications, sessions: sessions, watchLauncher: watch)
        model.selectGym(gym.id)
        model.setAgeAndExperience(age: 40, experience: .intermediate)
        return model
    }

    @Test func offersTheGymsMachines() throws {
        let model = try model()
        #expect(model.cardioMachines().contains(.treadmill))
        let plan = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 30, isFinisher: false)
        // Intermediate: a steady run.
        #expect(plan.mainSettings == CardioSettings(speedKmh: 7.5, inclinePercent: 1))
        #expect(plan.duration == 1800)
    }

    @Test func cardioOnItsOwnOpensTheWatch() async throws {
        let model = try model()
        let plan = model.cardioPlan(machine: .bike, goal: .intervals, minutes: 20, isFinisher: false)
        await model.startCardio(plan, isFinisher: false)
        let cardio = try #require(model.sessions.activeCardio)
        #expect(!cardio.isFinisher)
        #expect(cardio.plan == plan)
        #expect(watch.launches == 1)
    }

    @Test func aFinisherSavesTheStrengthSessionFirst() async throws {
        let model = try model()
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
        #expect(watch.launches == 1)

        let plan = model.cardioPlan(machine: .rower, goal: .steady, minutes: 10, isFinisher: true)
        // A finisher only warms up for a minute.
        #expect(plan.segments.first?.duration == 60)
        await model.startCardio(plan, isFinisher: true)

        #expect(model.sessions.active == nil)
        #expect(model.sessions.history.sessions.count == 1)
        #expect(model.sessions.activeCardio?.isFinisher == true)
        // The watch is already open from the strength session.
        #expect(watch.launches == 1)
    }

    @Test func harderAndEasierChangeTheCurrentSegment() async throws {
        let model = try model()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let plan = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 30, isFinisher: false)
        await model.startCardio(plan, isFinisher: false, now: start)
        model.stepCardio(by: 1, now: start)
        #expect(model.sessions.activeCardio?.position(at: start)?.segment.settings.speedKmh == 5.3)
        model.stepCardio(by: -2, now: start)
        #expect(model.sessions.activeCardio?.position(at: start)?.segment.settings.speedKmh == 4.7)

        model.pauseCardio(now: start + 60)
        #expect(model.sessions.activeCardio?.isPaused == true)
        model.resumeCardio(now: start + 90)
        model.skipCardioSegment(now: start + 90)
        #expect(model.sessions.activeCardio?.position(at: start + 90)?.segment.kind == .steady)
    }

    @Test func finishingKeepsItAndSetsNextTime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cardio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = try model(sessions: SessionStore(directory: directory))
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let plan = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 30, isFinisher: false)
        await model.startCardio(plan, isFinisher: false, now: start)
        // Still there after the app is closed mid-session.
        #expect(SessionStore(directory: directory).activeCardio == model.sessions.activeCardio)

        model.finishCardio(effort: .easy, distanceKm: 2.5, now: start + 900)
        #expect(model.sessions.activeCardio == nil)
        #expect(model.sessions.trained(on: CalendarDay(start, calendar: model.calendar)))

        let reloaded = SessionStore(directory: directory)
        #expect(reloaded.activeCardio == nil)
        let record = try #require(reloaded.history.cardio.last)
        #expect(record.effort == .easy)
        #expect(record.distanceKm == 2.5)
        #expect(record.duration == 900)

        // Too easy last time: a step harder now.
        let next = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 30, isFinisher: false)
        #expect(next.mainSettings?.speedKmh == 7.8)
    }

    @Test func discardingKeepsNothing() async throws {
        let model = try model()
        let plan = model.cardioPlan(machine: .bike, goal: .steady, minutes: 15, isFinisher: false)
        await model.startCardio(plan, isFinisher: false)
        model.discardCardio()
        #expect(model.sessions.activeCardio == nil)
        #expect(model.sessions.history.cardio.isEmpty)
    }

    @Test func doneOnTheWatchHandsBackToThePhone() async throws {
        let model = try model()
        guard case .success(.training(let exercises)) = model.todaysPlan() else {
            Issue.record("Expected a training plan")
            return
        }
        await model.startSession(exercises)
        await model.apply(WatchSessionCommand(sequence: 1, action: .doneExercising))
        // The phone asks; nothing is finished yet.
        #expect(model.watchDoneExercising)
        #expect(model.sessions.active != nil)
        #expect(notifications.scheduled[AppModel.watchDoneNotificationID] == "Finish on your iPhone, or add a cardio finisher.")
        #expect(model.watchAcknowledged == 1)

        model.finishSession()
        #expect(!model.watchDoneExercising)
    }

    @Test func cardioFromTheWatch() async throws {
        let model = try model()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let plan = model.cardioPlan(machine: .bike, goal: .steady, minutes: 30, isFinisher: false)
        await model.startCardio(plan, isFinisher: false, now: start)
        let level = try #require(model.sessions.activeCardio?.position(at: start)?.segment.settings.level)

        await model.apply(WatchSessionCommand(sequence: 1, action: .cardioStep(steps: 1)), now: start)
        #expect(model.sessions.activeCardio?.position(at: start)?.segment.settings.level == level + 1)
        await model.apply(WatchSessionCommand(sequence: 2, action: .cardioPause), now: start + 30)
        #expect(model.sessions.activeCardio?.isPaused == true)
        await model.apply(WatchSessionCommand(sequence: 3, action: .cardioResume), now: start + 60)
        await model.apply(WatchSessionCommand(sequence: 4, action: .cardioSkip), now: start + 60)
        #expect(model.sessions.activeCardio?.position(at: start + 60)?.segment.kind == .steady)
        // A repeated command is applied once.
        await model.apply(WatchSessionCommand(sequence: 4, action: .cardioSkip), now: start + 60)
        #expect(model.sessions.activeCardio?.position(at: start + 60)?.segment.kind == .steady)

        await model.apply(WatchSessionCommand(sequence: 5, action: .doneExercising), now: start + 90)
        #expect(model.watchDoneExercising)
        #expect(notifications.scheduled[AppModel.watchDoneNotificationID] == "Finish on your iPhone and say how it felt.")
        model.finishCardio(effort: .right, now: start + 90)
        #expect(!model.watchDoneExercising)
    }

    @Test func theWatchSeesTheFinisherBeforeStrengthEnds() async throws {
        let model = try model()
        guard case .success(.training(let exercises)) = model.todaysPlan() else {
            Issue.record("Expected a training plan")
            return
        }
        await model.startSession(exercises)
        await model.completeCurrentSet()
        // What the watch is sent, at each change.
        var sent: [(strength: Bool, cardio: Bool)] = []
        model.sessions.onChange = { sent.append((model.sessions.active != nil, model.sessions.activeCardio != nil)) }
        let plan = model.cardioPlan(machine: .treadmill, goal: .steady, minutes: 10, isFinisher: true)
        await model.startCardio(plan, isFinisher: true)
        #expect(!sent.isEmpty)
        #expect(sent.allSatisfy { $0.strength || $0.cardio })
        #expect(sent.last?.strength == false)
        #expect(sent.last?.cardio == true)
    }
}
