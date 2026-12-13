import CoreLocation
import Foundation

/// Live flight data from free, keyless sources:
/// - adsbdb.com: the airline and the route a callsign usually flies.
/// - adsb.lol: where the plane is right now (from volunteers' ADS-B receivers).
/// - OpenSky Network: the path flown so far.
/// Coverage is best over land; over oceans a plane can drop out for hours.
enum LiveFlights {
    struct Airport: Equatable {
        var iata: String?
        var icao: String?
        var name: String
        var city: String?
        var coord: CLLocationCoordinate2D

        static func == (a: Airport, b: Airport) -> Bool { a.icao == b.icao && a.iata == b.iata }
        var code: String { iata ?? icao ?? name }
    }

    struct Route: Equatable {
        var airlineName: String?
        var airlineIATA: String?
        var origin: Airport?
        var destination: Airport?
    }

    struct Position: Equatable {
        var hex: String
        var coord: CLLocationCoordinate2D
        /// Feet, nil on the ground.
        var altitude: Int?
        var onGround: Bool
        /// Knots.
        var groundSpeed: Double?
        /// Degrees from north.
        var heading: Double?
        /// Feet per minute, + climbing.
        var verticalRate: Int?
        var registration: String?
        var aircraftType: String?
        var squawk: String?
        /// When this position was reported.
        var time: Date

        static func == (a: Position, b: Position) -> Bool { a.hex == b.hex && a.time == b.time }
    }

    /// One airframe's details from adsbdb.
    struct Aircraft: Equatable {
        /// Exact model, e.g. "A321 271NXSL".
        var model: String?
        var icaoType: String?
        var manufacturer: String?
        var registration: String?
        var owner: String?
        var ownerCountry: String?
        var photo: URL?
    }

    struct TrackPoint {
        var time: Date
        var coord: CLLocationCoordinate2D
    }

    enum LookupError: LocalizedError {
        case badNumber
        case unknownAirline(String)
        var errorDescription: String? {
            switch self {
            case .badNumber: return "Enter a flight number like UA 1, BA 286 or UAL1."
            case .unknownAirline(let a): return "Couldn't find an airline with the code \(a)."
            }
        }
    }

    // MARK: Flight numbers

    /// The airline and number in what was typed: "UA 1", "ua1", "UAL1", "U2 8012".
    static func parse(_ text: String) -> (airline: String, number: String)? {
        let s = text.uppercased().filter { $0.isLetter || $0.isNumber }
        let chars = Array(s)
        guard chars.count >= 3 else { return nil }
        // Three letters first is an ICAO airline (UAL); otherwise two characters is IATA (UA, U2).
        let split = chars.prefix(3).allSatisfy(\.isLetter) ? 3 : 2
        let airline = String(chars.prefix(split))
        var number = String(chars.dropFirst(split))
        guard airline.contains(where: \.isLetter), !number.isEmpty, number.count <= 5,
              number.first!.isNumber else { return nil }
        while number.count > 1, number.first == "0", number.dropFirst().first!.isNumber { number.removeFirst() }
        return (airline, number)
    }

    /// The ICAO callsigns a flight number may fly under: "UA 1" → ["UAL1"].
    /// Two-letter codes can belong to more than one airline, so there may be several.
    static func callsigns(for text: String) async throws -> [String] {
        guard let p = parse(text) else { throw LookupError.badNumber }
        if p.airline.count == 3 { return [p.airline + p.number] }
        let url = URL(string: "https://api.adsbdb.com/v0/airline/\(p.airline)")!
        let obj = try await json(url)
        let list = (obj?["response"] as? [[String: Any]]) ?? []
        let icaos = list.compactMap { $0["icao"] as? String }
        guard !icaos.isEmpty else { throw LookupError.unknownAirline(p.airline) }
        return icaos.map { $0 + p.number }
    }

    // MARK: Sources

    /// The routes this callsign may be flying, most trusted first: each leg in
    /// adsb.lol's route database (kept current from what planes actually fly),
    /// then adsbdb's, which can be out of date.
    static func routes(_ callsign: String) async -> [Route] {
        async let vrs = vrsRoutes(callsign)
        async let db = adsbdbRoute(callsign)
        let (legs, other) = await (vrs, db)
        let airline = other?.airlineName ?? other?.airlineIATA.flatMap(Places.airlineName)
        var out: [Route] = legs.map {
            Route(airlineName: airline, airlineIATA: other?.airlineIATA, origin: $0.origin, destination: $0.destination)
        }
        if let other, !out.contains(where: { $0.origin == other.origin && $0.destination == other.destination }) {
            out.append(other)
        }
        return out
    }

    /// The route that best fits where the plane is: the one it's least off
    /// course for (or, on the ground, the one with an airport it's at).
    static func best(_ routes: [Route], for p: Position?) -> Route? {
        guard let p, routes.count > 1 else { return routes.first }
        func km(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
            CLLocation(latitude: a.latitude, longitude: a.longitude)
                .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
        }
        func detour(_ r: Route) -> Double {
            guard let o = r.origin?.coord, let d = r.destination?.coord else { return .infinity }
            if p.onGround { return min(km(o, p.coord), km(p.coord, d)) }
            return km(o, p.coord) + km(p.coord, d) - km(o, d)
        }
        return routes.min { detour($0) < detour($1) }
    }

