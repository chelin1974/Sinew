import SwiftUI
import SinewKit

/// Chat with the AI coach: report injuries, ask questions, change constraints.
struct CoachView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isComposing: Bool
    @State private var isConfirmingNewConversation = false

    private static let suggestions = [
        "My left shoulder hurts when I press overhead",
        "The cable machine is broken today",
        "I only have 30 minutes today",
        "Why am I doing Romanian deadlifts?",
    ]

    var body: some View {
        @Bindable var coach = model.coach

        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if coach.entries.isEmpty {
                            introduction
                        }
                        ForEach(coach.entries) { entry in
                            EntryView(entry: entry)
                                .id(entry.id)
                        }
                        if coach.isSending {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Coach is thinking…")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.footnote)
                            .id("sending")
                        }
                        if coach.canRetry {
                            Button("Try again") {
                                Task { await coach.retry() }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
                // Tapping the conversation puts the keyboard away, so the tab bar is reachable
                // even when the chat is too short to drag.
                .onTapGesture { isComposing = false }
                .onChange(of: coach.entries.count) {
                    if let last = coach.entries.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
                .onChange(of: coach.isSending) { _, sending in
                    if sending { withAnimation { proxy.scrollTo("sending", anchor: .bottom) } }
                }
            }
            .safeAreaInset(edge: .bottom) {
                composer(coach: coach)
            }
            .navigationTitle("Coach")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isConfirmingNewConversation = true
                    } label: {
                        Label("New conversation", systemImage: "square.and.pencil")
                    }
                    .disabled(!coach.hasConversation || coach.isSending)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isComposing = false }
                }
            }
            .confirmationDialog(
                "Start a new conversation?",
                isPresented: $isConfirmingNewConversation,
                titleVisibility: .visible
            ) {
                Button("New conversation", role: .destructive) {
                    coach.startNewConversation()
                }
            } message: {
                Text("This conversation will be deleted. The coach keeps its notes about you; you can see them in Profile.")
            }
            .sheet(item: $coach.redFlagAlert) { alert in
                RedFlagView(flags: alert.flags)
            }
        }
    }

    @ViewBuilder
    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tell your coach about injuries, illness, your goals or a missing machine. Nothing changes until you confirm it.")
                .foregroundStyle(.secondary)
            if model.coach.isConfigured {
                ForEach(Self.suggestions, id: \.self) { suggestion in
                    Button(suggestion) {
                        model.coach.draft = suggestion
                        isComposing = true
                    }
                    .buttonStyle(.bordered)
                    .font(.callout)
                }
            } else {
                Label(
                    "The coach isn't connected to a server yet. Add one in Profile, under Coach server.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
            }
        }
        .padding(.bottom, 8)
    }

    private func composer(coach: CoachModel) -> some View {
        @Bindable var coach = coach
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Message your coach", text: $coach.draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .focused($isComposing)
                .disabled(!coach.isConfigured)
                .onSubmit { Task { await coach.send() } }

            Button {
                Task { await coach.send() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title)
            }
            .disabled(!coach.canSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// One message, reply, notice or error in the conversation.
private struct EntryView: View {
    @Environment(AppModel.self) private var model
    let entry: CoachModel.Entry

    var body: some View {
        switch entry.content {
        case .user(let text, let sent):
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(text)
                        .padding(10)
                        .background(Color.accentColor.opacity(0.15), in: .rect(cornerRadius: 14))
                    if !sent {
                        Text("Not sent to the coach")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

        case .coach(let text, let proposals, let memory):
            VStack(alignment: .leading, spacing: 8) {
                Text(CoachReplyText.formatted(text))
                    .padding(10)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14))
                ForEach(Array(memory.enumerated()), id: \.offset) { _, outcome in
                    MemoryNotice(outcome: outcome)
                }
                ForEach(proposals) { item in
                    ProposalCard(item: item) {
                        model.coach.confirm(item.id, in: entry.id)
                    } decline: {
                        model.coach.decline(item.id, in: entry.id)
                    }
                }
            }
            .padding(.trailing, 32)

        case .redFlags(let flags):
            Button {
                model.coach.redFlagAlert = .init(flags: flags)
            } label: {
                Label(
                    "Sinew paused training: \(flags.map(\.title).joined(separator: ", ")). Tap for advice.",
                    systemImage: "cross.case.fill"
                )
                .font(.callout)
                .foregroundStyle(.red)
            }
            .buttonStyle(.plain)

        case .error(let message):
            Label(message, systemImage: "wifi.exclamationmark")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

enum CoachReplyText {
    /// The coach's reply with its inline markdown (bold, italics, links) rendered. Line breaks
    /// are kept, so short lists still read as lists. Falls back to the plain text.
    static func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// A note the coach saved or forgot with a reply. These are saved without asking,
/// so each one is shown where the user will see it.
private struct MemoryNotice: View {
    let outcome: CoachMemoryChange.Outcome

    var body: some View {
        Group {
            switch outcome {
            case .saved(let note):
                Label("Noted: \(note.text)", systemImage: "bookmark")
            case .forgot(let note):
                Label("Forgot: \(note.text)", systemImage: "bookmark.slash")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// A change the coach proposed, with the user's decision.
private struct ProposalCard: View {
    let item: CoachModel.ProposalItem
    let confirm: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(item.summary, systemImage: icon)
                .font(.subheadline.weight(.medium))

            switch item.decision {
            case .pending:
                HStack {
                    Button("Confirm", action: confirm)
                        .buttonStyle(.borderedProminent)
                    Button("Not now", action: decline)
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            case .confirmed:
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            case .declined:
                Label("Not changed", systemImage: "xmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .failed:
                Label(item.failure ?? "Couldn't save this change.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
    }

    private var icon: String {
        switch item.proposal.action {
        case .addCondition, .updateCondition: "bandage"
        case .setEquipmentStatus: "dumbbell"
        case .adjustSession: "calendar"
        case .updateGoal: "target"
        }
    }
}

/// Advice to stop training and seek care, shown when the red-flag gate fires.
struct RedFlagView: View {
    @Environment(\.dismiss) private var dismiss
    let flags: [RedFlag]

    private var isEmergency: Bool { flags.contains { $0.urgency == .emergency } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label(
                        isEmergency ? "Stop and get help" : "Stop training for now",
                        systemImage: "cross.case.fill"
                    )
                    .font(.title2.bold())
                    .foregroundStyle(.red)

                    ForEach(flags) { flag in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(flag.title).font(.headline)
                            Text(flag.advice)
                        }
                    }

                    if isEmergency {
                        Text("If it's severe or getting worse, call your local emergency number now.")
                            .font(.headline)
                    }

                    Text("Sinew is a fitness app, not a medical service. Your message wasn't sent to the coach.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button("I've read this") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)

                    Text("If you mentioned this in passing and don't have it now, you can carry on and rephrase your message.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}

#Preview("Not connected") {
    CoachView()
        .environment(AppModel.preview())
}

#Preview("Red flag") {
    RedFlagView(flags: (try? RedFlagGate.bundled().check("chest pain")) ?? [])
}
