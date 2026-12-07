import Foundation

/// Everything the coach's actions can change.
public struct CoachState: Sendable, Hashable {
    public var profile: TrainingProfile
    public var conditions: [HealthCondition]
    public var gyms: [Gym]
    /// Today's one-off change, if any.
    public var sessionAdjustment: SessionAdjustment?
    /// The eating-risk screen found something, so a fat-loss goal can't be set.
    public var supportiveMode: Bool

    public init(
        profile: TrainingProfile = TrainingProfile(),
        conditions: [HealthCondition] = [],
        gyms: [Gym] = [],
        sessionAdjustment: SessionAdjustment? = nil,
        supportiveMode: Bool = false
    ) {
        self.profile = profile
        self.conditions = conditions
        self.gyms = gyms
        self.sessionAdjustment = sessionAdjustment
        self.supportiveMode = supportiveMode
    }
}

/// Why an action can't be applied. The backend checks the same rules, so these
/// mostly catch state that changed between the coach's reply and the user's tap.
public enum CoachActionError: Error, Equatable, Sendable {
    case unknownCondition
    case unknownGym
    case unknownEquipment(EquipmentID)
    case severityOutOfRange
    case nothingToUpdate
    case noGoals
    case duplicateGoals
    case notToday
    case minutesOutOfRange
    case untilInThePast
    case untilWithoutUnavailable
    case emptyDescription
    case targetDateInThePast
    /// See `EatingRiskScreen`.
    case fatLossNotOffered
}

extension CoachAction {
    /// Checks the action against the current state without changing anything.
    ///
    /// - Parameter equipment: The IDs in the equipment catalogue, or nil to skip that check.
    public func validate(against state: CoachState, today: CalendarDay, equipment: Set<EquipmentID>?) throws(CoachActionError) {
        switch self {
        case .addCondition(let draft):
            guard PainScore.range.contains(draft.severity) else { throw .severityOutOfRange }
            guard !draft.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .emptyDescription }

        case .updateCondition(let update):
            guard state.conditions.contains(where: { $0.id == update.conditionID }) else { throw .unknownCondition }
            guard !update.isEmpty else { throw .nothingToUpdate }
            if let severity = update.severity, !PainScore.range.contains(severity) { throw .severityOutOfRange }

        case .setEquipmentStatus(let change):
            guard state.gyms.contains(where: { $0.id == change.gymID }) else { throw .unknownGym }
            if let equipment, !equipment.contains(change.equipmentID) { throw .unknownEquipment(change.equipmentID) }
            if let until = change.until {
                guard change.status == .temporarilyUnavailable else { throw .untilWithoutUnavailable }
                guard until >= today else { throw .untilInThePast }
            }

        case .adjustSession(let adjustment):
            guard adjustment.day == today else { throw .notToday }
            if let minutes = adjustment.maxMinutes, !SessionAdjustment.minutesRange.contains(minutes) {
                throw .minutesOutOfRange
            }

        case .updateGoal(let update):
            guard !update.goals.isEmpty else { throw .noGoals }
            guard Set(update.goals).count == update.goals.count else { throw .duplicateGoals }
            if let date = update.targetDate, date < today { throw .targetDateInThePast }
            if state.supportiveMode, update.goals.contains(.fatLoss), !state.profile.goals.contains(.fatLoss) {
                throw .fatLossNotOffered
            }
        }
    }

    /// Validates the action, then applies it to `state`.
    public func apply(
        to state: inout CoachState,
        today: CalendarDay,
        equipment: Set<EquipmentID>?,
        calendar: Calendar = .current,
        makeID: () -> UUID = UUID.init
    ) throws(CoachActionError) {
        try validate(against: state, today: today, equipment: equipment)

        switch self {
        case .addCondition(let draft):
            state.conditions.append(HealthCondition(
                id: makeID(),
                kind: draft.kind,
                region: draft.region,
                side: draft.side,
                description: draft.description.trimmingCharacters(in: .whitespacesAndNewlines),
                onset: draft.onset?.startDate(in: calendar),
                severity: draft.severity,
                aggravatingMovements: draft.aggravatingMovements,
                clearance: draft.clearance,
                status: draft.status
            ))

        case .updateCondition(let update):
            let index = state.conditions.firstIndex { $0.id == update.conditionID }!
            if let severity = update.severity { state.conditions[index].severity = PainScore.clamp(severity) }
            if let status = update.status { state.conditions[index].status = status }
            if let clearance = update.clearance { state.conditions[index].clearance = clearance }
            if let movements = update.aggravatingMovements { state.conditions[index].aggravatingMovements = movements }

        case .setEquipmentStatus(let change):
            let index = state.gyms.firstIndex { $0.id == change.gymID }!
            let status: EquipmentStatus = switch change.status {
            case .available: .available
            // Unavailable through the whole of the `until` day, so available from the next morning.
            case .temporarilyUnavailable: .temporarilyUnavailable(until: change.until?.endDate(in: calendar))
            case .absent: .absent
            }
            state.gyms[index].equipment[change.equipmentID] = status

        case .adjustSession(let adjustment):
            state.sessionAdjustment = adjustment

        case .updateGoal(let update):
            state.profile.goals = update.goals
            state.profile.targetEvent = update.targetEvent?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            state.profile.targetDate = update.targetDate
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
