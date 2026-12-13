import Foundation

// The animated demonstrations shown with each exercise: a stick figure moving through a loop of
// key poses, with its equipment. The data is in Resources/motions.json, written by
// tools/motions/motions.py, which also checks it and draws previews. This file and
// tools/motions/figure.py describe the same figure and must stay in step; the tests compare them.
//
// Coordinates are metres for a 1.75 m person: x forward (the way the figure faces in the side view),
// y up, the floor at y = 0. Segment angles are in degrees, measured from straight down and positive
// towards the front: 0 hangs down, 90 points forward, 180 points up.

/// A point in an animation, in metres.
public struct MotionPoint: Sendable, Hashable, Decodable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    /// Decodes `[x, y]`.
    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = try container.decode(Double.self)
        y = try container.decode(Double.self)
    }

    public static func + (a: MotionPoint, b: MotionPoint) -> MotionPoint { MotionPoint(a.x + b.x, a.y + b.y) }
    public static func - (a: MotionPoint, b: MotionPoint) -> MotionPoint { MotionPoint(a.x - b.x, a.y - b.y) }
    public static func * (a: MotionPoint, k: Double) -> MotionPoint { MotionPoint(a.x * k, a.y * k) }

    public func distance(to other: MotionPoint) -> Double { hypot(x - other.x, y - other.y) }

    /// The unit vector at `angle` degrees, in the convention above.
    public static func direction(_ angle: Double) -> MotionPoint {
        let radians = angle * .pi / 180
        return MotionPoint(sin(radians), -cos(radians))
    }
}

/// The named points of the figure. "Near" is the side facing the camera in the side view; in the
/// front view it's the figure's left, on the right of the screen.
public enum BodyPoint: String, CaseIterable, Sendable, Decodable {
    case pelvis, nearHip, farHip, nearShoulder, farShoulder, neck, head
    case nearElbow, nearWrist, nearHand, farElbow, farWrist, farHand
    case nearKnee, nearAnkle, nearHeel, nearToe, farKnee, farAnkle, farHeel, farToe
}

/// Segment lengths, in metres.
public struct BodyLengths: Sendable, Hashable, Decodable {
    public var torso = 0.50
    public var neck = 0.08
    public var headRadius = 0.11
    public var upperArm = 0.30
    public var forearm = 0.26
    public var hand = 0.08
    public var thigh = 0.44
    public var shin = 0.43
    public var foot = 0.17
    public var heel = 0.05
    public var shoulderHalfWidth = 0.18
    public var hipHalfWidth = 0.09

    public static let standard = BodyLengths()

    public init() {}
}

/// A pose: the angle of each segment, and a few extras. Anything not given is as when standing
/// upright with arms by the sides.
public struct BodyPose: Sendable, Hashable, Decodable {
    public enum Value: String, CaseIterable, Sendable {
        case torso, head
        case nearUpperArm, nearForearm, farUpperArm, farForearm
        case nearThigh, nearShin, nearFoot, farThigh, farShin, farFoot
        /// The hand's angle from the line of the forearm.
        case nearWristBend, farWristBend
        /// Segments pointing towards or away from the camera are drawn shorter.
        case nearUpperArmScale, nearForearmScale, farUpperArmScale, farForearmScale
        case nearThighScale, nearShinScale, farThighScale, farShinScale

        /// The value when standing.
        public var standing: Double {
            switch self {
            case .torso: 180
            case .nearFoot, .farFoot: 90
            case .nearUpperArmScale, .nearForearmScale, .farUpperArmScale, .farForearmScale,
                 .nearThighScale, .nearShinScale, .farThighScale, .farShinScale: 1
            case .head, .nearUpperArm, .nearForearm, .farUpperArm, .farForearm,
                 .nearThigh, .nearShin, .farThigh, .farShin, .nearWristBend, .farWristBend: 0
            }
        }
    }

    private var values: [Value: Double]

    public init(_ values: [Value: Double] = [:]) {
        self.values = values
    }

    public static let standing = BodyPose()

    public subscript(_ value: Value) -> Double {
        get { values[value] ?? value.standing }
        set { values[value] = newValue }
    }

    /// Decodes an object of values by name; names it doesn't know are ignored.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: Double].self)
        var values: [Value: Double] = [:]
        for (name, number) in raw {
            if let value = Value(rawValue: name) { values[value] = number }
        }
        self.values = values
    }

    /// `fraction` of the way from this pose to `other`, angle by angle.
    public func interpolated(to other: BodyPose, by fraction: Double) -> BodyPose {
        var pose = BodyPose()
        for value in Value.allCases {
            let from = self[value]
            pose[value] = from + (other[value] - from) * fraction
        }
        return pose
    }
}

