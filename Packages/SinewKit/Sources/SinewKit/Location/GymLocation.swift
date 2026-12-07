import Foundation

/// A point on Earth in degrees (WGS 84, as reported by Core Location).
public struct GeoCoordinate: Codable, Sendable, Hashable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Mean Earth radius in metres.
    static let earthRadius = 6_371_000.0

    /// Great-circle distance in metres (haversine formula).
    public func distance(to other: GeoCoordinate) -> Double {
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let sinLat = sin(dLat / 2)
        let sinLon = sin(dLon / 2)
        let a = sinLat * sinLat + cos(lat1) * cos(lat2) * sinLon * sinLon
        return 2 * Self.earthRadius * asin(min(1, sqrt(a)))
    }
}

/// A location reading from the device.
public struct LocationFix: Sendable, Hashable {
    public var coordinate: GeoCoordinate
    /// Horizontal accuracy in metres: the radius the true position is likely within.
    public var accuracy: Double

    public init(coordinate: GeoCoordinate, accuracy: Double) {
        self.coordinate = coordinate
        self.accuracy = accuracy
    }
}

/// Where a gym is, saved on the device only. See docs/SPEC.md sections 3.4 and 8.
public struct GymLocation: Codable, Sendable, Hashable {
    /// Default matching radius: covers a large gym building and its car park.
    public static let defaultRadius = 150.0

    public var coordinate: GeoCoordinate
    /// How close (in metres) the user must be to count as at this gym.
    public var radius: Double

    public init(coordinate: GeoCoordinate, radius: Double = GymLocation.defaultRadius) {
        self.coordinate = coordinate
        self.radius = radius
    }
}

/// The result of working out which saved gym the user is at.
public enum GymMatch: Sendable, Hashable {
    /// The user is at this gym.
    case at(Gym, distance: Double)
    /// Several saved gyms are close enough that Sinew can't tell them apart; ask the user.
    /// Ordered nearest first.
    case ambiguous([Gym])
    /// The user isn't at any saved gym.
    case noMatch
    /// The location reading is too inaccurate to decide; ask the user.
    case unreliable
}

/// Works out which saved gym the user is at from a location reading.
///
/// A gym matches when the reading is inside its radius, with some allowance for
/// the reading's inaccuracy. When several gyms match and the nearest isn't clearly
/// nearer, the result is `.ambiguous` so the app asks instead of guessing.
public struct GymMatcher: Sendable {
    /// Readings less accurate than this (in metres) are not used.
    public var maximumAccuracy: Double
    /// The most inaccuracy (in metres) added to a gym's radius.
    public var accuracyAllowance: Double
    /// How much nearer (in metres) the nearest gym must be than the next to be chosen on its own.
    public var ambiguityMargin: Double

    public init(maximumAccuracy: Double = 200, accuracyAllowance: Double = 50, ambiguityMargin: Double = 75) {
        self.maximumAccuracy = maximumAccuracy
        self.accuracyAllowance = accuracyAllowance
        self.ambiguityMargin = ambiguityMargin
    }

    public func match(_ fix: LocationFix, gyms: [Gym]) -> GymMatch {
        guard fix.accuracy >= 0, fix.accuracy <= maximumAccuracy else { return .unreliable }

        let allowance = min(fix.accuracy, accuracyAllowance)
        var nearby: [(gym: Gym, distance: Double)] = []
        for gym in gyms {
            guard let location = gym.location else { continue }
            let distance = fix.coordinate.distance(to: location.coordinate)
            if distance <= location.radius + allowance {
                nearby.append((gym: gym, distance: distance))
            }
        }
        nearby.sort { $0.distance < $1.distance }

        guard let nearest = nearby.first else { return .noMatch }
        if nearby.count > 1, nearby[1].distance - nearest.distance < ambiguityMargin {
            return .ambiguous(nearby.map(\.gym))
        }
        return .at(nearest.gym, distance: nearest.distance)
    }
}
