import AppKit

/// Original climbing-jet silhouette (also used for the app icon, see tools/app_icon) in a 1000×420 box (y down).
/// `parts` are filled solid; `cuts` (engine rims, windows) are knocked out.
/// `small`: for tiny sizes (menu bar), engines are larger, hang lower and have thicker rims.
func jetShapes(windows: Bool = true, small: Bool = false) -> (parts: [NSBezierPath], cuts: [NSBezierPath]) {
    var parts: [NSBezierPath] = []
    var cuts: [NSBezierPath] = []

    // Far wing: swept back up-left, with an upturned winglet (drawn first, behind).
    let w = NSBezierPath()
    w.move(to: NSPoint(x: 610, y: 200))
    w.line(to: NSPoint(x: 322, y: 138))                       // leading edge
    w.curve(to: NSPoint(x: 228, y: 54), controlPoint1: NSPoint(x: 270, y: 126), controlPoint2: NSPoint(x: 240, y: 92))   // winglet, inner side
    w.line(to: NSPoint(x: 206, y: 58))
    w.curve(to: NSPoint(x: 252, y: 132), controlPoint1: NSPoint(x: 214, y: 90), controlPoint2: NSPoint(x: 226, y: 118))  // winglet, outer side
    w.line(to: NSPoint(x: 300, y: 170))
    w.line(to: NSPoint(x: 480, y: 262))                       // trailing edge
    w.close()
    parts.append(w)

    // Vertical tail fin.
    let t = NSBezierPath()
    t.move(to: NSPoint(x: 120, y: 340))
    t.line(to: NSPoint(x: 72, y: 150))
    t.curve(to: NSPoint(x: 118, y: 140), controlPoint1: NSPoint(x: 86, y: 140), controlPoint2: NSPoint(x: 104, y: 136))
    t.line(to: NSPoint(x: 300, y: 300))
    t.close()
    parts.append(t)

    // Horizontal stabiliser.
    let h = NSBezierPath()
    h.move(to: NSPoint(x: 200, y: 368))
    h.line(to: NSPoint(x: 18, y: 332))
    h.line(to: NSPoint(x: 12, y: 346))
    h.line(to: NSPoint(x: 175, y: 400))
    h.close()
    parts.append(h)

    // Fuselage: tail low-left, nose high-right.
    let b = NSBezierPath()
    b.move(to: NSPoint(x: 70, y: 345))
    b.curve(to: NSPoint(x: 600, y: 170), controlPoint1: NSPoint(x: 250, y: 300), controlPoint2: NSPoint(x: 420, y: 235))
    b.curve(to: NSPoint(x: 905, y: 45), controlPoint1: NSPoint(x: 740, y: 120), controlPoint2: NSPoint(x: 840, y: 60))
    b.curve(to: NSPoint(x: 975, y: 70), controlPoint1: NSPoint(x: 945, y: 37), controlPoint2: NSPoint(x: 978, y: 50))
    b.curve(to: NSPoint(x: 890, y: 150), controlPoint1: NSPoint(x: 972, y: 98), controlPoint2: NSPoint(x: 930, y: 128))
    b.curve(to: NSPoint(x: 520, y: 330), controlPoint1: NSPoint(x: 780, y: 210), controlPoint2: NSPoint(x: 640, y: 280))
    b.curve(to: NSPoint(x: 200, y: 400), controlPoint1: NSPoint(x: 400, y: 380), controlPoint2: NSPoint(x: 290, y: 400))
    b.curve(to: NSPoint(x: 70, y: 345), controlPoint1: NSPoint(x: 130, y: 400), controlPoint2: NSPoint(x: 80, y: 375))
    b.close()
    parts.append(b)

    // Near wing, swept back under the body.
    let n = NSBezierPath()
    n.move(to: NSPoint(x: 720, y: 238))
    n.line(to: NSPoint(x: 430, y: 352))
    n.line(to: NSPoint(x: 395, y: 372))
    n.line(to: NSPoint(x: 470, y: 366))
    n.line(to: NSPoint(x: 770, y: 268))
    n.close()
    parts.append(n)

    // Engines: cylinders along the flight direction, intake toward the nose.
    let angle = -21.0
    let engines: [(Double, Double, Double, Double)] = small
        ? [(640, 292, 150, 50), (820, 292, 135, 46)]
        : [(660, 262, 120, 34), (815, 268, 105, 30)]
    for (cx, cy, len, r) in engines {
        let tr = NSAffineTransform()
        tr.translateX(by: cx, yBy: cy)
        tr.rotate(byDegrees: angle)
        let pod = NSBezierPath(roundedRect: NSRect(x: -len, y: -r, width: len, height: r * 2), xRadius: r * 0.7, yRadius: r * 0.7)
        parts.append(tr.transform(pod))
        let intake = NSBezierPath(ovalIn: NSRect(x: -r * 0.55, y: -r, width: r * 1.1, height: r * 2))
        parts.append(tr.transform(intake))
        let rim = NSBezierPath(ovalIn: NSRect(x: -r * 0.42, y: -r * 0.8, width: r * 0.84, height: r * 1.6))
        // Thicker ring when small, so it still reads at menu bar size.
        let k = small ? 0.62 : 0.75
        rim.append(NSBezierPath(ovalIn: NSRect(x: -r * 0.42 * k, y: -r * 0.8 * k, width: r * 0.84 * k, height: r * 1.6 * k)).reversed)
        cuts.append(tr.transform(rim))
    }

    guard windows else { return (parts, cuts) }
    // Cabin windows along the upper fuselage, and the cockpit window.
    for i in 0..<13 {
        let t = Double(i) / 12
        let x = 545 + t * 320, y = 210 - t * 128
        cuts.append(NSBezierPath(roundedRect: NSRect(x: x - 5, y: y - 8, width: 10, height: 15), xRadius: 5, yRadius: 5))
    }
    let cockpit = NSBezierPath()
    cockpit.move(to: NSPoint(x: 908, y: 66)); cockpit.line(to: NSPoint(x: 950, y: 57))
    cockpit.line(to: NSPoint(x: 960, y: 68)); cockpit.line(to: NSPoint(x: 912, y: 80)); cockpit.close()
    cuts.append(cockpit)
    return (parts, cuts)
}

func drawJet(in rect: NSRect, color: NSColor, cutColor: NSColor?, windows: Bool = true, small: Bool = false) {
    let (parts, cuts) = jetShapes(windows: windows, small: small)
    let s = min(rect.width / 1000, rect.height / 420)
    let t = NSAffineTransform()
    t.translateX(by: rect.minX + (rect.width - 1000 * s) / 2, yBy: rect.maxY - (rect.height - 420 * s) / 2)
    t.scaleX(by: s, yBy: -s)   // y-down drawing coordinates
    color.setFill()
    for p in parts { t.transform(p).fill() }
    if let cutColor {
        cutColor.setFill()
        for c in cuts { t.transform(c).fill() }
    } else {
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        for c in cuts { t.transform(c).fill() }
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }
}

/// Menu bar icon: the jet without windows, as a template image.
enum JetIcon {
    static func menuBar(height: CGFloat = 14) -> NSImage {
        let size = NSSize(width: (height * 1000 / 420).rounded(), height: height)
        let img = NSImage(size: size, flipped: false) { r in
            drawJet(in: r, color: .black, cutColor: nil, windows: false, small: true)
            return true
        }
        img.isTemplate = true
        return img
    }
}
