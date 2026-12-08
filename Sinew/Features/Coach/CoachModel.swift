import Foundation
import Observation
import SinewKit

/// What the chat needs from the rest of the app.
@MainActor
protocol CoachHost: AnyObject {
    func coachContext(now: Date) -> CoachContext
    func summary(of action: CoachAction) -> String
    func apply(_ action: CoachAction, now: Date) throws(CoachActionError)
    /// Applies a change the coach made to its notes. Returns nil if nothing changed.
    func applyMemory(_ change: CoachMemoryChange) -> CoachMemoryChange.Outcome?
}

/// The coach chat: the conversation, the red-flag gate and the user's decisions on proposals.
///
/// The conversation is saved on the device, so it's still there after the app quits.
@MainActor
@Observable
final class CoachModel {
    struct Entry: Identifiable, Equatable, Codable {
        var id: UUID
        var content: Content

        init(id: UUID = UUID(), content: Content) {
            self.id = id
            self.content = content
        }
    }

    enum Content: Equatable, Codable {
        /// `sent` is false when the red-flag gate stopped the message.
        case user(String, sent: Bool)
        /// `memory` is what the coach noted or forgot with this reply.
        case coach(String, proposals: [ProposalItem], memory: [CoachMemoryChange.Outcome] = [])
        case redFlags([RedFlag])
        case error(String)
    }

    struct ProposalItem: Identifiable, Equatable, Codable {
        let proposal: CoachProposal
        let summary: String
        var decision: ProposalOutcome.Decision = .pending
        /// Why applying it failed, when `decision` is `.failed`.
        var failure: String?

        var id: String { proposal.id }
    }

    /// Red flags to show in the advice sheet.
    struct RedFlagAlert: Identifiable, Equatable {
        let id = UUID()
        let flags: [RedFlag]
    }

    private(set) var entries: [Entry] = [] {
        didSet { conversationFile.save(Array(entries.suffix(Self.maxSavedEntries))) }
    }
    var draft = ""
    private(set) var isSending = false
    var redFlagAlert: RedFlagAlert?
    private(set) var isConfigured: Bool

    @ObservationIgnored private var service: (any CoachService)?
    @ObservationIgnored private let gate: RedFlagGate?
    @ObservationIgnored weak var host: (any CoachHost)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let conversationFile: PersistedFile<[Entry]>

    /// How many entries are kept on the device. Only the last `CoachRequest.maxTurns`
    /// are sent to the coach; its notes carry what matters from older ones.
    static let maxSavedEntries = 200

    /// - Parameter conversationURL: Where to save the chat. `nil` keeps it in memory (previews and tests).
    init(
        service: (any CoachService)?,
        gate: RedFlagGate?,
        conversationURL: URL? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.gate = gate
        self.now = now
        isConfigured = service != nil
        // The chat can mention injuries and health: readable only while the phone is unlocked.
        conversationFile = PersistedFile(url: conversationURL, protection: .completeFileProtectionUnlessOpen)
        // Errors were about that moment's connection, so they aren't brought back.
        entries = (conversationFile.load() ?? []).filter {
            if case .error = $0.content { false } else { true }
        }
    }

    /// The default location: `coach-conversation.json` in Application Support.
    nonisolated static func defaultConversationURL() -> URL? {
        PersistedFile<Data>.applicationSupport("coach-conversation.json")
    }

    var hasConversation: Bool { !entries.isEmpty }

    /// Clears the chat. The coach's notes about the user are kept.
    func startNewConversation() {
        guard !isSending else { return }
        entries = []
        draft = ""
    }

    func configure(service: (any CoachService)?) {
        self.service = service
        isConfigured = service != nil
    }

