import CoreLocation
import Foundation

/// A GPS fix. Location comes only from the phone; nothing in the app can set it.
struct Fix: Equatable, Codable {
    var lat: Double
    var lon: Double
    var accuracy: Double
    var time: Date
    /// True when this is the last fix saved on disk rather than a live reading.
    var saved: Bool
}

/// Core Location, when-in-use. The last fix is kept on disk so the app opens indoors.
/// Moves under 50 m are ignored, so directions are computed once and cached.
final class LocationSource: NSObject, CLLocationManagerDelegate {
    static let minimumMove: CLLocationDistance = 50
    private static let storageKey = "lastFix"

    private let manager = CLLocationManager()
    /// Called on the main thread whenever the fix moves 50 m or more (or the first time).
    var onFix: ((Fix) -> Void)?
    /// Called on the main thread with every reading, for the status line.
    var onStatus: ((Fix?, CLAuthorizationStatus) -> Void)?

    private(set) var current: Fix?
    private(set) var latest: Fix?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        if let data = UserDefaults.standard.data(forKey: LocationSource.storageKey),
           var fix = try? JSONDecoder().decode(Fix.self, from: data) {
            fix.saved = true
            current = fix
            latest = fix
        }
    }

    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    func start() {
        if let current { onFix?(current) }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
        onStatus?(latest, manager.authorizationStatus)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
        onStatus?(latest, manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0 else { return }
        let fix = Fix(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                      accuracy: loc.horizontalAccuracy, time: loc.timestamp, saved: false)
        latest = fix
        if let data = try? JSONEncoder().encode(fix) { UserDefaults.standard.set(data, forKey: LocationSource.storageKey) }
        let moved: Bool
        if let c = current {
            moved = loc.distance(from: CLLocation(latitude: c.lat, longitude: c.lon)) >= LocationSource.minimumMove
        } else {
            moved = true
        }
        if moved || current?.saved == true {
            let shouldRecompute = moved || current == nil
            current = fix
            if shouldRecompute { onFix?(fix) }
        }
        onStatus?(fix, manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onStatus?(latest, manager.authorizationStatus)
    }
}
