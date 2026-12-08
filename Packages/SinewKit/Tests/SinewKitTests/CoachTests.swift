import Foundation
import Testing
@testable import SinewKit

/// Files in the repository's `contract/` folder, shared with the backend's tests.
enum Contract {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // SinewKitTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // SinewKit
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("contract")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }
}

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let today = CalendarDay("2026-12-07")!
private let kneeID = UUID(uuidString: "6F9A1C2E-3B4D-4E5F-8A7B-9C0D1E2F3A4B")!
private let gymID = UUID(uuidString: "0B1C2D3E-4F50-4617-8293-A4B5C6D7E8F9")!

private func sampleState() -> CoachState {
    CoachState(
        profile: TrainingProfile(goals: [.strength, .generalHealth]),
        conditions: [
            HealthCondition(
                id: kneeID, kind: .injury, region: .knee, side: .right,
                description: "Ache below the kneecap", severity: 2,
                aggravatingMovements: [.lunge], status: .recovering
            ),
        ],
        gyms: [
            Gym(id: gymID, name: "Main gym", equipment: [
                "barbell": .available,
                "cable-stack": .available,
                "leg-press": .absent,
            ]),
        ]
    )
}

private func decodeResponse() throws -> [CoachProposal] {
    let response = try JSONDecoder().decode(CoachResponse.self, from: Contract.data("coach-response.example.json"))
    guard case .reply(_, let proposals, _) = response else {
        Issue.record("Expected a reply")
        return []
    }
    return proposals
}

@Suite("Red-flag gate")
struct RedFlagGateTests {
    private struct Cases: Decodable {
        struct Case: Decodable {
            let text: String
            let flags: [String]
        }

        let cases: [Case]
    }

    @Test func bundledRulesLoad() throws {
        let gate = try RedFlagGate.bundled()
        #expect(gate.flags.count >= 8)
        #expect(Set(gate.flags.map(\.id)).count == gate.flags.count)
        #expect(gate.flags.allSatisfy { !$0.patterns.isEmpty && !$0.advice.isEmpty })
    }

    @Test func sharedCases() throws {
        let gate = try RedFlagGate.bundled()
        let cases = try JSONDecoder().decode(Cases.self, from: Contract.data("red-flag-cases.json")).cases
        #expect(cases.count > 40)
        for item in cases {
            let raised = Set(gate.check(item.text).map(\.id))
            #expect(raised == Set(item.flags), "\(item.text)")
        }
    }

    @Test func invalidPatternIsReported() {
        let flag = RedFlag(id: "broken", title: "Broken", urgency: .urgent, advice: "-", patterns: ["(unclosed"])
        #expect(throws: RedFlagGate.LoadError.invalidPattern(flag: "broken", pattern: "(unclosed")) {
            try RedFlagGate(flags: [flag])
        }
    }

    @Test func emptyTextPasses() throws {
        #expect(try RedFlagGate.bundled().check("").isEmpty)
    }
}

@Suite("Calendar day")
struct CalendarDayTests {
    @Test func parsesAndFormats() throws {
        let day = try #require(CalendarDay("2027-02-01"))
        #expect(day.year == 2027 && day.month == 2 && day.day == 1)
        #expect(day.description == "2027-02-01")
    }

    @Test(arguments: ["2026-02-30", "2026-13-01", "26-01-01", "2026-1-01", "2026-01-01T00:00", "", "abcd-ef-gh"])
    func rejectsInvalid(_ text: String) {
        #expect(CalendarDay(text) == nil)
    }

    @Test func leapDay() {
        #expect(CalendarDay("2028-02-29") != nil)
        #expect(CalendarDay("2027-02-29") == nil)
    }

    @Test func ordering() {
        #expect(CalendarDay("2026-12-31")! < CalendarDay("2027-01-01")!)
    }

