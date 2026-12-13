import AppKit
let out = CommandLine.arguments[1]
func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 100 / 1024, body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.shadowBlurRadius = s * 0.02; shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set(); NSColor.black.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.04, green: 0.30, blue: 0.78, alpha: 1), NSColor(srgbRed: 0.30, green: 0.66, blue: 0.98, alpha: 1)])!.draw(in: body, angle: 90)
    // A soft sun glow top-right.
    let glow = NSGradient(colors: [NSColor.white.withAlphaComponent(0.35), NSColor.white.withAlphaComponent(0)])!
    glow.draw(fromCenter: NSPoint(x: s * 0.74, y: s * 0.74), radius: 0, toCenter: NSPoint(x: s * 0.74, y: s * 0.74), radius: s * 0.42, options: [])
    // The jet, drawn on its own layer so windows/rims show the sky through.
    let jw = body.width * 0.9
    let jet = NSImage(size: NSSize(width: jw, height: jw * 0.42), flipped: false) { r in
        drawJet(in: r, color: .white, cutColor: nil); return true
    }
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.25); sh.shadowBlurRadius = s * 0.015; sh.shadowOffset = NSSize(width: 0, height: -s * 0.008)
    sh.set()
    jet.draw(in: NSRect(x: body.midX - jw / 2 + body.width * 0.01, y: body.midY - jw * 0.21 + body.height * 0.02, width: jw, height: jw * 0.42))
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}
if out.hasSuffix(".png") { try! render(512).write(to: URL(fileURLWithPath: out)); exit(0) }
for (size, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    try! render(size * scale).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@\(scale)x.png"))
}
