import AppKit
import EventKit
import SwiftUI

/// A flight found in the user's calendar.
struct CalendarFlight: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var timeZone: TimeZone?
    var airlineCode: String?
    var flightNumber: String?     // digits only
    var from: String?             // IATA code
    var to: String?               // IATA code
    var toName: String?           // from "Flight to Denver" when there's no code
    var calendarName: String
    var calendarColor: Color
    var location: String?
    var notes: String?
    var eventID: String?

    /// "UA 1234"
    var flightCode: String? {
        guard let a = airlineCode, let n = flightNumber else { return nil }
        return "\(a) \(n)"
    }

    var airlineName: String? { airlineCode.flatMap(Places.airlineName) }

    /// Departure airport's time zone (else the event's, else this Mac's).
    var departZone: TimeZone { from.flatMap(Places.location)?.tz ?? timeZone ?? .current }
    /// Arrival airport's time zone (else the departure's).
    var arriveZone: TimeZone { to.flatMap(Places.location)?.tz ?? departZone }

    /// "7:05 AM PST – 3:40 PM EST", each time local to its airport. Zone names
    /// appear only when they differ from this Mac's, and "+1" when it lands the next day.
    var localTimesText: String {
        let here = TimeZone.current
        let showZones = departZone.secondsFromGMT(for: start) != here.secondsFromGMT(for: start)
            || arriveZone.secondsFromGMT(for: end) != here.secondsFromGMT(for: end)
        func t(_ d: Date, _ z: TimeZone) -> String {
            let s = d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: z))
            return showZones ? "\(s) \(z.abbreviation(for: d) ?? "")" : s
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = departZone
        let d1 = cal.dateComponents([.year, .month, .day], from: start)
        cal.timeZone = arriveZone
        let d2 = cal.dateComponents([.year, .month, .day], from: end)
        let days = Calendar(identifier: .gregorian).dateComponents([.day], from: DateComponents(calendar: .init(identifier: .gregorian), year: d1.year, month: d1.month, day: d1.day).date!,
                                                                    to: DateComponents(calendar: .init(identifier: .gregorian), year: d2.year, month: d2.month, day: d2.day).date!).day ?? 0
        return "\(t(start, departZone)) – \(t(end, arriveZone))\(days > 0 ? " +\(days)" : days < 0 ? " \(days)" : "")"
    }

    var routeText: String {
        let f = from.map { Places.cityFor($0) ?? $0 }
        let t = to.map { Places.cityFor($0) ?? $0 } ?? toName
        switch (f, t) {
        case let (f?, t?): return "\(f) → \(t)"
        case let (nil, t?): return "To \(t)"
        case let (f?, nil): return "From \(f)"
        default: return title
        }
    }

    /// Flight status search (opens in the browser).
    var statusURL: URL? {
        guard let a = airlineCode, let n = flightNumber else { return nil }
        var c = URLComponents(string: "https://www.google.com/search")!
        c.queryItems = [.init(name: "q", value: "\(a)\(n) flight status")]
        return c.url
    }

    /// Opens the event in Calendar.
    var calendarURL: URL? {
        guard let id = eventID?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "ical://ekevent/\(id)?method=show&options=more")
    }
}

