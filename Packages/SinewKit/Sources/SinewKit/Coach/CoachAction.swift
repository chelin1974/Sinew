import Foundation

/// A change the coach proposes from a chat message. The user confirms each one before
/// it's applied (docs/SPEC.md sections 3.2 and 6.3).
///
/// Coded as an object with a `type` field. The JSON matches the backend's tool inputs
/// exactly; `contract/coach-response.example.json` is the shared example.
public enum CoachAction: Codable, Sendable, Hashable {
    case addCondition(ConditionDraft)
    case updateCondition(ConditionUpdate)
    case setEquipmentStatus(EquipmentChange)
    case adjustSession(SessionAdjustment)
    case updateGoal(GoalUpdate)

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case addCondition = "add_condition"
        case updateCondition = "update_condition"
        case setEquipmentStatus = "set_equipment_status"
        case adjustSession = "adjust_session"
        case updateGoal = "update_goal"
    }

    public var kind: Kind {
        switch self {
        case .addCondition: .addCondition
        case .updateCondition: .updateCondition
        case .setEquipmentStatus: .setEquipmentStatus
        case .adjustSession: .adjustSession
        case .updateGoal: .updateGoal
        }
    }

    private enum TypeKey: String, CodingKey {
        case type
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: TypeKey.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .addCondition: self = .addCondition(try ConditionDraft(from: decoder))
        case .updateCondition: self = .updateCondition(try ConditionUpdate(from: decoder))
        case .setEquipmentStatus: self = .setEquipmentStatus(try EquipmentChange(from: decoder))
        case .adjustSession: self = .adjustSession(try SessionAdjustment(from: decoder))
        case .updateGoal: self = .updateGoal(try GoalUpdate(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: TypeKey.self)
        try container.encode(kind, forKey: .type)
        switch self {
        case .addCondition(let value): try value.encode(to: encoder)
        case .updateCondition(let value): try value.encode(to: encoder)
        case .setEquipmentStatus(let value): try value.encode(to: encoder)
        case .adjustSession(let value): try value.encode(to: encoder)
        case .updateGoal(let value): try value.encode(to: encoder)
        }
    }
}

// MARK: - Payloads

/// A new health condition, drafted from what the user said.
public struct ConditionDraft: Codable, Sendable, Hashable {
    public var kind: HealthCondition.Kind
    public var region: BodyRegion?
    public var side: BodySide
    /// The user's own words, lightly tidied.
    public var description: String
    /// Pain on a 0–10 scale.
    public var severity: Int
    public var aggravatingMovements: [MovementPattern]
    public var onset: CalendarDay?
    public var status: HealthCondition.Status
    public var clearance: HealthCondition.Clearance

    public init(
        kind: HealthCondition.Kind,
        region: BodyRegion?,
        side: BodySide,
        description: String,
        severity: Int,
        aggravatingMovements: [MovementPattern] = [],
        onset: CalendarDay? = nil,
        status: HealthCondition.Status = .acute,
        clearance: HealthCondition.Clearance = .unknown
    ) {
        self.kind = kind
        self.region = region
        self.side = side
        self.description = description
        self.severity = severity
        self.aggravatingMovements = aggravatingMovements
        self.onset = onset
        self.status = status
        self.clearance = clearance
    }

    enum CodingKeys: String, CodingKey {
        case kind, region, side, description, severity, onset, status, clearance
        case aggravatingMovements = "aggravating_movements"
    }
}

/// Changes to an existing condition. Nil fields stay as they are.
public struct ConditionUpdate: Codable, Sendable, Hashable {
    public var conditionID: UUID
    public var severity: Int?
    public var status: HealthCondition.Status?
    public var clearance: HealthCondition.Clearance?
    public var aggravatingMovements: [MovementPattern]?

    public init(
        conditionID: UUID,
        severity: Int? = nil,
        status: HealthCondition.Status? = nil,
        clearance: HealthCondition.Clearance? = nil,
        aggravatingMovements: [MovementPattern]? = nil
    ) {
        self.conditionID = conditionID
        self.severity = severity
        self.status = status
        self.clearance = clearance
        self.aggravatingMovements = aggravatingMovements
    }

    enum CodingKeys: String, CodingKey {
        case severity, status, clearance
        case conditionID = "condition_id"
        case aggravatingMovements = "aggravating_movements"
    }

    /// Whether the update changes anything at all.
    public var isEmpty: Bool {
        severity == nil && status == nil && clearance == nil && aggravatingMovements == nil
    }
}

/// A machine that's broken, busy, missing or back.
public struct EquipmentChange: Codable, Sendable, Hashable {
    public enum Status: String, Codable, Sendable, Hashable {
        case available
        case temporarilyUnavailable = "temporarily_unavailable"
        case absent
    }

    public var gymID: UUID
    public var equipmentID: EquipmentID
    public var status: Status
    /// For `temporarilyUnavailable`: the last day it's out. Nil means until the user says otherwise.
    public var until: CalendarDay?

    public init(gymID: UUID, equipmentID: EquipmentID, status: Status, until: CalendarDay? = nil) {
        self.gymID = gymID
        self.equipmentID = equipmentID
        self.status = status
        self.until = until
    }

    enum CodingKeys: String, CodingKey {
        case status, until
        case gymID = "gym_id"
        case equipmentID = "equipment_id"
    }
}

/// A one-off change to today's session.
public struct SessionAdjustment: Codable, Sendable, Hashable {
    public enum Intensity: String, Codable, Sendable, Hashable {
        case asPlanned = "as_planned"
        case lighter
        case rest
    }

    /// The day it applies to. Adjustments never carry over to the next day.
    public var day: CalendarDay
    /// Time available, in minutes.
    public var maxMinutes: Int?
    public var intensity: Intensity
    /// Regions to keep out of today's session.
    public var avoidRegions: [BodyRegion]
    /// Why, in a few words, for the Today screen.
    public var reason: String

    public init(day: CalendarDay, maxMinutes: Int? = nil, intensity: Intensity = .asPlanned, avoidRegions: [BodyRegion] = [], reason: String) {
        self.day = day
        self.maxMinutes = maxMinutes
        self.intensity = intensity
        self.avoidRegions = avoidRegions
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey {
        case day, intensity, reason
        case maxMinutes = "max_minutes"
        case avoidRegions = "avoid_regions"
    }

    /// Shortest session worth planning, and the longest time limit that makes sense.
    public static let minutesRange = 10...240
}

/// New goals, most important first, with an optional target event.
public struct GoalUpdate: Codable, Sendable, Hashable {
    public var goals: [Goal]
    public var targetEvent: String?
    public var targetDate: CalendarDay?

    public init(goals: [Goal], targetEvent: String? = nil, targetDate: CalendarDay? = nil) {
        self.goals = goals
        self.targetEvent = targetEvent
        self.targetDate = targetDate
    }

    enum CodingKeys: String, CodingKey {
        case goals
        case targetEvent = "target_event"
        case targetDate = "target_date"
    }
}

// MARK: - Proposals

/// An action as it arrives from the coach, waiting for the user's decision.
public struct CoachProposal: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let action: CoachAction

    public init(id: String, action: CoachAction) {
        self.id = id
        self.action = action
    }
}
