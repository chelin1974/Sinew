import Foundation
import Testing

@testable import SinewKit

/// The exercise animations: every exercise has one, they obey the same rules as
/// tools/motions/motions.py, and the figure here matches the one the script draws.
@Suite struct MotionTests {
    static let library = try! MotionLibrary.load()
    static let exercises = try! ExerciseLibrary.bundled()

    static let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    @Test func everyExerciseHasAnAnimation() {
        let missing = Self.exercises.exercises.map(\.id).filter { Self.library.motion(for: $0) == nil }
        #expect(missing.isEmpty, "No animation for \(missing.map(\.rawValue))")
        let unknown = Self.library.motions.keys.filter { Self.exercises.exercise($0) == nil }
        #expect(unknown.isEmpty, "Animations for exercises not in the library: \(unknown.map(\.rawValue))")
    }

    @Test func theFigureMatchesTheScriptThatDrewIt() throws {
        struct Sample: Decodable {
            var time: Double
            var points: [String: MotionPoint]
        }
        let data = try Data(contentsOf: Self.directory.appendingPathComponent("Fixtures/motion-samples.json"))
        let samples = try JSONDecoder().decode([String: [Sample]].self, from: data)
        #expect(samples.count == Self.library.motions.count)
        for (id, list) in samples {
            let motion = try #require(Self.library.motion(for: ExerciseID(rawValue: id)))
            for sample in list {
                let figure = motion.figure(at: sample.time, lengths: Self.library.lengths)
                for (name, expected) in sample.points {
                    let point = try #require(BodyPoint(rawValue: name))
                    let distance = figure[point].distance(to: expected)
                    #expect(distance < 0.002, "\(id) \(name) at \(sample.time)s is \(distance) m from the script's")
                }
            }
        }
    }

    @Test func theLengthsInTheFileAreTheStandardOnes() {
        #expect(Self.library.lengths == .standard)
    }

    @Test func jointsBendTheRightWayInTheSideView() {
        func wrapped(_ angle: Double) -> Double {
            var a = (angle + 180).truncatingRemainder(dividingBy: 360)
            if a < 0 { a += 360 }
            return a - 180
        }
        for (id, motion) in Self.library.motions where motion.view == .side {
            for (index, keyframe) in motion.keyframes.enumerated() {
                let pose = keyframe.pose
                let sides: [(BodyPose.Value, BodyPose.Value, BodyPose.Value, BodyPose.Value)] = [
                    (.nearThigh, .nearShin, .nearForearm, .nearUpperArm),
                    (.farThigh, .farShin, .farForearm, .farUpperArm),
                ]
                for (thigh, shin, forearm, upperArm) in sides {
                    let knee = wrapped(pose[thigh] - pose[shin])
                    let elbow = wrapped(pose[forearm] - pose[upperArm])
                    #expect((-5...165).contains(knee), "\(id) keyframe \(index): knee at \(knee)°")
                    #expect((-5...165).contains(elbow), "\(id) keyframe \(index): elbow at \(elbow)°")
                }
            }
        }
    }

    @Test func nothingGoesThroughTheFloorAndFixedPointsStayPut() {
        for (id, motion) in Self.library.motions {
            let cycle = motion.cycleDuration
            let start = motion.figure(motion.keyframes[0].pose)
            for step in 0..<48 {
                let figure = motion.figure(at: cycle * Double(step) / 48)
                if motion.hasFloor {
                    let lowest = figure.points.values.map(\.y).min() ?? 0
                    #expect(lowest > -0.04, "\(id) goes \(-lowest) m through the floor at step \(step)")
                }
                for point in motion.fixed {
                    let moved = figure[point].distance(to: start[point])
                    #expect(moved < 0.06, "\(id) \(point) moves \(moved) m at step \(step)")
                }
            }
        }
    }

    @Test func everyLoopSaysWhatToDo() {
        for (id, motion) in Self.library.motions {
            #expect(motion.keyframes.count >= 2, "\(id) needs two keyframes")
            #expect(motion.cycleDuration >= 1, "\(id) loops too fast")
            #expect(motion.keyframes.allSatisfy { $0.duration > 0 && $0.hold >= 0 }, "\(id) has a keyframe with no duration")
            #expect(motion.keyframes.contains { !($0.label ?? "").isEmpty }, "\(id) has no labels")
            #expect(motion.props.allSatisfy { $0.kind != .unknown }, "\(id) has a prop the app can't draw")
        }
    }

