import SwiftUI

// Flight instruments for the live view, in several looks. Each gauge is a
// square dial; its reading sits below it in a GaugeCell.
// Angles are "clock" degrees: 0 at the top, increasing clockwise.

enum GaugeStyle: String, CaseIterable, Identifiable {
    case classic, vintage, glassmorphism, minimal, drums
    var id: String { rawValue }
    var name: String {
        switch self {
        case .classic: return "Classic"
        case .vintage: return "Vintage"
        case .glassmorphism: return "Glassmorphism"
        case .minimal: return "Minimal"
        case .drums: return "Rolling Drums"
        }
    }
    /// Shows the number itself, so the cell doesn't repeat it below.
    var showsNumber: Bool { self == .drums }
}

enum Instrument {
    /// Feet.
    case altimeter(Double?)
    /// Knots.
    case airspeed(Double?)
    /// Degrees from north.
    case heading(Double?)
    /// Feet per minute, + climbing.
    case verticalSpeed(Double?)
}

/// A dial with its reading and name below it.
struct GaugeCell: View {
    let instrument: Instrument
    let style: GaugeStyle
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 3) {
            InstrumentDial(instrument: instrument, style: style)
                .contentShape(Rectangle())
            // The drums already show the number.
            if !style.showsNumber {
                Text(value).font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            // The drums spell out what they measure.
            if style != .drums {
                Text(caption).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// One instrument drawn in the given style.
struct InstrumentDial: View {
    let instrument: Instrument
    let style: GaugeStyle

    var body: some View {
        switch style {
        case .classic: SteamDial(instrument: instrument, palette: .classic)
        case .vintage: SteamDial(instrument: instrument, palette: .vintage)
        case .glassmorphism: GlassmorphicDial(instrument: instrument)
        case .minimal: RingDial(instrument: instrument, tint: .accentColor, track: .primary.opacity(0.1), ink: .secondary)
        case .drums: DrumDial(instrument: instrument)
        }
    }
}

// MARK: - Classic and vintage: round "steam gauges"

struct DialPalette {
    var face: Color
    var bezel: [Color]
    var ink: Color
    var hand: Color
    /// The heading pointer, plane and N.
    var pointer: Color
    var arc: Color
    var design: Font.Design

    static let classic = DialPalette(face: Color(white: 0.05), bezel: [Color(white: 0.32), Color(white: 0.12)],
                                     ink: .white, hand: .white, pointer: .orange, arc: .accentColor, design: .rounded)
    static let vintage = DialPalette(face: Color(red: 0.95, green: 0.92, blue: 0.83),
                                     bezel: [Color(red: 0.88, green: 0.74, blue: 0.45), Color(red: 0.48, green: 0.34, blue: 0.14)],
                                     ink: Color(red: 0.16, green: 0.12, blue: 0.09), hand: Color(red: 0.1, green: 0.08, blue: 0.06),
                                     pointer: Color(red: 0.72, green: 0.13, blue: 0.1), arc: Color(red: 0.72, green: 0.13, blue: 0.1),
                                     design: .serif)
}

private struct SteamDial: View {
    let instrument: Instrument
    let palette: DialPalette

    var body: some View {
        RoundFace(palette: palette) { ctx, c, r in
            let d = Draw(ctx: ctx, c: c, r: r, p: palette)
            switch instrument {
            case .altimeter(let ft): d.altimeter(ft)
            case .airspeed(let kt): d.airspeed(kt)
            case .heading(let h): d.heading(h)
            case .verticalSpeed(let v): d.verticalSpeed(v)
            }
        }
    }
}

/// Drawing for the round dials, in a palette.
private struct Draw {
    let ctx: GraphicsContext
    let c: CGPoint
    let r: CGFloat
    let p: DialPalette

    func point(_ radius: CGFloat, _ clock: Double) -> CGPoint {
        let a = (clock - 90) * .pi / 180
        return CGPoint(x: c.x + CGFloat(Foundation.cos(a)) * radius, y: c.y + CGFloat(Foundation.sin(a)) * radius)
    }

    func tick(_ clock: Double, major: Bool) {
        var path = Path()
        path.move(to: point(r * 0.94, clock))
        path.addLine(to: point(r * (major ? 0.78 : 0.86), clock))
        ctx.stroke(path, with: .color(p.ink.opacity(major ? 1 : 0.6)), lineWidth: major ? 1.8 : 1)
    }

    func text(_ s: String, _ at: CGPoint, size: CGFloat, color: Color? = nil, weight: Font.Weight = .semibold) {
        ctx.draw(Text(s).font(.system(size: size, weight: weight, design: p.design)).foregroundColor(color ?? p.ink), at: at)
    }

    func title(_ s: String) {
        text(s, CGPoint(x: c.x, y: c.y - r * 0.32), size: r * 0.14, color: p.ink.opacity(0.55))
    }

    /// A tapered hand pointing at `clock`; sizes are fractions of the radius.
    func hand(_ clock: Double, length: CGFloat, width: CGFloat, tail: CGFloat) {
        var h = ctx
        h.translateBy(x: c.x, y: c.y)
        h.rotate(by: .degrees(clock))
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -r * length))
        path.addLine(to: CGPoint(x: r * width / 2, y: -r * length * 0.82))
        path.addLine(to: CGPoint(x: r * width / 2, y: r * tail))
        path.addLine(to: CGPoint(x: -r * width / 2, y: r * tail))
        path.addLine(to: CGPoint(x: -r * width / 2, y: -r * length * 0.82))
        path.closeSubpath()
        h.addFilter(.shadow(color: .black.opacity(0.5), radius: 1.5))
        h.fill(path, with: .color(p.hand))
    }

    func hub() {
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.08, y: c.y - r * 0.08, width: r * 0.16, height: r * 0.16)),
                 with: .color(p.hand))
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.03, y: c.y - r * 0.03, width: r * 0.06, height: r * 0.06)),
                 with: .color(Color(white: 0.4)))
    }

    func arc(from: Double, to: Double, color: Color) {
        guard to > from else { return }
        let path = Path {
            $0.addArc(center: c, radius: r * 0.8, startAngle: .degrees(from - 90), endAngle: .degrees(to - 90), clockwise: false)
        }
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    /// Clock style: long hand hundreds, short hand thousands, thin pointer with
    /// a triangle tip ten thousands.
    func altimeter(_ feet: Double?) {
        for i in 0..<50 { tick(Double(i) * 7.2, major: i % 5 == 0) }
        for n in 0..<10 { text("\(n)", point(r * 0.62, Double(n) * 36), size: r * 0.21) }
        title("ALT")
        guard let ft = feet.map({ max(0, $0) }) else { return }
        let tenK = ft / 100_000 * 360
        hand(tenK, length: 0.9, width: 0.025, tail: 0)
        var tri = Path()
        tri.move(to: point(r * 0.97, tenK))
        tri.addLine(to: point(r * 0.8, tenK - 5))
        tri.addLine(to: point(r * 0.8, tenK + 5))
        tri.closeSubpath()
        ctx.fill(tri, with: .color(p.hand))
        hand(ft.truncatingRemainder(dividingBy: 10_000) / 10_000 * 360, length: 0.5, width: 0.11, tail: 0.1)
        hand(ft.truncatingRemainder(dividingBy: 1_000) / 1_000 * 360, length: 0.84, width: 0.07, tail: 0.15)
        hub()
    }

    /// 0–600 kt over 270°, open at the bottom.
    func airspeed(_ kt: Double?) {
        func clock(_ v: Double) -> Double { 225 + 270 * min(max(v, 0), 600) / 600 }
        arc(from: clock(0), to: clock(600), color: p.ink.opacity(0.12))
        if let kt { arc(from: clock(0), to: clock(kt), color: p.arc.opacity(0.85)) }
        for v in stride(from: 0.0, through: 600, by: 50) { tick(clock(v), major: v.truncatingRemainder(dividingBy: 100) == 0) }
        for v in [100.0, 200, 300, 400, 500] { text("\(Int(v / 100))", point(r * 0.6, clock(v)), size: r * 0.2) }
        text("KT ×100", CGPoint(x: c.x, y: c.y + r * 0.62), size: r * 0.14, color: p.ink.opacity(0.55))
        if let kt {
            hand(clock(kt), length: 0.84, width: 0.07, tail: 0.15)
            hub()
        }
    }

    /// A compass card turned so the heading is under the pointer at the top.
    func heading(_ h: Double?) {
        let heading = h ?? 0
        for d in stride(from: 0, to: 360, by: 10) {
            let major = d % 30 == 0
            let a = Double(d) - heading
            tick(a, major: major)
            guard major else { continue }
            let names = [0: "N", 90: "E", 180: "S", 270: "W"]
            var t = ctx
            let at = point(r * 0.62, a)
            t.translateBy(x: at.x, y: at.y)
            t.rotate(by: .degrees(a))
            t.draw(Text(names[d] ?? "\(d / 10)")
                    .font(.system(size: r * (names[d] != nil ? 0.21 : 0.16), weight: names[d] != nil ? .bold : .medium, design: p.design))
                    .foregroundColor(d == 0 ? p.pointer : p.ink),
                   at: .zero)
        }
        var tri = Path()
        tri.move(to: point(r * 0.76, 0))
        tri.addLine(to: point(r * 0.97, -6))
        tri.addLine(to: point(r * 0.97, 6))
        tri.closeSubpath()
        ctx.fill(tri, with: .color(p.pointer))
        plane(color: h == nil ? p.ink.opacity(0.4) : p.pointer)
    }

    /// A simple top-down plane at the centre, nose up.
    func plane(color: Color) {
        let s = r * 0.5
        var path = Path()
        path.addRoundedRect(in: CGRect(x: c.x - s * 0.07, y: c.y - s * 0.5, width: s * 0.14, height: s),
                            cornerSize: CGSize(width: s * 0.07, height: s * 0.07))
        path.move(to: CGPoint(x: c.x - s * 0.5, y: c.y + s * 0.04))
        path.addLine(to: CGPoint(x: c.x, y: c.y - s * 0.16))
        path.addLine(to: CGPoint(x: c.x + s * 0.5, y: c.y + s * 0.04))
        path.addLine(to: CGPoint(x: c.x + s * 0.5, y: c.y + s * 0.13))
        path.addLine(to: CGPoint(x: c.x, y: c.y + s * 0.03))
        path.addLine(to: CGPoint(x: c.x - s * 0.5, y: c.y + s * 0.13))
        path.closeSubpath()
        path.move(to: CGPoint(x: c.x - s * 0.2, y: c.y + s * 0.44))
        path.addLine(to: CGPoint(x: c.x, y: c.y + s * 0.34))
        path.addLine(to: CGPoint(x: c.x + s * 0.2, y: c.y + s * 0.44))
        path.addLine(to: CGPoint(x: c.x + s * 0.2, y: c.y + s * 0.51))
        path.addLine(to: CGPoint(x: c.x - s * 0.2, y: c.y + s * 0.51))
        path.closeSubpath()
        ctx.fill(path, with: .color(color))
    }

    /// 0 at nine o'clock; climbing turns the needle up, descending down.
    func verticalSpeed(_ fpm: Double?) {
        func clock(_ v: Double) -> Double { 270 + 150 * min(max(v, -4000), 4000) / 4000 }
        for v in stride(from: -4000.0, through: 4000, by: 250) {
            let major = v.truncatingRemainder(dividingBy: 1000) == 0
            tick(clock(v), major: major)
            if major { text("\(Int(abs(v) / 1000))", point(r * 0.62, clock(v)), size: r * 0.2) }
        }
        text("UP", point(r * 0.42, 300), size: r * 0.11, color: p.ink.opacity(0.7))
        text("DN", point(r * 0.42, 240), size: r * 0.11, color: p.ink.opacity(0.7))
        text("V/S", CGPoint(x: c.x + r * 0.3, y: c.y), size: r * 0.14, color: p.ink.opacity(0.55))
        if let fpm {
            hand(clock(fpm), length: 0.84, width: 0.07, tail: 0.15)
            hub()
        }
    }
}

