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

private func date(_ day: String) -> Date {
    CalendarDay(day)!.startDate(in: utc).addingTimeInterval(12 * 3600)
}

/// A large test photo, so downscaling has something to do.
@MainActor
private func photo(width: CGFloat = 3000, height: CGFloat = 4000) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
        UIColor.systemOrange.setFill()
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
}

/// Records requests and answers with `result`.
private actor FakeReviewService: PhotoReviewService {
    var requests: [PhotoReviewRequest] = []
    var result: Result<PhotoReview, PhotoReviewServiceError>

    init(_ result: Result<PhotoReview, PhotoReviewServiceError>) {
        self.result = result
    }

    func review(_ request: PhotoReviewRequest) async throws -> PhotoReview {
        requests.append(request)
        return try result.get()
    }
}

private let notes = PhotoReview(
    outcome: .reviewed,
    summary: "Steady progress.",
    observations: [.init(area: .shoulders, note: "More shape through the shoulders.")]
)

@Suite("AI photo review")
@MainActor
struct PhotoReviewModelTests {
    private func model(_ service: FakeReviewService?) -> AppModel {
        AppModel.preview(photoReviewService: service, calendar: utc)
    }

    @Test func sendsTheCheckInAndItsBaselineThenKeepsTheNotes() async throws {
        let service = FakeReviewService(.success(notes))
        let model = model(service)
        model.setHeight(180)
        let earlier = try model.photoVault.add(
            photos: [.front: photo(), .back: photo()], measurements: BodyMeasurements(weightKg: 80), takenAt: date("2026-11-03")
        )
        let current = try model.photoVault.add(
            photos: [.front: photo(), .side: photo()], measurements: BodyMeasurements(weightKg: 79), takenAt: date("2026-12-01")
        )

        let stored = try await model.requestPhotoReview(for: current.id, now: date("2026-12-02"))
        #expect(stored.review == notes)
        #expect(stored.comparedWith == earlier.id)
        #expect(model.photoVault.checkIn(current.id)?.review == stored)

        let requests = await service.requests
        let request = try #require(requests.first)
        #expect(request.current.takenOn == CalendarDay("2026-12-01"))
        #expect(request.current.photos.map(\.pose) == [.front, .side])
        #expect(request.earlier?.photos.map(\.pose) == [.front], "only poses both check-ins have")
        #expect(request.current.weightKg == 79)
        #expect(request.heightCm == 180)
        for sent in request.current.photos + (request.earlier?.photos ?? []) {
            #expect(sent.jpeg.count <= PhotoReviewRequest.maxPhotoBytes)
            let image = try #require(UIImage(data: sent.jpeg))
            #expect(max(image.size.width, image.size.height) * image.scale <= CGFloat(PhotoReviewRequest.maxDimension))
        }
    }

    @Test func firstCheckInIsSentAlone() async throws {
        let service = FakeReviewService(.success(notes))
        let model = model(service)
        let only = try model.photoVault.add(photos: [.front: photo()], measurements: BodyMeasurements(), takenAt: date("2026-12-01"))
        let stored = try await model.requestPhotoReview(for: only.id)
        #expect(stored.comparedWith == nil)
        let requests = await service.requests
        #expect(requests.count == 1 && requests[0].earlier == nil)
    }

    @Test func needsAServer() async throws {
        let model = model(nil)
        let checkIn = try model.photoVault.add(photos: [.front: photo()], measurements: BodyMeasurements())
        #expect(!model.canReviewPhotos)
        await #expect(throws: AppModel.PhotoReviewFailure.notConfigured) {
            try await model.requestPhotoReview(for: checkIn.id)
        }
    }

    @Test func reportsServerErrorsAndKeepsNothing() async throws {
        let service = FakeReviewService(.failure(.server(status: 503, code: "review_busy")))
        let model = model(service)
        let checkIn = try model.photoVault.add(photos: [.front: photo()], measurements: BodyMeasurements())
        await #expect(throws: AppModel.PhotoReviewFailure.service(PhotoReviewServiceError.server(status: 503, code: "review_busy").message)) {
            try await model.requestPhotoReview(for: checkIn.id)
        }
        #expect(model.photoVault.checkIn(checkIn.id)?.review == nil)
    }

    @Test func notesCanBeDeleted() async throws {
        let model = model(FakeReviewService(.success(notes)))
        let checkIn = try model.photoVault.add(photos: [.front: photo()], measurements: BodyMeasurements())
        try await model.requestPhotoReview(for: checkIn.id)
        model.deletePhotoReview(for: checkIn.id)
        #expect(model.photoVault.checkIn(checkIn.id)?.review == nil)
        #expect(model.photoVault.checkIn(checkIn.id)?.poses == [.front], "photos stay")
    }

    @Test func riskScreenTurnsOnSupportiveModeForTheCoach() throws {
        let model = model(nil)
        model.setHeight(170)
        try model.photoVault.add(photos: [.front: photo(width: 30, height: 40)], measurements: BodyMeasurements(weightKg: 60), takenAt: date("2026-11-03"))
        #expect(!model.coachState.supportiveMode)
        try model.photoVault.add(photos: [.front: photo(width: 30, height: 40)], measurements: BodyMeasurements(weightKg: 54), takenAt: date("2026-12-01"))
        #expect(model.eatingRiskReasons == [.rapidWeightLoss])
        #expect(model.coachState.supportiveMode)
    }

    @Test func supportResourceDependsOnRegion() {
        #expect(SupportResource.forRegion("GB").name == "Beat")
        #expect(SupportResource.forRegion("US").url.host() == "findahelpline.com")
        #expect(SupportResource.forRegion(nil).url.host() == "findahelpline.com")
    }

    @Test func errorMessagesForReviewCodes() {
        #expect(PhotoReviewServiceError.server(status: 503, code: "review_busy").message.contains("busy"))
        #expect(PhotoReviewServiceError.server(status: 401, code: "unauthorized").message.contains("token"))
        #expect(PhotoReviewServiceError.server(status: 413, code: "too_large").message.contains("photos"))
    }
}
