import Foundation

/// One moment of an exercise animation as simple shapes in drawing order, ready for any renderer.
/// Sizes are in metres, like the figure.
public struct MotionScene: Sendable {
    public enum Style: Sendable, Hashable {
        case floor
        /// Equipment lines and pads.
        case prop
        /// Small solid parts: pulleys, bar ends, handles.
        case propFill
        /// Plates, bells and wheels, drawn as outlines.
        case propOutline
        /// Cables, thinner than other equipment.
        case cable
        case band
        /// Boxes and steps: filled, with an outline.
        case box
        /// The limbs on the far side, in the side view.
        case farLimb
        case body
        case head
        /// The muscles the exercise mainly works.
        case primaryMuscle
        /// Muscles that help.
        case secondaryMuscle
    }

    public enum Shape: Sendable {
        case line(from: MotionPoint, to: MotionPoint, width: Double)
        case circle(center: MotionPoint, radius: Double)
        /// Bottom-left corner, width and height.
        case rect(origin: MotionPoint, width: Double, height: Double)
    }

    public struct Item: Sendable {
        public var shape: Shape
        public var style: Style
    }

    public var items: [Item]
    /// What the figure is doing at this moment, such as "Lower slowly".
    public var label: String?
}

/// Where each muscle is drawn on the figure: on which segment, on its front (1), back (-1) or
/// middle (0), and from how far along it to how far.
public struct MusclePlacement: Sendable {
    public var segment: Figure.Segment
    public var side: Double
    public var from: Double
    public var to: Double

    public static func of(_ muscle: Muscle) -> MusclePlacement {
        switch muscle {
        case .chest: MusclePlacement(segment: .torso, side: 1, from: 0.62, to: 0.92)
        case .abs: MusclePlacement(segment: .torso, side: 1, from: 0.12, to: 0.58)
        case .obliques: MusclePlacement(segment: .torso, side: 0, from: 0.2, to: 0.6)
        case .lowerBack: MusclePlacement(segment: .torso, side: -1, from: 0.05, to: 0.4)
        case .lats: MusclePlacement(segment: .torso, side: -1, from: 0.4, to: 0.8)
        case .upperBack: MusclePlacement(segment: .torso, side: -1, from: 0.7, to: 0.97)
        case .rotatorCuff: MusclePlacement(segment: .torso, side: -1, from: 0.82, to: 0.97)
        case .traps: MusclePlacement(segment: .neck, side: -1, from: 0, to: 1)
        case .neck: MusclePlacement(segment: .neck, side: 0, from: 0, to: 1)
        case .frontDelts: MusclePlacement(segment: .upperArm, side: 1, from: 0, to: 0.3)
        case .sideDelts: MusclePlacement(segment: .upperArm, side: 0, from: 0, to: 0.3)
        case .rearDelts: MusclePlacement(segment: .upperArm, side: -1, from: 0, to: 0.3)
        case .biceps: MusclePlacement(segment: .upperArm, side: 1, from: 0.3, to: 0.9)
        case .triceps: MusclePlacement(segment: .upperArm, side: -1, from: 0.25, to: 0.9)
        case .forearms: MusclePlacement(segment: .forearm, side: 0, from: 0.05, to: 0.7)
        case .glutes: MusclePlacement(segment: .thigh, side: -1, from: -0.08, to: 0.3)
        case .hipFlexors: MusclePlacement(segment: .thigh, side: 1, from: 0, to: 0.25)
        case .quads: MusclePlacement(segment: .thigh, side: 1, from: 0.2, to: 0.9)
        case .hamstrings: MusclePlacement(segment: .thigh, side: -1, from: 0.3, to: 0.9)
        case .adductors: MusclePlacement(segment: .thigh, side: 0, from: 0.1, to: 0.6)
        case .abductors: MusclePlacement(segment: .thigh, side: 0, from: -0.05, to: 0.25)
        case .calves: MusclePlacement(segment: .shin, side: -1, from: 0.1, to: 0.5)
        case .tibialis: MusclePlacement(segment: .shin, side: 1, from: 0.1, to: 0.6)
        }
    }
}

