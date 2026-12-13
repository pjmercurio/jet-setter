import Foundation
import os

let flightsLog = Logger(subsystem: "local.jetsetter.JetSetter", category: "search")
import SwiftUI
import UserNotifications

enum SortTab: String, CaseIterable, Identifiable {
    case best = "Best", cheapest = "Cheapest", fastest = "Fastest"
    var id: String { rawValue }
}

enum StopsFilter: Int, CaseIterable, Identifiable {
    case any = 99, oneOrLess = 1, direct = 0
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .any: return "Any stops"
        case .oneOrLess: return "Up to 1 stop"
        case .direct: return "Direct only"
        }
    }
}

// MARK: Search

@MainActor
final class SearchStore: ObservableObject {
    @Published var from: Place? = Prefs.home
    @Published var to: Place?
    @Published var depart = Calendar.current.date(byAdding: .day, value: 14, to: Date())!
    @Published var returning = Calendar.current.date(byAdding: .day, value: 21, to: Date())!
    @Published var isReturn = true
    @Published var adults = 1
    @Published var cabin = Cabin.economy
    /// Preferred airline (IATA code), empty for any. Remembered between launches.
    @Published var airline = UserDefaults.standard.string(forKey: "preferredAirline") ?? "" {
        didSet { UserDefaults.standard.set(airline, forKey: "preferredAirline") }
    }

    @Published private(set) var results: [Offer] = []
    @Published private(set) var searched: TripQuery?
    @Published private(set) var loading = false
    @Published var error: String?
    /// Shown above results, e.g. when cached prices are for nearby dates.
    @Published private(set) var note: String?
    /// Google's read on prices for the trip (SerpApi searches).
    @Published private(set) var insights: SerpApi.Insights?
    /// SerpApi searches left this month, refreshed after each search.
    @Published private(set) var serpUsage: SerpApi.Usage?
    @Published var sort = SortTab.best
    /// Showing the full search form (vs. the one-line summary above results).
    @Published var editing = true
    @Published var stops = StopsFilter.any

    private var task: Task<Void, Never>?
    /// Called with each search's results (watched trips record their price).
    var onResults: ((TripQuery, [Offer]) -> Void)?

    var query: TripQuery? {
        guard let from, let to else { return nil }
        return TripQuery(from: from, to: to, depart: depart, returning: isReturn ? returning : nil,
                         adults: adults, cabin: cabin, airline: airline.isEmpty ? nil : airline)
    }

    func swap() { (from, to) = (to, from) }