    @Test func dates() {
        let day = CalendarDay("2026-12-07")!
        #expect(day.startDate(in: utc) == Date(timeIntervalSince1970: 1_796_601_600))
        #expect(day.endDate(in: utc).timeIntervalSince(day.startDate(in: utc)) == 86_400)
        #expect(CalendarDay(day.startDate(in: utc), calendar: utc) == day)
    }

    @Test func codesAsString() throws {
        let data = try JSONEncoder().encode([CalendarDay("2026-12-07")!])
        #expect(String(decoding: data, as: UTF8.self) == #"["2026-12-07"]"#)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([CalendarDay].self, from: Data(#"["2026-12-32"]"#.utf8))
        }
    }
}

@Suite("Coach API contract")
struct CoachContractTests {
    @Test func decodesRequestExample() throws {
        let request = try JSONDecoder().decode(CoachRequest.self, from: Contract.data("coach-request.example.json"))
        #expect(request.messages.count == 3)
        #expect(request.messages[1].role == .coach)
        #expect(request.messages[1].proposals.first?.decision == .confirmed)
        #expect(request.context.today == today)
        #expect(request.context.goals == [.strength, .generalHealth])
        #expect(request.context.conditions.first?.id == kneeID)
        #expect(request.context.gyms.first?.unavailable == ["cable-stack"])
        #expect(request.context.sessionAdjustment == nil)
        #expect(request.context.notes.map(\.text) == ["Trains before work, so sessions need to finish by 7:30", "Dislikes burpees"])
    }

    @Test func decodesMemoryChanges() throws {
        let response = try JSONDecoder().decode(CoachResponse.self, from: Contract.data("coach-response.example.json"))
        guard case .reply(_, _, let memory) = response else { Issue.record("Expected a reply"); return }
        #expect(memory == [
            .save(text: "Prefers dumbbells to barbells for pressing"),
            .forget(noteID: UUID(uuidString: "2A3B4C5D-6E7F-4801-92A3-B4C5D6E7F809")!),
        ])
        let again = try JSONDecoder().decode([CoachMemoryChange].self, from: JSONEncoder().encode(memory))
        #expect(again == memory)
    }

    @Test func replyWithoutMemoryDecodes() throws {
        let json = #"{"status": "ok", "reply": "Hi", "proposals": []}"#
        let response = try JSONDecoder().decode(CoachResponse.self, from: Data(json.utf8))
        #expect(response == .reply(text: "Hi", proposals: [], memory: []))
    }

    @Test func requestRoundTrips() throws {
        let request = try JSONDecoder().decode(CoachRequest.self, from: Contract.data("coach-request.example.json"))
        let again = try JSONDecoder().decode(CoachRequest.self, from: JSONEncoder().encode(request))
        #expect(again == request)
    }

    @Test func decodesEveryActionType() throws {
        let proposals = try decodeResponse()
        #expect(proposals.map(\.action.kind) == CoachAction.Kind.allCases)
        #expect(proposals.map(\.id) == ["toolu_01", "toolu_02", "toolu_03", "toolu_04", "toolu_05"])

        guard case .addCondition(let draft) = proposals[0].action else { Issue.record("add_condition"); return }
        #expect(draft.region == .shoulder && draft.side == .left && draft.severity == 4)
        #expect(draft.aggravatingMovements == [.verticalPush])
        #expect(draft.onset == nil)

        guard case .updateCondition(let update) = proposals[1].action else { Issue.record("update_condition"); return }
        #expect(update.conditionID == kneeID && update.severity == 1 && update.status == nil)

        guard case .setEquipmentStatus(let change) = proposals[2].action else { Issue.record("set_equipment_status"); return }
        #expect(change.equipmentID == "cable-stack" && change.status == .temporarilyUnavailable)
        #expect(change.until == CalendarDay("2026-12-11"))

        guard case .adjustSession(let adjustment) = proposals[3].action else { Issue.record("adjust_session"); return }
        #expect(adjustment.maxMinutes == 30 && adjustment.intensity == .lighter && adjustment.avoidRegions == [.shoulder])

        guard case .updateGoal(let goal) = proposals[4].action else { Issue.record("update_goal"); return }
        #expect(goal.goals == [.endurance, .strength] && goal.targetDate == CalendarDay("2027-02-01"))
    }

    @Test func actionsRoundTrip() throws {
        let proposals = try decodeResponse()
        let again = try JSONDecoder().decode([CoachProposal].self, from: JSONEncoder().encode(proposals))
        #expect(again == proposals)
    }

    @Test func decodesRedFlagResponse() throws {
        let response = try JSONDecoder().decode(CoachResponse.self, from: Contract.data("coach-red-flag-response.example.json"))
        guard case .redFlag(let flags) = response else { Issue.record("Expected red_flag"); return }
        #expect(flags.map(\.id) == ["chest-pain"])
        #expect(flags[0].urgency == .emergency)
        #expect(flags[0].patterns.isEmpty)
    }

    @Test func unknownActionTypeFails() {
        let json = #"{"id": "x", "action": {"type": "delete_everything"}}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(CoachProposal.self, from: Data(json.utf8))
        }
    }

    @Test func contextFromState() throws {
        var state = sampleState()
        state.conditions.append(HealthCondition(kind: .illness, description: "Cold", severity: 1, status: .resolved))
        state.gyms[0].equipment["cable-stack"] = .temporarilyUnavailable(until: nil)
        state.sessionAdjustment = SessionAdjustment(day: CalendarDay("2026-12-06")!, reason: "Yesterday")
        let context = CoachContext(state: state, currentGymID: gymID, now: today.startDate(in: utc).addingTimeInterval(3600), calendar: utc)

        #expect(context.today == today)
        #expect(context.conditions.map(\.id) == [kneeID], "resolved conditions aren't sent")
        #expect(context.gyms.first?.isCurrent == true)
        #expect(context.gyms.first?.equipment == ["barbell", "cable-stack"], "absent equipment isn't listed")
        #expect(context.gyms.first?.unavailable == ["cable-stack"])
        #expect(context.sessionAdjustment == nil, "yesterday's adjustment isn't sent")
    }
}

