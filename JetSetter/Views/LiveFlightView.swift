import AppKit
import MapKit
import SwiftUI

/// A flight number followed live: the plane on a map with the path it has
/// flown, its altitude, speed and heading, and a rough arrival time.
struct LiveFlightView: View {
    @ObservedObject var t: LiveFlightTracker
    @AppStorage("gaugeStyle") private var gaugeStyle = GaugeStyle.classic
    @State private var showSources = false
    @State private var showAircraft = false
    @State private var showPlane = false
    var back: () -> Void
    var backTitle: String

    init(tracker: LiveFlightTracker, backTitle: String = "Tracking", back: @escaping () -> Void) {
        t = tracker
        self.back = back
        self.backTitle = backTitle
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: back) { Label(backTitle, systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                Spacer()
                updated
            }
            .padding(.horizontal, 12).padding(.vertical, 8)

            FitScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if t.loading {
                        ProgressView("Looking up \(t.input)…")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else if t.callsign == nil {
                        message("exclamationmark.triangle", t.error ?? "Couldn't find that flight.")
                    } else {
                        map
                        header
                        if let s = t.scheduled { schedule(s) }
                        if t.phase == .airborne { progressBar }
                        if t.position == nil { notSeen } else { stats }
                        if let e = t.error { message("wifi.exclamationmark", e) }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 14)
            }
        }
    }

    // MARK: Parts

    /// "Updated 10s ago", ticking, and an ⓘ for where the data comes from.
    private var updated: some View {
        HStack(spacing: 6) {
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                if let d = t.lastPoll {
                    HStack(spacing: 4) {
                        Circle().fill(t.stale || t.position == nil ? Color.secondary : .green).frame(width: 6, height: 6)
                        Text("Updated \(Self.ago(d))")
                    }
                }
            }
            Button { showSources.toggle() } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .help("Where this data comes from")
            .popover(isPresented: $showSources, arrowEdge: .bottom) { sources }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private var map: some View {
        LiveFlightMap(origin: t.route?.origin, destination: t.route?.destination,
                      trail: t.trail.map { $0.coord }, plane: t.position)
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var code: String { t.code }
    private var routeText: String { t.routeText }
    private var statusText: String { t.statusText }
    private var statusColor: Color { t.statusColor }

    private var header: some View {
        HStack(spacing: 12) {
            if let a = t.logoCode { AirlineLogo(code: a, size: 44, crop: 0.2, inset: 4) }
            VStack(alignment: .leading, spacing: 2) {
                Text(routeText).font(.title3.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(statusText).font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(statusColor.opacity(0.15)))
                .foregroundStyle(statusColor)
                .fixedSize()
        }
    }

    /// "UA 1 · United Airlines · UAL1"
    private var subtitle: String {
        var parts = [code]
        if let n = t.route?.airlineName { parts.append(n) }
        if let cs = t.callsign, cs != code.replacingOccurrences(of: " ", with: "") { parts.append(cs) }
        return parts.joined(separator: " · ")
    }

    private func schedule(_ s: CalendarFlight) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar").foregroundStyle(.secondary)
            Text("Scheduled \(s.localTimesText)")
        }
        .font(.caption)
    }

    /// Origin ——✈—— destination, with the time and distance left.
    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(t.route?.origin?.code ?? "").font(.caption.weight(.semibold))
                ProgressView(value: t.progress ?? 0).tint(.accentColor)
                Text(t.route?.destination?.code ?? "").font(.caption.weight(.semibold))
            }
            HStack {
                if let km = t.remainingKm { Text("\(Self.distance(km)) to go") }
                Spacer()
                if let eta = t.estimatedArrival {
                    let tz = t.route?.destination?.iata.flatMap(Places.location)?.tz ?? .current
                    Text("Lands ≈ \(eta.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: tz))) \(tz.abbreviation(for: eta) ?? "") · \(Self.duration(eta.timeIntervalSinceNow)) left")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var stats: some View {
        let p = t.position!
        return VStack(spacing: 8) {
            gauges(p)
            HStack(spacing: 8) {
                if t.typeCode != nil || t.aircraft != nil { aircraftBox }
                if let r = p.registration ?? t.aircraft?.registration { registrationBox(r) }
                stat("Last position", Self.ago(p.time))
            }
        }
    }

    /// Altimeter, airspeed, heading and vertical speed, each reading below its dial.
    /// Right-click to change their look.
    private func gauges(_ p: LiveFlights.Position) -> some View {
        let alt = p.onGround ? 0 : p.altitude.map(Double.init)
        let vs = p.onGround ? 0 : p.verticalRate.map(Double.init)
        return HStack(alignment: .top, spacing: 8) {
            GaugeCell(instrument: .altimeter(alt), style: gaugeStyle,
                      value: p.onGround ? "Ground" : p.altitude.map { "\($0.formatted()) ft" } ?? "—",
                      caption: "Altitude")
                .help("Altitude. Classic dial: long hand hundreds of feet, short hand thousands, thin pointer tens of thousands")
            GaugeCell(instrument: .airspeed(p.groundSpeed), style: gaugeStyle,
                      value: p.groundSpeed.map { "\(Int($0)) kt" } ?? "—",
                      caption: p.groundSpeed.map { "\(Int($0 * 1.15078)) mph" } ?? "Speed")
                .help(p.groundSpeed.map { "Ground speed: \(Int($0)) knots, \(Int($0 * 1.15078)) mph" } ?? "Ground speed")
            GaugeCell(instrument: .heading(p.heading), style: gaugeStyle,
                      value: p.heading.map { "\(Int($0))° \(Self.compass($0))" } ?? "—",
                      caption: "Heading")
                .help("Heading")
            GaugeCell(instrument: .verticalSpeed(vs), style: gaugeStyle,
                      value: vs.map { abs($0) < 100 ? "Level" : "\($0 > 0 ? "↑" : "↓") \(Int(abs($0)).formatted())" } ?? "—",
                      caption: vs.map { abs($0) < 100 ? "Vertical speed" : "ft/min" } ?? "Vertical speed")
                .help("Vertical speed, in thousands of feet a minute on the dial")
        }
        // Clickable everywhere, not just where something is drawn (the rings leave gaps).
        .contentShape(Rectangle())
        .contextMenu {
            Picker("Gauge Style", selection: $gaugeStyle) {
                ForEach(GaugeStyle.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }

    /// The aircraft type; click for photo, facts and specs.
    private var aircraftBox: some View {
        Button { showAircraft.toggle() } label: {
            stat("Aircraft", t.aircraftType?.name ?? t.typeCode ?? t.aircraft?.model ?? "—")
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "info.circle").font(.system(size: 9)).foregroundStyle(.tertiary).padding(5)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("About this type of aircraft")
        .popover(isPresented: $showAircraft, arrowEdge: .bottom) {
            AircraftPopover(part: .type, code: t.typeCode, type: t.aircraftType, aircraft: t.aircraft,
                            position: t.position, route: t.route)
        }
    }

    /// The registration; click for this plane and this flight.
    private func registrationBox(_ r: String) -> some View {
        Button { showPlane.toggle() } label: {
            stat("Registration", r)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "info.circle").font(.system(size: 9)).foregroundStyle(.tertiary).padding(5)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("About this plane and this flight")
        .popover(isPresented: $showPlane, arrowEdge: .bottom) {
            AircraftPopover(part: .plane, code: t.typeCode, type: t.aircraftType, aircraft: t.aircraft,
                            position: t.position, route: t.route)
        }
    }

    private func stat(_ title: String, _ value: String, sub: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            if let sub { Text(sub).font(.caption2).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private var notSeen: some View {
        message("antenna.radiowaves.left.and.right.slash",
                "No live signal for \(t.callsign ?? code) yet. Planes appear once their transponder is on, usually at the gate or while taxiing, and only near a receiver. This keeps checking every 15 seconds.")
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("About this data").font(.callout.weight(.semibold))
            Text("Position from adsb.lol, path flown from OpenSky Network, route from adsb.lol and adsbdb, aircraft from adsbdb and hexdb.io. It's free community data from volunteers' receivers, so planes over oceans or remote areas can go unseen for a while.")
            Text("Routes are what this flight number usually flies, checked against where the plane is.")
            Text("Right-click the gauges to change their style.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 260, alignment: .leading)
        .padding(12)
    }

    // MARK: Formatting

    static func ago(_ d: Date) -> String {
        let s = max(0, Int(Date().timeIntervalSince(d)))
        if s < 60 { return "\(s)s ago" }
        return "\(duration(TimeInterval(s))) ago"
    }

    static func duration(_ s: TimeInterval) -> String {
        let m = max(0, Int(s / 60))
        if m < 60 { return "\(m)m" }
        if m < 48 * 60 { return "\(m / 60)h \(m % 60)m" }
        return "\(m / 1440)d"
    }

    static func distance(_ km: Double) -> String {
        Measurement(value: km, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func compass(_ deg: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[Int((deg.truncatingRemainder(dividingBy: 360) + 382.5) / 45) % 8]
    }
}

// MARK: - Aircraft

/// A photo of the plane, who flies it, a fact about the type, its specs, and
/// how this flight and this airframe compare.
private struct AircraftPopover: View {
    enum Part { case type, plane }
    let part: Part
    let code: String?
    let type: AircraftType?
    let aircraft: LiveFlights.Aircraft?
    let position: LiveFlights.Position?
    let route: LiveFlights.Route?

    private var registration: String? { position?.registration ?? aircraft?.registration }

    /// Great-circle length of this flight's route.
    private var routeKm: Double? {
        guard let o = route?.origin, let d = route?.destination else { return nil }
        return LiveFlightTracker.km(o.coord, d.coord)
    }

    private var title: String {
        if let t = type { return "\(t.maker) \(t.name)" }
        let parts = [aircraft?.manufacturer, aircraft?.model].compactMap { $0 }
        return parts.isEmpty ? (code ?? "Aircraft") : parts.joined(separator: " ")
    }

    /// "Narrow-body twinjet · Delta Air Lines"
    private var subtitle: String {
        [type?.category, aircraft?.owner].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch part {
            case .type: typeInfo
            case .plane: planeInfo
            }
        }
        .padding(14)
        .frame(width: 328, alignment: .leading)
    }

    /// The type: what it is, facts and specs.
    @ViewBuilder
    private var typeInfo: some View {
        if let url = aircraft?.photo {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    VStack(alignment: .trailing, spacing: 2) {
                        image.resizable().scaledToFill()
                            .frame(width: 300, height: 170).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text("Photo: airport-data.com").font(.caption2).foregroundStyle(.tertiary)
                    }
                } else if phase.error == nil {
                    RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06))
                        .frame(width: 300, height: 170).overlay(ProgressView().controlSize(.small))
                }
            }
        }
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            if let c = type?.category { Text(c).font(.caption).foregroundStyle(.secondary) }
        }
        if let t = type {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(t.facts, id: \.self) { f in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "sparkle").font(.caption2).foregroundStyle(Color.accentColor)
                        Text(f).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            section("Specs", [
                ("First flight", "\(t.firstFlight)"),
                ("Seats", t.seats),
                ("Range", "\(Self.n(t.rangeKm)) km · \(Self.n(Int(Double(t.rangeKm) * 0.621371))) mi"),
                ("Cruise", t.cruise),
                ("Length", "\(Self.m(t.lengthM)) · \(Self.n(Int(t.lengthM * 3.28084))) ft"),
                ("Wingspan", "\(Self.m(t.wingspanM)) · \(Self.n(Int(t.wingspanM * 3.28084))) ft"),
                ("Max takeoff", "\(Self.n(Int(t.mtowT.rounded()))) t · \(Self.n(Int((t.mtowT * 2204.62 / 100).rounded()) * 100)) lb"),
                ("Engines", t.engines),
            ] + (t.ceilingFt.map { [("Ceiling", "\(Self.n($0)) ft")] } ?? []))
            Text("Typical figures for the type; seats and range vary by airline.")
                .font(.caption2).foregroundStyle(.tertiary)
        } else {
            Text("No specs on file for this type\(code.map { " (\($0))" } ?? "").")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// This airframe and this trip: photo, registration, operator, route and how it's flying.
    @ViewBuilder
    private var planeInfo: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(registration ?? "This plane").font(.headline).textSelection(.enabled)
            Text([aircraft?.owner, title].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
        if !airframe.isEmpty { section("This plane", airframe) }
        if !thisFlight.isEmpty { section("This flight", thisFlight) }
    }

    /// How this trip compares with what the type can do.
    private var thisFlight: [(String, String)] {
        var out: [(String, String)] = []
        if let km = routeKm, let o = route?.origin?.code, let d = route?.destination?.code {
            var v = "\(o) → \(d), \(Self.n(Int(km))) km · \(Self.n(Int(km * 0.621371))) mi"
            if let r = type?.rangeKm { v += " (\(Int((km / Double(r) * 100).rounded()))% of its range)" }
            out.append(("Route", v))
        }
        if let p = position, !p.onGround, let alt = p.altitude {
            var v = "\(Self.n(alt)) ft"
            if let c = type?.ceilingFt { v += " (\(Int((Double(alt) / Double(c) * 100).rounded()))% of its ceiling)" }
            out.append(("Altitude now", v))
            if let kt = p.groundSpeed {
                out.append(("Ground speed", "\(Int(kt)) kt · \(Self.n(Int(kt * 1.852))) km/h · \(Self.n(Int(kt * 1.15078))) mph"))
            }
        }
        return out
    }

    /// The individual airframe.
    private var airframe: [(String, String)] {
        var out: [(String, String)] = []
        if let r = registration { out.append(("Registration", r)) }
        if let o = aircraft?.owner { out.append(("Operator", o)) }
        if let c = aircraft?.ownerCountry { out.append(("Registered in", c)) }
        if let m = aircraft?.model { out.append(("Variant", [aircraft?.manufacturer, m].compactMap { $0 }.joined(separator: " "))) }
        if let code { out.append(("Type code", code)) }
        if let h = position?.hex { out.append(("Transponder", h.uppercased())) }
        if let sq = position?.squawk { out.append(("Squawk", sq)) }
        return out
    }

    private func section(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach(rows.indices, id: \.self) { i in row(rows[i].0, rows[i].1) }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)   // same column in every section
            Text(value).font(.caption).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    private static func n(_ v: Int) -> String { v.formatted() }
    private static func m(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2))) + " m" }
}

// MARK: - Entry

/// Type a flight number to follow it live. Matches a calendar flight with
/// that number around now, for its scheduled times.
struct TrackFlightField: View {
    var onTrack: (_ input: String, _ scheduled: CalendarFlight?) -> Void
    @EnvironmentObject private var u: UpcomingStore
    @State private var number = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.secondary)
            TextField("Track a flight live, e.g. UA 1", text: $number)
                .textFieldStyle(.plain)
                .onSubmit(track)
            if !number.isEmpty {
                Button("Track", action: track)
                    .controlSize(.small)
                    .disabled(LiveFlights.parse(number) == nil)
            }
        }
        .help("Where a flight is right now, from free ADS-B data. Works from shortly before departure until it lands.")
    }

    private func track() {
        guard let p = LiveFlights.parse(number) else { return }
        let match = u.flights.first { f in
            guard let a = f.airlineCode, let n = f.flightNumber else { return false }
            return a.uppercased() == p.airline && n == p.number
                && f.start.timeIntervalSinceNow < 36 * 3600 && f.end.timeIntervalSinceNow > -6 * 3600
        }
        onTrack("\(p.airline) \(p.number)", match)
        number = ""
    }
}

