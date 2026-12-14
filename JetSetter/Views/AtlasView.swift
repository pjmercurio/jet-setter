import AppKit
import Charts
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// Flight Atlas: every past flight on a globe, with totals, rankings and the list.
@MainActor
enum AtlasWindow {
    private static var window: NSWindow?

    static let addFlight = Notification.Name("AtlasAddFlight")

    static func show(history: TripHistory, upcoming: UpcomingStore, add: Bool = false) {
        (NSApp.delegate as? AppDelegate)?.closePopover()
        if window == nil {
            let root = AtlasView().environmentObject(history).environmentObject(upcoming)
            let w = NSWindow(contentViewController: NSHostingController(rootView: root))
            w.title = "Flight Atlas"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.setContentSize(NSSize(width: 1180, height: 760))
            w.minSize = NSSize(width: 860, height: 560)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("FlightAtlas")
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if add {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NotificationCenter.default.post(name: addFlight, object: nil) }
        }
    }
}

struct AtlasView: View {
    @EnvironmentObject private var history: TripHistory
    @EnvironmentObject private var upcoming: UpcomingStore

    enum Side: String, CaseIterable { case stats = "Statistics", flights = "Flights" }
    enum Style: String, CaseIterable { case globe = "Globe", map = "Map" }

    @State private var side: Side = .stats
    @AppStorage("atlasStyle") private var style: Style = .globe
    @State private var year: Int?
    @State private var airport: String?
    @State private var selection = Set<UUID>()
    @State private var message: String?
    @State private var skipped: [String] = []
    @State private var showSkipped = false
    @State private var busy = false
    @State private var dropping = false
    @State private var confirmClear = false
    @State private var adding = false
    @State private var editingFlight: PastFlight?
    @State private var zoom = MapZoom()

    private var years: [Int] {
        Array(Set(history.flights.map { Calendar.current.component(.year, from: $0.date) })).sorted(by: >)
    }

    /// Flights in the chosen year and at the chosen airport.
    private var shown: [PastFlight] {
        history.flights.filter { f in
            (year.map { Calendar.current.component(.year, from: f.date) == $0 } ?? true)
                && (airport.map { f.from == $0 || f.to == $0 } ?? true)
        }
    }