/// Which way the camera looks at the figure.
public enum MotionView: String, Sendable, Decodable {
    /// From the side, the figure facing right.
    case side
    /// From the front.
    case front
    /// From above, for exercises done lying on your side. There's no floor to draw.
    case top
}

/// Where a figure is and how its segments are turned, ready to draw.
public struct Figure: Sendable {
    public enum Segment: Sendable, CaseIterable {
        case torso, neck, upperArm, forearm, thigh, shin
    }

    public enum Side: Sendable, CaseIterable {
        case near, far
    }

    public private(set) var points: [BodyPoint: MotionPoint]
    /// The angle each limb segment is drawn at, on screen.
    private var angles: [String: Double]
    let torsoAngle: Double

    public subscript(_ point: BodyPoint) -> MotionPoint {
        points[point] ?? MotionPoint(0, 0)
    }

    /// The figure for `pose`, with its pelvis at the origin.
    public init(_ pose: BodyPose, view: MotionView, lengths: BodyLengths = .standard) {
        let pelvis = MotionPoint(0, 0)
        let up = MotionPoint.direction(pose[.torso])
        let shoulders = pelvis + up * lengths.torso
        var nearShoulder = shoulders, farShoulder = shoulders
        var nearHip = pelvis, farHip = pelvis
        // In the front view the far side mirrors the near side across the spine.
        let tilt = 2 * (pose[.torso] - 180)
        if view == .front {
            let side = MotionPoint(up.y, -up.x)
            nearShoulder = shoulders + side * lengths.shoulderHalfWidth
            farShoulder = shoulders - side * lengths.shoulderHalfWidth
            nearHip = pelvis + side * lengths.hipHalfWidth
            farHip = pelvis - side * lengths.hipHalfWidth
        }
        let neck = shoulders + up * lengths.neck
        let head = neck + MotionPoint.direction(pose[.torso] + pose[.head]) * lengths.headRadius
        var points: [BodyPoint: MotionPoint] = [
            .pelvis: pelvis, .nearHip: nearHip, .farHip: farHip,
            .nearShoulder: nearShoulder, .farShoulder: farShoulder, .neck: neck, .head: head,
        ]
        var angles: [String: Double] = [:]
        for side in Side.allCases {
            let isNear = side == .near
            let convert: (Double) -> Double = { angle in
                isNear || view != .front ? angle : tilt - angle
            }
            let upperArm = convert(pose[isNear ? .nearUpperArm : .farUpperArm])
            let forearm = convert(pose[isNear ? .nearForearm : .farForearm])
            let hand = convert(pose[isNear ? .nearForearm : .farForearm] + pose[isNear ? .nearWristBend : .farWristBend])
            let thigh = convert(pose[isNear ? .nearThigh : .farThigh])
            let shin = convert(pose[isNear ? .nearShin : .farShin])
            let forearmScale = pose[isNear ? .nearForearmScale : .farForearmScale]

            let shoulder = isNear ? nearShoulder : farShoulder
            let hip = isNear ? nearHip : farHip
            let elbow = shoulder + MotionPoint.direction(upperArm) * (lengths.upperArm * pose[isNear ? .nearUpperArmScale : .farUpperArmScale])
            let wrist = elbow + MotionPoint.direction(forearm) * (lengths.forearm * forearmScale)
            let handEnd = wrist + MotionPoint.direction(hand) * (lengths.hand * forearmScale)
            let knee = hip + MotionPoint.direction(thigh) * (lengths.thigh * pose[isNear ? .nearThighScale : .farThighScale])
            let ankle = knee + MotionPoint.direction(shin) * (lengths.shin * pose[isNear ? .nearShinScale : .farShinScale])
            let toe: MotionPoint
            let heel: MotionPoint
            if view == .front {
                // Feet point at the camera: a short stub, turned out.
                toe = ankle + MotionPoint.direction(convert(90)) * 0.06
                heel = ankle
            } else {
                let foot = MotionPoint.direction(pose[isNear ? .nearFoot : .farFoot])
                toe = ankle + foot * lengths.foot
                heel = ankle - foot * lengths.heel
            }
            if isNear {
                points[.nearElbow] = elbow; points[.nearWrist] = wrist; points[.nearHand] = handEnd
                points[.nearKnee] = knee; points[.nearAnkle] = ankle; points[.nearHeel] = heel; points[.nearToe] = toe
            } else {
                points[.farElbow] = elbow; points[.farWrist] = wrist; points[.farHand] = handEnd
                points[.farKnee] = knee; points[.farAnkle] = ankle; points[.farHeel] = heel; points[.farToe] = toe
            }
            angles[Self.key(.upperArm, side)] = upperArm
            angles[Self.key(.forearm, side)] = forearm
            angles[Self.key(.thigh, side)] = thigh
            angles[Self.key(.shin, side)] = shin
        }
        self.points = points
        self.angles = angles
        self.torsoAngle = pose[.torso]
    }

