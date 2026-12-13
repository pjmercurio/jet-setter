import CoreLocation
import Foundation

/// Finds the main airport (or multi-airport city) near the user, for the
/// From field. Uses the Mac's location once; nothing is stored or sent
/// anywhere except Apple's geocoder (to name the town).
@MainActor
final class NearestAirport: NSObject, CLLocationManagerDelegate {
    static let shared = NearestAirport()

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// The nearest major airport, or nil without location access.
    func find() async -> Place? {
        flightsLog.notice("nearest: auth status \(self.manager.authorizationStatus.rawValue)")
        guard let loc = await location() else {
            flightsLog.notice("nearest: no location; trying network estimate")
            return await byNetwork()
        }
        flightsLog.notice("nearest: got location ±\(Int(loc.horizontalAccuracy))m")
        await Places.loadDirectories()
        flightsLog.notice("nearest: directories loaded \(Places.directoriesLoaded)")
        let lat = loc.coordinate.latitude, lon = loc.coordinate.longitude

        // Prefer the metro area's main code: the town's name in autocomplete
        // ranks big airports and multi-airport cities first (e.g. La Jolla →
        // San Diego → SAN), as long as it's within reach.
        if let mark = await Self.placemark(loc) {
            flightsLog.notice("nearest: town \(mark.locality ?? "-", privacy: .public)")
            for name in [mark.locality, mark.subAdministrativeArea].compactMap({ $0 }) {
                let hits = (try? await Places.search(name)) ?? []
                if let p = hits.first(where: { within($0.code, lat, lon, km: 120) }) {
                    flightsLog.notice("nearest: \(p.code, privacy: .public) via town name")
                    return p
                }
            }
        }
        // Otherwise the closest city that has an airport.
        guard let near = Places.nearestCity(lat: lat, lon: lon), near.km < 250 else {
            flightsLog.notice("nearest: no city within 250 km (directories loaded: \(Places.directoriesLoaded))")
            return nil
        }
        flightsLog.notice("nearest: \(near.code, privacy: .public) as closest city")
        let hits = (try? await Places.search(near.code)) ?? []
        return hits.first { $0.code == near.code }
            ?? Place(code: near.code, name: Places.cityName(near.code) ?? near.code, cityName: nil,
                     country: Places.country(near.code), kind: .city)
    }

    /// Without Location access: Travelpayouts' estimate of the nearest city
    /// from the network connection.
    private func byNetwork() async -> Place? {
        guard let url = URL(string: "https://www.travelpayouts.com/whereami?locale=en"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["iata"] as? String, !code.isEmpty else { return nil }
        flightsLog.notice("nearest: \(code, privacy: .public) from network estimate")
        let hits = (try? await Places.search(code)) ?? []
        return hits.first { $0.code == code }
            ?? Place(code: code, name: obj["name"] as? String ?? code, cityName: nil,
                     country: obj["country_name"] as? String, kind: .city)
    }

    /// Reverse-geocodes, giving up after 6 seconds.
    private static func placemark(_ loc: CLLocation) async -> CLPlacemark? {
        await withTaskGroup(of: CLPlacemark?.self) { g in
            g.addTask { try? await CLGeocoder().reverseGeocodeLocation(loc).first }
            g.addTask { try? await Task.sleep(for: .seconds(6)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    private func within(_ code: String, _ lat: Double, _ lon: Double, km: Double) -> Bool {
        guard let p = Places.location(code) else { return false }
        return CLLocation(latitude: lat, longitude: lon).distance(from: CLLocation(latitude: p.lat, longitude: p.lon)) < km * 1000
    }

    private func location() async -> CLLocation? {
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        default: break
        }
        if let l = manager.location, Date().timeIntervalSince(l.timestamp) < 3600 { return l }
        return await withCheckedContinuation { c in
            waiting.append(c)
            guard waiting.count == 1 else { return }
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
            // Don't wait forever on an unanswered permission prompt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.finish(nil) }
        }
    }

    private func finish(_ l: CLLocation?) {
        let w = waiting
        waiting = []
        w.forEach { $0.resume(returning: l) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: finish(nil)
            default: if !waiting.isEmpty { manager.requestLocation() }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in finish(locations.last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(nil) }
    }
}
