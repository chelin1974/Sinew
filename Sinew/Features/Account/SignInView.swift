import AuthenticationServices
import SwiftUI

/// Shown until the user signs in with Apple.
struct SignInView: View {
    @Environment(AccountModel.self) private var account
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Sinew")
                    .font(.largeTitle.bold())
                Text("Sign in to start training.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            SignInWithAppleButton(.signIn, onRequest: account.configure, onCompletion: account.handle)
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 50)
            if let message = account.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(32)
    }
}

#Preview {
    SignInView()
        .environment(AccountModel(store: InMemoryAccountStore()))
}
