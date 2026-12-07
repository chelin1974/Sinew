import Foundation
import Testing
@testable import SinewKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func date(_ day: String) -> Date {
    CalendarDay(day)!.startDate(in: utc).addingTimeInterval(12 * 3600)
}

@Suite("Photo review API contract")
struct PhotoReviewContractTests {
    @Test func decodesRequestExample() throws {
        let request = try JSONDecoder().decode(PhotoReviewRequest.self, from: Contract.data("photo-review-request.example.json"))
        #expect(request.current.takenOn == CalendarDay("2026-12-01"))
        #expect(request.current.photos.map(\.pose) == [.front, .side])
        #expect(request.current.photos[0].jpeg.prefix(3) == Data([0xFF, 0xD8, 0xFF]))
        #expect(request.current.weightKg == 78.2 && request.current.waistCm == 84)
        #expect(request.earlier?.photos.map(\.pose) == [.front])
        #expect(request.earlier?.waistCm == nil)
        #expect(request.goals == [.muscleGain, .strength])
        #expect(request.heightCm == 180)
    }

    @Test func requestEncodesPhotosAsBase64WithSnakeCaseKeys() throws {
        let request = PhotoReviewRequest(
            current: .init(
                takenOn: CalendarDay("2026-12-01")!,
                photos: [.init(pose: .back, jpeg: Data([0xFF, 0xD8, 0xFF, 0xE0]))],
                measurements: BodyMeasurements(weightKg: 70)
            ),
            earlier: nil,
            goals: [.strength],
            heightCm: nil
        )
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        let current = try #require(json["current"] as? [String: Any])
        #expect(current["taken_on"] as? String == "2026-12-01")
        #expect(current["weight_kg"] as? Double == 70)
        #expect((current["photos"] as? [[String: Any]])?.first?["jpeg"] as? String == "/9j/4A==")
        #expect(json["height_cm"] == nil)
    }

    @Test func decodesReviewedExample() throws {
        let review = try JSONDecoder().decode(PhotoReview.self, from: Contract.data("photo-review-response.example.json"))
        #expect(review.outcome == .reviewed)
        #expect(review.observations.map(\.area) == [.shoulders, .posture])
        #expect(review.suggestions.count == 1)
        #expect(review.photoIssues == [.clothingDifferent])
        #expect(!review.seeAProfessional && !review.supportive)
        let again = try JSONDecoder().decode(PhotoReview.self, from: JSONEncoder().encode(review))
        #expect(again == review)
    }

    @Test func decodesUnclearExample() throws {
        let review = try JSONDecoder().decode(PhotoReview.self, from: Contract.data("photo-review-unclear-response.example.json"))
        #expect(review.outcome == .unclear)
        #expect(review.observations.isEmpty)
        #expect(review.photoIssues == [.lighting, .poseMismatch])
    }
}

@Suite("Eating-risk screen")
struct EatingRiskScreenTests {
    struct Case: Decodable {
        struct WeighIn: Decodable {
            var day: CalendarDay
            var weight_kg: Double
        }

        var name: String
        var goals: [Goal]
        var height_cm: Double?
        var latest: WeighIn
        var earlier: WeighIn?
        var reasons: [EatingRiskScreen.Reason]
    }

    @Test func sharedCases() throws {
        let cases = try JSONDecoder().decode([Case].self, from: Contract.data("eating-risk-cases.json"))
        #expect(cases.count >= 10)
        for item in cases {
            let reasons = EatingRiskScreen.assess(
                goals: item.goals,
                heightCm: item.height_cm,
                latest: .init(day: item.latest.day, weightKg: item.latest.weight_kg),
                earlier: item.earlier.map { .init(day: $0.day, weightKg: $0.weight_kg) }
            )
            #expect(reasons == item.reasons, "\(item.name)")
        }
    }

    @Test func usesTheLatestTwoCheckInsWithAWeight() {
        let checkIns = [
            PhotoCheckIn(takenAt: date("2026-10-01"), poses: [.front], measurements: BodyMeasurements(weightKg: 90)),
            PhotoCheckIn(takenAt: date("2026-11-03"), poses: [.front], measurements: BodyMeasurements(weightKg: 78)),
            PhotoCheckIn(takenAt: date("2026-11-20"), poses: [.front]),
            PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front], measurements: BodyMeasurements(weightKg: 72)),
        ]
        #expect(EatingRiskScreen.assess(goals: [.fatLoss], heightCm: nil, checkIns: checkIns.shuffled(), calendar: utc) == [.rapidWeightLoss])
        #expect(EatingRiskScreen.assess(goals: [.fatLoss], heightCm: nil, checkIns: [], calendar: utc).isEmpty)
    }

    @Test func countsDays() {
        #expect(CalendarDay("2026-11-03")!.days(until: CalendarDay("2026-12-01")!) == 28)
        #expect(CalendarDay("2026-12-01")!.days(until: CalendarDay("2026-11-30")!) == -1)
        #expect(CalendarDay("2024-02-28")!.days(until: CalendarDay("2024-03-01")!) == 2)
    }
}

