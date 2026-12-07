/// What to do with a rehab or affected exercise after a pain report.
public enum PainDecision: String, Codable, Sendable, Hashable {
    /// Pain has stayed low: make it a little harder.
    case progress
    /// Pain is acceptable: keep the same dose.
    case continueAsIs
    /// Too much pain, or worse the next day: make it easier (less load or range) and hold there.
    case regress
    /// Stop this exercise and suggest seeing a professional.
    case stop
}

/// The pain-monitoring model from docs/SPEC.md section 3.3.
public enum PainMonitor {
    /// Highest pain (0–10) that is acceptable during exercise.
    public static let acceptablePain = 3
    /// Pain above this stops the exercise.
    public static let stopThreshold = 5
    /// Sessions in a row with acceptable pain before progressing.
    public static let sessionsBeforeProgressing = 2

    /// - Parameters:
    ///   - during: Pain during the exercise, 0–10.
    ///   - nextDay: Pain the next morning, if reported.
    ///   - baseline: The condition's usual resting pain, if known.
    ///   - isSharpOrWorsening: The user described sharp pain or pain that kept rising.
    ///   - previousLowPainSessions: How many sessions in a row before this one had acceptable pain.
    public static func decide(
        during: Int,
        nextDay: Int? = nil,
        baseline: Int? = nil,
        isSharpOrWorsening: Bool = false,
        previousLowPainSessions: Int = 0
    ) -> PainDecision {
        let during = PainScore.clamp(during)
        if isSharpOrWorsening || during > stopThreshold { return .stop }
        if during > acceptablePain { return .regress }
        if let nextDay, nextDay > (baseline ?? acceptablePain) { return .regress }
        if previousLowPainSessions + 1 >= sessionsBeforeProgressing { return .progress }
        return .continueAsIs
    }
}
