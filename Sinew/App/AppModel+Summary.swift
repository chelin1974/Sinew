import Foundation
import SinewKit

/// The summary shown when a workout ends: numbers straight away, advice when it arrives.
extension AppModel {
    /// A cardio finisher that ends later than this after its strength session is summed up on its own.
    static let longestFinisherGap: TimeInterval = 3 * 3600

    /// A report from the watch: the live numbers, and the workout's heart rate and calories.
    func receiveWatchReport(_ report: WatchWorkoutReport?, now: Date = Date()) {
        watchWorkout = report
        guard let report, sessions.active != nil || sessions.activeCardio != nil else { return }
        summaries.addVitals(report, now: now)
    }

    /// Sums up the workout that just ended, shows it, and asks for advice. A strength session
    /// that ends to start a cardio finisher waits for the cardio, so both are in one summary.
    func workoutEnded(strength: TrainingHistory.SessionRecord?, cardio: CardioRecord?, now: Date = Date()) {
        if let strength, sessions.activeCardio?.isFinisher == true {
            summaries.setPendingStrength(.init(sessionID: strength.id, finishedAt: now))
            return
        }
        var session = strength
        var finishedAt = now
        if session == nil, let pending = summaries.pendingStrength {
            summaries.setPendingStrength(nil)
            // A finisher left behind (the app closed mid-cardio, say) doesn't join a later workout.
            if now.timeIntervalSince(pending.finishedAt) < Self.longestFinisherGap {
                session = sessions.history.sessions.last { $0.id == pending.sessionID }
            }
            // Cardio that was abandoned leaves the strength session on its own.
            if cardio == nil { finishedAt = pending.finishedAt }
        }
        guard session != nil || cardio != nil else { return }

        var summary = WorkoutSummary.make(
            session: session,
            cardio: cardio,
            history: sessions.history,
            exercise: { [library] in library?.exercise($0) },
            finishedAt: finishedAt,
            day: CalendarDay(finishedAt, calendar: calendar)
        )
        summary.addVitals(summaries.vitals, zones: profileStore.profile.age.flatMap(HeartRateZones.init(age:)))
        summaries.add(summary, now: now)
        finishedSummaryID = summary.id
        Task { await loadAdvice(for: summary.id, now: now) }
    }

    /// The summary to open once the player has closed, then forgotten.
    func takeFinishedSummary() -> WorkoutSummary? {
        defer { finishedSummaryID = nil }
        return finishedSummaryID.flatMap { summaries.summary($0) }
    }

    /// Asks the coach for advice on a summary that has none. Does nothing without a server.
    func loadAdvice(for id: UUID, now: Date = Date()) async {
        guard let adviceService, let summary = summaries.summary(id), summary.advice == nil,
              !adviceLoading.contains(id),
              let request = adviceRequest(for: summary, now: now)
        else { return }
        adviceLoading.insert(id)
        adviceErrors[id] = nil
        defer { adviceLoading.remove(id) }
        do {
            let advice = try await adviceService.advise(request)
            summaries.update(id) { $0.advice = advice }
        } catch {
            adviceErrors[id] = workoutAdviceMessage(for: error)
        }
    }

    /// What's sent for advice: the workout, and what the coach needs to know about the user.
    /// Nil until the user has said how experienced they are.
    func adviceRequest(for summary: WorkoutSummary, now: Date = Date()) -> WorkoutAdviceRequest? {
        let profile = profileStore.profile
        guard let experience = profile.experience else { return nil }
        let (latest, earlier) = EatingRiskScreen.weighInsToCompare(weighIns(), upTo: summary.day)
        return summary.adviceRequest(
            goals: profile.goals,
            experience: experience,
            conditions: profileStore.conditions,
            sessionsLast7Days: workouts(inSevenDaysUpTo: summary.day),
            nextSession: nil,
            latestWeighIn: latest.map { ($0.day, $0.weightKg) },
            earlierWeighIn: earlier.map { ($0.day, $0.weightKg) },
            heightCm: profile.heightCm
        )
    }

    /// Weigh-ins from check-ins and from Apple Health.
    private func weighIns() -> [EatingRiskScreen.WeighIn] {
        let fromCheckIns = photoVault.checkIns.compactMap { checkIn in
            checkIn.measurements.weightKg.map { EatingRiskScreen.WeighIn(day: CalendarDay(checkIn.takenAt, calendar: calendar), weightKg: $0) }
        }
        return fromCheckIns + health.weighIns
    }

    /// Workouts in the 7 days up to and including `day`. A cardio finisher is part of the
    /// strength session before it.
    func workouts(inSevenDaysUpTo day: CalendarDay) -> Int {
        let inWindow: (CalendarDay) -> Bool = { (0...6).contains($0.days(until: day)) }
        let strength = sessions.history.sessions.filter { inWindow($0.day) }.count
        let cardio = sessions.history.cardio.filter { !$0.isFinisher && inWindow($0.day) }.count
        return strength + cardio
    }
}
