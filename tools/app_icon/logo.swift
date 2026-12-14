import AppKit

/// Jet Setter's logo: a plane flying around a globe, on a night-sky tile.
/// Drawn in a square of side `s` with y up (AppKit). `tile: false` leaves out the
/// rounded-square background (for the README logo on any page colour).
func drawLogo(size s: CGFloat, tile: Bool = true) {
    let ctx = NSGraphicsContext.current!.cgContext
    let pink = NSColor(srgbRed: 1.0, green: 0.33, blue: 0.62, alpha: 1)
    let c = NSPoint(x: s * 0.5, y: s * 0.5)

    // Tile.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    if tile {
        let path = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.35)
        sh.shadowBlurRadius = s * 0.02; sh.shadowOffset = NSSize(width: 0, height: -s * 0.01); sh.set()
        NSColor.black.setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(colors: [NSColor(srgbRed: 0.03, green: 0.06, blue: 0.18, alpha: 1),
                            NSColor(srgbRed: 0.10, green: 0.20, blue: 0.45, alpha: 1)])!.draw(in: body, angle: 90)
        // Stars.
        var rng = SystemRandomNumberGenerator.seeded(7)
        for _ in 0..<38 {
            let p = NSPoint(x: body.minX + CGFloat(rng.next() % 1000) / 1000 * body.width,
                            y: body.minY + CGFloat(rng.next() % 1000) / 1000 * body.height)
            let r = s * (0.0025 + CGFloat(rng.next() % 100) / 100 * 0.004)
            NSColor.white.withAlphaComponent(0.25 + CGFloat(rng.next() % 100) / 100 * 0.5).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)).fill()
        }
        // A soft glow behind the globe.
        NSGradient(colors: [NSColor(srgbRed: 0.35, green: 0.55, blue: 1, alpha: 0.35), .clear])!
            .draw(fromCenter: c, radius: 0, toCenter: c, radius: s * 0.42, options: [])
        NSGraphicsContext.restoreGraphicsState()
    }

    // The orbit: a tilted ellipse around the globe.
    let R = s * 0.235                         // globe radius
    let rx = s * 0.375, ry = s * 0.115, tilt: CGFloat = 0.36   // radians, rising to the right
    func orbit(_ t: CGFloat) -> NSPoint {
        let x = rx * cos(t), y = ry * sin(t)
        return NSPoint(x: c.x + x * cos(tilt) - y * sin(tilt), y: c.y + x * sin(tilt) + y * cos(tilt))
    }
    // Front of the orbit is the lower half of the ellipse (sin t < 0), in front of the globe.
    func ring(from a: CGFloat, to b: CGFloat, width: CGFloat, color: NSColor, dash: [CGFloat]? = nil) {
        let p = NSBezierPath()
        let n = 120
        for i in 0...n {
            let t = a + (b - a) * CGFloat(i) / CGFloat(n)
            i == 0 ? p.move(to: orbit(t)) : p.line(to: orbit(t))
        }
        p.lineWidth = width; p.lineCapStyle = .round
        if let dash { p.setLineDash(dash, count: dash.count, phase: 0) }
        color.setStroke(); p.stroke()
    }

    // Back half of the orbit (behind the globe).
    ring(from: 0, to: .pi, width: s * 0.014, color: pink.withAlphaComponent(0.5))

    // Globe.
    let globe = NSBezierPath(ovalIn: NSRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
    NSGraphicsContext.saveGraphicsState()
    let gs = NSShadow(); gs.shadowColor = .black.withAlphaComponent(0.45); gs.shadowBlurRadius = s * 0.03
    gs.shadowOffset = NSSize(width: 0, height: -s * 0.012); gs.set()
    NSColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1).setFill(); globe.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    globe.addClip()
    let lit = NSPoint(x: c.x - R * 0.35, y: c.y + R * 0.4)
    NSGradient(colors: [NSColor(srgbRed: 0.45, green: 0.80, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 0.12, green: 0.46, blue: 0.95, alpha: 1),
                        NSColor(srgbRed: 0.04, green: 0.16, blue: 0.48, alpha: 1)],
               atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
        .draw(fromCenter: lit, radius: 0, toCenter: c, radius: R * 1.05, options: [.drawsAfterEndingLocation])
    // Grid, tilted like the Earth.
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: -0.38)
    let line = NSColor.white.withAlphaComponent(0.42)
    line.setStroke()
    let lw = max(1, s * 0.007)
    for k in -2...2 {   // parallels: the near half of circles seen slightly from above
        let y = R * CGFloat(k) * 0.38
        let half = sqrt(max(0, R * R - y * y))
        let p = NSBezierPath()
        p.appendArc(withCenter: .zero, radius: 1, startAngle: 180, endAngle: 360)
        p.transform(using: AffineTransform(scaleByX: half, byY: half * 0.2))
        p.transform(using: AffineTransform(translationByX: 0, byY: y))
        p.lineWidth = lw; p.stroke()
    }
    for k in 0..<3 {    // meridians
        let w = R * [0.0, 0.5, 0.86][k]
        let p = k == 0 ? NSBezierPath() : NSBezierPath(ovalIn: NSRect(x: -w, y: -R * 1.02, width: 2 * w, height: R * 2.04))
        if k == 0 { p.move(to: NSPoint(x: 0, y: -R * 1.05)); p.line(to: NSPoint(x: 0, y: R * 1.05)) }
        p.lineWidth = lw; p.stroke()
    }
    ctx.restoreGState()
    // Night side and a highlight.
    NSGradient(colors: [.clear, NSColor.black.withAlphaComponent(0.35)])!
        .draw(fromCenter: lit, radius: R * 0.9, toCenter: lit, radius: R * 2.1, options: [])
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.55), NSColor.white.withAlphaComponent(0)])!
        .draw(fromCenter: NSPoint(x: c.x - R * 0.42, y: c.y + R * 0.48), radius: 0,
              toCenter: NSPoint(x: c.x - R * 0.42, y: c.y + R * 0.48), radius: R * 0.38, options: [])
    NSGraphicsContext.restoreGraphicsState()
    // Atmosphere rim.
    let rim = NSBezierPath(ovalIn: NSRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
    rim.lineWidth = s * 0.008; NSColor(srgbRed: 0.6, green: 0.85, blue: 1, alpha: 0.6).setStroke(); rim.stroke()

    // Front half of the orbit: a trail that fades in towards the plane.
    let tPlane: CGFloat = -0.40 * .pi      // lower right, at the globe's edge
    let start: CGFloat = -1.0 * .pi        // left end of the orbit
    let steps = 60
    for i in 0..<steps {
        let a = start + (tPlane - start) * CGFloat(i) / CGFloat(steps)
        let b = start + (tPlane - start) * CGFloat(i + 1) / CGFloat(steps)
        let f = CGFloat(i) / CGFloat(steps)
        ring(from: a, to: b, width: s * (0.012 + 0.014 * f), color: pink.withAlphaComponent(0.4 + 0.6 * f))
    }
    // The rest of the front (ahead of the plane), faint.
    ring(from: tPlane, to: 0, width: s * 0.014, color: pink.withAlphaComponent(0.5))

    // The plane, heading along the orbit (direction of increasing t).
    let p = orbit(tPlane)
    let q = orbit(tPlane + 0.01)
    let heading = atan2(q.y - p.y, q.x - p.x)
    ctx.saveGState()
    ctx.translateBy(x: p.x, y: p.y)
    ctx.rotate(by: heading)
    let L = s * 0.24                    // nose to tail
    NSGraphicsContext.saveGraphicsState()
    let ps = NSShadow(); ps.shadowColor = .black.withAlphaComponent(0.4); ps.shadowBlurRadius = s * 0.018
    ps.shadowOffset = NSSize(width: 0, height: -s * 0.008); ps.set()
    NSColor.white.setFill()
    planePath(length: L).fill()
    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()
}

