import Foundation
import Testing
import UIKit
@testable import Sinew
import SinewKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let now = CalendarDay("2026-12-07")!.startDate(in: utc).addingTimeInterval(18 * 3600)

private func day(_ offset: Int) -> CalendarDay {
    CalendarDay(utc.date(byAdding: .day, value: offset, to: now)!, calendar: utc)
}

/// Apple Health with fixed data. Records what was saved.
private actor FakeHealthSource: HealthDataSource {
    nonisolated let isAvailable: Bool
    var authorizationRequests = 0
    var failAuthorization = false
    var saved: [(kg: Double, date: Date)] = []

    init(isAvailable: Bool = true) {
        self.isAvailable = isAvailable
    }

    func setFailAuthorization(_ fail: Bool) { failAuthorization = fail }

    func requestAuthorization() async throws {
        authorizationRequests += 1
        if failAuthorization { throw CancellationError() }
    }

    func dailyTotals(_ quantity: HealthTotal, days: Int, now: Date) async throws -> [DailyValue] {
        switch quantity {
        case .steps: (-7...0).map { DailyValue(day: day($0), value: $0 == 0 ? 4_200 : 10_000) }
        case .activeEnergy: [DailyValue(day: day(0), value: 310)]
        }
    }

    func dailyAverages(_ quantity: HealthAverage, days: Int, now: Date) async throws -> [DailyValue] {
        switch quantity {
        case .restingHeartRate: (-14...0).map { DailyValue(day: day($0), value: $0 == 0 ? 63 : 55) }
        // Refused by the user: Apple Health just returns nothing.
        case .heartRateVariability: []
        }
    }

    func sleepIntervals(since start: Date) async throws -> [DateInterval] {
        (-14...0).map { offset in
            let wake = day(offset).startDate(in: utc).addingTimeInterval(7 * 3600)
            let hours: Double = offset == 0 ? 5 : 8
            return DateInterval(start: wake.addingTimeInterval(-hours * 3600), end: wake)
        }
    }

    func bodyMass(since start: Date) async throws -> [(date: Date, kg: Double)] {
        [(day(-20).startDate(in: utc), 80), (day(-2).startDate(in: utc), 79.5)]
    }

    func workouts(since start: Date) async throws -> [ExternalWorkout] {
        let start = now.addingTimeInterval(-26 * 3600)
        return [ExternalWorkout(kind: .running, start: start, end: start.addingTimeInterval(40 * 60), activeEnergyKcal: 420)]
    }

    func saveBodyMass(kg: Double, at date: Date) async throws {
        saved.append((kg, date))
    }
}

/// Check-ins reschedule a reminder; tests don't need a real one.
@MainActor
private final class NoNotifications: NotificationScheduling {
    func requestAuthorization() async -> Bool { false }
    func schedule(identifier: String, title: String, body: String, at components: DateComponents) async -> Bool { true }
    func cancel(identifier: String) {}
}

@MainActor
private func photo() -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40), format: format).image { context in
        UIColor.systemBlue.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
    }
}

@Suite("Apple Health")
@MainActor
struct HealthModelTests {
    private func model(_ source: FakeHealthSource?) -> AppModel {
        AppModel.preview(notifications: NoNotifications(), healthSource: source, calendar: utc)
    }

    @Test func startsDisconnectedAndReadsNothing() async {
        let source = FakeHealthSource()
        let model = model(source)
        #expect(!model.health.isConnected)
        await model.health.refresh(now: now)
        #expect(model.health.todaySteps == nil)
        let requests = await source.authorizationRequests
        #expect(requests == 0)
    }

    @Test func connectingAsksOnceThenReads() async {
        let source = FakeHealthSource()
        let health = model(source).health
        let connected = await health.connect(now: now)
        let requests = await source.authorizationRequests
        #expect(connected && requests == 1)
        #expect(health.isConnected)

        #expect(health.todaySteps == 4_200)
        #expect(health.weeklyAverageSteps == 10_000)
        #expect(health.todayActiveEnergy == 310)
        #expect(health.recentWorkouts.map(\.kind) == [.running])
        #expect(health.weighIns.map(\.weightKg) == [80, 79.5])
        #expect(health.recentWeight(now: now) == 79.5)
        #expect(health.lastRefresh == now)
    }

    @Test func comparesSleepAndHeartRateWithTheUsersUsual() async {
        let health = model(FakeHealthSource()).health
        await health.connect(now: now)
        #expect(health.readiness.map(\.metric) == [.sleep, .restingHeartRate], "no HRV: refused, so skipped")
        #expect(health.readiness.map(\.status) == [.worse, .worse])
        #expect(health.suggestsEasierSession)
    }

    @Test func failedPermissionLeavesItDisconnected() async {
        let source = FakeHealthSource()
        await source.setFailAuthorization(true)
        let health = model(source).health
        let connected = await health.connect(now: now)
        #expect(!connected && !health.isConnected)
    }

    @Test func unavailableDevices() async {
        let health = model(FakeHealthSource(isAvailable: false)).health
        #expect(!health.isAvailable)
        let connected = await health.connect(now: now)
        #expect(!connected)
        #expect(!model(nil).health.isAvailable)
    }

    @Test func disconnectingForgetsWhatWasRead() async {
        let health = model(FakeHealthSource()).health
        await health.connect(now: now)
        health.disconnect()
        #expect(!health.isConnected)
        #expect(health.todaySteps == nil && health.readiness.isEmpty && health.weighIns.isEmpty)
    }

    @Test func savesCheckInWeightOnlyWhenTurnedOn() async throws {
        let source = FakeHealthSource()
        let model = model(source)
        await model.health.connect(now: now)

        try await model.saveCheckIn(photos: [.front: photo()], measurements: BodyMeasurements(weightKg: 79))
        let savedBefore = await source.saved
        #expect(savedBefore.isEmpty)

        model.health.setSavesWeight(true)
        try await model.saveCheckIn(photos: [.front: photo()], measurements: BodyMeasurements(weightKg: 78.6))
        try await model.saveCheckIn(photos: [.front: photo()], measurements: BodyMeasurements())
        let saved = await source.saved
        #expect(saved.map { $0.kg } == [78.6])
    }

    @Test func eatingRiskScreenCountsHealthWeights() async throws {
        let model = model(FakeHealthSource())
        model.setHeight(185)
        await model.health.connect(now: now)
        // Health: 80 kg twenty days ago, 79.5 kg two days ago. A check-in today at 74 kg
        // is a loss of 7.5% in under three weeks.
        try model.photoVault.add(photos: [.front: photo()], measurements: BodyMeasurements(weightKg: 74), takenAt: now)
        #expect(model.eatingRiskReasons == [.rapidWeightLoss])
        #expect(model.coachState.supportiveMode)
    }
}
