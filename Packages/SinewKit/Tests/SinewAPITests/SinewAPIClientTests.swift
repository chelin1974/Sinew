import Foundation
import HTTPTypes
import OpenAPIRuntime
import SinewKit
import Testing
@testable import SinewAPI

/// Files in the repository's `contract/` folder.
private enum Contract {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // SinewAPITests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // SinewKit
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("contract")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }
}

/// Stands in for the server: records each request and answers with a canned response.
private final class FakeTransport: ClientTransport, @unchecked Sendable {
    struct Sent {
        let request: HTTPRequest
        let body: Data
    }

    private let lock = NSLock()
    private var _sent: [Sent] = []
    private let answer: @Sendable () throws -> (HTTPResponse, Data)

    init(status: HTTPResponse.Status, json: Data) {
        answer = {
            var response = HTTPResponse(status: status)
            response.headerFields[.contentType] = "application/json"
            return (response, json)
        }
    }

    init(error: any Error) {
        answer = { throw error }
    }

    var sent: [Sent] { lock.withLock { _sent } }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let data = if let body { try await Data(collecting: body, upTo: 20_000_000) } else { Data() }
        lock.withLock { _sent.append(Sent(request: request, body: data)) }
        let (response, json) = try answer()
        return (response, HTTPBody(json))
    }
}

private let serverURL = URL(string: "https://sinew.example")!

private func client(_ transport: FakeTransport) -> SinewAPIClient {
    SinewAPIClient(serverURL: serverURL, token: "secret-token", transport: transport)
}

/// JSON as Foundation objects, without nulls: the generated encoder leaves nil values out.
private func json(_ data: Data) throws -> NSObject {
    func dropNulls(_ value: Any) -> Any {
        switch value {
        case let dictionary as [String: Any]:
            dictionary.filter { !($0.value is NSNull) }.mapValues(dropNulls)
        case let array as [Any]:
            array.map(dropNulls)
        default:
            value
        }
    }
    return dropNulls(try JSONSerialization.jsonObject(with: data)) as! NSObject
}