extension ExerciseMotion {
    /// The animation `time` seconds into its loop, with `primary` and `secondary` muscles marked.
    public func scene(at time: Double, primary: [Muscle] = [], secondary: [Muscle] = [], lengths: BodyLengths = .standard) -> MotionScene {
        let moment = self.pose(at: time)
        return scene(for: moment.pose, label: moment.label, primary: primary, secondary: secondary, lengths: lengths)
    }

    /// Keyframe `index`, held still: for when animations are turned off.
    public func scene(keyframe index: Int, primary: [Muscle] = [], secondary: [Muscle] = [], lengths: BodyLengths = .standard) -> MotionScene {
        let keyframe = keyframes[index.clamped(to: 0...(keyframes.count - 1))]
        return scene(for: keyframe.pose, label: keyframe.label, primary: primary, secondary: secondary, lengths: lengths)
    }

    func scene(for pose: BodyPose, label: String?, primary: [Muscle], secondary: [Muscle], lengths: BodyLengths) -> MotionScene {
        let figure = self.figure(pose, lengths: lengths)
        var back: [MotionScene.Item] = []
        var front: [MotionScene.Item] = []
        func line(_ a: MotionPoint, _ b: MotionPoint, _ width: Double, _ style: MotionScene.Style) -> MotionScene.Item {
            MotionScene.Item(shape: .line(from: a, to: b, width: width), style: style)
        }
        func circle(_ c: MotionPoint, _ r: Double, _ style: MotionScene.Style) -> MotionScene.Item {
            MotionScene.Item(shape: .circle(center: c, radius: r), style: style)
        }

        for prop in props {
            let held = prop.at.map { figure[$0] + prop.offset }
            switch prop.kind {
            case .pad:
                if let p = prop.points, p.count == 4 {
                    back.append(line(MotionPoint(p[0], p[1]), MotionPoint(p[2], p[3]), 0.07, .prop))
                } else if let held, let angle = prop.angle {
                    let half = MotionPoint.direction(angle) * ((prop.length ?? 0.3) / 2)
                    back.append(line(held - half, held + half, 0.07, .prop))
                }
            case .line:
                if let p = prop.points, p.count == 4 {
                    back.append(line(MotionPoint(p[0], p[1]), MotionPoint(p[2], p[3]), 0.025, .prop))
                }
            case .box:
                if let r = prop.rect, r.count == 4 {
                    back.append(MotionScene.Item(shape: .rect(origin: MotionPoint(r[0], r[1]), width: r[2], height: r[3]), style: .box))
                }
            case .bar:
                if let point = prop.point { back.append(circle(point, 0.035, .propFill)) }
            case .cable:
                if let from = prop.from, let to = prop.to {
                    back.append(line(from, figure[to], 0.012, .cable))
                    back.append(circle(from, 0.04, .propFill))
                }
            case .lever:
                if let from = prop.from, let to = prop.to {
                    back.append(line(from, figure[to], 0.04, .prop))
                    back.append(circle(from, 0.035, .propFill))
                }
            case .band:
                if let a = prop.fromPoint, let b = prop.to {
                    front.append(line(figure[a], figure[b], 0.02, .band))
                }
            case .barbell:
                if let held {
                    front.append(circle(held, 0.225, .propOutline))
                    front.append(circle(held, 0.03, .propFill))
                }
            case .dumbbell:
                if let held {
                    if prop.both { front.append(circle(figure[.farHand] + prop.offset, 0.075, .propOutline)) }
                    front.append(circle(held, 0.075, .propOutline))
                }
            case .kettlebell:
                if let held {
                    front.append(circle(held + MotionPoint(0, -0.1), 0.1, .propOutline))
                    front.append(circle(held + MotionPoint(0, -0.02), 0.04, .propOutline))
                }
            case .abWheel:
                if let held {
                    front.append(circle(held, 0.1, .propOutline))
                    front.append(circle(held, 0.02, .propFill))
                }
            case .handle:
                if let held { front.append(circle(held, 0.03, .propFill)) }
            case .unknown:
                break
            }
        }

        func limb(_ side: Figure.Side, _ style: MotionScene.Style) -> [MotionScene.Item] {
            let near = side == .near
            return [
                line(figure[near ? .nearShoulder : .farShoulder], figure[near ? .nearElbow : .farElbow], 0.075, style),
                line(figure[near ? .nearElbow : .farElbow], figure[near ? .nearWrist : .farWrist], 0.065, style),
                line(figure[near ? .nearWrist : .farWrist], figure[near ? .nearHand : .farHand], 0.06, style),
                line(figure[near ? .nearHip : .farHip], figure[near ? .nearKnee : .farKnee], 0.1, style),
                line(figure[near ? .nearKnee : .farKnee], figure[near ? .nearAnkle : .farAnkle], 0.085, style),
                line(figure[near ? .nearHeel : .farHeel], figure[near ? .nearToe : .farToe], 0.06, style),
            ]
        }

        var items: [MotionScene.Item] = []
        if hasFloor {
            // Wider than any frame; the renderer clips it.
            items.append(line(MotionPoint(-10, 0), MotionPoint(10, 0), 0.012, .floor))
        }
        items += back
        // In the side view the far limbs are behind the body; from the front both sides are in view.
        items += limb(.far, view == .front ? .body : .farLimb)
        let shoulders = view == .front ? (figure[.nearShoulder] + figure[.farShoulder]) * 0.5 : figure[.nearShoulder]
        items.append(line(figure[.pelvis], shoulders, 0.16, .body))
        items.append(line(figure[.nearShoulder], figure[.farShoulder], 0.1, .body))
        items.append(line(figure[.nearHip], figure[.farHip], 0.12, .body))
        items.append(line(shoulders, figure[.neck], 0.07, .body))
        items.append(circle(figure[.head], lengths.headRadius, .head))
        items += limb(.near, .body)

        // Muscles on top: on the near side from the side, on both sides from the front.
        let sides: [Figure.Side] = view == .front ? [.near, .far] : [.near]
        for (muscles, style) in [(secondary, MotionScene.Style.secondaryMuscle), (primary, .primaryMuscle)] {
            for muscle in muscles {
                let placement = MusclePlacement.of(muscle)
                for side in sides {
                    let segment = figure.segment(placement.segment, side, view: view)
                    let along = segment.to - segment.from
                    let offset = segment.front * (view == .front ? 0 : placement.side * 0.03)
                    let width: Double = switch placement.segment {
                    case .torso: 0.09
                    case .thigh: 0.075
                    default: 0.055
                    }
                    items.append(line(segment.from + along * placement.from + offset, segment.from + along * placement.to + offset, width, style))
                }
            }
        }
        items += front
        return MotionScene(items: items, label: label)
    }

