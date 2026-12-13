import Foundation

/// `POST /v1/connection/check`: the server accepted the app's token, and says whether it can use
/// Claude. For the connection test in the coach server settings.
public struct ConnectionCheck: Codable, Sendable, Hashable {
    public enum Claude: String, Codable, Sendable, Hashable, CaseIterable {
        /// The key works and the coach's model is available.
        case ok
        /// The server has no Claude key.
        case noKey = "no_key"
        /// Claude didn't accept the server's key.
        case keyRejected = "key_rejected"
        /// The key works, but can't use the coach's model.
        case modelUnavailable = "model_unavailable"
        /// Claude couldn't be reached, or had an error.
        case unreachable
    }

    public var claude: Claude
    /// The model the coach uses.
    public var model: String

    public init(claude: Claude, model: String) {
        self.claude = claude
        self.model = model
    }
}