@Suite("Coach notes")
struct CoachNoteTests {
    @Test func savesTidiedNote() throws {
        var notes: [CoachNote] = []
        let outcome = CoachMemoryChange.save(text: "  Prefers mornings \n").apply(to: &notes)
        #expect(notes.map(\.text) == ["Prefers mornings"])
        #expect(outcome == .saved(try #require(notes.first)))
    }

    @Test func ignoresEmptyAndRepeatedNotes() {
        var notes = [CoachNote(text: "Prefers mornings")]
        #expect(CoachMemoryChange.save(text: "   ").apply(to: &notes) == nil)
        #expect(CoachMemoryChange.save(text: "prefers MORNINGS").apply(to: &notes) == nil)
        #expect(notes.count == 1)
    }

    @Test func cutsLongNotes() {
        var notes: [CoachNote] = []
        _ = CoachMemoryChange.save(text: String(repeating: "a", count: 500)).apply(to: &notes)
        #expect(notes.first?.text.count == CoachNote.maxLength)
    }

    @Test func dropsOldestWhenFull() {
        var notes = (1...CoachNote.maxCount).map { CoachNote(text: "Note \($0)") }
        _ = CoachMemoryChange.save(text: "Newest").apply(to: &notes)
        #expect(notes.count == CoachNote.maxCount)
        #expect(notes.first?.text == "Note 2")
        #expect(notes.last?.text == "Newest")
    }

    @Test func forgetsByID() {
        let keep = CoachNote(text: "Keep")
        let drop = CoachNote(text: "Drop")
        var notes = [keep, drop]
        #expect(CoachMemoryChange.forget(noteID: drop.id).apply(to: &notes) == .forgot(drop))
        #expect(notes == [keep])
        #expect(CoachMemoryChange.forget(noteID: drop.id).apply(to: &notes) == nil, "already forgotten")
    }

