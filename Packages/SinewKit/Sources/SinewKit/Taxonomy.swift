/// Movement patterns used to group exercises and find substitutes.
/// See docs/SPEC.md section 6.4.
public enum MovementPattern: String, Codable, Sendable, CaseIterable, Hashable {
    case squat
    case hinge
    case lunge
    case horizontalPush
    case verticalPush
    case horizontalPull
    case verticalPull
    case carry
    case coreAntiExtension
    case coreAntiRotation
    case isolation
    case mobility
    case rehab

    public var displayName: String {
        switch self {
        case .squat: "Squat"
        case .hinge: "Hinge"
        case .lunge: "Lunge"
        case .horizontalPush: "Horizontal push"
        case .verticalPush: "Overhead press"
        case .horizontalPull: "Row"
        case .verticalPull: "Pull-down"
        case .carry: "Carry"
        case .coreAntiExtension: "Core anti-extension"
        case .coreAntiRotation: "Core anti-rotation"
        case .isolation: "Isolation"
        case .mobility: "Mobility"
        case .rehab: "Rehab"
        }
    }
}

/// Body regions that an injury can affect and that an exercise can load.
public enum BodyRegion: String, Codable, CodingKeyRepresentable, Sendable, CaseIterable, Hashable {
    case neck
    case shoulder
    case elbow
    case wrist
    case upperBack
    case lowerBack
    case hip
    case knee
    case ankle
    case foot

    public var displayName: String {
        switch self {
        case .neck: "Neck"
        case .shoulder: "Shoulder"
        case .elbow: "Elbow"
        case .wrist: "Wrist"
        case .upperBack: "Upper back"
        case .lowerBack: "Lower back"
        case .hip: "Hip"
        case .knee: "Knee"
        case .ankle: "Ankle"
        case .foot: "Foot"
        }
    }

    /// For "both …", for example "both knees".
    public var pluralDisplayName: String {
        switch self {
        case .neck, .upperBack, .lowerBack: displayName
        case .foot: "Feet"
        default: displayName + "s"
        }
    }
}

/// Which side of the body an injury is on.
public enum BodySide: String, Codable, Sendable, Hashable {
    case left, right, both, notApplicable
}

/// Muscles an exercise trains.
public enum Muscle: String, Codable, Sendable, CaseIterable, Hashable {
    case chest
    case frontDelts
    case sideDelts
    case rearDelts
    case rotatorCuff
    case lats
    case upperBack
    case traps
    case biceps
    case triceps
    case forearms
    case abs
    case obliques
    case lowerBack
    case glutes
    case hipFlexors
    case quads
    case hamstrings
    case adductors
    case abductors
    case calves
    case tibialis
    case neck
}

extension Muscle {
    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .frontDelts: "Front shoulders"
        case .sideDelts: "Side shoulders"
        case .rearDelts: "Rear shoulders"
        case .rotatorCuff: "Rotator cuff"
        case .lats: "Lats"
        case .upperBack: "Upper back"
        case .traps: "Traps"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .abs: "Abs"
        case .obliques: "Obliques"
        case .lowerBack: "Lower back"
        case .glutes: "Glutes"
        case .hipFlexors: "Hip flexors"
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .adductors: "Inner thighs"
        case .abductors: "Outer hips"
        case .calves: "Calves"
        case .tibialis: "Shins"
        case .neck: "Neck"
        }
    }

    public var group: MuscleGroup {
        switch self {
        case .chest: .chest
        case .lats, .upperBack, .traps, .lowerBack: .back
        case .frontDelts, .sideDelts, .rearDelts, .rotatorCuff: .shoulders
        case .biceps, .triceps, .forearms: .arms
        case .abs, .obliques: .core
        case .glutes, .hipFlexors, .quads, .hamstrings, .adductors, .abductors, .calves, .tibialis: .legs
        case .neck: .neck
        }
    }
}

/// Broad muscle groups for display, for example "Targets: Legs and glutes".
public enum MuscleGroup: String, Codable, Sendable, CaseIterable, Hashable {
    case chest, back, shoulders, arms, core, legs, neck

    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .arms: "Arms"
        case .core: "Core"
        case .legs: "Legs and glutes"
        case .neck: "Neck"
        }
    }

    public var muscles: [Muscle] { Muscle.allCases.filter { $0.group == self } }

    /// The distinct groups of `muscles`, in `allCases` order.
    public static func groups(of muscles: some Sequence<Muscle>) -> [MuscleGroup] {
        let present = Set(muscles.map(\.group))
        return allCases.filter(present.contains)
    }
}