    /// The area the whole loop and its equipment use, with a margin: a steady frame to draw in.
    public func bounds(lengths: BodyLengths = .standard) -> (min: MotionPoint, max: MotionPoint) {
        var low = MotionPoint(.infinity, .infinity)
        var high = MotionPoint(-.infinity, -.infinity)
        func include(_ p: MotionPoint) {
            low = MotionPoint(Swift.min(low.x, p.x), Swift.min(low.y, p.y))
            high = MotionPoint(Swift.max(high.x, p.x), Swift.max(high.y, p.y))
        }
        let cycle = cycleDuration
        for step in 0..<24 {
            for point in figure(at: cycle * Double(step) / 24, lengths: lengths).points.values {
                include(point)
            }
        }
        for prop in props {
            for p in [prop.point, prop.from].compactMap({ $0 }) { include(p) }
            if let p = prop.points, p.count == 4 {
                include(MotionPoint(p[0], p[1]))
                include(MotionPoint(p[2], p[3]))
            }
            if let r = prop.rect, r.count == 4 {
                include(MotionPoint(r[0], r[1]))
                include(MotionPoint(r[0] + r[2], r[1] + r[3]))
            }
        }
        if hasFloor { low.y = Swift.min(low.y, 0) }
        let margin = 0.28
        return (MotionPoint(low.x - margin, low.y - 0.05), MotionPoint(high.x + margin, high.y + margin))
    }
}
