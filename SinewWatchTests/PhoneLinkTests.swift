import Foundation
import Testing
@testable import SinewWatch
import SinewKit

@Suite("Phone link")
@MainActor
struct PhoneLinkTests {
    let defaults = UserDefaults(suiteName: "watch-tests-\(UUID().uuidString)")!

    @Test func remembersTheSignInForWhenThePhoneIsAway() {
        let link = PhoneLink(defaults: defaults)
        #expect(!link.isSignedIn)
        link.apply(signedIn: true, session: nil, age: nil, dayPlan: nil)
        #expect(link.isSignedIn)
        // The watch app starting again, with no phone nearby.
        #expect(PhoneLink(defaults: defaults).isSignedIn)
    }

    @Test func heartRateZonesFollowTheAgeOnThePhone() {
        let link = PhoneLink(defaults: defaults)
        #expect(link.zones == nil)
        link.apply(signedIn: nil, session: nil, age: .some(40), dayPlan: nil)
        #expect(link.zones == HeartRateZones(age: 40))
        #expect(PhoneLink(defaults: defaults).zones == HeartRateZones(age: 40))
        // The age removed on the phone.
        link.apply(signedIn: nil, session: nil, age: .some(nil), dayPlan: nil)
        #expect(link.zones == nil)
        // Nothing about the age in a message leaves it as it was.
        link.apply(signedIn: nil, session: nil, age: .some(35), dayPlan: nil)
        link.apply(signedIn: true, session: nil, age: nil, dayPlan: nil)
        #expect(link.zones == HeartRateZones(age: 35))
    }

    @Test func showsTheCueAndMusclesThePhoneSent() throws {
        var session = WatchSessionSnapshot.preview(resting: false)
        session.exercises[0].cue = "Sit back and down between your heels"
        session.exercises[0].muscles = [.quads, .glutes]
        // As it arrives from the phone.
        let context: [String: Any] = [WatchSessionSnapshot.contextKey: WatchSessionSnapshot.contextValue(session)]
        let received = try #require(WatchSessionSnapshot.snapshot(in: context))

        let link = PhoneLink(defaults: defaults)
        link.apply(signedIn: true, session: received, age: nil, dayPlan: nil)
        #expect(link.session?.exercises[0].cue == "Sit back and down between your heels")
        #expect(link.session?.exercises[0].muscles == [.quads, .glutes])
        #expect(link.session?.exercises[1].cue == nil)
    }

    @Test func aSessionFromAnOlderPhoneAppStillShows() throws {
        // What the phone sent before exercises had a cue and muscles.
        let squat = UUID()
        let json = """
        {"title":"Legs","exercises":[{"id":"\(squat)","name":"Squat","increment":2.5,"restSeconds":120,
        "sets":[{"id":"\(UUID())","reps":8,"loadKg":60,"isCompleted":false}]}],
        "currentExerciseID":"\(squat)","restDuration":0,"canUndo":false,"weightUnit":"kg","acknowledged":0}
        """
        let context: [String: Any] = [WatchSessionSnapshot.contextKey: Data(json.utf8)]
        let received = try #require(WatchSessionSnapshot.snapshot(in: context))

        let link = PhoneLink(defaults: defaults)
        link.apply(signedIn: true, session: received, age: nil, dayPlan: nil)
        #expect(link.session?.exercises.first?.name == "Squat")
        #expect(link.session?.exercises.first?.cue == nil)
        #expect(link.session?.exercises.first?.muscles == nil)
    }

    @Test func theSessionEndingOnThePhoneClearsItHere() {
        let link = PhoneLink(defaults: defaults)
        link.apply(signedIn: true, session: .preview(resting: false), age: nil, dayPlan: nil)
        #expect(link.session != nil)
        link.apply(signedIn: nil, session: nil, age: nil, dayPlan: nil)
        #expect(link.session == nil)
        #expect(!link.isWaitingForPhone)
    }

    @Test func aChangeOnTheWatchShowsStraightAway() throws {
        let session = WatchSessionSnapshot.preview(resting: false)
        let link = PhoneLink.preview(session: session)
        let squat = session.exercises[0]
        let next = squat.sets[1]

        link.send(.setReps(set: next.id, reps: 6))
        link.send(.setRIR(set: next.id, rir: 1))
        let shown = try #require(link.session?.exercises[0].sets[1])
        #expect(shown.reps == 6)
        #expect(shown.rir == 1)
        #expect(link.commandError == nil)
    }

    @Test func followsCardioOnThePhone() throws {
        let plan = CardioPlanner().plan(machine: .bike, goal: .intervals, minutes: 20, experience: .intermediate, history: TrainingHistory())
        let cardio = CardioSession(day: CalendarDay(Date()), startedAt: Date(), plan: plan, isFinisher: true)
        let context: [String: Any] = [CardioSession.contextKey: CardioSession.contextValue(cardio)]
        let received = try #require(CardioSession.session(in: context))

        let link = PhoneLink(defaults: defaults)
        link.apply(signedIn: true, session: nil, age: nil, dayPlan: nil, cardio: received)
        #expect(link.cardio == cardio)
        link.apply(signedIn: true, session: nil, age: nil, dayPlan: nil, cardio: nil)
        #expect(link.cardio == nil)
    }

    @Test func doneExercisingWaitsForThePhone() {
        let link = PhoneLink.preview(session: .preview(resting: false))
        #expect(!link.isHandedBack)
        link.doneExercising()
        #expect(link.isHandedBack)
        // Still the phone's session until it finishes it.
        #expect(link.session != nil)

        // The phone started a finisher: the watch follows it.
        let plan = CardioPlanner().plan(machine: .rower, goal: .steady, minutes: 10, experience: .beginner, history: TrainingHistory(), isFinisher: true)
        link.apply(signedIn: true, session: nil, age: nil, dayPlan: nil, cardio: CardioSession(day: CalendarDay(Date()), startedAt: Date(), plan: plan, isFinisher: true))
        #expect(!link.isHandedBack)
    }
}
