@preconcurrency import HealthKit

/// The watch's single HKHealthStore and the types it asks for.
enum WatchHealth {
    static let store = HKHealthStore()

    static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.heartRate),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.stepCount),
        HKObjectType.workoutType(),
    ]

    /// A workout saves the workout itself plus the heart rate and energy it measured.
    static let shareTypes: Set<HKSampleType> = [
        HKObjectType.workoutType(),
        HKQuantityType(.heartRate),
        HKQuantityType(.activeEnergyBurned),
    ]

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
}
