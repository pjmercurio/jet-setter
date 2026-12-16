import AppKit
import simd

/// The sky behind the globe: stars, with the Milky Way across them. Made on the spot
/// (nothing to download), as the six faces of a cube map, in SceneKit's order:
/// +X, -X, +Y, -Y, +Z, -Z.
enum MilkyWay {
    static func faces(size: Int = 2048, seed: UInt64 = 0x5eed) -> [CGImage] {
        let stars = scatter(seed)
        var byFace = [[Star]](repeating: [], count: 6)
        for s in stars { byFace[face(of: s.d)].append(s) }
        let lock = NSLock()
        var out = [CGImage?](repeating: nil, count: 6)
        DispatchQueue.concurrentPerform(iterations: 6) { (f: Int) in
            let image = render(face: f, size: size, stars: byFace[f])
            lock.lock(); out[f] = image; lock.unlock()
        }
        return out.compactMap { $0 }
    }

    struct Star { var d: SIMD3<Float>; var b: Float; var c: SIMD3<Float> }

    /// Stars over the whole sky; more of them near the band, and only a few bright ones.
    private static func scatter(_ seed: UInt64) -> [Star] {
        var rng = SplitMix(seed)
        var stars: [Star] = []
        while stars.count < 26000 {
            let z = Float(rng.unit()) * 2 - 1, a = Float(rng.unit()) * 2 * .pi
            let r = (1 - z * z).squareRoot()
            let d = SIMD3<Float>(r * cos(a), z, r * sin(a))
            if Float(rng.unit()) > 0.3 + 0.7 * band(d) { continue }
            let b: Float = 0.12 + 0.95 * pow(Float(rng.unit()), 7)
            let warm = Float(rng.unit())
            let c: SIMD3<Float> = warm < 0.25 ? SIMD3(0.75, 0.83, 1) : warm > 0.85 ? SIMD3(1, 0.86, 0.7) : SIMD3(1, 0.97, 0.93)
            stars.append(Star(d: d, b: b, c: c))
        }
        return stars
    }

