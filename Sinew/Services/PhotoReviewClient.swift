import Foundation
import SinewKit

/// Asks the Sinew API for AI notes on a check-in. See contract/README.md.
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

struct HTTPPhotoReviewClient: PhotoReviewService {
    let baseURL: URL
    let token: String
    var session: URLSession = .shared

    func review(_ request: PhotoReviewRequest) async throws -> PhotoReview {
        // Vision requests take longer than chat, and the server may retry once.
        let (status, data) = try await SinewAPI.post(
            baseURL.appending(path: "v1/photos/review"), body: request, token: token, timeout: 240, session: session
        )
        guard let status else { throw PhotoReviewServiceError.invalidResponse }
        guard status == 200 else {
            throw PhotoReviewServiceError.server(status: status, code: SinewAPI.errorCode(in: data))
        }
        do {
            return try JSONDecoder().decode(PhotoReview.self, from: data)
        } catch {
            throw PhotoReviewServiceError.invalidResponse
        }
    }
}
