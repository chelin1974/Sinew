import Foundation

/// `POST /v1/coach/messages`: the app's request to the Sinew API.
///
/// The backend is stateless. Each request carries the recent conversation and a
/// summary of the user's state, with no names, emails or other identifiers
/// (docs/SPEC.md section 6.3). Examples: `contract/coach-request.example.json`.
public struct CoachRequest: Codable, Sendable, Hashable {
    public var messages: [CoachTurn]
    public var context: CoachContext

    public init(messages: [CoachTurn], context: CoachContext) {
        self.messages = messages
        self.context = context
    }

    /// How many earlier turns are sent. Older ones are dropped.
    public static let maxTurns = 20
    /// The longest message a user can send.
    public static let maxMessageLength = 2000
}

/// One message in the conversation.
public struct CoachTurn: Codable, Sendable, Hashable {
    public enum Role: String, Codable, Sendable, Hashable {
        case user
        case coach
    }

    public var role: Role
    public var text: String
    /// For coach turns: what the coach proposed and what the user decided.
    public var proposals: [ProposalOutcome]

    public init(role: Role, text: String, proposals: [ProposalOutcome] = []) {
        self.role = role
        self.text = text
        self.proposals = proposals
    }
}

/// A proposal from an earlier turn and the user's decision on it.
public struct ProposalOutcome: Codable, Sendable, Hashable {
    public enum Decision: String, Codable, Sendable, Hashable {
        case confirmed
        case declined
        case pending
        /// Confirmed, but couldn't be applied (for example, the gym had been deleted).
        case failed
    }

    public var summary: String
    public var decision: Decision

    public init(summary: String, decision: Decision) {
        self.summary = summary
        self.decision = decision
    }
}

/// What the coach knows about the user for this turn.
public struct CoachContext: Codable, Sendable, Hashable {
    public var today: CalendarDay
    public var goals: [Goal]
    public var targetEvent: String?
    public var targetDate: CalendarDay?
    public var conditions: [Condition]
    public var gyms: [GymSummary]
    public var sessionAdjustment: SessionAdjustment?
    /// What the coach has noted about the user, oldest first.
    public var notes: [CoachNote]

    public init(
        today: CalendarDay,
        goals: [Goal],
        targetEvent: String? = nil,
        targetDate: CalendarDay? = nil,
        conditions: [Condition] = [],
        gyms: [GymSummary] = [],
        sessionAdjustment: SessionAdjustment? = nil,
        notes: [CoachNote] = []
    ) {
        self.today = today
        self.goals = goals
        self.targetEvent = targetEvent
        self.targetDate = targetDate
        self.conditions = conditions
        self.gyms = gyms
        self.sessionAdjustment = sessionAdjustment
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey {
        case today, goals, conditions, gyms, notes
        case targetEvent = "target_event"
        case targetDate = "target_date"
        case sessionAdjustment = "session_adjustment"
    }

    /// A health condition as the coach sees it. Resolved conditions aren't sent.
    public struct Condition: Codable, Sendable, Hashable {
        public var id: UUID
        public var kind: HealthCondition.Kind
        public var region: BodyRegion?
        public var side: BodySide
        public var description: String
        public var severity: Int
        public var status: HealthCondition.Status
        public var clearance: HealthCondition.Clearance
        public var aggravatingMovements: [MovementPattern]

        public init(_ condition: HealthCondition) {
            id = condition.id
            kind = condition.kind
            region = condition.region
            side = condition.side
            description = condition.description
            severity = condition.severity
            status = condition.status
            clearance = condition.clearance
            aggravatingMovements = condition.aggravatingMovements
        }

        enum CodingKeys: String, CodingKey {
            case id, kind, region, side, description, severity, status, clearance
            case aggravatingMovements = "aggravating_movements"
        }
    }

    /// A gym as the coach sees it. Locations are never sent.
    public struct GymSummary: Codable, Sendable, Hashable {
        public var id: UUID
        public var name: String
        /// Whether the user picked this gym for today.
        public var isCurrent: Bool
        /// Equipment the gym has, whether or not it's working today.
        public var equipment: [EquipmentID]
        /// Equipment the gym has but can't be used today.
        public var unavailable: [EquipmentID]

        public init(_ gym: Gym, isCurrent: Bool, at date: Date) {
            id = gym.id
            name = gym.name
            self.isCurrent = isCurrent
            let owned = gym.equipment.filter { $0.value != .absent }.keys
            equipment = owned.sorted { $0.rawValue < $1.rawValue }
            unavailable = equipment.filter { !gym.isAvailable($0, at: date) }
        }

        enum CodingKeys: String, CodingKey {
            case id, name, equipment, unavailable
            case isCurrent = "is_current"
        }
    }

    /// Builds the context from the app's state.
    public init(state: CoachState, currentGymID: UUID?, now: Date, notes: [CoachNote] = [], calendar: Calendar = .current) {
        let today = CalendarDay(now, calendar: calendar)
        self.init(
            today: today,
            goals: state.profile.goals,
            targetEvent: state.profile.targetEvent,
            targetDate: state.profile.targetDate,
            conditions: state.conditions.filter { $0.status != .resolved }.map(Condition.init),
            gyms: state.gyms.map { GymSummary($0, isCurrent: $0.id == currentGymID, at: now) },
            sessionAdjustment: state.sessionAdjustment?.day == today ? state.sessionAdjustment : nil,
            notes: notes
        )
    }
}

/// The Sinew API's answer to a `CoachRequest`.
public enum CoachResponse: Codable, Sendable, Hashable {
    /// The coach's reply, with any changes for the user to confirm and any changes
    /// to its notes, which are applied without asking.
    case reply(text: String, proposals: [CoachProposal], memory: [CoachMemoryChange] = [])
    /// The server's red-flag gate stopped the message before it reached the AI.
    case redFlag([RedFlag])

    private enum CodingKeys: String, CodingKey {
        case status, reply, proposals, memory, flags
    }

    private enum Status: String, Codable {
        case ok
        case redFlag = "red_flag"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Status.self, forKey: .status) {
        case .ok:
            self = .reply(
                text: try container.decode(String.self, forKey: .reply),
                proposals: try container.decode([CoachProposal].self, forKey: .proposals),
                // Older servers don't send memory changes.
                memory: try container.decodeIfPresent([CoachMemoryChange].self, forKey: .memory) ?? []
            )
        case .redFlag:
            self = .redFlag(try container.decode([RedFlag].self, forKey: .flags))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .reply(let text, let proposals, let memory):
            try container.encode(Status.ok, forKey: .status)
            try container.encode(text, forKey: .reply)
            try container.encode(proposals, forKey: .proposals)
            try container.encode(memory, forKey: .memory)
        case .redFlag(let flags):
            try container.encode(Status.redFlag, forKey: .status)
            try container.encode(flags, forKey: .flags)
        }
    }
}

/// The body of an error response.
public struct CoachErrorBody: Codable, Sendable, Hashable {
    public var error: String
    public var message: String
}
