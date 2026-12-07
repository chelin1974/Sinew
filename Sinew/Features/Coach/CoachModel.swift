import Foundation
import Observation
import SinewKit

/// What the chat needs from the rest of the app.
@MainActor
protocol CoachHost: AnyObject {
    func coachContext(now: Date) -> CoachContext
    func summary(of action: CoachAction) -> String
    func apply(_ action: CoachAction, now: Date) throws(CoachActionError)
}

/// The coach chat: the conversation, the red-flag gate and the user's decisions on proposals.
///
/// The conversation lives in memory only for now; it's gone when the app quits.
@MainActor
@Observable
final class CoachModel {
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        var content: Content
    }

    enum Content: Equatable {
        /// `sent` is false when the red-flag gate stopped the message.
        case user(String, sent: Bool)
        case coach(String, proposals: [ProposalItem])
        case redFlags([RedFlag])
        case error(String)
    }

    struct ProposalItem: Identifiable, Equatable {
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

    private(set) var entries: [Entry] = []
    var draft = ""
    private(set) var isSending = false
    var redFlagAlert: RedFlagAlert?
    private(set) var isConfigured: Bool

    @ObservationIgnored private var service: (any CoachService)?
    @ObservationIgnored private let gate: RedFlagGate?
    @ObservationIgnored weak var host: (any CoachHost)?
    @ObservationIgnored private let now: () -> Date

    init(service: (any CoachService)?, gate: RedFlagGate?, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.gate = gate
        self.now = now
        isConfigured = service != nil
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
            case .reply(let text, let proposals):
                let items = proposals.map { ProposalItem(proposal: $0, summary: host.summary(of: $0.action)) }
                entries.append(Entry(content: .coach(text, proposals: items)))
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
            case .coach(let text, let proposals):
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
              case .coach(let text, var proposals) = entries[entryIndex].content,
              let index = proposals.firstIndex(where: { $0.id == proposalID }),
              proposals[index].decision == .pending
        else { return }
        change(&proposals[index])
        entries[entryIndex].content = .coach(text, proposals: proposals)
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
