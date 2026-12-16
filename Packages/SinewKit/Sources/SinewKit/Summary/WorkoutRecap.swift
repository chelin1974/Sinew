import Foundation

/// What the user did in a workout, shown on the phone when they finish: time, calories, heart
/// rate, the weight lifted, records, and sets that were easier or harder than planned. Advice
/// from the coach is added when it arrives.
///
/// A workout is strength, cardio or both: a cardio finisher joins the strength session before it.
public struct WorkoutRecap: Codable, Sendable, Hashable, Identifiable {
    public typealias Effort = WorkoutAdviceRequest.Exercise.Effort

    public struct Strength: Codable, Sendable, Hashable {
        /// The strength session's ID in the training history.
        public var sessionID: UUID
        public var duration: TimeInterval
        /// Load times reps over all working sets.
        public var totalVolumeKg: Double
        public var exercises: [ExerciseLine]

        public init(sessionID: UUID, duration: TimeInterval, totalVolumeKg: Double, exercises: [ExerciseLine]) {
            self.sessionID = sessionID
            self.duration = duration
            self.totalVolumeKg = totalVolumeKg
            self.exercises = exercises
        }

        public var workingSets: Int { exercises.reduce(0) { $0 + $1.sets } }
    }

    public struct ExerciseLine: Codable, Sendable, Hashable, Identifiable {
        public var exerciseID: ExerciseID
        public var name: String
        public var pattern: MovementPattern
        /// Working sets done.
        public var sets: Int
        public var reps: Int
        /// The heaviest working set. Nil for bodyweight work.
        public var topLoadKg: Double?
        public var volumeKg: Double
        public var effort: Effort
        /// The best estimated one-rep max so far for this exercise.
        public var isRecord: Bool
        /// That estimate, when it's a record.
        public var estimatedOneRepMaxKg: Double?

        public var id: ExerciseID { exerciseID }

        public init(
            exerciseID: ExerciseID, name: String, pattern: MovementPattern, sets: Int, reps: Int, topLoadKg: Double?,
            volumeKg: Double, effort: Effort, isRecord: Bool, estimatedOneRepMaxKg: Double? = nil
        ) {
            self.exerciseID = exerciseID
            self.name = name
            self.pattern = pattern
            self.sets = sets
            self.reps = reps
            self.topLoadKg = topLoadKg
            self.volumeKg = volumeKg
            self.effort = effort
            self.isRecord = isRecord
            self.estimatedOneRepMaxKg = estimatedOneRepMaxKg
        }
    }

    public var id: UUID
    public var day: CalendarDay
    public var finishedAt: Date
    public var strength: Strength?
    public var cardio: CardioRecord?
    /// From the watch. Nil without one.
    public var activeEnergyKcal: Double?
    public var heartRate: HeartRateStats?
    /// From the coach, once it arrives.
    public var advice: WorkoutAdvice?

    public init(
        id: UUID = UUID(), day: CalendarDay, finishedAt: Date, strength: Strength? = nil, cardio: CardioRecord? = nil,
        activeEnergyKcal: Double? = nil, heartRate: HeartRateStats? = nil, advice: WorkoutAdvice? = nil
    ) {
        self.id = id
        self.day = day
        self.finishedAt = finishedAt
        self.strength = strength
        self.cardio = cardio
        self.activeEnergyKcal = activeEnergyKcal
        self.heartRate = heartRate
        self.advice = advice
    }

    /// Strength and cardio time together, without cardio pauses.
    public var duration: TimeInterval { (strength?.duration ?? 0) + (cardio?.duration ?? 0) }

    /// When the workout started, counting back from when it finished.
    public var startedAt: Date { finishedAt.addingTimeInterval(-duration) }

    public var records: [ExerciseLine] { strength?.exercises.filter(\.isRecord) ?? [] }
    public var harderThanPlanned: [ExerciseLine] { strength?.exercises.filter { $0.effort == .harder } ?? [] }
    public var easierThanPlanned: [ExerciseLine] { strength?.exercises.filter { $0.effort == .easier } ?? [] }

    // MARK: Making a summary

    /// A summary of the strength session `session`, which `history` already holds, and cardio
    /// `cardio`, either or both. Exercises missing from `exercise` are named by their ID.
    public static func make(
        session: TrainingHistory.SessionRecord?,
        cardio: CardioRecord?,
        history: TrainingHistory,
        exercise: (ExerciseID) -> Exercise?,
        finishedAt: Date,
        day: CalendarDay
    ) -> WorkoutRecap {
        WorkoutRecap(
            id: session?.id ?? cardio?.id ?? UUID(),
            day: day,
            finishedAt: finishedAt,
            strength: session.map { strength($0, history: history, exercise: exercise) },
            cardio: cardio
        )
    }

    /// Fills in calories and heart rate from what the watch reported during the workout.
    public mutating func addVitals(_ vitals: WorkoutVitals, zones: HeartRateZones?) {
        // A little slack either side: the first and last reports can fall just outside.
        let start = startedAt.addingTimeInterval(-60)
        let end = finishedAt.addingTimeInterval(60)
        activeEnergyKcal = vitals.activeEnergy(from: start, to: end)
        heartRate = vitals.heartRate(from: start, to: end, zones: zones)
    }

