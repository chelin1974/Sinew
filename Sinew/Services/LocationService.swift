import CoreLocation
import Observation
import SinewKit

/// One-shot location readings for recognising the gym, using "While using the app"
/// permission only. Nothing here runs in the background.
@MainActor
@Observable
final class LocationService: NSObject {
    enum Authorization: Equatable {
        case notDetermined
        case denied
        case authorized
    }

    private(set) var authorization: Authorization = .notDetermined

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var authorizationWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var fixWaiters: [CheckedContinuation<LocationFix?, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        authorization = Self.authorization(from: manager.authorizationStatus)
    }

    /// Asks for permission the first time; afterwards returns the current answer.
    func requestAuthorizationIfNeeded() async -> Authorization {
        guard authorization == .notDetermined else { return authorization }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            authorizationWaiters.append(continuation)
            if authorizationWaiters.count == 1 {
                manager.requestWhenInUseAuthorization()
            }
        }
        return authorization
    }

    /// A single location reading, or nil without permission or if location is unavailable.
    func currentFix() async -> LocationFix? {
        guard await requestAuthorizationIfNeeded() == .authorized else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<LocationFix?, Never>) in
            fixWaiters.append(continuation)
            if fixWaiters.count == 1 {
                manager.requestLocation()
            }
        }
    }

    // MARK: Delegate handling (main actor)

    private func authorizationChanged(_ status: CLAuthorizationStatus) {
        authorization = Self.authorization(from: status)
        guard authorization != .notDetermined else { return }
        let waiters = authorizationWaiters
        authorizationWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func deliver(_ fix: LocationFix?) {
        let waiters = fixWaiters
        fixWaiters.removeAll()
        waiters.forEach { $0.resume(returning: fix) }
    }

    private static func authorization(from status: CLAuthorizationStatus) -> Authorization {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways: .authorized
        case .notDetermined: .notDetermined
        default: .denied
        }
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationChanged(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let fix = LocationFix(
            coordinate: GeoCoordinate(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude),
            accuracy: last.horizontalAccuracy
        )
        Task { @MainActor in
            self.deliver(fix)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in
            self.deliver(nil)
        }
    }
}
