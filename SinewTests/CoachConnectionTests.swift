import Foundation
import SinewAPI
import SinewKit
import Testing
@testable import Sinew

/// Answers the connection test's two calls with canned results, and counts them.
private actor FakeChecker: CoachConnectionChecking {
    let healthError: (any Error)?
    let check: Result<ConnectionCheck, any Error>
    private(set) var checks = 0

    init(healthError: (any Error)? = nil, check: Result<ConnectionCheck, any Error> = .success(.init(claude: .ok, model: "claude-opus-5-5"))) {
        self.healthError = healthError
        self.check = check
    }

    func health() async throws {
        if let healthError { throw healthError }
    }

    func checkConnection() async throws -> ConnectionCheck {
        checks += 1
        return try check.get()
    }
}

private func outcomes(_ report: CoachConnectionReport) -> [CoachConnectionReport.Outcome] {
    report.results.map { $0.outcome }
}

@Suite("Coach connection test")
struct CoachConnectionTests {
    @Test func passesWhenEverythingWorks() async {
        let report = await CoachConnectionReport.run(using: FakeChecker(), host: "mini.example.ts.net")
        #expect(report.passed)
        #expect(report.results.map { $0.step } == [.server, .token, .claude])
        #expect(report.results[0].detail == "Reached the Sinew server at mini.example.ts.net.")
        #expect(report.results[2].detail == "The server's Claude key works with claude-opus-5-5.")
    }

    @Test func anUnreachableServerSkipsTheOtherSteps() async {
        let checker = FakeChecker(healthError: URLError(.cannotConnectToHost))
        let report = await CoachConnectionReport.run(using: checker, host: "mini.example.ts.net")
        #expect(!report.passed)
        #expect(outcomes(report) == [.failed, .notChecked, .notChecked])
        #expect(report.results[0].detail.contains("didn't answer"))
        #expect(await checker.checks == 0)
    }

    @Test(arguments: [
        (URLError.Code.cannotFindHost, "Couldn't find"),
        (.timedOut, "took too long"),
        (.notConnectedToInternet, "offline"),
        (.serverCertificateUntrusted, "secure connection"),
        (.appTransportSecurityRequiresSecureConnection, "https://"),
    ])
    func explainsNetworkProblems(code: URLError.Code, phrase: String) {
        #expect(CoachConnectionReport.serverProblem(URLError(code), host: "mini").contains(phrase))
    }

    @Test func somethingElseAtTheAddressIsntTheSinewServer() {
        #expect(CoachConnectionReport.serverProblem(SinewAPIError.server(status: 404, code: nil), host: "mini")
            .contains("isn't the Sinew server"))
        #expect(CoachConnectionReport.serverProblem(SinewAPIError.invalidResponse, host: "mini")
            .contains("isn't the Sinew server"))
    }

    @Test func aWrongTokenSaysWhereTheRightOneIs() async {
        let checker = FakeChecker(check: .failure(SinewAPIError.server(status: 401, code: "unauthorized")))
        let report = await CoachConnectionReport.run(using: checker, host: "mini")
        #expect(outcomes(report) == [.passed, .failed, .notChecked])
        #expect(report.results[1].detail.contains("SINEW_API_TOKEN"))
    }

    @Test func anOlderServerNeedsRedeploying() async {
        let checker = FakeChecker(check: .failure(SinewAPIError.server(status: 404, code: nil)))
        let report = await CoachConnectionReport.run(using: checker, host: "mini")
        #expect(report.results[1].detail.contains("older version"))
    }

    @Test(arguments: [
        (ConnectionCheck.Claude.noKey, "no Claude key"),
        (.keyRejected, "didn't accept the server's key"),
        (.modelUnavailable, "can't use claude-opus-5-5"),
        (.unreachable, "couldn't reach Claude"),
    ])
    func explainsClaudeProblems(status: ConnectionCheck.Claude, phrase: String) async {
        let checker = FakeChecker(check: .success(ConnectionCheck(claude: status, model: "claude-opus-5-5")))
        let report = await CoachConnectionReport.run(using: checker, host: "mini")
        #expect(outcomes(report) == [.passed, .passed, .failed])
        #expect(report.results[2].detail.contains(phrase))
    }
}