    @Test func contextCarriesNotes() {
        let notes = [CoachNote(text: "Dislikes burpees")]
        let context = CoachContext(state: sampleState(), currentGymID: nil, now: today.startDate(in: utc), notes: notes, calendar: utc)
        #expect(context.notes == notes)
    }
}

@Suite("Applying coach actions")
struct CoachActionApplyTests {
    private let equipment: Set<EquipmentID> = ["barbell", "cable-stack", "leg-press"]

    private func apply(_ action: CoachAction, to state: inout CoachState) throws(CoachActionError) {
        try action.apply(to: &state, today: today, equipment: equipment, calendar: utc)
    }

    @Test func addsCondition() throws {
        var state = sampleState()
        let draft = ConditionDraft(
            kind: .injury, region: .shoulder, side: .left, description: "  Hurts overhead ", severity: 4,
            aggravatingMovements: [.verticalPush], onset: CalendarDay("2026-12-01")
        )
        try apply(.addCondition(draft), to: &state)
        let added = try #require(state.conditions.last)
        #expect(added.region == .shoulder && added.side == .left && added.severity == 4)
        #expect(added.description == "Hurts overhead")
        #expect(added.onset == CalendarDay("2026-12-01")!.startDate(in: utc))
        #expect(added.status == .acute && added.clearance == .unknown)
    }

