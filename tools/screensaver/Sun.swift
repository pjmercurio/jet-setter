import Foundation
import simd

/// Where the sun is overhead at a moment, for lighting the Earth as it was when a
/// flight flew. Good to a fraction of a degree, which is plenty for a dusk line.
enum Sun {
    /// The point under the sun, in degrees.
    static func overhead(at date: Date) -> (lat: Double, lon: Double) {
        let rad = Double.pi / 180
        // Days since noon UTC, 1 January 2000.
        let d = date.timeIntervalSince1970 / 86_400 - 10_957.5
        let g = (357.529 + 0.98560028 * d) * rad              // mean anomaly
        let q = 280.459 + 0.98564736 * d                       // mean longitude
        let l = (q + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad  // ecliptic longitude
        let e = (23.439 - 0.00000036 * d) * rad                // tilt of the axis
        let ra = atan2(cos(e) * sin(l), cos(l)) / rad
        let dec = asin(sin(e) * sin(l)) / rad
        let gmst = (18.697374558 + 24.06570982441908 * d).truncatingRemainder(dividingBy: 24) * 15
        var lon = (ra - gmst).truncatingRemainder(dividingBy: 360)
        if lon > 180 { lon -= 360 }
        if lon < -180 { lon += 360 }
        return (dec, lon)
    }

    /// Toward the sun, in the globe's frame (see Earth.onGlobe).
    static func direction(at date: Date) -> SIMD3<Float> {
        let s = overhead(at: date)
        return Earth.onGlobe(lat: s.lat, lon: s.lon)
    }

    /// Daylight and night with a soft dusk between, for the Earth's pictures (the globe,
    /// the map, and the airport close-ups). Works from where each point is: on the globe
    /// that's its direction from the centre; on the map, x and y are longitude and latitude.
    static let shader = """
        #pragma arguments
        float3 sunDir;
        float flatMap;
        #pragma body
        float3 w = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 n = flatMap > 0.5 ? float3(cos(w.y) * sin(w.x), sin(w.y), cos(w.y) * cos(w.x)) : normalize(w);
        float s = dot(n, normalize(sunDir));
        float3 c = _surface.diffuse.rgb;
        float l = dot(c, float3(0.3, 0.55, 0.15));
        float3 night = float3(0.06 * c.r + 0.07 * l, 0.08 * c.g + 0.09 * l, 0.17 * c.b + 0.17 * l);
        float3 day = c * (0.62 + 0.55 * saturate(s));
        float dusk = exp(-(s * s) / 0.006);
        day = mix(day, day * float3(1.18, 0.82, 0.62), dusk * 0.55);
        _surface.diffuse.rgb = mix(night, day, smoothstep(-0.11, 0.07, s));
        """
}
