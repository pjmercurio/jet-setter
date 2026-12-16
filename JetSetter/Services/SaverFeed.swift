import AppKit
import CoreLocation
import Foundation
import Photos

/// What the Jet Setter screen saver shows: each route flown once, the visits behind it
/// (weighted toward trips that look like holidays), and a few photos from each visit.
///
/// The app writes it to ~/Library/Application Support/Jet Setter/Screen Saver, with the
/// photos copied in as small JPEGs. The screen saver only reads that folder, so it
/// needs no Photos access of its own (the system's screen saver host is sandboxed but
/// may read any file), and the same files work in Screen Savior.
struct SaverFeed: Codable {
    var version = 1
    var style: String
    /// Night: a moonlit Earth with your cities lit.
    var night: Bool?
    var generated: Date
    var routes: [Route]

    struct Stop: Codable, Hashable {
        var code: String
        var city: String
        var lat: Double
        var lon: Double
    }

    struct Visit: Codable {
        var date: Date
        /// Nights until the next flight out, when known.
        var nights: Int?
        var weight: Double
        /// File names in the photos folder.
        var photos: [String]
        /// Which of those are favourites, which the screen saver shows first.
        var favourites: [String]?
        /// When the flight took off and landed, when its times are known: the screen
        /// saver lights the Earth as the sun did then.
        var departs: Date?
        var arrives: Date?
    }

    struct Route: Codable {
        var from: Stop
        var to: Stop
        var weight: Double
        var visits: [Visit]
    }
}

@MainActor
final class SaverFeedBuilder: ObservableObject {
    static let shared = SaverFeedBuilder()

    // Where these options were kept before the screen saver had its own Options window.
    private static let styleKey = "saverStyle"
    private static let photosKey = "saverPhotos"
    private static let nightKey = "saverNight"
    private static let builtKey = "saverFeedBuilt"
    /// Bumped when the photo picking changes, so the next launch picks again.
    private static let rulesKey = "saverPhotoRules"
    private static let rules = 4   // 2: every favourite is added; 3: and marked as such; 4: flight times

    @Published private(set) var building = false
    @Published private(set) var summary: String?
    @Published private(set) var photoProblem: String?

    nonisolated static var folder: URL { AppData.folder.appendingPathComponent("Screen Saver", isDirectory: true) }
    nonisolated static var feedFile: URL { folder.appendingPathComponent("feed.json") }
    nonisolated static var earthFile: URL { folder.appendingPathComponent("earth.jpg") }
    private static let earthKey = "saverEarthVersion"

    /// The globe's satellite picture, made once by the app (see EarthTexture).
    private var needsEarth: Bool {
        !FileManager.default.fileExists(atPath: Self.earthFile.path)
            || UserDefaults.standard.integer(forKey: Self.earthKey) != EarthTexture.version
    }

    nonisolated static var photoFolder: URL { folder.appendingPathComponent("Photos", isDirectory: true) }

    private var pending: Task<Void, Never>?

    private init() {
        Self.moveOptions()
        if let d = try? Data(contentsOf: Self.feedFile), let f = try? JSONDecoder().decode(SaverFeed.self, from: d) {
            summary = Self.describe(f)
        }
    }

    /// Saves the options as set in the app before, for the screen saver's Options window.
    private static func moveOptions() {
        guard !SaverOptions.exists else { return }
        let d = UserDefaults.standard
        guard d.object(forKey: styleKey) != nil || d.object(forKey: nightKey) != nil || d.object(forKey: photosKey) != nil
        else { return }
        SaverOptions(style: d.string(forKey: styleKey) ?? "globe", time: d.bool(forKey: nightKey) ? "night" : "day",
                     photos: d.object(forKey: photosKey) == nil || d.bool(forKey: photosKey)).save()
    }

    /// Whether anything uses the feed: the screen saver is installed here or Screen Savior is.
    static var wanted: Bool { SaverInstaller.installed || SaverInstaller.screenSaviorURL != nil }

