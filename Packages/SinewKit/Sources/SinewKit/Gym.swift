import Foundation

/// A piece of equipment from the shared catalogue, for example "barbell" or "leg-press".
/// Encodes as a plain string, and as an object key when used in a dictionary.
public struct EquipmentID: RawRepresentable, Codable, CodingKeyRepresentable, Sendable, Hashable,
    ExpressibleByStringLiteral
{
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Whether a gym has a piece of equipment. See docs/SPEC.md section 3.4.
public enum EquipmentStatus: Codable, Sendable, Hashable {
    case available
    /// Out of order or busy. Becomes available again after `until`, or stays
    /// unavailable until the user changes it when `until` is nil.
    case temporarilyUnavailable(until: Date?)
    /// The gym doesn't have it.
    case absent
}

/// A place the user trains, with its equipment inventory.
public struct Gym: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var name: String
    public var equipment: [EquipmentID: EquipmentStatus]
    /// Where the gym is, if the user has saved it. Used to recognise the gym on arrival.
    public var location: GymLocation?

    public init(
        id: UUID = UUID(),
        name: String,
        equipment: [EquipmentID: EquipmentStatus] = [:],
        location: GymLocation? = nil
    ) {
        self.id = id
        self.name = name
        self.equipment = equipment
        self.location = location
    }

    /// Whether `item` can be used at `date`. Equipment missing from the inventory counts as absent.
    public func isAvailable(_ item: EquipmentID, at date: Date = Date()) -> Bool {
        switch equipment[item] ?? .absent {
        case .available:
            return true
        case .temporarilyUnavailable(let until):
            guard let until else { return false }
            return date >= until
        case .absent:
            return false
        }
    }

    /// Whether every item in `items` can be used at `date`.
    public func hasAll(_ items: [EquipmentID], at date: Date = Date()) -> Bool {
        items.allSatisfy { isAvailable($0, at: date) }
    }
}
