import Foundation

/// Live fares straight from airlines via Duffel's offer requests. Searching is
/// free; Duffel only charges when a booking is made, which this app doesn't do
/// (it links out to book instead).
enum Duffel {
    private struct Carrier: Decodable { let name: String?; let iata_code: String? }
    private struct Airport: Decodable { let iata_code: String?; let city_name: String? }
    private struct Seg: Decodable {
        let departing_at: String
        let arriving_at: String
        let origin: Airport
        let destination: Airport
        let marketing_carrier: Carrier?
        let operating_carrier: Carrier?
        let marketing_carrier_flight_number: String?
    }
    private struct Slice: Decodable {
        let duration: String?
        let origin: Airport
        let destination: Airport
        let segments: [Seg]
    }
    private struct RawOffer: Decodable {
        let id: String
        let total_amount: String
        let total_currency: String
        let owner: Carrier?
        let slices: [Slice]
    }
    private struct Reply: Decodable {
        struct D: Decodable { let offers: [RawOffer]? }
        let data: D
    }
    private struct ErrorReply: Decodable {
        struct E: Decodable { let message: String?; let title: String? }
        let errors: [E]?
    }

    /// Live offers for a trip, cheapest first.
    static func search(_ q: TripQuery, maxConnections: Int = 2) async throws -> [Offer] {
        guard let token = Keys.value(.duffel) else {
            throw Places.APIError(message: "Add a Duffel key in Settings ▸ API Keys for live fares.")
        }
        var slices: [[String: String]] = [
            ["origin": q.from.code, "destination": q.to.code, "departure_date": Fmt.apiDay(q.depart)],
        ]
        if let r = q.returning {
            slices.append(["origin": q.to.code, "destination": q.from.code, "departure_date": Fmt.apiDay(r)])
        }
        let body: [String: Any] = ["data": [
            "slices": slices,
            "passengers": Array(repeating: ["type": "adult"], count: max(1, q.adults)),
            "cabin_class": q.cabin.rawValue,
            "max_connections": maxConnections,
        ]]

        var c = URLComponents(string: "https://api.duffel.com/air/offer_requests")!
        c.queryItems = [.init(name: "return_offers", value: "true"), .init(name: "supplier_timeout", value: "15000")]
        var req = URLRequest(url: c.url!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("v2", forHTTPHeaderField: "Duffel-Version")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        flightsLog.notice("duffel: HTTP \(code) \(data.count) bytes in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
        if !(200..<300).contains(code) {
            flightsLog.error("duffel body: \(String(decoding: data.prefix(600), as: UTF8.self), privacy: .public)")
        }
        guard (200..<300).contains(code) else {
            let msg = (try? JSONDecoder().decode(ErrorReply.self, from: data))?.errors?.first
            if code == 401 { throw Places.APIError(message: "Duffel didn't accept the key. Check it in Settings ▸ API Keys.") }
            throw Places.APIError(message: msg?.message ?? msg?.title ?? "Duffel error (HTTP \(code)).")
        }
        let reply: Reply
        do { reply = try JSONDecoder().decode(Reply.self, from: data) } catch {
            flightsLog.error("duffel decode: \(String(describing: error), privacy: .public)")
            throw Places.APIError(message: "Unexpected reply from Duffel.")
        }
        let book = Travelpayouts.searchURL(q)
        return (reply.data.offers ?? []).compactMap { offer($0, link: book) }
            .sorted { $0.price < $1.price }
    }

    private static func offer(_ o: RawOffer, link: URL?) -> Offer? {
        guard let price = Decimal(string: o.total_amount), let first = o.slices.first,
              let out = leg(first) else { return nil }
        let inbound = o.slices.count > 1 ? leg(o.slices[1]) : nil
        let carrier = o.owner ?? first.segments.first?.marketing_carrier
        return Offer(id: o.id, price: price, currency: o.total_currency,
                     airline: carrier?.name ?? "", airlineCode: carrier?.iata_code ?? "",
                     outbound: out, inbound: inbound, source: .live, link: link)
    }

    private static func leg(_ s: Slice) -> Leg? {
        guard let a = s.segments.first, let b = s.segments.last else { return nil }
        let segs = s.segments.map { g -> Segment in
            let m = g.marketing_carrier, op = g.operating_carrier
            return Segment(from: g.origin.iata_code ?? "", to: g.destination.iata_code ?? "",
                           departs: LocalTime(g.departing_at), arrives: LocalTime(g.arriving_at),
                           carrier: m?.name ?? "", carrierCode: m?.iata_code ?? "",
                           flightNumber: "\(m?.iata_code ?? "")\(g.marketing_carrier_flight_number ?? "")",
                           operatedBy: op?.name != nil && op?.name != m?.name ? op?.name : nil)
        }
        var minutes = Fmt.isoMinutes(s.duration)
        if minutes == 0, let d1 = LocalTime(a.departing_at).date, let d2 = LocalTime(b.arriving_at).date {
            minutes = max(0, Int(d2.timeIntervalSince(d1) / 60))   // rough: ignores time zones
        }
        return Leg(from: s.origin.iata_code ?? a.origin.iata_code ?? "", to: s.destination.iata_code ?? b.destination.iata_code ?? "",
                   departs: LocalTime(a.departing_at), arrives: LocalTime(b.arriving_at),
                   minutes: minutes, stops: s.segments.count - 1,
                   via: s.segments.dropLast().compactMap { $0.destination.iata_code }, segments: segs)
    }
}
