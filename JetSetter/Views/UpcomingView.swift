import SwiftUI

/// Flights found in the user's calendars, soonest first.
struct UpcomingView: View {
    @EnvironmentObject private var u: UpcomingStore
    @State private var selected: CalendarFlight?
    @EnvironmentObject private var tracking: TrackingStore
    @AppStorage("selectedTab") private var tab = Tab.upcoming

    var body: some View {
        if let f = selected, u.access == .granted {
            FlightDetailView(f: f, back: { selected = nil },
                             track: f.flightCode.map { code in { tracking.track(code, scheduled: f); tab = .tracking } })
        } else {
            content
        }
    }

    private var content: some View {
        Group {
            switch u.access {
            case .unknown:
                prompt(symbol: "calendar.badge.plus",
                       title: "Find your flights",
                       text: "Jet Setter can look through your calendars for flights you've booked and list them here. Your calendar stays on your Mac.") {
                    Button("Allow Calendar Access") { u.requestAccess() }.buttonStyle(.borderedProminent)
                }
            case .denied:
                prompt(symbol: "calendar.badge.exclamationmark",
                       title: "Calendar access is off",
                       text: "Turn on Jet Setter under Privacy & Security ▸ Calendars to see your upcoming flights.") {
                    Button("Open Privacy Settings") { u.openPrivacySettings() }
                }
            case .granted:
                list
            }
        }
        .onAppear { if u.access == .granted { u.load() } }
    }

    @ViewBuilder
    private var list: some View {
        if u.loading && u.flights.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if u.flights.isEmpty {
            prompt(symbol: "airplane.circle", title: "No upcoming flights",
                   text: "No flights found in your calendars for the next year. Flights booked by email (\"Flight to Denver (UA 1234)\") or events with a flight number and airports show up here.") {
                Button("Refresh") { u.load() }
            }
        } else {
            FitScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(groups, id: \.0) { month, items in
                        Text(month).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, 6)
                        ForEach(items) { f in
                            Button { selected = f } label: { FlightRow(f: f) }
                                .buttonStyle(.plain)
                                .help("Show flight details and route map")
                        }
                    }
                    let legs = TripsMapView.legs(groups.flatMap(\.1))
                    if !legs.isEmpty {
                        TripsMap(legs: legs)
                            .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            // A little wider than the rows: 8 from the window's sides, not 12.
                            .padding(.horizontal, -4)
                            .padding(.top, 8)
                    }
                }
                .padding(12)
            }
        }
    }

    /// Upcoming flights grouped by month.
    private var groups: [(String, [CalendarFlight])] {
        let rest = u.flights.filter { $0.end > Date() }
        var out: [(String, [CalendarFlight])] = []
        for f in rest {
            let m = f.start.formatted(.dateTime.month(.wide).year())
            if out.last?.0 == m { out[out.count - 1].1.append(f) } else { out.append((m, [f])) }
        }
        return out
    }

    private func prompt<B: View>(symbol: String, title: String, text: String, @ViewBuilder button: () -> B) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            button()
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FlightRow: View {
    let f: CalendarFlight
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(spacing: 0) {
                Text(f.start.formatted(Date.FormatStyle(timeZone: f.departZone).month(.abbreviated)).uppercased())
                    .font(.caption2.weight(.semibold)).foregroundStyle(.red)
                Text(f.start.formatted(Date.FormatStyle(timeZone: f.departZone).day())).font(.system(size: 20, weight: .semibold, design: .rounded))
                Text(f.start.formatted(Date.FormatStyle(timeZone: f.departZone).weekday(.abbreviated))).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 38)
            RoundedRectangle(cornerRadius: 1.5).fill(f.calendarColor).frame(width: 3)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(f.routeText).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(countdown)
                        .font(.caption2.weight(.medium)).foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .fixedSize()
                }
                Text([f.localTimesText,
                      f.flightCode, f.airlineName].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                FlightLinks(f: f)
            }
            Spacer(minLength: 0)
            if let a = f.airlineCode { AirlineLogo(code: a, size: 44, crop: 0.2, inset: 4) }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(hovering ? 0.08 : 0.045)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var countdown: String {
        if f.start <= Date() { return "In the air" }
        let mins = Int(f.start.timeIntervalSinceNow / 60)
        if mins < 60 { return "\(mins) min" }
        if mins < 48 * 60 { return "\(mins / 60)h \(mins % 60)m" }
        return "\(mins / 1440) days"
    }
}

/// Small text links under a flight.
struct FlightLinks: View {
    let f: CalendarFlight

    var body: some View {
        HStack(spacing: 12) {
            if let u = f.statusURL { TextLink("Flight status", url: u, systemImage: "dot.radiowaves.left.and.right", leadingIcon: true, color: .blue) }
            if let u = f.calendarURL { TextLink("Show in Calendar", url: u, systemImage: "calendar", leadingIcon: true, color: .blue) }
        }
        .font(.caption)
    }
}
