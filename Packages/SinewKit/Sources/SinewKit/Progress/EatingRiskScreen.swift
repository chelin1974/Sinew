import Foundation

/// A simple screen for signs of disordered-eating risk, from numbers the user entered.
/// See docs/SPEC.md section 3.7.
///
/// It isn't a diagnosis. When it finds something, Sinew softens its messaging: photo
/// reviews stop commenting on size or leanness, a support link is shown, and the coach
/// won't set a fat-loss goal. The backend runs the same rules
/// (`backend/src/photos/risk.ts`); `contract/eating-risk-cases.json` keeps them in step.
public enum EatingRiskScreen {
    public enum Reason: String, Codable, Sendable, Hashable, CaseIterable {
        /// BMI under 17.5, whatever the goal.
        case veryLowWeight
        /// BMI under 18.5 with fat loss as a goal.
        case lowWeightWithFatLossGoal
        /// Losing more than 1.5% of body weight a week, over at least two weeks.
        case rapidWeightLoss
    }

    /// A weight on a given day.
    public struct WeighIn: Sendable, Hashable {
        public var day: CalendarDay
        public var weightKg: Double

        public init(day: CalendarDay, weightKg: Double) {
            self.day = day
            self.weightKg = weightKg
        }
    }

    public static let veryLowBMI = 17.5
    public static let lowBMI = 18.5
    /// Fraction of body weight a week.
    public static let rapidLossPerWeek = 0.015
    /// Shorter gaps are mostly water and noise.
    public static let minimumDaysForRate = 14
    public static let heightRange = 100.0...250.0

    /// The reasons for concern, if any. Empty means none.
    ///
    /// - Parameters:
    ///   - latest: The most recent weigh-in.
    ///   - earlier: An earlier weigh-in to measure the rate of change against.
    public static func assess(goals: [Goal], heightCm: Double?, latest: WeighIn?, earlier: WeighIn?) -> [Reason] {
        var reasons: [Reason] = []
        if let latest, let heightCm, heightRange.contains(heightCm), BodyMeasurements.weightRange.contains(latest.weightKg) {
            let metres = heightCm / 100
            let bmi = latest.weightKg / (metres * metres)
            if bmi < veryLowBMI {
                reasons.append(.veryLowWeight)
            } else if bmi < lowBMI, goals.contains(.fatLoss) {
                reasons.append(.lowWeightWithFatLossGoal)
            }
        }
        if let latest, let earlier, earlier.weightKg > 0 {
            let days = earlier.day.days(until: latest.day)
            if days >= minimumDaysForRate {
                let lossPerWeek = (earlier.weightKg - latest.weightKg) / earlier.weightKg / (Double(days) / 7)
                if lossPerWeek > rapidLossPerWeek { reasons.append(.rapidWeightLoss) }
            }
        }
        return reasons
    }

    /// Assesses the latest weigh-in against the latest one at least `minimumDaysForRate`
    /// days before it (or, failing that, the earliest). Weigh-ins can come from check-ins
    /// and from Apple Health, in any order.
    public static func assess(goals: [Goal], heightCm: Double?, weighIns: [WeighIn]) -> [Reason] {
        let (latest, earlier) = weighInsToCompare(weighIns)
        return assess(goals: goals, heightCm: heightCm, latest: latest, earlier: earlier)
    }

    /// The latest weigh-in on or before `day` (any day when nil), and the latest one at least
    /// `minimumDaysForRate` days before it, or failing that the earliest. In any order.
    public static func weighInsToCompare(_ weighIns: [WeighIn], upTo day: CalendarDay? = nil) -> (latest: WeighIn?, earlier: WeighIn?) {
        let sorted = weighIns.filter { day == nil || $0.day <= day! }.sorted { $0.day < $1.day }
        guard let latest = sorted.last else { return (nil, nil) }
        let before = sorted.dropLast().filter { $0.day < latest.day }
        let earlier = before.last { $0.day.days(until: latest.day) >= minimumDaysForRate } ?? before.first
        return (latest, earlier)
    }

    /// Assesses the check-ins that have a weight, plus any other weigh-ins.
    public static func assess(
        goals: [Goal],
        heightCm: Double?,
        checkIns: [PhotoCheckIn],
        otherWeighIns: [WeighIn] = [],
        calendar: Calendar = .current
    ) -> [Reason] {
        let fromCheckIns = checkIns.compactMap { checkIn in
            checkIn.measurements.weightKg.map { WeighIn(day: CalendarDay(checkIn.takenAt, calendar: calendar), weightKg: $0) }
        }
        return assess(goals: goals, heightCm: heightCm, weighIns: fromCheckIns + otherWeighIns)
    }
}
