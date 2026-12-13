import Foundation
import OpenAPIRuntime
import SinewKit

// Conversions between SinewKit's domain types and the wire types generated from
// contract/openapi.yaml. They're written out field by field on purpose: when the spec changes,
// the generated types change, and the compiler points here.

/// A value the contract allows but SinewKit doesn't know, for example a new enum case.
struct UnmappableValue: Error {
    let value: String
}

/// Converts between two string enums with the same raw values: SinewKit's and the contract's.
func convert<To: RawRepresentable>(_ value: some RawRepresentable<String>) throws -> To where To.RawValue == String {
    guard let converted = To(rawValue: value.rawValue) else { throw UnmappableValue(value: value.rawValue) }
    return converted
}

private func day(_ string: String) throws -> CalendarDay {
    guard let day = CalendarDay(string) else { throw UnmappableValue(value: string) }
    return day
}

private func uuid(_ string: String) throws -> UUID {
    guard let uuid = UUID(uuidString: string) else { throw UnmappableValue(value: string) }
    return uuid
}

// MARK: - Connection check

extension ConnectionCheck {
    init(_ check: Components.Schemas.ConnectionCheck) throws {
        self.init(claude: try convert(check.claude), model: check.model)
    }
}

// MARK: - Coach request

extension Components.Schemas.CoachRequest {
    init(_ request: CoachRequest) throws {
        self.init(
            messages: try request.messages.map(Components.Schemas.CoachTurn.init),
            context: try Components.Schemas.CoachContext(request.context)
        )
    }
}

extension Components.Schemas.CoachTurn {
    init(_ turn: CoachTurn) throws {
        self.init(
            role: try convert(turn.role),
            text: turn.text,
            proposals: try turn.proposals.map {
                Components.Schemas.ProposalOutcome(summary: $0.summary, decision: try convert($0.decision))
            }
        )
    }
}

extension Components.Schemas.CoachContext {
    init(_ context: CoachContext) throws {
        self.init(
            today: context.today.description,
            goals: try context.goals.map { try convert($0) },
            targetEvent: context.targetEvent,
            targetDate: context.targetDate?.description,
            conditions: try context.conditions.map { condition in
                Components.Schemas.ContextCondition(
                    id: condition.id.uuidString,
                    kind: try convert(condition.kind),
                    region: try condition.region.map { try convert($0) },
                    side: try convert(condition.side),
                    description: condition.description,
                    severity: condition.severity,
                    status: try convert(condition.status),
                    clearance: try convert(condition.clearance),
                    aggravatingMovements: try condition.aggravatingMovements.map { try convert($0) }
                )
            },
            gyms: context.gyms.map { gym in
                Components.Schemas.ContextGym(
                    id: gym.id.uuidString,
                    name: gym.name,
                    isCurrent: gym.isCurrent,
                    equipment: gym.equipment.map(\.rawValue),
                    unavailable: gym.unavailable.map(\.rawValue)
                )
            },
            sessionAdjustment: try context.sessionAdjustment.map { adjustment in
                Components.Schemas.ContextSessionAdjustment(
                    day: adjustment.day.description,
                    maxMinutes: adjustment.maxMinutes,
                    intensity: try convert(adjustment.intensity),
                    avoidRegions: try adjustment.avoidRegions.map { try convert($0) },
                    reason: adjustment.reason
                )
            },
            notes: context.notes.map { Components.Schemas.CoachNote(id: $0.id.uuidString, text: $0.text) }
        )
    }
}

// MARK: - Coach response

extension CoachResponse {
    init(_ response: Components.Schemas.CoachResponse) throws {
        switch response {
        case .ok(let reply):
            self = .reply(
                text: reply.reply,
                proposals: try reply.proposals.map { CoachProposal(id: $0.id, action: try CoachAction($0.action)) },
                memory: try reply.memory.map(CoachMemoryChange.init)
            )
        case .redFlag(let redFlags):
            self = .redFlag(try redFlags.flags.map { flag in
                RedFlag(id: flag.id, title: flag.title, urgency: try convert(flag.urgency), advice: flag.advice)
            })
        }
    }
}

extension CoachAction {
    init(_ action: Components.Schemas.CoachAction) throws {
        switch action {
        case .addCondition(let add):
            self = .addCondition(ConditionDraft(
                kind: try convert(add.kind),
                region: try add.region.map { try convert($0) },
                side: try convert(add.side),
                description: add.description,
                severity: add.severity,
                aggravatingMovements: try add.aggravatingMovements.map { try convert($0) },
                onset: try add.onset.map(day),
                status: try convert(add.status),
                clearance: try convert(add.clearance)
            ))
        case .updateCondition(let update):
            self = .updateCondition(ConditionUpdate(
                conditionID: try uuid(update.conditionId),
                severity: update.severity,
                status: try update.status.map { try convert($0) },
                clearance: try update.clearance.map { try convert($0) },
                aggravatingMovements: try update.aggravatingMovements.map { try $0.map { try convert($0) } }
            ))
        case .setEquipmentStatus(let change):
            self = .setEquipmentStatus(EquipmentChange(
                gymID: try uuid(change.gymId),
                equipmentID: EquipmentID(rawValue: change.equipmentId),
                status: try convert(change.status),
                until: try change.until.map(day)
            ))
        case .adjustSession(let adjustment):
            self = .adjustSession(SessionAdjustment(
                day: try day(adjustment.day),
                maxMinutes: adjustment.maxMinutes,
                intensity: try convert(adjustment.intensity),
                avoidRegions: try adjustment.avoidRegions.map { try convert($0) },
                reason: adjustment.reason
            ))
        case .updateGoal(let goal):
            self = .updateGoal(GoalUpdate(
                goals: try goal.goals.map { try convert($0) },
                targetEvent: goal.targetEvent,
                targetDate: try goal.targetDate.map(day)
            ))
        }
    }
}

extension CoachMemoryChange {
    init(_ change: Components.Schemas.MemoryChange) throws {
        switch change {
        case .saveNote(let save): self = .save(text: save.text)
        case .forgetNote(let forget): self = .forget(noteID: try uuid(forget.noteId))
        }
    }
}

// MARK: - Photo review

extension Components.Schemas.PhotoReviewRequest {
    init(_ request: PhotoReviewRequest) throws {
        self.init(
            current: try Components.Schemas.CheckIn(request.current),
            earlier: try request.earlier.map(Components.Schemas.CheckIn.init),
            goals: try request.goals.map { try convert($0) },
            heightCm: request.heightCm
        )
    }
}

extension Components.Schemas.CheckIn {
    init(_ checkIn: PhotoReviewRequest.CheckIn) throws {
        self.init(
            takenOn: checkIn.takenOn.description,
            photos: try checkIn.photos.map {
                Components.Schemas.Photo(pose: try convert($0.pose), jpeg: Base64EncodedData($0.jpeg))
            },
            weightKg: checkIn.weightKg,
            waistCm: checkIn.waistCm
        )
    }
}

extension PhotoReview {
    init(_ review: Components.Schemas.PhotoReview) throws {
        self.init(
            outcome: try convert(review.outcome),
            summary: review.summary,
            observations: try review.observations.map { Observation(area: try convert($0.area), note: $0.note) },
            suggestions: review.suggestions,
            photoIssues: try review.photoIssues.map { try convert($0) },
            seeAProfessional: review.seeAProfessional,
            supportive: review.supportive
        )
    }
}
