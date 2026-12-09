import Foundation

/// A Codable value saved as a JSON file in Application Support, on the device only.
struct PersistedFile<Value: Codable> {
    /// Where to save. `nil` keeps nothing on disk (previews and tests).
    let url: URL?
    var protection: Data.WritingOptions = .completeFileProtectionUntilFirstUserAuthentication

    /// `name` in Application Support, or nil if that folder can't be created.
    static func applicationSupport(_ name: String) -> URL? {
        try? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(name)
    }

    /// The saved value, or nil if there's none. An unreadable file is moved aside to
    /// `<name>.unreadable` for diagnosis rather than overwritten by the next save.
    func load() -> Value? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            let backup = url.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            return nil
        }
    }

    func save(_ value: Value) {
        guard let url else { return }
        do {
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, protection])
        } catch {
            assertionFailure("Could not save \(url.lastPathComponent): \(error)")
        }
    }

    func delete() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
