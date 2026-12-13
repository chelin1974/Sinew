import Foundation

/// `POST /v1/workouts/advice`: a finished workout, sent for advice on rest, stretches and food.
///
/// Nothing that identifies the user is sent. Weigh-ins and height are only for the server's
/// eating-risk screen and protein amounts. Example: `contract/workout-advice-request.example.json`.
public struct WorkoutAdviceRequest: Codable, Sendable, Hashable {
    public var day: CalendarDay
    public var goals: [Goal]
    public var experience: ExperienceLevel
    public var strength: Strength?
    public var cardio: Cardio?
    /// From the watch, for the whole workout.
    public var activeEnergyKcal: Double?
    public var heartRate: HeartRate?
    /// Conditions that aren't resolved.
    public var conditions: [Condition]
    /// Workouts in the 7 days up to and including `day`, this one included.
    public var sessionsLast7Days: Int
    /// The next planned training day, if there is one.
    public var nextSession: CalendarDay?
    public var bodyWeightKg: Double?
    public var weighedOn: CalendarDay?
    public var earlierWeightKg: Double?
    public var earlierWeighedOn: CalendarDay?
    public var heightCm: Double?

    public init(
        day: CalendarDay,
        goals: [Goal],
        experience: ExperienceLevel,
        strength: Strength? = nil,
        cardio: Cardio? = nil,
        activeEnergyKcal: Double? = nil,
        heartRate: HeartRate? = nil,
        conditions: [Condition] = [],
        sessionsLast7Days: Int,
        nextSession: CalendarDay? = nil,
        bodyWeightKg: Double? = nil,
        weighedOn: CalendarDay? = nil,
        earlierWeightKg: Double? = nil,
        earlierWeighedOn: CalendarDay? = nil,
        heightCm: Double? = nil
    ) {
        self.day = day
        self.goals = goals
        self.experience = experience
        self.strength = strength
        self.cardio = cardio
        self.activeEnergyKcal = activeEnergyKcal
        self.heartRate = heartRate
        self.conditions = conditions
        self.sessionsLast7Days = sessionsLast7Days
        self.nextSession = nextSession
        self.bodyWeightKg = bodyWeightKg
        self.weighedOn = weighedOn
        self.earlierWeightKg = earlierWeightKg
        self.earlierWeighedOn = earlierWeighedOn
        self.heightCm = heightCm
    }

    enum CodingKeys: String, CodingKey {
        case day, goals, experience, strength, cardio, conditions
        case activeEnergyKcal = "active_energy_kcal"
        case heartRate = "heart_rate"
        case sessionsLast7Days = "sessions_last_7_days"
        case nextSession = "next_session"
        case bodyWeightKg = "body_weight_kg"
        case weighedOn = "weighed_on"
        case earlierWeightKg = "earlier_weight_kg"
        case earlierWeighedOn = "earlier_weighed_on"
        case heightCm = "height_cm"
    }

    public struct Strength: Codable, Sendable, Hashable {
        public var minutes: Int
        /// Load times reps over all working sets.
        public var totalVolumeKg: Double
        public var exercises: [Exercise]

        public init(minutes: Int, totalVolumeKg: Double, exercises: [Exercise]) {
            self.minutes = minutes
            self.totalVolumeKg = totalVolumeKg
            self.exercises = exercises
        }

        enum CodingKeys: String, CodingKey {
            case minutes, exercises
            case totalVolumeKg = "total_volume_kg"
        }
    }

    public struct Exercise: Codable, Sendable, Hashable {
        /// How hard the sets were compared with the plan, from the user's reps in reserve.
        public enum Effort: String, Codable, Sendable, Hashable, CaseIterable {
            case asPlanned = "as_planned"
            case easier
            case harder
        }

        public var name: String
        public var pattern: MovementPattern
        /// Working sets done.
        public var sets: Int
        /// Reps over all working sets.
        public var reps: Int
        public var topLoadKg: Double?
        public var effort: Effort
        /// The best estimated one-rep max so far.
        public var newRecord: Bool

