import Foundation

/// A cardio session in progress. Time runs from the start, except while paused; the current
/// segment follows from it. The user can pause, move on to the next segment early, and change
/// the settings, which then apply to the rest of the segments of the same kind.
///
/// It's a plain value, like `WorkoutSession`, so the app can save it after every change.
public struct CardioSession: Codable, Sendable, Hashable, Identifiable {
    /// Where the user is in the plan.
    public struct Position: Sendable, Hashable {
        public var index: Int
        public var segment: CardioSegment
        /// Into this segment.
        public var elapsed: TimeInterval
        public var remaining: TimeInterval
        public var next: CardioSegment?
    }

    public let id: UUID
    public let day: CalendarDay
    public let startedAt: Date
    public private(set) var plan: CardioPlan
    public let isFinisher: Bool
    public private(set) var pausedAt: Date?
    public private(set) var finishedAt: Date?
    /// Paused so far, not counting a pause in progress.
    private var pausedTotal: TimeInterval = 0
    /// Plan time jumped over by moving on early.
    private var skipped: TimeInterval = 0

    public init(id: UUID = UUID(), day: CalendarDay, startedAt: Date, plan: CardioPlan, isFinisher: Bool = false) {
        self.id = id
        self.day = day
        self.startedAt = startedAt
        self.plan = plan
        self.isFinisher = isFinisher
    }

    public var isPaused: Bool { pausedAt != nil }
    public var isFinished: Bool { finishedAt != nil }

    /// Time on the machine so far, without pauses.
    public func activeTime(at now: Date) -> TimeInterval {
        let end = finishedAt ?? pausedAt ?? now
        return max(0, end.timeIntervalSince(startedAt) - pausedTotal)
    }

    /// How far through the plan: time on the machine, plus what was skipped.
    public func planTime(at now: Date) -> TimeInterval {
        activeTime(at: now) + skipped
    }

    /// The current segment, or nil once the plan is done.
    public func position(at now: Date) -> Position? {
        let time = planTime(at: now)
        var start: TimeInterval = 0
        for (index, segment) in plan.segments.enumerated() {
            let end = start + segment.duration
            if time < end {
                let next = plan.segments.indices.contains(index + 1) ? plan.segments[index + 1] : nil
                return Position(index: index, segment: segment, elapsed: time - start, remaining: end - time, next: next)
            }
            start = end
        }
        return nil
    }

    /// The plan is done: the user can keep going or finish.
    public func isPlanComplete(at now: Date) -> Bool {
        position(at: now) == nil
    }

    /// Left of the whole plan.
    public func remaining(at now: Date) -> TimeInterval {
        max(0, plan.duration - planTime(at: now))
    }

    // MARK: Changes

    public mutating func pause(at now: Date) {
        guard !isFinished, pausedAt == nil else { return }
        pausedAt = now
    }

    public mutating func resume(at now: Date) {
        guard !isFinished, let pausedAt else { return }
        pausedTotal += max(0, now.timeIntervalSince(pausedAt))
        self.pausedAt = nil
    }

    /// Moves on to the next segment now.
    public mutating func skipSegment(at now: Date) {
        guard !isFinished, let position = self.position(at: now) else { return }
        skipped += position.remaining
    }

    /// New settings for the current segment, and for the segments of the same kind after it:
    /// raising the speed in one hard stretch raises it in the next ones too.
    public mutating func adjust(_ settings: CardioSettings, at now: Date) {
        guard !isFinished, let position = self.position(at: now) else { return }
        for index in plan.segments.indices where index >= position.index && plan.segments[index].kind == position.segment.kind {
            plan.segments[index].settings = settings
        }
    }

    /// Ends the session and returns what to keep. Segments are kept up to where the user got,
    /// the last one cut short; a skipped part counts as done.
    @discardableResult
    public mutating func finish(
        at now: Date, effort: CardioEffort?, averageHeartRate: Double? = nil,
        activeEnergyKcal: Double? = nil, distanceKm: Double? = nil
    ) -> CardioRecord {
        if finishedAt == nil {
            finishedAt = pausedAt ?? now
        }
        let time = planTime(at: now)
        var done: [CardioSegment] = []
        var start: TimeInterval = 0
        for segment in plan.segments {
            guard start < time else { break }
            var part = segment
            part.duration = min(segment.duration, time - start)
            done.append(part)
            start += segment.duration
        }
        return CardioRecord(
            id: id, day: day, machine: plan.machine, goal: plan.goal, duration: activeTime(at: now),
            segments: done, effort: effort, averageHeartRate: averageHeartRate,
            activeEnergyKcal: activeEnergyKcal, distanceKm: distanceKm, isFinisher: isFinisher
        )
    }
}
