import Foundation
import Testing
@testable import SinewKit

@Suite("Gym equipment availability")
struct GymTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func availableEquipmentIsAvailable() {
        let gym = Gym(name: "Main", equipment: ["barbell": .available])
        #expect(gym.isAvailable("barbell", at: now))
    }

    @Test func equipmentNotInInventoryIsUnavailable() {
        let gym = Gym(name: "Hotel")
        #expect(!gym.isAvailable("leg-press", at: now))
    }

    @Test func absentEquipmentIsUnavailable() {
        let gym = Gym(name: "Office", equipment: ["leg-press": .absent])
        #expect(!gym.isAvailable("leg-press", at: now))
    }

    @Test func temporarilyUnavailableWithoutExpiryStaysUnavailable() {
        let gym = Gym(name: "Main", equipment: ["cable-stack": .temporarilyUnavailable(until: nil)])
        #expect(!gym.isAvailable("cable-stack", at: now))
    }

    @Test func temporarilyUnavailableComesBackAfterExpiry() {
        let until = now.addingTimeInterval(3600)
        let gym = Gym(name: "Main", equipment: ["cable-stack": .temporarilyUnavailable(until: until)])
        #expect(!gym.isAvailable("cable-stack", at: now))
        #expect(gym.isAvailable("cable-stack", at: until))
    }

    @Test func hasAllRequiresEveryItem() {
        let gym = Gym(name: "Main", equipment: ["barbell": .available, "squat-rack": .absent])
        #expect(gym.hasAll(["barbell"], at: now))
        #expect(!gym.hasAll(["barbell", "squat-rack"], at: now))
    }

    @Test func roundTripsThroughJSON() throws {
        let gym = Gym(
            name: "Main",
            equipment: [
                "barbell": .available,
                "cable-stack": .temporarilyUnavailable(until: now),
                "leg-press": .absent,
            ]
        )
        let data = try JSONEncoder().encode(gym)
        let decoded = try JSONDecoder().decode(Gym.self, from: data)
        #expect(decoded == gym)
    }
}

@Suite("Health conditions")
struct HealthConditionTests {
    @Test(arguments: [(-3, 0), (0, 0), (4, 4), (10, 10), (15, 10)])
    func severityIsClampedToPainScale(input: Int, expected: Int) {
        let condition = HealthCondition(kind: .injury, region: .shoulder, description: "test", severity: input)
        #expect(condition.severity == expected)
    }

    @Test func newConditionDefaultsToAcuteAndUnknownClearance() {
        let condition = HealthCondition(kind: .injury, region: .ankle, side: .left, description: "sprain", severity: 3)
        #expect(condition.status == .acute)
        #expect(condition.clearance == .unknown)
    }
}

@Suite("Goals")
struct GoalTests {
    @Test(arguments: Goal.allCases)
    func everyGoalHasADisplayName(goal: Goal) {
        #expect(!goal.displayName.isEmpty)
    }

    @Test func equipmentDictionaryEncodesAsJSONObject() throws {
        let data = try JSONEncoder().encode(["barbell": EquipmentStatus.absent] as [EquipmentID: EquipmentStatus])
        let object = try JSONSerialization.jsonObject(with: data)
        #expect(object is [String: Any])
    }
}

@Suite("Watch sign-in")
struct WatchSignInTests {
    @Test func roundTripsThroughTheContext() {
        #expect(WatchSignIn.signedIn(in: WatchSignIn.context(signedIn: true)) == true)
        #expect(WatchSignIn.signedIn(in: WatchSignIn.context(signedIn: false)) == false)
    }

    @Test func ignoresContextsThatDontSay() {
        #expect(WatchSignIn.signedIn(in: [:]) == nil)
        #expect(WatchSignIn.signedIn(in: [WatchSignIn.contextKey: "yes"]) == nil)
    }
}

@Suite("Clamping")
struct ClampedTests {
    @Test(arguments: [(-3, 0), (0, 0), (4, 4), (10, 10), (12, 10)])
    func clampsIntoTheRange(value: Int, expected: Int) {
        #expect(value.clamped(to: 0...10) == expected)
    }

    @Test func treadmillSpeedStaysInRangeAndOnTenths() {
        let fast = CardioSettings(speedKmh: 24.9).stepped(3, on: .treadmill)
        #expect(fast.speedKmh == 25)
        let slow = CardioSettings(speedKmh: 5.5).stepped(-1, on: .treadmill)
        #expect(slow.speedKmh == 5.2)
    }
}