    private static func key(_ segment: Segment, _ side: Side) -> String { "\(segment)-\(side)" }

    /// The figure moved by `offset`.
    func moved(by offset: MotionPoint) -> Figure {
        var figure = self
        figure.points = points.mapValues { $0 + offset }
        return figure
    }

    /// Where a segment starts and ends, and which way its front faces.
    func segment(_ segment: Segment, _ side: Side, view: MotionView) -> (from: MotionPoint, to: MotionPoint, front: MotionPoint) {
        let near = side == .near
        let shoulder = view == .front ? (self[.nearShoulder] + self[.farShoulder]) * 0.5 : self[near ? .nearShoulder : .farShoulder]
        switch segment {
        case .torso:
            return (self[.pelvis], shoulder, MotionPoint.direction(torsoAngle - 90))
        case .neck:
            return (shoulder, self[.neck], MotionPoint.direction(torsoAngle - 90))
        case .upperArm:
            return (self[near ? .nearShoulder : .farShoulder], self[near ? .nearElbow : .farElbow], MotionPoint.direction((angles[Self.key(.upperArm, side)] ?? 0) + 90))
        case .forearm:
            return (self[near ? .nearElbow : .farElbow], self[near ? .nearWrist : .farWrist], MotionPoint.direction((angles[Self.key(.forearm, side)] ?? 0) + 90))
        case .thigh:
            return (self[near ? .nearHip : .farHip], self[near ? .nearKnee : .farKnee], MotionPoint.direction((angles[Self.key(.thigh, side)] ?? 0) + 90))
        case .shin:
            return (self[near ? .nearKnee : .farKnee], self[near ? .nearAnkle : .farAnkle], MotionPoint.direction((angles[Self.key(.shin, side)] ?? 0) + 90))
        }
    }
}

/// A piece of equipment, or the room, drawn with the figure.
public struct MotionProp: Sendable, Decodable {
    public enum Kind: String, Sendable {
        /// A thick bar: a bench, seat, backrest or machine pad. Fixed (`points`) or carried by a body
        /// point (`at`, `angle`, `length`).
        case pad
        /// A thin structural line: a frame, rail, post or wall.
        case line
        /// A box or step (`rect`: x, y, width, height).
        case box
        /// A fixed bar seen end on, such as a pull-up bar (`point`).
        case bar
        /// A cable from a fixed pulley (`from`) to a body point (`to`).
        case cable
        /// A rigid arm from a fixed pivot (`from`) to a body point (`to`): machines and landmines.
        case lever
        /// A resistance band between two body points (`fromPoint`, `to`).
        case band
        /// Held at a body point (`at`, plus `offset`); `both` puts one in the far hand too.
        case barbell, dumbbell, kettlebell, abWheel, handle
        /// From newer data; not drawn.
        case unknown
    }

    public var kind: Kind
    public var at: BodyPoint?
    public var offset: MotionPoint
    public var both: Bool
    public var points: [Double]?
    public var angle: Double?
    public var length: Double?
    public var rect: [Double]?
    public var point: MotionPoint?
    public var from: MotionPoint?
    public var fromPoint: BodyPoint?
    public var to: BodyPoint?

    enum CodingKeys: String, CodingKey {
        case kind, at, offset, both, points, angle, length, rect, point, from, fromPoint, to
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try Kind(rawValue: container.decode(String.self, forKey: .kind)) ?? .unknown
        at = try container.decodeIfPresent(BodyPoint.self, forKey: .at)
        offset = try container.decodeIfPresent(MotionPoint.self, forKey: .offset) ?? MotionPoint(0, 0)
        both = try container.decodeIfPresent(Bool.self, forKey: .both) ?? false
        points = try container.decodeIfPresent([Double].self, forKey: .points)
        angle = try container.decodeIfPresent(Double.self, forKey: .angle)
        length = try container.decodeIfPresent(Double.self, forKey: .length)
        rect = try container.decodeIfPresent([Double].self, forKey: .rect)
        point = try container.decodeIfPresent(MotionPoint.self, forKey: .point)
        from = try container.decodeIfPresent(MotionPoint.self, forKey: .from)
        fromPoint = try container.decodeIfPresent(BodyPoint.self, forKey: .fromPoint)
        to = try container.decodeIfPresent(BodyPoint.self, forKey: .to)
    }
}