/// The face and bezel of a round dial, square and as wide as offered.
private struct RoundFace: View {
    let palette: DialPalette
    let draw: (GraphicsContext, CGPoint, CGFloat) -> Void

    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2
            let inset = palette.bezel.isEmpty ? 0 : r * 0.06
            ZStack {
                if !palette.bezel.isEmpty {
                    Circle().fill(LinearGradient(colors: palette.bezel, startPoint: .top, endPoint: .bottom))
                }
                Circle().fill(palette.face).padding(inset)
                Canvas { ctx, size in
                    draw(ctx, CGPoint(x: size.width / 2, y: size.height / 2), r - inset)
                }
            }
            .frame(width: r * 2, height: r * 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Glassmorphism: frosted tiles over coloured glows

/// A frosted, translucent tile with soft colour behind it and a bright edge,
/// holding glowing white rings.
private struct GlassmorphicDial: View {
    let instrument: Instrument

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            let shape = RoundedRectangle(cornerRadius: w * 0.22, style: .continuous)
            ZStack {
                // The colour the glass frosts over.
                Color(white: 0.1)
                Circle().fill(Color.accentColor).frame(width: w * 0.75)
                    .offset(x: -w * 0.24, y: -w * 0.22).blur(radius: w * 0.16)
                Circle().fill(Color(red: 0.35, green: 0.45, blue: 1)).frame(width: w * 0.65)
                    .offset(x: w * 0.26, y: w * 0.26).blur(radius: w * 0.16)
                // Frost and sheen.
                shape.fill(Color.white.opacity(0.1))
                LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0)], startPoint: .topLeading, endPoint: .center)
                RingDial(instrument: instrument, tint: .white, track: .white.opacity(0.18), ink: .white.opacity(0.85), glow: true)
                    .padding(w * 0.13)
            }
            .frame(width: w, height: w)
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08), .white.opacity(0.25)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: w * 0.06, y: w * 0.03)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Minimal: rings

