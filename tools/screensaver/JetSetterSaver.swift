import AppKit
import QuartzCore
import SceneKit
import SpriteKit
import ScreenSaver

// The Jet Setter screen saver: your routes on a globe (or a flat map), one at a time.
// A small plane draws each route; on landing, a few photos from that trip fly out of
// the destination, linger, and fade; then the next route. Each route is flown once.
//
// It reads what the Jet Setter app prepares in
// ~/Library/Application Support/Jet Setter/Screen Saver: feed.json, Photos/, and
// earth.jpg (a satellite picture of the Earth). It draws its own globe with SceneKit:
// Apple Maps doesn't load inside the system's sandboxed screen saver host.

// MARK: - Feed (written by the app's SaverFeedBuilder)

struct SaverFeedFile: Decodable {
    var style: String
    var night: Bool?
    var routes: [Route]

    struct Stop: Decodable { var code: String; var city: String; var lat: Double; var lon: Double }
    struct Visit: Decodable {
        var date: Date; var nights: Int?; var weight: Double; var photos: [String]
        var favourites: [String]?
        var departs: Date?
        var arrives: Date?
    }
    struct Route: Decodable { var from: Stop; var to: Stop; var weight: Double; var visits: [Visit] }

    /// The real home folder: inside the system's sandboxed screen saver host,
    /// NSHomeDirectory() points into its container instead.
    static var folder: URL {
        if let test = ProcessInfo.processInfo.environment["JETSETTER_SAVER_FOLDER"] {
            return URL(fileURLWithPath: test, isDirectory: true)
        }
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/Jet Setter/Screen Saver", isDirectory: true)
    }

    static var modified: Date? {
        try? folder.appendingPathComponent("feed.json").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    static func load() -> SaverFeedFile? {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("feed.json")) else { return nil }
        return try? JSONDecoder().decode(SaverFeedFile.self, from: d)
    }
}

// MARK: - Geometry

/// A route in 3D: points along the great circle, lifted into an arc.
struct Arc {
    var points: [SIMD3<Float>]
}

enum Earth {
    /// On the globe: unit sphere, y up, (0°, 0°) facing +z, east toward +x.
    static func onGlobe(lat: Double, lon: Double, radius: Float = 1) -> SIMD3<Float> {
        let la = Float(lat * .pi / 180), lo = Float(lon * .pi / 180)
        return SIMD3(cos(la) * sin(lo), sin(la), cos(la) * cos(lo)) * radius
    }

    /// On the flat map: x = longitude, y = latitude, in radians; z up off the map.
    static func onMap(lat: Double, lon: Double, lift: Float = 0) -> SIMD3<Float> {
        SIMD3(Float(lon * .pi / 180), Float(lat * .pi / 180), lift)
    }

    /// Turns the globe so (lat, lon) faces the camera.
    static func facing(lat: Double, lon: Double) -> simd_quatf {
        simd_quatf(angle: Float(lon * .pi / 180), axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: Float(-lat * .pi / 180), axis: SIMD3(1, 0, 0))
    }

    static func facing(_ p: SIMD3<Float>) -> simd_quatf {
        let n = simd_normalize(p)
        return facing(lat: Double(asin(max(-1, min(1, n.y)))) * 180 / .pi, lon: Double(atan2(n.x, n.z)) * 180 / .pi)
    }

    static func globeArc(_ a: SaverFeedFile.Stop, _ b: SaverFeedFile.Stop, count: Int = 96) -> (Arc, Float) {
        let p = simd_normalize(onGlobe(lat: a.lat, lon: a.lon))
        let q = simd_normalize(onGlobe(lat: b.lat, lon: b.lon))
        let angle = acos(max(-1, min(1, simd_dot(p, q))))
        let height = min(0.22, 0.015 + angle * 0.11)
        var pts: [SIMD3<Float>] = []
        for i in 0...count {
            let t = Float(i) / Float(count)
            var v: SIMD3<Float>
            if angle < 1e-4 { v = p } else {
                v = (sin((1 - t) * angle) * p + sin(t * angle) * q) / sin(angle)
            }
            pts.append(simd_normalize(v) * (1.002 + height * sin(.pi * t)))
        }
        return (Arc(points: pts), angle)
    }

    /// On the flat map, the shorter way round (it may run past ±180°; the map repeats).
    static func mapArc(_ a: SaverFeedFile.Stop, _ b: SaverFeedFile.Stop, count: Int = 96) -> (Arc, Float) {
        let (g, angle) = globeArc(a, b, count: count)
        var pts: [SIMD3<Float>] = []
        var lastLon: Float?
        let height = min(0.35, 0.03 + angle * 0.18)
        for (i, v) in g.points.enumerated() {
            let n = simd_normalize(v)
            var lon = atan2(n.x, n.z)
            if let l = lastLon {
                while lon - l > .pi { lon -= 2 * .pi }
                while lon - l < -.pi { lon += 2 * .pi }
            }
            lastLon = lon
            let t = Float(i) / Float(count)
            pts.append(SIMD3(lon, asin(max(-1, min(1, n.y))), height * sin(.pi * t)))
        }
        return (Arc(points: pts), angle)
    }
}

// MARK: - The view

@objc(JetSetterSaverView)
final class JetSetterSaverView: ScreenSaverView {
    private var scene: SCNScene!
    private var sceneView: SCNView!
    private var orbit = SCNNode()
    private var cameraNode = SCNNode()
    private var routes: RouteRenderer!
    private let stage = NSView()
    private let caption = CaptionView()
    private var feed: SaverFeedFile?
    private var timer: Timer?
    private var started = false
    /// Globe or map, day or night, photos: set in the Options window.
    private var options = SaverOptions()
    private var flat: Bool { options.style == "map" }
    private var night: Bool { options.night }
    /// Lit as the sun lit the Earth when each flight flew.
    private var sunLit: Bool { options.time == "sun" }
    private var sunMaterials: [SCNMaterial] = []
    /// Toward the sun now, and while the camera moves to the next flight, from where to where.
    private var sunNow = Sun.direction(at: Date())
    private var sunMove: (from: SIMD3<Float>, to: SIMD3<Float>, start: CFTimeInterval, end: CFTimeInterval)?
    /// When the flight being flown took off and landed.
    private var flightTimes: (departs: Date, arrives: Date)?
    /// Close-ups of the airports on the current route, by code.
    private var details: [String: SCNNode] = [:]

    private enum Phase {
        case idle
        case moving(until: CFTimeInterval)
        case drawing(start: CFTimeInterval, duration: CFTimeInterval)
        case arrived(until: CFTimeInterval)
        case resting(until: CFTimeInterval)
    }
    private var phase: Phase = .idle
    private var route: SaverFeedFile.Route?
    private var visit: SaverFeedFile.Visit?
    private var arc: Arc?
    private var shown = Set<String>()
    private var cardLayers: [CALayer] = []
    /// Whether this flight's landing ping has gone off (as the plane reaches the pin).
    private var pinged = false
    /// Where this trip's photos go.
    private struct Slot { var center: CGPoint; var size: CGSize; var tilt: CGFloat }
    private var slots: [Slot] = []
    /// For now every trip's photos go in the row along the bottom (the quarters layout is off).
    private let bottomRowOnly = true
    private var feedDate: Date?
    /// The flight's photos, loaded while the camera moves, and when each one comes out.
    private var tripImages: [CGImage] = []
    private var cardTimes: [Double] = []
    private var dealt = 0
    private var routeAngle: Float = 0

    private var scale: CGFloat { max(0.35, bounds.height / 1000) }
    private static let pink = NSColor(red: 1.0, green: 0.36, blue: 0.62, alpha: 1)

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        animationTimeInterval = 1.0 / 30
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        feed = SaverFeedFile.load()
        feedDate = SaverFeedFile.modified
        // Before the Options window, these were set in the app and came with the feed.
        options = SaverOptions.exists ? SaverOptions.load()
            : SaverOptions(style: feed?.style ?? "globe", time: feed?.night == true ? "night" : "day")
        build()

