import Foundation

/// A change the user makes on the Apple Watch to the session running on the iPhone. Commands
/// are numbered, so the watch can tell from `WatchSessionSnapshot.acknowledged` which of its
/// changes the phone has applied.
public struct WatchSessionCommand: Codable, Sendable, Hashable {
    public enum Action: Codable, Sendable, Hashable {
        /// Do this exercise next, for example when its machine is free.
        case doNext(exercise: UUID)
        case setReps(set: UUID, reps: Int)
        /// Nil for bodyweight.
        case setLoad(set: UUID, kg: Double?)
        /// Reps in reserve, for a set not done yet or the one just completed. Nil clears it.
        case setRIR(set: UUID, rir: Int?)
        /// Records the set, with the watch's workout energy at that moment for its calories.
        /// Ignored unless it's still the exercise's next set, so a repeated tap records one set.
        case complete(exercise: UUID, set: UUID, workout: WatchWorkoutReport?)
        case extendRest(seconds: TimeInterval)
        case skipRest
        case undo
        /// Ends the session. Sent by watch builds before "Done exercising"; newer ones hand back
        /// to the phone instead.
        case finish
        /// The user is done on the watch. The phone asks whether to add a cardio finisher or
        /// finish there: the phone starts and ends every session.
        case doneExercising
        case cardioPause
        case cardioResume
        /// Moves on to the next cardio segment.
        case cardioSkip
        /// The current cardio segment a step harder (or easier, when negative).
        case cardioStep(steps: Int)
    }

    public var sequence: Int
    public var action: Action

    public init(sequence: Int, action: Action) {
        self.sequence = sequence
        self.action = action
    }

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