private struct RingDial: View {
    let instrument: Instrument
    let tint: Color
    let track: Color
    /// Symbols and the N.
    let ink: Color
    var glow = false

    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2
            let w = r * 0.16
            ZStack {
                switch instrument {
                case .altimeter(let ft):
                    gapRing(from: 0, to: ft.map { min(max($0, 0), 45000) / 45000 } ?? 0, width: w)
                    scale([0, 10, 20, 30, 40].map { (Double($0) / 45, "\($0)") }, r: r, w: w)
                    symbol("arrow.up.to.line", r)
                case .airspeed(let kt):
                    gapRing(from: 0, to: kt.map { min(max($0, 0), 600) / 600 } ?? 0, width: w)
                    scale([0, 100, 200, 300, 400, 500, 600].map { (Double($0) / 600, "\($0 / 100)") }, r: r, w: w)
                    symbol("gauge.with.needle", r)
                case .verticalSpeed(let v):
                    let f = v.map { (min(max($0, -4000), 4000) + 4000) / 8000 } ?? 0.5
                    gapRing(from: min(0.5, f), to: max(0.5, f), width: w)
                    scale([-4, -2, 0, 2, 4].map { (Double($0 + 4) / 8, "\(abs($0))") }, r: r, w: w)
                    symbol((v ?? 0) > 100 ? "arrow.up.right" : (v ?? 0) < -100 ? "arrow.down.right" : "arrow.right", r)
                case .heading(let h):
                    Circle().stroke(track, lineWidth: w).padding(w / 2)
                    if let h {
                        Circle().fill(tint).frame(width: w * 1.5, height: w * 1.5)
                            .shadow(color: glow ? tint : .clear, radius: w * 0.6)
                            .offset(y: -(r - w / 2))
                            .rotationEffect(.degrees(h))
                    }
                    ForEach(0..<12) { i in
                        let names = [0: "N", 3: "E", 6: "S", 9: "W"]
                        Text(names[i] ?? "\(i * 3)")
                            .font(.system(size: r * (names[i] != nil ? 0.17 : 0.12), weight: names[i] != nil ? .bold : .medium, design: .rounded))
                            .foregroundStyle(ink.opacity(names[i] != nil ? 1 : 0.7))
                            .offset(Self.offset(clock: Double(i) * 30, radius: r - w * 2.3))
                    }
                    Image(systemName: "location.north.fill")
                        .font(.system(size: r * 0.3))
                        .foregroundStyle(h == nil ? ink.opacity(0.5) : tint)
                        .shadow(color: glow ? tint.opacity(0.8) : .clear, radius: r * 0.08)
                        .rotationEffect(.degrees(h ?? 0))
                }
            }
            .frame(width: r * 2, height: r * 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// A ring open at the bottom (three quarters of a circle), filled between two fractions of it.
    private func gapRing(from: Double, to: Double, width: CGFloat) -> some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(track, style: StrokeStyle(lineWidth: width, lineCap: .round))
            if to > from {
                Circle().trim(from: 0.75 * from, to: 0.75 * to)
                    .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .shadow(color: glow ? tint.opacity(0.9) : .clear, radius: width * 0.6)
            }
        }
        .rotationEffect(.degrees(135))
        .padding(width / 2)
    }

    private func symbol(_ name: String, _ r: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: r * 0.26, weight: .medium)).foregroundStyle(ink.opacity(0.8))
    }

    /// Numbers inside a gap ring, at fractions of its sweep.
    private func scale(_ marks: [(Double, String)], r: CGFloat, w: CGFloat) -> some View {
        ForEach(marks.indices, id: \.self) { i in
            Text(marks[i].1)
                .font(.system(size: r * 0.15, weight: .semibold, design: .rounded))
                .foregroundStyle(ink)
                .offset(Self.offset(clock: 225 + 270 * marks[i].0, radius: r - w * 2.3))
        }
    }

    /// Where a point `clock` degrees round from the top sits, from the centre.
    static func offset(clock: Double, radius: CGFloat) -> CGSize {
        let a = (clock - 90) * .pi / 180
        return CGSize(width: CGFloat(Foundation.cos(a)) * radius, height: CGFloat(Foundation.sin(a)) * radius)
    }
}