// MARK: - Map

/// The live map with + and − buttons.
private struct LiveFlightMap: View {
    let origin: LiveFlights.Airport?
    let destination: LiveFlights.Airport?
    let trail: [CLLocationCoordinate2D]
    let plane: LiveFlights.Position?
    @State private var zoom = MapZoom()

    var body: some View {
        LiveFlightMapView(origin: origin, destination: destination, trail: trail, plane: plane, zoom: zoom)
            .overlay(alignment: .topTrailing) { MapZoomButtons(zoom: zoom) }
    }
}

/// The path flown (solid), the rest of the way (dotted), the airports and the plane.
private struct LiveFlightMapView: NSViewRepresentable {
    let origin: LiveFlights.Airport?
    let destination: LiveFlights.Airport?
    let trail: [CLLocationCoordinate2D]
    let plane: LiveFlights.Position?
    let zoom: MapZoom

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MKMapView {
        let map = ZoomableMapView()
        map.wantsLayer = true
        map.layer?.cornerRadius = 12
        map.layer?.cornerCurve = .continuous
        map.layer?.masksToBounds = true
        zoom.map = map
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsZoomControls = false
        update(map, context.coordinator)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) { update(map, context.coordinator) }

    private func update(_ map: MKMapView, _ c: Coordinator) {
        let key = "\(origin?.code ?? "")|\(destination?.code ?? "")|\(trail.count)|\(plane?.time.timeIntervalSince1970 ?? 0)"
        guard key != c.shown else { return }
        c.shown = key

        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)

