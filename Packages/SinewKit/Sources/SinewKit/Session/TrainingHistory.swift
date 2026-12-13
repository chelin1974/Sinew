import Foundation

/// The sessions the user has finished: what they did, and what each exercise's load should be
/// next time. It feeds `Prescriber` and pre-fills the next session's numbers.
public struct TrainingHistory: Codable, Sendable, Hashable {
    /// One exercise in a finished session.
    public struct ExerciseRecord: Codable, Sendable, Hashable {
        public var exerciseID: ExerciseID
        public var role: ExerciseRole
        public var dose: Dose
        public var sets: [LoggedSet]
        /// The load to start from next time, from `Progression.decide`. Nil for bodyweight work.
        public var nextLoadKg: Double?

        public init(exerciseID: ExerciseID, role: ExerciseRole, dose: Dose, sets: [LoggedSet], nextLoadKg: Double?) {
            self.exerciseID = exerciseID
            self.role = role
            self.dose = dose
            self.sets = sets
            self.nextLoadKg = nextLoadKg
        }
    }

    /// A finished session.
    public struct SessionRecord: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID
        public var day: CalendarDay
        public var duration: TimeInterval
        public var exercises: [ExerciseRecord]

        public init(id: UUID, day: CalendarDay, duration: TimeInterval, exercises: [ExerciseRecord]) {
            self.id = id
            self.day = day
            self.duration = duration
            self.exercises = exercises
        }
    }

    /// Oldest first.
    public private(set) var sessions: [SessionRecord]
    /// Cardio sessions and finishers, oldest first.
    public private(set) var cardio: [CardioRecord]

    /// Sessions kept. Older ones no longer change what the engine prescribes.
    public static let maxSessions = 300

    public init(sessions: [SessionRecord] = [], cardio: [CardioRecord] = []) {
        self.sessions = sessions
        self.cardio = cardio
    }

    private enum CodingKeys: String, CodingKey {
        case sessions, cardio
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try container.decode([SessionRecord].self, forKey: .sessions)
        // History saved before cardio existed has none.
        cardio = try container.decodeIfPresent([CardioRecord].self, forKey: .cardio) ?? []
    }

    public var completedSessions: Int { sessions.count }

    /// Adds a finished session. Exercises with no completed sets are left out.
    public mutating func record(_ session: SessionRecord) {
        var session = session
        session.exercises.removeAll { $0.sets.isEmpty }
        guard !session.exercises.isEmpty else { return }
        sessions.append(session)
        if sessions.count > Self.maxSessions {
            sessions.removeFirst(sessions.count - Self.maxSessions)
        }
    }

    /// Adds a finished cardio session. One with no time on the machine is left out.
    public mutating func recordCardio(_ cardio: CardioRecord) {
        guard cardio.duration > 0 else { return }
        self.cardio.append(cardio)
        if self.cardio.count > Self.maxSessions {
            self.cardio.removeFirst(self.cardio.count - Self.maxSessions)
        }
    }

    /// The last cardio session on `machine` with `goal`, which sets the next one's settings.
    public func latestCardio(machine: CardioMachine, goal: CardioGoal) -> CardioRecord? {
        cardio.last { $0.machine == machine && $0.goal == goal }
    }

    /// The most recent time `exerciseID` was done, with its record.
    public func latest(_ exerciseID: ExerciseID) -> (day: CalendarDay, record: ExerciseRecord)? {
        for session in sessions.reversed() {
            if let record = session.exercises.first(where: { $0.exerciseID == exerciseID }) {
                return (session.day, record)
            }
        }
        return nil
    }

    /// The day `exerciseID` was last done.
    public func lastSession(of exerciseID: ExerciseID) -> CalendarDay? {
        latest(exerciseID)?.day
    }

    /// What `Prescriber` needs to know about `exerciseID` on `day`.
    public func exerciseHistory(for exerciseID: ExerciseID, on day: CalendarDay) -> ExerciseHistory {
        guard let (last, record) = latest(exerciseID) else { return .none }
        let completed = sessions.filter { session in session.exercises.contains { $0.exerciseID == exerciseID } }.count
        return ExerciseHistory(
            lastLoadKg: record.nextLoadKg ?? record.sets.last?.loadKg,
            daysSinceLastTrained: last.days(until: day),
            completedSessions: completed
        )
    }

    /// The sets logged last time, to pre-fill this time's reps.
    public func previousSets(of exerciseID: ExerciseID) -> [LoggedSet] {
        latest(exerciseID)?.record.sets ?? []
    }
}
