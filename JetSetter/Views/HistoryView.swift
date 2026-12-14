import SwiftUI

/// Trip history at a glance in the popover; the full picture is in Flight Atlas.
struct HistoryView: View {
    @EnvironmentObject private var history: TripHistory
    @EnvironmentObject private var upcoming: UpcomingStore
    @State private var zoom = MapZoom()

    private var stats: TripStats { TripStats(flights: history.flights) }

    var body: some View {
        FitScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AtlasMapView(flights: history.flights, globe: false, highlighted: nil, zoom: zoom,
                             select: { _ in open() }, focusBusiest: true,
                             padding: NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24))
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .topTrailing) { MapZoomButtons(zoom: zoom) }

                HStack(spacing: 8) {
                    tile("\(stats.count)", "flights")
                    tile(AtlasView.distance(stats.totalKm), "flown")
                    tile("\(stats.airports.count)", "airports")
                    tile("\(stats.countries.count)", stats.countries.count == 1 ? "country" : "countries")
                }

                HStack(spacing: 8) {
                    Button(action: open) {
                        Label("Open Flight Atlas", systemImage: "globe.americas.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { AtlasWindow.show(history: history, upcoming: upcoming, add: true) } label: {
                        Label("Add Flight", systemImage: "plus")
                    }
                    .help("Add one flight to Flight Atlas")
                }
                .controlSize(.large)

                VStack(alignment: .leading, spacing: 0) {
                    Text("RECENT FLIGHTS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.5)
                        .padding(.bottom, 4)
                    ForEach(history.flights.prefix(6)) { f in
                        row(f)
                        if f.id != history.flights.prefix(6).last?.id { Divider() }
                    }
                }
            }
            .padding(12)
        }
    }

    private func open() { AtlasWindow.show(history: history, upcoming: upcoming) }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ f: PastFlight) -> some View {
        HStack(spacing: 8) {
            if let a = f.airline { AirlineLogo(code: a, size: 26, crop: 0.2, inset: 2) }
            else { Image(systemName: "airplane").foregroundStyle(.secondary).frame(width: 26) }
            VStack(alignment: .leading, spacing: 1) {
                Text("\(f.from) → \(f.to)").font(.callout.weight(.medium))
                Text([f.flightCode, Places.cityFor(f.to)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(f.date.formatted(.dateTime.month(.abbreviated).day().year()))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 6)
    }
}
