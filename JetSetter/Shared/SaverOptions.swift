import Foundation

/// The screen saver's own options (globe or map, day or night, photos), set in its
/// Options window: in System Settings › Screen Saver, or in Screen Savior.
///
/// Shared by the app and the screen saver. They're saved next to the feed, in
/// ~/Library/Application Support/Jet Setter/Screen Saver/options.json. The system's
/// screen saver host is sandboxed and can't write there, so when it saves them they go
/// in its container instead; whichever copy was saved last wins.
struct SaverOptions: Codable, Equatable {
    var style = "globe"
    /// "day", "night", or "sun": lit as the sun lit the Earth when each flight flew.
    var time = "sun"
    var photos = true
    var saved = Date.distantPast

    var night: Bool { time == "night" }

    init(style: String = "globe", time: String = "sun", photos: Bool = true) {
        self.style = style
        self.time = time
        self.photos = photos
    }

    private enum CodingKeys: String, CodingKey { case style, time, night, photos, saved }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(String.self, forKey: .style) ?? "globe"
        // Before "sun", only day or night.
        time = try c.decodeIfPresent(String.self, forKey: .time)
            ?? ((try c.decodeIfPresent(Bool.self, forKey: .night)) == true ? "night" : "day")
        photos = try c.decodeIfPresent(Bool.self, forKey: .photos) ?? true
        saved = try c.decodeIfPresent(Date.self, forKey: .saved) ?? .distantPast
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(style, forKey: .style)
        try c.encode(time, forKey: .time)
        try c.encode(photos, forKey: .photos)
        try c.encode(saved, forKey: .saved)
    }

    /// The real home folder: inside the sandboxed host, NSHomeDirectory() is its container.
    static var home: URL {
        let path = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static var mainFile: URL {
        if let test = ProcessInfo.processInfo.environment["JETSETTER_SAVER_FOLDER"] {
            return URL(fileURLWithPath: test, isDirectory: true).appendingPathComponent("options.json")
        }
        return home.appendingPathComponent("Library/Application Support/Jet Setter/Screen Saver/options.json")
    }

    /// Where the system's screen saver host keeps them.
    static var hostFile: URL {
        home.appendingPathComponent("Library/Containers/com.apple.ScreenSaver.Engine.legacyScreenSaver/Data"
                                    + "/Library/Application Support/Jet Setter/options.json")
    }

    /// Whether any copy has been saved yet.
    static var exists: Bool {
        [mainFile, hostFile].contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func load() -> SaverOptions {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return [mainFile, hostFile]
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? d.decode(SaverOptions.self, from: $0) } }
            .max { $0.saved < $1.saved } ?? SaverOptions()
    }

    func save() {
        var o = self
        o.saved = Date()
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? e.encode(o) else { return }
        // In the sandboxed host, NSHomeDirectory() is the container, so this is hostFile.
        let fallback = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support/Jet Setter/options.json")
        for url in [Self.mainFile, fallback] {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? data.write(to: url, options: .atomic)) != nil { return }
        }
    }
}