        // macOS 14+ sometimes leaves the host running after the screen saver ends.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(willStop),
                                                            name: Notification.Name("com.apple.screensaver.willstop"), object: nil)
    }

    private func build() {
        let v = SCNView(frame: bounds, options: nil)
        v.autoresizingMask = [.width, .height]
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling4X
        v.rendersContinuously = true
        v.isPlaying = true
        scene = makeScene()
        v.scene = scene
        v.pointOfView = cameraNode
        addSubview(v)
        sceneView = v

        routes = RouteRenderer(orbit: orbit, camera: cameraNode, flat: flat, size: bounds.size, root: scene.rootNode)
        v.delegate = routes
        v.overlaySKScene = routes.overlay

        stage.frame = bounds
        stage.autoresizingMask = [.width, .height]
        stage.wantsLayer = true
        addSubview(stage)
        caption.alphaValue = 0
        addSubview(caption)

        if feed == nil || feed?.routes.isEmpty == true {
            caption.set(title: "Jet Setter",
                        lines: ["Open Jet Setter › Settings › Screen Saver to set this up."], scale: scale)
            layoutCaption()
            caption.alphaValue = 1
        }
    }

    /// New options from the Options window: a globe or map, day or night, takes a new
    /// scene; photos just come or stop from the next trip on.
    private func apply(_ new: SaverOptions) {
        let rebuild = new.style != options.style || new.time != options.time
        options = new
        guard rebuild else { return }
        let running = timer != nil
        timer?.invalidate()
        timer = nil
        sceneView.isPlaying = false
        sceneView.delegate = nil
        sceneView.overlaySKScene = nil
        subviews.forEach { $0.removeFromSuperview() }
        cardLayers.forEach { $0.removeFromSuperlayer() }
        cardLayers = []
        phase = .idle
        route = nil; visit = nil; arc = nil
        shown = []; details = [:]; slots = []; sunMaterials = []; sunMove = nil
        tripImages = []; cardTimes = []; dealt = 0; pinged = false
        orbit = SCNNode()
        cameraNode = SCNNode()
        caption.alphaValue = 0
        build()
        started = false
        if running { startAnimation() }
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    @objc private func willStop() { stopAnimation() }

    // MARK: Scene

    private func makeScene() -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = MilkyWay.faces()
        let earthImage = NSImage(contentsOf: SaverFeedFile.folder.appendingPathComponent("earth.jpg"))

        let camera = SCNCamera()
        camera.fieldOfView = 38
        camera.zNear = 0.01
        camera.zFar = 100
        cameraNode.camera = camera
        orbit.addChildNode(cameraNode)
        scene.rootNode.addChildNode(orbit)

        if flat {
            // The map three times side by side, so routes across the Pacific stay on it.
            for k in -1...1 {
                let plane = SCNPlane(width: 2 * .pi, height: .pi)
                let m = plane.firstMaterial!
                m.diffuse.contents = earthImage ?? NSColor(red: 0.1, green: 0.2, blue: 0.35, alpha: 1)
                m.lightingModel = .constant
                if night { m.shaderModifiers = [.surface: Self.nightShader] }
                if sunLit { lightBySun(m, flat: true) }
                let n = SCNNode(geometry: plane)
                n.position = SCNVector3(CGFloat(k) * 2 * .pi, 0, 0)
                scene.rootNode.addChildNode(n)
            }
            let dim = SCNNode(geometry: SCNPlane(width: 6 * .pi, height: .pi))
            dim.geometry?.firstMaterial?.diffuse.contents = NSColor.black.withAlphaComponent(0.18)
            dim.geometry?.firstMaterial?.lightingModel = .constant
            dim.position = SCNVector3(0, 0, 0.001)
            scene.rootNode.addChildNode(dim)
            cameraNode.position = SCNVector3(0, 0.3, 3.2)
        } else {
            let sphere = SCNSphere(radius: 1)
            sphere.segmentCount = 144
            let m = sphere.firstMaterial!
            m.diffuse.contents = earthImage ?? NSColor(red: 0.1, green: 0.25, blue: 0.45, alpha: 1)
            m.diffuse.mipFilter = .linear
            m.lightingModel = night ? .constant : .lambert
            if night { m.shaderModifiers = [.surface: Self.nightShader] }
            if sunLit { lightBySun(m, flat: false) }
            let earth = SCNNode(geometry: sphere)
            // As SceneKit wraps the texture, (0°, 0°) already faces +z.
            scene.rootNode.addChildNode(earth)

            // A thin blue glow at the edge.
            let halo = SCNSphere(radius: 1.03)
            halo.segmentCount = 96
            let h = halo.firstMaterial!
            h.lightingModel = .constant
            h.diffuse.contents = NSColor.black
            h.blendMode = .add
            h.writesToDepthBuffer = false
            h.shaderModifiers = [.fragment: """
                float f = 1.0 - abs(dot(normalize(_surface.view), normalize(_surface.normal)));
                f = pow(f, 2.6);
                _output.color = float4(0.35, 0.62, 1.0, 1.0) * f * \(night ? "0.55" : sunLit ? "1.0" : "1.3");
                """]
            scene.rootNode.addChildNode(SCNNode(geometry: halo))

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light!.type = .ambient
            ambient.light!.intensity = 380
            scene.rootNode.addChildNode(ambient)
            // Sunlight from over the viewer's shoulder, moving with the camera.
            let sun = SCNNode()
            sun.light = SCNLight()
            sun.light!.type = .directional
            sun.light!.intensity = 900
            sun.eulerAngles = SCNVector3(-0.35, -0.45, 0)
            cameraNode.addChildNode(sun)
            cameraNode.position = SCNVector3(0, 0, 3.6)
            orbit.simdOrientation = Earth.facing(lat: 30, lon: -40)
        }
        return scene
    }

    // MARK: Sunlight

    /// Has this picture of the Earth lit by the sun (see Sun.shader).
    private func lightBySun(_ m: SCNMaterial, flat: Bool) {
        m.lightingModel = .constant
        m.shaderModifiers = [.surface: Sun.shader]
        m.setValue(NSNumber(value: flat ? 1 : 0), forKey: "flatMap")
        m.setValue(NSValue(scnVector3: SCNVector3(sunNow)), forKey: "sunDir")
        sunMaterials.append(m)
    }

    /// The moment the flight's takeoff and landing, or a guess (midday where it
    /// left from, and about how long it would take) when its times aren't known.
    private func times(_ r: SaverFeedFile.Route, _ v: SaverFeedFile.Visit?) -> (departs: Date, arrives: Date) {
        if let d = v?.departs, let a = v?.arrives, a > d { return (d, a) }
        let day = v?.date ?? Date()
        let noonUTC = Calendar(identifier: .gregorian).startOfDay(for: day).addingTimeInterval(12 * 3600)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let start = cal.startOfDay(for: noonUTC).addingTimeInterval((12 - r.from.lon / 15) * 3600)
        let km = Double(acos(max(-1, min(1, simd_dot(Earth.onGlobe(lat: r.from.lat, lon: r.from.lon),
                                                      Earth.onGlobe(lat: r.to.lat, lon: r.to.lon)))))) * 6371
        return (start, start.addingTimeInterval(1800 + km / 820 * 3600))
    }

    /// Moves the sun along: toward the next takeoff's sun while the camera travels,
    /// then through the hours of the flight as the plane flies.
    private func updateSun(_ now: CFTimeInterval) {
        guard sunLit else { return }
        switch phase {
        case .moving:
            if let m = sunMove {
                let k = Float(min(1, max(0, (now - m.start) / max(0.01, m.end - m.start))))
                let e = k * k * (3 - 2 * k)
                let v = m.from * (1 - e) + m.to * e
                sunNow = simd_length(v) > 1e-4 ? simd_normalize(v) : m.to
            }
        case .drawing(let start, let duration):
            if let t = flightTimes {
                let p = min(1, max(0, (now - start) / duration))
                sunNow = Sun.direction(at: t.departs.addingTimeInterval(p * t.arrives.timeIntervalSince(t.departs)))
            }
        default:
            break
        }
        let v = NSValue(scnVector3: SCNVector3(sunNow))
        for m in sunMaterials { m.setValue(v, forKey: "sunDir") }
        routes.setSun(sunNow)
    }

    // MARK: Night

    /// Moonlight: the daytime picture, dim and blue.
    private static let nightShader = """
        float3 c = _surface.diffuse.rgb;
        float l = dot(c, float3(0.3, 0.55, 0.15));
        _surface.diffuse.rgb = float3(0.06 * c.r + 0.07 * l, 0.08 * c.g + 0.09 * l, 0.17 * c.b + 0.17 * l);
        """

    // MARK: Airport close-ups

    /// The same bounds Jet Setter used to make the close-up (AirportDetail in the app).
    private static func detailBounds(lat: Double, lon: Double) -> (north: Double, south: Double, west: Double, east: Double) {
        let c = min(78, max(-78, lat))
        let halfLon = 8.0 / cos(c * .pi / 180)
        return (c + 8, c - 8, lon - halfLon, lon + halfLon)
    }

    /// Shows the close-ups for these airports (fading the others away). `x` is where the
    /// airport sits on the flat map, which repeats side to side.
    private func showDetail(_ stops: [(SaverFeedFile.Stop, Float)]) {
        let wanted = Dictionary(stops.map { ($0.0.code, $0) }, uniquingKeysWith: { a, _ in a })
        for (code, node) in details where wanted[code] == nil || flat {
            node.runAction(.sequence([.fadeOut(duration: 0.8), .removeFromParentNode()]))
            details[code] = nil
        }
        let folder = SaverFeedFile.folder.appendingPathComponent("Detail", isDirectory: true)
        for (code, (stop, x)) in wanted where details[code] == nil {
            let url = folder.appendingPathComponent("\(code).jpg")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let holder = SCNNode()
            details[code] = holder
            scene.rootNode.addChildNode(holder)
            let isFlat = flat, isNight = night, isSun = sunLit
            DispatchQueue.global(qos: .userInitiated).async {
                guard let image = Self.fadedEdges(url) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.details[code] === holder else { return }
                    let node = Self.detailNode(stop, x: x, image: image, flat: isFlat, night: isNight)
                    if isSun, let m = node.geometry?.firstMaterial { self.lightBySun(m, flat: isFlat) }
                    node.opacity = 0
                    holder.addChildNode(node)
                    node.runAction(.fadeIn(duration: 0.6))
                }
            }
        }
    }

    /// The close-up with its edges faded out, so it blends into the Earth around it.
    private static func fadedEdges(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        func ramp(_ t: Double) -> Double {
            let u = min(1, max(0, t / 0.2))
            return u * u * (3 - 2 * u)
        }
        let rows = (0..<h).map { ramp(min(Double($0), Double(h - 1 - $0)) / Double(h)) }
        let cols = (0..<w).map { ramp(min(Double($0), Double(w - 1 - $0)) / Double(w)) }
        for y in 0..<h {
            for x in 0..<w {
                let a = rows[y] * cols[x]
                if a >= 1 { continue }
                let i = (y * w + x) * 4
                for k in 0..<4 { px[i + k] = UInt8(Double(px[i + k]) * a) }
            }
        }
        return ctx.makeImage()
    }

    private static func detailNode(_ s: SaverFeedFile.Stop, x: Float, image: CGImage, flat: Bool, night: Bool) -> SCNNode {
        let b = detailBounds(lat: s.lat, lon: s.lon)
        let m = SCNMaterial()
        m.diffuse.contents = image
        m.diffuse.mipFilter = .linear
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        m.lightingModel = (flat || night) ? .constant : .lambert
        if night { m.shaderModifiers = [.surface: nightShader] }
        let node: SCNNode
        if flat {
            let w = CGFloat((b.east - b.west) * .pi / 180), h = CGFloat((b.north - b.south) * .pi / 180)
            let plane = SCNPlane(width: w, height: h)
            plane.materials = [m]
            node = SCNNode(geometry: plane)
            let centerLon = Float((b.east + b.west) / 2 * .pi / 180), lonHere = Float(s.lon * .pi / 180)
            node.simdPosition = SIMD3(x + (centerLon - lonHere), Float((b.north + b.south) / 2 * .pi / 180), 0.0006)
        } else {
            let n = 48
            var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uv: [CGPoint] = [], idx: [Int32] = []
            for j in 0...n {
                let la = b.north - (b.north - b.south) * Double(j) / Double(n)
                for i in 0...n {
                    let lo = b.west + (b.east - b.west) * Double(i) / Double(n)
                    let p = Earth.onGlobe(lat: la, lon: lo)
                    verts.append(SCNVector3(CGFloat(p.x * 1.0006), CGFloat(p.y * 1.0006), CGFloat(p.z * 1.0006)))
                    norms.append(SCNVector3(CGFloat(p.x), CGFloat(p.y), CGFloat(p.z)))
                    uv.append(CGPoint(x: Double(i) / Double(n), y: Double(j) / Double(n)))
                }
            }
            for j in 0..<n {
                for i in 0..<n {
                    let a = Int32(j * (n + 1) + i), c = a + Int32(n + 1)
                    idx += [a, c, a + 1, a + 1, c, c + 1]
                }
            }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                          SCNGeometrySource(textureCoordinates: uv)],
                                elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            g.materials = [m]
            node = SCNNode(geometry: g)
        }
        node.renderingOrder = 5
        return node
    }

    /// Mouse and keys go to whoever hosts the screen saver.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutCaption()
    }

    /// Room for the camera notch: the screen's unsafe strip at the top, when this view
    /// fills that screen.
    private var topInset: CGFloat {
        guard let screen = window?.screen, abs(bounds.height - screen.frame.height) < 2 else { return 0 }
        return screen.safeAreaInsets.top
    }

    private func layoutCaption() {
        caption.setFrameOrigin(NSPoint(x: ((bounds.width - caption.frame.width) / 2).rounded(),
                                       y: (bounds.height - topInset - caption.frame.height - 24 * scale).rounded()))
    }

    // MARK: Running

    override func startAnimation() {
        super.startAnimation()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if !started {
            started = true
            phase = .resting(until: CACurrentMediaTime() + 1.0)
        }
    }

    override func stopAnimation() {
        super.stopAnimation()
        timer?.invalidate()
        timer = nil
    }

    /// The host may call this too; the timer does the work.
    override func animateOneFrame() {}

    override var hasConfigureSheet: Bool { true }

    private var optionsWindow: OptionsWindow?
    override var configureSheet: NSWindow? {
        let w = optionsWindow ?? OptionsWindow(options: options, feed: feed) { [weak self] in self?.apply($0) }
        w.show(options)
        optionsWindow = w
        return w
    }

    private func step() {
        guard let feed, !feed.routes.isEmpty else { return }
        let now = CACurrentMediaTime()
        updateSun(now)
        switch phase {
        case .idle:
            break
        case .resting(let until):
            if now >= until { next(feed) }
        case .moving(let until):
            if now >= until { beginDrawing(now) }
        case .drawing(let start, let duration):
            let p = min(1, (now - start) / duration)
            dealCards(p)
            // Ping the moment the plane's nose touches the pin, not when it comes to rest.
            if !pinged, p > 0.5, let h = routes.head, let e = routes.end,
               hypot(h.x - e.x, h.y - e.y) < 7 * scale {
                pinged = true
                routes.ping()
            }
            if p >= 1 { land(now) }
        case .arrived(let until):
            if now >= until { finish(now) }
        }
    }


    // MARK: Picking a route

    private func next(_ current: SaverFeedFile) {
        clearCards()
        // Jet Setter may have picked new photos since this started.
        var feed = current
        if let d = SaverFeedFile.modified, d != feedDate, let fresh = SaverFeedFile.load(), !fresh.routes.isEmpty {
            feedDate = d
            var f = fresh
            f.style = current.style   // the scene was built for these
            f.night = current.night
            self.feed = f
            feed = f
        }
        var pool = feed.routes.filter { !shown.contains(key($0)) }
        if pool.isEmpty {
            shown.removeAll()   // every route flown: start over, keeping the lines drawn
            pool = feed.routes
        }
        // Carry on from where the last flight landed when a route leaves from there;
        // otherwise start somewhere new.
        let onward = pool.filter { $0.from.code == route?.to.code }
        guard let r = weighted(onward.isEmpty ? pool : onward, { $0.weight }) else { return }
        shown.insert(key(r))
        route = r
        visit = weighted(r.visits) { $0.weight * ($0.photos.isEmpty ? 1 : 2) }
        let t = times(r, visit)
        flightTimes = t

        let travel: Double
        if flat {
            var (a, angle) = Earth.mapArc(r.from, r.to)
            // Keep the camera within one copy of the map, the near way round.
            let mid = (a.points.first!.x + a.points.last!.x) / 2
            let camX = Float(cameraNode.position.x)
            let shift = (round((camX - mid) / (2 * .pi))) * 2 * .pi
            a.points = a.points.map { SIMD3($0.x + shift, $0.y, $0.z) }
            arc = a
            routeAngle = angle
            let s0 = a.points[0]
            travel = fly(to: nil, camera: SCNVector3(CGFloat(s0.x), CGFloat(s0.y), CGFloat(followDistance(0))), looking: s0)
            routes.prepare(a, angle: angle, from: r.from.city, to: r.to.city, after: travel)
            showDetail([(r.from, a.points.first!.x), (r.to, a.points.last!.x)])
        } else {
            let (a, angle) = Earth.globeArc(r.from, r.to)
            arc = a
            routeAngle = angle
            travel = fly(to: Earth.facing(a.points[0]), camera: SCNVector3(0, 0, CGFloat(followDistance(0))), looking: a.points[0])
            routes.prepare(a, angle: angle, from: r.from.city, to: r.to.city, after: travel)
            showDetail([(r.from, 0), (r.to, 0)])
        }
        caption.animator().alphaValue = 0
        loadTripImages()
        let now = CACurrentMediaTime()
        sunMove = (sunNow, Sun.direction(at: t.departs), now, now + travel)
        phase = .moving(until: now + travel + 0.1)
    }

    /// Moves the camera to the next takeoff. If that city is off screen, it rises up
    /// first, high enough to show both places, and comes back down over it. Returns how
    /// long that takes.
    private func fly(to orientation: simd_quatf?, camera target: SCNVector3, looking point: SIMD3<Float>) -> Double {
        let p = sceneView.projectPoint(SCNVector3(point.x, point.y, point.z))
        let inset = bounds.insetBy(dx: bounds.width * 0.08, dy: bounds.height * 0.08)
        let facingUs = flat || simd_dot(point, cameraNode.presentation.simdWorldPosition) > 1
        let visible = facingUs && p.z > 0 && p.z < 1 && inset.contains(CGPoint(x: p.x, y: p.y))

        let q0 = orbit.presentation.simdOrientation
        let c0 = cameraNode.presentation.position
        if visible {
            routes.travel(from: q0, c0, to: orientation, target, rise: 0, duration: 2.2)
            return 2.2
        }
        // Up and over: high enough at the halfway point to see from here to there.
        let rise: Double
        if let orientation {
            let turn = Double(2 * acos(min(1, abs(simd_dot(q0.vector, orientation.vector)))))
            rise = 1.4 + min(2.6, 0.5 + turn * 1.9) - Double(max(c0.z, target.z))
        } else {
            let dx = Double(target.x - c0.x), dy = Double(target.y - c0.y)
            rise = 0.6 + min(2.4, 0.3 + (dx * dx + dy * dy).squareRoot() * 0.75) - Double(max(c0.z, target.z))
        }
        let duration = 3.4 + min(1.2, max(0, rise) * 0.35)
        routes.travel(from: q0, c0, to: orientation, target, rise: max(0, rise), duration: duration)
        return duration
    }

    // MARK: Following the plane

    /// Close in, pulling back a little mid-way on long flights to show more of the way.
    private func followDistance(_ progress: Double) -> Double {
        RouteRenderer.followDistance(progress, angle: routeAngle, flat: flat)
    }

    // MARK: Photos

    private func loadTripImages() {
        tripImages = []
        dealt = 0
        slots = []
        // Favourites first (a random few if there are more than fit), then the others.
        let photos = visit?.photos ?? []
        let favourites = Set(visit?.favourites ?? [])
        let ordered = photos.filter { favourites.contains($0) }.shuffled() + photos.filter { !favourites.contains($0) }.shuffled()
        let names = Array(ordered.prefix(isPreview || !options.photos ? 0 : 4)).shuffled()
        cardTimes = names.indices.map { 0.22 + 0.6 * Double($0) / Double(max(1, names.count - 1)) }
        guard !names.isEmpty else { return }
        let folder = SaverFeedFile.folder.appendingPathComponent("Photos", isDirectory: true)
        let key = route.map(key)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let images: [CGImage] = names.compactMap { n in
                guard let src = CGImageSourceCreateWithURL(folder.appendingPathComponent(n) as CFURL, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(src, 0, nil)
            }
            DispatchQueue.main.async {
                guard let self, self.route.map(self.key) == key else { return }
                self.tripImages = images
            }
        }
    }

    /// Photos come out of the plane one by one as it flies.
    private func dealCards(_ p: Double) {
        if slots.isEmpty, !tripImages.isEmpty { slots = planSlots(tripImages) }
        while dealt < tripImages.count, dealt < cardTimes.count, dealt < slots.count, p >= cardTimes[dealt] {
            let origin = routes.head ?? CGPoint(x: bounds.midX, y: bounds.midY)
            addCard(tripImages[dealt], slot: slots[dealt], origin: origin)
            dealt += 1
        }
    }

    /// Where each photo goes, picked at random between two layouts: a centered, evenly
    /// spaced row along the bottom, or one photo to a quarter of the screen. Either way
    /// they never overlap, and they keep clear of the plane (mid-screen) and the caption.
    private func planSlots(_ images: [CGImage]) -> [Slot] {
        let border = 4 * scale
        let aspects = images.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) }
        if bottomRowOnly || Bool.random() {
            // The same space between the photos as between them and the screen's sides,
            // with each tilted up to 6°. They shrink if needed so tilted photos stay apart.
            let n = CGFloat(images.count)
            let maxTilt: CGFloat = 6 * .pi / 180
            let sum = aspects.reduce(0, +)
            let minGap = { (h: CGFloat) in h * 0.12 + 24 * self.scale }
            var h = bounds.height * 0.25
            if bounds.width - sum * h - 2 * border * n < minGap(h) * (n + 1) {
                h = (bounds.width - 2 * border * n - (n + 1) * 24 * scale) / (sum + 0.12 * (n + 1))
            }
            let widths = aspects.map { h * $0 + 2 * border }
            let gap = (bounds.width - widths.reduce(0, +)) / (n + 1)
            let y = 62 * scale + h / 2 + border + 0.055 * (widths.max() ?? 0)
            var x = gap
            return widths.map { w in
                defer { x += w + gap }
                return Slot(center: CGPoint(x: x + w / 2, y: y), size: CGSize(width: w - 2 * border, height: h),
                            tilt: .random(in: -maxTilt...maxTilt))
            }
        }
        let quarters: [(CGFloat, CGFloat)] = [(0.22, 0.72), (0.78, 0.72), (0.22, 0.26), (0.78, 0.26)].shuffled()
        return aspects.indices.prefix(4).map { i in
            var h = bounds.height * 0.32, w = h * aspects[i]
            if w > bounds.width * 0.28 { w = bounds.width * 0.28; h = w / aspects[i] }
            let (fx, fy) = quarters[i]
            let c = CGPoint(x: bounds.width * fx + CGFloat.random(in: -0.015...0.015) * bounds.width,
                            y: bounds.height * fy + CGFloat.random(in: -0.015...0.015) * bounds.height)
            return Slot(center: c, size: CGSize(width: w, height: h), tilt: .random(in: -0.06...0.06))
        }
    }

    private func key(_ r: SaverFeedFile.Route) -> String { "\(r.from.code)-\(r.to.code)" }

    private func weighted<T>(_ items: [T], _ w: (T) -> Double) -> T? {
        let total = items.reduce(0) { $0 + max(0.01, w($1)) }
        guard total > 0 else { return items.first }
        var x = Double.random(in: 0..<total)
        for i in items {
            x -= max(0.01, w(i))
            if x < 0 { return i }
        }
        return items.last
    }

    // MARK: Flying

    private func beginDrawing(_ now: CFTimeInterval) {
        guard let r = route else { return }
        let km = Double(acos(max(-1, min(1, simd_dot(simd_normalize(Earth.onGlobe(lat: r.from.lat, lon: r.from.lon)),
                                                     simd_normalize(Earth.onGlobe(lat: r.to.lat, lon: r.to.lon))))))) * 6371
        let duration = min(11, max(5, 4 + km / 1400))

        var lines: [String] = []
        if let v = visit {
            let when = v.date.formatted(.dateTime.month(.wide).year())
            lines.append(when)
        }
        caption.set(title: "\(r.from.code) → \(r.to.code)", lines: lines, scale: scale)
        layoutCaption()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.8; caption.animator().alphaValue = 1 }
        routes.begin(at: now, duration: duration, scale: scale)
        pinged = false
        phase = .drawing(start: now, duration: duration)
    }

    private func land(_ now: CFTimeInterval) {
        guard arc != nil else { return }
        routes.land()
        arc = nil
        if !pinged { routes.ping() }
        pinged = true
        // Linger a moment on the photos, then on to the next trip.
        phase = .arrived(until: now + (cardLayers.isEmpty ? 1.2 : 2.6))
    }

    private func addCard(_ img: CGImage, slot: Slot, origin: CGPoint) {
        let w = slot.size.width, hh = slot.size.height
        let border = 4 * scale

        let card = CALayer()
        card.bounds = CGRect(x: 0, y: 0, width: w + 2 * border, height: hh + 2 * border)
        card.backgroundColor = NSColor(white: 0.97, alpha: 1).cgColor
        card.cornerRadius = 4 * scale
        card.shadowColor = NSColor.black.cgColor
        card.shadowOpacity = 0.55
        card.shadowRadius = 18 * scale
        card.shadowOffset = CGSize(width: 0, height: -6 * scale)
        let photo = CALayer()
        photo.frame = CGRect(x: border, y: border, width: w, height: hh)
        photo.contents = img
        photo.contentsGravity = .resizeAspectFill
        photo.masksToBounds = true
        photo.cornerRadius = 2 * scale
        card.addSublayer(photo)

        let target = slot.center
        let tilt = slot.tilt
        card.position = target
        card.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
        card.opacity = 0
        stage.layer?.addSublayer(card)
        cardLayers.append(card)

        let delay = CACurrentMediaTime()
        let fly = CABasicAnimation(keyPath: "position")
        fly.fromValue = NSValue(point: origin)
        fly.toValue = NSValue(point: target)
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = CATransform3DScale(CATransform3DMakeRotation(tilt * 3, 0, 0, 1), 0.05, 0.05, 1)
        grow.toValue = CATransform3DMakeRotation(tilt, 0, 0, 1)
        let show = CABasicAnimation(keyPath: "opacity")
        show.fromValue = 0
        show.toValue = 1
        let arrive = CAAnimationGroup()
        arrive.animations = [fly, grow, show]
        arrive.duration = 1.1
        arrive.beginTime = delay
        arrive.fillMode = .backwards
        arrive.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
        card.opacity = 1
        card.add(arrive, forKey: "arrive")

        // A slow drift while it's up.
        let drift = CABasicAnimation(keyPath: "transform")
        drift.fromValue = CATransform3DMakeRotation(tilt, 0, 0, 1)
        drift.toValue = CATransform3DScale(CATransform3DMakeRotation(tilt * 0.6, 0, 0, 1), 1.03, 1.03, 1)
        drift.beginTime = delay + 1.1
        drift.duration = 12
        drift.fillMode = .forwards
        drift.isRemovedOnCompletion = false
        card.add(drift, forKey: "drift")
    }

    /// The last trip's photos fade away as the camera sets off for the next one.
    private func clearCards() {
        let cards = cardLayers
        cardLayers.removeAll()
        guard !cards.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.8)
        CATransaction.setCompletionBlock { cards.forEach { $0.removeFromSuperlayer() } }
        cards.forEach { $0.opacity = 0 }
        CATransaction.commit()
    }

    private func finish(_ now: CFTimeInterval) {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.8; caption.animator().alphaValue = 0 }
        tripImages = []
        phase = .resting(until: now + 0.3)
    }

}