    static func strength(
        _ session: TrainingHistory.SessionRecord,
        history: TrainingHistory,
        exercise: (ExerciseID) -> Exercise?
    ) -> Strength {
        let earlier = history.sessions.filter { $0.id != session.id }
        let lines = session.exercises.filter { !$0.sets.isEmpty }.map { record -> ExerciseLine in
            let loaded = record.sets.filter { $0.loadKg > 0 }
            let best = loaded.map(\.estimatedOneRepMax).max()
            let earlierBest = earlier
                .flatMap { $0.exercises.filter { $0.exerciseID == record.exerciseID } }
                .flatMap(\.sets)
                .filter { $0.loadKg > 0 }
                .map(\.estimatedOneRepMax)
                .max()
            // A first time isn't a record: there's nothing to beat.
            let isRecord = if let best, let earlierBest { best > earlierBest + 0.01 } else { false }
            let info = exercise(record.exerciseID)
            return ExerciseLine(
                exerciseID: record.exerciseID,
                name: info?.name ?? record.exerciseID.rawValue,
                pattern: info?.pattern ?? .isolation,
                sets: record.sets.count,
                reps: record.sets.reduce(0) { $0 + $1.reps },
                topLoadKg: loaded.map(\.loadKg).max(),
                volumeKg: loaded.reduce(0) { $0 + $1.loadKg * Double($1.reps) },
                effort: effort(record.sets, target: record.dose.effort),
                isRecord: isRecord,
                estimatedOneRepMaxKg: isRecord ? best : nil
            )
        }
        return Strength(
            sessionID: session.id,
            duration: session.duration,
            totalVolumeKg: lines.reduce(0) { $0 + $1.volumeKg },
            exercises: lines
        )
    }

    /// Harder than planned when the user's reps in reserve averaged clearly below the target,
    /// easier when clearly above. Sets without a reported RIR don't count.
    static func effort(_ sets: [LoggedSet], target: RIRTarget) -> Effort {
        let reported = sets.compactMap(\.rir)
        guard !reported.isEmpty else { return .asPlanned }
        let average = Double(reported.reduce(0, +)) / Double(reported.count)
        if average < Double(target.lower) - 0.5 { return .harder }
        if average > Double(target.upper) + 0.5 { return .easier }
        return .asPlanned
    }
}

extension WorkoutRecap {
    /// What's sent for advice, with what the coach needs to know about the user. Values the
    /// contract wouldn't accept are left out or kept to its limits.
    public func adviceRequest(
        goals: [Goal],
        experience: ExperienceLevel,
        conditions: [HealthCondition],
        sessionsLast7Days: Int,
        nextSession: CalendarDay?,
        latestWeighIn: (day: CalendarDay, kg: Double)?,
        earlierWeighIn: (day: CalendarDay, kg: Double)?,
        heightCm: Double?
    ) -> WorkoutAdviceRequest {
        // Weigh-ins the contract wouldn't accept are left out rather than sent.
        let plausible = 25.0...350.0
        typealias WeighIn = (day: CalendarDay, kg: Double)
        let latest: WeighIn? = latestWeighIn.flatMap { weighIn -> WeighIn? in
            weighIn.day <= day && plausible.contains(weighIn.kg) ? weighIn : nil
        }
        let earlier: WeighIn? = earlierWeighIn.flatMap { weighIn -> WeighIn? in
            guard let latest, weighIn.day < latest.day, plausible.contains(weighIn.kg) else { return nil }
            return weighIn
        }
        return WorkoutAdviceRequest(
            day: day,
            goals: Array(goals.prefix(8)),
            experience: experience,
            strength: strength.map { strength in
                WorkoutAdviceRequest.Strength(
                    minutes: Int((strength.duration / 60).rounded()).clamped(to: 1...600),
                    totalVolumeKg: strength.totalVolumeKg.rounded(),
                    exercises: strength.exercises.prefix(30).filter { !$0.name.isEmpty }.map {
                        WorkoutAdviceRequest.Exercise(
                            name: String($0.name.prefix(80)), pattern: $0.pattern, sets: min($0.sets, 30), reps: min($0.reps, 1000),
                            topLoadKg: $0.topLoadKg.map { min($0, 1000) }, effort: $0.effort, newRecord: $0.isRecord
                        )
                    }
                )
            },
            cardio: cardio.map {
                WorkoutAdviceRequest.Cardio(
                    machine: $0.machine, goal: $0.goal, minutes: Int(($0.duration / 60).rounded()).clamped(to: 1...300),
                    felt: $0.effort, finisher: $0.isFinisher
                )
            },
            activeEnergyKcal: activeEnergyKcal.map { $0.rounded().clamped(to: 0...5000) },
            heartRate: heartRate.flatMap { stats in
                let bpm = 30...250
                guard bpm.contains(stats.averageBPM), bpm.contains(stats.peakBPM), stats.minutesInZones.count == 5 else { return nil }
                return WorkoutAdviceRequest.HeartRate(
                    averageBPM: stats.averageBPM, peakBPM: stats.peakBPM, minutesInZones: stats.minutesInZones.map { min($0, 600) }
                )
            },
            conditions: conditions.filter { $0.status != .resolved }.prefix(30).map {
                WorkoutAdviceRequest.Condition(kind: $0.kind, region: $0.region, status: $0.status)
            },
            sessionsLast7Days: sessionsLast7Days.clamped(to: 1...21),
            nextSession: nextSession.flatMap { $0 > day ? $0 : nil },
            bodyWeightKg: latest?.kg,
            weighedOn: latest?.day,
            earlierWeightKg: earlier?.kg,
            earlierWeighedOn: earlier?.day,
            heightCm: heightCm.flatMap { (100...250).contains($0) ? $0 : nil }
        )
    }
}
