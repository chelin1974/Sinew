import Foundation

/// An injury, illness or condition the user has reported. See docs/SPEC.md section 3.3.
public struct HealthCondition: Identifiable, Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case injury
        case chronic
        case illness
        case postSurgery
        case pregnancyOrPostpartum
        case other
    }

    public enum Status: String, Codable, Sendable, Hashable {
        case acute
        case recovering
        case resolved
    }

    public enum Clearance: String, Codable, Sendable, Hashable {
        case unknown
        case cleared
        case underCare
    }

    public let id: UUID
    public var kind: Kind
    public var region: BodyRegion?
    public var side: BodySide
    /// The user's own description.
    public var description: String
    public var onset: Date?
    /// Pain on a 0–10 scale.
    public var severity: Int
    public var aggravatingMovements: [MovementPattern]
    public var clearance: Clearance
    public var status: Status

    public init(
        id: UUID = UUID(),
        kind: Kind,
        region: BodyRegion? = nil,
        side: BodySide = .notApplicable,
        description: String,
        onset: Date? = nil,
        severity: Int,
        aggravatingMovements: [MovementPattern] = [],
        clearance: Clearance = .unknown,
        status: Status = .acute
    ) {
        self.id = id
        self.kind = kind
        self.region = region
        self.side = side
        self.description = description
        self.onset = onset
        self.severity = PainScore.clamp(severity)
        self.aggravatingMovements = aggravatingMovements
        self.clearance = clearance
        self.status = status
    }
}

/// Helpers for the 0–10 pain scale.
public enum PainScore {
    public static let range = 0...10

    public static func clamp(_ value: Int) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
