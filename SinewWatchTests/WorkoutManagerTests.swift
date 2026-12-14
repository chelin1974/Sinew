import Foundation
import HealthKit
import Testing
@testable import SinewWatch
import SinewKit

@Suite("Workout on the watch")
@MainActor
struct WorkoutManagerTests {
    @Test func startsIdleWithNothingToReport() {
        let workout = WorkoutManager()
        #expect(workout.phase == .idle)
        #expect(!workout.isActive)
        #expect(workout.report() == nil)
        #expect(workout.elapsed(at: .now) == 0)
        #expect(workout.activityType == .traditionalStrengthTraining)
        // No workout to add cardio to.
        workout.beginActivity(.running)
        #expect(workout.activityType == .traditionalStrengthTraining)
    }

    @Test func endingFromThePhoneDoesNothingWithoutAWorkout() {
        let workout = WorkoutManager()
        workout.endFromPhone()
        #expect(workout.phase == .idle)
        #expect(!workout.endedFromPhone)
    }

    @Test func cardioIsRecordedAsTheRightActivity() {
        #expect(CardioActivity.walking.workoutType == .walking)
        #expect(CardioActivity.running.workoutType == .running)
        #expect(CardioActivity.cycling.workoutType == .cycling)
        #expect(CardioActivity.rowing.workoutType == .rowing)
    }

    @Test func restTimerStartsExtendsAndStops() {
        let workout = WorkoutManager()
        let now = Date()
        workout.restDuration = 120
        workout.startRest(at: now)
        #expect(workout.rest.isRunning)
        #expect(workout.rest.endsAt == now.addingTimeInterval(120))

        workout.extendRest(by: 30)
        #expect(workout.rest.endsAt == now.addingTimeInterval(150))
        #expect(workout.rest.remaining(at: now.addingTimeInterval(100)) == 50)

        workout.stopRest()
        #expect(!workout.rest.isRunning)
        #expect(workout.rest.endsAt == nil)
    }

    @Test func restDefaultsToTheStandardLength() {
        let workout = WorkoutManager()
        let now = Date()
        workout.startRest(at: now)
        #expect(workout.rest.endsAt == now.addingTimeInterval(RestTimer.defaultDuration))
        workout.stopRest()
    }
}