    /// Rebuilds soon (after the history settles), if the screen saver is in use.
    func scheduleRebuild(after seconds: Double = 20) {
        guard Self.wanted else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let h = (NSApp.delegate as? AppDelegate)?.history else { return }
            await build(h.flights)
        }
    }

    /// Daily, so the photos change from day to day.
    func rebuildIfStale() {
        let last = UserDefaults.standard.object(forKey: Self.builtKey) as? Date ?? .distantPast
        let photosMissing = SaverOptions.load().photos
            && ((try? FileManager.default.contentsOfDirectory(atPath: Self.photoFolder.path))?.isEmpty ?? true)
        // Close-ups still to make (making them stops if the app quits).
        let detailMissing = (try? Data(contentsOf: Self.feedFile))
            .flatMap { try? JSONDecoder().decode(SaverFeed.self, from: $0) }
            .map { f in f.routes.flatMap { [$0.from.code, $0.to.code] }
                .contains { !FileManager.default.fileExists(atPath: AirportDetail.file($0).path) } } ?? false
        let oldRules = UserDefaults.standard.integer(forKey: Self.rulesKey) < Self.rules
        if Date().timeIntervalSince(last) > 20 * 3600 || needsEarth || photosMissing || detailMissing || oldRules {
            scheduleRebuild(after: 5)
        }
    }

    func build(_ flights: [PastFlight]) async {
        guard !building else { return }
        building = true
        defer { building = false }
        await Places.loadDirectories()

        let options = SaverOptions.load()
        var visits = Self.plan(flights)
        // Photos are picked whenever Jet Setter may see them, so turning them on in the
        // screen saver's options shows them straight away. It asks only if they're wanted.
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if options.photos, status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        if status == .authorized {
            photoProblem = nil
            visits = await Task.detached(priority: .utility) { Self.attachPhotos(visits) }.value
        } else {
            // No access right now: keep showing the photos picked before.
            photoProblem = options.photos
                ? "Jet Setter can’t see your photos. Allow it in System Settings › Privacy & Security › Photos." : nil
            visits = Self.keepPrevious(visits)
        }
        if needsEarth {
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try await EarthTexture.make(to: Self.earthFile)
                UserDefaults.standard.set(EarthTexture.version, forKey: Self.earthKey)
            } catch {}
        }
        let feed = SaverFeed(style: options.style, night: options.night,
                             generated: Date(), routes: Self.routes(visits))
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(feed) { try? d.write(to: Self.feedFile, options: .atomic) }
        UserDefaults.standard.set(Date(), forKey: Self.builtKey)
        UserDefaults.standard.set(Self.rules, forKey: Self.rulesKey)
        summary = Self.describe(feed)

        // Close-ups for the low parts of each flight; the screen saver uses them once they're there.
        let stops = feed.routes.sorted { $0.weight > $1.weight }.flatMap { [$0.to, $0.from] }
        await AirportDetail.update(stops)
    }

    /// The photos the last feed had for each visit, where the files are still there.
    static func keepPrevious(_ landings: [Landing]) -> [Landing] {
        guard let d = try? Data(contentsOf: feedFile), let old = try? JSONDecoder().decode(SaverFeed.self, from: d) else { return landings }
        var byVisit: [String: [String]] = [:]
        for r in old.routes {
            for v in r.visits where !v.photos.isEmpty {
                byVisit["\(r.from.code)-\(r.to.code)|\(v.date.timeIntervalSince1970)"] = v.photos
            }
        }
        let fm = FileManager.default
        return landings.map { l in
            var l = l
            l.photos = (byVisit["\(l.from.code)-\(l.to.code)|\(l.date.timeIntervalSince1970)"] ?? [])
                .filter { fm.fileExists(atPath: photoFolder.appendingPathComponent($0).path) }
            return l
        }
    }

    static func describe(_ f: SaverFeed) -> String {
        let photos = Set(f.routes.flatMap { $0.visits.flatMap(\.photos) }).count
        return "\(f.routes.count) route\(f.routes.count == 1 ? "" : "s")"
            + (photos > 0 ? " · \(photos) photo\(photos == 1 ? "" : "s")" : "")
    }

    // MARK: Trips

    /// One landing somewhere, and how long until the next flight out.
    struct Landing: Sendable {
        var from: SaverFeed.Stop
        var to: SaverFeed.Stop
        var date: Date
        var stayEnd: Date
        var nights: Int?
        var weight: Double
        var connection: Bool
        var atHome: Bool
        var photos: [String] = []
        var favourites: [String] = []
        var departs: Date?
        var arrives: Date?
    }

    /// The moments a flight took off and landed, from its day and its local times at
    /// each airport. Without an arrival time, about how long the flight would take.
    static func times(_ f: PastFlight, _ a: SaverFeed.Stop, _ b: SaverFeed.Stop) -> (Date, Date)? {
        guard let dep = f.departs, let fromZone = Places.location(a.code)?.tz else { return nil }
        // Imported flights are a day at midnight here; tracked and calendar ones are the moment itself.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = f.source == .imported ? .current : fromZone
        let day = cal.dateComponents([.year, .month, .day], from: f.date)
        func at(_ hhmm: String, _ zone: TimeZone) -> Date? {
            let parts = hhmm.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            var c = day
            c.hour = parts[0]; c.minute = parts[1]; c.timeZone = zone
            return Calendar(identifier: .gregorian).date(from: c)
        }
        guard let start = at(dep, fromZone) else { return nil }
        let guess = start.addingTimeInterval(1800 + km(a.lat, a.lon, b.lat, b.lon) / 820 * 3600)
        guard let arr = f.arrives, let toZone = Places.location(b.code)?.tz, var end = at(arr, toZone) else {
            return (start, guess)
        }
        // Landing on a later (or, across the date line, earlier) day.
        while end <= start { end = end.addingTimeInterval(86_400) }
        while end.timeIntervalSince(start) > 86_400 { end = end.addingTimeInterval(-86_400) }
        return end.timeIntervalSince(start) < 20 * 3600 ? (start, end) : (start, guess)
    }

    /// Works out each landing's stay and how holiday-like it looks.
    static func plan(_ flights: [PastFlight]) -> [Landing] {
        let list = flights.sorted { $0.date < $1.date }
        func stop(_ code: String) -> SaverFeed.Stop? {
            guard let l = Places.location(code) else { return nil }
            return SaverFeed.Stop(code: code, city: Places.cityFor(code) ?? Places.airportName(code) ?? code, lat: l.lat, lon: l.lon)
        }
        // Home: the airport visited most, and anywhere within 80 km of it (SFO, OAK, SJC…).
        var counts: [String: Int] = [:]
        for f in list { counts[f.from, default: 0] += 1; counts[f.to, default: 0] += 1 }
        let homeCode = counts.max { $0.value < $1.value }?.key
        let home = homeCode.flatMap { Places.location($0) }
        func isHome(_ s: SaverFeed.Stop) -> Bool {
            guard let h = home else { return false }
            return km(h.lat, h.lon, s.lat, s.lon) < 80
        }

        var out: [Landing] = []
        for (i, f) in list.enumerated() {
            guard f.from != f.to, let a = stop(f.from), let b = stop(f.to) else { continue }
            // Flights with dates but no times share a timestamp, so take the next one in order.
            let next = i + 1 < list.count ? list[i + 1] : nil
            let gap = next.map { $0.date.timeIntervalSince(f.date) }
            let nights = gap.flatMap { $0 < 45 * 86_400 ? Int(($0 / 86_400).rounded(.down)) : nil }
            // Flying on from the same place within the day: a connection, not a stay.
            let connection = (gap ?? .infinity) < 20 * 3600 && next.map { $0.from == f.to || $0.from == b.code } == true
            let atHome = isHome(b)
            let stayEnd = f.date.addingTimeInterval(min(gap ?? 7 * 86_400, (atHome ? 5 : 21) * 86_400))
            var w: Double
            if connection { w = 0.3 }
            else if atHome { w = 0.5 }
            else if let n = nights {
                switch n {
                case 0...1: w = 1.2          // a quick (work?) trip
                case 2...16: w = 3.0         // a few days to a couple of weeks: a holiday
                default: w = 1.8             // a long stay
                }
            } else { w = 1.8 }
            let t = times(f, a, b)
            out.append(Landing(from: a, to: b, date: f.date, stayEnd: stayEnd, nights: nights, weight: w,
                               connection: connection, atHome: atHome, departs: t?.0, arrives: t?.1))
        }
        return out
    }

    static func routes(_ landings: [Landing]) -> [SaverFeed.Route] {
        var byRoute: [String: SaverFeed.Route] = [:]
        for l in landings {
            let id = "\(l.from.code)-\(l.to.code)"
            let v = SaverFeed.Visit(date: l.date, nights: l.nights, weight: l.weight, photos: l.photos,
                                    favourites: l.favourites, departs: l.departs, arrives: l.arrives)
            var r = byRoute[id] ?? SaverFeed.Route(from: l.from, to: l.to, weight: 0, visits: [])
            r.visits.append(v)
            // The route counts as its best visit, a little more when there are photos to show.
            r.weight = max(r.weight, l.weight * (l.photos.isEmpty ? 1 : 1.5))
            byRoute[id] = r
        }
        return byRoute.values.sorted { $0.weight > $1.weight }
    }

    private static func km(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        CLLocation(latitude: a, longitude: b).distance(from: CLLocation(latitude: c, longitude: d)) / 1000
    }

    // MARK: Photos

    nonisolated private static let maxPhotos = 420

    /// Finds photos taken near each destination during the stay, and copies in every
    /// favourite plus a few others.
    nonisolated static func attachPhotos(_ landings: [Landing]) -> [Landing] {
        let fm = FileManager.default
        try? fm.createDirectory(at: photoFolder, withIntermediateDirectories: true)
        var result = landings
        var used = Set<String>()
        var total = 0
        // Holidays first, so they get photos before the budget runs out. Favourites are
        // always added, on top of the budget.
        let order = landings.indices.filter { !landings[$0].connection }
            .sorted { landings[$0].weight > landings[$1].weight }
        for i in order {
            let l = landings[i]
            let want = total < maxPhotos ? (l.atHome ? 2 : l.weight >= 3 ? 5 : 3) : 0
            let (favourites, others) = candidates(near: l.to, from: l.date.addingTimeInterval(-3 * 3600), to: l.stayEnd)
            var names: [String] = []
            var extra = 0
            func add(_ asset: PHAsset) -> Bool {
                let name = fileName(asset)
                guard !used.contains(name) else { return false }
                guard fm.fileExists(atPath: photoFolder.appendingPathComponent(name).path) || export(asset, as: name)
                else { return false }
                names.append(name)
                used.insert(name)
                return true
            }
            for asset in favourites { _ = add(asset) }
            result[i].favourites = names
            for asset in others where extra < want {
                if add(asset) { extra += 1 }
            }
            result[i].photos = names
            total += extra
        }
        // Photos no longer picked.
        for f in (try? fm.contentsOfDirectory(atPath: photoFolder.path)) ?? [] where !used.contains(f) {
            try? fm.removeItem(at: photoFolder.appendingPathComponent(f))
        }
        return result
    }

    /// Photos (not screenshots) from the stay, within 150 km of the airport: the favourites,
    /// and the others with a random handful spread over the stay first (a new pick each rebuild).
    nonisolated private static func candidates(near s: SaverFeed.Stop, from start: Date, to end: Date)
        -> (favourites: [PHAsset], others: [PHAsset]) {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@",
                                     PHAssetMediaType.image.rawValue, start as NSDate, end as NSDate)
        let fetched = PHAsset.fetchAssets(with: opts)
        let here = CLLocation(latitude: s.lat, longitude: s.lon)
        var list: [PHAsset] = []
        fetched.enumerateObjects { a, _, _ in
            guard !a.mediaSubtypes.contains(.photoScreenshot), let loc = a.location,
                  loc.distance(from: here) < 150_000, a.pixelWidth >= 800 || a.pixelHeight >= 800 else { return }
            list.append(a)
        }
        var rng = SystemRandomNumberGenerator()
        let favourites = list.filter(\.isFavorite).shuffled(using: &rng)
        let rest = list.filter { !$0.isFavorite }.shuffled(using: &rng)
        // Spread the rest over the stay rather than five from the first afternoon.
        let spread = rest.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        let step = max(1, spread.count / 6)
        let even = stride(from: Int.random(in: 0..<step), to: spread.count, by: step).map { spread[$0] }
        return (favourites, even.shuffled() + rest)
    }

    nonisolated private static func fileName(_ a: PHAsset) -> String {
        let safe = a.localIdentifier.replacingOccurrences(of: "/", with: "_")
        return safe + ".jpg"
    }

    nonisolated private static func export(_ asset: PHAsset, as name: String) -> Bool {
        let opts = PHImageRequestOptions()
        opts.isSynchronous = true
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .exact
        var image: NSImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1600, height: 1600),
                                              contentMode: .aspectFit, options: opts) { img, _ in image = img }
        guard let img = image, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { return false }
        return (try? jpg.write(to: photoFolder.appendingPathComponent(name), options: .atomic)) != nil
    }
}

