import Foundation
import Testing
@testable import Sinew
import SinewKit

/// A coach service that returns canned responses and records what it was sent.
private final class FakeCoachService: CoachService, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [Result<CoachResponse, any Error>]
    private var _requests: [CoachRequest] = []

    init(_ responses: Result<CoachResponse, any Error>...) {
        self.responses = responses
    }

    var requests: [CoachRequest] { lock.withLock { _requests } }

    func send(_ request: CoachRequest) async throws -> CoachResponse {
        let next = lock.withLock {
            _requests.append(request)
            return responses.isEmpty ? nil : responses.removeFirst()
        }
        guard let next else { throw CoachServiceError.invalidResponse }
        return try next.get()
    }
}

private let shoulder = ConditionDraft(
    kind: .injury, region: .shoulder, side: .left,
    description: "Hurts when pressing overhead", severity: 4,
    aggravatingMovements: [.verticalPush]
)

@Suite("Coach chat")
@MainActor
struct CoachModelTests {
    private func makeModel(_ service: FakeCoachService, gyms: [Gym] = []) -> AppModel {
        AppModel.preview(gyms: gyms, coachService: service)
    }

    private func send(_ text: String, to model: AppModel) async {
        model.coach.draft = text
        await model.coach.send()
    }

    private func lastCoachEntry(_ model: AppModel) -> (id: CoachModel.Entry.ID, proposals: [CoachModel.ProposalItem])? {
        for entry in model.coach.entries.reversed() {
            if case .coach(_, let proposals, _) = entry.content { return (entry.id, proposals) }
        }
        return nil
    }

    @Test func redFlagStopsMessageOnThePhone() async {
        let service = FakeCoachService()
        let model = makeModel(service)
        await send("I've had chest pain all morning", to: model)

        #expect(service.requests.isEmpty)
        #expect(model.coach.redFlagAlert?.flags.map(\.id) == ["chest-pain"])
        #expect(model.coach.entries.first?.content == .user("I've had chest pain all morning", sent: false))
        #expect(model.coach.history().isEmpty, "a stopped message is never sent later either")
        #expect(model.coach.draft.isEmpty)
    }

    @Test func serverRedFlagMarksMessageUnsent() async throws {
        let flag = RedFlag(id: "fever", title: "Fever", urgency: .urgent, advice: "Rest.")
        let service = FakeCoachService(.success(.redFlag([flag])))
        let model = makeModel(service)
        await send("I feel awful", to: model)

        #expect(service.requests.count == 1)
        #expect(model.coach.redFlagAlert?.flags == [flag])
        #expect(model.coach.entries.first?.content == .user("I feel awful", sent: false))
    }

    @Test func confirmingAProposalSavesIt() async throws {
        let service = FakeCoachService(.success(.reply(
            text: "I'll add your shoulder.",
            proposals: [CoachProposal(id: "t1", action: .addCondition(shoulder))]
        )))
        let model = makeModel(service)
        await send("My left shoulder hurts when I press overhead, about 4/10", to: model)

        let entry = try #require(lastCoachEntry(model))
        #expect(entry.proposals.first?.summary == "Add left shoulder: pain 4/10, acute")
        #expect(model.profileStore.conditions.isEmpty, "nothing changes before the user confirms")

        model.coach.confirm("t1", in: entry.id)
        #expect(model.profileStore.conditions.map(\.region) == [.shoulder])
        #expect(lastCoachEntry(model)?.proposals.first?.decision == .confirmed)

        // Confirming twice doesn't add it twice.
        model.coach.confirm("t1", in: entry.id)
        #expect(model.profileStore.conditions.count == 1)
    }

    @Test func decliningChangesNothing() async throws {
        let service = FakeCoachService(.success(.reply(
            text: "Want me to add it?",
            proposals: [CoachProposal(id: "t1", action: .addCondition(shoulder))]
        )))
        let model = makeModel(service)
        await send("Shoulder's sore", to: model)
        let entry = try #require(lastCoachEntry(model))

        model.coach.decline("t1", in: entry.id)
        #expect(model.profileStore.conditions.isEmpty)
        #expect(lastCoachEntry(model)?.proposals.first?.decision == .declined)
    }

