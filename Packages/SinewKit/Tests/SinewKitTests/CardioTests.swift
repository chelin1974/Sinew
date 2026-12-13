import Foundation
import Testing
@testable import SinewKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let today = CalendarDay("2026-12-13")!

private func record(
    _ machine: CardioMachine, _ goal: CardioGoal, main: CardioSettings, effort: CardioEffort?
) -> CardioRecord {
    CardioRecord(
        day: CalendarDay("2026-12-10")!, machine: machine, goal: goal, duration: 1200,
        segments: [CardioSegment(kind: goal == .steady ? .steady : .work, duration: 1200, settings: main, zones: 2...2)],
        effort: effort
    )
}

@Suite("Cardio plans")
struct CardioPlanTests {
    let planner = CardioPlanner()

    @Test func onlyMachinesTheGymHas() {
        let gym = Gym(name: "Hotel", preset: GymPreset(id: "hotel", name: "Hotel", equipment: ["treadmill", "rowing-machine", "dumbbells"]))
        #expect(CardioMachine.available(in: gym, at: start) == [.treadmill, .rower])
    }

    @Test func steadyWarmsUpHoldsZoneTwoAndCoolsDown() {
        let plan = planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .intermediate, history: TrainingHistory())
        #expect(plan.segments.map { $0.kind } == [.warmUp, .steady, .coolDown])
        #expect(plan.segments.map { $0.duration } == [270, 1350, 180])
        #expect(plan.duration == 1800)
        #expect(plan.segments[1].zones == 2...2)
        #expect(plan.segments[1].settings == CardioSettings(speedKmh: 7.5, inclinePercent: 1))
        #expect(plan.segments[0].settings == CardioSettings(speedKmh: 5.0, inclinePercent: 1))
        // The cool-down is a step easier than the warm-up.
        #expect(plan.segments[2].settings.speedKmh == 4.7)
        #expect(plan.reason == nil)
    }

    @Test func intervalsFillTheTime() {
        let plan = planner.plan(machine: .bike, goal: .intervals, minutes: 20, experience: .intermediate, history: TrainingHistory())
        #expect(plan.segments.count == 14)
        #expect(plan.duration == 1200)
        let work = plan.segments.filter { $0.kind == .work }
        let recover = plan.segments.filter { $0.kind == .recover }
        #expect(work.count == 6)
        #expect(recover.count == 6)
        #expect(work.allSatisfy { $0.duration == 60 && $0.zones == 4...4 && $0.settings == CardioSettings(level: 11, cadenceRPM: 95) })
        #expect(recover.allSatisfy { $0.duration == 90 && $0.settings == CardioSettings(level: 4, cadenceRPM: 80) })
        #expect(plan.mainSettings == CardioSettings(level: 11, cadenceRPM: 95))
    }

    @Test func aFinisherSkipsTheLongWarmUp() {
        let plan = planner.plan(machine: .treadmill, goal: .intervals, minutes: 5, experience: .beginner, history: TrainingHistory(), isFinisher: true)
        #expect(plan.segments.map { $0.kind } == [.warmUp, .work, .recover, .coolDown])
        // What doesn't fit another round goes on the cool-down.
        #expect(plan.segments.map { $0.duration } == [60, 30, 90, 120])
        #expect(plan.duration == 300)
    }

    @Test func tooShortForIntervalsIsSteady() {
        let plan = planner.plan(machine: .rower, goal: .intervals, minutes: 5, experience: .intermediate, history: TrainingHistory())
        #expect(plan.segments.map { $0.kind } == [.warmUp, .steady, .coolDown])
        #expect(plan.segments[1].settings == CardioSettings(level: 4, splitSeconds: 140))
        #expect(plan.duration == 300)
    }

    @Test func followsHowLastTimeFelt() {
        let last = CardioSettings(speedKmh: 7.5, inclinePercent: 1)
        let easier = TrainingHistory(cardio: [record(.treadmill, .steady, main: last, effort: .easy)])
        let plan = planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .beginner, history: easier)
        #expect(plan.mainSettings?.speedKmh == 7.8)
        #expect(plan.mainSettings?.inclinePercent == 1)
        #expect(plan.reason?.contains("harder") == true)

        let harder = TrainingHistory(cardio: [record(.treadmill, .steady, main: last, effort: .hard)])
        #expect(planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .beginner, history: harder).mainSettings?.speedKmh == 7.2)

        let same = TrainingHistory(cardio: [record(.treadmill, .steady, main: last, effort: .right)])
        #expect(planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .beginner, history: same).mainSettings?.speedKmh == 7.5)

        // On the rower, harder is a faster pace.
        let rower = TrainingHistory(cardio: [record(.rower, .steady, main: CardioSettings(level: 4, splitSeconds: 140), effort: .easy)])
        #expect(planner.plan(machine: .rower, goal: .steady, minutes: 20, experience: .beginner, history: rower).mainSettings?.splitSeconds == 137)
    }

    @Test func otherMachinesAndGoalsDontCount() {
        let history = TrainingHistory(cardio: [
            record(.treadmill, .intervals, main: CardioSettings(speedKmh: 12, inclinePercent: 1), effort: .easy),
            record(.bike, .steady, main: CardioSettings(level: 15, cadenceRPM: 90), effort: .easy),
        ])
        let plan = planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .intermediate, history: history)
        #expect(plan.mainSettings == CardioSettings(speedKmh: 7.5, inclinePercent: 1))
        #expect(plan.reason == nil)
    }

    @Test func settingsReadLikeTheMachine() {
        #expect(CardioSettings(speedKmh: 5.5, inclinePercent: 3).text(on: .treadmill) == "5.5 km/h · 3 % incline")
        #expect(CardioSettings(level: 7, cadenceRPM: 85).text(on: .bike) == "Level 7 · 85 rpm")
        #expect(CardioSettings(level: 4, splitSeconds: 140).text(on: .rower) == "Damper 4 · 2:20 /500 m")
    }

    @Test func stepsStayInRange() {
        #expect(CardioSettings(level: 25, cadenceRPM: 90).stepped(1, on: .bike).level == 25)
        #expect(CardioSettings(level: 1).stepped(-2, on: .bike).level == 1)
        #expect(CardioSettings(splitSeconds: 81).stepped(1, on: .rower).splitSeconds == 80)
        #expect(CardioSettings(speedKmh: 1.1).stepped(-1, on: .treadmill).speedKmh == 1.0)
        #expect(CardioSettings(inclinePercent: 3).stepped(1, on: .treadmill) == CardioSettings(inclinePercent: 3))
    }
}

