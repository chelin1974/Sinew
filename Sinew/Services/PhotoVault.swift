import Foundation
import Observation
import SinewKit
import UIKit

/// Progress photos, kept only on this phone (docs/SPEC.md sections 3.7 and 8).
///
/// - Photos are JPEG files with complete file protection: unreadable while the phone is locked.
/// - The folder is excluded from iCloud and computer backups, so photos never leave the device.
/// - Photos are re-encoded on save, which drops camera metadata such as location.
/// - Nothing here is ever written to the shared photo library.
@MainActor
@Observable
final class PhotoVault {
    /// Newest first.
    private(set) var checkIns: [PhotoCheckIn] = []
    private(set) var schedule = CheckInSchedule()

    @ObservationIgnored private let directory: URL?
    @ObservationIgnored private let index: PersistedFile<Snapshot>
    @ObservationIgnored private var memoryPhotos: [String: Data] = [:]
    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()

    private struct Snapshot: Codable {
        var checkIns: [PhotoCheckIn]
        var schedule: CheckInSchedule
    }

    /// Longest side of a saved photo, in pixels.
    static let maxPixelSize: CGFloat = 2048
    static let jpegQuality: CGFloat = 0.85

    enum VaultError: Error, Equatable {
        case noPhotos
        case unreadableImage
        case invalidMeasurements
        case couldNotSave
    }

    /// - Parameter directory: Where to keep photos. `nil` keeps them in memory (previews and tests).
    init(directory: URL?) {
        self.directory = directory
        index = PersistedFile(
            url: directory?.appendingPathComponent("index.json"),
            protection: .completeFileProtection
        )
        if let directory {
            Self.prepare(directory)
        }
        if let snapshot = index.load() {
            checkIns = snapshot.checkIns.sorted { $0.takenAt > $1.takenAt }
            schedule = snapshot.schedule
        }
    }

    /// The default location: `ProgressPhotos` in Application Support.
    nonisolated static func defaultDirectory() -> URL? {
        PersistedFile<Data>.applicationSupport("ProgressPhotos")
    }

    var latest: PhotoCheckIn? { checkIns.first }

    func checkIn(_ id: UUID) -> PhotoCheckIn? {
        checkIns.first { $0.id == id }
    }

    // MARK: Saving

    /// Saves a new check-in from the photos taken. Images are downscaled and re-encoded.
    @discardableResult
    func add(photos: [PhotoPose: UIImage], measurements: BodyMeasurements, takenAt: Date = Date()) throws(VaultError) -> PhotoCheckIn {
        guard !photos.isEmpty else { throw .noPhotos }
        guard measurements.isValid else { throw .invalidMeasurements }

        let checkIn = PhotoCheckIn(takenAt: takenAt, poses: photos.keys, measurements: measurements)
        var written: [PhotoPose] = []
        for (pose, image) in photos {
            guard let data = Self.encode(image) else {
                written.forEach { removePhoto(checkIn.id, $0) }
                throw .unreadableImage
            }
            do {
                try write(data, checkIn.id, pose)
                written.append(pose)
            } catch {
                written.forEach { removePhoto(checkIn.id, $0) }
                throw .couldNotSave
            }
        }

        checkIns.insert(checkIn, at: 0)
        checkIns.sort { $0.takenAt > $1.takenAt }
        save()
        return checkIn
    }

    /// Keeps AI notes with a check-in, or removes them with nil.
    func setReview(_ review: StoredPhotoReview?, for id: UUID) {
        guard let index = checkIns.firstIndex(where: { $0.id == id }) else { return }
        checkIns[index].review = review
        save()
    }

    func updateMeasurements(_ measurements: BodyMeasurements, for id: UUID) throws(VaultError) {
        guard measurements.isValid else { throw .invalidMeasurements }
        guard let index = checkIns.firstIndex(where: { $0.id == id }) else { return }
        checkIns[index].measurements = measurements
        save()
    }

