import CoreLocation
import Foundation

/// A flight already taken, for the trip history and Flight Atlas.
struct PastFlight: Codable, Identifiable, Hashable {
    enum Source: String, Codable { case imported, tracked, calendar }

    var id = UUID()
    /// Departure day (and time, when known).
    var date: Date
    /// IATA airport codes.
    var from: String
    var to: String
    /// IATA airline code.
    var airline: String?
    var flightNumber: String?
    /// Times as written, e.g. "07:05".
    var departs: String?
    var arrives: String?
    /// ICAO type code ("A21N") or as written.
    var aircraft: String?
    var registration: String?
    var seat: String?
    var cabin: String?
    var notes: String?
    var source: Source = .imported

    /// "UA 123"
    var flightCode: String? {
        guard let a = airline, let n = flightNumber else { return flightNumber }
        return "\(a) \(n)"
    }

    var fromCoord: CLLocationCoordinate2D? { Places.location(from).map { .init(latitude: $0.lat, longitude: $0.lon) } }
    var toCoord: CLLocationCoordinate2D? { Places.location(to).map { .init(latitude: $0.lat, longitude: $0.lon) } }

    /// Great-circle distance between the airports.
    var distanceKm: Double? {
        guard let a = fromCoord, let b = toCoord else { return nil }
        return CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
    }

    /// Rough time in the air from the distance (taxi, climb and descent included).
    var estimatedHours: Double? { distanceKm.map { $0 / 800 + 0.5 } }

