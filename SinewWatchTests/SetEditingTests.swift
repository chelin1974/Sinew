import Foundation
import Testing
@testable import SinewWatch
import SinewKit

@Suite("Editing a set on the watch")
@MainActor
struct SetEditingTests {
    let squat = WatchSessionSnapshot.Exercise(
        id: UUID(), name: "Barbell back squat", increment: 2.5, restSeconds: 120, effort: RIRTarget(1, 3),
        sets: [
            .init(id: UUID(), reps: 8, loadKg: 60, isCompleted: true, rir: 2),
            .init(id: UUID(), reps: 8, loadKg: 60, isCompleted: false),
            .init(id: UUID(), reps: 12, loadKg: nil, isCompleted: false),
        ])

    func target(_ set: Int, _ field: SetValueEditor.Target.Field) -> SetValueEditor.Target {
        .init(exercise: squat, set: squat.sets[set], number: set + 1, field: field)
    }

    @Test func startsFromTheSet() {
        #expect(target(1, .reps).initialValue == 8)
        #expect(target(1, .weight).initialValue == 60)
        #expect(target(2, .weight).initialValue == 0)
        // A set with reps in reserve keeps them; one without starts at the top of the target.
        #expect(target(0, .rir).initialValue == 2)
        #expect(target(1, .rir).initialValue == 3)
    }

    @Test func weightMovesByTheExercisesSmallestJump() {
        #expect(target(1, .weight).adjusted(60, by: 1, in: .kg) == 62.5)
        #expect(target(1, .weight).adjusted(60, by: -1, in: .kg) == 57.5)
        // 5 lb a step in pounds.
        let pounds = target(1, .weight).adjusted(60, by: 1, in: .lb) * WatchSessionSnapshot.WeightUnit.poundsPerKilogram
        #expect(abs(pounds - (60 * WatchSessionSnapshot.WeightUnit.poundsPerKilogram + 5)) < 0.001)
        #expect(target(1, .reps).adjusted(8, by: 1, in: .lb) == 9)
    }

    @Test func staysInRange() {
        #expect(target(1, .reps).adjusted(0, by: -1, in: .kg) == 0)
        #expect(target(1, .rir).adjusted(10, by: 1, in: .kg) == 10)
        #expect(target(1, .weight).adjusted(1, by: -1, in: .kg) == 0)
        #expect(target(1, .weight).adjusted(500, by: 1, in: .kg) == 500)
    }

    @Test func showsTheValue() {
        #expect(target(1, .reps).valueText(8, in: .kg) == "8")
        #expect(target(1, .weight).valueText(62.5, in: .kg) == "62.5")
        #expect(target(1, .weight).valueText(0, in: .kg) == "—")
        #expect(target(1, .weight).valueText(20, in: .lb) == "44.1")
    }

    @Test func sendsOnlyWhatChanged() {
        let set = squat.sets[1]
        #expect(target(1, .reps).change(to: 8) == nil)
        #expect(target(1, .reps).change(to: 6) == .setReps(set: set.id, reps: 6))
        #expect(target(1, .weight).change(to: 60) == nil)
        #expect(target(1, .weight).change(to: 62.5) == .setLoad(set: set.id, kg: 62.5))
        // Down to nothing is bodyweight.
        #expect(target(1, .weight).change(to: 0) == .setLoad(set: set.id, kg: nil))
        #expect(target(2, .weight).change(to: 0) == nil)
        // Confirming the suggested reps in reserve records them.
        #expect(target(1, .rir).change(to: 3) == .setRIR(set: set.id, rir: 3))
        #expect(target(0, .rir).change(to: 2) == nil)
    }

    @Test func describesTheSet() {
        let unit = WatchSessionSnapshot.WeightUnit.kg
        #expect(SetText.numbers(squat.sets[1], unit: unit) == "8 × 60 kg")
        #expect(SetText.numbers(squat.sets[2], unit: unit) == "12 reps")
        #expect(SetText.numbers(.init(id: UUID(), reps: 1, loadKg: nil, isCompleted: false), unit: unit) == "1 rep")
        #expect(SetText.numbers(.init(id: UUID(), reps: 10, loadKg: nil, isCompleted: false, isWarmUp: true), unit: unit) == "10 × light")
        #expect(SetText.numbers(squat.sets[1], unit: .lb) == "8 × 132.3 lb")
    }
}
