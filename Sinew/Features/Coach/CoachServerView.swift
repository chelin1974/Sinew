import SwiftUI

/// Debug builds only: where the coach server is and the token it expects.
/// Replaced by Sign in with Apple once accounts exist (docs/SPEC.md section 6.2).
struct CoachServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var didLoad = false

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
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if let saved = CoachServerSettings.load() {
                address = saved.url.absoluteString
                token = saved.token
            }
        }
    }
}

#Preview {
    NavigationStack {
        CoachServerView()
            .environment(AppModel.preview())
    }
}
