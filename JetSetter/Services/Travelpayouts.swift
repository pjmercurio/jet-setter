import Foundation

/// Cached fares from the Aviasales/Travelpayouts Data API: prices people found
/// in recent searches. Fast and free, good for calendars and "explore", but a
/// price can be hours or days old. Booking opens Aviasales' search.
enum Travelpayouts {
    struct Ticket: Decodable {
        let origin: String?
        let destination: String?
        let origin_airport: String?
        let destination_airport: String?
        let price: Double?
        let airline: String?
        let flight_number: FlexibleString?
        let departure_at: String?
        let return_at: String?
        let transfers: Int?
        let return_transfers: Int?
        let duration: Int?
        let duration_to: Int?
        let duration_back: Int?
        let link: String?
    }

    /// Flight numbers come back as numbers or strings.
    struct FlexibleString: Decodable {
        let value: String
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { value = s }
            else if let i = try? c.decode(Int.self) { value = String(i) }
            else { value = "" }
        }
    }

    private static let base = "https://api.travelpayouts.com/aviasales/v3/"

    private static func get<T: Decodable>(_ path: String, _ items: [URLQueryItem], as: T.Type) async throws -> T {
        guard let token = Keys.value(.travelpayouts) else {
            throw Places.APIError(message: "Add a Travelpayouts key in Settings ▸ API Keys to see prices.")
        }
        var c = URLComponents(string: base + path)!
        c.queryItems = items
        var req = URLRequest(url: c.url!)
        req.setValue(token, forHTTPHeaderField: "X-Access-Token")
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 {
            throw Places.APIError(message: "Travelpayouts didn't accept the key. Check it in Settings ▸ API Keys.")
        }
        guard code == 200 else { throw Places.APIError(message: "Travelpayouts error (HTTP \(code)).") }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw Places.APIError(message: "Unexpected reply from Travelpayouts.")
        }
    }

    private struct ListReply: Decodable { let data: [Ticket]?; let currency: String? }
    private struct GroupedReply: Decodable { let data: [String: Ticket]?; let currency: String? }

    /// Cheapest recent fares. `departure`/`returning` are "yyyy-MM-dd" or
    /// "yyyy-MM". With no destination, returns cheapest destinations
    /// (one per destination when `unique`).
    static func prices(from origin: String, to destination: String?, departure: String, returning: String?,
                       oneWay: Bool, directOnly: Bool = false, unique: Bool = false, limit: Int = 30) async throws -> [Offer] {
        let cur = Prefs.currency.lowercased()
        var items: [URLQueryItem] = [
            .init(name: "origin", value: origin),
            .init(name: "departure_at", value: departure),
            .init(name: "one_way", value: oneWay ? "true" : "false"),
            .init(name: "direct", value: directOnly ? "true" : "false"),
            .init(name: "sorting", value: "price"),
            .init(name: "unique", value: unique ? "true" : "false"),
            .init(name: "currency", value: cur),
            .init(name: "limit", value: String(limit)),
            .init(name: "page", value: "1"),
        ]
        if let destination { items.append(.init(name: "destination", value: destination)) }
        if let returning, !oneWay { items.append(.init(name: "return_at", value: returning)) }
        let r = try await get("prices_for_dates", items, as: ListReply.self)
        let currency = (r.currency ?? cur).uppercased()
        return (r.data ?? []).compactMap { offer($0, currency: currency) }
    }

    /// Cheapest fare for each departure day of a month, keyed by "yyyy-MM-dd".
    static func calendar(from origin: String, to destination: String, month: String,
                         returning: Bool, directOnly: Bool = false) async throws -> [String: Offer] {
        let cur = Prefs.currency.lowercased()
        var items: [URLQueryItem] = [
            .init(name: "origin", value: origin),
            .init(name: "destination", value: destination),
            .init(name: "departure_at", value: month),
            .init(name: "group_by", value: "departure_at"),
            .init(name: "direct", value: directOnly ? "true" : "false"),
            .init(name: "currency", value: cur),
        ]
        // Return trips: let any return date count (Aviasales picks the cheapest).
        if returning { items.append(.init(name: "return_at", value: month)) }
        let r = try await get("grouped_prices", items, as: GroupedReply.self)
        let currency = (r.currency ?? cur).uppercased()
        var out: [String: Offer] = [:]
        for (day, t) in r.data ?? [:] {
            if let o = offer(t, currency: currency) { out[String(day.prefix(10))] = o }
        }
        return out
    }

    static func offer(_ t: Ticket, currency: String) -> Offer? {
        guard let price = t.price, let dep = t.departure_at,
              let from = t.origin_airport ?? t.origin, let to = t.destination_airport ?? t.destination else { return nil }
        let airline = t.airline ?? ""
        let outbound = Leg(from: from, to: to, departs: LocalTime(dep), arrives: nil,
                           minutes: t.duration_to ?? t.duration ?? 0, stops: t.transfers ?? 0)
        var inbound: Leg?
        if let ret = t.return_at, !ret.isEmpty {
            inbound = Leg(from: to, to: from, departs: LocalTime(ret), arrives: nil,
                          minutes: t.duration_back ?? 0, stops: t.return_transfers ?? 0)
        }
        var link: URL?
        if let l = t.link, var c = URLComponents(string: "https://www.aviasales.com" + l) {
            if let marker = Keys.value(.marker) {
                c.queryItems = (c.queryItems ?? []) + [.init(name: "marker", value: marker)]
            }
            link = c.url
        }
        let id = "tp-\(from)-\(to)-\(dep)-\(t.return_at ?? "")-\(airline)-\(t.flight_number?.value ?? "")"
        return Offer(id: id, price: Decimal(price), currency: currency,
                     airline: Places.airlineName(airline) ?? airline, airlineCode: airline,
                     outbound: outbound, inbound: inbound, source: .cached, link: link, toCity: t.destination)
    }

    /// An Aviasales search page for a query (used when there's no `link`).
    static func searchURL(_ q: TripQuery) -> URL? {
        func ddmm(_ d: Date) -> String {
            let c = Calendar.current.dateComponents([.day, .month], from: d)
            return String(format: "%02d%02d", c.day!, c.month!)
        }
        var path = "\(q.from.code)\(ddmm(q.depart))\(q.to.code)"
        if let r = q.returning { path += ddmm(r) }
        path += String(q.adults)
        var c = URLComponents(string: "https://www.aviasales.com/search/\(path)")!
        if let marker = Keys.value(.marker) { c.queryItems = [.init(name: "marker", value: marker)] }
        return c.url
    }
}