        var rect = MKMapRect.null
        func include(_ p: CLLocationCoordinate2D) {
            let m = MKMapPoint(p)
            rect = rect.union(MKMapRect(x: m.x, y: m.y, width: 0, height: 0))
        }

        // Flown so far: the track, ending at the plane.
        var flown = trail
        if let p = plane, !p.onGround { flown.append(p.coord) }
        if flown.count >= 2 {
            let line = MKPolyline(coordinates: flown, count: flown.count)
            line.title = Coordinator.flownTitle
            map.addOverlay(line, level: .aboveRoads)
            rect = rect.union(line.boundingMapRect)
        }

        // Still to fly: from the plane (or the origin) to the destination.
        let start = plane.map(\.coord) ?? origin?.coord
        if let s = start, let d = destination, !(plane?.onGround == true && LiveFlightTracker.km(s, d.coord) < 10) {
            let arc = MKGeodesicPolyline(coordinates: [s, d.coord], count: 2)
            map.addOverlay(arc, level: .aboveRoads)
            rect = rect.union(arc.boundingMapRect)
        }

        for a in [origin, destination].compactMap({ $0 }) {
            map.addAnnotation(LiveAirport(coordinate: a.coord, title: a.code))
            include(a.coord)
        }
        if let p = plane {
            map.addAnnotation(LivePlane(coordinate: p.coord, heading: p.heading ?? 0))
            include(p.coord)
        }