    func search() {
        guard let q = query else {
            flightsLog.notice("search: missing from/to (from=\(self.from?.code ?? "nil", privacy: .public) to=\(self.to?.code ?? "nil", privacy: .public))")
            return
        }
        flightsLog.notice("search: \(q.from.code, privacy: .public)-\(q.to.code, privacy: .public) \(Fmt.apiDay(q.depart), privacy: .public) return=\(q.returning.map(Fmt.apiDay) ?? "-", privacy: .public) duffel=\(Keys.hasDuffel)")
        task?.cancel()
        editing = false
        loading = true
        error = nil
        note = nil
        insights = nil
        results = []
        searched = q
        task = Task {
            defer { if !Task.isCancelled { loading = false } }
            do {
                let offers: [Offer]
                if Keys.hasSerpApi {
                    let r = try await SerpApi.search(q)
                    offers = r.offers
                    insights = r.insights
                    Task { serpUsage = await SerpApi.usage() }
                } else if Keys.hasDuffel {
                    offers = try await Duffel.search(q)
                } else {
                    offers = try await cachedFares(q)
                }
                guard !Task.isCancelled else { return }
                flightsLog.notice("search: \(offers.count) offers")
                results = offers
                onResults?(q, offers)
                if offers.isEmpty { error = "No flights found for these dates." }
            } catch {
                flightsLog.error("search failed: \(String(describing: error), privacy: .public)")
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    /// Cached prices for the exact dates; when there are none (they only exist
    /// for dates people searched recently), the closest dates in the same month.
    private func cachedFares(_ q: TripQuery) async throws -> [Offer] {
        let exact = try await Travelpayouts.prices(from: q.from.code, to: q.to.code, departure: Fmt.apiDay(q.depart),
                                                   returning: q.returning.map(Fmt.apiDay), oneWay: !q.isReturn, limit: 30)
        if !exact.isEmpty { return exact }
        let month = try await Travelpayouts.prices(from: q.from.code, to: q.to.code, departure: Fmt.apiMonth(q.depart),
                                                   returning: q.returning.map(Fmt.apiMonth), oneWay: !q.isReturn, limit: 100)
        guard !month.isEmpty else { return [] }
        // Closest to the requested dates first (days off, outbound and return), cheapest breaking ties.
        func off(_ o: Offer) -> Int {
            func days(_ a: Date?, _ b: Date?) -> Int {
                guard let a, let b else { return 0 }
                return abs(Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0)
            }
            return days(Fmt.day(o.outbound.departs.text), q.depart)
                + days(o.inbound.flatMap { Fmt.day($0.departs.text) }, q.returning)
        }
        let near = month.sorted { (off($0), $0.price) < (off($1), $1.price) }.prefix(30)
        note = "No recent prices for those exact dates, so these are the closest dates found this month. Check each result's dates."
        return Array(near)
    }

    /// Results after the stops and airline filters, ordered for the selected tab.
    var shown: [Offer] { Self.order(filtered, by: sort) }

    private var filtered: [Offer] {
        results.filter { $0.maxStops <= stops.rawValue && (airline.isEmpty || $0.flies(airline)) }
    }

    /// Results hidden only because of the preferred airline.
    var hiddenByAirline: Int {
        airline.isEmpty ? 0 : results.filter { $0.maxStops <= stops.rawValue }.count - filtered.count
    }

    /// Airlines to offer in the menu: the major ones (plus the current choice).
    var airlineOptions: [String] {
        var codes = AirlineChoices.common
        if !airline.isEmpty, !codes.contains(airline) { codes.append(airline) }
        return codes.sorted { AirlineChoices.name($0) < AirlineChoices.name($1) }
    }

    /// The top result for each tab, for the tab headers.
    func top(_ tab: SortTab) -> Offer? {
        Self.order(filtered, by: tab).first
    }

    /// "Best" weighs price and total travel time together (price counts more).
    static func order(_ list: [Offer], by tab: SortTab) -> [Offer] {
        switch tab {
        case .cheapest: return list.sorted { $0.price < $1.price }
        case .fastest: return list.sorted { ($0.totalMinutes, $0.price) < ($1.totalMinutes, $1.price) }
        case .best:
            guard let minP = list.map(\.priceValue).min(), minP > 0,
                  let minT = list.map(\.totalMinutes).filter({ $0 > 0 }).min() else {
                return list.sorted { $0.price < $1.price }
            }
            func score(_ o: Offer) -> Double {
                let t = o.totalMinutes > 0 ? Double(o.totalMinutes) / Double(minT) : 1.5
                return o.priceValue / minP + 0.6 * t + 0.15 * Double(o.maxStops)
            }
            return list.sorted { score($0) < score($1) }
        }
    }

    // MARK: Price calendar

    @Published var calendarMonth = Date()
    @Published private(set) var calendar: [String: Offer] = [:]
    @Published private(set) var calendarLoading = false
    @Published private(set) var calendarError: String?

    func loadCalendar() {
        guard let from, let to else { return }
        let month = calendarMonth
        calendarLoading = true
        calendarError = nil
        Task {
            defer { calendarLoading = false }
            do {
                let days = try await Travelpayouts.calendar(from: from.code, to: to.code, month: Fmt.apiMonth(month),
                                                            returning: isReturn)
                guard Fmt.apiMonth(month) == Fmt.apiMonth(calendarMonth) else { return }
                calendar = days
                if days.isEmpty { calendarError = "No recent prices for this month." }
            } catch {
                calendar = [:]
                calendarError = error.localizedDescription
            }
        }
    }

    /// Picks a calendar day: depart then, keep the same trip length, and search.
    func choose(day: Date) {
        let length = Calendar.current.dateComponents([.day], from: depart, to: returning).day ?? 7
        depart = day
        returning = Calendar.current.date(byAdding: .day, value: max(1, length), to: day)!
        search()
    }
}

// MARK: Explore

@MainActor
final class ExploreStore: ObservableObject {
    @Published var from: Place? = Prefs.home
    @Published var month = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
    @Published var isReturn = true
    @Published var directOnly = false
    @Published private(set) var results: [Offer] = []
    @Published private(set) var loading = false
    @Published var error: String?

    /// Next 12 months, for the picker.
    var months: [Date] {
        let start = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!
        return (0..<12).compactMap { Calendar.current.date(byAdding: .month, value: $0, to: start) }
    }

    func load() {
        guard let from else { return }
        loading = true
        error = nil
        Task {
            defer { loading = false }
            await Places.loadDirectories()
            do {
                let m = Fmt.apiMonth(month)
                let list = try await Travelpayouts.prices(from: from.code, to: nil, departure: m,
                                                          returning: isReturn ? m : nil, oneWay: !isReturn,
                                                          directOnly: directOnly, unique: true, limit: 60)
                // One per destination, cheapest first.
                var seen = Set<String>()
                results = list.sorted { $0.price < $1.price }.filter { seen.insert(destination($0)).inserted }
                if results.isEmpty { error = "No recent prices from \(from.code) for this month." }
            } catch {
                results = []
                self.error = error.localizedDescription
            }
        }
    }

    func destination(_ o: Offer) -> String { o.toCity ?? o.outbound.to }
}

// MARK: Price alerts

struct PriceAlert: Codable, Identifiable, Hashable {
    var id = UUID()
    var query: TripQuery
    var currency: String
    var firstPrice: Double?
    var lastPrice: Double?
    var lowestPrice: Double?
    var lastChecked: Date?
    var history: [Point] = []
    /// Why the last check found no price (nil after a successful check).
    var lastError: String?
    var lastAttempt: Date?
    /// Where the prices came from (Offer.Source raw value). Prices from
    /// different sources aren't comparable, so switching starts a new history.
    var source: String?

    struct Point: Codable, Hashable { var date: Date; var price: Double }

    /// Change from the first price seen, as a fraction (negative = cheaper).
    var change: Double? {
        guard let f = firstPrice, let l = lastPrice, f > 0 else { return nil }
        return (l - f) / f
    }
}

@MainActor
final class AlertStore: ObservableObject {
    @Published private(set) var alerts: [PriceAlert] = []
    @Published private(set) var checking: Set<UUID> = []

    /// Where watched prices come from: live Duffel fares, else Google Flights
    /// (SerpApi), else Travelpayouts' recent prices.
    static var source: Offer.Source {
        Keys.hasDuffel ? .live : Keys.hasSerpApi ? .google : .cached
    }
    /// Google Flights checks use the SerpApi monthly allowance, so they run
    /// once a day; the others are free and run every 3 hours.
    static var interval: TimeInterval { source == .google ? 24 * 3600 : 3 * 3600 }
    static var intervalText: String { source == .google ? "checked daily on Google Flights" : "checked every 3 hours" }
    private var timer: Timer?

    private var file: URL {
        let dir = AppData.folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("alerts.json")
    }

    init() {
        if let d = try? Data(contentsOf: file), let a = try? JSONDecoder().decode([PriceAlert].self, from: d) {
            alerts = a
        }
        // Check when due (every 3 hours, or daily for Google Flights), plus soon after launch.
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkDue() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkDue() }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(alerts) { try? d.write(to: file, options: .atomic) }
    }

    func isWatching(_ q: TripQuery) -> Bool { alerts.contains { Self.same($0.query, q) } }

    private static func same(_ a: TripQuery, _ b: TripQuery) -> Bool {
        a.from.code == b.from.code && a.to.code == b.to.code && Fmt.apiDay(a.depart) == Fmt.apiDay(b.depart)
            && a.returning.map(Fmt.apiDay) == b.returning.map(Fmt.apiDay) && a.adults == b.adults && a.cabin == b.cabin
    }

    func watch(_ q: TripQuery, currentPrice: Offer?) {
        guard !isWatching(q) else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        var a = PriceAlert(query: q, currency: currentPrice?.currency ?? Prefs.currency)
        // Only start from the search's price when it's the same kind the checks use
        // (Google Flights prices aren't comparable with the cached ones checked later).
        let comparable = currentPrice.map { $0.source == Self.source } ?? false
        let currentPrice = comparable ? currentPrice : nil
        if let p = currentPrice?.priceValue {
            a.firstPrice = p; a.lastPrice = p; a.lowestPrice = p; a.lastChecked = Date()
            a.history = [.init(date: Date(), price: p)]
            a.source = Self.source.rawValue
        }
        alerts.insert(a, at: 0)
        save()
        if currentPrice == nil { check(a.id) }
    }

    func remove(_ id: UUID) {
        alerts.removeAll { $0.id == id }
        save()
    }

    /// Drops alerts whose departure has passed.
    private func prune() {
        let today = Calendar.current.startOfDay(for: Date())
        let before = alerts.count
        alerts.removeAll { $0.query.depart < today }
        if alerts.count != before { save() }
    }

    func checkDue() {
        prune()
        for a in alerts where Date().timeIntervalSince(a.lastAttempt ?? a.lastChecked ?? .distantPast) >= Self.interval {
            check(a.id)
        }
    }

    func checkAll() { alerts.forEach { check($0.id) } }

    func check(_ id: UUID) {
        guard let a = alerts.first(where: { $0.id == id }), !checking.contains(id) else { return }
        checking.insert(id)
        Task {
            defer { checking.remove(id) }
            let q = a.query
            var failure: String?
            var offers: [Offer] = []
            let source = Self.source
            do {
                switch source {
                case .live:
                    offers = try await Duffel.search(q)
                case .google:
                    offers = try await SerpApi.search(q).offers
                case .cached:
                    offers = try await Travelpayouts.prices(from: q.from.code, to: q.to.code, departure: Fmt.apiDay(q.depart),
                                                            returning: q.returning.map(Fmt.apiDay), oneWay: !q.isReturn, limit: 5)
                }
            } catch {
                failure = (error as? Places.APIError)?.message ?? error.localizedDescription
            }
            let matching = offers.filter { o in q.airline.map { o.flies($0) } ?? true }
            guard let i = alerts.firstIndex(where: { $0.id == id }) else { return }
            guard let cheapest = matching.min(by: { $0.price < $1.price }) else {
                alerts[i].lastAttempt = Date()
                alerts[i].lastError = failure ?? {
                    switch source {
                    case .live: return "No fares found for these dates."
                    case .google: return "Google Flights found no fares for these dates."
                    case .cached: return "No recent fares found for these exact dates. Travelpayouts only has prices people searched lately; add a SerpApi or Duffel key in Settings."
                    }
                }()
                save()
                return
            }
            record(at: i, cheapest, source: source, notifyOnLow: true)
        }
    }

    /// Adds a search's price to a watched trip's history when it's the same
    /// trip and the same kind of price the checks use (so the graph stays
    /// comparable). Counts as a check, so it also puts off the next one.
    func recordSearch(_ q: TripQuery, offers: [Offer]) {
        let source = Self.source
        guard let i = alerts.firstIndex(where: { Self.same($0.query, q) }) else { return }
        let a = alerts[i]
        let cheapest = offers
            .filter { $0.source == source }
            .filter { o in a.query.airline.map { o.flies($0) } ?? true }
            // Recent (cached) prices can be for nearby dates; only the exact ones count.
            .filter { o in source != .cached || o.outbound.departs.text.hasPrefix(Fmt.apiDay(q.depart)) }
            .min(by: { $0.price < $1.price })
        guard let cheapest else { return }
        // You're looking at this price, so no notification for it.
        record(at: i, cheapest, source: source, notifyOnLow: false)
    }

    private func record(at i: Int, _ cheapest: Offer, source: Offer.Source, notifyOnLow: Bool) {
        let p = cheapest.priceValue
        var al = alerts[i]
        if let old = al.source, old != source.rawValue {
            // New price source: start the history over.
            al.firstPrice = nil; al.lowestPrice = nil; al.history = []
        }
        al.source = source.rawValue
        let previousLow = al.lowestPrice
        al.currency = cheapest.currency
        al.firstPrice = al.firstPrice ?? p
        al.lastPrice = p
        al.lowestPrice = min(al.lowestPrice ?? p, p)
        al.lastChecked = Date()
        al.lastAttempt = al.lastChecked
        al.lastError = nil
        al.history.append(.init(date: Date(), price: p))
        // Keep about a year of 3-hourly checks.
        if al.history.count > 3000 { al.history.removeFirst(al.history.count - 3000) }
        alerts[i] = al
        save()
        // Notify on a new low that's at least 3% under the previous one.
        if notifyOnLow, let low = previousLow, p < low * 0.97 {
            notify(al, price: p, was: low)
        }
    }

    private func notify(_ a: PriceAlert, price: Double, was: Double) {
        let c = UNMutableNotificationContent()
        c.title = "\(a.query.from.cityName ?? a.query.from.name) → \(a.query.to.cityName ?? a.query.to.name) dropped"
        c.body = "\(Fmt.price(price, a.currency)) (was \(Fmt.price(was, a.currency))) · \(a.query.datesText)"
        c.sound = .default
        c.userInfo = ["alert": a.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.id.uuidString + "-\(Int(price))",
                                                                     content: c, trigger: nil))
    }
}
