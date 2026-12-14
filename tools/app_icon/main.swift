import AppKit

// Usage:
//   icon <AppIcon.appiconset dir>   all macOS app icon sizes
//   icon <file.png> [px] [--no-tile] one PNG (default 1024 px), e.g. the README logo
let args = CommandLine.arguments
let out = args[1]

func render(_ px: Int, tile: Bool = true) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawLogo(size: CGFloat(px), tile: tile)
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

if out.hasSuffix(".png") {
    let px = args.count > 2 ? Int(args[2]) ?? 1024 : 1024
    try! render(px, tile: !args.contains("--no-tile")).write(to: URL(fileURLWithPath: out))
    exit(0)
}
for (size, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    try! render(size * scale).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@\(scale)x.png"))
}
