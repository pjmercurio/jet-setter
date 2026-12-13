import Foundation

/// Google Flights results via SerpApi (licensed access to Google's results).
/// Each search uses one of the account's monthly searches; the account check
/// is free.
enum SerpApi {
    struct Usage {
        var left: Int
        var perMonth: Int
        var renews: String?
        var plan: String?
        var used: Int { max(0, perMonth - left) }
    }

    struct Insights {
        var lowest: Double?
        var level: String?            // "low", "typical", "high"
        var typical: ClosedRange<Double>?
    }

    private struct Airport: Decodable { let id: String?; let name: String?; let time: String? }
    private struct Seg: Decodable {
        let departure_airport: Airport
        let arrival_airport: Airport
        let duration: Int?
        let airline: String?
        let airline_logo: String?
        let flight_number: String?
    }
    private struct Layover: Decodable { let id: String?; let name: String?; let duration: Int? }
    private struct Item: Decodable {
        let flights: [Seg]
        let layovers: [Layover]?
        let total_duration: Int?
        let price: Double?
        let departure_token: String?
    }
    private struct PriceInsights: Decodable {
        let lowest_price: Double?
        let price_level: String?
        let typical_price_range: [Double]?
    }
    private struct Meta: Decodable { let google_flights_url: String? }
    private struct Reply: Decodable {
        let best_flights: [Item]?
        let other_flights: [Item]?
        let price_insights: PriceInsights?
        let search_metadata: Meta?
        let error: String?
    }

    static func search(_ q: TripQuery) async throws -> (offers: [Offer], insights: Insights?) {
        guard let key = Keys.value(.serpapi) else {
            throw Places.APIError(message: "Add a SerpApi key in Settings for Google Flights results.")
        }
        var c = URLComponents(string: "https://serpapi.com/search.json")!
        var items: [URLQueryItem] = [
            .init(name: "engine", value: "google_flights"),
            .init(name: "departure_id", value: q.from.code),
            .init(name: "arrival_id", value: q.to.code),
            .init(name: "outbound_date", value: Fmt.apiDay(q.depart)),
            .init(name: "type", value: q.returning == nil ? "2" : "1"),
            .init(name: "adults", value: String(q.adults)),
            .init(name: "travel_class", value: String((Cabin.allCases.firstIndex(of: q.cabin) ?? 0) + 1)),
            .init(name: "currency", value: Prefs.currency),
            .init(name: "hl", value: "en"),
            .init(name: "api_key", value: key),
        ]
        if let r = q.returning { items.append(.init(name: "return_date", value: Fmt.apiDay(r))) }
        if let a = q.airline, !a.isEmpty { items.append(.init(name: "include_airlines", value: a)) }
        c.queryItems = items
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 60
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if let e = reply?.error {
            // "Google Flights hasn't returned any results" is just an empty search.
            if e.lowercased().contains("hasn't returned any results") { return ([], nil) }
            throw Places.APIError(message: code == 401 ? "SerpApi didn't accept the key. Check it in Settings." : e)
        }
        guard code == 200, let reply else { throw Places.APIError(message: "SerpApi error (HTTP \(code)).") }

        let link = reply.search_metadata?.google_flights_url.flatMap(URL.init(string:))
        var offers: [Offer] = []
        for (i, item) in ((reply.best_flights ?? []) + (reply.other_flights ?? [])).enumerated() {
            if let o = offer(item, index: i, link: link, roundTrip: q.returning != nil) { offers.append(o) }
        }
        var insights: Insights?
        if let p = reply.price_insights {
            let r = p.typical_price_range.flatMap { $0.count == 2 ? $0[0]...$0[1] : nil }
            insights = Insights(lowest: p.lowest_price, level: p.price_level, typical: r)
        }
        return (offers, insights)
    }

    private static func offer(_ it: Item, index: Int, link: URL?, roundTrip: Bool) -> Offer? {
        guard let price = it.price, let first = it.flights.first, let last = it.flights.last,
              let dep = first.departure_airport.time, let arr = last.arrival_airport.time else { return nil }
        func t(_ s: String) -> LocalTime { LocalTime(s.replacingOccurrences(of: " ", with: "T")) }
        let segs = it.flights.map { s -> Segment in
            let num = s.flight_number ?? ""
            let code = num.split(separator: " ").first.map(String.init) ?? ""
            return Segment(from: s.departure_airport.id ?? "", to: s.arrival_airport.id ?? "",
                           departs: t(s.departure_airport.time ?? dep), arrives: t(s.arrival_airport.time ?? arr),
                           carrier: s.airline ?? "", carrierCode: code, flightNumber: num, operatedBy: nil)
        }
        let leg = Leg(from: first.departure_airport.id ?? "", to: last.arrival_airport.id ?? "",
                      departs: t(dep), arrives: t(arr),
                      minutes: it.total_duration ?? it.flights.compactMap(\.duration).reduce(0, +),
                      stops: it.flights.count - 1,
                      via: (it.layovers ?? []).compactMap(\.id), segments: segs)
        let names = Array(Set(it.flights.compactMap(\.airline)))
        return Offer(id: "gf-\(index)-\(dep)-\(segs.map(\.flightNumber).joined())",
                     price: Decimal(price), currency: Prefs.currency,
                     airline: names.count > 1 ? "Multiple airlines" : (first.airline ?? ""),
                     airlineCode: segs.first?.carrierCode ?? "",
                     outbound: leg, inbound: nil, source: .google, link: link,
                     roundTrip: roundTrip)
    }

    /// Searches left this month (doesn't use a search).
    static func usage() async -> Usage? {
        guard let key = Keys.value(.serpapi) else { return nil }
        var c = URLComponents(string: "https://serpapi.com/account.json")!
        c.queryItems = [.init(name: "api_key", value: key)]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let perMonth = d["searches_per_month"] as? Int else { return nil }
        let left = d["total_searches_left"] as? Int ?? d["plan_searches_left"] as? Int ?? 0
        return Usage(left: left, perMonth: perMonth, renews: d["plan_renewal_date"] as? String,
                     plan: d["plan_name"] as? String)
    }
}
