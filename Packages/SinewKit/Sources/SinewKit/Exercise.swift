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
}

/// Body regions that an injury can affect and that an exercise can load.
public enum BodyRegion: String, Codable, Sendable, CaseIterable, Hashable {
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
}

/// Which side of the body an injury is on.
public enum BodySide: String, Codable, Sendable, Hashable {
    case left, right, both, notApplicable
}