/// A top-down airliner pointing along +x, centred on the origin.
func planePath(length L: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let f = L / 100   // design units: nose at x=50, tail at x=-50
    func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * f, y: y * f) }
    // Fuselage + wings + tail as one outline (upper half, then mirrored).
    let upper: [(CGFloat, CGFloat)] = [
        (50, 0), (47, 3.2), (40, 5), (12, 5.2),           // nose, cabin
        (-4, 44), (-12, 46), (-8, 5.2),                   // wing: leading edge to tip, trailing edge back in
        (-34, 4.6), (-46, 18), (-51, 18.5), (-46, 3.6),   // tailplane
        (-50, 0),
    ]
    p.move(to: pt(upper[0].0, upper[0].1))
    p.curve(to: pt(upper[2].0, upper[2].1), controlPoint1: pt(50, 2.2), controlPoint2: pt(46, 5))
    for (x, y) in upper.dropFirst(3) { p.line(to: pt(x, y)) }
    for (x, y) in upper.dropFirst(3).dropLast().reversed() { p.line(to: pt(x, -y)) }
    p.line(to: pt(40, -5))
    p.curve(to: pt(50, 0), controlPoint1: pt(46, -5), controlPoint2: pt(50, -2.2))
    p.close()
    // Engines under the wings.
    for y in [CGFloat(17), -17] {
        p.append(NSBezierPath(roundedRect: NSRect(x: 0 * f, y: (y - 3) * f, width: 13 * f, height: 6 * f), xRadius: 3 * f, yRadius: 3 * f))
    }
    return p
}

/// A tiny repeatable generator for the stars.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
}
extension SystemRandomNumberGenerator {
    static func seeded(_ s: UInt64) -> SeededGenerator { SeededGenerator(state: s) }
}
