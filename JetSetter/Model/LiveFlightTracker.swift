import CoreLocation
import Foundation
import SwiftUI

/// Follows one flight number live: finds its callsign and usual route, then
/// polls the plane's position every 15 seconds while it's on screen, keeping
/// the path flown so far.
@MainActor
final class LiveFlightTracker: ObservableObject, Identifiable {
    let id: UUID
    /// When it was added to the Tracking tab.
    let added: Date
    /// What was typed, e.g. "UA 1".
    let input: String
    /// The matching flight from the user's calendar, for scheduled times.
    let scheduled: CalendarFlight?

    @Published private(set) var callsign: String?
    /// The route shown: of the known routes, the one that fits where the plane is.
    @Published private(set) var route: LiveFlights.Route?
    private var routes: [LiveFlights.Route] = []
    @Published private(set) var position: LiveFlights.Position?
    @Published private(set) var trail: [LiveFlights.TrackPoint] = []
    /// The airframe's details, looked up once per plane.
    @Published private(set) var aircraft: LiveFlights.Aircraft?
    @Published private(set) var error: String?
    @Published private(set) var loading = true
    @Published private(set) var lastPoll: Date?
    /// When it was seen (or reckoned) to have landed.
    @Published private(set) var landedAt: Date?
    /// The latest estimate of when it lands, kept for when it's no longer seen.
    @Published private(set) var expectedArrival: Date?

    private var trackFetched: (hex: String, at: Date)?
    private var aircraftHex: String?

    init(input: String, scheduled: CalendarFlight?, id: UUID = UUID(), added: Date = Date(),
         landedAt: Date? = nil, expectedArrival: Date? = nil) {
        self.id = id
        self.added = added
        self.landedAt = landedAt
        self.expectedArrival = expectedArrival ?? scheduled?.end
        self.input = input
        self.scheduled = scheduled
    }

    /// Looks the flight up, then keeps it current until the task is cancelled.
    func run() async {
        if callsign == nil {
            do {
                let candidates = try await LiveFlights.callsigns(for: input)
                // A shared two-letter code: prefer the airline flying it right now,
                // then one whose route is known.
                for cs in candidates where candidates.count > 1 {
                    if let p = try? await LiveFlights.position(cs) { callsign = cs; position = p; break }
                }
                if callsign == nil, candidates.count > 1 {
                    for cs in candidates {
                        let r = await LiveFlights.routes(cs)
                        if !r.isEmpty { callsign = cs; routes = r; break }
                    }
                }
                callsign = callsign ?? candidates.first
                if routes.isEmpty, let cs = callsign { routes = await LiveFlights.routes(cs) }
                route = LiveFlights.best(routes, for: position)
            } catch {
                self.error = error.localizedDescription
                loading = false
                return
            }
        }
        loading = false
        while !Task.isCancelled {
            await poll()
            try? await Task.sleep(for: .seconds(15))
        }
    }

    private func poll() async {
        guard let cs = callsign else { return }
        do {
            // When it isn't seen this time, keep the last position (shown as "last seen").
            if let p = try await LiveFlights.position(cs) {
                if position?.hex != p.hex { trail = [] }
                position = p
                route = LiveFlights.best(routes, for: p)
                if !p.onGround, trail.last.map({ p.time > $0.time }) ?? true {
                    trail.append(.init(time: p.time, coord: p.coord))
                }
            }
            error = nil
        } catch {
            self.error = "Couldn't reach the live data: \(error.localizedDescription)"
        }
        lastPoll = Date()
        noteArrival()

        if let p = position, aircraftHex != p.hex {
            aircraftHex = p.hex
            aircraft = await LiveFlights.aircraft(hex: p.hex, registration: p.registration)
        }

        // The path so far, from OpenSky: once per plane, then every 5 minutes. Not
        // while it waits at the origin, when OpenSky would give the previous flight.
        guard let p = position, !(p.onGround && near(p.coord, route?.origin)) else { return }
        if let f = trackFetched, f.hex == p.hex, Date().timeIntervalSince(f.at) < 300 { return }
        trackFetched = (p.hex, Date())
        let t = await LiveFlights.track(hex: p.hex, callsign: cs)
        if let last = t.last {
            trail = t + trail.filter { $0.time > last.time }
        }
    }

    /// Keeps the landing time, or failing that the expected arrival, up to date.
    private func noteArrival() {
        if let eta = estimatedArrival { expectedArrival = eta }
        guard landedAt == nil, let p = position else { return }
        if phase == .landed {
            landedAt = p.time
        } else if stale, !p.onGround, let d = route?.destination,
                  Self.km(p.coord, d.coord) < 60, (p.altitude ?? 0) < 10_000 {
            // Dropped out of sight low and close to the destination: it's landing.
            landedAt = p.time.addingTimeInterval(5 * 60)
        }
    }

