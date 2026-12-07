/// The 10-second check before a session. Each answer is 1–5. See docs/SPEC.md section 3.6.
public struct ReadinessCheck: Codable, Sendable, Hashable {
    /// 1 = very poor sleep, 5 = great.
    public var sleep: Int
    /// 1 = exhausted, 5 = full of energy.
    public var energy: Int
    /// 1 = not sore, 5 = very sore.
    public var soreness: Int
    /// 1 = calm, 5 = very stressed.
    public var stress: Int

    public init(sleep: Int, energy: Int, soreness: Int, stress: Int) {
        self.sleep = Self.clamp(sleep)
        self.energy = Self.clamp(energy)
        self.soreness = Self.clamp(soreness)
        self.stress = Self.clamp(stress)
    }

    static func clamp(_ value: Int) -> Int { min(max(value, 1), 5) }

    /// 4 (worst) to 20 (best).
    public var score: Int { sleep + energy + (6 - soreness) + (6 - stress) }

    public var level: ReadinessLevel {
        switch score {
        case 14...: .good
        case 10...13: .reduced
        default: .poor
        }
    }
}

public enum ReadinessLevel: String, Codable, Sendable, Hashable {
    case good, reduced, poor

    /// Applies the readiness adjustment from docs/SPEC.md section 4.1:
    /// reduced readiness eases effort by 1 RIR; poor readiness cuts sets by 30% and eases effort by 2 RIR.
    public func adjust(_ dose: Dose) -> Dose {
        switch self {
        case .good:
            return dose
        case .reduced:
            var adjusted = dose
            adjusted.effort = dose.effort.easier(by: 1)
            return adjusted
        case .poor:
            var adjusted = dose.scalingSets(by: 0.7)
            adjusted.effort = dose.effort.easier(by: 2)
            return adjusted
        }
    }
}

/// When to schedule a lighter week. See docs/SPEC.md section 4.2.
public enum DeloadPolicy {
    /// A deload is due after this many weeks regardless of readiness.
    public static let maximumWeeksBetween = 6
    /// The earliest a deload is scheduled when readiness is fine.
    public static let regularWeeksBetween = 4
    /// Never deload more often than this, even if readiness is poor.
    public static let minimumWeeksBetween = 2

    /// Whether next week should be a deload.
    /// - Parameters:
    ///   - weeksSinceLastDeload: Full training weeks since the last deload (or since starting).
    ///   - recentReadiness: Readiness levels from the last 7 days, any order.
    public static func isDeloadDue(weeksSinceLastDeload: Int, recentReadiness: [ReadinessLevel]) -> Bool {
        if weeksSinceLastDeload >= maximumWeeksBetween { return true }
        guard weeksSinceLastDeload >= minimumWeeksBetween else { return false }
        if isTrendingDown(recentReadiness) { return true }
        return weeksSinceLastDeload >= regularWeeksBetween && recentReadiness.contains(.poor)
    }

    /// A week of mostly low readiness: at least 3 check-ins and at least 75% of them not good.
    public static func isTrendingDown(_ readiness: [ReadinessLevel]) -> Bool {
        guard readiness.count >= 3 else { return false }
        let low = readiness.filter { $0 != .good }.count
        return Double(low) / Double(readiness.count) >= 0.75
    }

    /// A deload week: about half the sets, one more rep in reserve, same load.
    public static func apply(to dose: Dose) -> Dose {
        var deload = dose
        deload.sets = max(1, Int((Double(dose.sets) * 0.5).rounded(.up)))
        deload.effort = dose.effort.easier(by: 1)
        return deload
    }
}
