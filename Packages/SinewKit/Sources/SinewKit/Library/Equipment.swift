/// An item in the equipment catalogue.
public struct Equipment: Identifiable, Codable, Sendable, Hashable {
    public enum Category: String, Codable, Sendable, Hashable {
        case freeWeight
        case rackAndBench
        case machine
        case cable
        case bodyweightStation
        case accessory
        case cardio
    }

    public let id: EquipmentID
    public var name: String
    public var category: Category

    public init(id: EquipmentID, name: String, category: Category) {
        self.id = id
        self.name = name
        self.category = category
    }
}

/// A starting equipment list for quick gym setup, for example "Hotel gym".
/// See docs/SPEC.md section 3.4.
public struct GymPreset: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public var name: String
    public var equipment: [EquipmentID]

    public init(id: String, name: String, equipment: [EquipmentID]) {
        self.id = id
        self.name = name
        self.equipment = equipment
    }
}

extension Gym {
    /// A gym with every item in `preset` marked available.
    public init(name: String, preset: GymPreset, location: GymLocation? = nil) {
        var equipment: [EquipmentID: EquipmentStatus] = [:]
        for item in preset.equipment {
            equipment[item] = .available
        }
        self.init(name: name, equipment: equipment, location: location)
    }
}
