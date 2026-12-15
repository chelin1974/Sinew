import Foundation

/// What Sinew suggests before a session: what to train, for how long, and why.
public struct SessionRecommendation: Sendable, Hashable {
    public var focus: SessionFocus
    public var minutes: Int
    /// The readiness to plan with, when Apple Health suggests an easier day. Nil otherwise.
    public var readiness: ReadinessLevel?
    /// Plain sentences for the user, most important first.
    public var reasons: [String]

    public init(focus: SessionFocus, minutes: Int, readiness: ReadinessLevel? = nil, reasons: [String] = []) {
        self.focus = focus
        self.minutes = minutes
        self.readiness = readiness
        self.reasons = reasons
    }
}

/// Suggests today's focus and length from what the user has trained, how recovered each
/// muscle group is, how long their sessions usually take, and Apple Health's readiness.
/// Rules-based, like the rest of the engine. See docs/SPEC.md section 3.5.
public struct SessionRecommender: Sendable {
    /// Days a muscle group needs between hard sessions.
    public static let recoveryDays = 2
    /// Sessions a week from which a split (legs, push, pull) suits better than full body.
    public static let splitSessionsPerWeek = 3.5
    /// Recovery is counted up to this many days; longer is "fully recovered".
    static let maxRecoveryDays = 7

    /// The focuses Sinew suggests on its own. Arms and core are there to choose, and core
    /// when everything else needs a rest.
    static let lowFrequencyOrder: [SessionFocus] = [.fullBody, .upperBody, .lowerBody, .push, .pull]
    static let splitOrder: [SessionFocus] = [.lowerBody, .push, .pull, .upperBody, .fullBody]

    public let library: ExerciseLibrary

    public init(library: ExerciseLibrary) {
        self.library = library
    }

    // MARK: What's been trained

    /// Working sets per muscle group in the 7 days up to and including `day`. A set counts once
    /// for each group its exercise mainly works.
    public func weeklySets(_ history: TrainingHistory, on day: CalendarDay) -> [MuscleGroup: Int] {
        var totals: [MuscleGroup: Int] = [:]
        for session in history.sessions {
            let age = session.day.days(until: day)
            guard (0..<7).contains(age) else { continue }
            for record in session.exercises {
                for group in primaryGroups(of: record.exerciseID) {
                    totals[group, default: 0] += record.sets.count
                }
            }
        }
        return totals
    }

    /// Days since each muscle group was last worked hard, from Sinew's sessions and, for legs,
    /// other apps' runs, rides and similar.
    public func daysSinceTrained(
        _ history: TrainingHistory,
        externalWorkouts: [ExternalWorkout] = [],
        on day: CalendarDay,
        calendar: Calendar = .current
    ) -> [MuscleGroup: Int] {
        var days: [MuscleGroup: Int] = [:]
        func note(_ group: MuscleGroup, _ value: Int) {
            guard value >= 0 else { return }
            days[group] = min(days[group] ?? .max, value)
        }
        for session in history.sessions {
            let age = session.day.days(until: day)
            for record in session.exercises where !record.sets.isEmpty {
                for group in primaryGroups(of: record.exerciseID) { note(group, age) }
            }
        }
        for workout in externalWorkouts where workout.kind.loadsLegs && workout.minutes >= 20 {
            note(.legs, CalendarDay(workout.start, calendar: calendar).days(until: day))
        }
        return days
    }

    func primaryGroups(of exerciseID: ExerciseID) -> [MuscleGroup] {
        guard let exercise = library.exercise(exerciseID), exercise.pattern != .mobility, exercise.pattern != .rehab else { return [] }
        return MuscleGroup.groups(of: exercise.primaryMuscles)
    }

    // MARK: The suggestion

    /// The groups that decide whether a focus is recovered enough.
    static func keyGroups(of focus: SessionFocus) -> [MuscleGroup] {
        switch focus {
        case .fullBody: [.legs, .chest, .back]
        case .upperBody: [.chest, .back]
        case .lowerBody: [.legs]
        case .push: [.chest]
        case .pull: [.back]
        case .arms: [.arms]
        case .core: [.core]
        }
    }

