import SinewKit
import SwiftUI

/// The AI review part of a check-in: the notes if there are some, otherwise a way to ask.
struct PhotoReviewSection: View {
    @Environment(AppModel.self) private var model
    let checkIn: PhotoCheckIn

    @State private var isAsking = false
    @State private var isConfirmingDelete = false

    var body: some View {
        if let stored = checkIn.review {
            PhotoReviewNotes(stored: stored, comparedWith: stored.comparedWith.flatMap { model.photoVault.checkIn($0) })
            Section {
                Button("Delete AI notes", role: .destructive) { isConfirmingDelete = true }
            }
            .confirmationDialog("Delete these notes?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete notes", role: .destructive) { model.deletePhotoReview(for: checkIn.id) }
            } message: {
                Text("Your photos stay on this phone. You can ask for a new review later.")
            }
        } else {
            Section {
                Button {
                    isAsking = true
                } label: {
                    Label("Get AI notes on this check-in", systemImage: "sparkles")
                }
                .disabled(!model.canReviewPhotos)
            } footer: {
                Text(model.canReviewPhotos
                     ? "Optional. Photos are only sent if you agree on the next screen."
                     : "AI notes need a Sinew server. Set one up in Profile.")
            }
            .sheet(isPresented: $isAsking) {
                PhotoReviewConsentView(checkIn: checkIn)
            }
        }
    }
}

/// Asks for consent for this one check-in, then sends it.
struct PhotoReviewConsentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let checkIn: PhotoCheckIn

    @State private var heightText = ""
    @State private var isSending = false
    @State private var errorMessage: String?

    private let units = BodyUnits.current

    var body: some View {
        NavigationStack {
            Form {
                Section("What's sent") {
                    let baseline = model.reviewBaseline(for: checkIn.id)
                    LabeledContent("This check-in", value: posesText(checkIn.poses))
                    if let baseline {
                        LabeledContent(
                            "To compare with",
                            value: "\(baseline.takenAt.formatted(date: .abbreviated, time: .omitted)): \(posesText(baseline.commonPoses(with: checkIn)))"
                        )
                    } else {
                        Text("This is your first check-in, so the notes are about your starting point.")
                    }
                    Text("Also your goals and any measurements you entered. Never your name, email or location.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Label("Sent over an encrypted connection to the Sinew server, which passes them to Claude, Anthropic's AI, for analysis.", systemImage: "lock")
                    Label("Analysed in memory and never saved on the Sinew server. Only the written notes come back.", systemImage: "trash")
                    Label("The notes are about training progress only: no body-fat numbers and no comments on looks.", systemImage: "hand.raised")
                } header: {
                    Text("How your photos are handled")
                } footer: {
                    Text("You're agreeing for this check-in only. Sinew asks again each time.")
                }

                Section {
                    HStack {
                        TextField("Height", text: $heightText)
                            .keyboardType(.decimalPad)
                        Text(units.heightUnit).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Height (optional)")
                } footer: {
                    Text("Stays on this phone unless you send a review. Helps Sinew keep its notes right for you.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("AI notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button("Send") { Task { await send() } }
                            .disabled(!heightIsValid)
                    }
                }
            }
            .interactiveDismissDisabled(isSending)
            .onAppear {
                heightText = units.inputText(model.profileStore.profile.heightCm.map(units.displayHeight))
            }
        }
    }

    private var parsedHeight: Double? { units.parseHeight(heightText) }

    private var heightIsValid: Bool {
        heightText.trimmingCharacters(in: .whitespaces).isEmpty
            || parsedHeight.map(EatingRiskScreen.heightRange.contains) == true
    }

    private func posesText(_ poses: [PhotoPose]) -> String {
        poses.map(\.displayName).formatted(.list(type: .and))
    }

    private func send() async {
        errorMessage = nil
        isSending = true
        defer { isSending = false }
        if parsedHeight != model.profileStore.profile.heightCm {
            model.setHeight(parsedHeight)
        }
        do {
            try await model.requestPhotoReview(for: checkIn.id)
            dismiss()
        } catch let error as AppModel.PhotoReviewFailure {
            errorMessage = error.message
        } catch {
            errorMessage = "The review couldn't be done just now. Try again shortly."
        }
    }
}

/// The notes from a review.
struct PhotoReviewNotes: View {
    @Environment(\.openURL) private var openURL
    let stored: StoredPhotoReview
    let comparedWith: PhotoCheckIn?

    private var review: PhotoReview { stored.review }

    var body: some View {
        Section {
            Text(review.summary)
            ForEach(Array(review.observations.enumerated()), id: \.offset) { _, observation in
                VStack(alignment: .leading, spacing: 2) {
                    Text(observation.area.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(observation.note)
                }
            }
        } header: {
            Label("AI notes", systemImage: "sparkles")
        } footer: {
            Text(footer)
        }

        if !review.suggestions.isEmpty {
            Section("For your training") {
                ForEach(review.suggestions, id: \.self) { Text($0) }
            }
        }

        if !review.photoIssues.isEmpty {
            Section("Tips for next time") {
                ForEach(review.photoIssues, id: \.self) { Text($0.advice) }
            }
        }

        if review.seeAProfessional {
            Section {
                Label(
                    "If anything about your body concerns you, a doctor or physiotherapist is the right person to ask.",
                    systemImage: "stethoscope"
                )
            }
        }

        if review.supportive {
            Section {
                let resource = SupportResource.current
                VStack(alignment: .leading, spacing: 8) {
                    Text("Progress is about feeling strong and well, not a number. If food, weight or your body have been on your mind a lot, talking to someone can really help.")
                    Button("Talk to \(resource.name)") { openURL(resource.url) }
                }
            }
        }
    }

    private var footer: String {
        let reviewed = "Reviewed \(stored.reviewedAt.formatted(date: .abbreviated, time: .omitted))"
        guard let comparedWith else { return "\(reviewed). AI notes can be wrong; your own sense of progress matters more." }
        return "\(reviewed), compared with \(comparedWith.takenAt.formatted(date: .abbreviated, time: .omitted)). AI notes can be wrong; your own sense of progress matters more."
    }
}

/// Where to find eating-disorder support, by region.
struct SupportResource: Equatable {
    var name: String
    var url: URL

    static var current: SupportResource { forRegion(Locale.current.region?.identifier) }

    static func forRegion(_ code: String?) -> SupportResource {
        switch code {
        case "GB": SupportResource(name: "Beat", url: URL(string: "https://www.beateatingdisorders.org.uk")!)
        case "IE": SupportResource(name: "Bodywhys", url: URL(string: "https://www.bodywhys.ie")!)
        case "AU": SupportResource(name: "the Butterfly Foundation", url: URL(string: "https://butterfly.org.au")!)
        default: SupportResource(name: "a support line", url: URL(string: "https://findahelpline.com")!)
        }
    }
}
