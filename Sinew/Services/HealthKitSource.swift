import Foundation
import HealthKit
import SinewKit

/// What Sinew reads from and writes to Apple Health. A protocol so tests use a fake.
/// See docs/SPEC.md section 3.10.
protocol HealthDataSource: Sendable {
    /// False on devices without Apple Health, such as some iPads.
    var isAvailable: Bool { get }

    /// Shows Apple's permission sheet for every type Sinew uses. Apple doesn't say which
    /// read types were allowed; a refused type just reads as empty.
    func requestAuthorization() async throws

    /// Totals per day for the `days` days ending on the day of `now`, oldest first.
    func dailyTotals(_ quantity: HealthTotal, days: Int, now: Date) async throws -> [DailyValue]
    /// Averages per day for the `days` days ending on the day of `now`, oldest first.
    func dailyAverages(_ quantity: HealthAverage, days: Int, now: Date) async throws -> [DailyValue]
    /// Time asleep, from every source, since `start`.
    func sleepIntervals(since start: Date) async throws -> [DateInterval]
    /// Body weights since `start`, in kg, oldest first.
    func bodyMass(since start: Date) async throws -> [(date: Date, kg: Double)]
    /// Workouts from other apps since `start`, oldest first. Sinew's own are left out.
    func workouts(since start: Date) async throws -> [ExternalWorkout]

    func saveBodyMass(kg: Double, at date: Date) async throws
}

enum HealthTotal: Sendable {
    case steps
    case activeEnergy
}

enum HealthAverage: Sendable {
    case restingHeartRate
    case heartRateVariability
}

/// The real Apple Health.
final class HealthKitSource: HealthDataSource, @unchecked Sendable {
    // HKHealthStore is thread-safe; Apple recommends one per app.
    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.stepCount),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.heartRate),
        HKQuantityType(.restingHeartRate),
        HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.bodyMass),
        HKCategoryType(.sleepAnalysis),
        HKObjectType.workoutType(),
    ]

    private static let shareTypes: Set<HKSampleType> = [
        HKQuantityType(.bodyMass),
    ]

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes)
    }

    func dailyTotals(_ quantity: HealthTotal, days: Int, now: Date) async throws -> [DailyValue] {
        let (type, unit): (HKQuantityType, HKUnit) = switch quantity {
        case .steps: (HKQuantityType(.stepCount), .count())
        case .activeEnergy: (HKQuantityType(.activeEnergyBurned), .kilocalorie())
        }
        return try await daily(type, unit: unit, options: .cumulativeSum, days: days, now: now) { $0.sumQuantity() }
    }

    func dailyAverages(_ quantity: HealthAverage, days: Int, now: Date) async throws -> [DailyValue] {
        let (type, unit): (HKQuantityType, HKUnit) = switch quantity {
        case .restingHeartRate: (HKQuantityType(.restingHeartRate), .count().unitDivided(by: .minute()))
        case .heartRateVariability: (HKQuantityType(.heartRateVariabilitySDNN), .secondUnit(with: .milli))
        }
        return try await daily(type, unit: unit, options: .discreteAverage, days: days, now: now) { $0.averageQuantity() }
    }

    private func daily(
        _ type: HKQuantityType,
        unit: HKUnit,
        options: HKStatisticsOptions,
        days: Int,
        now: Date,
        value: (HKStatistics) -> HKQuantity?
    ) async throws -> [DailyValue] {
        let calendar = Calendar.current
        // Calendar arithmetic, not 24 hours: a day is 23 or 25 hours when the clocks change.
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let start = calendar.date(byAdding: .day, value: -days, to: end)!
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: HKSamplePredicate.quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: options,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        return collection.statistics().compactMap { statistics in
            value(statistics).map {
                DailyValue(day: CalendarDay(statistics.startDate, calendar: calendar), value: $0.doubleValue(for: unit))
            }
        }
    }

    func sleepIntervals(since start: Date) async throws -> [DateInterval] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        return try await descriptor.result(for: store)
            .filter { asleep.contains($0.value) }
            .map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }
    }

    func bodyMass(since start: Date) async throws -> [(date: Date, kg: Double)] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store).map {
            (date: $0.startDate, kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo)))
        }
    }

    func workouts(since start: Date) async throws -> [ExternalWorkout] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        // Sinew's own workouts (from the app or its watch app) are already in its logs.
        let ownBundle = Bundle.main.bundleIdentifier ?? "com.chelin1974.sinew"
        return try await descriptor.result(for: store)
            .filter { !$0.sourceRevision.source.bundleIdentifier.hasPrefix(ownBundle) }
            .map { workout in
                ExternalWorkout(
                    id: workout.uuid,
                    kind: Self.kind(workout.workoutActivityType),
                    start: workout.startDate,
                    end: workout.endDate,
                    activeEnergyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                        .sumQuantity()?.doubleValue(for: .kilocalorie())
                )
            }
    }

    func saveBodyMass(kg: Double, at date: Date) async throws {
        let sample = HKQuantitySample(
            type: HKQuantityType(.bodyMass),
            quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg),
            start: date,
            end: date
        )
        try await store.save(sample)
    }

    private static func kind(_ type: HKWorkoutActivityType) -> ExternalWorkout.Kind {
        switch type {
        case .running: .running
        case .cycling, .handCycling: .cycling
        case .walking: .walking
        case .hiking: .hiking
        case .swimming: .swimming
        case .rowing: .rowing
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: .strength
        case .highIntensityIntervalTraining, .crossTraining, .mixedCardio: .hiit
        case .yoga, .pilates, .flexibility: .yoga
        default: .other
        }
    }
}
