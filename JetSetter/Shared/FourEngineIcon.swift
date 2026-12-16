import AppKit

/// Jet Setter's plane: Apple's airplane symbol with engine pods added. The menu bar uses
/// the four-engine jet; the screen saver also flies a twin (one engine under each wing)
/// and a regional jet (two engines mounted on the tail).
/// The wings sit on top, separated from the pods by a thin gap so they read at menu bar size.
enum FourEngineIcon {
    enum Engines { case four, two, tail }

    static func image(pointSize: CGFloat = 16, weight: NSFont.Weight = .regular, engines: Engines = .four) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let base = NSImage(systemSymbolName: "airplane", accessibilityDescription: "Jet Setter")!.withSymbolConfiguration(cfg)!
        let size = base.size
        let img = NSImage(size: size, flipped: true) { r in
            let W = r.width, H = r.height
            // Leading edge of the upper wing, root → tip, as fractions (y down).
            let root = NSPoint(x: 0.66, y: 0.42), tip = NSPoint(x: 0.36, y: 0.06)
            let len = 0.13 * W, thick = 0.068 * H, gap = max(0.5, 0.022 * H)

            // 1. Engine pods.
            NSColor.black.setFill()
            func pod(at c: NSPoint, length: CGFloat, thickness: CGFloat) {
                let rect = NSRect(x: c.x - length / 2, y: c.y - thickness / 2, width: length, height: thickness)
                NSBezierPath(roundedRect: rect, xRadius: thickness / 2, yRadius: thickness / 2).fill()
            }
            switch engines {
            case .four, .two:
                // Under the wings, poking out ahead of them.
                for t in engines == .four ? [0.3, 0.64] : [0.42] {
                    for mirror in [false, true] {
                        let x = root.x + (tip.x - root.x) * t
                        var y = root.y + (tip.y - root.y) * t
                        if mirror { y = 1 - y }
                        pod(at: NSPoint(x: x * W + len * 0.38, y: y * H), length: len, thickness: thick)
                    }
                }
            case .tail:
                // Either side of the fuselage, just ahead of the tail.
                for side in [-1.0, 1.0] {
                    pod(at: NSPoint(x: tailX * W, y: (0.5 + side * tailOffset) * H), length: len * 1.05, thickness: thick * 1.15)
                }
            }

            // 2. Clear a thin gap around the plane's outline (the plane drawn
            //    slightly bigger in every direction), so its edge separates from the pods.
            for k in 0..<12 {
                let a = Double(k) / 12 * 2 * .pi
                let o = NSRect(x: r.minX + gap * cos(a), y: r.minY + gap * sin(a), width: r.width, height: r.height)
                base.draw(in: o, from: .zero, operation: .destinationOut, fraction: 1, respectFlipped: true, hints: nil)
            }

            // 3. The plane on top.
            base.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// An airliner seen from the side, flying right, as a solid silhouette: a long body
    /// with a tall swept fin, and the near wing set off from the
    /// body by thin gaps, and a slit for the cockpit windows. No engine: cleaner at menu bar size.
    private struct SideProfile {
        let body: NSBezierPath      // fuselage and fin, as one shape
        let wing: NSBezierPath
        let cockpit: NSBezierPath

        init(in r: NSRect) {
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            func poly(_ pts: [NSPoint]) -> NSBezierPath {
                let b = NSBezierPath(); b.move(to: pts[0]); pts.dropFirst().forEach { b.line(to: $0) }; b.close(); return b
            }
            let o = NSBezierPath()
            o.move(to: p(0.27, 0.42))
            o.line(to: p(0.84, 0.42))
            // The nose sloping down to a rounded point, low like an airliner's.
            o.curve(to: p(1.0, 0.66), controlPoint1: p(0.93, 0.42), controlPoint2: p(0.99, 0.54))
            o.curve(to: p(0.92, 0.78), controlPoint1: p(1.0, 0.73), controlPoint2: p(0.97, 0.78))
            o.line(to: p(0.30, 0.78))
            // The belly sweeping up to the tail.
            o.curve(to: p(0.03, 0.52), controlPoint1: p(0.16, 0.78), controlPoint2: p(0.06, 0.62))
            // The fin: up the trailing edge, across the top, down the swept leading edge.
            o.line(to: p(0.035, 0.03))
            o.line(to: p(0.095, 0.0))
            o.curve(to: p(0.27, 0.42), controlPoint1: p(0.15, 0.22), controlPoint2: p(0.19, 0.37))
            o.close()
            body = o
            wing = poly([p(0.62, 0.66), p(0.42, 0.66), p(0.24, 0.84), p(0.31, 0.86)])
            cockpit = poly([p(0.90, 0.52), p(0.95, 0.52), p(0.975, 0.58), p(0.91, 0.58)])
        }

        /// Everything it covers, filled: for hiding what's behind it.
        func fillSilhouette() {
            body.fill(); wing.fill()
        }

        func draw(gap: CGFloat) {
            body.fill()
            // The wing in front of the body, with a thin gap round it.
            for shape in [wing] {
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                let c = shape.copy() as! NSBezierPath
                c.lineWidth = gap * 2
                c.lineJoinStyle = .round
                c.stroke()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                shape.fill()
            }
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            cockpit.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        }
    }

    /// The plane flying among clouds, side on, for the menu bar while you're in the air:
    /// a cloud up ahead, partly behind the nose, and one trailing lower down behind the
    /// tail. Both are a little see-through, the trailing one a bit more.
    ///
    /// With `phase` (0 to 1 round a loop), the clouds drift past from right to left as
    /// if the plane were flying by them, half a loop apart, fading in and out at the edges.
    static func flying(pointSize: CGFloat = 16, weight: NSFont.Weight = .regular, phase: CGFloat? = nil) -> NSImage {
        func cloud(_ k: CGFloat) -> NSImage {
            NSImage(systemSymbolName: "cloud.fill", accessibilityDescription: nil)!
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize * k, weight: .medium))!
        }
        let behind = cloud(0.5), ahead = cloud(0.5)
        let h = image(pointSize: pointSize, weight: weight).size.height
        let gap = max(1, pointSize * 0.07)
        let planeSize = NSSize(width: (h * 2.0).rounded(), height: (h * 0.92).rounded())
        // Moving clouds get room below the plane, so the low one passes under the belly
        // rather than hidden behind it.
        let below = phase == nil ? 0 : (behind.size.height * 0.55).rounded()
        let size = NSSize(width: (behind.size.width * 0.5 + planeSize.width).rounded(), height: (h * 1.12).rounded() + below)