        public init(name: String, pattern: MovementPattern, sets: Int, reps: Int, topLoadKg: Double?, effort: Effort, newRecord: Bool) {
            self.name = name
            self.pattern = pattern
            self.sets = sets
            self.reps = reps
            self.topLoadKg = topLoadKg
            self.effort = effort
            self.newRecord = newRecord
        }

        enum CodingKeys: String, CodingKey {
            case name, pattern, sets, reps, effort
            case topLoadKg = "top_load_kg"
            case newRecord = "new_record"
        }
    }

    public struct Cardio: Codable, Sendable, Hashable {
        public var machine: CardioMachine
        public var goal: CardioGoal
        public var minutes: Int
        /// What the user said when they finished.
        public var felt: CardioEffort?
        /// Done straight after strength.
        public var finisher: Bool

        public init(machine: CardioMachine, goal: CardioGoal, minutes: Int, felt: CardioEffort?, finisher: Bool) {
            self.machine = machine
            self.goal = goal
            self.minutes = minutes
            self.felt = felt
            self.finisher = finisher
        }
    }

    public struct HeartRate: Codable, Sendable, Hashable {
        public var averageBPM: Int
        public var peakBPM: Int
        /// Minutes in zones 1 to 5.
        public var minutesInZones: [Int]

        public init(averageBPM: Int, peakBPM: Int, minutesInZones: [Int]) {
            self.averageBPM = averageBPM
            self.peakBPM = peakBPM
            self.minutesInZones = minutesInZones
        }

        enum CodingKeys: String, CodingKey {
            case averageBPM = "average_bpm"
            case peakBPM = "peak_bpm"
            case minutesInZones = "minutes_in_zones"
        }
    }

    public struct Condition: Codable, Sendable, Hashable {
        public var kind: HealthCondition.Kind
        public var region: BodyRegion?
        public var status: HealthCondition.Status

        public init(kind: HealthCondition.Kind, region: BodyRegion?, status: HealthCondition.Status) {
            self.kind = kind
            self.region = region
            self.status = status
        }
    }
}

/// Advice after a workout, as the API returns it and as the app keeps it with the summary.
public struct WorkoutAdvice: Codable, Sendable, Hashable {
    public struct NextSession: Codable, Sendable, Hashable {
        public var intensity: SessionAdjustment.Intensity
        /// Why, and what to do before then.
        public var note: String

        public init(intensity: SessionAdjustment.Intensity, note: String) {
            self.intensity = intensity
            self.note = note
        }
    }

    public struct Stretch: Codable, Sendable, Hashable {
        public var name: String
        /// The muscles it stretches, for example "Hip flexors".
        public var target: String
        /// How long to hold it, each side where there are two.
        public var seconds: Int
        /// How to do it.
        public var note: String

        public init(name: String, target: String, seconds: Int, note: String) {
            self.name = name
            self.target = target
            self.seconds = seconds
            self.note = note
        }
    }

    /// One sentence on how the workout went.
    public var headline: String
    public var nextSession: NextSession
    /// Rest, sleep, fluids and easy movement.
    public var recovery: [String]
    public var stretches: [Stretch]
    /// Always empty when `supportive` is true.
    public var nutrition: [String]
    /// The server's eating-risk screen found something, so there's no advice on food, weight or size.
    public var supportive: Bool

    public init(
        headline: String,
        nextSession: NextSession,
        recovery: [String] = [],
        stretches: [Stretch] = [],
        nutrition: [String] = [],
        supportive: Bool = false
    ) {
        self.headline = headline
        self.nextSession = nextSession
        self.recovery = recovery
        self.stretches = stretches
        self.nutrition = nutrition
        self.supportive = supportive
    }

    enum CodingKeys: String, CodingKey {
        case headline, recovery, stretches, nutrition, supportive
        case nextSession = "next_session"
    }
}