private func errorJSON(_ code: String) -> Data {
    Data(#"{"error": "\#(code)", "message": "Something."}"#.utf8)
}

@Suite("Sinew API client")
struct SinewAPIClientTests {
    private let coachRequest: CoachRequest
    private let photoRequest: PhotoReviewRequest
    private let adviceRequest: WorkoutAdviceRequest

    init() throws {
        coachRequest = try JSONDecoder().decode(CoachRequest.self, from: Contract.data("coach-request.example.json"))
        photoRequest = try JSONDecoder().decode(PhotoReviewRequest.self, from: Contract.data("photo-review-request.example.json"))
        adviceRequest = try JSONDecoder().decode(WorkoutAdviceRequest.self, from: Contract.data("workout-advice-request.example.json"))
    }

    @Test func sendsTheCoachRequestAsTheContractDescribes() async throws {
        let transport = FakeTransport(status: .ok, json: try Contract.data("coach-response.example.json"))
        _ = try await client(transport).sendCoachMessage(coachRequest)

        let sent = try #require(transport.sent.first)
        #expect(sent.request.method == .post)
        #expect(sent.request.path == "/v1/coach/messages")
        #expect(sent.request.headerFields[.authorization] == "Bearer secret-token")
        #expect(sent.request.headerFields[.contentType]?.hasPrefix("application/json") == true)
        #expect(try json(sent.body) == json(Contract.data("coach-request.example.json")))
    }

    @Test func readsEveryActionAndMemoryChange() async throws {
        let example = try Contract.data("coach-response.example.json")
        let response = try await client(FakeTransport(status: .ok, json: example)).sendCoachMessage(coachRequest)
        // The generated types and the mapping agree with SinewKit's own decoding of the example.
        #expect(response == (try JSONDecoder().decode(CoachResponse.self, from: example)))
        guard case .reply(_, let proposals, let memory) = response else { Issue.record("Expected a reply"); return }
        #expect(proposals.map(\.action.kind) == CoachAction.Kind.allCases)
        #expect(memory.count == 2)
    }

    @Test func readsRedFlags() async throws {
        let example = try Contract.data("coach-red-flag-response.example.json")
        let response = try await client(FakeTransport(status: .ok, json: example)).sendCoachMessage(coachRequest)
        #expect(response == (try JSONDecoder().decode(CoachResponse.self, from: example)))
    }

    @Test(arguments: [
        (HTTPResponse.Status.serviceUnavailable, "coach_busy"),
        (.badGateway, "coach_unavailable"),
        (.unauthorized, "unauthorized"),
        (.badRequest, "invalid_request"),
        (.contentTooLarge, "too_large"),
    ])
    func turnsErrorResponsesIntoStatusAndCode(_ status: HTTPResponse.Status, _ code: String) async throws {
        let transport = FakeTransport(status: status, json: errorJSON(code))
        await #expect(throws: SinewAPIError.server(status: status.code, code: code)) {
            try await client(transport).sendCoachMessage(coachRequest)
        }
    }

    @Test func undocumentedStatusesHaveNoCode() async throws {
        let transport = FakeTransport(status: .internalServerError, json: errorJSON("internal"))
        await #expect(throws: SinewAPIError.server(status: 500, code: nil)) {
            try await client(transport).sendCoachMessage(coachRequest)
        }
    }

    @Test func answersThatBreakTheContractAreInvalid() async throws {
        let unknownAction = Data(#"{"status": "ok", "reply": "Hi", "proposals": [{"id": "x", "action": {"type": "delete_everything"}}], "memory": []}"#.utf8)
        await #expect(throws: SinewAPIError.invalidResponse) {
            try await client(FakeTransport(status: .ok, json: unknownAction)).sendCoachMessage(coachRequest)
        }
        let missingMemory = Data(#"{"status": "ok", "reply": "Hi", "proposals": []}"#.utf8)
        await #expect(throws: SinewAPIError.invalidResponse) {
            try await client(FakeTransport(status: .ok, json: missingMemory)).sendCoachMessage(coachRequest)
        }
    }

    @Test func passesNetworkFailuresOnAsTheyAre() async throws {
        let transport = FakeTransport(error: URLError(.notConnectedToInternet))
        await #expect(throws: URLError(.notConnectedToInternet)) {
            try await client(transport).sendCoachMessage(coachRequest)
        }
    }

    @Test func sendsThePhotoReviewRequestAsTheContractDescribes() async throws {
        let example = try Contract.data("photo-review-response.example.json")
        let transport = FakeTransport(status: .ok, json: example)
        let review = try await client(transport).reviewPhotos(photoRequest)

        let sent = try #require(transport.sent.first)
        #expect(sent.request.path == "/v1/photos/review")
        #expect(sent.request.headerFields[.authorization] == "Bearer secret-token")
        #expect(try json(sent.body) == json(Contract.data("photo-review-request.example.json")))
        #expect(review == (try JSONDecoder().decode(PhotoReview.self, from: example)))
    }

    @Test func readsAnUnclearReview() async throws {
        let example = try Contract.data("photo-review-unclear-response.example.json")
        let review = try await client(FakeTransport(status: .ok, json: example)).reviewPhotos(photoRequest)
        #expect(review.outcome == .unclear)
        #expect(review.photoIssues == [.lighting, .poseMismatch])
    }

    @Test func reviewErrorsKeepTheirCodes() async throws {
        let transport = FakeTransport(status: .serviceUnavailable, json: errorJSON("review_busy"))
        await #expect(throws: SinewAPIError.server(status: 503, code: "review_busy")) {
            try await client(transport).reviewPhotos(photoRequest)
        }
    }

    @Test func checksHealthWithoutABody() async throws {
        let transport = FakeTransport(status: .ok, json: Data(#"{"status": "ok"}"#.utf8))
        try await client(transport).health()
        let sent = try #require(transport.sent.first)
        #expect(sent.request.method == .get)
        #expect(sent.request.path == "/health")
    }

    @Test func aHealthCheckThatIsntOKThrowsItsStatus() async throws {
        let transport = FakeTransport(status: .notFound, json: Data("{}".utf8))
        await #expect(throws: SinewAPIError.server(status: 404, code: nil)) {
            try await client(transport).health()
        }
    }

    @Test func checksTheConnectionWithTheToken() async throws {
        let example = try Contract.data("connection-check-response.example.json")
        let transport = FakeTransport(status: .ok, json: example)
        let check = try await client(transport).checkConnection()

        let sent = try #require(transport.sent.first)
        #expect(sent.request.method == .post)
        #expect(sent.request.path == "/v1/connection/check")
        #expect(sent.request.headerFields[.authorization] == "Bearer secret-token")
        #expect(check == ConnectionCheck(claude: .ok, model: "claude-opus-5-5"))
        #expect(check == (try JSONDecoder().decode(ConnectionCheck.self, from: example)))
    }

    @Test func readsEveryClaudeStatus() async throws {
        for status in ConnectionCheck.Claude.allCases {
            let body = Data(#"{"claude": "\#(status.rawValue)", "model": "claude-opus-5-5"}"#.utf8)
            let check = try await client(FakeTransport(status: .ok, json: body)).checkConnection()
            #expect(check.claude == status)
        }
    }

    @Test func aWrongTokenIsA401() async throws {
        let transport = FakeTransport(status: .unauthorized, json: errorJSON("unauthorized"))
        await #expect(throws: SinewAPIError.server(status: 401, code: "unauthorized")) {
            try await client(transport).checkConnection()
        }
    }

    @Test func anOlderServerWithoutTheCheckIsA404() async throws {
        let transport = FakeTransport(status: .notFound, json: errorJSON("not_found"))
        await #expect(throws: SinewAPIError.server(status: 404, code: nil)) {
            try await client(transport).checkConnection()
        }
    }

    @Test func sendsTheAdviceRequestAsTheContractDescribes() async throws {
        let example = try Contract.data("workout-advice-response.example.json")
        let transport = FakeTransport(status: .ok, json: example)
        let advice = try await client(transport).adviseAfterWorkout(adviceRequest)

        let sent = try #require(transport.sent.first)
        #expect(sent.request.path == "/v1/workouts/advice")
        #expect(sent.request.headerFields[.authorization] == "Bearer secret-token")
        #expect(try json(sent.body) == json(Contract.data("workout-advice-request.example.json")))
        #expect(advice == (try JSONDecoder().decode(WorkoutAdvice.self, from: example)))
        #expect(advice.nextSession.intensity == .asPlanned)
        #expect(advice.stretches.count == 3)
    }

    @Test func adviceErrorsKeepTheirCodes() async throws {
        let transport = FakeTransport(status: .badGateway, json: errorJSON("advice_unavailable"))
        await #expect(throws: SinewAPIError.server(status: 502, code: "advice_unavailable")) {
            try await client(transport).adviseAfterWorkout(adviceRequest)
        }
    }
}
