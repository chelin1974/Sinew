import Foundation

/// `POST /v1/photos/review`: asks for AI notes on a check-in. See docs/SPEC.md section 3.7.
///
/// Opt-in for each check-in. The photos are downscaled on the phone, analysed in memory
/// on the server, and never stored there. Nothing that identifies the user is sent.
/// Examples: `contract/photo-review-request.example.json`.
public struct PhotoReviewRequest: Codable, Sendable, Hashable {
    /// The check-in to review.
    public var current: CheckIn
    /// An earlier check-in to compare with, if there is one.
    public var earlier: CheckIn?
    public var goals: [Goal]
    public var heightCm: Double?

    public init(current: CheckIn, earlier: CheckIn?, goals: [Goal], heightCm: Double?) {
        self.current = current
        self.earlier = earlier
        self.goals = goals
        self.heightCm = heightCm
    }

    enum CodingKeys: String, CodingKey {
        case current, earlier, goals
        case heightCm = "height_cm"
    }

    /// The longest side of each photo, in pixels.
    public static let maxDimension = 1280
    /// The largest JPEG the server accepts.
    public static let maxPhotoBytes = 1_500_000

    public struct CheckIn: Codable, Sendable, Hashable {
        public var takenOn: CalendarDay
        public var photos: [Photo]
        public var weightKg: Double?
        public var waistCm: Double?

        public init(takenOn: CalendarDay, photos: [Photo], measurements: BodyMeasurements = BodyMeasurements()) {
            self.takenOn = takenOn
            self.photos = photos
            weightKg = measurements.weightKg
            waistCm = measurements.waistCm
        }

        enum CodingKeys: String, CodingKey {
            case photos
            case takenOn = "taken_on"
            case weightKg = "weight_kg"
            case waistCm = "waist_cm"
        }
    }

    public struct Photo: Codable, Sendable, Hashable {
        public var pose: PhotoPose
        /// Coded as base64.
        public var jpeg: Data

        public init(pose: PhotoPose, jpeg: Data) {
            self.pose = pose
            self.jpeg = jpeg
        }
    }
}

/// AI notes on a check-in, as the API returns them and as the app keeps them.
public struct PhotoReview: Codable, Sendable, Hashable {
    public enum Outcome: String, Codable, Sendable, Hashable {
        /// Notes on visible changes.
        case reviewed
        /// The photos weren't clear or comparable enough, so there are no notes.
        case unclear
    }

    public enum Area: String, Codable, Sendable, Hashable, CaseIterable {
        case shoulders, chest, arms, back, core, hips, legs, posture, overall

        public var displayName: String {
            switch self {
            case .shoulders: "Shoulders"
            case .chest: "Chest"
            case .arms: "Arms"
            case .back: "Back"
            case .core: "Core"
            case .hips: "Hips"
            case .legs: "Legs"
            case .posture: "Posture"
            case .overall: "Overall"
            }
        }
    }

    public enum PhotoIssue: String, Codable, Sendable, Hashable, CaseIterable {
        case lighting, blurry, distance, poseMismatch, clothingDifferent, bodyNotVisible

        /// A tip for next time.
        public var advice: String {
            switch self {
            case .lighting: "Use even light from the front, such as facing a window."
            case .blurry: "Hold the phone still or use the timer."
            case .distance: "Stand at the same distance each time so your whole body fits the outline."
            case .poseMismatch: "Match the pose outline so the photos line up."
            case .clothingDifferent: "Wear similar clothes each time."
            case .bodyNotVisible: "Make sure your whole body is in the frame."
            }
        }
    }

    public struct Observation: Codable, Sendable, Hashable {
        public var area: Area
        public var note: String

        public init(area: Area, note: String) {
            self.area = area
            self.note = note
        }
    }

    public var outcome: Outcome
    /// One or two sentences.
    public var summary: String
    public var observations: [Observation]
    /// How the changes connect to training, for example "keep the current pulling volume".
    public var suggestions: [String]
    public var photoIssues: [PhotoIssue]
    /// The reviewer saw something it won't comment on. The app suggests a professional.
    public var seeAProfessional: Bool
    /// The server's eating-risk screen found something, so the notes avoid size and
    /// leanness and the app shows a support link.
    public var supportive: Bool

    public init(
        outcome: Outcome,
        summary: String,
        observations: [Observation] = [],
        suggestions: [String] = [],
        photoIssues: [PhotoIssue] = [],
        seeAProfessional: Bool = false,
        supportive: Bool = false
    ) {
        self.outcome = outcome
        self.summary = summary
        self.observations = observations
        self.suggestions = suggestions
        self.photoIssues = photoIssues
        self.seeAProfessional = seeAProfessional
        self.supportive = supportive
    }

    enum CodingKeys: String, CodingKey {
        case outcome, summary, observations, suggestions, supportive
        case photoIssues = "photo_issues"
        case seeAProfessional = "see_a_professional"
    }
}

/// A review kept with its check-in.
public struct StoredPhotoReview: Codable, Sendable, Hashable {
    public var review: PhotoReview
    public var reviewedAt: Date
    /// The check-in it was compared with, if any.
    public var comparedWith: UUID?

    public init(review: PhotoReview, reviewedAt: Date, comparedWith: UUID?) {
        self.review = review
        self.reviewedAt = reviewedAt
        self.comparedWith = comparedWith
    }
}
