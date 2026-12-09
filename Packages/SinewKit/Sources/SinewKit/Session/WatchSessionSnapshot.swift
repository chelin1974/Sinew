import Foundation

/// What the Apple Watch shows of the session running on the iPhone: the exercise, how many of
/// its sets are done, the numbers for the next set (or the last one), and the rest countdown.
/// The phone formats weights in the user's units, so both show the same text.
public struct WatchSessionSnapshot: Codable, Sendable, Hashable {
    /// Reps and weight for one set, ready to show.
    public struct SetNumbers: Codable, Sendable, Hashable {
        public var reps: Int
        /// For example "60 kg" or "135 lb"; nil for bodyweight.
        public var weight: String?

        public init(reps: Int, weight: String?) {
            self.reps = reps
            self.weight = weight
        }

        /// "10 reps · 60 kg", or "10 reps".
        public var text: String {
            let reps = reps == 1 ? "1 rep" : "\(reps) reps"
            return weight.map { "\(reps) · \($0)" } ?? reps
        }
    }

    /// Another unfinished exercise in the session, which the user can pick on the watch to do
    /// next, for example when its machine is free and the current one is taken.
    public struct Choice: Codable, Sendable, Hashable, Identifiable {
        /// The session's entry for it, which the watch sends back to select it.
        public var id: UUID
        public var name: String
        public var setsLeft: Int
        /// Its next set.
        public var next: SetNumbers?

        public init(id: UUID, name: String, setsLeft: Int, next: SetNumbers?) {
            self.id = id
            self.name = name
            self.setsLeft = setsLeft
            self.next = next
        }

        /// "3 sets left · 10 reps · 60 kg".
        public var detail: String {
            let sets = setsLeft == 1 ? "1 set left" : "\(setsLeft) sets left"
            return next.map { "\(sets) · \($0.text)" } ?? sets
        }
    }

    public var exerciseName: String
    public var setsCompleted: Int
    public var setsTotal: Int
    /// The next set to do in this exercise, if any.
    public var next: SetNumbers?
    /// The set just completed, while resting.
    public var last: SetNumbers?
    public var restEndsAt: Date?
    public var restDuration: TimeInterval
    /// The other exercises still to do, in session order.
    public var choices: [Choice]

    public init(
        exerciseName: String,
        setsCompleted: Int,
        setsTotal: Int,
        next: SetNumbers?,
        last: SetNumbers?,
        restEndsAt: Date?,
        restDuration: TimeInterval,
        choices: [Choice] = []
    ) {
        self.exerciseName = exerciseName
        self.setsCompleted = setsCompleted
        self.setsTotal = setsTotal
        self.next = next
        self.last = last
        self.restEndsAt = restEndsAt
        self.restDuration = restDuration
        self.choices = choices
    }

    /// The application-context key. A missing or empty value means no session is running.
    public static let contextKey = "session"

    /// Seconds of rest left, or nil when not resting.
    public func restRemaining(at now: Date) -> TimeInterval? {
        restEndsAt.map { max(0, $0.timeIntervalSince(now)) }
    }

    /// Fraction of the rest done, from 0 to 1, or nil when not resting.
    public func restProgress(at now: Date) -> Double? {
        guard let remaining = restRemaining(at: now) else { return nil }
        guard restDuration > 0 else { return 1 }
        return 1 - remaining / restDuration
    }

    /// The snapshot as an application-context value: JSON data, or empty data for no session.
    public static func contextValue(_ snapshot: WatchSessionSnapshot?) -> Data {
        guard let snapshot else { return Data() }
        return (try? JSONEncoder().encode(snapshot)) ?? Data()
    }

    /// The snapshot in a received context, or nil if no session is running.
    public static func snapshot(in context: [String: Any]) -> WatchSessionSnapshot? {
        guard let data = context[contextKey] as? Data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(WatchSessionSnapshot.self, from: data)
    }
}
