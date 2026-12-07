import Foundation

/// A symptom that stops training at once and shows advice to seek care. See docs/SPEC.md section 5.
public struct RedFlag: Codable, Sendable, Hashable, Identifiable {
    public enum Urgency: String, Codable, Sendable, Hashable {
        /// Call the local emergency number.
        case emergency
        /// See a doctor today; don't train.
        case urgent
    }

    public let id: String
    public let title: String
    public let urgency: Urgency
    public let advice: String
    public let patterns: [String]

    public init(id: String, title: String, urgency: Urgency, advice: String, patterns: [String] = []) {
        self.id = id
        self.title = title
        self.urgency = urgency
        self.advice = advice
        self.patterns = patterns
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, urgency, advice, patterns
    }

    // Responses from the API leave out the patterns.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        urgency = try container.decode(Urgency.self, forKey: .urgency)
        advice = try container.decode(String.self, forKey: .advice)
        patterns = try container.decodeIfPresent([String].self, forKey: .patterns) ?? []
    }
}

/// The deterministic red-flag check that runs on every health input before any AI step.
///
/// The rules live in `red-flags.json`, which the backend also loads, so the app's offline
/// check and the server's check always agree. Matching errs on the side of caution: a hit
/// is shown to the user with an option to say it doesn't apply to them now.
// Unchecked because NSRegularExpression isn't marked Sendable, though it's immutable and
// documented as safe to share between threads. Every stored property is a `let`.
public final class RedFlagGate: @unchecked Sendable {
    public let flags: [RedFlag]
    private let compiled: [(flag: RedFlag, expressions: [NSRegularExpression])]

    public enum LoadError: Error, Equatable {
        case missingResource
        case invalidPattern(flag: String, pattern: String)
    }

    private struct File: Decodable {
        let flags: [RedFlag]
    }

    public init(flags: [RedFlag]) throws {
        self.flags = flags
        compiled = try flags.map { flag in
            let expressions = try flag.patterns.map { pattern in
                do {
                    return try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
                } catch {
                    throw LoadError.invalidPattern(flag: flag.id, pattern: pattern)
                }
            }
            return (flag, expressions)
        }
    }

    public convenience init(data: Data) throws {
        try self.init(flags: JSONDecoder().decode(File.self, from: data).flags)
    }

    /// The rules bundled with SinewKit.
    public static func bundled() throws -> RedFlagGate {
        guard let url = Bundle.module.url(forResource: "red-flags", withExtension: "json") else {
            throw LoadError.missingResource
        }
        return try RedFlagGate(data: Data(contentsOf: url))
    }

    /// Every flag that `text` raises, in the order the rules list them. Empty means it's safe to continue.
    public func check(_ text: String) -> [RedFlag] {
        let normalised = Self.normalise(text)
        let range = NSRange(normalised.startIndex..., in: normalised)
        return compiled
            .filter { entry in
                entry.expressions.contains { $0.firstMatch(in: normalised, range: range) != nil }
            }
            .map(\.flag)
    }

    /// Lower-cases and turns curly apostrophes into straight ones, as the backend does.
    static func normalise(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
    }
}
