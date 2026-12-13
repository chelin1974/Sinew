import Foundation
import Observation
import SinewKit

/// Summaries of finished workouts, and what the watch reported while the user trained, stored
/// on the device only.
@MainActor
@Observable
final class SummaryStore {
    /// Oldest first.
    private(set) var summaries: [WorkoutSummary] = []
    /// Heart rate and calories from the watch, for the summary of the workout in progress.
    private(set) var vitals = WorkoutVitals()
    /// A strength session finished to start a cardio finisher. Its summary waits for the cardio.
    private(set) var pendingStrength: PendingStrength?

    struct PendingStrength: Codable, Equatable {
        var sessionID: UUID
        var finishedAt: Date
    }

    /// How many summaries are kept.
    static let keep = 60
    /// Watch readings older than this are forgotten.
    static let vitalsKept: TimeInterval = 12 * 3600

    private struct Saved: Codable {
        var summaries: [WorkoutSummary]
        var pendingStrength: PendingStrength?
    }

    @ObservationIgnored private let summariesFile: PersistedFile<Saved>
    @ObservationIgnored private let vitalsFile: PersistedFile<WorkoutVitals>
    @ObservationIgnored private var lastVitalsSave: Date?

    /// - Parameter directory: Where to save. `nil` keeps everything in memory (previews and tests).
    init(directory: URL?) {
        // Heart rate and training logs can reveal health: readable only while unlocked or open.
        summariesFile = PersistedFile(url: directory?.appendingPathComponent("workout-summaries.json"), protection: .completeFileProtectionUnlessOpen)
        vitalsFile = PersistedFile(url: directory?.appendingPathComponent("workout-vitals.json"), protection: .completeFileProtectionUnlessOpen)
        let saved = summariesFile.load()
        summaries = saved?.summaries ?? []
        pendingStrength = saved?.pendingStrength
        vitals = vitalsFile.load() ?? WorkoutVitals()
    }

    func summary(_ id: UUID) -> WorkoutSummary? {
        summaries.last { $0.id == id }
    }

    /// The latest workout finished on `day`.
    func latest(on day: CalendarDay) -> WorkoutSummary? {
        summaries.last { $0.day == day }
    }

    /// Keeps a watch report while a workout runs. Saved at most every 30 seconds, and when a
    /// workout ends.
    func addVitals(_ report: WatchWorkoutReport, now: Date = Date()) {
        vitals.add(report)
        if lastVitalsSave.map({ now.timeIntervalSince($0) >= 30 }) ?? true {
            lastVitalsSave = now
            vitalsFile.save(vitals)
        }
    }

    func add(_ summary: WorkoutSummary, now: Date = Date()) {
        summaries.removeAll { $0.id == summary.id }
        summaries.append(summary)
        summaries.sort { $0.finishedAt < $1.finishedAt }
        if summaries.count > Self.keep { summaries.removeFirst(summaries.count - Self.keep) }
        vitals.removeSamples(before: now.addingTimeInterval(-Self.vitalsKept))
        vitalsFile.save(vitals)
        save()
    }

    func update(_ id: UUID, _ change: (inout WorkoutSummary) -> Void) {
        guard let index = summaries.lastIndex(where: { $0.id == id }) else { return }
        change(&summaries[index])
        save()
    }

    func setPendingStrength(_ pending: PendingStrength?) {
        pendingStrength = pending
        save()
    }

    private func save() {
        summariesFile.save(Saved(summaries: summaries, pendingStrength: pendingStrength))
    }
}