    @Test func rejectsBadCondition() {
        var state = sampleState()
        #expect(throws: CoachActionError.severityOutOfRange) {
            try apply(.addCondition(ConditionDraft(kind: .injury, region: .knee, side: .left, description: "x", severity: 11)), to: &state)
        }
        #expect(throws: CoachActionError.emptyDescription) {
            try apply(.addCondition(ConditionDraft(kind: .injury, region: .knee, side: .left, description: "  ", severity: 3)), to: &state)
        }
        #expect(state == sampleState())
    }

    @Test func updatesOnlyGivenFields() throws {
        var state = sampleState()
        try apply(.updateCondition(ConditionUpdate(conditionID: kneeID, severity: 1)), to: &state)
        #expect(state.conditions[0].severity == 1)
        #expect(state.conditions[0].status == .recovering)
        #expect(state.conditions[0].aggravatingMovements == [.lunge])

        try apply(.updateCondition(ConditionUpdate(conditionID: kneeID, status: .resolved, aggravatingMovements: [])), to: &state)
        #expect(state.conditions[0].status == .resolved)
        #expect(state.conditions[0].aggravatingMovements.isEmpty)
    }

    @Test func rejectsBadUpdate() {
        var state = sampleState()
        #expect(throws: CoachActionError.unknownCondition) {
            try apply(.updateCondition(ConditionUpdate(conditionID: UUID(), severity: 1)), to: &state)
        }
        #expect(throws: CoachActionError.nothingToUpdate) {
            try apply(.updateCondition(ConditionUpdate(conditionID: kneeID)), to: &state)
        }
    }

    @Test func marksEquipmentUnavailableThroughTheLastDay() throws {
        var state = sampleState()
        let until = CalendarDay("2026-12-11")!
        try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "cable-stack", status: .temporarilyUnavailable, until: until)), to: &state)
        let gym = state.gyms[0]
        #expect(!gym.isAvailable("cable-stack", at: until.startDate(in: utc).addingTimeInterval(20 * 3600)))
        #expect(gym.isAvailable("cable-stack", at: until.endDate(in: utc)))
    }

    @Test func equipmentCanBeAddedOrRemoved() throws {
        var state = sampleState()
        try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "leg-press", status: .available)), to: &state)
        #expect(state.gyms[0].isAvailable("leg-press"))
        try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "barbell", status: .absent)), to: &state)
        #expect(state.gyms[0].equipment["barbell"] == .absent)
        try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "cable-stack", status: .temporarilyUnavailable)), to: &state)
        #expect(state.gyms[0].equipment["cable-stack"] == .temporarilyUnavailable(until: nil))
    }

    @Test func rejectsBadEquipmentChange() {
        var state = sampleState()
        #expect(throws: CoachActionError.unknownGym) {
            try apply(.setEquipmentStatus(EquipmentChange(gymID: UUID(), equipmentID: "barbell", status: .absent)), to: &state)
        }
        #expect(throws: CoachActionError.unknownEquipment("hoverboard")) {
            try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "hoverboard", status: .absent)), to: &state)
        }
        #expect(throws: CoachActionError.untilInThePast) {
            try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "barbell", status: .temporarilyUnavailable, until: CalendarDay("2026-12-06"))), to: &state)
        }
        #expect(throws: CoachActionError.untilWithoutUnavailable) {
            try apply(.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "barbell", status: .absent, until: CalendarDay("2026-12-08"))), to: &state)
        }
    }

    @Test func adjustsTodayOnly() throws {
        var state = sampleState()
        let adjustment = SessionAdjustment(day: today, maxMinutes: 30, intensity: .lighter, reason: "Busy day")
        try apply(.adjustSession(adjustment), to: &state)
        #expect(state.sessionAdjustment == adjustment)

        #expect(throws: CoachActionError.notToday) {
            try apply(.adjustSession(SessionAdjustment(day: CalendarDay("2026-12-08")!, reason: "Tomorrow")), to: &state)
        }
        #expect(throws: CoachActionError.minutesOutOfRange) {
            try apply(.adjustSession(SessionAdjustment(day: today, maxMinutes: 5, reason: "Tiny")), to: &state)
        }
    }

    @Test func updatesGoals() throws {
        var state = sampleState()
        try apply(.updateGoal(GoalUpdate(goals: [.endurance], targetEvent: " Hike ", targetDate: CalendarDay("2027-02-01"))), to: &state)
        #expect(state.profile == TrainingProfile(goals: [.endurance], targetEvent: "Hike", targetDate: CalendarDay("2027-02-01")))

        try apply(.updateGoal(GoalUpdate(goals: [.strength], targetEvent: "")), to: &state)
        #expect(state.profile.targetEvent == nil)
    }

    @Test func rejectsBadGoals() {
        var state = sampleState()
        #expect(throws: CoachActionError.noGoals) { try apply(.updateGoal(GoalUpdate(goals: [])), to: &state) }
        #expect(throws: CoachActionError.duplicateGoals) { try apply(.updateGoal(GoalUpdate(goals: [.strength, .strength])), to: &state) }
        #expect(throws: CoachActionError.targetDateInThePast) {
            try apply(.updateGoal(GoalUpdate(goals: [.strength], targetDate: CalendarDay("2026-01-01"))), to: &state)
        }
    }

    @Test func libraryEquipmentIsAccepted() throws {
        let library = try ExerciseLibrary.bundled()
        var state = sampleState()
        let ids = Set(library.equipment.map(\.id))
        try CoachAction.setEquipmentStatus(EquipmentChange(gymID: gymID, equipmentID: "rowing-machine", status: .available))
            .apply(to: &state, today: today, equipment: ids, calendar: utc)
        #expect(state.gyms[0].isAvailable("rowing-machine"))
    }
}

@Suite("Coach action summaries")
struct CoachActionSummaryTests {
    @Test func summariesForExample() throws {
        let state = sampleState()
        let summaries = try decodeResponse().map {
            $0.action.summary(in: state) { $0 == "cable-stack" ? "Cable stack" : nil }
        }
        #expect(summaries == [
            "Add left shoulder: pain 4/10, acute",
            "Update right knee: pain 1/10",
            "Cable stack at Main gym is out of use until 2026-12-11",
            "Today's session: lighter, 30 minutes, no shoulder work",
            "Goals: Endurance, Strength, for Hike in the Alps on 2027-02-01",
        ])
    }

    @Test func bothSidesUsePlural() {
        let action = CoachAction.addCondition(ConditionDraft(kind: .injury, region: .knee, side: .both, description: "x", severity: 3))
        #expect(action.summary(in: CoachState()) == "Add both knees: pain 3/10, acute")
    }
}