        let img = NSImage(size: size, flipped: true) { r in
            let planeRect = NSRect(x: r.width - planeSize.width, y: r.height - below - planeSize.height,
                                   width: planeSize.width, height: planeSize.height)
            // Up ahead: over the front of the body (its top is 42% down the plane), the
            // bottom of the cloud tucked behind it.
            var aheadRect = NSRect(x: planeRect.maxX - ahead.size.width * 1.08,
                                   y: planeRect.minY + planeRect.height * 0.42 - ahead.size.height * 0.82,
                                   width: ahead.size.width, height: ahead.size.height)
            // Behind and lower: left of the tail, at the bottom.
            var behindRect = NSRect(x: 0, y: r.height - behind.size.height - h * 0.05,
                                    width: behind.size.width, height: behind.size.height)
            var aheadAlpha: CGFloat = 0.75, behindAlpha: CGFloat = 0.6
            if let phase {
                // Each cloud crosses from just off the right edge to just off the left.
                func place(_ rect: inout NSRect, _ alpha: inout CGFloat, _ t: CGFloat) {
                    let t = t - floor(t)
                    rect.origin.x = r.width - t * (r.width + rect.width)
                    let edge = min(t, 1 - t) / 0.14
                    let k = min(1, edge)
                    alpha *= k * k * (3 - 2 * k)
                }
                place(&aheadRect, &aheadAlpha, phase)
                place(&behindRect, &behindAlpha, phase + 0.5)
            }
            behind.draw(in: behindRect, from: .zero, operation: .sourceOver, fraction: behindAlpha, respectFlipped: true, hints: nil)
            ahead.draw(in: aheadRect, from: .zero, operation: .sourceOver, fraction: aheadAlpha, respectFlipped: true, hints: nil)
            // The plane in front: clear a thin gap round it, then draw it.
            let plane = SideProfile(in: planeRect)
            let silhouette = NSImage(size: r.size, flipped: true) { _ in
                NSColor.black.setFill(); plane.fillSilhouette(); return true
            }
            for k in 0..<12 {
                let a = Double(k) / 12 * 2 * .pi
                silhouette.draw(in: r.offsetBy(dx: gap * cos(a), dy: gap * sin(a)), from: .zero,
                                operation: .destinationOut, fraction: 1, respectFlipped: true, hints: nil)
            }
            NSColor.black.setFill()
            plane.draw(gap: gap * 0.7)
            return true
        }
        img.isTemplate = true
        return img
    }

    // Where the tail engines sit (fractions of the symbol's size).
    static let tailX: CGFloat = 0.33
    static let tailOffset: CGFloat = 0.12
}
