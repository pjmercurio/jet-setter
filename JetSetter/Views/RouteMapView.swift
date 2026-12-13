import AppKit
import MapKit
import SwiftUI

/// The flight route on a map: a great-circle arc between the airports (solid
/// for the part already flown), airport dots, and the plane while it's flying.
/// Pans by click-and-drag and zooms by pinch; scroll gestures pass through to
/// the surrounding scroll view instead of moving the map.
struct RouteMapView: NSViewRepresentable {
    let from: CLLocationCoordinate2D
    let to: CLLocationCoordinate2D
    let fromCode: String
    let toCode: String
    /// 0…1 of the flight done, or nil when not in the air.
    let progress: Double?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MKMapView {
        let map = ScrollPassingMapView()
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsZoomControls = false
        update(map)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {}

    private func update(_ map: MKMapView) {
        let arc = MKGeodesicPolyline(coordinates: [from, to], count: 2)
        map.addOverlay(arc, level: .aboveRoads)

        var plane: PlaneAnnotation?
        if let p = progress {
            // Find the point along the arc's own points for this much of the flight.
            let pts = arc.points()
            let n = arc.pointCount
            let i = min(n - 2, max(0, Int(Double(n - 1) * p)))
            if p > 0 {
                let flown = Array(UnsafeBufferPointer(start: pts, count: i + 2))
                let solid = FlownPolyline(points: flown, count: flown.count)
                map.addOverlay(solid, level: .aboveRoads)
            }
            let a = pts[i].coordinate, b = pts[i + 1].coordinate
            plane = PlaneAnnotation(coordinate: a, bearing: FlightDetailView.bearing(a, b))
        }

        map.addAnnotations([AirportAnnotation(coordinate: from, title: fromCode),
                            AirportAnnotation(coordinate: to, title: toCode)])
        if let plane { map.addAnnotation(plane) }

        let rect = arc.boundingMapRect
        let pad = max(rect.width, rect.height) * 0.18 + 150_000
        map.setVisibleMapRect(rect.insetBy(dx: -pad, dy: -pad), animated: false)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let r = MKPolylineRenderer(overlay: overlay)
            r.strokeColor = NSColor.controlAccentColor
            r.lineCap = .round
            if overlay is FlownPolyline {
                r.lineWidth = 3
            } else {
                r.lineWidth = 2.5
                r.lineDashPattern = [1, 6]
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let p = annotation as? PlaneAnnotation {
                let v = MKAnnotationView(annotation: p, reuseIdentifier: nil)
                v.image = Self.plane(rotated: p.bearing)
                return v
            }
            let id = "airport"
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
            v.annotation = annotation
            v.markerTintColor = .controlAccentColor
            v.glyphImage = NSImage(systemSymbolName: "airplane", accessibilityDescription: nil)
            v.titleVisibility = .visible
            v.displayPriority = .required
            return v
        }

        /// Airplane symbol pointing along `bearing` (degrees from north).
        static func plane(rotated bearing: Double) -> NSImage {
            let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            let base = NSImage(systemSymbolName: "airplane", accessibilityDescription: "Plane")!.withSymbolConfiguration(config)!
            let size = NSSize(width: 30, height: 30)
            return NSImage(size: size, flipped: false) { rect in
                let ctx = NSGraphicsContext.current!.cgContext
                ctx.translateBy(x: rect.midX, y: rect.midY)
                // The symbol points east; compass bearings run clockwise from north.
                ctx.rotate(by: CGFloat((90 - bearing) * .pi / 180))
                let s = base.size
                let shadow = NSShadow()
                shadow.shadowColor = .black.withAlphaComponent(0.5)
                shadow.shadowBlurRadius = 2
                shadow.set()
                let tinted = NSImage(size: s, flipped: false) { r in
                    base.draw(in: r); NSColor.white.set(); r.fill(using: .sourceAtop); return true
                }
                tinted.draw(in: NSRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height))
                return true
            }
        }
    }
}

/// Lets scroll gestures through to the enclosing scroll view.
final class ScrollPassingMapView: MKMapView {
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}

private final class FlownPolyline: MKPolyline {}

private final class AirportAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    init(coordinate: CLLocationCoordinate2D, title: String) {
        self.coordinate = coordinate
        self.title = title
    }
}

private final class PlaneAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let bearing: Double
    init(coordinate: CLLocationCoordinate2D, bearing: Double) {
        self.coordinate = coordinate
        self.bearing = bearing
    }
}