    /// Deletes a check-in and its photos.
    func delete(_ id: UUID) {
        guard let checkIn = checkIn(id) else { return }
        checkIn.poses.forEach { removePhoto(id, $0) }
        if let directory {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(id.uuidString, isDirectory: true))
        }
        checkIns.removeAll { $0.id == id }
        save()
    }

    /// Deletes every check-in and photo, keeping the schedule.
    func deleteAll() {
        checkIns.map(\.id).forEach(delete)
    }

    func updateSchedule(_ change: (inout CheckInSchedule) -> Void) {
        change(&schedule)
        save()
    }

    // MARK: Reading

    func image(_ checkInID: UUID, _ pose: PhotoPose) -> UIImage? {
        guard let data = read(checkInID, pose) else { return nil }
        return UIImage(data: data)
    }

    /// The stored JPEG, decrypted. Only for sending to AI review; never written anywhere else.
    func photoData(_ checkInID: UUID, _ pose: PhotoPose) -> Data? {
        read(checkInID, pose)
    }

    /// A small version for lists, cached in memory.
    func thumbnail(_ checkInID: UUID, _ pose: PhotoPose, maxPixelSize: CGFloat = 300) -> UIImage? {
        let key = "\(checkInID.uuidString)-\(pose.rawValue)-\(Int(maxPixelSize))" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = image(checkInID, pose) else { return nil }
        let thumbnail = Self.resized(image, maxPixelSize: maxPixelSize)
        thumbnails.setObject(thumbnail, forKey: key)
        return thumbnail
    }

    // MARK: Files

    private func fileURL(_ checkInID: UUID, _ pose: PhotoPose) -> URL? {
        directory?
            .appendingPathComponent(checkInID.uuidString, isDirectory: true)
            .appendingPathComponent("\(pose.rawValue).jpg")
    }

    private func write(_ data: Data, _ checkInID: UUID, _ pose: PhotoPose) throws {
        guard let url = fileURL(checkInID, pose) else {
            memoryPhotos["\(checkInID)-\(pose)"] = data
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func read(_ checkInID: UUID, _ pose: PhotoPose) -> Data? {
        guard let url = fileURL(checkInID, pose) else { return memoryPhotos["\(checkInID)-\(pose)"] }
        return try? Data(contentsOf: url)
    }

    private func removePhoto(_ checkInID: UUID, _ pose: PhotoPose) {
        thumbnails.removeAllObjects()
        guard let url = fileURL(checkInID, pose) else {
            memoryPhotos["\(checkInID)-\(pose)"] = nil
            return
        }
        try? FileManager.default.removeItem(at: url)
    }

    private func save() {
        index.save(Snapshot(checkIns: checkIns, schedule: schedule))
    }

    /// Creates the folder, protects it and keeps it out of backups.
    private static func prepare(_ directory: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: Images

    /// Downscales and re-encodes as JPEG, which also drops EXIF metadata such as location.
    static func encode(_ image: UIImage) -> Data? {
        resized(image, maxPixelSize: maxPixelSize).jpegData(compressionQuality: jpegQuality)
    }

    /// A smaller JPEG for AI review: at most `PhotoReviewRequest.maxDimension` pixels on the
    /// longest side and under `PhotoReviewRequest.maxPhotoBytes`. Safe to call off the main actor.
    nonisolated static func reviewJPEG(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let small = resized(image, maxPixelSize: CGFloat(PhotoReviewRequest.maxDimension))
        for quality in [0.8, 0.65, 0.5, 0.35] as [CGFloat] {
            if let jpeg = small.jpegData(compressionQuality: quality), jpeg.count <= PhotoReviewRequest.maxPhotoBytes {
                return jpeg
            }
        }
        return nil
    }

    /// `image` drawn upright with its longest side at most `maxPixelSize` pixels.
    nonisolated static func resized(_ image: UIImage, maxPixelSize: CGFloat) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longest = max(pixelWidth, pixelHeight)
        let factor = longest > maxPixelSize ? maxPixelSize / longest : 1
        let size = CGSize(width: (pixelWidth * factor).rounded(), height: (pixelHeight * factor).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
