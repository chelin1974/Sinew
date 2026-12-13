import Foundation
import SinewAPI
import SinewKit

/// The calls the connection test makes. `SinewAPIClient` in the app, a fake in tests.
protocol CoachConnectionChecking: Sendable {
    func health() async throws
    func checkConnection() async throws -> ConnectionCheck
}

extension SinewAPIClient: CoachConnectionChecking {}

/// Tests the coach server settings one step at a time: can the phone reach the server, does the
/// server accept the token, and can the server use Claude. Each step says what to fix.
struct CoachConnectionReport: Equatable, Sendable {
    enum Step: String, CaseIterable, Identifiable, Sendable {
        case server, token, claude

        var id: Self { self }

        var title: String {
            switch self {
            case .server: "Server"
            case .token: "API token"
            case .claude: "Claude"
            }
        }
    }

    enum Outcome: Equatable, Sendable {
        case passed, failed, notChecked
    }

    struct Result: Equatable, Identifiable, Sendable {
        let step: Step
        let outcome: Outcome
        let detail: String

        var id: Step { step }
    }

    let results: [Result]

    var passed: Bool { results.allSatisfy { $0.outcome == .passed } }

    /// Tests the server at `url` with `token`, waiting at most 15 seconds for each answer.
    static func run(url: URL, token: String) async -> CoachConnectionReport {
        await run(using: SinewAPIClient(serverURL: url, token: token, timeout: 15), host: url.host() ?? url.absoluteString)
    }

    static func run(using client: any CoachConnectionChecking, host: String) async -> CoachConnectionReport {
        do {
            try await client.health()
        } catch {
            return CoachConnectionReport(results: [
                Result(step: .server, outcome: .failed, detail: serverProblem(error, host: host)),
                Result(step: .token, outcome: .notChecked, detail: "Not checked: the server couldn't be reached."),
                Result(step: .claude, outcome: .notChecked, detail: "Not checked: the server couldn't be reached."),
            ])
        }
        let server = Result(step: .server, outcome: .passed, detail: "Reached the Sinew server at \(host).")

        let check: ConnectionCheck
        do {
            check = try await client.checkConnection()
        } catch {
            return CoachConnectionReport(results: [
                server,
                Result(step: .token, outcome: .failed, detail: tokenProblem(error)),
                Result(step: .claude, outcome: .notChecked, detail: "Not checked: the token wasn't accepted."),
            ])
        }
        return CoachConnectionReport(results: [
            server,
            Result(step: .token, outcome: .passed, detail: "The server accepted this token."),
            Result(step: .claude, outcome: check.claude == .ok ? .passed : .failed, detail: claudeDetail(check)),
        ])
    }

    static func serverProblem(_ error: any Error, host: String) -> String {
        switch error {
        case let error as URLError:
            switch error.code {
            case .cannotFindHost, .dnsLookupFailed:
                "Couldn't find \(host). Check the address, and that Tailscale is on if you use it."
            case .cannotConnectToHost:
                "\(host) didn't answer. Check that the server is running and that the port is right."
            case .timedOut:
                "\(host) took too long to answer. Check that the server is running and reachable from this phone."
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                "This phone is offline."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
                "Couldn't make a secure connection to \(host). Check the HTTPS setup, for example tailscale serve."
            case .appTransportSecurityRequiresSecureConnection:
                "Use an https:// address on a phone."
            default:
                "Couldn't reach \(host): \(error.localizedDescription)"
            }
        case SinewAPIError.server(let status, _):
            "Something at \(host) answered with status \(status), but it isn't the Sinew server. Check the address and port."
        case SinewAPIError.invalidResponse:
            "Something at \(host) answered, but it isn't the Sinew server. Check the address and port."
        default:
            "Couldn't reach \(host): \(error.localizedDescription)"
        }
    }

    static func tokenProblem(_ error: any Error) -> String {
        switch error {
        case SinewAPIError.server(401, _):
            "The server didn't accept this token. It must match SINEW_API_TOKEN in the server's .env."
        case SinewAPIError.server(404, _), SinewAPIError.server(405, _):
            "The server is an older version without the connection test. Deploy the latest backend and try again."
        case SinewAPIError.server(let status, _):
            "The server answered with status \(status)."
        case SinewAPIError.invalidResponse:
            "The server's answer couldn't be read. Deploy the latest backend and try again."
        default:
            "The server stopped answering: \(error.localizedDescription)"
        }
    }

    static func claudeDetail(_ check: ConnectionCheck) -> String {
        switch check.claude {
        case .ok:
            "The server's Claude key works with \(check.model)."
        case .noKey:
            "The server has no Claude key. Put ANTHROPIC_API_KEY in its .env and redeploy."
        case .keyRejected:
            "Claude didn't accept the server's key. Check ANTHROPIC_API_KEY in its .env, then redeploy."
        case .modelUnavailable:
            "The server's key works, but can't use \(check.model). Check the key's organization and workspace in the Claude Console."
        case .unreachable:
            "The server couldn't reach Claude. Check the server's internet connection, or try again in a moment."
        }
    }
}
