import Foundation

/// What the Apple Watch asks the iPhone to do in the session running there.
public enum WatchSessionCommand: Codable, Sendable, Hashable {
    /// Do this exercise next: the session's entry, from `WatchSessionSnapshot.Choice.id`.
    case doNext(UUID)

    /// The message key.
    public static let messageKey = "command"

    public var messageValue: Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    /// The command in a received message, or nil when the message isn't a command.
    public static func command(in message: [String: Any]) -> WatchSessionCommand? {
        guard let data = message[messageKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSessionCommand.self, from: data)
    }
}
