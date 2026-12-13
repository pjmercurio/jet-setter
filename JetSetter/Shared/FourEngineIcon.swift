import AppKit

/// Menu bar icon: Apple's airplane symbol with four engine pods beneath the wings.
/// The wings sit on top, separated from the pods by a thin gap so they read at menu bar size.
enum FourEngineIcon {
    static func image(pointSize: CGFloat = 16, weight: NSFont.Weight = .regular) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let base = NSImage(systemSymbolName: "airplane", accessibilityDescription: "Jet Setter")!.withSymbolConfiguration(cfg)!
        let size = base.size
        let img = NSImage(size: size, flipped: true) { r in
            let W = r.width, H = r.height
            // Leading edge of the upper wing, root → tip, as fractions (y down).
            let root = NSPoint(x: 0.66, y: 0.42), tip = NSPoint(x: 0.36, y: 0.06)
            let len = 0.13 * W, thick = 0.068 * H, gap = max(0.5, 0.022 * H)

            // 1. Engine pods, hanging under the wings and poking out ahead of them.
            NSColor.black.setFill()
            for t in [0.3, 0.64] {
                for mirror in [false, true] {
                    let x = root.x + (tip.x - root.x) * t
                    var y = root.y + (tip.y - root.y) * t
                    if mirror { y = 1 - y }
                    let c = NSPoint(x: x * W + len * 0.38, y: y * H)
                    let pod = NSRect(x: c.x - len / 2, y: c.y - thick / 2, width: len, height: thick)
                    NSBezierPath(roundedRect: pod, xRadius: thick / 2, yRadius: thick / 2).fill()
                }
            }

            // 2. Clear a thin gap around the plane's outline (the plane drawn
            //    slightly bigger in every direction), so the wing edge separates from the pods.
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
}
