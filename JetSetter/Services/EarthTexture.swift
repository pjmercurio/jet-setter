import AppKit
import MapKit

/// A satellite picture of the whole Earth (equirectangular, 2:1) for the screen saver's
/// globe. The screen saver draws its own globe because Apple Maps doesn't load inside
/// the system's sandboxed screen saver host; the app, which can use Maps, makes the
/// picture once from Apple Maps snapshots.
enum EarthTexture {
    static let width = 8192
    static let height = 4096
    /// Bump to make it again (e.g. after changing how it's made).
    static let version = 2

    /// Makes the picture and writes it as a JPEG. Takes a few seconds.
    @MainActor
    static func make(to url: URL) async throws {
        let cols = 10, rows = 10
        let world = MKMapRect.world
        let tileW = world.width / Double(cols), tileH = world.height / Double(rows)

        struct Tile { let rect: MKMapRect; let image: CGImage; let origin: CGPoint; let scale: CGSize }
        var tiles: [Tile] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let rect = MKMapRect(x: world.minX + Double(c) * tileW, y: world.minY + Double(r) * tileH,
                                     width: tileW, height: tileH)
                let o = MKMapSnapshotter.Options()
                o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
                o.mapRect = rect
                o.size = NSSize(width: 1024, height: 1024)
                o.appearance = NSAppearance(named: .aqua)
                let snap = try await MKMapSnapshotter(options: o).start()
                var proposed = CGRect(origin: .zero, size: snap.image.size)
                guard let cg = snap.image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { continue }
                // Where this tile's corners landed in the snapshot (it may have been adjusted).
                let px = CGFloat(cg.width) / snap.image.size.width
                // Snapshot points start at the bottom left (AppKit); the bitmap's rows from the top.
                func top(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: snap.image.size.height - p.y) }
                let a = top(snap.point(for: rect.origin.coordinate))
                let b = top(snap.point(for: MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate))
                let origin = CGPoint(x: a.x * px, y: a.y * px)
                let scale = CGSize(width: (b.x - a.x) * px / rect.width, height: (b.y - a.y) * px / rect.height)
                tiles.append(Tile(rect: rect, image: cg, origin: origin, scale: scale))
            }
        }

        let data = await Task.detached(priority: .utility) { () -> Data in
            // Raw pixels of each tile.
            let sources: [(Tile, [UInt8], Int, Int)] = tiles.map { t in
                let w = t.image.width, h = t.image.height
                var buf = [UInt8](repeating: 0, count: w * h * 4)
                let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.draw(t.image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return (t, buf, w, h)
            }
            var out = [UInt8](repeating: 0, count: width * height * 4)
            let maxLat = 85.0
            for y in 0..<height {
                let lat = min(maxLat, max(-maxLat, 90 - (Double(y) + 0.5) * 180 / Double(height)))
                for x in 0..<width {
                    let lon = (Double(x) + 0.5) * 360 / Double(width) - 180
                    let mp = MKMapPoint(CLLocationCoordinate2D(latitude: lat, longitude: lon))
                    let c = min(cols - 1, Int((mp.x - world.minX) / tileW))
                    let r = min(rows - 1, Int((mp.y - world.minY) / tileH))
                    let (t, buf, w, h) = sources[r * cols + c]
                    // Snapshot points run top-down, like the bitmap's rows in memory.
                    let sx = Int(t.origin.x + CGFloat(mp.x - t.rect.minX) * t.scale.width)
                    let sy = Int(t.origin.y + CGFloat(mp.y - t.rect.minY) * t.scale.height)
                    let i = (min(h - 1, max(0, sy)) * w + min(w - 1, max(0, sx))) * 4
                    let o = (y * width + x) * 4
                    out[o] = buf[i]; out[o + 1] = buf[i + 1]; out[o + 2] = buf[i + 2]; out[o + 3] = 255
                }
            }
            let ctx = CGContext(data: &out, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) ?? Data()
        }.value
        try data.write(to: url, options: .atomic)
    }
}

/// Sharp satellite close-ups around each airport, for when the screen saver's camera
/// flies low at takeoff and landing (the whole-Earth picture is too soft up close).
/// Each covers 16° of latitude (16° / cos(latitude) of longitude) around the airport,
/// equirectangular like the Earth picture. The screen saver works out the same bounds.
enum AirportDetail {
    static let size = 2048
    static let halfSpan = 8.0
    static let version = 1

    static var folder: URL { SaverFeedBuilder.folder.appendingPathComponent("Detail", isDirectory: true) }
    static func file(_ code: String) -> URL { folder.appendingPathComponent("\(code).jpg") }