    public func recommend(
        profile: AthleteProfile,
        history: TrainingHistory,
        externalWorkouts: [ExternalWorkout] = [],
        healthSuggestsEasier: Bool = false,
        adjustment: SessionAdjustment? = nil,
        now: Date,
        calendar: Calendar = .current
    ) -> SessionRecommendation {
        let day = CalendarDay(now, calendar: calendar)
        let since = daysSinceTrained(history, externalWorkouts: externalWorkouts, on: day, calendar: calendar)
        func recovery(_ focus: SessionFocus) -> Int {
            Self.keyGroups(of: focus).map { min(since[$0] ?? Self.maxRecoveryDays, Self.maxRecoveryDays) }.min() ?? Self.maxRecoveryDays
        }

        let recent = history.sessions.filter { (0..<28).contains($0.day.days(until: day)) }
        let perWeek = Double(recent.count) / 4
        let order = perWeek >= Self.splitSessionsPerWeek ? Self.splitOrder : Self.lowFrequencyOrder

        var reasons: [String] = []
        let focus: SessionFocus
        let ready = order.filter { recovery($0) >= Self.recoveryDays }
        if let best = ready.max(by: { a, b in
            recovery(a) != recovery(b) ? recovery(a) < recovery(b) : order.firstIndex(of: a)! > order.firstIndex(of: b)!
        }) {
            focus = best
            reasons.append(focusReason(focus, since: since, history: history))
        } else {
            focus = .core
            reasons.append("Your legs, chest and back were all worked in the last day, and muscles need about 48 hours. Core work keeps you moving without getting in the way.")
        }
        if focus != .lowerBody, focus != .fullBody, let run = recentLegWorkout(externalWorkouts, on: day, calendar: calendar) {
            reasons.append("Your \(run) counts as leg work, so legs can wait.")
        }

        var minutes: Int
        let durations = history.sessions.suffix(5).map { $0.duration / 60 }.filter { $0 >= 10 }.sorted()
        if durations.isEmpty {
            minutes = profile.experience == .beginner ? 45 : 60
            reasons.append("\(minutes) minutes is a good length to start with.")
        } else {
            let median = durations[durations.count / 2]
            minutes = SessionLength.nearestOption(to: Int(median.rounded()))
            reasons.append("Your sessions usually take about \(Int(median.rounded())) minutes.")
        }

        var readiness: ReadinessLevel?
        if healthSuggestsEasier || adjustment?.intensity == .lighter {
            minutes = SessionLength.option(fitting: Int(Double(minutes) * 0.75))
            if healthSuggestsEasier {
                readiness = .reduced
                reasons.append("Your sleep and heart rate are off your usual, so it's a little shorter and easier today.")
            }
        }
        if focus == .core { minutes = min(minutes, 30) }
        if let limit = adjustment?.maxMinutes {
            minutes = min(minutes, SessionLength.option(fitting: limit))
            reasons.append("You told the coach you have \(limit) minutes.")
        }
        return SessionRecommendation(focus: focus, minutes: minutes, readiness: readiness, reasons: reasons)
    }

    /// "Legs last worked 3 days ago." or "Chest and back are fresh."
    private func focusReason(_ focus: SessionFocus, since: [MuscleGroup: Int], history: TrainingHistory) -> String {
        if history.sessions.isEmpty {
            return focus == .fullBody
                ? "Full-body sessions are the best start: every major muscle, a few times a week."
                : "\(focus.displayName) is fresh."
        }
        let groups = Self.keyGroups(of: focus)
        let names = Self.join(groups.map { $0.displayName.lowercased() }).capitalizedFirst
        let known = groups.compactMap { since[$0] }
        guard known.count == groups.count, let days = known.min(), days < Self.maxRecoveryDays else {
            return "\(names) haven't been trained for a week or more, so they're fully recovered."
        }
        return "\(names) last trained \(days) days ago, so they're recovered."
    }

    /// "legs, chest and back"
    static func join(_ items: [String]) -> String {
        guard let last = items.last, items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "45 min running yesterday", for a leg-heavy workout from another app in the last day.
    private func recentLegWorkout(_ workouts: [ExternalWorkout], on day: CalendarDay, calendar: Calendar) -> String? {
        let candidates = workouts.filter { $0.kind.loadsLegs && $0.minutes >= 20 }
        guard let workout = candidates.max(by: { $0.start < $1.start }) else { return nil }
        let age = CalendarDay(workout.start, calendar: calendar).days(until: day)
        guard (0...1).contains(age) else { return nil }
        return "\(workout.minutes) min \(workout.kind.displayName.lowercased()) \(age == 0 ? "today" : "yesterday")"
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