    var body: some View {
        Group {
            if history.flights.isEmpty {
                empty
            } else {
                HSplitView {
                    mapPane.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    sidebar.frame(minWidth: 340, idealWidth: 380, maxWidth: 520, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .toolbar { toolbar }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in await importFile(url) } }
            }
            return true
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08)).padding(8).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { banner }
        .sheet(isPresented: $showSkipped) { skippedSheet }
        .sheet(isPresented: $adding) { FlightEditor(editing: nil).environmentObject(history) }
        .sheet(item: $editingFlight) { FlightEditor(editing: $0).environmentObject(history) }
        .confirmationDialog("Remove all \(history.flights.count) flights from your history?", isPresented: $confirmClear) {
            Button("Remove All Flights", role: .destructive) { history.removeAll(); airport = nil; year = nil }
        } message: {
            Text("Export a CSV first if you might want them back. Auto-add won't bring these back.")
        }
        .task { await Places.loadDirectories() }
        .onReceive(NotificationCenter.default.publisher(for: AtlasWindow.addFlight)) { _ in adding = true }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            if !history.flights.isEmpty {
                Picker("Year", selection: $year) {
                    Text("All years").tag(Int?.none)
                    Divider()
                    ForEach(years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                }
                .frame(width: 110)
                .help("Show one year")
                if let a = airport {
                    Button { airport = nil } label: {
                        Label("\(a) ✕", systemImage: "mappin.circle.fill").labelStyle(.titleAndIcon)
                    }
                    .help("Show all airports")
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if busy { ProgressView().controlSize(.small) }
            Picker("Style", selection: $style) {
                ForEach(Style.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Globe or flat map")
            Button { adding = true } label: { Label("Add Flight", systemImage: "plus") }
                .help("Add one flight")
            Menu {
                Button("From a File (CSV or Excel)…") { chooseFile() }
                Button("From My Calendars") { Task { await importCalendar() } }
                    .disabled(upcoming.access == .denied)
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .help("Add flights from a spreadsheet or your calendars")
            Menu {
                Button("Export as CSV…") { export() }.disabled(history.flights.isEmpty)
                Divider()
                Button("Remove All Flights…", role: .destructive) { confirmClear = true }.disabled(history.flights.isEmpty)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    // MARK: Empty

    private var empty: some View {
        VStack(spacing: 16) {
            Image(systemName: "globe.americas.fill")
                .font(.system(size: 64)).foregroundStyle(.blue.gradient)
            Text("Your flights, on a globe").font(.largeTitle.weight(.semibold))
            Text("Import a spreadsheet of past flights (CSV or Excel), or find them in your calendars.\nDrop a file anywhere in this window.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { chooseFile() } label: { Label("Import a File…", systemImage: "doc.badge.plus") }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                Button { Task { await importCalendar() } } label: { Label("From My Calendars", systemImage: "calendar") }
                    .controlSize(.large)
                Button { adding = true } label: { Label("Add a Flight", systemImage: "plus") }
                    .controlSize(.large)
                    .disabled(upcoming.access == .denied)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Columns it understands").font(.caption.weight(.semibold))
                Text("**Date**, **From**, **To** (airport codes like SAN, or “San Diego (SAN)”), and optionally Airline, Flight, Departs, Arrives, Aircraft, Registration, Seat, Class and Notes. Exports from Flightradar24, Flighty and OpenFlights work as they are.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            Text("Turn on “Auto-add completed flights to Flight Atlas” in Settings to add flights you track or have in your calendar.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Map

    private var mapPane: some View {
        AtlasMapView(flights: shown, globe: style == .globe, highlighted: airport, zoom: zoom) { code in
            airport = airport == code ? nil : code
        }
        .overlay(alignment: .topTrailing) { MapZoomButtons(zoom: zoom).padding(.top, 4) }
        .overlay(alignment: .bottomLeading) { mapSummary }
        .ignoresSafeArea(edges: .top)
    }

    private var mapSummary: some View {
        let s = TripStats(flights: shown)
        return HStack(spacing: 14) {
            summary("\(s.count)", "flights")
            summary(Self.distance(s.totalKm), "flown")
            summary("\(s.airports.count)", "airports")
            summary("\(s.countries.count)", s.countries.count == 1 ? "country" : "countries")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(14)
    }

    private func summary(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            Picker("", selection: $side) {
                ForEach(Side.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(10)
            Divider()
            switch side {
            case .stats: ScrollView { AtlasStats(stats: TripStats(flights: shown), airport: $airport).padding(14) }
            case .flights: flightTable
            }
        }
        .background(.background)
    }

    private var flightTable: some View {
        Table(shown, selection: $selection) {
            TableColumn("Date") { f in Text(f.date.formatted(.dateTime.year().month(.abbreviated).day())).monospacedDigit() }
                .width(min: 80, ideal: 92)
            TableColumn("Flight") { f in
                HStack(spacing: 5) {
                    if let a = f.airline { AirlineLogo(code: a, size: 18, crop: 0.2, inset: 1) }
                    Text(f.flightCode ?? "—").foregroundStyle(f.flightCode == nil ? .tertiary : .primary)
                }
            }
            .width(min: 70, ideal: 86)
            TableColumn("Route") { f in Text("\(f.from) → \(f.to)").fontWeight(.medium) }
                .width(min: 80, ideal: 90)
            TableColumn("Distance") { f in Text(f.distanceKm.map(Self.distance) ?? "—").monospacedDigit().foregroundStyle(.secondary) }
                .width(min: 60, ideal: 70)
            TableColumn("Aircraft") { f in Text(f.aircraft ?? "").foregroundStyle(.secondary) }
                .width(min: 40, ideal: 60)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let f = history.flights.first(where: { $0.id == ids.first }) {
                Button("Edit Flight…") { editingFlight = f }
            }
            if !ids.isEmpty {
                Button("Remove \(ids.count == 1 ? "Flight" : "\(ids.count) Flights")", role: .destructive) {
                    history.remove(ids); selection.subtract(ids)
                }
            }
        }
        primaryAction: { ids in
            if ids.count == 1, let f = history.flights.first(where: { $0.id == ids.first }) { editingFlight = f }
        }
        .onDeleteCommand { history.remove(selection); selection = [] }
    }

    // MARK: Import / export

    private func chooseFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText,
                                 UTType(filenameExtension: "xlsx")!, UTType(filenameExtension: "xls")!]
        p.allowsMultipleSelection = false
        p.message = "Choose a CSV or Excel file of past flights"
        guard p.runModal() == .OK, let url = p.url else { return }
        Task { await importFile(url) }
    }

    private func importFile(_ url: URL) async {
        busy = true
        defer { busy = false }
        do {
            let r = try await HistoryImport.read(url)
            let added = history.add(r.flights)
            let dupes = r.flights.count - added
            skipped = r.skipped
            var parts = ["Added \(added) flight\(added == 1 ? "" : "s") from \(url.lastPathComponent)"]
            if dupes > 0 { parts.append("\(dupes) already there") }
            if !r.skipped.isEmpty { parts.append("\(r.skipped.count) row\(r.skipped.count == 1 ? "" : "s") skipped") }
            show(parts.joined(separator: " · "))
        } catch {
            skipped = []
            show(error.localizedDescription)
        }
    }

    private func importCalendar() async {
        if upcoming.access != .granted {
            upcoming.requestAccess()
            for _ in 0..<60 where upcoming.access == .unknown { try? await Task.sleep(for: .milliseconds(500)) }
            guard upcoming.access == .granted else { show("Jet Setter needs calendar access to find past flights."); return }
        }
        busy = true
        defer { busy = false }
        let n = await history.importCalendar(upcoming)
        skipped = []
        show(n == 0 ? "No new past flights found in your calendars (last 10 years)."
                    : "Added \(n) flight\(n == 1 ? "" : "s") from your calendars.")
    }

    private func export() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        p.nameFieldStringValue = "Flight History.csv"
        guard p.runModal() == .OK, let url = p.url else { return }
        try? history.csv().write(to: url, atomically: true, encoding: .utf8)
    }

    private func show(_ text: String) {
        withAnimation { message = text }
        let current = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if message == current { withAnimation { message = nil } }
        }
    }

    @ViewBuilder
    private var banner: some View {
        if let m = message {
            HStack(spacing: 10) {
                Text(m).font(.callout)
                if !skipped.isEmpty { Button("Show Skipped Rows") { showSkipped = true }.buttonStyle(.link) }
                Button { withAnimation { message = nil } } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 6, y: 2)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var skippedSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Skipped rows").font(.headline)
            Text("These rows couldn't be read. Fix them in the file and import it again; flights already added won't be doubled up.")
                .font(.caption).foregroundStyle(.secondary)
            List(skipped, id: \.self) { Text($0).font(.callout).textSelection(.enabled) }
                .frame(minHeight: 220)
            HStack { Spacer(); Button("Done") { showSkipped = false }.keyboardShortcut(.defaultAction) }
        }
        .padding(18)
        .frame(width: 460)
    }

    static func distance(_ km: Double) -> String {
        Measurement(value: km, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}

// MARK: - Statistics

struct AtlasStats: View {
    let stats: TripStats
    @Binding var airport: String?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: columns, spacing: 10) {
                card("Flights", "\(stats.count)", symbol: "airplane")
                card("Distance", AtlasView.distance(stats.totalKm), symbol: "point.topleft.down.to.point.bottomright.curvepath")
                card("In the air", stats.hours >= 48 ? "\(String(format: "%.1f", stats.hours / 24)) days" : "\(Int(stats.hours.rounded())) h", symbol: "clock")
                card("Airports", "\(stats.airports.count)", symbol: "building.columns")
                card("Countries", "\(stats.countries.count)", symbol: "globe")
                card("Airlines", "\(stats.airlines.count)", symbol: "tag")
            }
            fun
            if stats.byYear.count > 1 { perYear }
            if let l = stats.longest, let s = stats.shortest, l.id != s.id { extremes(l, s) }
            ranking("Top airports", stats.topAirports, unit: "visit") { code in
                Button { airport = airport == code ? nil : code } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(code).font(.callout.weight(.semibold))
                        if let c = Places.cityFor(code) { Text(c).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                .buttonStyle(.plain)
            }
            ranking("Top airlines", stats.topAirlines, unit: "flight") { code in
                HStack(spacing: 6) {
                    AirlineLogo(code: code, size: 22, crop: 0.2, inset: 2)
                    Text(Places.airlineName(code) ?? code).font(.callout).lineLimit(1)
                }
            }
            ranking("Top routes", stats.topRoutes, unit: "flight") { Text($0).font(.callout.weight(.medium)) }
            if !stats.topAircraft.isEmpty {
                ranking("Aircraft", stats.topAircraft, unit: "flight") { code in
                    Text(AircraftType.lookup(code)?.name ?? code).font(.callout).lineLimit(1)
                }
            }
            Text("Distances are great-circle between airports; hours in the air are estimated from them.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func card(_ title: String, _ value: String, sub: String? = nil, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if let sub { Text(sub).font(.caption2).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private var fun: some View {
        HStack(spacing: 10) {
            Image(systemName: "moon.stars.fill").font(.title2).foregroundStyle(.yellow.gradient)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(String(format: "%.1f", stats.aroundEarth))× around the Earth")
                    .font(.callout.weight(.semibold))
                Text(stats.toMoon >= 1
                     ? "\(String(format: "%.1f", stats.toMoon))× the distance to the Moon"
                     : "\(Int((stats.toMoon * 100).rounded()))% of the way to the Moon")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LinearGradient(colors: [.indigo.opacity(0.25), .blue.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 10))
    }

    private var perYear: some View {
        VStack(alignment: .leading, spacing: 6) {
            header("Flights per year")
            Chart(stats.byYear, id: \.year) { y in
                BarMark(x: .value("Year", String(y.year)), y: .value("Flights", y.count))
                    .foregroundStyle(Color.accentColor.gradient)
                    .cornerRadius(3)
                    .annotation(position: .top) { Text("\(y.count)").font(.caption2).foregroundStyle(.secondary) }
            }
            .chartYAxis(.hidden)
            .frame(height: 130)
        }
    }

    private func extremes(_ l: PastFlight, _ s: PastFlight) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header("Longest and shortest")
            ForEach([("arrow.up.right", l), ("arrow.down.right", s)], id: \.1.id) { symbol, f in
                HStack {
                    Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16)
                    Text("\(f.from) → \(f.to)").font(.callout.weight(.medium))
                    Text(f.date.formatted(.dateTime.month(.abbreviated).year())).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(f.distanceKm.map(AtlasView.distance) ?? "").font(.callout).monospacedDigit()
                }
            }
        }
    }

    private func ranking<Label: View>(_ title: String, _ items: [(code: String, count: Int)], unit: String,
                                      @ViewBuilder label: @escaping (String) -> Label) -> some View {
        let top = Array(items.prefix(6))
        let most = max(top.first?.count ?? 1, 1)
        return VStack(alignment: .leading, spacing: 6) {
            header(title)
            ForEach(top, id: \.code) { item in
                HStack(spacing: 8) {
                    label(item.code)
                    Spacer(minLength: 6)
                    GeometryReader { g in
                        Capsule().fill(Color.accentColor.opacity(0.75))
                            .frame(width: max(4, g.size.width * Double(item.count) / Double(most)))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(width: 70, height: 6)
                    Text("\(item.count)").font(.callout).monospacedDigit().frame(minWidth: 22, alignment: .trailing)
                }
                .help("\(item.count) \(unit)\(item.count == 1 ? "" : "s")")
            }
        }
    }

    private func header(_ s: String) -> some View {
        Text(s.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.5)
    }
}

// MARK: - Map

/// Every route flown as a great-circle arc (thicker when flown more), and every
/// airport as a dot (bigger when visited more). Click an airport to filter.
struct AtlasMapView: NSViewRepresentable {
    let flights: [PastFlight]
    let globe: Bool
    let highlighted: String?
    let zoom: MapZoom
    let select: (String) -> Void
    /// Fit to where most of the flying is (the busiest airports, not every far-off trip).
    var focusBusiest = false
    var padding = NSEdgeInsets(top: 60, left: 50, bottom: 90, right: 50)

    struct Leg: Hashable { let a: String; let b: String }

    /// A route's line. MapKit makes these through a factory that only allocates its own
    /// class, so a subclass can't add stored properties: the times flown and whether it's
    /// highlighted ride in the title, as "count|lit".
    static func routeLine(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, count: Int, lit: Bool) -> MKGeodesicPolyline {
        let line = MKGeodesicPolyline(coordinates: [a, b], count: 2)
        line.title = "\(count)|\(lit ? 1 : 0)"
        return line
    }

    static func info(_ line: MKPolyline) -> (count: Int, lit: Bool) {
        let parts = (line.title ?? "1|1").split(separator: "|")
        return (Int(parts.first ?? "1") ?? 1, parts.last == "1")
    }

    final class Stop: NSObject, MKAnnotation {
        let code: String
        let visits: Int
        let lit: Bool
        let coordinate: CLLocationCoordinate2D
        var title: String? { code }
        var subtitle: String? { [Places.cityFor(code), "\(visits) visit\(visits == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " · ") }
        init(code: String, visits: Int, lit: Bool, coordinate: CLLocationCoordinate2D) {
            self.code = code; self.visits = visits; self.lit = lit; self.coordinate = coordinate
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ZoomableMapView {
        let m = ZoomableMapView()
        m.delegate = context.coordinator
        m.showsCompass = true
        m.showsZoomControls = false
        m.isPitchEnabled = true
        m.isRotateEnabled = true
        zoom.map = m
        configure(m)
        return m
    }

    func updateNSView(_ m: ZoomableMapView, context: Context) {
        context.coordinator.parent = self
        configure(m)
        let sig = flights.map(\.key).joined() + (highlighted ?? "")
        guard sig != context.coordinator.signature else { return }
        let refit = context.coordinator.signature.isEmpty || context.coordinator.flightKeys != Set(flights.map(\.key))
        context.coordinator.signature = sig
        context.coordinator.flightKeys = Set(flights.map(\.key))
        draw(m, refit: refit)
    }

    private func configure(_ m: MKMapView) {
        let want = globe ? "globe" : "map"
        guard m.identifier?.rawValue != want else { return }
        m.identifier = NSUserInterfaceItemIdentifier(want)
        if globe {
            m.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
        } else {
            let c = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            c.pointOfInterestFilter = .excludingAll
            m.preferredConfiguration = c
        }
    }

    private func draw(_ m: MKMapView, refit: Bool) {
        m.removeOverlays(m.overlays)
        m.removeAnnotations(m.annotations)
        var legs: [Leg: Int] = [:]
        var visits: [String: Int] = [:]
        for f in flights {
            let k = f.from < f.to ? Leg(a: f.from, b: f.to) : Leg(a: f.to, b: f.from)
            legs[k, default: 0] += 1
            visits[f.from, default: 0] += 1
            visits[f.to, default: 0] += 1
        }
        func coord(_ c: String) -> CLLocationCoordinate2D? {
            Places.location(c).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        }
        var lines: [MKGeodesicPolyline] = []
        for (leg, n) in legs {
            guard let a = coord(leg.a), let b = coord(leg.b) else { continue }
            let lit = highlighted == nil || leg.a == highlighted || leg.b == highlighted
            lines.append(Self.routeLine(a, b, count: n, lit: lit))
        }
        // Dim lines underneath, lit ones on top.
        m.addOverlays(lines.sorted { !Self.info($0).lit && Self.info($1).lit }, level: .aboveRoads)
        var stops: [Stop] = []
        for (code, n) in visits {
            guard let c = coord(code) else { continue }
            let lit = highlighted == nil || code == highlighted
                || legs.keys.contains { ($0.a == code && $0.b == highlighted) || ($0.b == code && $0.a == highlighted) }
            stops.append(Stop(code: code, visits: n, lit: lit, coordinate: c))
        }
        m.addAnnotations(stops)
        if refit, !lines.isEmpty {
            var rect = focusBusiest ? Self.busiest(visits) ?? .null : .null
            if rect.isNull { rect = lines.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) } }
            // A single short hop: don't zoom right in.
            if rect.size.width < 2_000_000 { rect = rect.insetBy(dx: -1_000_000, dy: -1_000_000) }
            m.setVisibleMapRect(rect, edgePadding: padding, animated: false)
        }
    }

    /// The area holding most visits: airports nearest the visit-weighted middle
    /// (a weighted median, so a few long-haul trips don't drag it), taken until they
    /// cover 85% of all visits.
    static func busiest(_ visits: [String: Int]) -> MKMapRect? {
        let spots = visits.compactMap { code, n -> (MKMapPoint, Int)? in
            guard let l = Places.location(code) else { return nil }
            return (MKMapPoint(CLLocationCoordinate2D(latitude: l.lat, longitude: l.lon)), n)
        }
        let total = spots.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return nil }
        func median(_ key: (MKMapPoint) -> Double) -> Double {
            var acc = 0
            for (p, n) in spots.sorted(by: { key($0.0) < key($1.0) }) {
                acc += n
                if acc * 2 >= total { return key(p) }
            }
            return 0
        }
        let mid = MKMapPoint(x: median { $0.x }, y: median { $0.y })
        var rect = MKMapRect.null
        var covered = 0
        for (p, n) in spots.sorted(by: { $0.0.distance(to: mid) < $1.0.distance(to: mid) }) {
            rect = rect.union(MKMapRect(origin: p, size: MKMapSize(width: 0, height: 0)))
            covered += n
            if Double(covered) >= Double(total) * 0.85 { break }
        }
        return rect
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: AtlasMapView
        var signature = ""
        var flightKeys = Set<String>()
        init(_ p: AtlasMapView) { parent = p }

        func mapView(_ m: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            let (count, lit) = AtlasMapView.info(line)
            let globe = parent.globe
            let base: NSColor = globe ? NSColor(calibratedRed: 1, green: 0.78, blue: 0.3, alpha: 1) : .systemBlue
            r.strokeColor = lit ? base.withAlphaComponent(globe ? 0.9 : 0.75) : base.withAlphaComponent(0.15)
            r.lineWidth = min(1.5 + log2(Double(count)) * 1.2, 6)
            r.lineCap = .round
            return r
        }

        func mapView(_ m: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let s = annotation as? Stop else { return nil }
            let id = "stop"
            let v = m.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: s, reuseIdentifier: id)
            v.annotation = s
            v.canShowCallout = false
            let d = min(6 + log2(Double(s.visits)) * 3, 16)
            v.image = Self.dot(diameter: d, selected: s.code == parent.highlighted, globe: parent.globe)
            v.alphaValue = s.lit ? 1 : 0.35
            v.toolTip = [s.title, s.subtitle].compactMap { $0 }.joined(separator: "\n")
            v.displayPriority = .required
            v.collisionMode = .circle
            return v
        }

        func mapView(_ m: MKMapView, didSelect view: MKAnnotationView) {
            guard let s = view.annotation as? Stop else { return }
            parent.select(s.code)
            m.deselectAnnotation(s, animated: false)
        }

        static func dot(diameter d: CGFloat, selected: Bool, globe: Bool) -> NSImage {
            let size = d + 4
            return NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
                let r = NSRect(x: 2, y: 2, width: d, height: d)
                let fill: NSColor = selected ? .systemRed : (globe ? .white : .systemBlue)
                fill.setFill()
                NSBezierPath(ovalIn: r).fill()
                (globe ? NSColor.black.withAlphaComponent(0.5) : NSColor.white).setStroke()
                let p = NSBezierPath(ovalIn: r)
                p.lineWidth = 1.5
                p.stroke()
                return true
            }
        }
    }
}