    struct Bounds { var north, south, west, east: Double }

    static func bounds(lat: Double, lon: Double) -> Bounds {
        let c = min(78, max(-78, lat))
        let halfLon = halfSpan / cos(c * .pi / 180)
        return Bounds(north: c + halfSpan, south: c - halfSpan, west: lon - halfLon, east: lon + halfLon)
    }

    /// Makes the missing close-ups, most-shown airports first. About a second each.
    @MainActor
    static func update(_ stops: [SaverFeed.Stop]) async {
        let fm = FileManager.default
        let versionKey = "saverDetailVersion"
        if UserDefaults.standard.integer(forKey: versionKey) != version {
            try? fm.removeItem(at: folder)
            UserDefaults.standard.set(version, forKey: versionKey)
        }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var seen = Set<String>()
        for s in stops where seen.insert(s.code).inserted && !fm.fileExists(atPath: file(s.code).path) {
            guard let data = try? await make(lat: s.lat, lon: s.lon) else { continue }
            try? data.write(to: file(s.code), options: .atomic)
        }
        // Airports no longer flown.
        let keep = Set(stops.map { "\($0.code).jpg" })
        for f in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) {
            try? fm.removeItem(at: folder.appendingPathComponent(f))
        }
    }

    /// Web-Mercator map points, without wrapping at ±180° (close-ups may cross it).
    private static func mapPoint(lat: Double, lon: Double) -> MKMapPoint {
        let w = MKMapRect.world.width
        let y = MKMapPoint(CLLocationCoordinate2D(latitude: lat, longitude: 0)).y
        return MKMapPoint(x: (lon + 180) / 360 * w, y: y)
    }

    @MainActor
    private static func make(lat: Double, lon: Double) async throws -> Data {
        let b = bounds(lat: lat, lon: lon)
        let a = mapPoint(lat: b.north, lon: b.west), z = mapPoint(lat: b.south, lon: b.east)
        let rect = MKMapRect(x: a.x, y: a.y, width: z.x - a.x, height: z.y - a.y)
        let o = MKMapSnapshotter.Options()
        o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        o.mapRect = rect
        let long = 2560.0
        o.size = rect.width >= rect.height ? NSSize(width: long, height: long * rect.height / rect.width)
                                           : NSSize(width: long * rect.width / rect.height, height: long)
        o.appearance = NSAppearance(named: .aqua)
        let snap = try await MKMapSnapshotter(options: o).start()
        var proposed = CGRect(origin: .zero, size: snap.image.size)
        guard let cg = snap.image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { throw CocoaError(.fileWriteUnknown) }
        let px = CGFloat(cg.width) / snap.image.size.width
        func top(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: snap.image.size.height - p.y) }
        // Where the corners landed (MapKit may adjust the rectangle); x by distance, so
        // a close-up crossing ±180° still lines up.
        let p0 = top(snap.point(for: CLLocationCoordinate2D(latitude: b.north, longitude: lon)))
        let p1 = top(snap.point(for: CLLocationCoordinate2D(latitude: b.south, longitude: lon)))
        let cx = MKMapPoint(x: (a.x + z.x) / 2, y: 0).x
        let sy = (p1.y - p0.y) * px / (z.y - a.y)
        let sx = sy   // Mercator: same scale both ways
        let originY = p0.y * px - CGFloat(a.y) * sy
        let centerPx = p0.x * px
        let n = size
        return await Task.detached(priority: .utility) { () -> Data in
            let w = cg.width, h = cg.height
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            var out = [UInt8](repeating: 0, count: n * n * 4)
            let world = MKMapRect.world.width
            for y in 0..<n {
                let la = b.north - (Double(y) + 0.5) / Double(n) * (b.north - b.south)
                let my = MKMapPoint(CLLocationCoordinate2D(latitude: la, longitude: 0)).y
                let sY = Int(originY + CGFloat(my) * sy)
                for x in 0..<n {
                    let lo = b.west + (Double(x) + 0.5) / Double(n) * (b.east - b.west)
                    let mx = (lo + 180) / 360 * world
                    let sX = Int(centerPx + CGFloat(mx - cx) * sx)
                    let i = (min(h - 1, max(0, sY)) * w + min(w - 1, max(0, sX))) * 4
                    let o = (y * n + x) * 4
                    out[o] = buf[i]; out[o + 1] = buf[i + 1]; out[o + 2] = buf[i + 2]; out[o + 3] = 255
                }
            }
            let octx = CGContext(data: &out, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            return NSBitmapImageRep(cgImage: octx.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) ?? Data()
        }.value
    }
}
