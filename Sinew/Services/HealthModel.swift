import Foundation
import Observation
import SinewKit

/// Apple Health in the app: whether it's connected, and what Sinew last read from it.
/// Everything stays on the phone. See docs/SPEC.md section 3.10.
@MainActor
@Observable
final class HealthModel {
    /// Whether the user connected Apple Health in Sinew.
    private(set) var isConnected: Bool
    /// Whether check-in weights are also saved to Apple Health.
    private(set) var savesWeight: Bool

    private(set) var todaySteps: Double?
    private(set) var todayActiveEnergy: Double?
    /// Average daily steps over the past week, not counting today.
    private(set) var weeklyAverageSteps: Double?
    private(set) var readiness: [ReadinessSignal] = []
    /// Workouts from other apps in the past three days, newest first.
    private(set) var recentWorkouts: [ExternalWorkout] = []
    /// Weights from Apple Health over the past 120 days, oldest first.
    private(set) var weighIns: [EatingRiskScreen.WeighIn] = []
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false

    @ObservationIgnored private let source: (any HealthDataSource)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let calendar: Calendar

    private static let connectedKey = "healthConnected"
    private static let savesWeightKey = "healthSavesWeight"

    init(source: (any HealthDataSource)?, defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.source = source
        self.defaults = defaults
        self.calendar = calendar
        isConnected = source?.isAvailable == true && defaults.bool(forKey: Self.connectedKey)
        savesWeight = defaults.bool(forKey: Self.savesWeightKey)
    }

    /// False when this device has no Apple Health.
    var isAvailable: Bool { source?.isAvailable == true }

    /// The latest weight from Apple Health in the past `days` days, for pre-filling a check-in.
    func recentWeight(within days: Int = 7, now: Date = Date()) -> Double? {
        guard let latest = weighIns.last else { return nil }
        return latest.day.days(until: CalendarDay(now, calendar: calendar)) <= days ? latest.weightKg : nil
    }

    var suggestsEasierSession: Bool { ReadinessSignals.suggestsEasierSession(readiness) }

    // MARK: Connecting

    /// Asks for permission, then reads. Returns false if Apple Health isn't available or the request failed.
    @discardableResult
    func connect(now: Date = Date()) async -> Bool {
        guard let source, source.isAvailable else { return false }
        do {
            try await source.requestAuthorization()
        } catch {
            return false
        }
        isConnected = true
        defaults.set(true, forKey: Self.connectedKey)
        await refresh(now: now)
        return true
    }

    /// Stops reading and forgets what was read. Permissions themselves are managed in the
    /// Health app or Settings, which Sinew can't change.
    func disconnect() {
        isConnected = false
        defaults.set(false, forKey: Self.connectedKey)
        clear()
    }

    func setSavesWeight(_ enabled: Bool) {
        savesWeight = enabled
        defaults.set(enabled, forKey: Self.savesWeightKey)
    }

    // MARK: Reading

    /// Reads everything again. Anything Apple Health refuses or fails on is left empty.
    func refresh(now: Date = Date()) async {
        guard isConnected, let source else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let today = CalendarDay(now, calendar: calendar)
        let baselineDays = PersonalBaseline.window + 1
        let threeDaysAgo = calendar.date(byAdding: .day, value: -3, to: now)!
        let sleepStart = calendar.date(byAdding: .day, value: -(baselineDays + 1), to: calendar.startOfDay(for: now))!
        let weightStart = calendar.date(byAdding: .day, value: -120, to: now)!

        async let steps = try? source.dailyTotals(.steps, days: 8, now: now)
        async let energy = try? source.dailyTotals(.activeEnergy, days: 1, now: now)
        async let resting = try? source.dailyAverages(.restingHeartRate, days: baselineDays, now: now)
        async let variability = try? source.dailyAverages(.heartRateVariability, days: baselineDays, now: now)
        async let sleep = try? source.sleepIntervals(since: sleepStart)
        async let weights = try? source.bodyMass(since: weightStart)
        async let workouts = try? source.workouts(since: threeDaysAgo)

        let stepValues = await steps ?? []
        todaySteps = stepValues.last { $0.day == today }?.value
        let pastWeek = stepValues.filter { $0.day < today }
        weeklyAverageSteps = pastWeek.isEmpty ? nil : pastWeek.map(\.value).reduce(0, +) / Double(pastWeek.count)
        let energyValues = await energy ?? []
        todayActiveEnergy = energyValues.last { $0.day == today }?.value

        let sleepIntervals = await sleep ?? []
        let restingValues = await resting ?? []
        let variabilityValues = await variability ?? []
        readiness = ReadinessSignals.assess(
            sleep: SleepNights.hours(asleep: sleepIntervals, calendar: calendar),
            restingHeartRate: restingValues,
            variability: variabilityValues,
            on: today
        )

        let weightValues = await weights ?? []
        weighIns = weightValues.map {
            EatingRiskScreen.WeighIn(day: CalendarDay($0.date, calendar: calendar), weightKg: $0.kg)
        }
        let workoutValues = await workouts ?? []
        recentWorkouts = workoutValues.sorted { $0.start > $1.start }
        lastRefresh = now
    }

    // MARK: Writing

    /// Saves a check-in's weight to Apple Health, if the user turned that on.
    func saveWeightIfEnabled(_ kg: Double?, at date: Date) async {
        guard isConnected, savesWeight, let kg, let source else { return }
        try? await source.saveBodyMass(kg: kg, at: date)
    }

    private func clear() {
        todaySteps = nil
        todayActiveEnergy = nil
        weeklyAverageSteps = nil
        readiness = []
        recentWorkouts = []
        weighIns = []
        lastRefresh = nil
    }
}