@Suite("Photo review on check-ins")
struct PhotoReviewCheckInTests {
    @Test func checkInsSavedBeforeReviewsStillDecode() throws {
        let old = #"{"id":"6F9A1C2E-3B4D-4E5F-8A7B-9C0D1E2F3A4B","takenAt":0,"poses":["front"]}"#
        let checkIn = try JSONDecoder().decode(PhotoCheckIn.self, from: Data(old.utf8))
        #expect(checkIn.review == nil)
    }

    @Test func reviewRoundTripsWithItsCheckIn() throws {
        let stored = StoredPhotoReview(
            review: PhotoReview(outcome: .reviewed, summary: "Good work.", observations: [.init(area: .back, note: "Wider back.")]),
            reviewedAt: date("2026-12-02"),
            comparedWith: UUID()
        )
        let checkIn = PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front, .back], review: stored)
        let again = try JSONDecoder().decode(PhotoCheckIn.self, from: JSONEncoder().encode(checkIn))
        #expect(again == checkIn)
    }

    @Test func baselineIsTheLatestCheckInAtLeastTwoWeeksEarlier() {
        let first = PhotoCheckIn(takenAt: date("2026-09-01"), poses: [.front, .side])
        let month = PhotoCheckIn(takenAt: date("2026-11-03"), poses: [.front])
        let recent = PhotoCheckIn(takenAt: date("2026-11-25"), poses: [.front])
        let current = PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front, .side])
        let later = PhotoCheckIn(takenAt: date("2026-12-20"), poses: [.front])
        let all = [later, recent, current, first, month]
        #expect(CheckInComparison.reviewBaseline(for: current, in: all, calendar: utc)?.id == month.id)
        #expect(CheckInComparison.reviewBaseline(for: first, in: all, calendar: utc) == nil)
    }

    @Test func baselineFallsBackToTheEarliestWithAPoseInCommon() {
        let backOnly = PhotoCheckIn(takenAt: date("2026-10-01"), poses: [.back])
        let earliest = PhotoCheckIn(takenAt: date("2026-11-22"), poses: [.front])
        let recent = PhotoCheckIn(takenAt: date("2026-11-28"), poses: [.front])
        let current = PhotoCheckIn(takenAt: date("2026-12-01"), poses: [.front])
        #expect(CheckInComparison.reviewBaseline(for: current, in: [backOnly, earliest, recent, current], calendar: utc)?.id == earliest.id)
    }
}

@Suite("Supportive mode")
struct SupportiveModeTests {
    private let today = CalendarDay("2026-12-07")!

    @Test func blocksAddingAFatLossGoal() {
        let state = CoachState(profile: TrainingProfile(goals: [.strength]), supportiveMode: true)
        #expect(throws: CoachActionError.fatLossNotOffered) {
            try CoachAction.updateGoal(GoalUpdate(goals: [.fatLoss])).validate(against: state, today: today, equipment: nil)
        }
        #expect(throws: Never.self) {
            try CoachAction.updateGoal(GoalUpdate(goals: [.strength, .mobility])).validate(against: state, today: today, equipment: nil)
        }
    }

    @Test func doesNotStripAnExistingFatLossGoal() {
        let state = CoachState(profile: TrainingProfile(goals: [.fatLoss]), supportiveMode: true)
        #expect(throws: Never.self) {
            try CoachAction.updateGoal(GoalUpdate(goals: [.fatLoss, .strength])).validate(against: state, today: today, equipment: nil)
        }
    }

    @Test func allowsFatLossOtherwise() {
        let state = CoachState(profile: TrainingProfile(goals: [.strength]))
        #expect(throws: Never.self) {
            try CoachAction.updateGoal(GoalUpdate(goals: [.fatLoss])).validate(against: state, today: today, equipment: nil)
        }
    }

    @Test func profilesSavedWithoutHeightStillDecode() throws {
        let profile = try JSONDecoder().decode(TrainingProfile.self, from: Data(#"{"goals":["strength"]}"#.utf8))
        #expect(profile.heightCm == nil)
    }
}
