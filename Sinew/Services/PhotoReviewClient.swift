import Foundation
import SinewAPI
import SinewKit

/// Asks the Sinew API for AI notes on a check-in. See contract/openapi.yaml.
protocol PhotoReviewService: Sendable {
    func review(_ request: PhotoReviewRequest) async throws -> PhotoReview
}

enum PhotoReviewServiceError: Error, Equatable {
    /// The API answered with an error status.
    case server(status: Int, code: String?)
    /// The API's answer couldn't be read.
    case invalidResponse

    /// What to tell the user.
    var message: String {
        switch self {
        case .server(_, "review_busy"):
            "Photo reviews are busy right now. Try again in a moment."
        case .server(401, _):
            "The Sinew server didn't accept this app's token. Check the coach server settings."
        case .server(413, _), .server(400, _):
            "The server couldn't read these photos."
        case .server:
            "The review couldn't be done just now. Try again shortly."
        case .invalidResponse:
            "The server sent something this version of Sinew can't read."
        }
    }
}

/// Asks the Sinew API through the client generated from contract/openapi.yaml.
struct HTTPPhotoReviewClient: PhotoReviewService {
    let client: SinewAPIClient

    init(baseURL: URL, token: String) {
        // Vision requests take longer than chat, and the server may retry once.
        client = SinewAPIClient(serverURL: baseURL, token: token, timeout: 240)
    }

    func review(_ request: PhotoReviewRequest) async throws -> PhotoReview {
        do {
            return try await client.reviewPhotos(request)
        } catch SinewAPIError.server(let status, let code) {
            throw PhotoReviewServiceError.server(status: status, code: code)
        } catch SinewAPIError.invalidResponse {
            throw PhotoReviewServiceError.invalidResponse
        }
    }
}