// MARK: - Routes, drawn in step with the globe

/// Moves the camera with the plane and draws the routes, once per frame on SceneKit's
/// render thread, so the lines, the plane and the globe always move together.
final class RouteRenderer: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    let overlay: SKScene
    private let orbit: SCNNode
    private let cameraNode: SCNNode
    private let flat: Bool

    private let lock = NSLock()
    /// Toward the sun when the Earth is lit as it was (nil otherwise): no shadow at night.
    private let sunLock = NSLock()
    private var sunToward: SIMD3<Float>?
    func setSun(_ d: SIMD3<Float>?) { sunLock.lock(); sunToward = d; sunLock.unlock() }
    private var flown: [Arc] = []
    private var arc: Arc?
    private var angle: Float = 0
    private var start: CFTimeInterval = 0
    private var duration: CFTimeInterval = 1
    private var drawing = false
    private var scale: CGFloat = 1
    private var lastHead: CGPoint?
    private var lastEnd: CGPoint?
    private var pingAt: (point: SIMD3<Float>, since: CFTimeInterval)?
    private let pingRing = SKShapeNode(circleOfRadius: 9)
    /// The route whose ends are labelled (it stays labelled after landing).
    private var labelArc: Arc?
    private var labelDelay: Double = 1.2
    /// Moving the camera between routes.
    private var trip: (q0: simd_quatf, c0: SCNVector3, q1: simd_quatf?, c1: SCNVector3, rise: Double,
                       start: CFTimeInterval, duration: Double)?
    /// The route just landed, its glow fading.
    private var fading: (arc: Arc, since: CFTimeInterval)?

    private let flownNode = SKShapeNode()
    /// The trail: layers from a wide soft glow to a white-hot core, each brightening
    /// from the origin (never quite out) to the plane.
    private static let layers: [(width: CGFloat, alpha: CGFloat, white: Bool)] = [
        (44, 0.07, false), (36, 0.09, false), (29, 0.11, false), (23, 0.13, false), (18, 0.15, false),
        (13.5, 0.18, false), (9.5, 0.22, false), (6.5, 0.3, false), (3.8, 0.9, false), (1.5, 0.95, true),
    ]
    private var trail: [SKShapeNode] = []
    /// Brightens along the way from the origin (u_a, never quite out) to the plane (u_b).
    /// A filled outline rather than a stroke: SpriteKit draws strokes as segments that
    /// overlap where they meet, and with additive glow each overlap shows as a bright tick.
    private static func fadeShader() -> SKShader {
        let sh = SKShader(source: """
            void main() {
                vec2 p = mix(u_min, u_max, v_tex_coord);
                vec2 d = u_b - u_a;
                float t = clamp(dot(p - u_a, d) / max(dot(d, d), 1.0), 0.0, 1.0);
                gl_FragColor = SKDefaultShading() * (0.28 + 0.72 * pow(t, 1.6));
            }
            """)
        sh.uniforms = ["u_a", "u_b", "u_min", "u_max"].map { SKUniform(name: $0, vectorFloat2: .zero) }
        return sh
    }
    private var startDot = SKShapeNode(circleOfRadius: 4.5)
    private var endDot = SKShapeNode(circleOfRadius: 4.5)
    private var fromLabel = PlaceLabel()
    private var toLabel = PlaceLabel()
    private var names: (from: String, to: String)?
    private var shownNames: (from: String, to: String)?
    private let plane = SKNode()
    /// A soft shadow on the ground, farther from the plane the higher it flies.
    /// The plane's shadow, on the Earth itself: the 2D overlay can only add light, not darken.
    private let shadowNode = SCNNode(geometry: SCNPlane(width: 1, height: 1))
    private let planeBody = SKSpriteNode()
    private var looks: [FourEngineIcon.Engines: Look] = [:]
    /// Which plane this route gets, and which is showing.
    private var wantKind = FourEngineIcon.Engines.four
    private var shownKind = FourEngineIcon.Engines.four

    init(orbit: SCNNode, camera: SCNNode, flat: Bool, size: CGSize, root: SCNNode) {
        self.orbit = orbit
        self.cameraNode = camera
        self.flat = flat
        overlay = SKScene(size: size)
        overlay.scaleMode = .resizeFill
        overlay.backgroundColor = .clear
        overlay.anchorPoint = .zero
        super.init()
        let pinkRing = NSColor(red: 1.0, green: 0.36, blue: 0.62, alpha: 1)
        pingRing.fillColor = pinkRing.withAlphaComponent(0.35)
        pingRing.strokeColor = pinkRing
        pingRing.lineWidth = 2
        pingRing.isAntialiased = true
        pingRing.isHidden = true
        pingRing.zPosition = 5
        overlay.addChild(pingRing)
        let pink = NSColor(red: 1.0, green: 0.36, blue: 0.62, alpha: 1)
        flownNode.strokeColor = pink.withAlphaComponent(0.62)
        flownNode.lineCap = .round
        flownNode.lineJoin = .round
        overlay.addChild(flownNode)
        trail = Self.layers.map { l in
            let n = SKShapeNode()
            n.fillColor = (l.white ? NSColor.white : pink).withAlphaComponent(l.alpha)
            n.strokeColor = .clear
            n.lineWidth = 0
            n.blendMode = .add
            n.fillShader = Self.fadeShader()
            overlay.addChild(n)
            return n
        }
        let bead = Self.beadTexture()
        for d in [startDot, endDot] {
            d.fillColor = .white
            d.fillTexture = bead
            d.strokeColor = NSColor(white: 0.55, alpha: 0.6)
            d.lineWidth = 0.6
            // A soft shadow just below, so the pin sits on the map.
            let shade = SKShapeNode(circleOfRadius: 4.3)
            shade.fillColor = NSColor.black.withAlphaComponent(0.45)
            shade.strokeColor = NSColor.black.withAlphaComponent(0.18)
            shade.glowWidth = 2
            shade.position = CGPoint(x: 0.6, y: -1.4)
            shade.zPosition = -1
            d.addChild(shade)
            d.isHidden = true
            overlay.addChild(d)
        }
        for l in [fromLabel, toLabel] {
            l.alpha = 0
            overlay.addChild(l)
        }
        // Jet Setter's menu bar plane (and its twin and regional siblings), drawn large so
        // they stay crisp, each with a soft shadow.
        for kind in [FourEngineIcon.Engines.four, .two, .tail] {
            if let look = Self.planeLook(kind) { looks[kind] = look }
        }
        if let look = looks[.four] {
            planeBody.texture = look.plane
            planeBody.size = look.size
            shadowMaterial(look)
        }
        plane.addChild(planeBody)
        let m = shadowNode.geometry!.firstMaterial!
        m.lightingModel = .constant
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = false
        m.isDoubleSided = true
        shadowNode.renderingOrder = 20
        shadowNode.isHidden = true
        root.addChildNode(shadowNode)
        overlay.addChild(plane)
        startDot.isHidden = true
        plane.isHidden = true
    }

    /// Jet Setter's menu bar plane (FourEngineIcon, shared with the app), as a
    /// high-resolution texture pointing right; and its width over height.
    struct Look { var plane: SKTexture; var shadow: CGImage; var size: CGSize; var shadowSize: CGSize }

    private func shadowMaterial(_ look: Look) {
        shadowNode.geometry?.firstMaterial?.diffuse.contents = look.shadow
        shadowNode.geometry?.firstMaterial?.diffuse.mipFilter = .linear
    }

    private static func planeLook(_ kind: FourEngineIcon.Engines) -> Look? {
        guard let cg = planeImage(.white, kind), let soft = shadowImage(kind) else { return nil }
        let size = CGSize(width: 34, height: 34 * CGFloat(cg.height) / CGFloat(cg.width))
        let scale = size.width / CGFloat(cg.width)
        func texture(_ i: CGImage) -> SKTexture {
            let t = SKTexture(cgImage: i)
            t.usesMipmaps = true
            t.filteringMode = .linear
            return t
        }
        return Look(plane: texture(cg), shadow: soft, size: size,
                    shadowSize: CGSize(width: CGFloat(soft.width) * scale, height: CGFloat(soft.height) * scale))
    }

    /// The plane blurred, for its shadow, with room around it for the blur. Made with a
    /// Core Graphics shadow, cast from a copy of the plane drawn beside it.
    private static func shadowImage(_ kind: FourEngineIcon.Engines) -> CGImage? {
        guard let cg = planeImage(.black, kind) else { return nil }
        let pad = Int(Double(cg.width) * 0.12)
        let w = cg.width + 2 * pad, h = cg.height + 2 * pad
        // Twice as wide: the plane on the right half, its shadow cast onto the left half.
        guard let ctx = CGContext(data: nil, width: 2 * w, height: h, bitsPerComponent: 8, bytesPerRow: 2 * w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let away = CGFloat(w)
        ctx.setShadow(offset: CGSize(width: -away, height: 0), blur: CGFloat(pad) * 0.8,
                      color: NSColor.black.cgColor)
        ctx.draw(cg, in: CGRect(x: CGFloat(pad) + away, y: CGFloat(pad), width: CGFloat(cg.width), height: CGFloat(cg.height)))
        // Copied into an image of its own: SpriteKit drew a cropped image (whose rows are
        // still the full canvas's width) as nothing.
        guard let both = ctx.makeImage(),
              let out = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        out.draw(both, in: CGRect(x: 0, y: 0, width: 2 * w, height: h))
        return out.makeImage()
    }

    /// A pin's face: lit from the upper left like a small glossy bead.
    private static func beadTexture() -> SKTexture {
        let n = 64
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let comps: [CGFloat] = [1, 1, 1, 1,  0.93, 0.94, 0.96, 1,  0.68, 0.7, 0.75, 1]
        let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: comps, locations: [0, 0.35, 1], count: 3)!
        let c = CGFloat(n) / 2
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: c * 0.7, y: c * 1.3), startRadius: 0,
                               endCenter: CGPoint(x: c, y: c), endRadius: c, options: [.drawsAfterEndLocation])
        let t = SKTexture(cgImage: ctx.makeImage()!)
        t.filteringMode = .linear
        return t
    }

    private static func planeImage(_ color: NSColor, _ kind: FourEngineIcon.Engines) -> CGImage? {
        let icon = FourEngineIcon.image(pointSize: 128, weight: .regular, engines: kind)
        let px = 4.0
        let w = Int(icon.size.width * px), h = Int(icon.size.height * px)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        icon.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        // The icon is a template: paint it.
        color.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill(using: .sourceIn)
        NSGraphicsContext.restoreGraphicsState()
        if color == .white {
            // A little depth: brightest along the fuselage, shading off toward the wingtips
            // and a touch darker on the side away from the light.
            ctx.saveGState()
            ctx.setBlendMode(.sourceAtop)
            let stops: [CGFloat] = [0.70, 0.70, 0.70, 1,  1, 1, 1, 1,  0.84, 0.84, 0.86, 1]
            if let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: stops,
                                  locations: [0, 0.5, 1], count: 3) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: h), options: [])
            }
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    // Called on the main thread.

    func prepare(_ a: Arc, angle: Float, from: String, to: String, after delay: Double) {
        lock.lock(); defer { lock.unlock() }
        names = (from, to)
        labelDelay = delay
        labelArc = a
        // Long haul: four engines. Medium: a twin. Short hops: a regional jet.
        let miles = Double(angle) * 3958.8
        wantKind = miles > 4000 ? .four : miles > 1000 ? .two : .tail
        arc = a
        self.angle = angle
        drawing = false
    }

    func begin(at start: CFTimeInterval, duration: CFTimeInterval, scale: CGFloat) {
        lock.lock(); defer { lock.unlock() }
        trip = nil
        self.start = start
        self.duration = duration
        self.scale = scale
        lastHead = nil
        drawing = true
    }

    func travel(from q0: simd_quatf, _ c0: SCNVector3, to q1: simd_quatf?, _ c1: SCNVector3, rise: Double, duration: Double) {
        lock.lock(); defer { lock.unlock() }
        trip = (q0, c0, q1, c1, rise, CACurrentMediaTime(), duration)
    }

    /// The landing ping: a ring that spreads from the destination's pin, and stays on it
    /// while the camera settles.
    func ping() {
        lock.lock(); defer { lock.unlock() }
        guard let at = labelArc?.points.last else { return }
        pingAt = (at, CACurrentMediaTime())
    }

    func land() {
        lock.lock(); defer { lock.unlock() }
        if let a = arc {
            flown.append(a)
            fading = (a, CACurrentMediaTime())
        }
        arc = nil
        drawing = false
    }

    /// Where the plane was last drawn, in view points.
    var head: CGPoint? {
        lock.lock(); defer { lock.unlock() }
        return lastHead
    }

    /// The destination's pin on screen, while it's on screen.
    var end: CGPoint? {
        lock.lock(); defer { lock.unlock() }
        return lastEnd
    }

    // Shared with the view.

    static func ease(_ t: Double) -> Double { t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2 }

    /// Low at takeoff, climbing to the highest point halfway, and back down for the landing.
    /// Longer flights climb higher, so more of the way shows at the top.
    static func followDistance(_ progress: Double, angle: Float, flat: Bool) -> Double {
        let a = Double(angle)
        let rise = sin(.pi * max(0, min(1, progress)))
        let climb = rise * rise * (3 - 2 * rise)   // gentle at the start and the top
        return flat ? 0.36 + climb * min(1.9, 0.08 + a * 1.6)
                    : 1.2 + climb * min(2.5, 0.06 + a * 2.0)
    }

    static func headPoint(_ a: Arc, _ progress: Double) -> SIMD3<Float> {
        let f = max(0, min(1, progress)) * Double(a.points.count - 1)
        let i = min(Int(f), a.points.count - 2), t = Float(f - Double(i))
        return a.points[i] + (a.points[i + 1] - a.points[i]) * t
    }

    // Render thread.

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        let a = arc, on = drawing, s = start, d = duration, ang = angle, move = trip
        lock.unlock()
        if !on, let m = move {
            // The same easing as a flight: gentle away, gentle over the top, gentle in.
            let t = min(1, (CACurrentMediaTime() - m.start) / m.duration)
            let p = Self.ease(t)
            let r = sin(.pi * t)
            let up = m.rise * r * r * (3 - 2 * r)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(p) }
            if let q1 = m.q1 { orbit.simdOrientation = simd_slerp(m.q0, q1, Float(p)) }
            cameraNode.position = SCNVector3(mix(m.c0.x, m.c1.x), mix(m.c0.y, m.c1.y), mix(m.c0.z, m.c1.z) + CGFloat(up))
            if t >= 1 {
                lock.lock()
                if trip?.start == m.start { trip = nil }
                lock.unlock()
            }
            return
        }
        guard on, let a, a.points.count > 1 else { return }
        let p = Self.ease(min(1, (CACurrentMediaTime() - s) / d))
        let h = Self.headPoint(a, p)
        let dist = CGFloat(Self.followDistance(p, angle: ang, flat: flat))
        if flat {
            cameraNode.position = SCNVector3(CGFloat(h.x), CGFloat(h.y), dist)
        } else {
            orbit.simdOrientation = Earth.facing(h)
            cameraNode.position = SCNVector3(0, 0, dist)
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, didApplyAnimationsAtTime time: TimeInterval) {
        lock.lock()
        let routes = flown, a = arc, on = drawing, s = start, d = duration, sc = scale
        let ends = labelArc, wantNames = names, wait = labelDelay, fade = fading, kind = wantKind
        let ping = pingAt
        lock.unlock()
        if kind != shownKind, on, let look = looks[kind] {
            shownKind = kind
            planeBody.texture = look.plane
            planeBody.size = look.size
            shadowMaterial(look)
        }

        let size = overlay.size
        guard size.width > 0, let camera = cameraNode.camera else { return }
        let pov = cameraNode.presentation.simdWorldTransform
        let proj = simd_float4x4(camera.projectionTransform(withViewportSize: size))
        let m = proj * pov.inverse
        let cam = SIMD3(pov.columns.3.x, pov.columns.3.y, pov.columns.3.z)
        let flatMap = flat
        func screen(_ p: SIMD3<Float>) -> CGPoint? {
            if !flatMap, simd_dot(p, cam) < simd_length_squared(p) * 0.995 + 0.005 { return nil }
            let c = m * SIMD4(p, 1)
            guard c.w > 0.0001 else { return nil }
            return CGPoint(x: CGFloat((c.x / c.w + 1) / 2) * size.width, y: CGFloat((c.y / c.w + 1) / 2) * size.height)
        }

        let offsets: [Float] = flat ? [-2 * .pi, 0, 2 * .pi] : [0]
        let fp = CGMutablePath()
        for r in routes {
            for o in offsets {
                Self.add(r.points.map { screen(SIMD3($0.x + o, $0.y, $0.z)) }, to: fp)
            }
        }
        flownNode.path = fp
        flownNode.lineWidth = 2.2 * sc

        // The two cities' names.
        if let w = wantNames, shownNames == nil || shownNames! != w {
            // Leaving from where the last flight landed: that city's label and pin stay
            // put (now as the departure), and only the new destination's fade in.
            let carryOn = shownNames?.to == w.from && toLabel.alpha > 0
            shownNames = w
            if carryOn {
                swap(&fromLabel, &toLabel)
                swap(&startDot, &endDot)
                fromLabel.keepSide = true
            } else {
                fromLabel.removeAllActions()
                fromLabel.alpha = 0
                fromLabel.set(w.from, scale: sc)
                fromLabel.run(.sequence([.wait(forDuration: max(0.2, wait - 0.9)), .fadeIn(withDuration: 0.8)]))
            }
            toLabel.removeAllActions()
            toLabel.alpha = 0
            toLabel.set(w.to, scale: sc)
            toLabel.run(.sequence([.wait(forDuration: max(0.6, wait - 0.3)), .fadeIn(withDuration: 0.8)]))
        }
        if let e = ends {
            let k = min(8, e.points.count - 1)
            for (label, dot, point, along) in [(fromLabel, startDot, e.points.first!, e.points[k]),
                                               (toLabel, endDot, e.points.last!, e.points[e.points.count - 1 - k])] {
                if let q = screen(point), q.x > 0, q.y > 0, q.x < size.width, q.y < size.height {
                    label.position = q
                    label.isHidden = false
                    label.place(in: size, awayFrom: screen(along), scale: sc)
                    dot.position = q
                    dot.setScale(sc)
                    dot.isHidden = false
                    dot.alpha = label.alpha
                    if dot === endDot { lock.lock(); lastEnd = q; lock.unlock() }
                } else {
                    label.isHidden = true
                    dot.isHidden = true
                    if dot === endDot { lock.lock(); lastEnd = nil; lock.unlock() }
                }
            }
        }

        // The ping grows and fades over 1.6 s, following the pin.
        if let ping, case let el = CACurrentMediaTime() - ping.since, el < 1.6, let q = screen(ping.point) {
            let k = CGFloat(1 - pow(1 - el / 1.6, 3))          // ease out
            pingRing.position = q
            pingRing.setScale(sc * (0.3 + 2.9 * k))
            pingRing.alpha = 1 - k
            pingRing.isHidden = false
        } else {
            pingRing.isHidden = true
        }

        guard on, let a, a.points.count > 1 else {
            // Just landed: the glow fades into the thin line left behind.
            let el = fade.map { CACurrentMediaTime() - $0.since } ?? 99
            if let fade, el < 1.8 {
                let k = 1 - el / 1.8
                let pts = fade.arc.points.map(screen)
                let cp = CGMutablePath()
                Self.add(pts, to: cp)
                if let a = pts.compactMap({ $0 }).first, let b = pts.compactMap({ $0 }).last {
                    drawTrail(cp, from: a, to: b, scale: sc)
                }
                for n in trail { n.alpha = CGFloat(k * k * (3 - 2 * k)) }
                plane.alpha = CGFloat(max(0, 1 - el / 0.7))
                plane.isHidden = plane.alpha <= 0
                let end = fade.arc.points.last!, before = fade.arc.points[fade.arc.points.count - 2]
                placeShadow(end, end - before, wide: plane.xScale, alpha: plane.alpha, screen: screen)
            } else {
                for n in trail { n.path = nil }
                plane.isHidden = true
                shadowNode.isHidden = true
            }
            return
        }
        for n in trail { n.alpha = 1 }
        plane.alpha = 1
        let p = Self.ease(min(1, (CACurrentMediaTime() - s) / d))
        let pts = a.points.map(screen)
        let f = p * Double(pts.count - 1)
        let cp = CGMutablePath()
        Self.add(pts, upTo: f, to: cp)
        if let a = pts.compactMap({ $0 }).first {
            drawTrail(cp, from: a, to: cp.isEmpty ? a : cp.currentPoint, scale: sc)
        }

        // The plane points along the route: toward where it'll be a moment from now.
        let ahead = min(1, p + 0.01), behind = max(0, p - 0.01)
        if let h = screen(Self.headPoint(a, p)), let n = screen(Self.headPoint(a, ahead)), let b = screen(Self.headPoint(a, behind)) {
            plane.position = h
            plane.zRotation = atan2(n.y - b.y, n.x - b.x)
            // Small on the ground, full size in the air.
            func smooth(_ x: Double) -> Double { let u = max(0, min(1, x)); return u * u * (3 - 2 * u) }
            let grow = smooth(p / 0.14) * smooth((1 - p) / 0.14)
            plane.setScale(sc * CGFloat(0.4 + 0.6 * grow))
            plane.isHidden = false
            lock.lock(); lastHead = h; lock.unlock()
            placeShadow(Self.headPoint(a, p), Self.headPoint(a, ahead) - Self.headPoint(a, behind),
                        wide: plane.xScale, alpha: 1, screen: screen)
        } else {
            plane.isHidden = true
            shadowNode.isHidden = true
        }
    }

    /// Puts the shadow on the ground below the plane, cast a little down and to the right
    /// (on screen) by a sun over the viewer's shoulder: the higher the plane, the farther.
    /// It's sized to match the plane on screen.
    private func placeShadow(_ at: SIMD3<Float>, _ heading: SIMD3<Float>, wide planeScale: CGFloat, alpha: CGFloat,
                             screen: (SIMD3<Float>) -> CGPoint?) {
        guard let look = looks[shownKind] else { shadowNode.isHidden = true; return }
        let up: SIMD3<Float> = flat ? SIMD3(0, 0, 1) : simd_normalize(at)
        let height = flat ? at.z : simd_length(at) - 1
        var t = heading - simd_dot(heading, up) * up
        guard simd_length(t) > 1e-7 else { shadowNode.isHidden = true; return }
        t = simd_normalize(t)
        // Down and to the right on screen, laid flat on the ground.
        let cam = cameraNode.presentation.simdWorldTransform
        var sun = SIMD3(cam.columns.0.x, cam.columns.0.y, cam.columns.0.z) - SIMD3(cam.columns.1.x, cam.columns.1.y, cam.columns.1.z)
        sun -= simd_dot(sun, up) * up
        sun = simd_length(sun) > 1e-6 ? simd_normalize(sun) : t
        var g = (flat ? SIMD3(at.x, at.y, 0) : up) + sun * max(0, height) * 0.4
        g = flat ? SIMD3(g.x, g.y, 0.0012) : simd_normalize(g) * 1.0012
        let n: SIMD3<Float> = flat ? up : simd_normalize(g)
        t = simd_normalize(t - simd_dot(t, n) * n)
        guard let p0 = screen(g), let p1 = screen(g + t * 0.001) else { shadowNode.isHidden = true; return }
        let perUnit = hypot(p1.x - p0.x, p1.y - p0.y) / 0.001
        guard perUnit > 0 else { shadowNode.isHidden = true; return }
        let w = Float(look.shadowSize.width * planeScale / perUnit)
        let h = Float(look.shadowSize.height * planeScale / perUnit)
        shadowNode.simdPosition = g
        shadowNode.simdOrientation = simd_quatf(simd_float3x3(columns: (t, simd_cross(n, t), n)))
        shadowNode.simdScale = SIMD3(w, h, 1)
        sunLock.lock(); let sunDir = sunToward; sunLock.unlock()
        var daylight: CGFloat = 1
        if let sunDir {
            let ground = flat ? Earth.onGlobe(lat: Double(g.y) * 180 / .pi, lon: Double(g.x) * 180 / .pi) : simd_normalize(g)
            let s = CGFloat(simd_dot(ground, sunDir))
            let k = min(1, max(0, (s + 0.02) / 0.14))
            daylight = k * k * (3 - 2 * k)
        }
        shadowNode.opacity = alpha * 0.6 * daylight
        shadowNode.isHidden = false
    }

    /// Sets the trail's layers to this line, fading from `a` to `b`.
    private func drawTrail(_ line: CGPath, from a: CGPoint, to b: CGPoint, scale sc: CGFloat) {
        for (n, l) in zip(trail, Self.layers) {
            let outline = line.copy(strokingWithWidth: l.width * sc, lineCap: .round, lineJoin: .round, miterLimit: 1)
                .normalized(using: .winding)
            n.path = outline
            let box = outline.boundingBoxOfPath
            if let u = n.fillShader?.uniforms, u.count == 4 {
                u[0].vectorFloat2Value = SIMD2(Float(a.x), Float(a.y))
                u[1].vectorFloat2Value = SIMD2(Float(b.x), Float(b.y))
                u[2].vectorFloat2Value = SIMD2(Float(box.minX), Float(box.minY))
                u[3].vectorFloat2Value = SIMD2(Float(box.maxX), Float(box.maxY))
            }
        }
    }

    /// The visible runs of a route, up to `end` (a fractional index).
    private static func add(_ pts: [CGPoint?], from begin: Double = 0, upTo end: Double? = nil, to path: CGMutablePath) {
        guard pts.count > 1 else { return }
        let last = min(Double(pts.count - 1), end ?? Double(pts.count - 1))
        let whole = Int(last)
        let first = max(0, min(begin, last))
        let i0 = Int(first)
        var open = false
        func at(_ x: Double) -> CGPoint? {
            let i = min(Int(x), pts.count - 2)
            guard let a = pts[i], let b = pts[i + 1] else { return nil }
            let t = x - Double(i)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        if first > Double(i0), let p = at(first) { path.move(to: p); open = true }
        for i in stride(from: first > Double(i0) ? i0 + 1 : i0, through: whole, by: 1) {
            guard let p = pts[i] else { open = false; continue }
            if open { path.addLine(to: p) } else { path.move(to: p); open = true }
        }
        if open, whole + 1 < pts.count, let a = pts[whole], let b = pts[whole + 1] {
            let t = last - Double(whole)
            path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
    }
}


/// A city's name on a dark pill, beside its dot.
final class PlaceLabel: SKNode {
    private let text = SKLabelNode()
    /// A soft drop shadow: the same text in black, blurred, a little below.
    private let shadow = SKEffectNode()
    private let shadowText = SKLabelNode()

    override init() {
        super.init()
        for (label, color) in [(text, NSColor.white), (shadowText, NSColor.black)] {
            label.fontName = NSFont.systemFont(ofSize: 15, weight: .semibold).fontName
            label.fontColor = color
            label.verticalAlignmentMode = .center
            label.horizontalAlignmentMode = .left
        }
        shadow.addChild(shadowText)
        shadow.shouldRasterize = true
        shadow.shouldEnableEffects = true
        shadow.alpha = 1
        addChild(shadow)
        addChild(text)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var width: CGFloat = 0
    private var height: CGFloat = 0
    private var drop: CGFloat = 0
    /// Which side of its pin it's on; kept when the label stays up for the next flight,
    /// so it doesn't jump.
    private var side: (right: Bool, up: Bool)?
    var keepSide = false

    func set(_ name: String, scale: CGFloat) {
        keepSide = false
        text.text = name
        shadowText.text = name
        text.fontSize = 17 * scale
        shadowText.fontSize = text.fontSize
        shadow.filter = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 2.5 * scale])
        drop = 2 * scale
        width = text.frame.width
        height = text.fontSize * 1.2
    }

    /// Beside the dot, on the side away from the route (so the plane doesn't cross it),
    /// unless that would run off the screen.
    func place(in size: CGSize, awayFrom route: CGPoint?, scale: CGFloat) {
        let gap = 10 * scale
        var right = route.map { $0.x <= position.x } ?? true
        var up = route.map { $0.y <= position.y } ?? true
        if keepSide, let side { (right, up) = side }
        if right && position.x + gap + width > size.width - 8 { right = false }
        if !right && position.x - gap - width < 8 { right = true }
        if up && position.y + gap + height > size.height - 8 { up = false }
        if !up && position.y - gap - height < 8 { up = true }
        side = (right, up)
        let x = right ? gap : -gap - width
        let y = up ? gap * 0.6 + height / 2 : -gap * 0.6 - height / 2
        text.position = CGPoint(x: x, y: y)
        shadow.position = CGPoint(x: x + drop * 0.4, y: y - drop)
    }
}