    /// Landed more than an hour ago (or, never seen landing, due more than an hour ago
    /// and not seen flying since).
    var finished: Bool {
        let hour: TimeInterval = 3600
        if let l = landedAt { return Date().timeIntervalSince(l) > hour }
        guard let eta = expectedArrival, Date().timeIntervalSince(eta) > hour else { return false }
        return position == nil || stale
    }

    // MARK: Derived

    /// ICAO type code, from the broadcast or the airframe lookup.
    var typeCode: String? { position?.aircraftType ?? aircraft?.icaoType }
    var aircraftType: AircraftType? { AircraftType.lookup(typeCode) }

    enum Phase {
        case notSeen, atOrigin, airborne, landed, onGround
    }

    var phase: Phase {
        guard let p = position else { return .notSeen }
        if !p.onGround { return .airborne }
        if near(p.coord, route?.destination) { return .landed }
        if near(p.coord, route?.origin) { return .atOrigin }
        return .onGround
    }

    /// How long since the plane was last heard from.
    var age: TimeInterval? { position.map { Date().timeIntervalSince($0.time) } }
    /// Not heard from for a few minutes (out of receiver range, or switched off).
    var stale: Bool { (age ?? 0) > 180 }

    /// Kilometres still to fly, straight to the destination.
    var remainingKm: Double? {
        guard let p = position, let d = route?.destination else { return nil }
        return Self.km(p.coord, d.coord)
    }

    /// 0…1 of the way from origin to destination.
    var progress: Double? {
        guard let p = position, let o = route?.origin, let d = route?.destination else { return nil }
        let done = Self.km(o.coord, p.coord), left = Self.km(p.coord, d.coord)
        return done + left > 0 ? done / (done + left) : nil
    }

    /// Rough arrival time at the current ground speed (plus a few minutes to land).
    var estimatedArrival: Date? {
        guard phase == .airborne, let p = position, let km = remainingKm,
              let kt = p.groundSpeed, kt > 80 else { return nil }
        let hours = km / (kt * 1.852)
        return p.time.addingTimeInterval(hours * 3600 + 8 * 60)
    }

    private func near(_ c: CLLocationCoordinate2D, _ a: LiveFlights.Airport?) -> Bool {
        guard let a else { return false }
        return Self.km(c, a.coord) < 10
    }

    static func km(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
    }
}

// MARK: - Display

extension LiveFlightTracker {
    /// "UA 1"
    var code: String {
        guard let p = LiveFlights.parse(input) else { return input.uppercased() }
        return "\(p.airline) \(p.number)"
    }

    /// IATA airline code for the logo.
    var logoCode: String? {
        if let a = route?.airlineIATA { return a }
        guard let p = LiveFlights.parse(input), p.airline.count == 2 else { return nil }
        return p.airline
    }

    /// "Atlanta → San Diego"
    var routeText: String {
        func name(_ a: LiveFlights.Airport?) -> String? {
            guard let a else { return nil }
            return a.iata.flatMap(Places.cityFor) ?? a.city ?? a.code
        }
        switch (name(route?.origin), name(route?.destination)) {
        case let (o?, d?): return "\(o) → \(d)"
        case let (nil, d?): return "To \(d)"
        case let (o?, nil): return "From \(o)"
        default: return code
        }
    }

    /// "ATL → SAN"
    var routeCodes: String? {
        guard let o = route?.origin?.code, let d = route?.destination?.code else { return nil }
        return "\(o) → \(d)"
    }

    var statusText: String {
        if loading { return "Looking up…" }
        if callsign == nil { return "Not found" }
        if stale, let a = age, phase == .airborne { return "Last seen \(LiveFlightView.duration(a)) ago" }
        switch phase {
        case .airborne:
            let v = position?.verticalRate ?? 0
            return v > 500 ? "Climbing" : v < -500 ? "Descending" : "In the air"
        case .landed: return "Landed"
        case .atOrigin: return "At \(route?.origin?.code ?? "the gate")"
        case .onGround: return "On the ground"
        case .notSeen:
            if let s = scheduled, s.start > Date() { return "Departs in \(LiveFlightView.duration(s.start.timeIntervalSinceNow))" }
            return "Not seen yet"
        }
    }

    var statusColor: Color {
        if stale { return .orange }
        switch phase {
        case .airborne: return .accentColor
        case .landed: return .green
        default: return .secondary
        }
    }
}
