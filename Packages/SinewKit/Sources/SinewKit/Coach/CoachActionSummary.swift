import Foundation

extension CoachAction {
    /// A short sentence describing the change, for the confirmation card and for the
    /// conversation history sent back to the coach.
    ///
    /// - Parameters:
    ///   - state: Used to name gyms and conditions.
    ///   - equipmentName: Looks up a display name for an equipment ID.
    public func summary(in state: CoachState, equipmentName: (EquipmentID) -> String? = { _ in nil }) -> String {
        switch self {
        case .addCondition(let draft):
            let place = Self.place(region: draft.region, side: draft.side) ?? draft.kind.displayName.lowercased()
            return "Add \(place): pain \(draft.severity)/10, \(draft.status.displayName.lowercased())"

        case .updateCondition(let update):
            let condition = state.conditions.first { $0.id == update.conditionID }
            let name = condition.map { Self.place(region: $0.region, side: $0.side) ?? $0.kind.displayName.lowercased() } ?? "condition"
            var changes: [String] = []
            if let severity = update.severity { changes.append("pain \(severity)/10") }
            if let status = update.status { changes.append(status.displayName.lowercased()) }
            if let clearance = update.clearance { changes.append(clearance.displayName.lowercased()) }
            if let movements = update.aggravatingMovements {
                changes.append(movements.isEmpty
                    ? "no movements to avoid"
                    : "avoid " + movements.map { $0.displayName.lowercased() }.joined(separator: ", "))
            }
            return "Update \(name): " + changes.joined(separator: ", ")

        case .setEquipmentStatus(let change):
            let item = equipmentName(change.equipmentID) ?? change.equipmentID.rawValue
            let gym = state.gyms.first { $0.id == change.gymID }?.name ?? "your gym"
            switch change.status {
            case .available:
                return "\(item) is available at \(gym)"
            case .absent:
                return "\(gym) doesn't have a \(item.lowercased())"
            case .temporarilyUnavailable:
                if let until = change.until {
                    return "\(item) at \(gym) is out of use until \(until)"
                }
                return "\(item) at \(gym) is out of use for now"
            }

        case .adjustSession(let adjustment):
            var parts: [String] = []
            switch adjustment.intensity {
            case .asPlanned: break
            case .lighter: parts.append("lighter")
            case .rest: parts.append("rest day")
            }
            if let minutes = adjustment.maxMinutes { parts.append("\(minutes) minutes") }
            if !adjustment.avoidRegions.isEmpty {
                parts.append("no " + adjustment.avoidRegions.map { $0.displayName.lowercased() }.joined(separator: ", ") + " work")
            }
            return "Today's session: " + (parts.isEmpty ? adjustment.reason : parts.joined(separator: ", "))

        case .updateGoal(let update):
            var text = "Goals: " + update.goals.map(\.displayName).joined(separator: ", ")
            if let event = update.targetEvent {
                text += ", for \(event)"
                if let date = update.targetDate { text += " on \(date)" }
            }
            return text
        }
    }

    private static func place(region: BodyRegion?, side: BodySide) -> String? {
        guard let region else { return nil }
        switch side {
        case .left: return "left \(region.displayName.lowercased())"
        case .right: return "right \(region.displayName.lowercased())"
        case .both: return "both \(region.pluralDisplayName.lowercased())"
        case .notApplicable: return region.displayName.lowercased()
        }
    }
}

extension HealthCondition.Kind {
    public var displayName: String {
        switch self {
        case .injury: "Injury"
        case .chronic: "Chronic condition"
        case .illness: "Illness"
        case .postSurgery: "After surgery"
        case .pregnancyOrPostpartum: "Pregnancy or postpartum"
        case .other: "Other"
        }
    }
}

extension HealthCondition.Status {
    public var displayName: String {
        switch self {
        case .acute: "Acute"
        case .recovering: "Recovering"
        case .resolved: "Resolved"
        }
    }
}

extension HealthCondition.Clearance {
    public var displayName: String {
        switch self {
        case .unknown: "Not cleared yet"
        case .cleared: "Cleared by a professional"
        case .underCare: "Under professional care"
        }
    }
}
