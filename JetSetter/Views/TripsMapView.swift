import AppKit
import MapKit
import SwiftUI

/// Every upcoming leg on one map: a great-circle arc per leg with an arrow at
/// its middle pointing the way it's flown, and a small dot per airport.
/// Zooms with the +/- buttons, a pinch, a double-click, or ⌘/⌥ + scroll.
struct TripsMapView: NSViewRepresentable {
    struct Leg: Hashable {
        var from: String
        var to: String
        var fromCoord: CLLocationCoordinate2D
        var toCoord: CLLocationCoordinate2D
        /// When this route is next flown.
        var date: Date

        static func == (a: Leg, b: Leg) -> Bool { a.from == b.from && a.to == b.to }
        func hash(into h: inout Hasher) { h.combine(from); h.combine(to) }
    }

    /// Legs of the given flights that have both airports' locations, each
    /// route once (at its soonest date).
    static func legs(_ flights: [CalendarFlight]) -> [Leg] {
        var out: [Leg] = []
        for f in flights {
            guard let a = f.from, let b = f.to, a != b,
                  let o = Places.location(a), let d = Places.location(b) else { continue }
            let leg = Leg(from: a, to: b, fromCoord: .init(latitude: o.lat, longitude: o.lon),
                          toCoord: .init(latitude: d.lat, longitude: d.lon), date: f.start)
            if let i = out.firstIndex(of: leg) {
                if f.start < out[i].date { out[i].date = f.start }
            } else {
                out.append(leg)
            }
        }
        return out
    }

    let legs: [Leg]
    var zoom: MapZoom?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MKMapView {
        let map = ZoomableMapView()
        // Round the map itself too: SwiftUI's clip shape doesn't reach all of MapKit's layers.
        map.wantsLayer = true
        map.layer?.cornerRadius = 10
        map.layer?.cornerCurve = .continuous
        map.layer?.masksToBounds = true
        zoom?.map = map
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsZoomControls = false   // TripsMap draws its own
        show(map, context: context)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {
        if context.coordinator.shown != legs { show(map, context: context) }
    }

    private func show(_ map: MKMapView, context: Context) {
        context.coordinator.shown = legs
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        guard !legs.isEmpty else { return }

        var rect = MKMapRect.null
        var airports: [String: CLLocationCoordinate2D] = [:]
        for leg in legs {
            let arc = MKGeodesicPolyline(coordinates: [leg.fromCoord, leg.toCoord], count: 2)
            map.addOverlay(arc, level: .aboveRoads)
            rect = rect.union(arc.boundingMapRect)
            airports[leg.from] = leg.fromCoord
            airports[leg.to] = leg.toCoord
        }
        map.addAnnotations(airports.map { AirportDot(coordinate: $0.value, title: $0.key) })

        let pad = max(rect.width, rect.height) * 0.12 + 150_000
        map.setVisibleMapRect(rect.insetBy(dx: -pad, dy: -pad), animated: false)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var shown: [Leg] = []

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let r = LegRenderer(overlay: overlay)
            r.strokeColor = Self.color
            r.lineWidth = 2.5
            r.lineCap = .round
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let id = "airport"
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: id)
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: id)
            v.annotation = annotation
            v.image = Self.dot
            v.canShowCallout = true   // click a dot for its airport code
            v.displayPriority = .required
            return v
        }

        /// The accent colour, fixed so lines, arrows and dots all match.
        static var color: NSColor { NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue }

        /// A small accent dot with a white ring.
        static var dot: NSImage {
            let c = color
            return NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
                NSColor.white.setFill(); ring.fill()
                c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
                return true
            }
        }
    }
}