    @Test func equipmentChangeUpdatesTheGym() async throws {
        let gym = Gym(name: "Main gym", equipment: ["cable-stack": .available])
        let change = EquipmentChange(gymID: gym.id, equipmentID: "cable-stack", status: .temporarilyUnavailable)
        let service = FakeCoachService(.success(.reply(
            text: "Noted.",
            proposals: [CoachProposal(id: "t1", action: .setEquipmentStatus(change))]
        )))
        let model = makeModel(service, gyms: [gym])
        await send("The cable machine is broken", to: model)
        let entry = try #require(lastCoachEntry(model))
        #expect(entry.proposals.first?.summary == "Cable machine at Main gym is out of use for now")

        model.coach.confirm("t1", in: entry.id)
        #expect(model.gymStore.gyms.first?.isAvailable("cable-stack") == false)
    }

    @Test func failedProposalIsExplained() async throws {
        let update = ConditionUpdate(conditionID: UUID(), severity: 2)
        let service = FakeCoachService(.success(.reply(
            text: "Updating it.",
            proposals: [CoachProposal(id: "t1", action: .updateCondition(update))]
        )))
        let model = makeModel(service)
        await send("My knee is better", to: model)
        let entry = try #require(lastCoachEntry(model))

        model.coach.confirm("t1", in: entry.id)
        let item = try #require(lastCoachEntry(model)?.proposals.first)
        #expect(item.decision == .failed)
        #expect(item.failure == "That condition isn't in your profile any more.")
    }

    @Test func historyCarriesDecisionsAndContext() async throws {
        let gym = Gym(name: "Main gym", equipment: ["barbell": .available])
        let service = FakeCoachService(
            .success(.reply(text: "Added.", proposals: [CoachProposal(id: "t1", action: .addCondition(shoulder))])),
            .success(.reply(text: "Sure.", proposals: []))
        )
        let model = makeModel(service, gyms: [gym])
        model.selectGym(gym.id)
        await send("Shoulder hurts, 4/10", to: model)
        let entry = try #require(lastCoachEntry(model))
        model.coach.confirm("t1", in: entry.id)
        await send("Thanks", to: model)

        let request = try #require(service.requests.last)
        #expect(request.messages.map(\.role) == [.user, .coach, .user])
        #expect(request.messages[1].proposals == [ProposalOutcome(summary: "Add left shoulder: pain 4/10, acute", decision: .confirmed)])
        #expect(request.context.conditions.map(\.region) == [.shoulder])
        #expect(request.context.gyms.first?.isCurrent == true)
        #expect(request.context.today == CalendarDay(Date()))
    }

    @Test func errorCanBeRetried() async throws {
        let service = FakeCoachService(
            .failure(CoachServiceError.server(status: 503, code: "coach_busy")),
            .success(.reply(text: "Here now.", proposals: []))
        )
        let model = makeModel(service)
        await send("Hello", to: model)
        #expect(model.coach.entries.last?.content == .error("The coach is busy right now. Try again in a moment."))
        #expect(model.coach.canRetry)

        await model.coach.retry()
        #expect(service.requests.count == 2)
        #expect(service.requests[1].messages.map(\.text) == ["Hello"], "the retry doesn't duplicate the message")
        #expect(model.coach.entries.last?.content == .coach("Here now.", proposals: []))
        #expect(!model.coach.canRetry)
    }

    @Test func cannotSendWithoutServerOrText() async {
        let model = AppModel.preview()
        model.coach.draft = "Hello"
        #expect(!model.coach.canSend)

        let connected = makeModel(FakeCoachService())
        connected.coach.draft = "   "
        #expect(!connected.coach.canSend)
        connected.coach.draft = String(repeating: "x", count: CoachRequest.maxMessageLength + 1)
        #expect(!connected.coach.canSend)
    }

    @Test func historyIsCapped() async {
        let model = AppModel.preview(coachService: FakeCoachService())
        for index in 0..<15 {
            model.coach.configure(service: FakeCoachService(.success(.reply(text: "Ok \(index)", proposals: []))))
            await send("Message \(index)", to: model)
        }
        let history = model.coach.history()
        #expect(history.count == CoachRequest.maxTurns)
        #expect(history.last?.text == "Ok 14")
    }
}