/// Finds flights in the user's calendars for the next year.
@MainActor
final class UpcomingStore: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var flights: [CalendarFlight] = []
    @Published private(set) var loading = false

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    init() {
        access = Self.currentAccess()
        // Reload when calendars change (new booking synced, event edited).
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.load() }
        }
        // Load now, so the My Upcoming tab knows whether it has anything to show.
        if access == .granted { load() }
    }

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: return .granted
        case .notDetermined: return .unknown
        default: return .denied
        }
    }

    func requestAccess() {
        Task {
            let ok = (try? await store.requestFullAccessToEvents()) ?? false
            access = ok ? .granted : Self.currentAccess()
            if ok { load() }
        }
    }

    func openPrivacySettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(u)
        }
    }

    func load() {
        access = Self.currentAccess()
        guard access == .granted else { return }
        loading = true
        Task {
            await Places.loadDirectories()
            let start = Calendar.current.date(byAdding: .hour, value: -6, to: Date())!
            let end = Calendar.current.date(byAdding: .year, value: 1, to: Date())!
            let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let events = store.events(matching: pred)
            var found: [CalendarFlight] = []
            var seen = Set<String>()
            for e in events {
                guard let f = Self.flight(from: e) else { continue }
                // The same flight is often in two calendars (e.g. work and personal).
                let key = "\(f.flightCode ?? f.title)|\(Int(f.start.timeIntervalSince1970 / 60))"
                if seen.insert(key).inserted { found.append(f) }
            }
            flights = found.sorted { $0.start < $1.start }
            loading = false
        }
    }

    /// Flights in the calendars between two dates (EventKit searches up to four years at a time).
    func flights(from start: Date, to end: Date) async -> [CalendarFlight] {
        guard Self.currentAccess() == .granted else { return [] }
        await Places.loadDirectories()
        var found: [CalendarFlight] = []
        var seen = Set<String>()
        var a = start
        while a < end {
            let b = min(end, Calendar.current.date(byAdding: .year, value: 1, to: a)!)
            let events = store.events(matching: store.predicateForEvents(withStart: a, end: b, calendars: nil))
            for e in events {
                guard let f = Self.flight(from: e) else { continue }
                let key = "\(f.flightCode ?? f.title)|\(Int(f.start.timeIntervalSince1970 / 60))"
                if seen.insert(key).inserted { found.append(f) }
            }
            a = b
            await Task.yield()
        }
        return found.sorted { $0.start < $1.start }
    }

    // MARK: Detection

    /// Airline code + number, e.g. "UA 1234", "UA1234", "B6 617", "(DL 22)".
    private static let flightRegex = try! NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]|[A-Z0-9][A-Z])\s?(\d{1,4})\b"#)
    private static let codeRegex = try! NSRegularExpression(pattern: #"\b([A-Z]{3})\b"#)
    private static let toRegex = try! NSRegularExpression(pattern: #"(?i)\bflight to ([A-Za-z .'-]+?)(?:\s*\(|\s*$|,| on | - )"#)
    /// "… to Oakland" after a flight number.
    private static let plainToRegex = try! NSRegularExpression(pattern: #"\bto ([A-Z][A-Za-z .'-]+?)(?:\s*\(|\s*$|,| on | - )"#)
    private static let keywords = ["flight", "✈", "airlines", "airways", "boarding", "depart"]
    /// Upper-case words that look like airport codes but aren't, in event text.
    private static let notAirports: Set<String> = ["THE", "AND", "FOR", "PST", "PDT", "EST", "EDT", "CST", "CDT", "MST", "MDT",
                                                   "UTC", "GMT", "USA", "CEO", "TBD", "TBA", "ETA", "ETD", "RSVP", "VIA", "NEW",
                                                   "APP", "PDF", "URL", "WEB", "FAQ", "ALL", "ONE", "TWO", "OUT", "NOT", "YOU"]

    static func flight(from e: EKEvent) -> CalendarFlight? {
        let title = e.title ?? ""
        let location = e.location ?? ""
        let notes = String((e.notes ?? "").prefix(2000))
        let head = "\(title)\n\(location)"

        // A flight number with a real airline code, preferring the title/location.
        var airline: String?, number: String?
        for text in [head, notes] where airline == nil {
            let ns = text as NSString
            for m in flightRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let a = ns.substring(with: m.range(at: 1)), n = ns.substring(with: m.range(at: 2))
                if Places.airlineName(a) != nil { airline = a; number = n; break }
            }
        }

        // Airport codes in order of appearance (title, then location, then notes).
        var codes: [String] = []
        for text in [title, location, notes] {
            let ns = text as NSString
            for m in codeRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let c = ns.substring(with: m.range(at: 1))
                if !notAirports.contains(c), Places.isPlace(c), !codes.contains(c) { codes.append(c) }
            }
        }

        var toName: String?
        let ns = title as NSString
        let whole = NSRange(location: 0, length: ns.length)
        if let m = toRegex.firstMatch(in: title, range: whole) {
            toName = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }

        // Signs it's a flight must be in the title or location, not just the notes
        // (notes mention flights in all sorts of meetings). The airline's own name counts.
        let headLower = head.lowercased()
        let airlineWord = airline.flatMap(Places.airlineName)?.split(separator: " ").first.map { $0.lowercased() }
        let hasKeyword = keywords.contains { headLower.contains($0) }
            || (airlineWord.map { $0.count > 2 && headLower.contains($0) } ?? false)
        if toName == nil, airline != nil, hasKeyword, let m = plainToRegex.firstMatch(in: title, range: whole) {
            toName = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
        // Needs a flight number plus some sign it's a flight, or a "Flight to …" title,
        // or two airport codes in the title with a flight keyword.
        let titleCodes = codes.filter { title.contains($0) }
        let isFlight = (airline != nil && (hasKeyword || codes.count >= 2))
            || toName != nil
            || (titleCodes.count >= 2 && hasKeyword && !e.isAllDay)
        guard isFlight, !e.isAllDay || airline != nil else { return nil }

        let cg = e.calendar?.cgColor.flatMap { NSColor(cgColor: $0) }
        return CalendarFlight(id: e.calendarItemIdentifier + "\(e.startDate.timeIntervalSince1970)",
                              title: title, start: e.startDate, end: e.endDate, timeZone: e.timeZone,
                              airlineCode: airline, flightNumber: number,
                              from: codes.first,
                              to: codes.count > 1 ? codes[1] : toName.flatMap(Places.cityCode(named:)),
                              toName: codes.count > 1 ? nil : toName,
                              calendarName: e.calendar?.title ?? "",
                              calendarColor: cg.map { Color(nsColor: $0) } ?? .accentColor,
                              location: location.isEmpty ? nil : location,
                              notes: notes.isEmpty ? nil : notes,
                              eventID: e.eventIdentifier)
    }
}