func planePath(length L: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let f = L / 100
    func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * f, y: y * f) }
    let upper: [(CGFloat, CGFloat)] = [
        (50, 0), (47, 3.2), (40, 5), (12, 5.2),
        (-4, 44), (-12, 46), (-8, 5.2),
        (-34, 4.6), (-46, 18), (-51, 18.5), (-46, 3.6),
        (-50, 0),
    ]
    p.move(to: pt(upper[0].0, upper[0].1))
    p.curve(to: pt(upper[2].0, upper[2].1), controlPoint1: pt(50, 2.2), controlPoint2: pt(46, 5))
    for (x, y) in upper.dropFirst(3) { p.line(to: pt(x, y)) }
    for (x, y) in upper.dropFirst(3).dropLast().reversed() { p.line(to: pt(x, -y)) }
    p.line(to: pt(40, -5))
    p.curve(to: pt(50, 0), controlPoint1: pt(46, -5), controlPoint2: pt(50, -2.2))
    p.close()
    for y in [CGFloat(17), -17] {
        p.append(NSBezierPath(roundedRect: NSRect(x: 0, y: (y - 3) * f, width: 13 * f, height: 6 * f), xRadius: 3 * f, yRadius: 3 * f))
    }
    return p
}

// MARK: - Caption card

final class CaptionView: NSView {
    // Laid out by hand: the system's screen saver host treats an Auto Layout conflict
    // as a fatal exception and stops the module.
    private var labels: [NSTextField] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func set(title t: String, lines: [String], scale s: CGFloat) {
        labels.forEach { $0.removeFromSuperview() }
        labels = []
        func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let l = NSTextField(labelWithString: text)
            l.font = font
            l.textColor = color
            l.lineBreakMode = .byTruncatingTail
            l.sizeToFit()
            addSubview(l)
            labels.append(l)
            return l
        }
        let top = label(t, .systemFont(ofSize: 22 * s, weight: .bold), .white)
        let rest = lines.map { label($0, .systemFont(ofSize: 12.5 * s, weight: .medium), NSColor.white.withAlphaComponent(0.78)) }

        let padX = 18 * s, padY = 11 * s, gap = 3 * s, lineGap = 1 * s
        let width = (labels.map(\.frame.width).max() ?? 0) + 2 * padX
        func centred(_ l: NSTextField) -> CGFloat { ((width - l.frame.width) / 2).rounded() }
        var y = padY
        for l in rest.reversed() {
            l.setFrameOrigin(NSPoint(x: centred(l), y: y))
            y += l.frame.height + lineGap
        }
        if !rest.isEmpty { y += gap - lineGap }
        top.setFrameOrigin(NSPoint(x: centred(top), y: y))
        y += top.frame.height + padY
        setFrameSize(NSSize(width: ceil(width), height: ceil(y)))
        layer?.cornerRadius = 12 * s
    }
}