@Suite("Coach memory")
@MainActor
struct CoachMemoryTests {
    private func tempURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).json")
    }

    private func send(_ text: String, to model: AppModel) async {
        model.coach.draft = text
        await model.coach.send()
    }

    @Test func notesAreSavedAndShownWithoutAsking() async throws {
        let service = FakeCoachService(
            .success(.reply(text: "I'll remember that.", proposals: [], memory: [.save(text: "Trains before work")])),
            .success(.reply(text: "Sure.", proposals: []))
        )
        let model = AppModel.preview(coachService: service)
        await send("I train before work", to: model)

        let note = try #require(model.coachNotes.notes.first)
        #expect(note.text == "Trains before work")
        #expect(model.coach.entries.last?.content == .coach("I'll remember that.", proposals: [], memory: [.saved(note)]))

        await send("What should I do today?", to: model)
        #expect(service.requests.last?.context.notes == [note], "the coach sees its notes next time")
    }

    @Test func forgettingANoteRemovesIt() async throws {
        let model = AppModel.preview()
        let outcome = model.coachNotes.apply(.save(text: "Dislikes burpees"))
        guard case .saved(let note) = outcome else { Issue.record("not saved"); return }

        let service = FakeCoachService(.success(.reply(text: "Burpees are back.", proposals: [], memory: [
            .forget(noteID: note.id),
            .forget(noteID: UUID()),
        ])))
        model.coach.configure(service: service)
        await send("I actually like burpees now", to: model)

        #expect(model.coachNotes.notes.isEmpty)
        #expect(model.coach.entries.last?.content == .coach("Burpees are back.", proposals: [], memory: [.forgot(note)]),
                "a note that wasn't there isn't shown")
    }

    @Test func notesPersist() {
        let url = tempURL("coach-notes")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = CoachNotesStore(fileURL: url)
        _ = store.apply(.save(text: "Prefers mornings"))
        _ = store.apply(.save(text: "Dislikes burpees"))
        let reloaded = CoachNotesStore(fileURL: url)
        #expect(reloaded.notes.map(\.text) == ["Prefers mornings", "Dislikes burpees"])

        reloaded.delete(reloaded.notes[0].id)
        #expect(CoachNotesStore(fileURL: url).notes.map(\.text) == ["Dislikes burpees"])
    }

    @Test func conversationSurvivesRelaunch() async throws {
        let url = tempURL("coach-conversation")
        defer { try? FileManager.default.removeItem(at: url) }
        let proposal = CoachProposal(id: "t1", action: .addCondition(shoulder))
        let service = FakeCoachService(
            .success(.reply(text: "Want me to add it?", proposals: [proposal], memory: [])),
            .failure(CoachServiceError.server(status: 503, code: "coach_busy"))
        )

        let first = CoachModel(service: service, gate: nil, conversationURL: url)
        let host = AppModel.preview()
        first.host = host
        first.draft = "Shoulder hurts, 4/10"
        await first.send()
        first.draft = "Hello?"
        await first.send()
        #expect(first.canRetry)

        let second = CoachModel(service: service, gate: nil, conversationURL: url)
        #expect(second.entries.map(\.id) == first.entries.dropLast().map(\.id), "everything but the error comes back")
        #expect(second.history().map(\.text) == ["Shoulder hurts, 4/10", "Want me to add it?", "Hello?"])
        #expect(!second.canRetry)

        // A proposal from before the relaunch can still be confirmed.
        second.host = host
        let entryID = try #require(second.entries.first { if case .coach = $0.content { true } else { false } }?.id)
        second.confirm("t1", in: entryID)
        #expect(host.profileStore.conditions.map(\.region) == [.shoulder])
    }

    @Test func newConversationClearsChatButKeepsNotes() async {
        let url = tempURL("coach-conversation")
        defer { try? FileManager.default.removeItem(at: url) }
        let service = FakeCoachService(.success(.reply(text: "Noted.", proposals: [], memory: [.save(text: "Likes rowing")])))
        let model = AppModel(
            library: nil, gymStore: GymStore(fileURL: nil), profileStore: ProfileStore(fileURL: nil),
            location: LocationService(), coachService: service, redFlagGate: nil,
            photoVault: PhotoVault(directory: nil), notifications: SystemNotifications(),
            coachConversationURL: url
        )
        await send("I love rowing", to: model)
        #expect(model.coach.hasConversation)

        model.coach.startNewConversation()
        #expect(model.coach.entries.isEmpty)
        #expect(model.coachNotes.notes.map(\.text) == ["Likes rowing"])
        #expect(CoachModel(service: nil, gate: nil, conversationURL: url).entries.isEmpty, "the cleared chat is saved")
    }
}

