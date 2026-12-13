import AppKit
import MapKit
import SwiftUI

/// Every flight being followed live: one map with all of them, a list below,
/// and each flight's live page sliding in when it's clicked.
struct TrackingView: View {
    @EnvironmentObject private var store: TrackingStore

    var body: some View {
        ZStack {
            if let t = store.tracker(store.selected) {
                LiveFlightView(tracker: t, backTitle: "Tracking") { store.selected = nil }
                    .transition(.move(edge: .trailing))
            } else {
                list
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.selected)
        .clipped()
        .onAppear { store.setActive(true) }
        .onDisappear { store.setActive(false) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            TrackFlightField { store.track($0, scheduled: $1) }
                .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if store.trackers.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 34)).foregroundStyle(.tertiary)
                    Text("No flights tracked").font(.headline)
                    Text("Type a flight number above, or on the Search tab, to follow it live. Flights drop off an hour after landing.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity)
            } else {
                FitScrollView {
                    VStack(spacing: 8) {
                        TrackingMap(trackers: store.trackers) { store.selected = $0 }
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        ForEach(store.trackers) { t in
                            TrackedRow(t: t, open: { store.selected = t.id }, remove: { store.remove(t.id) })
                        }
                    }
                    .padding(12)
                }
            }
        }
    }
}