    var canSend: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return isConfigured && !isSending && !text.isEmpty && text.count <= CoachRequest.maxMessageLength
    }

    /// Whether the last attempt failed and can be retried.
    var canRetry: Bool {
        if case .error = entries.last?.content { return !isSending }
        return false
    }

    // MARK: Sending

    func send() async {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""

        // The deterministic gate runs first, on the phone, before anything leaves it.
        if let flags = gate?.check(text), !flags.isEmpty {
            entries.append(Entry(content: .user(text, sent: false)))
            showRedFlags(flags)
            return
        }

        entries.append(Entry(content: .user(text, sent: true)))
        await requestReply()
    }

    func retry() async {
        guard canRetry else { return }
        entries.removeLast()
        await requestReply()
    }

    private func requestReply() async {
        guard let service, let host else { return }
        isSending = true
        defer { isSending = false }

        let request = CoachRequest(messages: history(), context: host.coachContext(now: now()))
        do {
            switch try await service.send(request) {
            case .reply(let text, let proposals, let memory):
                let items = proposals.map { ProposalItem(proposal: $0, summary: host.summary(of: $0.action)) }
                // Notes aren't proposals: the coach saves them straight away and the reply shows them.
                let outcomes = memory.compactMap { host.applyMemory($0) }
                entries.append(Entry(content: .coach(text, proposals: items, memory: outcomes)))
            case .redFlag(let flags):
                markLastUserMessageUnsent()
                showRedFlags(flags)
            }
        } catch let error as CoachServiceError {
            entries.append(Entry(content: .error(error.message)))
        } catch is CancellationError {
            entries.append(Entry(content: .error("Sending was cancelled.")))
        } catch {
            entries.append(Entry(content: .error("Couldn't reach the coach. Check your connection and try again.")))
        }
    }

    /// The conversation as the API expects it: sent messages and coach replies, newest last.
    func history() -> [CoachTurn] {
        let turns: [CoachTurn] = entries.compactMap { entry in
            switch entry.content {
            case .user(let text, sent: true):
                return CoachTurn(role: .user, text: text)
            case .coach(let text, let proposals, _):
                return CoachTurn(
                    role: .coach,
                    text: text,
                    proposals: proposals.map { ProposalOutcome(summary: $0.summary, decision: $0.decision) }
                )
            case .user(_, sent: false), .redFlags, .error:
                return nil
            }
        }
        return Array(turns.suffix(CoachRequest.maxTurns))
    }

    private func showRedFlags(_ flags: [RedFlag]) {
        entries.append(Entry(content: .redFlags(flags)))
        redFlagAlert = RedFlagAlert(flags: flags)
    }

    private func markLastUserMessageUnsent() {
        guard let index = entries.lastIndex(where: { if case .user = $0.content { true } else { false } }),
              case .user(let text, _) = entries[index].content
        else { return }
        entries[index].content = .user(text, sent: false)
    }

    // MARK: Proposals

    func confirm(_ proposalID: String, in entryID: Entry.ID) {
        update(proposalID, in: entryID) { item in
            guard let host else { return }
            do {
                try host.apply(item.proposal.action, now: now())
                item.decision = .confirmed
            } catch let error as CoachActionError {
                item.decision = .failed
                item.failure = Self.explanation(for: error)
            } catch {
                item.decision = .failed
                item.failure = "That change couldn't be saved."
            }
        }
    }

    func decline(_ proposalID: String, in entryID: Entry.ID) {
        update(proposalID, in: entryID) { $0.decision = .declined }
    }

    private func update(_ proposalID: String, in entryID: Entry.ID, change: (inout ProposalItem) -> Void) {
        guard let entryIndex = entries.firstIndex(where: { $0.id == entryID }),
              case .coach(let text, var proposals, let memory) = entries[entryIndex].content,
              let index = proposals.firstIndex(where: { $0.id == proposalID }),
              proposals[index].decision == .pending
        else { return }
        change(&proposals[index])
        entries[entryIndex].content = .coach(text, proposals: proposals, memory: memory)
    }

    static func explanation(for error: CoachActionError) -> String {
        switch error {
        case .unknownCondition: "That condition isn't in your profile any more."
        case .unknownGym: "That gym isn't in your profile any more."
        case .unknownEquipment: "Sinew doesn't know that piece of equipment."
        case .notToday: "That change was for a different day."
        case .untilInThePast, .targetDateInThePast: "That date has already passed."
        case .fatLossNotOffered: "Sinew isn't setting fat-loss goals for you right now. Your recent check-ins suggest focusing on strength and energy instead."
        default: "That change couldn't be saved."
        }
    }
}