/// Puts the screen saver (built into the app) in ~/Library/Screen Savers.
@MainActor
enum SaverInstaller {
    static let name = "Jet Setter.saver"
    static let screenSaviorID = "com.paulmercurio.ScreenSavior"

    static var bundled: URL? { Bundle.main.url(forResource: "Jet Setter", withExtension: "saver") }
    static var installedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Screen Savers", isDirectory: true).appendingPathComponent(name)
    }
    static var installed: Bool { FileManager.default.fileExists(atPath: installedURL.path) }
    static var screenSaviorURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: screenSaviorID) }

    private static func version(_ url: URL) -> String? {
        Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    static func install() throws {
        guard let src = bundled else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        try fm.createDirectory(at: installedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let replacing = installed
        if replacing { try fm.removeItem(at: installedURL) }
        try fm.copyItem(at: src, to: installedURL)
        if replacing {
            // The system keeps the old copy loaded until its host restarts.
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = ["legacyScreenSaver"]
            try? p.run()
        }
    }

    static func uninstall() {
        try? FileManager.default.trashItem(at: installedURL, resultingItemURL: nil)
    }

    /// After an app update, replaces an installed copy that's out of date.
    static func updateIfNeeded() {
        guard installed, let src = bundled, version(src) != version(installedURL) else { return }
        try? install()
    }

    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }
}
