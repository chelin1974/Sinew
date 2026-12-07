import Foundation

/// One of the three standard photos in a check-in. See docs/SPEC.md section 3.7.
public enum PhotoPose: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case front
    case side
    case back

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .front: "Front"
        case .side: "Side"
        case .back: "Back"
        }
    }

    /// How to stand, shown while taking the photo.
    public var instructions: String {
        switch self {
        case .front: "Face the camera, feet hip-width apart, arms relaxed a little away from your sides."
        case .side: "Turn so your right side faces the camera. Stand tall with your arms relaxed by your sides."
        case .back: "Turn your back to the camera, feet hip-width apart, arms relaxed a little away from your sides."
        }
    }
}

/// Optional measurements taken with a check-in, stored in metric units.
public struct BodyMeasurements: Codable, Sendable, Hashable {
    public var weightKg: Double?
    public var waistCm: Double?

    public init(weightKg: Double? = nil, waistCm: Double? = nil) {
        self.weightKg = weightKg
        self.waistCm = waistCm
    }

    /// Plausible values. Anything outside is treated as a typing mistake.
    public static let weightRange = 25.0...350.0
    public static let waistRange = 40.0...250.0

    public var isEmpty: Bool { weightKg == nil && waistCm == nil }

    /// Whether every value given is plausible.
    public var isValid: Bool {
        (weightKg.map(Self.weightRange.contains) ?? true) && (waistCm.map(Self.waistRange.contains) ?? true)
    }

    /// The change from `earlier` to this, for values present in both.
    public func change(since earlier: BodyMeasurements) -> BodyMeasurements {
        BodyMeasurements(
            weightKg: weightKg.flatMap { now in earlier.weightKg.map { now - $0 } },
            waistCm: waistCm.flatMap { now in earlier.waistCm.map { now - $0 } }
        )
    }
}

/// A set of progress photos taken on the same occasion.
///
/// The photos themselves live in the app's encrypted on-device vault, keyed by the
/// check-in's ID and pose; this records which ones exist.
public struct PhotoCheckIn: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var takenAt: Date
    /// The poses photographed, in `PhotoPose.allCases` order.
    public private(set) var poses: [PhotoPose]
    public var measurements: BodyMeasurements
    /// AI notes, if the user asked for a review.
    public var review: StoredPhotoReview?

    public init(
        id: UUID = UUID(),
        takenAt: Date,
        poses: some Sequence<PhotoPose>,
        measurements: BodyMeasurements = BodyMeasurements(),
        review: StoredPhotoReview? = nil
    ) {
        self.id = id
        self.takenAt = takenAt
        self.poses = Self.ordered(poses)
        self.measurements = measurements
        self.review = review
    }

    private enum CodingKeys: String, CodingKey {
        case id, takenAt, poses, measurements, review
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        takenAt = try container.decode(Date.self, forKey: .takenAt)
        poses = Self.ordered(try container.decode([PhotoPose].self, forKey: .poses))
        measurements = try container.decodeIfPresent(BodyMeasurements.self, forKey: .measurements) ?? BodyMeasurements()
        review = try container.decodeIfPresent(StoredPhotoReview.self, forKey: .review)
    }

    public func has(_ pose: PhotoPose) -> Bool { poses.contains(pose) }

    public mutating func remove(_ pose: PhotoPose) {
        poses.removeAll { $0 == pose }
    }

    /// Poses both check-ins have, so they can be compared.
    public func commonPoses(with other: PhotoCheckIn) -> [PhotoPose] {
        poses.filter(other.has)
    }

    private static func ordered(_ poses: some Sequence<PhotoPose>) -> [PhotoPose] {
        let set = Set(poses)
        return PhotoPose.allCases.filter(set.contains)
    }
}

/// Choosing what to compare.
public enum CheckInComparison {
    /// The default pair to compare: the first check-in and the latest one.
    /// Nil when there are fewer than two check-ins with a pose in common.
    public static func defaultPair(_ checkIns: [PhotoCheckIn]) -> (before: PhotoCheckIn, after: PhotoCheckIn)? {
        let sorted = checkIns.sorted { $0.takenAt < $1.takenAt }
        guard let latest = sorted.last else { return nil }
        guard let first = sorted.dropLast().first(where: { !$0.commonPoses(with: latest).isEmpty }) else { return nil }
        return (first, latest)
    }

    /// The check-in an AI review of `checkIn` compares with: the latest earlier one at least
    /// `minimumDays` before it with a pose in common, or failing that the earliest with one.
    /// Nil for a first check-in.
    public static func reviewBaseline(
        for checkIn: PhotoCheckIn,
        in checkIns: [PhotoCheckIn],
        minimumDays: Int = 14,
        calendar: Calendar = .current
    ) -> PhotoCheckIn? {
        let day = CalendarDay(checkIn.takenAt, calendar: calendar)
        let candidates = checkIns
            .filter { $0.id != checkIn.id && $0.takenAt < checkIn.takenAt && !$0.commonPoses(with: checkIn).isEmpty }
            .sorted { $0.takenAt < $1.takenAt }
        let spaced = candidates.last { CalendarDay($0.takenAt, calendar: calendar).days(until: day) >= minimumDays }
        return spaced ?? candidates.first
    }

    /// Puts two check-ins in time order.
    public static func ordered(_ a: PhotoCheckIn, _ b: PhotoCheckIn) -> (before: PhotoCheckIn, after: PhotoCheckIn) {
        a.takenAt <= b.takenAt ? (a, b) : (b, a)
    }
}
