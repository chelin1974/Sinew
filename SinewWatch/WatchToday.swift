import Foundation
@preconcurrency import HealthKit
import Observation
import SinewKit
import WidgetKit

/// Today's steps and latest heart rate, read from Apple Health. Sinew doesn't measure these
/// itself; the watch already records them all day (docs/SPEC.md section 3.10).
@MainActor @Observable
final class WatchToday {
    private(set) var steps: Double?
    private(set) var heartRate: Double?
    private(set) var heartRateDate: Date?

    func refresh(now: Date = .now) async {
        guard WatchHealth.isAvailable else { return }
        try? await WatchHealth.requestAuthorization()
        async let steps = Self.steps(on: now)
        async let latest = Self.latestHeartRate()
        self.steps = await steps
        // The complication shows them too, between its own updates.
        if let steps = self.steps {
            WatchComplicationStore().save(steps: steps, on: CalendarDay(now))
            WidgetCenter.shared.reloadAllTimelines()
        }
        let reading = await latest
        heartRate = reading?.bpm
        heartRateDate = reading?.date
    }

    private nonisolated static func steps(on now: Date) async -> Double? {
        let start = Calendar.current.startOfDay(for: now)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate),
            options: .cumulativeSum
        )
        let result = try? await descriptor.result(for: WatchHealth.store)
        return result?.sumQuantity()?.doubleValue(for: .count())
    }

    private nonisolated static func latestHeartRate() async -> (bpm: Double, date: Date)? {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        guard let sample = try? await descriptor.result(for: WatchHealth.store).first else { return nil }
        return (sample.quantity.doubleValue(for: WatchHealth.beatsPerMinute), sample.endDate)
    }
}
