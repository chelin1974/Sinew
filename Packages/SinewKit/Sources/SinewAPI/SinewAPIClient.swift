import Foundation
import HTTPTypes
import OpenAPIRuntime
import OpenAPIURLSession
import SinewKit

/// Why a call to the Sinew API failed, other than the network.
public enum SinewAPIError: Error, Equatable, Sendable {
    /// The API answered with an error status and, usually, the contract's error code.
    case server(status: Int, code: String?)
    /// The API's answer didn't match the contract, or held a value SinewKit doesn't know.
    case invalidResponse
}

/// The Sinew API, through the client generated from contract/openapi.yaml.
///
/// Requests and responses are SinewKit's domain types; `Mapping.swift` converts them to and
/// from the generated wire types. Network failures are thrown as they are (for example a
/// `URLError`), so the app can tell them apart from the server's answers.
public struct SinewAPIClient: Sendable {
    private let client: Client

    /// A client for the server at `serverURL`, sending `token` as the bearer token.
    /// `timeout` is how long a request may wait for the server.
    public init(serverURL: URL, token: String, timeout: TimeInterval) {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: configuration)
        self.init(serverURL: serverURL, token: token, transport: URLSessionTransport(configuration: .init(session: session)))
    }

    /// A client using any transport, for tests.
    public init(serverURL: URL, token: String, transport: any ClientTransport) {
        client = Client(serverURL: serverURL, transport: transport, middlewares: [BearerTokenMiddleware(token: token)])
    }

    /// `GET /health`: whether the server is up. Needs no token.
    public func health() async throws {
        let output = try await call { try await client.health() }
        switch output {
        case .ok: return
        case .undocumented(let status, _): throw SinewAPIError.server(status: status, code: nil)
        }
    }

    /// `POST /v1/connection/check`: whether the server accepts the token and can use Claude.
    public func checkConnection() async throws -> ConnectionCheck {
        let output = try await call { try await client.checkConnection() }
        switch output {
        case .ok(let ok): return try decode { try ConnectionCheck(ok.body.json) }
        case .unauthorized(let error): throw SinewAPIError.server(status: 401, code: try? error.body.json.error)
        case .undocumented(let status, _): throw SinewAPIError.server(status: status, code: nil)
        }
    }

    /// `POST /v1/coach/messages`: one turn of the coach chat.
    public func sendCoachMessage(_ request: CoachRequest) async throws -> CoachResponse {
        let output = try await call { try await client.sendCoachMessage(body: .json(Components.Schemas.CoachRequest(request))) }
        switch output {
        case .ok(let ok): return try decode { try CoachResponse(ok.body.json) }
        case .badRequest(let error): throw SinewAPIError.server(status: 400, code: try? error.body.json.error)
        case .unauthorized(let error): throw SinewAPIError.server(status: 401, code: try? error.body.json.error)
        case .contentTooLarge(let error): throw SinewAPIError.server(status: 413, code: try? error.body.json.error)
        case .badGateway(let error): throw SinewAPIError.server(status: 502, code: try? error.body.json.error)
        case .serviceUnavailable(let error): throw SinewAPIError.server(status: 503, code: try? error.body.json.error)
        case .undocumented(let status, _): throw SinewAPIError.server(status: status, code: nil)
        }
    }

    /// `POST /v1/photos/review`: AI notes on a check-in.
    public func reviewPhotos(_ request: PhotoReviewRequest) async throws -> PhotoReview {
        let output = try await call { try await client.reviewPhotos(body: .json(Components.Schemas.PhotoReviewRequest(request))) }
        switch output {
        case .ok(let ok): return try decode { try PhotoReview(ok.body.json) }
        case .badRequest(let error): throw SinewAPIError.server(status: 400, code: try? error.body.json.error)
        case .unauthorized(let error): throw SinewAPIError.server(status: 401, code: try? error.body.json.error)
        case .contentTooLarge(let error): throw SinewAPIError.server(status: 413, code: try? error.body.json.error)
        case .badGateway(let error): throw SinewAPIError.server(status: 502, code: try? error.body.json.error)
        case .serviceUnavailable(let error): throw SinewAPIError.server(status: 503, code: try? error.body.json.error)
        case .undocumented(let status, _): throw SinewAPIError.server(status: status, code: nil)
        }
    }

    /// `POST /v1/workouts/advice`: advice on rest, stretches and food after a workout.
    public func adviseAfterWorkout(_ request: WorkoutAdviceRequest) async throws -> WorkoutAdvice {
        let output = try await call { try await client.adviseAfterWorkout(body: .json(Components.Schemas.WorkoutAdviceRequest(request))) }
        switch output {
        case .ok(let ok): return try decode { try WorkoutAdvice(ok.body.json) }
        case .badRequest(let error): throw SinewAPIError.server(status: 400, code: try? error.body.json.error)
        case .unauthorized(let error): throw SinewAPIError.server(status: 401, code: try? error.body.json.error)
        case .contentTooLarge(let error): throw SinewAPIError.server(status: 413, code: try? error.body.json.error)
        case .badGateway(let error): throw SinewAPIError.server(status: 502, code: try? error.body.json.error)
        case .serviceUnavailable(let error): throw SinewAPIError.server(status: 503, code: try? error.body.json.error)
        case .undocumented(let status, _): throw SinewAPIError.server(status: status, code: nil)
        }
    }

    /// Unwraps the generated client's errors: a response that doesn't match the contract becomes
    /// `invalidResponse`; anything else, such as a network failure, is thrown as it was.
    private func call<Output>(_ operation: () async throws -> Output) async throws -> Output {
        do {
            return try await operation()
        } catch let error as ClientError {
            if error.underlyingError is DecodingError { throw SinewAPIError.invalidResponse }
            throw error.underlyingError
        }
    }

    private func decode<Value>(_ convert: () throws -> Value) throws -> Value {
        do {
            return try convert()
        } catch {
            throw SinewAPIError.invalidResponse
        }
    }
}

/// Sends the app's bearer token with every request.
struct BearerTokenMiddleware: ClientMiddleware {
    let token: String

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        request.headerFields[.authorization] = "Bearer \(token)"
        return try await next(request, body, baseURL)
    }
}
