import Foundation
import CoreLocation

/// CLLocationManager wrapper: continuous updates while a map screen is open,
/// so "vị trí hiện tại" is ready the moment the user taps, instead of a
/// one-shot request that races the UI. Authorization is requested proactively
/// on start() — showsUserLocation alone never prompts.
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var coordinate: CLLocationCoordinate2D?
    @Published var horizontalAccuracy: Double?
    @Published var authorizationDenied = false
    /// When the current coordinate was actually measured. The seed value
    /// from `manager.location` can be minutes old (previous session/place),
    /// so field actions check this before trusting it as "current".
    private(set) var lastFixDate: Date?

    var fixAgeSeconds: TimeInterval? {
        lastFixDate.map { Date().timeIntervalSince($0) }
    }
    var isStaleFix: Bool { (fixAgeSeconds ?? .infinity) > 60 }

    private let manager = CLLocationManager()
    private var wantsUpdates = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        if let last = manager.location {
            coordinate = last.coordinate
            horizontalAccuracy = last.horizontalAccuracy
            lastFixDate = last.timestamp
        }
    }

    /// Begin location updates, requesting permission if needed.
    func start() {
        wantsUpdates = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            authorizationDenied = true
        default:
            authorizationDenied = false
            manager.startUpdatingLocation()
        }
    }

    func stop() {
        wantsUpdates = false
        manager.stopUpdatingLocation()
    }

    /// Back-compat entry point used by buttons: ensure updates are running.
    func requestLocation() {
        start()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            authorizationDenied = false
            if wantsUpdates { manager.startUpdatingLocation() }
        case .denied, .restricted:
            authorizationDenied = true
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.horizontalAccuracy >= 0 else { return }
        // Ignore cached fixes iOS replays on start (old timestamp).
        guard Date().timeIntervalSince(last.timestamp) < 30 else { return }
        coordinate = last.coordinate
        horizontalAccuracy = last.horizontalAccuracy
        lastFixDate = last.timestamp
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient GPS errors are common indoors; keep last known coordinate
        // and let continuous updates recover. Denial is surfaced separately.
        if (error as? CLError)?.code == .denied {
            authorizationDenied = true
        }
    }
}
