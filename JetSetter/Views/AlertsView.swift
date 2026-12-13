import Charts
import SwiftUI

/// Watched trips: current price, change since watching started, a small
/// price history, and when it was last checked.
struct AlertsView: View {
    var open: () -> Void
    @EnvironmentObject private var store: AlertStore
    @EnvironmentObject private var search: SearchStore
    /// The hovered check on each trip's chart.
    @State private var hovered: [UUID: PriceAlert.Point] = [:]

    var body: some View {
        VStack(spacing: 0) {
            if store.alerts.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "eye").font(.system(size: 32)).foregroundStyle(.tertiary)
                    Text("Not watching any trips yet").font(.headline)
                    Text("Search for a trip, then tap the eye to watch its price. Flights checks its price (daily on Google Flights, using one SerpApi search a day per trip, or every 3 hours with Duffel or Travelpayouts) and notifies you when it drops.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(store.alerts.count) watched trip\(store.alerts.count == 1 ? "" : "s") · \(AlertStore.intervalText)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { store.checkAll() }.controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                FitScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.alerts) { a in row(a) }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
        }
    }

    private func row(_ a: PriceAlert) -> some View {
        let q = a.query
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(q.from.cityName ?? q.from.name) \(q.isReturn ? "⇄" : "→") \(q.to.cityName ?? q.to.name)")
                        .font(.callout.weight(.semibold)).lineLimit(1)
                    Text("\(q.from.code)–\(q.to.code) · \(q.datesText) · \(q.adults) adult\(q.adults == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                if a.history.count > 1 {
                    // The price sits over the chart's empty top half.
                    PriceHistoryChart(alert: a, selected: Binding(get: { hovered[a.id] }, set: { hovered[a.id] = $0 }))
                        .frame(minWidth: 120, maxWidth: 170)
                        .frame(height: 40)
                        .overlay(alignment: .topTrailing) { priceLabel(a).allowsHitTesting(false) }
                } else {
                    priceLabel(a)
                }
            }
            if let err = a.lastError, !store.checking.contains(a.id) {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let low = a.lowestPrice {
                    Text("Lowest \(Fmt.price(low, a.currency))").font(.caption2).foregroundStyle(.secondary)
                }
                if let t = a.lastAttempt ?? a.lastChecked {
                    Text("· checked \(t.formatted(.relative(presentation: .named)))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Search") {
                    search.from = q.from
                    search.to = q.to
                    search.depart = q.depart
                    search.isReturn = q.isReturn
                    if let r = q.returning { search.returning = r }
                    search.adults = q.adults
                    search.cabin = q.cabin
                    search.search()
                    open()
                }
                .buttonStyle(.link).font(.caption)
                Button("Check") { store.check(a.id) }.buttonStyle(.link).font(.caption)
                Button(role: .destructive) { store.remove(a.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).font(.caption)
                    .help("Stop watching")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
    }

    /// The latest price with its change, or the hovered check's price with its date.
    @ViewBuilder private func priceLabel(_ a: PriceAlert) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let h = hovered[a.id] {
                Text(h.date.formatted(.dateTime.month(.abbreviated).day().hour()))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else if let c = a.change, abs(c) >= 0.005, !store.checking.contains(a.id) {
                Label("\(Int((abs(c) * 100).rounded()))%", systemImage: c < 0 ? "arrow.down" : "arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(c < 0 ? .green : .red)
            }
            if store.checking.contains(a.id) {
                ProgressView().controlSize(.small)
            } else if let p = hovered[a.id]?.price ?? a.lastPrice {
                Text(Fmt.price(p, a.currency))
                    .font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
    }
}
