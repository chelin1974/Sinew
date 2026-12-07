import Foundation
import Security
import SinewKit

/// Sends a chat turn to the Sinew API.
protocol CoachService: Sendable {
    func send(_ request: CoachRequest) async throws -> CoachResponse
}

enum CoachServiceError: Error, Equatable {
    /// The API answered with an error status.
    case server(status: Int, code: String?)
    /// The API's answer couldn't be read.
    case invalidResponse

    /// What to tell the user.
    var message: String {
        switch self {
        case .server(_, "coach_busy"):
            "The coach is busy right now. Try again in a moment."
        case .server(401, _):
            "The coach server didn't accept this app's token. Check the coach server settings."
        case .server(400, _):
            "The coach couldn't read that message."
        case .server:
            "The coach couldn't answer just now. Try again shortly."
        case .invalidResponse:
            "The coach sent something this version of Sinew can't read."
        }
    }
}

/// Talks to the Sinew API over HTTPS. See contract/README.md.
struct HTTPCoachClient: CoachService {
    let baseURL: URL
    let token: String
    var session: URLSession = .shared

    func send(_ request: CoachRequest) async throws -> CoachResponse {
        var urlRequest = URLRequest(url: baseURL.appending(path: "v1/coach/messages"))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 90
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response) = try await session.data(for: urlRequest)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw CoachServiceError.invalidResponse }
        guard status == 200 else {
            let body = try? JSONDecoder().decode(CoachErrorBody.self, from: data)
            throw CoachServiceError.server(status: status, code: body?.error)
        }
        do {
            return try JSONDecoder().decode(CoachResponse.self, from: data)
        } catch {
            throw CoachServiceError.invalidResponse
        }
    }
}

/// Where the coach server is. A stopgap until accounts with Sign in with Apple exist
/// (docs/SPEC.md section 6.2): the URL is kept in user defaults and the token in the keychain.
struct CoachServerSettings: Equatable {
    var url: URL
    var token: String

    private static let urlKey = "coachServerURL"
    private static let tokenAccount = "coach-server-token"

    static func load(defaults: UserDefaults = .standard) -> CoachServerSettings? {
        guard let string = defaults.string(forKey: urlKey), let url = URL(string: string),
              let token = Keychain.read(account: tokenAccount), !token.isEmpty
        else { return nil }
        return CoachServerSettings(url: url, token: token)
    }

    static func save(_ settings: CoachServerSettings?, defaults: UserDefaults = .standard) {
        defaults.set(settings?.url.absoluteString, forKey: urlKey)
        Keychain.write(settings?.token, account: tokenAccount)
    }

    /// Accepts `https://` addresses, and `http://` only for this computer (the simulator).
    static func validURL(_ string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), let host = url.host(), !host.isEmpty
        else { return nil }
        if scheme == "https" { return url }
        if scheme == "http", ["localhost", "127.0.0.1"].contains(host) { return url }
        return nil
    }

    var client: HTTPCoachClient { HTTPCoachClient(baseURL: url, token: token) }
}

/// Generic passwords in this app's keychain, readable after the first unlock.
enum Keychain {
    private static let service = "com.chelin1974.sinew"

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Saves `value`, or deletes the item when `value` is nil.
    static func write(_ value: String?, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard let value else { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
