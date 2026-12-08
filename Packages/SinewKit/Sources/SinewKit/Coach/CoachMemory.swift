import Foundation

/// Something the coach remembers about the user: a preference, their schedule, what works for them.
///
/// Notes are kept on the phone and sent with every coach request. The coach saves and
/// forgets them on its own; the user can see and delete them in Profile.
public struct CoachNote: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var text: String

    public init(id: UUID = UUID(), text: String) {
        self.id = id
        self.text = text
    }

    /// The longest note the coach can save.
    public static let maxLength = 200
    /// How many notes are kept. Saving one more drops the oldest.
    public static let maxCount = 30
}

/// A change the coach made to its notes in one reply. Applied without asking the user,
/// who sees it under the reply.
public enum CoachMemoryChange: Codable, Sendable, Hashable {
    case save(text: String)
    case forget(noteID: UUID)

    private enum CodingKeys: String, CodingKey {
        case type, text
        case noteID = "note_id"
    }

    private enum Kind: String, Codable {
        case save = "save_note"
        case forget = "forget_note"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .save: self = .save(text: try container.decode(String.self, forKey: .text))
        case .forget: self = .forget(noteID: try container.decode(UUID.self, forKey: .noteID))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .save(let text):
            try container.encode(Kind.save, forKey: .type)
            try container.encode(text, forKey: .text)
        case .forget(let noteID):
            try container.encode(Kind.forget, forKey: .type)
            try container.encode(noteID, forKey: .noteID)
        }
    }

    /// What applying a change did, for showing under the coach's reply.
    public enum Outcome: Codable, Sendable, Hashable {
        case saved(CoachNote)
        case forgot(CoachNote)
    }

    /// Applies the change to `notes`. Returns nil if it changed nothing: an empty or
    /// repeated note, or one that's already been forgotten.
    public func apply(to notes: inout [CoachNote]) -> Outcome? {
        switch self {
        case .save(let text):
            let tidied = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(CoachNote.maxLength))
            guard !tidied.isEmpty,
                  !notes.contains(where: { $0.text.caseInsensitiveCompare(tidied) == .orderedSame })
            else { return nil }
            let note = CoachNote(text: tidied)
            notes.append(note)
            if notes.count > CoachNote.maxCount {
                notes.removeFirst(notes.count - CoachNote.maxCount)
            }
            return .saved(note)

        case .forget(let noteID):
            guard let index = notes.firstIndex(where: { $0.id == noteID }) else { return nil }
            return .forgot(notes.remove(at: index))
        }
    }
}
