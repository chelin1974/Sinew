import AuthenticationServices
import Foundation
import Observation
import Security

/// Whether the user is signed in with Apple. The app is locked until they are.
///
/// For now this is on-device only: the Apple user ID is kept in the Keychain and
/// checked with Apple on each launch. The server `auth` service (docs/SPEC.md) will
/// later verify the identity token and issue its own session.
@MainActor
@Observable
final class AccountModel {
    enum Status: Equatable {
        /// Checking a saved sign-in with Apple.
        case checking
        case signedOut
        case signedIn(userID: String)
    }

    private(set) var status: Status
    private(set) var errorMessage: String?

    @ObservationIgnored private let store: AccountStore
    @ObservationIgnored private var revocationTask: Task<Void, Never>?

    init(store: AccountStore = KeychainAccountStore()) {
        self.store = store
        status = store.userID == nil ? .signedOut : .checking
    }

    var isSignedIn: Bool {
        if case .signedIn = status { return true }
        return false
    }

    /// Confirms a saved sign-in is still valid, and signs out if the user stops
    /// using Apple sign-in for Sinew in Settings.
    func start() async {
        if revocationTask == nil {
            revocationTask = Task { [weak self] in
                let revoked = NotificationCenter.default.notifications(
                    named: ASAuthorizationAppleIDProvider.credentialRevokedNotification
                )
                for await _ in revoked {
                    self?.signOut()
                }
            }
        }

        guard let userID = store.userID else {
            status = .signedOut
            return
        }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: userID)
        switch state {
        case .authorized:
            status = .signedIn(userID: userID)
        case .revoked, .notFound:
            signOut()
        default:
            // Offline or Apple couldn't answer: trust the saved sign-in rather than lock the user out.
            status = .signedIn(userID: userID)
        }
    }

    /// Asks for nothing beyond the Apple user ID.
    func configure(_ request: ASAuthorizationAppleIDRequest) {
        request.requestedScopes = []
        errorMessage = nil
    }

    func handle(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                errorMessage = "Sign in didn't work. Please try again."
                return
            }
            store.userID = credential.user
            status = .signedIn(userID: credential.user)
            errorMessage = nil
        case .failure(let error as ASAuthorizationError) where error.code == .canceled:
            errorMessage = nil
        case .failure:
            errorMessage = "Sign in didn't work. Please try again."
        }
    }

    func signOut() {
        store.userID = nil
        status = .signedOut
    }
}

/// Where the signed-in Apple user ID is kept.
protocol AccountStore: AnyObject {
    var userID: String? { get set }
}

/// Keeps the Apple user ID in the Keychain, on this device only.
final class KeychainAccountStore: AccountStore {
    private let service: String
    private let account = "appleUserID"

    init(service: String = Bundle.main.bundleIdentifier ?? "Sinew") {
        self.service = service
    }

    var userID: String? {
        get {
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            SecItemDelete(baseQuery as CFDictionary)
            guard let newValue else { return }
            var item = baseQuery
            item[kSecValueData as String] = Data(newValue.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Previews and tests: nothing saved.
final class InMemoryAccountStore: AccountStore {
    var userID: String?

    init(userID: String? = nil) {
        self.userID = userID
    }
}
