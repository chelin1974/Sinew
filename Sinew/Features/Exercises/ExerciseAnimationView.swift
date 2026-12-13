import SinewKit
import SwiftUI

/// An exercise's animated demonstration: the figure with its equipment, the muscles it works
/// marked in colour, and what to do at each moment underneath. Tap to pause or play. With Reduce
/// Motion on, it starts paused.
struct ExerciseAnimationView: View {
    let motion: ExerciseMotion
    let exercise: Exercise
    private let bounds: (min: MotionPoint, max: MotionPoint)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When it was last started; nil while paused.
    @State private var startedAt: Date?
    /// Time played before the last pause.
    @State private var played: TimeInterval = 0
    @State private var hasAppeared = false

    init(motion: ExerciseMotion, exercise: Exercise) {
        self.motion = motion
        self.exercise = exercise
        self.bounds = motion.bounds()
    }

    var body: some View {
        TimelineView(.animation(paused: startedAt == nil)) { context in
            let scene = motion.scene(
                at: time(at: context.date),
                primary: exercise.primaryMuscles,
                secondary: exercise.secondaryMuscles
            )
            VStack(spacing: 10) {
                MotionCanvas(scene: scene, bounds: bounds)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: startedAt == nil ? "play.circle.fill" : "pause.circle")
                            .font(.title2)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                            .opacity(startedAt == nil ? 1 : 0.35)
                    }
                Text(scene.label ?? " ")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: scene.label)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .onAppear {
            guard !hasAppeared else { return }
            hasAppeared = true
            if !reduceMotion { startedAt = .now }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Animation of \(exercise.name)")
        .accessibilityValue(steps)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(startedAt == nil ? "Plays the animation" : "Pauses the animation")
    }

    private func time(at date: Date) -> TimeInterval {
        startedAt.map { played + date.timeIntervalSince($0) } ?? played
    }

    private func toggle() {
        if let startedAt {
            played += Date.now.timeIntervalSince(startedAt)
            self.startedAt = nil
        } else {
            startedAt = .now
        }
    }

    /// The steps in order, without repeats, for VoiceOver.
    private var steps: String {
        var seen: [String] = []
        for label in motion.keyframes.compactMap(\.label) where !seen.contains(label) {
            seen.append(label)
        }
        return seen.joined(separator: ", then ")
    }
}

/// Draws a motion scene, fitted to the space with the floor at the bottom.
struct MotionCanvas: View {
    let scene: MotionScene
    let bounds: (min: MotionPoint, max: MotionPoint)

    /// The red the muscles are marked in, here and in the muscle lists.
    static let muscleColor = Color(red: 0.89, green: 0.27, blue: 0.17)

    var body: some View {
        let width = bounds.max.x - bounds.min.x
        let height = bounds.max.y - bounds.min.y
        Canvas { context, size in
            let scale = min(size.width / width, size.height / height)
            let left = (size.width - width * scale) / 2
            let top = (size.height - height * scale) / 2
            func point(_ p: MotionPoint) -> CGPoint {
                CGPoint(x: left + (p.x - bounds.min.x) * scale, y: top + (bounds.max.y - p.y) * scale)
            }
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            for item in scene.items {
                let color = Self.color(item.style)
                switch item.shape {
                case let .line(from, to, lineWidth):
                    var path = Path()
                    path.move(to: point(from))
                    path.addLine(to: point(to))
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: max(1, lineWidth * scale), lineCap: .round))
                case let .circle(center, radius):
                    let c = point(center)
                    let r = radius * scale
                    let path = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                    if item.style == .propOutline {
                        context.stroke(path, with: .color(color), lineWidth: max(1.5, 0.03 * scale))
                    } else {
                        context.fill(path, with: .color(color))
                    }
                case let .rect(origin, rectWidth, rectHeight):
                    let topLeft = point(MotionPoint(origin.x, origin.y + rectHeight))
                    let path = Path(roundedRect: CGRect(x: topLeft.x, y: topLeft.y, width: rectWidth * scale, height: rectHeight * scale), cornerRadius: 3)
                    context.fill(path, with: .color(Color(.tertiarySystemFill)))
                    context.stroke(path, with: .color(Color(.systemGray3)), lineWidth: 1)
                }
            }
        }
        .aspectRatio(CGSize(width: width, height: height), contentMode: .fit)
        .accessibilityHidden(true)
    }

    static func color(_ style: MotionScene.Style) -> Color {
        switch style {
        case .floor: Color(.separator)
        case .prop, .propFill, .propOutline, .cable: Color(.systemGray)
        case .band: Self.muscleColor.opacity(0.6)
        case .box: Color(.tertiarySystemFill)
        case .farLimb: Color(.systemGray3)
        case .body, .head: Color.primary
        case .primaryMuscle: Self.muscleColor
        case .secondaryMuscle: Self.muscleColor.opacity(0.4)
        }
    }
}
