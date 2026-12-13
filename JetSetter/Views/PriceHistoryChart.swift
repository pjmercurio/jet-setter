import Charts
import SwiftUI

/// A watched trip's price over time, small enough to sit inline in its row: a
/// step line (prices hold until the next check) and the lowest price as a
/// dashed rule. Hovering reports the nearest check through `selected`.
struct PriceHistoryChart: View {
    let alert: PriceAlert
    @Binding var selected: PriceAlert.Point?
    @State private var hovered: Date?

    private var points: [PriceAlert.Point] { alert.history }

    var body: some View {
        let prices = points.map(\.price)
        let lo = prices.min() ?? 0, hi = prices.max() ?? 1
        let pad = max((hi - lo) * 0.15, max(hi * 0.01, 1))
        let low = alert.lowestPrice ?? lo
        let shown = selected ?? points.last

        Chart {
            ForEach(points, id: \.date) { p in
                AreaMark(x: .value("When", p.date), yStart: .value("Base", lo - pad), yEnd: .value("Price", p.price))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(.linearGradient(colors: [Color.accentColor.opacity(0.2), Color.accentColor.opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("When", p.date), y: .value("Price", p.price))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            RuleMark(y: .value("Lowest", low))
                .foregroundStyle(.green.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            if let s = selected {
                RuleMark(x: .value("When", s.date))
                    .foregroundStyle(Color.secondary.opacity(0.35))
            }
            if let s = shown {
                PointMark(x: .value("When", s.date), y: .value("Price", s.price))
                    .foregroundStyle(Color.accentColor)
                    .symbolSize(selected == nil ? 14 : 28)
            }
        }
        // The line keeps to the bottom half, leaving room for the price over it.
        .chartYScale(domain: (lo - pad)...(hi + (hi - lo) + pad * 3))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXSelection(value: $hovered)
        .onChange(of: hovered) { _, h in
            selected = h.flatMap { h in
                points.min { abs($0.date.timeIntervalSince(h)) < abs($1.date.timeIntervalSince(h)) }
            }
        }
        .help("Price history · dashed line is the lowest")
    }
}