    /// One face: the galaxy's soft glow (worked out at a quarter size and scaled up),
    /// with the stars on top.
    private static func render(face f: Int, size n: Int, stars: [Star]) -> CGImage? {
        let gn = n / 4
        var g = [SIMD3<Float>](repeating: .zero, count: gn * gn)
        for y in 0..<gn {
            for x in 0..<gn {
                let d = direction(face: f, x: (Float(x) + 0.5) / Float(gn), y: (Float(y) + 0.5) / Float(gn))
                g[y * gn + x] = light(d)
            }
        }
        var px = [SIMD3<Float>](repeating: .zero, count: n * n)
        let k = Float(gn) / Float(n)
        for y in 0..<n {
            let gy = max(0, min(Float(gn - 1), (Float(y) + 0.5) * k - 0.5))
            let y0 = Int(gy), y1 = min(gn - 1, y0 + 1), ty = gy - Float(y0)
            for x in 0..<n {
                let gx = max(0, min(Float(gn - 1), (Float(x) + 0.5) * k - 0.5))
                let x0 = Int(gx), x1 = min(gn - 1, x0 + 1), tx = gx - Float(x0)
                let a: SIMD3<Float> = g[y0 * gn + x0], b: SIMD3<Float> = g[y0 * gn + x1]
                let c: SIMD3<Float> = g[y1 * gn + x0], e: SIMD3<Float> = g[y1 * gn + x1]
                let top: SIMD3<Float> = a + (b - a) * tx
                let bot: SIMD3<Float> = c + (e - c) * tx
                let glow: SIMD3<Float> = top + (bot - top) * ty
                // Countless faint stars make up the band: grain, densest where it glows.
                let h = hash(Int32(x), Int32(y), Int32(f * 7919))
                let grain: Float = h * h * h * h * h * h * h * h * h * h
                px[y * n + x] = glow * (0.92 + 0.9 * grain)
            }
        }
        for s in stars {
            let (u, v) = uv(face: f, s.d)
            let cx = u * Float(n), cy = v * Float(n)
            let rad: Float = s.b > 0.5 ? 2.2 : s.b > 0.25 ? 1.4 : 0.9
            let r = Int(rad.rounded(.up))
            let ylo = max(0, Int(cy) - r), yhi = min(n - 1, Int(cy) + r)
            let xlo = max(0, Int(cx) - r), xhi = min(n - 1, Int(cx) + r)
            guard ylo <= yhi, xlo <= xhi else { continue }
            for yy in ylo...yhi {
                for xx in xlo...xhi {
                    let dx = Float(xx) + 0.5 - cx, dy = Float(yy) + 0.5 - cy
                    let fall: Float = exp(-(dx * dx + dy * dy) / (0.45 * rad * rad))
                    px[yy * n + xx] += s.c * (s.b * fall)
                }
            }
        }
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        for i in 0..<(n * n) {
            // A gentle tone curve, so the brightest stars don't clip hard.
            let c = px[i]
            bytes[i * 4] = tone(c.x)
            bytes[i * 4 + 1] = tone(c.y)
            bytes[i * 4 + 2] = tone(c.z)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func tone(_ v: Float) -> UInt8 {
        UInt8(max(0, min(255, (1 - exp(-v * 1.6)) * 255)))
    }

    // MARK: The galaxy

    /// The galaxy's pole and the way to its core: tilted, so the band runs across the view.
    private static let pole = simd_normalize(SIMD3<Float>(0.42, 0.82, -0.39))
    private static let core = simd_normalize(simd_cross(pole, SIMD3<Float>(0.2, 0.1, 1)))

    /// How close to the band's middle a direction is (1 on it, 0 far away).
    private static func band(_ d: SIMD3<Float>) -> Float {
        let b = asin(max(-1, min(1, simd_dot(d, pole))))
        return exp(-(b * b) / (0.2 * 0.2))
    }

    private static func light(_ d: SIMD3<Float>) -> SIMD3<Float> {
        let b = asin(max(-1, min(1, simd_dot(d, pole))))
        let toCore = acos(max(-1, min(1, simd_dot(d, core))))
        let wobble = fbm(d * 2.2) - 0.5
        let bb = b + wobble * 0.09                       // the band's edge isn't straight
        let clouds = fbm(d * 6 + 11)                     // patchy star clouds
        let fine = fbm(d * 16 + 23)
        let wide = 0.15 + 0.05 * (fbm(d * 1.5 + 5) - 0.5)
        var glow = exp(-(bb * bb) / (wide * wide)) * (0.12 + 1.2 * clouds * clouds) * (0.55 + 0.9 * fine)
        // The bright bulge around the core.
        let bulge = exp(-(toCore * toCore) / 0.5) * exp(-(bb * bb) / (0.3 * 0.3))
        glow += bulge * (0.6 + 0.6 * clouds)
        // Dark dust lanes along the middle.
        let ridge = 1 - abs(2 * fbm(d * 4 + 41) - 1)        // thin, winding filaments
        let lane = smoothstep(0.72, 0.93, ridge) * exp(-((bb + 0.02) * (bb + 0.02)) / (0.1 * 0.1))
        glow *= 1 - 0.8 * lane
        let blue = SIMD3<Float>(0.62, 0.7, 0.98), warm = SIMD3<Float>(0.98, 0.9, 0.8)
        let t = min(1, bulge * 1.2 + 0.1)
        let color = blue * (1 - t) + warm * t
        // A very faint blue haze over the whole sky.
        return color * (glow * 0.15) + SIMD3<Float>(0.006, 0.008, 0.016)
    }

    private static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // MARK: Noise

    private static func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
        var h = UInt32(bitPattern: x &* 374761393 &+ y &* 668265263 &+ z &* 1274126177)
        h = (h ^ (h >> 13)) &* 1274126177
        h ^= h >> 16
        return Float(h & 0xffffff) / Float(0xffffff)
    }

    private static func noise(_ p: SIMD3<Float>) -> Float {
        let f = floor(p), t = p - f
        let s = t * t * (SIMD3<Float>(3, 3, 3) - 2 * t)
        let x = Int32(f.x), y = Int32(f.y), z = Int32(f.z)
        func l(_ a: Float, _ b: Float, _ k: Float) -> Float { a + (b - a) * k }
        return l(l(l(hash(x, y, z), hash(x + 1, y, z), s.x), l(hash(x, y + 1, z), hash(x + 1, y + 1, z), s.x), s.y),
                 l(l(hash(x, y, z + 1), hash(x + 1, y, z + 1), s.x), l(hash(x, y + 1, z + 1), hash(x + 1, y + 1, z + 1), s.x), s.y),
                 s.z)
    }

    private static func fbm(_ p: SIMD3<Float>) -> Float {
        var sum: Float = 0, amp: Float = 0.5, q = p
        for _ in 0..<5 {
            sum += amp * noise(q)
            q = q * 2.03 + 17.1
            amp *= 0.5
        }
        return sum / 0.97
    }

    // MARK: Cube faces

    /// The direction through a point on a face (x, y from the top left, 0…1).
    static func direction(face: Int, x: Float, y: Float) -> SIMD3<Float> {
        let s = 2 * x - 1, t = 2 * y - 1
        let d: SIMD3<Float>
        switch face {
        case 0: d = SIMD3(1, -t, -s)
        case 1: d = SIMD3(-1, -t, s)
        case 2: d = SIMD3(s, 1, t)
        case 3: d = SIMD3(s, -1, -t)
        case 4: d = SIMD3(s, -t, 1)
        default: d = SIMD3(-s, -t, -1)
        }
        return simd_normalize(d)
    }

    static func face(of d: SIMD3<Float>) -> Int {
        let a = abs(d)
        if a.x >= a.y && a.x >= a.z { return d.x > 0 ? 0 : 1 }
        if a.y >= a.z { return d.y > 0 ? 2 : 3 }
        return d.z > 0 ? 4 : 5
    }

    static func uv(face f: Int, _ d: SIMD3<Float>) -> (Float, Float) {
        let s: Float, t: Float
        switch f {
        case 0: s = -d.z / d.x; t = -d.y / d.x
        case 1: s = -d.z / d.x; t = d.y / d.x
        case 2: s = d.x / d.y; t = d.z / d.y
        case 3: s = -d.x / d.y; t = d.z / d.y
        case 4: s = d.x / d.z; t = -d.y / d.z
        default: s = d.x / d.z; t = d.y / d.z
        }
        return ((s + 1) / 2, (t + 1) / 2)
    }
}

/// A small seeded random number generator, so the sky is the same every time.
struct SplitMix {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