/// Draws a leg's line plus an arrowhead halfway along it, in the same colour,
/// sized in screen points whatever the zoom.
private final class LegRenderer: MKPolylineRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in ctx: CGContext) {
        super.draw(mapRect, zoomScale: zoomScale, in: ctx)
        let n = polyline.pointCount
        guard n >= 2, let color = strokeColor else { return }
        let pts = polyline.points()
        let i = min(n - 2, n / 2)
        let a = point(for: pts[i]), b = point(for: pts[i + 1])
        let angle = atan2(b.y - a.y, b.x - a.x)
        let size = (5 + 2 * lineWidth) / zoomScale   // screen points -> map units
        ctx.saveGState()
        ctx.translateBy(x: a.x, y: a.y)
        ctx.rotate(by: angle)
        ctx.move(to: CGPoint(x: size, y: 0))
        ctx.addLine(to: CGPoint(x: -size * 0.8, y: size * 0.75))
        ctx.addLine(to: CGPoint(x: -size * 0.8, y: -size * 0.75))
        ctx.closePath()
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }
}

/// Plain scrolling passes through to the list around the map; ⌘ or ⌥ +
/// scroll, or a trackpad pinch, zooms around the pointer instead (no panning).
/// Gestures are caught with an event monitor while the pointer is over the
/// map, since the scroll view around it can take them before the map sees them.
final class ZoomableMapView: MKMapView {
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { [weak self] e in
            guard let self, e.window === self.window, !self.isHiddenOrHasHiddenAncestor,
                  self.bounds.contains(self.convert(e.locationInWindow, from: nil)) else { return e }
            switch e.type {
            case .magnify:
                // Pinch out (positive magnification) zooms in.
                self.zoom(by: 1 / (1 + Double(e.magnification)), at: e)
                return nil
            case .scrollWheel where !e.modifierFlags.intersection([.command, .option]).isEmpty:
                let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 10
                if dy != 0 { self.zoom(by: pow(1.01, -Double(dy)), at: e) }   // scroll up zooms in
                return nil
            default:
                return e
            }
        }
    }

    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }

    /// Plain scrolling goes on to the list.
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    /// Scales the visible area by `factor` (< 1 zooms in), keeping the point
    /// under the pointer where it is.
    private func zoom(by factor: Double, at event: NSEvent) {
        zoom(by: factor, around: convert(event.locationInWindow, from: nil))
    }

    /// Scales the visible area by `factor` (< 1 zooms in) around a point in
    /// the view (its centre by default), animating for button presses.
    func zoom(by factor: Double, around p: CGPoint? = nil, animated: Bool = false) {
        guard factor.isFinite, factor > 0 else { return }
        let p = p ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let anchor = MKMapPoint(convert(p, toCoordinateFrom: self))
        var r = visibleMapRect
        r.origin.x = anchor.x - (anchor.x - r.origin.x) * factor
        r.origin.y = anchor.y - (anchor.y - r.origin.y) * factor
        r.size.width *= factor
        r.size.height *= factor
        guard r.size.width > 2_000, r.size.width < MKMapRect.world.width else { return }
        setVisibleMapRect(r, animated: animated)
    }
}

/// Lets the +/- buttons reach the map.
final class MapZoom {
    weak var map: ZoomableMapView?
    func zoom(_ factor: Double) { map?.zoom(by: factor, animated: true) }
}

/// The trips map with + and − buttons in its corner.
struct TripsMap: View {
    let legs: [TripsMapView.Leg]
    @State private var zoom = MapZoom()

    var body: some View {
        TripsMapView(legs: legs, zoom: zoom)
            .overlay(alignment: .topTrailing) { MapZoomButtons(zoom: zoom) }
    }
}

/// + and − buttons for a map's corner.
struct MapZoomButtons: View {
    let zoom: MapZoom

    var body: some View {
        VStack(spacing: 0) {
            button("plus", help: "Zoom in") { zoom.zoom(0.5) }
            Divider().frame(width: 16)
            button("minus", help: "Zoom out") { zoom.zoom(2) }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
        .padding(6)
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private final class AirportDot: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    init(coordinate: CLLocationCoordinate2D, title: String) {
        self.coordinate = coordinate
        self.title = title
    }
}
