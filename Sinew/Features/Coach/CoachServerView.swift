import SwiftUI

/// Debug builds only: where the coach server is and the token it expects.
/// Replaced by Sign in with Apple once accounts exist (docs/SPEC.md section 6.2).
struct CoachServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var didLoad = false
    @State private var report: CoachConnectionReport?
    @State private var isTesting = false

    private var url: URL? { CoachServerSettings.validURL(address) }
    private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                TextField("http://localhost:8787", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Run the server in backend/ (see the README) and use the same SINEW_API_TOKEN here. Plain http:// only works for localhost in the simulator; use https:// for a phone. The token is kept in the keychain.")
            }

            Section {
                Button {
                    test()
                } label: {
                    HStack {
                        Text("Test connection")
                        Spacer()
                        if isTesting { ProgressView() }
                    }
                }
                .disabled(url == nil || trimmedToken.isEmpty || isTesting)

                if let report {
                    ForEach(report.results) { result in
                        ConnectionResultRow(result: result)
                    }
                }
            } footer: {
                if let report, !isTesting {
                    Text(report.passed ? "Everything works. Save to use this server." : "Fix the first problem above, then test again.")
                }
            }

            Section {
                Button("Save") {
                    guard let url else { return }
                    model.updateCoachServer(CoachServerSettings(url: url, token: trimmedToken))
                    dismiss()
                }
                .disabled(url == nil || trimmedToken.isEmpty)

                if model.coach.isConfigured {
                    Button("Disconnect", role: .destructive) {
                        model.updateCoachServer(nil)
                        address = ""
                        token = ""
                    }
                }
            }
        }
        .navigationTitle("Coach server")
        // A result is about the address and token it was tested with.
        .onChange(of: address) { report = nil }
        .onChange(of: token) { report = nil }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if let saved = CoachServerSettings.load() {
                address = saved.url.absoluteString
                token = saved.token
            }
        }
    }

    private func test() {
        guard let url else { return }
        let token = trimmedToken
        isTesting = true
        report = nil
        Task {
            let result = await CoachConnectionReport.run(url: url, token: token)
            // Only show it if the fields haven't changed while it ran.
            if self.url == url && trimmedToken == token { report = result }
            isTesting = false
        }
    }
}

/// One step of the connection test, with what to fix when it failed.
private struct ConnectionResultRow: View {
    let result: CoachConnectionReport.Result

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(result.step.title)
                Text(result.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            switch result.outcome {
            case .passed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            case .notChecked:
                Image(systemName: "minus.circle").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(result.step.title): \(outcomeText). \(result.detail)")
    }

    private var outcomeText: String {
        switch result.outcome {
        case .passed: "works"
        case .failed: "problem"
        case .notChecked: "not checked"
        }
    }
}

#Preview {
    NavigationStack {
        CoachServerView()
            .environment(AppModel.preview())
    }
}
