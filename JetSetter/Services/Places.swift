import Foundation

/// Airport and city lookups. Autocomplete uses Travelpayouts' public places
/// API (no key needed); names for bare IATA codes come from its city and
/// airline directories, downloaded once and cached.
enum Places {
    struct APIError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// Cities and airports matching what's been typed.
    static func search(_ term: String) async throws -> [Place] {
        let t = term.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return [] }
        var c = URLComponents(string: "https://autocomplete.travelpayouts.com/places2")!
        c.queryItems = [.init(name: "term", value: t), .init(name: "locale", value: "en"),
                        .init(name: "types[]", value: "city"), .init(name: "types[]", value: "airport")]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        struct Row: Decodable {
            let type: String?, code: String?, name: String?, city_name: String?, country_name: String?
        }
        let rows = try JSONDecoder().decode([Row].self, from: data)
        return rows.prefix(8).compactMap { r in
            guard let code = r.code, let name = r.name else { return nil }
            let kind: Place.Kind = r.type == "airport" ? .airport : .city
            return Place(code: code, name: name, cityName: r.city_name, country: r.country_name, kind: kind)
        }
    }

    // MARK: Directories

    private static var cities: [String: (name: String, country: String)] = [:]
    private static var airlines: [String: String] = [:]
    struct Spot { var name: String; var city: String; var lat: Double; var lon: Double; var timeZone: String? }
    /// Flightable airports by code.
    private static var airports: [String: Spot] = [:]
    /// City name (lower-cased) → city code, for "Flight to Denver".
    private static var cityCodes: [String: String] = [:]
    private static var cityCoords: [String: (lat: Double, lon: Double, tz: String?)] = [:]
    private static var loaded = false

    /// City name for an IATA city or airport code, when known.
    static func cityName(_ code: String) -> String? { cities[code.uppercased()]?.name }
    static func country(_ code: String) -> String? { cities[code.uppercased()]?.country }
    /// Country code for an airport or city code.
    static func countryFor(_ code: String) -> String? {
        let c = code.uppercased()
        return cities[airports[c]?.city ?? c]?.country
    }
    static func airlineName(_ code: String) -> String? { airlines[code.uppercased()] }
    /// IATA code for an airline's name ("United Airlines" → "UA"), when it's unambiguous enough.
    static func airlineCode(named name: String) -> String? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard n.count > 2 else { return nil }
        let exact = airlines.filter { $0.value.lowercased() == n && $0.key.count == 2 }
        if let c = exact.keys.sorted().first { return c }
        // "Delta" for "Delta Air Lines".
        let starts = airlines.filter { $0.key.count == 2 && $0.value.lowercased().hasPrefix(n + " ") }
        return starts.count == 1 ? starts.keys.first : nil
    }
    static func airportName(_ code: String) -> String? { airports[code.uppercased()]?.name }

    /// Coordinates and time zone for an airport, or a city's centre.
    static func location(_ code: String) -> (lat: Double, lon: Double, tz: TimeZone?)? {
        let c = code.uppercased()
        if let a = airports[c] { return (a.lat, a.lon, a.timeZone.flatMap(TimeZone.init(identifier:))) }
        if let ci = cityCoords[c] { return (ci.lat, ci.lon, ci.tz.flatMap(TimeZone.init(identifier:))) }
        return nil
    }

    /// Closest city with an airport to a point, and its distance in km.
    static func nearestCity(lat: Double, lon: Double) -> (code: String, km: Double)? {
        var best: (String, Double)?
        for (code, c) in cityCoords {
            let dLat = (c.lat - lat) * .pi / 180, dLon = (c.lon - lon) * .pi / 180
            let a = sin(dLat / 2) * sin(dLat / 2)
                + cos(lat * .pi / 180) * cos(c.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
            let km = 6371 * 2 * atan2(sqrt(a), sqrt(1 - a))
            if best == nil || km < best!.1 { best = (code, km) }
        }
        return best.map { (code: $0.0, km: $0.1) }
    }

    /// City code for a city name, e.g. "Denver" → "DEN".
    static func cityCode(named name: String) -> String? { cityCodes[name.lowercased()] }
    /// City name for an airport code (e.g. "JFK" → "New York"), or for a city code.
    static func cityFor(_ code: String) -> String? {
        let c = code.uppercased()
        return airports[c].flatMap { cities[$0.city]?.name } ?? cities[c]?.name
    }
    /// True for a known airport or a city with an airport.
    static func isPlace(_ code: String) -> Bool { airports[code] != nil || cities[code] != nil }
    static var directoriesLoaded: Bool { loaded }

    private static var loading: Task<Void, Never>?

    /// Loads the city, airport and airline directories (from cache, refreshed
    /// monthly). Concurrent callers share one load.
    @MainActor
    static func loadDirectories() async {
        if loaded { return }
        if let loading { return await loading.value }
        let t = Task.detached(priority: .userInitiated) { await load() }
        loading = t
        await t.value
        loading = nil
    }

    private static func load() async {
        guard !loaded else { return }
        async let c = cachedJSON("cities", url: "https://api.travelpayouts.com/data/en/cities.json")
        async let a = cachedJSON("airlines", url: "https://api.travelpayouts.com/data/en/airlines.json")
        async let co = cachedJSON("countries", url: "https://api.travelpayouts.com/data/en/countries.json")
        async let ap = cachedJSON("airports", url: "https://api.travelpayouts.com/data/en/airports.json")
        let (cityData, airlineData, countryData, airportData) = await (c, a, co, ap)
        if let d = airportData, let rows = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            var out: [String: Spot] = [:]
            for r in rows where (r["flightable"] as? Bool) != false && (r["iata_type"] as? String ?? "airport") == "airport" {
                guard let code = r["code"] as? String, let co = r["coordinates"] as? [String: Any],
                      let lat = co["lat"] as? Double, let lon = co["lon"] as? Double else { continue }
                let en = (r["name_translations"] as? [String: String])?["en"]
                out[code] = Spot(name: en ?? r["name"] as? String ?? code, city: r["city_code"] as? String ?? code,
                                 lat: lat, lon: lon, timeZone: r["time_zone"] as? String)
            }
            airports = out
        }

        var countryNames: [String: String] = [:]
        if let d = countryData, let rows = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for r in rows {
                if let code = r["code"] as? String, let name = r["name"] as? String { countryNames[code] = name }
            }
        }
        if let d = cityData, let rows = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            var out: [String: (String, String)] = [:]
            for r in rows {
                guard let code = r["code"] as? String else { continue }
                let en = (r["name_translations"] as? [String: String])?["en"]
                guard let name = en ?? r["name"] as? String else { continue }
                let cc = r["country_code"] as? String ?? ""
                out[code] = (name, countryNames[cc] ?? cc)
                if (r["has_flightable_airport"] as? Bool) == true {
                    if cityCodes[name.lowercased()] == nil { cityCodes[name.lowercased()] = code }
                    if let co = r["coordinates"] as? [String: Any], let lat = co["lat"] as? Double, let lon = co["lon"] as? Double {
                        cityCoords[code] = (lat, lon, r["time_zone"] as? String)
                    }
                }
            }
            cities = out.mapValues { (name: $0.0, country: $0.1) }
        }
        if let d = airlineData, let rows = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            var out: [String: String] = [:]
            for r in rows {
                guard let code = r["code"] as? String else { continue }
                let en = (r["name_translations"] as? [String: String])?["en"]
                if let name = en ?? r["name"] as? String { out[code] = name }
            }
            airlines = out
        }
        loaded = !cities.isEmpty
    }

    private static func cachedJSON(_ name: String, url: String) async -> Data? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.jetsetter.JetSetter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(name).json")
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        if let m = attrs?[.modificationDate] as? Date, Date().timeIntervalSince(m) < 30 * 86400,
           let d = try? Data(contentsOf: file) { return d }
        guard let u = URL(string: url), let (d, resp) = try? await URLSession.shared.data(from: u),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return try? Data(contentsOf: file) }
        try? d.write(to: file)
        return d
    }

    /// Airline logo (square), from Aviasales' public logo CDN.
    static func logoURL(_ airlineCode: String, px: Int = 64) -> URL? {
        URL(string: "https://pics.avs.io/\(px)/\(px)/\(airlineCode.uppercased()).png")
    }
}