@Suite("Coach reply text")
struct CoachReplyTextTests {
    @Test func rendersInlineMarkdownAndKeepsLineBreaks() {
        let text = CoachReplyText.formatted("**Goals:** strength first\n- Knee: 2/10")
        #expect(String(text.characters) == "Goals: strength first\n- Knee: 2/10")
        let bold = text.runs.first { String(text[$0.range].characters) == "Goals:" }
        #expect(bold?.inlinePresentationIntent == .stronglyEmphasized)
    }

    @Test func leavesPlainTextAlone() {
        #expect(String(CoachReplyText.formatted("Rest up, 2 * 3 sets.").characters) == "Rest up, 2 * 3 sets.")
    }
}

@Suite("Profile store")
@MainActor
struct ProfileStoreTests {
    @Test func savesAndReloads() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = ProfileStore(fileURL: url)
        let condition = HealthCondition(kind: .injury, region: .knee, side: .right, description: "Sore", severity: 3)
        let today = CalendarDay(Date())
        let adjustment = SessionAdjustment(day: today, maxMinutes: 30, reason: "Busy")
        store.update(
            profile: TrainingProfile(goals: [.endurance], targetEvent: "Hike", targetDate: nil),
            conditions: [condition],
            sessionAdjustment: adjustment
        )

        let reloaded = ProfileStore(fileURL: url)
        #expect(reloaded.profile.goals == [.endurance])
        #expect(reloaded.conditions == [condition])
        #expect(reloaded.adjustment(on: today) == adjustment)

        reloaded.deleteCondition(condition.id)
        reloaded.clearSessionAdjustment()
        let again = ProfileStore(fileURL: url)
        #expect(again.conditions.isEmpty)
        #expect(again.sessionAdjustment == nil)
    }

    @Test func adjustmentOnlyAppliesToItsDay() {
        let store = ProfileStore(fileURL: nil)
        let day = CalendarDay("2026-12-07")!
        store.update(profile: TrainingProfile(), conditions: [], sessionAdjustment: SessionAdjustment(day: day, reason: "x"))
        #expect(store.adjustment(on: day) != nil)
        #expect(store.adjustment(on: CalendarDay("2026-12-08")!) == nil)
    }

    @Test func unreadableFileIsMovedAside() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID().uuidString).json")
        let backup = url.appendingPathExtension("unreadable")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: backup)
        }
        try Data("not json".utf8).write(to: url)

        let store = ProfileStore(fileURL: url)
        #expect(store.conditions.isEmpty)
        #expect(FileManager.default.fileExists(atPath: backup.path))
    }
}

@Suite("Coach server settings")
struct CoachServerSettingsTests {
    @Test(arguments: [
        ("https://coach.example.com", true),
        ("http://localhost:8787", true),
        ("http://127.0.0.1:8787", true),
        ("http://192.168.1.10:8787", false),
        ("http://coach.example.com", false),
        ("ftp://localhost", false),
        ("not a url", false),
        ("", false),
    ])
    func validatesURL(_ address: String, _ valid: Bool) {
        #expect((CoachServerSettings.validURL(address) != nil) == valid)
    }

    @Test func errorMessages() {
        #expect(CoachServiceError.server(status: 503, code: "coach_busy").message.contains("busy"))
        #expect(CoachServiceError.server(status: 401, code: "unauthorized").message.contains("token"))
        #expect(CoachServiceError.server(status: 502, code: "coach_unavailable").message.contains("Try again"))
    }
}
