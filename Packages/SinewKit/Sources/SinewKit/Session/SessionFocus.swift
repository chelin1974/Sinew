import Foundation

/// What a session trains, as the user picks it before starting. See docs/SPEC.md section 3.5.
public enum SessionFocus: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case fullBody
    case upperBody
    case lowerBody
    case push
    case pull
    case arms
    case core

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fullBody: "Full body"
        case .upperBody: "Upper body"
        case .lowerBody: "Legs"
        case .push: "Push"
        case .pull: "Pull"
        case .arms: "Arms and shoulders"
        case .core: "Core"
        }
    }

    /// What it covers, in a few words.
    public var summary: String {
        switch self {
        case .fullBody: "Legs, chest, back and shoulders"
        case .upperBody: "Chest, back, shoulders and arms"
        case .lowerBody: "Quads, hamstrings, glutes and calves"
        case .push: "Chest, shoulders and triceps"
        case .pull: "Back, rear shoulders and biceps"
        case .arms: "Biceps, triceps and shoulders"
        case .core: "Abs, obliques and carries"
        }
    }

    public var systemImage: String {
        switch self {
        case .fullBody: "figure.strengthtraining.traditional"
        case .upperBody: "figure.arms.open"
        case .lowerBody: "figure.step.training"
        case .push: "arrow.up.forward"
        case .pull: "arrow.down.backward"
        case .arms: "dumbbell"
        case .core: "figure.core.training"
        }
    }

    /// The muscle groups it works hard, for recovery and weekly volume.
    public var muscleGroups: Set<MuscleGroup> {
        switch self {
        case .fullBody: [.legs, .chest, .back, .shoulders]
        case .upperBody: [.chest, .back, .shoulders, .arms]
        case .lowerBody: [.legs]
        case .push: [.chest, .shoulders]
        case .pull: [.back]
        case .arms: [.arms, .shoulders]
        case .core: [.core]
        }
    }

    /// The session's slots, most important first. The builder fills each with the best
    /// exercise the gym can do, then trims from the end to fit the time.
    /// Full body has two sessions that alternate; see `SessionBuilder.rotation`.
    func slots(completedSessions: Int) -> [SessionBuilder.Slot] {
        typealias Slot = SessionBuilder.Slot
        switch self {
        case .fullBody:
            return SessionBuilder.rotation[completedSessions % SessionBuilder.rotation.count]
        case .upperBody:
            return [
                Slot(.horizontalPush, .main), Slot(.horizontalPull, .main),
                Slot(.verticalPush, .main), Slot(.verticalPull, .main),
                Slot(.isolation, .accessory, muscles: [.sideDelts, .rearDelts]),
                Slot(.isolation, .accessory, muscles: [.biceps]),
                Slot(.isolation, .accessory, muscles: [.triceps]),
            ]
        case .lowerBody:
            return [
                Slot(.squat, .main), Slot(.hinge, .main),
                Slot(.lunge, .accessory),
                Slot(.isolation, .accessory, muscles: [.hamstrings]),
                Slot(.isolation, .accessory, muscles: [.quads]),
                Slot(.isolation, .accessory, muscles: [.calves]),
                Slot(.coreAntiExtension, .accessory),
            ]
        case .push:
            return [
                Slot(.horizontalPush, .main), Slot(.verticalPush, .main),
                Slot(.horizontalPush, .accessory),
                Slot(.isolation, .accessory, muscles: [.sideDelts]),
                Slot(.isolation, .accessory, muscles: [.triceps]),
                Slot(.isolation, .accessory, muscles: [.chest]),
            ]
        case .pull:
            return [
                Slot(.verticalPull, .main), Slot(.horizontalPull, .main),
                Slot(.horizontalPull, .accessory),
                Slot(.isolation, .accessory, muscles: [.rearDelts]),
                Slot(.isolation, .accessory, muscles: [.biceps]),
                Slot(.isolation, .accessory, muscles: [.lats]),
            ]
        case .arms:
            return [
                Slot(.isolation, .accessory, muscles: [.biceps]),
                Slot(.isolation, .accessory, muscles: [.triceps]),
                Slot(.isolation, .accessory, muscles: [.sideDelts]),
                Slot(.isolation, .accessory, muscles: [.biceps]),
                Slot(.isolation, .accessory, muscles: [.triceps]),
                Slot(.isolation, .accessory, muscles: [.rearDelts]),
            ]
        case .core:
            return [
                Slot(.coreAntiExtension, .accessory), Slot(.coreAntiRotation, .accessory),
                Slot(.carry, .accessory),
                Slot(.coreAntiExtension, .accessory), Slot(.coreAntiRotation, .accessory),
            ]
        }
    }
}

/// How long the user has, as offered before a session.
public enum SessionLength {
    /// Minutes offered.
    public static let options = [20, 30, 45, 60, 75, 90]

    /// The longest option that fits in `minutes`, or the shortest.
    public static func option(fitting minutes: Int) -> Int {
        options.last { $0 <= minutes } ?? options[0]
    }

    /// The option closest to `minutes`; on a tie, the shorter.
    public static func nearestOption(to minutes: Int) -> Int {
        options.min { abs($0 - minutes) < abs($1 - minutes) } ?? options[0]
    }
}