// MARK: - Rolling drums: odometer-style counters

/// Mechanical counter: each digit on a roller that turns over as the one to
/// its right passes 9, rolling smoothly when the number changes.
private struct DrumDial: View {
    let instrument: Instrument

    private var parts: (label: String, value: Double?, digits: Int, prefix: String?, unit: String) {
        switch instrument {
        case .altimeter(let ft): return ("ALTITUDE", ft.map { max(0, $0) }, 5, nil, "FEET")
        case .airspeed(let kt): return ("AIRSPEED", kt, 3, nil, "KNOTS")
        case .heading(let h): return ("HEADING", h.map { $0.truncatingRemainder(dividingBy: 360) }, 3, nil, "DEGREES")
        case .verticalSpeed(let v):
            let arrow = v.map { abs($0) < 100 ? "–" : $0 > 0 ? "↑" : "↓" }
            return ("VERTICAL SPEED", v.map { abs($0) < 100 ? 0 : abs($0) }, 4, arrow ?? "–", "FEET / MIN")
        }
    }

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            let p = parts
            ZStack {
                // Panel plate with a screw in each corner.
                RoundedRectangle(cornerRadius: w * 0.06, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
                ForEach(0..<4) { i in
                    Screw(size: w * 0.075, angle: Double(i) * 47 + 20)
                        .offset(x: (i % 2 == 0 ? -1 : 1) * w * 0.41, y: (i < 2 ? -1 : 1) * w * 0.41)
                }
                // Round case, bezel and black face.
                Circle().fill(LinearGradient(colors: [Color(white: 0.4), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                    .padding(w * 0.05)
                    .shadow(color: .black.opacity(0.6), radius: w * 0.02, y: w * 0.01)
                Circle().fill(Color(white: 0.04)).padding(w * 0.09)
                Circle().strokeBorder(Color.black, lineWidth: 1).padding(w * 0.09)
                VStack(spacing: w * 0.035) {
                    Text(p.label)
                        .font(.system(size: w * 0.08, weight: .heavy))
                        .tracking(w * 0.004)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: w * 0.66)
                    HStack(spacing: w * 0.015) {
                        if let pre = p.prefix {
                            Text(pre).font(.system(size: w * 0.13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: w * 0.08)
                        }
                        DrumCounter(value: p.value ?? 0, digits: p.digits, blank: p.value == nil,
                                    cell: CGSize(width: w * (p.digits > 4 ? 0.112 : 0.13), height: w * 0.2))
                            .animation(.easeInOut(duration: 1.2), value: p.value ?? 0)
                    }
                    Text(p.unit)
                        .font(.system(size: w * 0.07, weight: .bold))
                        .tracking(w * 0.004)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: w * 0.62)
                        .foregroundStyle(.white.opacity(0.6))
                }
                // Glass over the face.
                Circle()
                    .fill(LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0)], startPoint: .topLeading, endPoint: .center))
                    .padding(w * 0.09)
                    .allowsHitTesting(false)
            }
            .frame(width: w, height: w)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A slotted screw head.
private struct Screw: View {
    let size: CGFloat
    let angle: Double

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.55), Color(white: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5)
            Capsule().fill(Color.black.opacity(0.65))
                .frame(width: size * 0.75, height: size * 0.14)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: size, height: size)
    }
}

