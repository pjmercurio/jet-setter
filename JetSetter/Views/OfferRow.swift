import SwiftUI

/// One result: airline, each leg's times, duration and stops, and the price.
struct OfferRow: View {
    let offer: Offer
    var badge: String?
    @State private var expanded = false
    @State private var hovering = false

    /// The airline flying a leg (its first flight), or the trip's airline.
    private func carrier(_ leg: Leg) -> String {
        let c = leg.segments.first?.carrierCode ?? ""
        return c.isEmpty ? offer.airlineCode : c
    }

    /// The airline's name, or "Multiple airlines" when each way is different.
    private var airlineText: String {
        if let back = offer.inbound, carrier(back) != carrier(offer.outbound) { return "Multiple airlines" }
        let code = carrier(offer.outbound)
        if code == offer.airlineCode, !offer.airline.isEmpty { return offer.airline }
        return offer.outbound.segments.first?.carrier ?? Places.airlineName(code) ?? code
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                // Each direction with its own airline's logo.
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        AirlineLogo(code: carrier(offer.outbound))
                        LegLine(leg: offer.outbound)
                    }
                    if let back = offer.inbound {
                        HStack(spacing: 10) {
                            AirlineLogo(code: carrier(back))
                            LegLine(leg: back)
                        }
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    if let badge {
                        Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
                    Text(Fmt.price(offer.price, offer.currency))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(offer.source == .google ? (offer.roundTrip ? "round trip" : "total")
                         : offer.source == .live ? "total" : "per person")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text(airlineText)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if offer.source == .cached {
                    Text("· \([offer.outbound.departs.shortDate, offer.inbound?.departs.shortDate].compactMap { $0 }.joined(separator: " – "))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !offer.outbound.segments.isEmpty {
                    Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                        Text(expanded ? "Hide flights" : "Flights").foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain).font(.caption)
                }
                if let link = offer.link {
                    TextLink(offer.source == .google ? "View on Google" : offer.source == .live ? "Find & book" : "View deal",
                             url: link, systemImage: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .help(offer.source == .google ? "Opens this search on Google Flights to pick a return and book"
                              : offer.source == .live ? "Opens this route and dates on Aviasales to compare and book"
                              : "Opens this fare on Aviasales")
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    SegmentList(title: "Outbound", leg: offer.outbound)
                    if let back = offer.inbound { SegmentList(title: "Return", leg: back) }
                }
                .padding(.leading, 38)
            }
        }
        .padding(12)
        // Never taller than its content, whatever width the list offers first.
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(hovering ? 0.07 : 0.045)))
        .onHover { hovering = $0 }
    }
}

struct LegLine: View {
    let leg: Leg

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(leg.departs.time).font(.callout.weight(.semibold)).monospacedDigit()
                Text(leg.from).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .fixedSize()
            .frame(width: 62, alignment: .leading)
            VStack(spacing: 2) {
                Text(leg.minutes > 0 ? Fmt.duration(leg.minutes) : "—").font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                ZStack {
                    Capsule().fill(Color.secondary.opacity(0.35)).frame(height: 1.5)
                    HStack(spacing: 10) {
                        ForEach(0..<min(leg.stops, 3), id: \.self) { _ in
                            Circle().fill(Color.red.opacity(0.85)).frame(width: 5, height: 5)
                        }
                    }
                }
                .frame(width: 74)
                Text(Fmt.stops(leg.stops, via: leg.via))
                    .font(.caption2).foregroundStyle(leg.stops == 0 ? Color.green : Color.red.opacity(0.85))
                    .lineLimit(1).fixedSize()
            }
            .frame(width: 80)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 1) {
                    Text(leg.arrives?.time ?? leg.departs.shortDate)
                        .font(leg.arrives == nil ? .caption : .callout.weight(.semibold)).monospacedDigit()
                    if leg.dayOffset > 0 {
                        Text("+\(leg.dayOffset)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.red)
                    }
                }
                Text(leg.to).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .fixedSize()
        }
    }
}

private struct SegmentList: View {
    let title: String
    let leg: Leg

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(title) · \(leg.departs.shortDate)").font(.caption.weight(.semibold))
            ForEach(Array(leg.segments.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(s.departs.time) \(s.from) → \(s.arrives.time) \(s.to)").font(.caption).monospacedDigit()
                    Text([s.flightNumber, s.carrier, s.operatedBy.map { "operated by \($0)" }]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AirlineLogo: View {
    let code: String
    var size: CGFloat = 28
    /// Fraction cut off the top and the bottom each (the logos are square
    /// with empty space above and below), making the tile wider than tall.
    var crop: CGFloat = 0
    /// Space between the logo and the tile's left and right edges.
    var inset: CGFloat = 0

    var body: some View {
        let height = size * (1 - 2 * crop)
        let width = size - 2 * inset
        AsyncImage(url: Places.logoURL(code, px: Int(size * 2))) { phase in
            if let img = phase.image {
                // The logo keeps its full width; the crop trims its top and bottom.
                img.resizable().scaledToFill().frame(width: width, height: width).frame(width: width, height: height).clipped()
            } else {
                Text(code).font(.system(size: size * 0.32, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: height)
        .background(RoundedRectangle(cornerRadius: min(size, height) * 0.22).fill(Color.white.opacity(0.9)))
        .clipShape(RoundedRectangle(cornerRadius: min(size, height) * 0.22))
    }
}
