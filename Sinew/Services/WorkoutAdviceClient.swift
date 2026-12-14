import Foundation
import SinewAPI
import SinewKit

/// Asks the Sinew API for advice after a workout. See contract/openapi.yaml.
protocol WorkoutAdviceService: Sendable {
    func advise(_ request: WorkoutAdviceRequest) async throws -> WorkoutAdvice
}

enum WorkoutAdviceServiceError: Error, Equatable {
    /// The API answered with an error status.
    case server(status: Int, code: String?)
    /// The API's answer couldn't be read.
    case invalidResponse
}

/// What to tell the user when advice couldn't be loaded.
func workoutAdviceMessage(for error: any Error) -> String {
    switch error {
    case WorkoutAdviceServiceError.server(_, "advice_busy"):
        "Your coach is busy right now. Try again in a moment."
    case WorkoutAdviceServiceError.server(401, _):
        "The Sinew server didn't accept this app's token. Check the coach server settings."
    case WorkoutAdviceServiceError.server(404, _):
        "The Sinew server is an older version without workout advice. Deploy the latest backend."
    case WorkoutAdviceServiceError.server:
        "The advice couldn't be written just now. Try again shortly."
    case WorkoutAdviceServiceError.invalidResponse:
        "The server sent something this version of Sinew can't read."
    default:
        "Couldn't reach the Sinew server. Check your connection and try again."
    }
}

/// Asks the Sinew API through the client generated from contract/openapi.yaml.
struct HTTPWorkoutAdviceClient: WorkoutAdviceService {
    let client: SinewAPIClient

    init(baseURL: URL, token: String) {
        // The server may ask Claude twice when the first draft breaks a rule.
        client = SinewAPIClient(serverURL: baseURL, token: token, timeout: 120)
    }

    func advise(_ request: WorkoutAdviceRequest) async throws -> WorkoutAdvice {
        do {
            return try await client.adviseAfterWorkout(request)
        } catch SinewAPIError.server(let status, let code) {
            throw WorkoutAdviceServiceError.server(status: status, code: code)
        } catch SinewAPIError.invalidResponse {
            throw WorkoutAdviceServiceError.invalidResponse
        }
    }
}