    /// Legs from adsb.lol's route database ("KATL-KSAN", or several stops).
    private static func vrsRoutes(_ callsign: String) async -> [Route] {
        let url = URL(string: "https://vrs-standing-data.adsb.lol/routes/\(callsign.prefix(2))/\(callsign).json")!
        guard let obj = try? await json(url), let list = obj["_airports"] as? [[String: Any]] else { return [] }
        let airports: [Airport] = list.compactMap { a in
            guard let lat = num(a["lat"]), let lon = num(a["lon"]) else { return nil }
            return Airport(iata: a["iata"] as? String, icao: a["icao"] as? String,
                           name: a["name"] as? String ?? "", city: a["location"] as? String,
                           coord: .init(latitude: lat, longitude: lon))
        }
        guard airports.count >= 2 else { return [] }
        return zip(airports, airports.dropFirst()).map { Route(origin: $0, destination: $1) }
    }

    /// The route adsbdb has for this callsign, or nil if unknown.
    private static func adsbdbRoute(_ callsign: String) async -> Route? {
        let url = URL(string: "https://api.adsbdb.com/v0/callsign/\(callsign)")!
        guard let obj = try? await json(url),
              let r = (obj["response"] as? [String: Any])?["flightroute"] as? [String: Any] else { return nil }
        let airline = r["airline"] as? [String: Any]
        return Route(airlineName: airline?["name"] as? String,
                     airlineIATA: airline?["iata"] as? String,
                     origin: airport(r["origin"]), destination: airport(r["destination"]))
    }

    private static func airport(_ any: Any?) -> Airport? {
        guard let a = any as? [String: Any], let lat = num(a["latitude"]), let lon = num(a["longitude"]) else { return nil }
        return Airport(iata: a["iata_code"] as? String, icao: a["icao_code"] as? String,
                       name: a["name"] as? String ?? "", city: a["municipality"] as? String,
                       coord: .init(latitude: lat, longitude: lon))
    }

    /// The plane flying as this callsign right now (adsb.lol), or nil if none is being seen.
    static func position(_ callsign: String) async throws -> Position? {
        let url = URL(string: "https://api.adsb.lol/v2/callsign/\(callsign)")!
        let obj = try await json(url)
        let now = (num(obj?["now"]).map { Date(timeIntervalSince1970: $0 / 1000) }) ?? Date()
        let planes = (obj?["ac"] as? [[String: Any]]) ?? []
        let best = planes
            .filter { num($0["lat"]) != nil }
            .min { (num($0["seen_pos"]) ?? 999) < (num($1["seen_pos"]) ?? 999) }
        guard let a = best, let hex = a["hex"] as? String,
              let lat = num(a["lat"]), let lon = num(a["lon"]) else { return nil }
        let ground = (a["alt_baro"] as? String) == "ground"
        return Position(hex: hex, coord: .init(latitude: lat, longitude: lon),
                        altitude: ground ? nil : num(a["alt_baro"]).map { Int($0) },
                        onGround: ground,
                        groundSpeed: num(a["gs"]),
                        heading: num(a["track"]) ?? num(a["true_heading"]),
                        verticalRate: (num(a["baro_rate"]) ?? num(a["geom_rate"])).map { Int($0) },
                        registration: a["r"] as? String,
                        aircraftType: a["t"] as? String,
                        squawk: a["squawk"] as? String,
                        time: now.addingTimeInterval(-(num(a["seen_pos"]) ?? 0)))
    }

    /// The path this aircraft has flown on its current or latest flight (OpenSky),
    /// if it's flying as `callsign`.
    static func track(hex: String, callsign: String) async -> [TrackPoint] {
        let url = URL(string: "https://opensky-network.org/api/tracks/all?icao24=\(hex.lowercased())&time=0")!
        guard let obj = try? await json(url), let path = obj["path"] as? [[Any]] else { return [] }
        let cs = (obj["callsign"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard cs.isEmpty || cs == callsign else { return [] }
        return path.compactMap { p in
            guard p.count >= 3, let t = num(p[0]), let lat = num(p[1]), let lon = num(p[2]) else { return nil }
            return TrackPoint(time: Date(timeIntervalSince1970: t), coord: .init(latitude: lat, longitude: lon))
        }
    }

    /// The airframe with this transponder code (or, failing that, registration).
    static func aircraft(hex: String, registration: String?) async -> Aircraft? {
        for key in [hex, registration].compactMap({ $0 }) {
            let url = URL(string: "https://api.adsbdb.com/v0/aircraft/\(key.uppercased())")!
            guard let obj = try? await json(url),
                  let a = (obj["response"] as? [String: Any])?["aircraft"] as? [String: Any] else { continue }
            return Aircraft(model: a["type"] as? String, icaoType: a["icao_type"] as? String,
                            manufacturer: a["manufacturer"] as? String, registration: a["registration"] as? String,
                            owner: a["registered_owner"] as? String,
                            ownerCountry: a["registered_owner_country_name"] as? String,
                            photo: (a["url_photo"] as? String).flatMap(URL.init(string:)))
        }
        // Backup: hexdb.io has many planes adsbdb doesn't (no photo).
        let url = URL(string: "https://hexdb.io/api/v1/aircraft/\(hex.lowercased())")!
        guard let h = try? await json(url), h["ICAOTypeCode"] != nil || h["Type"] != nil else { return nil }
        return Aircraft(model: h["Type"] as? String, icaoType: h["ICAOTypeCode"] as? String,
                        manufacturer: h["Manufacturer"] as? String, registration: h["Registration"] as? String,
                        owner: h["RegisteredOwners"] as? String, ownerCountry: nil, photo: nil)
    }

    // MARK: Helpers

    private static func json(_ url: URL) async throws -> [String: Any]? {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Jet Setter macOS app", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func num(_ any: Any?) -> Double? {
        switch any {
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }
}