@Suite("Cardio session")
struct CardioSessionTests {
    /// Warm-up 270 s, steady 1350 s, cool-down 180 s.
    let steady = CardioPlanner().plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .intermediate, history: TrainingHistory())

    @Test func followsTheClock() throws {
        let session = CardioSession(day: today, startedAt: start, plan: steady)
        let first = try #require(session.position(at: start))
        #expect(first.index == 0)
        #expect(first.remaining == 270)
        #expect(first.next?.kind == .steady)

        let later = try #require(session.position(at: start + 300))
        #expect(later.index == 1)
        #expect(later.elapsed == 30)
        #expect(later.remaining == 1320)
        #expect(later.next?.kind == .coolDown)
        #expect(session.remaining(at: start + 300) == 1500)

        #expect(session.position(at: start + 1800) == nil)
        #expect(session.isPlanComplete(at: start + 1800))
        #expect(session.remaining(at: start + 2000) == 0)
    }

    @Test func pausingStopsTheClock() throws {
        var session = CardioSession(day: today, startedAt: start, plan: steady)
        session.pause(at: start + 300)
        #expect(session.isPaused)
        #expect(session.activeTime(at: start + 400) == 300)
        #expect(session.position(at: start + 400)?.elapsed == 30)
        session.resume(at: start + 400)
        #expect(!session.isPaused)
        #expect(session.activeTime(at: start + 500) == 400)
    }

    @Test func skippingMovesOnToTheNextSegment() throws {
        var session = CardioSession(day: today, startedAt: start, plan: steady)
        session.skipSegment(at: start + 100)
        let position = try #require(session.position(at: start + 100))
        #expect(position.index == 1)
        #expect(position.elapsed == 0)
        // Skipping isn't time on the machine.
        #expect(session.activeTime(at: start + 100) == 100)
    }

    @Test func newSettingsCarryOnToTheSameKindOfSegment() throws {
        let intervals = CardioPlanner().plan(machine: .bike, goal: .intervals, minutes: 20, experience: .intermediate, history: TrainingHistory())
        var session = CardioSession(day: today, startedAt: start, plan: intervals)
        // 180 s of warm-up, then the first hard minute.
        #expect(session.position(at: start + 200)?.segment.kind == .work)
        session.adjust(CardioSettings(level: 12, cadenceRPM: 95), at: start + 200)
        #expect(session.plan.segments.filter { $0.kind == .work }.allSatisfy { $0.settings.level == 12 })
        #expect(session.plan.segments.filter { $0.kind == .recover }.allSatisfy { $0.settings.level == 4 })
        #expect(session.plan.segments[0].settings.level == 4)
    }

    @Test func finishingKeepsWhatWasDone() throws {
        var session = CardioSession(day: today, startedAt: start, plan: steady, isFinisher: true)
        session.pause(at: start + 400)
        session.resume(at: start + 500)
        let record = session.finish(at: start + 700, effort: .right, averageHeartRate: 128, activeEnergyKcal: 70)
        #expect(session.isFinished)
        #expect(record.duration == 600)
        #expect(record.segments.map { $0.kind } == [.warmUp, .steady])
        #expect(record.segments.map { $0.duration } == [270, 330])
        #expect(record.effort == .right)
        #expect(record.averageHeartRate == 128)
        #expect(record.isFinisher)
        #expect(record.machine == .treadmill)
        // Nothing changes once it's finished.
        #expect(session.activeTime(at: start + 900) == 600)
        session.pause(at: start + 900)
        #expect(!session.isPaused)
    }

    @Test func historyKeepsCardioAndReadsOlderFiles() throws {
        var history = TrainingHistory()
        var session = CardioSession(day: today, startedAt: start, plan: steady)
        history.recordCardio(session.finish(at: start + 600, effort: .easy))
        // Started and stopped straight away: nothing to keep.
        var empty = CardioSession(day: today, startedAt: start, plan: steady)
        history.recordCardio(empty.finish(at: start, effort: nil))
        #expect(history.cardio.count == 1)
        #expect(history.latestCardio(machine: .treadmill, goal: .steady)?.effort == .easy)
        #expect(history.latestCardio(machine: .treadmill, goal: .intervals) == nil)

        let data = try JSONEncoder().encode(history)
        #expect(try JSONDecoder().decode(TrainingHistory.self, from: data) == history)
        // Saved before cardio existed.
        let older = try JSONDecoder().decode(TrainingHistory.self, from: Data(#"{"sessions":[]}"#.utf8))
        #expect(older.cardio.isEmpty)
    }

    @Test func aSessionInProgressSurvivesSaving() throws {
        var session = CardioSession(day: today, startedAt: start, plan: steady)
        session.skipSegment(at: start + 60)
        session.pause(at: start + 120)
        let data = try JSONEncoder().encode(session)
        let restored = try JSONDecoder().decode(CardioSession.self, from: data)
        #expect(restored == session)
        #expect(restored.position(at: start + 500)?.index == 1)
    }
}

@Suite("Cardio on the watch")
struct CardioWatchTests {
    @Test func travelsInTheWatchContext() throws {
        let plan = CardioPlanner().plan(machine: .rower, goal: .intervals, minutes: 20, experience: .advanced, history: TrainingHistory())
        var session = CardioSession(day: today, startedAt: start, plan: plan, isFinisher: true)
        session.pause(at: start + 90)
        let context: [String: Any] = [CardioSession.contextKey: CardioSession.contextValue(session)]
        let received = try #require(CardioSession.session(in: context))
        #expect(received == session)
        #expect(received.position(at: start + 500)?.index == session.position(at: start + 500)?.index)
        // None running.
        #expect(CardioSession.session(in: [CardioSession.contextKey: CardioSession.contextValue(nil)]) == nil)
        #expect(CardioSession.session(in: [:]) == nil)
    }

    @Test func healthRecordsTheRightActivity() {
        let planner = CardioPlanner()
        let walk = planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .beginner, history: TrainingHistory())
        let run = planner.plan(machine: .treadmill, goal: .steady, minutes: 30, experience: .intermediate, history: TrainingHistory())
        #expect(walk.activity == .walking)
        #expect(run.activity == .running)
        #expect(planner.plan(machine: .bike, goal: .steady, minutes: 30, experience: .beginner, history: TrainingHistory()).activity == .cycling)
        #expect(planner.plan(machine: .rower, goal: .steady, minutes: 30, experience: .beginner, history: TrainingHistory()).activity == .rowing)
    }

    @Test func watchCommandsForCardio() throws {
        let actions: [WatchSessionCommand.Action] = [.doneExercising, .cardioPause, .cardioResume, .cardioSkip, .cardioStep(steps: -1)]
        for action in actions {
            let command = WatchSessionCommand(sequence: 3, action: action)
            let message: [String: Any] = [WatchSessionCommand.messageKey: command.messageValue]
            #expect(WatchSessionCommand.command(in: message) == command)
        }
        // They don't change the strength session the watch shows.
        let snapshot = WatchSessionSnapshot(title: "Legs", exercises: [], currentExerciseID: nil)
        #expect(actions.allSatisfy { snapshot.applying($0, at: start) == snapshot })
    }
}