    /// Same day, same airports, same flight number: the same flight.
    var key: String {
        let day = Self.dayFormat.string(from: date)
        return "\(day)|\(from)|\(to)|\((flightCode ?? "").replacingOccurrences(of: " ", with: ""))"
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Every flight taken, kept on this Mac. Filled by importing a spreadsheet, and
/// (with the Settings switch on) by tracked and calendar flights once they've landed.
@MainActor
final class TripHistory: ObservableObject {
    @Published private(set) var flights: [PastFlight] = []

    /// Settings: add tracked and calendar flights once they're done.
    static let autoAddKey = "autoAddHistory"
    static var autoAdd: Bool { UserDefaults.standard.bool(forKey: autoAddKey) }

    /// Keys of flights the user deleted, so auto-add doesn't bring them back.
    private var removedKeys: Set<String> = []

    private struct Stored: Codable {
        var flights: [PastFlight]
        var removed: [String]
    }

    private var file: URL {
        let dir = AppData.folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    init() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Stored.self, from: d) {
            flights = s.flights.sorted { $0.date > $1.date }
            removedKeys = Set(s.removed)
        }
    }

    private func save() {
        let s = Stored(flights: flights, removed: Array(removedKeys))
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: file, options: .atomic) }
    }

    /// Adds flights not already there; returns how many were new.
    @discardableResult
    func add(_ new: [PastFlight], evenIfRemoved: Bool = true) -> Int {
        var keys = Set(flights.map(\.key))
        var added = 0
        for f in new where !keys.contains(f.key) {
            if !evenIfRemoved, removedKeys.contains(f.key) { continue }
            keys.insert(f.key)
            removedKeys.remove(f.key)
            flights.append(f)
            added += 1
        }
        if added > 0 {
            flights.sort { $0.date > $1.date }
            save()
        }
        return added
    }

    /// Replaces a flight with an edited copy (same id).
    func update(_ f: PastFlight) {
        guard let i = flights.firstIndex(where: { $0.id == f.id }) else { add([f]); return }
        flights[i] = f
        flights.sort { $0.date > $1.date }
        save()
    }

    func remove(_ ids: Set<UUID>) {
        for f in flights where ids.contains(f.id) { removedKeys.insert(f.key) }
        flights.removeAll { ids.contains($0.id) }
        save()
    }

    func removeAll() {
        flights.forEach { removedKeys.insert($0.key) }
        flights = []
        save()
    }

    // MARK: Auto-add

    /// A tracked flight that has landed.
    func addTracked(_ t: LiveFlightTracker) {
        guard Self.autoAdd, let o = t.route?.origin?.iata, let d = t.route?.destination?.iata else { return }
        let parsed = LiveFlights.parse(t.input)
        let typedIATA: String? = parsed.flatMap { $0.airline.count == 2 ? $0.airline : nil }
        let departed: Date? = t.scheduled?.start ?? t.trail.first?.time
        let when: Date = departed ?? t.landedAt ?? t.added
        var f = PastFlight(date: when, from: o, to: d)
        f.airline = t.route?.airlineIATA ?? typedIATA
        f.flightNumber = parsed?.number
        f.departs = Self.time(departed, Places.location(o)?.tz)
        f.arrives = Self.time(t.landedAt, Places.location(d)?.tz)
        f.aircraft = t.typeCode
        f.registration = t.position?.registration ?? t.aircraft?.registration
        f.source = .tracked
        add([f], evenIfRemoved: false)
    }

    /// Calendar flights that have finished.
    @discardableResult
    func addCalendar(_ list: [CalendarFlight], force: Bool = false) -> Int {
        guard force || Self.autoAdd else { return 0 }
        let done = list.filter { $0.end < Date() }.compactMap { c -> PastFlight? in
            guard let o = c.from, let d = c.to, Places.location(o) != nil, Places.location(d) != nil else { return nil }
            var f = PastFlight(date: c.start, from: o, to: d)
            f.airline = c.airlineCode
            f.flightNumber = c.flightNumber
            f.departs = Self.time(c.start, Places.location(o)?.tz ?? c.timeZone)
            f.arrives = Self.time(c.end, Places.location(d)?.tz ?? c.timeZone)
            f.notes = c.title
            f.source = .calendar
            return f
        }
        return add(done, evenIfRemoved: force)
    }

    /// When auto-add was switched on; calendar flights before then aren't added automatically.
    static let autoAddSinceKey = "autoAddHistorySince"
    private static let sweptKey = "historyCalendarSwept"

    /// Adds calendar flights that finished since the last look (auto-add only).
    func sweepCalendar(_ upcoming: UpcomingStore) async {
        guard Self.autoAdd else { return }
        let d = UserDefaults.standard
        let since = d.object(forKey: Self.autoAddSinceKey) as? Date ?? Date()
        let swept = d.object(forKey: Self.sweptKey) as? Date ?? since
        // A day of overlap, for flights that were still in the air last time.
        let start = max(since, swept.addingTimeInterval(-86_400))
        let now = Date()
        let list = await upcoming.flights(from: start, to: now)
        addCalendar(list.filter { $0.start >= since })
        d.set(now, forKey: Self.sweptKey)
    }

    /// Every past flight found in the calendars (Atlas › Import › From Calendar).
    func importCalendar(_ upcoming: UpcomingStore, years: Int = 10) async -> Int {
        let start = Calendar.current.date(byAdding: .year, value: -years, to: Date())!
        let list = await upcoming.flights(from: start, to: Date())
        return addCalendar(list, force: true)
    }

    private static func time(_ d: Date?, _ zone: TimeZone?) -> String? {
        guard let d else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        f.timeZone = zone ?? .current
        return f.string(from: d)
    }

    // MARK: Export

    func csv(_ list: [PastFlight]? = nil) -> String {
        func cell(_ s: String?) -> String {
            let v = s ?? ""
            return v.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" })
                ? "\"\(v.replacingOccurrences(of: "\"", with: "\"\""))\"" : v
        }
        var lines = ["Date,Airline,Flight,From,To,Departs,Arrives,Aircraft,Registration,Seat,Class,Notes"]
        for f in (list ?? flights).sorted(by: { $0.date < $1.date }) {
            lines.append([PastFlight.dayFormat.string(from: f.date), f.airline, f.flightNumber, f.from, f.to,
                          f.departs, f.arrives, f.aircraft, f.registration, f.seat, f.cabin, f.notes]
                .map(cell).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Statistics

/// Totals and rankings for a set of past flights.
struct TripStats {
    let flights: [PastFlight]

    var count: Int { flights.count }
    var totalKm: Double { flights.compactMap(\.distanceKm).reduce(0, +) }
    var hours: Double { flights.compactMap(\.estimatedHours).reduce(0, +) }
    var airports: Set<String> { Set(flights.flatMap { [$0.from, $0.to] }) }
    var countries: Set<String> { Set(airports.compactMap(Places.countryFor)) }
    var airlines: Set<String> { Set(flights.compactMap(\.airline)) }

    /// Times around the Earth at the equator.
    var aroundEarth: Double { totalKm / 40_075 }
    /// Share of the way to the Moon.
    var toMoon: Double { totalKm / 384_400 }

    var longest: PastFlight? { flights.max { ($0.distanceKm ?? 0) < ($1.distanceKm ?? 0) } }
    var shortest: PastFlight? { flights.filter { $0.distanceKm != nil }.min { $0.distanceKm! < $1.distanceKm! } }

    /// Airports by visits (arrivals and departures), most first.
    var topAirports: [(code: String, count: Int)] { ranked(flights.flatMap { [$0.from, $0.to] }) }
    var topAirlines: [(code: String, count: Int)] { ranked(flights.compactMap(\.airline)) }
    var topAircraft: [(code: String, count: Int)] { ranked(flights.compactMap(\.aircraft)) }
    /// Routes either way round, e.g. "SAN–SFO".
    var topRoutes: [(code: String, count: Int)] {
        ranked(flights.map { [$0.from, $0.to].sorted().joined(separator: "–") })
    }

    var byYear: [(year: Int, count: Int, km: Double)] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: flights) { cal.component(.year, from: $0.date) }
        return groups.keys.sorted().map { y in
            (y, groups[y]!.count, groups[y]!.compactMap(\.distanceKm).reduce(0, +))
        }
    }

    private func ranked(_ items: [String]) -> [(code: String, count: Int)] {
        Dictionary(items.map { ($0, 1) }, uniquingKeysWith: +)
            .map { (code: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.code < $1.code }
    }
}
