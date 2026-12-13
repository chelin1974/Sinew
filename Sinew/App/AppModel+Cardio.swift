import Foundation
import SinewKit

/// Cardio: on its own, or as a finisher once the strength sets are done.
extension AppModel {
    /// The cardio machines at the gym the user is training at.
    func cardioMachines(now: Date = Date()) -> [CardioMachine] {
        let gymID = sessions.active?.gymID ?? selectedGymID
        guard let gym = gymID.flatMap(gymStore.gym) else { return [] }
        return CardioMachine.available(in: gym, at: now)
    }

    /// A cardio plan for the user's experience and their last session on that machine.
    func cardioPlan(machine: CardioMachine, goal: CardioGoal, minutes: Int, isFinisher: Bool) -> CardioPlan {
        CardioPlanner().plan(
            machine: machine,
            goal: goal,
            minutes: minutes,
            experience: profileStore.profile.experience ?? .beginner,
            history: sessions.history,
            isFinisher: isFinisher
        )
    }

    /// Starts cardio. As a finisher, the strength session in progress is finished and saved first.
    func startCardio(_ plan: CardioPlan, isFinisher: Bool, now: Date = Date()) async {
        if isFinisher, sessions.active != nil {
            finishSession(now: now)
        }
        sessions.startCardio(CardioSession(
            day: CalendarDay(now, calendar: calendar),
            startedAt: now,
            plan: plan,
            isFinisher: isFinisher
        ))
        // A cardio session on its own opens Sinew on the watch, as a strength session does.
        if !isFinisher { await sessionStarted() }
    }

    func pauseCardio(now: Date = Date()) {
        sessions.updateCardio { $0.pause(at: now) }
    }

    func resumeCardio(now: Date = Date()) {
        sessions.updateCardio { $0.resume(at: now) }
    }

    func skipCardioSegment(now: Date = Date()) {
        sessions.updateCardio { $0.skipSegment(at: now) }
    }

    /// The current segment a step harder (or easier, when negative), and the later segments
    /// of the same kind with it.
    func stepCardio(by steps: Int, now: Date = Date()) {
        guard let session = sessions.activeCardio, let position = session.position(at: now) else { return }
        let settings = position.segment.settings.stepped(steps, on: session.plan.machine)
        sessions.updateCardio { $0.adjust(settings, at: now) }
    }

    func finishCardio(effort: CardioEffort?, distanceKm: Double? = nil, now: Date = Date()) {
        sessions.finishCardio(at: now, effort: effort, distanceKm: distanceKm)
    }

    func discardCardio() {
        sessions.discardCardio()
    }
}
