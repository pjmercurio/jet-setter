import CoreLocation
import SwiftUI

/// One calendar flight: the route drawn on a map as a great-circle arc (with
/// the plane along it while you're flying), then times in each airport's
/// local time, duration, distance and the event's details.
struct FlightDetailView: View {
    let f: CalendarFlight
    var back: () -> Void
    /// Opens live tracking for this flight number.
    var track: (() -> Void)?

    private var origin: (lat: Double, lon: Double, tz: TimeZone?)? { f.from.flatMap(Places.location) }
    private var dest: (lat: Double, lon: Double, tz: TimeZone?)? { f.to.flatMap(Places.location) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: back) {
                    Label("My Upcoming", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
                if let track, trackable {
                    Button(action: track) {
                        Label("Track live", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .controlSize(.small)
                    .help("Where this plane is right now, from free ADS-B data")
                } else {
                    Text(f.start.formatted(Date.FormatStyle(timeZone: f.departZone).weekday(.wide).month(.wide).day()))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)

            FitScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    map
                    header
                    times
                    stats
                    details
                    links
                }
                .padding(.horizontal, 12).padding(.bottom, 14)
            }
        }
    }

    // MARK: Map

    @ViewBuilder
    private var map: some View {
        if let o = origin, let d = dest {
            RouteMapView(from: CLLocationCoordinate2D(latitude: o.lat, longitude: o.lon),
                         to: CLLocationCoordinate2D(latitude: d.lat, longitude: d.lon),
                         fromCode: f.from ?? "", toCode: f.to ?? "", progress: progress)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            HStack {
                Image(systemName: "map").foregroundStyle(.tertiary)
                Text("No map: couldn't find both airports in this event.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
        }
    }

    /// From a day before departure until a few hours after landing.
    private var trackable: Bool {
        f.start.timeIntervalSinceNow < 24 * 3600 && f.end.timeIntervalSinceNow > -3 * 3600
    }

    /// Share of the flight done while it's in the air, else nil.
    private var progress: Double? {
        let now = Date()
        guard now >= f.start, now < f.end else { return nil }
        return now.timeIntervalSince(f.start) / f.end.timeIntervalSince(f.start)
    }

    // MARK: Info

    private var header: some View {
        HStack(spacing: 12) {
            if let a = f.airlineCode { AirlineLogo(code: a, size: 44, crop: 0.2, inset: 4) }
            VStack(alignment: .leading, spacing: 2) {
                Text(f.routeText).font(.title3.weight(.semibold))
                Text([f.flightCode, f.airlineName].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(status).font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                .foregroundStyle(Color.accentColor)
        }
    }

    private var status: String {
        let now = Date()
        if now >= f.end { return "Landed" }
        if now >= f.start { return "In the air" }
        let mins = Int(f.start.timeIntervalSince(now) / 60)
        if mins < 60 { return "In \(mins) min" }
        if mins < 48 * 60 { return "In \(mins / 60)h \(mins % 60)m" }
        return "In \(mins / 1440) days"
    }

    private var times: some View {
        HStack(alignment: .top, spacing: 10) {
            endpoint("Departs", f.start, code: f.from, tz: f.departZone)
            Image(systemName: "airplane").foregroundStyle(.tertiary).padding(.top, 22)
            endpoint("Arrives", f.end, code: f.to, tz: f.arriveZone)
        }
    }

    private func endpoint(_ label: String, _ date: Date, code: String?, tz: TimeZone?) -> some View {
        let zone = tz ?? f.timeZone ?? .current
        return VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)))
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(zone.abbreviation(for: date) ?? "").font(.caption).foregroundStyle(.secondary)
            }
            Text(date.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).month(.abbreviated).day()))
                .font(.caption).foregroundStyle(.secondary)
            if let code {
                Text("\(code) · \(Places.airportName(code) ?? Places.cityFor(code) ?? "")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if zone.identifier != TimeZone.current.identifier {
                Text("\(date.formatted(date: .omitted, time: .shortened)) your time")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stats: some View {
        HStack(spacing: 8) {
            stat("Duration", Self.duration(f.end.timeIntervalSince(f.start)))
            if let o = origin, let d = dest {
                let km = CLLocation(latitude: o.lat, longitude: o.lon)
                    .distance(from: CLLocation(latitude: d.lat, longitude: d.lon)) / 1000
                stat("Distance", Measurement(value: km, unit: UnitLength.kilometers)
                    .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0)))))
                if let ot = o.tz, let dt = d.tz {
                    let diff = (dt.secondsFromGMT(for: f.end) - ot.secondsFromGMT(for: f.start)) / 3600
                    stat("Time change", diff == 0 ? "None" : "\(diff > 0 ? "+" : "")\(diff)h")
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Calendar", f.calendarName, color: f.calendarColor)
            row("Event", f.title)
            if let l = f.location { row("Location", l) }
            if let n = f.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notes").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(String(n.prefix(600))).font(.caption).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
    }

    private func row(_ title: String, _ value: String, color: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
            if let color { Circle().fill(color).frame(width: 7, height: 7) }
            Text(value).font(.caption).textSelection(.enabled)
        }
    }

    private var links: some View { FlightLinks(f: f) }

    // MARK: Geometry

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180
        let y = sin((b.longitude - a.longitude) * r) * cos(b.latitude * r)
        let x = cos(a.latitude * r) * sin(b.latitude * r) - sin(a.latitude * r) * cos(b.latitude * r) * cos((b.longitude - a.longitude) * r)
        return atan2(y, x) / r
    }
}
