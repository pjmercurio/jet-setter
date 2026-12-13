import Foundation

/// An airport or a city (all its airports), as picked in a From/To field.
struct Place: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case airport, city }
    var code: String          // IATA, e.g. "SAN" or "NYC"
    var name: String          // "San Diego International Airport" or "New York"
    var cityName: String?     // for airports
    var country: String?
    var kind: Kind

    var id: String { "\(kind.rawValue)-\(code)" }

    /// "San Diego (SAN)" for a field, "New York (all airports)" for a city.
    var label: String {
        switch kind {
        case .city: return "\(name) (\(code))"
        case .airport: return "\(cityName ?? name) (\(code))"
        }
    }

    var subtitle: String {
        switch kind {
        case .city: return ["All airports", country].compactMap { $0 }.joined(separator: " · ")
        case .airport: return [name, country].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

enum Cabin: String, Codable, CaseIterable, Identifiable {
    case economy, premium_economy, business, first
    var id: String { rawValue }
    var name: String {
        switch self {
        case .economy: return "Economy"
        case .premium_economy: return "Premium"
        case .business: return "Business"
        case .first: return "First"
        }
    }
}

/// What to search for.
struct TripQuery: Codable, Hashable {
    var from: Place
    var to: Place
    var depart: Date
    var returning: Date?      // nil = one way
    var adults = 1
    var cabin = Cabin.economy
    /// Only this airline (IATA code), or nil for any.
    var airline: String?

    var isReturn: Bool { returning != nil }

    var title: String {
        "\(from.code) \(isReturn ? "⇄" : "→") \(to.code)"
    }

    var datesText: String {
        let f = Date.FormatStyle().month(.abbreviated).day()
        if let r = returning { return "\(depart.formatted(f)) – \(r.formatted(f))" }
        return depart.formatted(f)
    }
}

/// One flight within a leg.
struct Segment: Hashable {
    var from: String          // IATA airport
    var to: String
    var departs: LocalTime
    var arrives: LocalTime
    var carrier: String       // marketing airline name
    var carrierCode: String
    var flightNumber: String
    var operatedBy: String?   // when different from the marketing airline
}

/// One direction of a trip.
struct Leg: Hashable {
    var from: String
    var to: String
    var departs: LocalTime
    /// Nil for cached prices, which only give the departure and duration.
    var arrives: LocalTime?
    var minutes: Int
    var stops: Int
    /// Connection airports, when known.
    var via: [String] = []
    var segments: [Segment] = []

    /// Days the arrival is after the departure (local dates), for a "+1".
    var dayOffset: Int {
        guard let d1 = departs.day, let d2 = arrives?.day else { return 0 }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: d1, to: d2).day ?? 0
    }
}

/// A priced itinerary, from either source.
struct Offer: Identifiable, Hashable {
    enum Source: String { case live = "Live fare", cached = "Recent price", google = "Google Flights" }

    var id: String
    var price: Decimal
    var currency: String
    var airline: String
    var airlineCode: String
    var outbound: Leg
    var inbound: Leg?
    var source: Source
    /// Where to book or see it.
    var link: URL?
    /// When a cached price was found (Travelpayouts), if known.
    var seenAt: Date?
    /// IATA city code of the destination (Travelpayouts), for grouping and names.
    var toCity: String?
    /// Price covers the return too, though only the outbound is listed (Google Flights).
    var roundTrip = false

    var totalMinutes: Int { outbound.minutes + (inbound?.minutes ?? 0) }
    var maxStops: Int { max(outbound.stops, inbound?.stops ?? 0) }

    /// True when the airline runs any part of the trip (marketing or owner).
    func flies(_ code: String) -> Bool {
        let c = code.uppercased()
        if airlineCode.uppercased() == c { return true }
        let segs = outbound.segments + (inbound?.segments ?? [])
        return segs.contains { $0.carrierCode.uppercased() == c }
    }
    var priceValue: Double { NSDecimalNumber(decimal: price).doubleValue }
}

/// A wall-clock time at an airport, kept as written (no time zone maths), so
/// "07:05" always means 07:05 local wherever the flight is.
struct LocalTime: Hashable, Comparable {
    var text: String          // "2027-01-15T07:05:00" (offset, if any, dropped)

    init(_ raw: String) {
        // Keep "yyyy-MM-ddTHH:mm[:ss]", dropping any zone suffix.
        text = String(raw.prefix(19))
    }

    var day: Date? {
        Self.dayFormat.date(from: String(text.prefix(10)))
    }

    var date: Date? {
        Self.full.date(from: text) ?? Self.short.date(from: String(text.prefix(16)))
    }

    /// "07:05" (or "7:05 AM" per the user's locale).
    var time: String {
        guard let d = date else { return String(text.dropFirst(11).prefix(5)) }
        return d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: .gmt))
    }

    var shortDate: String {
        guard let d = day else { return "" }
        return d.formatted(Date.FormatStyle(timeZone: .gmt).weekday(.abbreviated).month(.abbreviated).day())
    }

    static func < (a: LocalTime, b: LocalTime) -> Bool { a.text < b.text }

    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.timeZone = TimeZone(identifier: "GMT")
        d.dateFormat = f
        return d
    }
    private static let full = formatter("yyyy-MM-dd'T'HH:mm:ss")
    private static let short = formatter("yyyy-MM-dd'T'HH:mm")
    private static let dayFormat = formatter("yyyy-MM-dd")
}

enum Fmt {
    static func price(_ value: Decimal, _ currency: String) -> String {
        value.formatted(.currency(code: currency.uppercased()).precision(.fractionLength(0)))
    }

    static func price(_ value: Double, _ currency: String) -> String {
        value.formatted(.currency(code: currency.uppercased()).precision(.fractionLength(0)))
    }

    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    static func stops(_ n: Int, via: [String] = []) -> String {
        switch n {
        case 0: return "Direct"
        case 1: return via.first.map { "1 stop · \($0)" } ?? "1 stop"
        default: return "\(n) stops"
        }
    }

    /// "yyyy-MM-dd" in the user's calendar (for API dates).
    static func apiDay(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func apiMonth(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year!, c.month!)
    }

    /// Parses "yyyy-MM-dd" as a local calendar day.
    static func day(_ s: String) -> Date? {
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// ISO 8601 durations like "PT2H26M" or "P1DT2H" → minutes.
    static func isoMinutes(_ s: String?) -> Int {
        guard let s else { return 0 }
        var total = 0, num = "", inTime = false
        for ch in s {
            if ch.isNumber { num.append(ch); continue }
            let n = Int(num) ?? 0
            num = ""
            switch ch {
            case "T": inTime = true
            case "D": total += n * 1440
            case "H": total += n * 60
            case "M": if inTime { total += n }
            default: break
            }
        }
        return total
    }
}