    @Test func playingInterpolatesAndLoops() throws {
        let motion = try #require(Self.library.motion(for: "bodyweight-squat"))
        let first = motion.keyframes[0]
        let second = motion.keyframes[1]
        // Holding the first pose right after reaching it.
        #expect(motion.pose(at: first.duration + first.hold / 2).pose == first.pose)
        #expect(motion.pose(at: first.duration + first.hold / 2).label == first.label)
        // Halfway down, the knees are bent about halfway.
        let halfway = motion.pose(at: first.duration + first.hold + second.duration / 2).pose
        let expected = (first.pose[.nearThigh] + second.pose[.nearThigh]) / 2
        #expect(abs(halfway[.nearThigh] - expected) < 0.5)
        #expect(motion.pose(at: first.duration + first.hold + second.duration / 2).label == second.label)
        // One loop later it's the same.
        let t = 0.8
        let now = motion.pose(at: t).pose
        let later = motion.pose(at: t + motion.cycleDuration).pose
        #expect(BodyPose.Value.allCases.allSatisfy { abs(now[$0] - later[$0]) < 1e-9 })
        // The anchor stays pinned: heels on the floor.
        for step in 0..<10 {
            let figure = motion.figure(at: motion.cycleDuration * Double(step) / 10)
            #expect(figure[motion.anchor.point].distance(to: motion.anchor.at) < 1e-9)
        }
    }

    @Test func missingPoseValuesMeanStanding() throws {
        let pose = try JSONDecoder().decode(BodyPose.self, from: Data(#"{"torso": 150, "somethingNew": 3}"#.utf8))
        #expect(pose[.torso] == 150)
        #expect(pose[.nearThigh] == 0)
        #expect(pose[.nearFoot] == 90)
        #expect(pose[.nearShinScale] == 1)
        let figure = Figure(.standing, view: .side)
        #expect(abs(figure[.head].x) < 1e-9)
        #expect(figure[.nearAnkle].y < figure[.nearKnee].y && figure[.nearKnee].y < figure[.pelvis].y)
        #expect(figure[.nearToe].x > figure[.nearHeel].x, "The figure faces right")
    }

    @Test func theSceneMarksTheMusclesAndDrawsTheEquipment() throws {
        let motion = try #require(Self.library.motion(for: "barbell-back-squat"))
        let scene = motion.scene(at: 1, primary: [.quads, .glutes], secondary: [.lowerBack])
        let styles = scene.items.map(\.style)
        #expect(styles.filter { $0 == .primaryMuscle }.count == 2)
        #expect(styles.filter { $0 == .secondaryMuscle }.count == 1)
        #expect(styles.contains(.propOutline), "The plates")
        #expect(styles.contains(.floor))
        #expect(styles.contains(.head))
        #expect(scene.label != nil)
        // From the front, each muscle is marked on both sides.
        let raise = try #require(Self.library.motion(for: "dumbbell-lateral-raise"))
        let front = raise.scene(at: 1, primary: [.sideDelts])
        #expect(front.items.filter { $0.style == .primaryMuscle }.count == 2)
        // Held still for reduced motion.
        #expect(raise.scene(keyframe: 1).label == raise.keyframes[1].label)
    }

    @Test func theWatchGetsAReminderOfHowToDoIt() throws {
        let exercise = WatchSessionSnapshot.Exercise(
            id: UUID(), name: "Goblet squat", increment: 2, restSeconds: 90, sets: [],
            cue: "Hold the weight at your chest", muscles: [.quads, .glutes]
        )
        let data = try JSONEncoder().encode(exercise)
        let decoded = try JSONDecoder().decode(WatchSessionSnapshot.Exercise.self, from: data)
        #expect(decoded.cue == "Hold the weight at your chest")
        #expect(decoded.muscles == [.quads, .glutes])
        // From a phone that doesn't send them yet.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "cue")
        object.removeValue(forKey: "muscles")
        let older = try JSONDecoder().decode(WatchSessionSnapshot.Exercise.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(older.cue == nil)
        #expect(older.muscles == nil)
    }

    @Test func boundsHoldTheWholeLoop() {
        for (id, motion) in Self.library.motions {
            let bounds = motion.bounds()
            #expect(bounds.max.x > bounds.min.x && bounds.max.y > bounds.min.y)
            let cycle = motion.cycleDuration
            for step in 0..<20 {
                for point in motion.figure(at: cycle * Double(step) / 20).points.values {
                    let inside = point.x >= bounds.min.x && point.x <= bounds.max.x && point.y >= bounds.min.y && point.y <= bounds.max.y
                    #expect(inside, "\(id): \(point) is outside its frame")
                }
            }
        }
    }
}
