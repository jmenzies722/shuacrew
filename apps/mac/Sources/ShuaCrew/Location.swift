import CoreLocation

/// Where the Mac is, asked for only when Shua needs it ("near me", weather, travel time). Wi-Fi positioning: usually
/// street-level. Nothing is kept.
@MainActor
final class Location: NSObject, CLLocationManagerDelegate {
    static let shared = Location()
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func current() async -> CLLocation? {
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        if let l = manager.location, -l.timestamp.timeIntervalSinceNow < 120 { return l }
        return await withCheckedContinuation { c in
            waiting.append(c)
            manager.requestLocation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.finish(self?.manager.location) }
        }
    }

    /// A sentence for Shua: the place, the address, and the coordinates.
    func describe() async -> (ok: Bool, message: String) {
        guard let l = await current() else {
            let denied = manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
            return (false, denied ? "Location is off for ShuaCrew. It can be turned on in System Settings → Privacy & Security → Location Services." : "Couldn't get a location fix just now.")
        }
        let c = l.coordinate
        var text = String(format: "Coordinates %.5f, %.5f (within about %d m).", c.latitude, c.longitude, Int(l.horizontalAccuracy))
        if let p = try? await CLGeocoder().reverseGeocodeLocation(l).first {
            let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
            let place = [p.name != street ? p.name : nil, street.isEmpty ? nil : street, p.subLocality, p.locality, p.administrativeArea, p.postalCode, p.country]
                .compactMap { $0 }.filter { !$0.isEmpty }
            text = "Near " + place.joined(separator: ", ") + ". " + text
        }
        return (true, text)
    }

    private func finish(_ l: CLLocation?) {
        let w = waiting; waiting = []
        for c in w { c.resume(returning: l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in self.finish(l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