/// A row of number drums showing `value`, animatable so the drums roll
/// through every number in between when it changes.
private struct DrumCounter: View, Animatable {
    var value: Double
    let digits: Int
    var blank = false
    let cell: CGSize

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    /// Each drum's position, from the left: its digit plus how far it has
    /// turned towards the next one (only while every drum to its right shows 9).
    private var positions: [Double] {
        let v = max(0, value)
        var out: [Double] = []
        var carry = v - floor(v)   // the units drum turns continuously
        var place = floor(v)
        for _ in 0..<digits {
            let d = place.truncatingRemainder(dividingBy: 10)
            out.append(d + carry)
            carry = d == 9 ? carry : 0
            place = floor(place / 10)
        }
        return out.reversed()
    }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(positions.enumerated()), id: \.offset) { _, pos in
                Drum(position: blank ? 0 : pos, blank: blank, size: cell)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 2).fill(Color.black))
        // Recessed window: dark at the top edge, a light catch at the bottom.
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(
            LinearGradient(colors: [.black, Color(white: 0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
    }
}

/// One roller: the digits 0–9 (and 0 again) stacked, shifted so `position`
/// is centred, with shading that makes it look round.
private struct Drum: View {
    let position: Double
    var blank = false
    let size: CGSize

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<11) { i in
                Text(blank ? "-" : "\(i % 10)")
                    .font(.system(size: size.height * 0.78, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: size.width, height: size.height)
            }
        }
        .offset(y: -CGFloat(position) * size.height + size.height * 5)
        .frame(width: size.width, height: size.height)
        .clipped()
        .background(Color(white: 0.1))
        .overlay(
            LinearGradient(stops: [.init(color: .black.opacity(0.75), location: 0),
                                   .init(color: .clear, location: 0.3),
                                   .init(color: .clear, location: 0.7),
                                   .init(color: .black.opacity(0.75), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}