/// One tracked flight: logo, number and route, status and current numbers.
private struct TrackedRow: View {
    @ObservedObject var t: LiveFlightTracker
    var open: () -> Void
    var remove: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                if let a = t.logoCode {
                    AirlineLogo(code: a, size: 44, crop: 0.2, inset: 4)
                } else {
                    Image(systemName: "airplane").frame(width: 36)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(t.code).font(.callout.weight(.semibold))
                        Text(t.statusText)
                            .font(.caption2.weight(.medium)).foregroundStyle(t.statusColor)
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Capsule().fill(t.statusColor.opacity(0.15)))
                            .fixedSize()
                    }
                    Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if hovering {
                    Button(action: remove) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Stop tracking")
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(hovering ? 0.08 : 0.045)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu { Button("Stop Tracking", role: .destructive, action: remove) }
        .help("Show live details")
    }

    /// "ATL → SAN · 36,000 ft · 480 kt"
    private var details: String {
        var parts: [String] = [t.routeCodes ?? t.routeText]
        if let p = t.position, t.phase == .airborne {
            if let a = p.altitude { parts.append("\(a.formatted()) ft") }
            if let s = p.groundSpeed { parts.append("\(Int(s)) kt") }
        }
        if let eta = t.estimatedArrival { parts.append("lands \(LiveFlightView.duration(eta.timeIntervalSinceNow)) from now") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Map of all tracked flights

/// All tracked flights on one map, with + and − buttons. Clicking a plane opens it.
private struct TrackingMap: View {
    let trackers: [LiveFlightTracker]
    var select: (UUID) -> Void
    @State private var zoom = MapZoom()

    var body: some View {
        TrackingMapView(items: trackers.map(Item.init), zoom: zoom, select: select)
            .overlay(alignment: .topTrailing) { MapZoomButtons(zoom: zoom) }
    }

    struct Item: Equatable {
        var id: UUID
        var code: String
        var origin: LiveFlights.Airport?
        var destination: LiveFlights.Airport?
        var trail: [CLLocationCoordinate2D]
        var plane: LiveFlights.Position?

        @MainActor init(_ t: LiveFlightTracker) {
            id = t.id
            code = t.code
            origin = t.route?.origin
            destination = t.route?.destination
            trail = t.trail.map(\.coord)
            plane = t.position
        }

        static func == (a: Item, b: Item) -> Bool {
            a.id == b.id && a.origin == b.origin && a.destination == b.destination
                && a.trail.count == b.trail.count && a.plane == b.plane
        }
    }
}

private struct TrackingMapView: NSViewRepresentable {
    let items: [TrackingMap.Item]
    let zoom: MapZoom
    var select: (UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MKMapView {
        let map = ZoomableMapView()
        map.wantsLayer = true
        map.layer?.cornerRadius = 12
        map.layer?.cornerCurve = .continuous
        map.layer?.masksToBounds = true
        zoom.map = map
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsZoomControls = false
        update(map, context.coordinator)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) { update(map, context.coordinator) }

    private func update(_ map: MKMapView, _ c: Coordinator) {
        c.select = select
        guard items != c.shown else { return }
        c.shown = items

        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)

        var rect = MKMapRect.null
        func include(_ p: CLLocationCoordinate2D) {
            let m = MKMapPoint(p)
            rect = rect.union(MKMapRect(x: m.x, y: m.y, width: 0, height: 0))
        }
        var airports: [String: CLLocationCoordinate2D] = [:]

        for item in items {
            var flown = item.trail
            if let p = item.plane, !p.onGround { flown.append(p.coord) }
            if flown.count >= 2 {
                let line = MKPolyline(coordinates: flown, count: flown.count)
                line.title = "flown"
                map.addOverlay(line, level: .aboveRoads)
                rect = rect.union(line.boundingMapRect)
            }
            if let s = item.plane?.coord ?? item.origin?.coord, let d = item.destination,
               !(item.plane?.onGround == true && LiveFlightTracker.km(s, d.coord) < 10) {
                let arc = MKGeodesicPolyline(coordinates: [s, d.coord], count: 2)
                map.addOverlay(arc, level: .aboveRoads)
                rect = rect.union(arc.boundingMapRect)
            }
            for a in [item.origin, item.destination].compactMap({ $0 }) {
                airports[a.code] = a.coord
                include(a.coord)
            }
            if let p = item.plane {
                map.addAnnotation(TrackedPlane(id: item.id, code: item.code, coordinate: p.coord, heading: p.heading ?? 0))
                include(p.coord)
            }
        }
        for (code, coord) in airports {
            let a = MKPointAnnotation()
            a.coordinate = coord
            a.title = code
            map.addAnnotation(a)
        }

        // Refit when the set of flights changes or a plane first appears; otherwise
        // leave the zoom to the user.
        let fit = items.map { "\($0.id)\($0.plane != nil)\($0.destination?.code ?? "")" }.joined()
        if !rect.isNull, fit != c.fitted {
            c.fitted = fit
            let pad = max(rect.width, rect.height) * 0.15 + 150_000
            map.setVisibleMapRect(rect.insetBy(dx: -pad, dy: -pad), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var shown: [TrackingMap.Item] = []
        var fitted = ""
        var select: ((UUID) -> Void)?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let r = MKPolylineRenderer(overlay: overlay)
            r.strokeColor = TripsMapView.Coordinator.color
            r.lineCap = .round
            r.lineJoin = .round
            if overlay.title == "flown" {
                r.lineWidth = 3
            } else {
                r.lineWidth = 2.5
                r.lineDashPattern = [1, 6]
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let v = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
            if let p = annotation as? TrackedPlane {
                let image = PlaneArt.labelled(heading: p.heading, text: p.code)
                v.image = image
                // Keep the plane, not the whole picture, on its position.
                v.centerOffset = CGPoint(x: 0, y: (image.size.height - 32) / 2)
                v.displayPriority = .required
                v.layer?.zPosition = 10
            } else {
                v.image = TripsMapView.Coordinator.dot
                v.canShowCallout = true
                v.displayPriority = .required
            }
            return v
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let p = view.annotation as? TrackedPlane else { return }
            mapView.deselectAnnotation(p, animated: false)
            select?(p.id)
        }
    }
}

private final class TrackedPlane: NSObject, MKAnnotation {
    let id: UUID
    let code: String
    let coordinate: CLLocationCoordinate2D
    let heading: Double
    init(id: UUID, code: String, coordinate: CLLocationCoordinate2D, heading: Double) {
        self.id = id
        self.code = code
        self.coordinate = coordinate
        self.heading = heading
    }
}