/// One exercise's animation: key poses played in a loop.
public struct ExerciseMotion: Sendable, Decodable {
    /// The body point pinned in place, and where.
    public struct Anchor: Sendable, Decodable {
        public var point: BodyPoint
        public var at: MotionPoint
    }

    /// A pose, reached over `duration` seconds from the one before, then held for `hold` seconds.
    public struct Keyframe: Sendable, Decodable {
        public var pose: BodyPose
        public var duration: Double
        public var hold: Double
        /// What to do in this part, such as "Lower slowly".
        public var label: String?
    }

    public var view: MotionView
    public var anchor: Anchor
    public var keyframes: [Keyframe]
    /// Points that stay put through the loop, such as feet on the floor or hands on a bar.
    public var fixed: [BodyPoint]
    public var props: [MotionProp]
    /// False for views with no floor.
    public var hasFloor: Bool

    enum CodingKeys: String, CodingKey {
        case view, anchor, keyframes, fixed, props, floor
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        view = try container.decodeIfPresent(MotionView.self, forKey: .view) ?? .side
        anchor = try container.decode(Anchor.self, forKey: .anchor)
        keyframes = try container.decode([Keyframe].self, forKey: .keyframes)
        fixed = try container.decodeIfPresent([BodyPoint].self, forKey: .fixed) ?? []
        props = try container.decodeIfPresent([MotionProp].self, forKey: .props) ?? []
        hasFloor = try container.decodeIfPresent(Bool.self, forKey: .floor) ?? true
    }

    /// Seconds for one loop.
    public var cycleDuration: Double {
        keyframes.reduce(0) { $0 + $1.duration + $1.hold }
    }

    /// The pose `time` seconds into the loop, and what the figure is doing then. Each move eases in
    /// and out.
    public func pose(at time: Double) -> (pose: BodyPose, label: String?) {
        guard let last = keyframes.last else { return (.standing, nil) }
        let cycle = cycleDuration
        guard cycle > 0 else { return (last.pose, last.label) }
        var t = time.truncatingRemainder(dividingBy: cycle)
        if t < 0 { t += cycle }
        for (index, keyframe) in keyframes.enumerated() {
            let previous = keyframes[(index + keyframes.count - 1) % keyframes.count].pose
            if t < keyframe.duration {
                let fraction = t / keyframe.duration
                return (previous.interpolated(to: keyframe.pose, by: fraction * fraction * (3 - 2 * fraction)), keyframe.label)
            }
            t -= keyframe.duration
            if t < keyframe.hold {
                return (keyframe.pose, keyframe.label)
            }
            t -= keyframe.hold
        }
        return (last.pose, last.label)
    }

    /// The figure in `pose`, moved so the anchor point is where the motion pins it.
    public func figure(_ pose: BodyPose, lengths: BodyLengths = .standard) -> Figure {
        let figure = Figure(pose, view: view, lengths: lengths)
        return figure.moved(by: anchor.at - figure[anchor.point])
    }

    /// The figure `time` seconds into the loop.
    public func figure(at time: Double, lengths: BodyLengths = .standard) -> Figure {
        figure(pose(at: time).pose, lengths: lengths)
    }
}

/// Every exercise's animation, from Resources/motions.json.
public struct MotionLibrary: Sendable {
    public let lengths: BodyLengths
    public let motions: [ExerciseID: ExerciseMotion]

    public func motion(for id: ExerciseID) -> ExerciseMotion? { motions[id] }

    private struct File: Decodable {
        var lengths: BodyLengths
        var motions: [String: ExerciseMotion]
    }

    public init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        lengths = file.lengths
        motions = Dictionary(uniqueKeysWithValues: file.motions.map { (ExerciseID(rawValue: $0.key), $0.value) })
    }

    /// The animations that ship with the app.
    public static func load() throws -> MotionLibrary {
        guard let url = Bundle.module.url(forResource: "motions", withExtension: "json") else {
            throw ExerciseLibrary.LoadError.missingResource("motions.json")
        }
        return try MotionLibrary(data: Data(contentsOf: url))
    }

    /// Loaded once; nil only if the bundled file is broken, which the tests catch.
    public static let bundled: MotionLibrary? = try? load()
}
