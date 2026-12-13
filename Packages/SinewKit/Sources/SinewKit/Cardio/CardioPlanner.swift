import Foundation

/// Plans a cardio session: a warm-up, the main part and a cool-down, filling the minutes asked
/// for. The main settings start from the user's experience, then follow how the last session
/// on the same machine with the same goal felt: up a step if it was too easy, down a step if
/// it was too hard.
public struct CardioPlanner: Sendable {
    /// Lengths offered for a finisher after strength work. Its length is chosen on its own,
    /// not taken from the strength session's minutes.
    public static let finisherMinutes = [5, 10, 15, 20]
    public static let defaultFinisherMinutes = 10
    /// Lengths offered for a cardio session on its own.
    public static let sessionMinutes = [15, 20, 30, 45, 60]
    public static let defaultSessionMinutes = 30
    public static let minutesRange = 5...120

    public init() {}

    public func plan(
        machine: CardioMachine,
        goal: CardioGoal,
        minutes: Int,
        experience: ExperienceLevel,
        history: TrainingHistory,
        isFinisher: Bool = false
    ) -> CardioPlan {
        let total = TimeInterval(min(max(minutes, Self.minutesRange.lowerBound), Self.minutesRange.upperBound) * 60)
        var (main, easy) = Self.starting(machine: machine, goal: goal, experience: experience)
        var reason: String?
        if let last = history.latestCardio(machine: machine, goal: goal) {
            let lastMain = last.segments.last { $0.kind.isMain }?.settings
            let lastEasy = last.segments.last { $0.kind == .recover }?.settings
            let steps = last.effort?.nextSteps ?? 0
            if let lastMain { main = lastMain.stepped(steps, on: machine) }
            if let lastEasy { easy = lastEasy }
            reason = switch last.effort {
            case .easy: "A step harder than last time, which felt too easy."
            case .hard: "A step easier than last time, which felt too hard."
            case .right, nil: "The same as last time."
            }
        }

        // A finisher follows strength work, so the body is already warm.
        let warmUp = isFinisher ? 60 : Self.rounded(min(max(total * 0.15, 120), 300))
        let coolDown = isFinisher ? 60 : Self.rounded(min(max(total * 0.1, 60), 180))
        var segments = [CardioSegment(kind: .warmUp, duration: warmUp, settings: easy, zones: 1...2)]
        let mainTime = max(total - warmUp - coolDown, 60)
        var extraCoolDown: TimeInterval = 0

        let (work, recover) = Self.intervals(for: experience)
        if goal == .intervals, mainTime >= work + recover {
            let rounds = Int(mainTime / (work + recover))
            for _ in 0..<rounds {
                segments.append(CardioSegment(kind: .work, duration: work, settings: main, zones: 4...4))
                segments.append(CardioSegment(kind: .recover, duration: recover, settings: easy, zones: 1...2))
            }
            extraCoolDown = mainTime - Double(rounds) * (work + recover)
        } else {
            // Steady, or too short for even one round of intervals.
            let settings = goal == .steady ? main : Self.starting(machine: machine, goal: .steady, experience: experience).main
            segments.append(CardioSegment(kind: .steady, duration: mainTime, settings: settings, zones: 2...2))
        }
        segments.append(CardioSegment(kind: .coolDown, duration: coolDown + extraCoolDown, settings: easy.stepped(-1, on: machine), zones: 1...1))
        return CardioPlan(machine: machine, goal: goal, segments: segments, reason: reason)
    }

    /// Hard and easy stretches: short and with long recoveries for beginners.
    static func intervals(for experience: ExperienceLevel) -> (work: TimeInterval, recover: TimeInterval) {
        switch experience {
        case .beginner: (30, 90)
        case .intermediate: (60, 90)
        case .advanced: (60, 60)
        }
    }

    /// Main and easy settings for someone with no history on this machine: a brisk walk uphill
    /// for a beginner on the treadmill, a jog or run for others.
    static func starting(machine: CardioMachine, goal: CardioGoal, experience: ExperienceLevel) -> (main: CardioSettings, easy: CardioSettings) {
        switch machine {
        case .treadmill:
            let easy = switch experience {
            case .beginner: CardioSettings(speedKmh: 4.5, inclinePercent: 1)
            case .intermediate: CardioSettings(speedKmh: 5.0, inclinePercent: 1)
            case .advanced: CardioSettings(speedKmh: 6.0, inclinePercent: 1)
            }
            let main = switch (goal, experience) {
            case (.steady, .beginner): CardioSettings(speedKmh: 5.5, inclinePercent: 3)
            case (.steady, .intermediate): CardioSettings(speedKmh: 7.5, inclinePercent: 1)
            case (.steady, .advanced): CardioSettings(speedKmh: 9.0, inclinePercent: 1)
            case (.intervals, .beginner): CardioSettings(speedKmh: 6.0, inclinePercent: 5)
            case (.intervals, .intermediate): CardioSettings(speedKmh: 10.0, inclinePercent: 1)
            case (.intervals, .advanced): CardioSettings(speedKmh: 12.0, inclinePercent: 1)
            }
            return (main, easy)
        case .bike:
            let easy = switch experience {
            case .beginner: CardioSettings(level: 3, cadenceRPM: 75)
            case .intermediate: CardioSettings(level: 4, cadenceRPM: 80)
            case .advanced: CardioSettings(level: 5, cadenceRPM: 80)
            }
            let main = switch (goal, experience) {
            case (.steady, .beginner): CardioSettings(level: 5, cadenceRPM: 80)
            case (.steady, .intermediate): CardioSettings(level: 7, cadenceRPM: 85)
            case (.steady, .advanced): CardioSettings(level: 9, cadenceRPM: 90)
            case (.intervals, .beginner): CardioSettings(level: 8, cadenceRPM: 90)
            case (.intervals, .intermediate): CardioSettings(level: 11, cadenceRPM: 95)
            case (.intervals, .advanced): CardioSettings(level: 14, cadenceRPM: 100)
            }
            return (main, easy)
        case .rower:
            let easy = switch experience {
            case .beginner: CardioSettings(level: 3, splitSeconds: 175)
            case .intermediate: CardioSettings(level: 3, splitSeconds: 155)
            case .advanced: CardioSettings(level: 4, splitSeconds: 140)
            }
            let main = switch (goal, experience) {
            case (.steady, .beginner): CardioSettings(level: 4, splitSeconds: 160)
            case (.steady, .intermediate): CardioSettings(level: 4, splitSeconds: 140)
            case (.steady, .advanced): CardioSettings(level: 5, splitSeconds: 125)
            case (.intervals, .beginner): CardioSettings(level: 5, splitSeconds: 150)
            case (.intervals, .intermediate): CardioSettings(level: 5, splitSeconds: 125)
            case (.intervals, .advanced): CardioSettings(level: 6, splitSeconds: 110)
            }
            return (main, easy)
        }
    }

    /// To the nearest half minute.
    private static func rounded(_ seconds: TimeInterval) -> TimeInterval {
        (seconds / 30).rounded() * 30
    }
}