        // Fit once there's something to show, and again when the plane first appears;
        // after that, leave the zoom to the user.
        let stage = plane == nil ? 1 : 2
        if !rect.isNull, stage > c.fitted {
            c.fitted = stage
            let pad = max(rect.width, rect.height) * 0.15 + 100_000
            map.setVisibleMapRect(rect.insetBy(dx: -pad, dy: -pad), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        static let flownTitle = "flown"
        var shown = ""
        var fitted = 0

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let r = MKPolylineRenderer(overlay: overlay)
            r.strokeColor = TripsMapView.Coordinator.color
            r.lineCap = .round
            r.lineJoin = .round
            if overlay.title == Self.flownTitle {
                r.lineWidth = 3
            } else {
                r.lineWidth = 2.5
                r.lineDashPattern = [1, 6]
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let v = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
            if let p = annotation as? LivePlane {
                v.image = Self.plane(heading: p.heading)
                v.displayPriority = .required
                v.layer?.zPosition = 10
            } else {
                v.image = TripsMapView.Coordinator.dot
                v.canShowCallout = true
                v.displayPriority = .required
            }
            return v
        }

        static func plane(heading: Double) -> NSImage { PlaneArt.plane(heading: heading) }
    }
}

/// Plane markers for the live maps.
enum PlaneArt {
        /// An accent-coloured plane with a white outline, nose along `heading`.
        static func plane(heading: Double) -> NSImage {
            let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .bold)
            let base = NSImage(systemSymbolName: "airplane", accessibilityDescription: "Plane")!.withSymbolConfiguration(config)!
            func tinted(_ color: NSColor) -> NSImage {
                NSImage(size: base.size, flipped: false) { r in
                    base.draw(in: r); color.set(); r.fill(using: .sourceAtop); return true
                }
            }
            let white = tinted(.white), fill = tinted(TripsMapView.Coordinator.color)
            return NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                let ctx = NSGraphicsContext.current!.cgContext
                ctx.translateBy(x: rect.midX, y: rect.midY)
                // The symbol points east; compass headings run clockwise from north.
                ctx.rotate(by: CGFloat((90 - heading) * .pi / 180))
                let s = base.size
                let r = NSRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height)
                for (dx, dy) in [(-1.2, 0.0), (1.2, 0), (0, -1.2), (0, 1.2), (-0.9, -0.9), (0.9, 0.9), (-0.9, 0.9), (0.9, -0.9)] {
                    white.draw(in: r.offsetBy(dx: dx, dy: dy))
                }
                fill.draw(in: r)
                return true
            }
        }

        /// The plane with its flight number underneath, for maps of several flights.
        static func labelled(heading: Double, text: String) -> NSImage {
            let plane = plane(heading: heading)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let label = NSAttributedString(string: text, attributes: attrs)
            let ts = label.size()
            let w = max(32, ts.width + 10), h = 32 + ts.height + 4
            return NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
                plane.draw(in: NSRect(x: (w - 32) / 2, y: 0, width: 32, height: 32))
                let pill = NSRect(x: (w - ts.width - 8) / 2, y: 30, width: ts.width + 8, height: ts.height + 2)
                TripsMapView.Coordinator.color.withAlphaComponent(0.9).setFill()
                NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
                label.draw(at: NSPoint(x: pill.minX + 4, y: pill.minY + 1))
                return true
            }
        }
}

private final class LiveAirport: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    init(coordinate: CLLocationCoordinate2D, title: String) {
        self.coordinate = coordinate
        self.title = title
    }
}

private final class LivePlane: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let heading: Double
    init(coordinate: CLLocationCoordinate2D, heading: Double) {
        self.coordinate = coordinate
        self.heading = heading
    }
}
