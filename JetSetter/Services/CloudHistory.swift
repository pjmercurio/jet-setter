import Foundation

/// What history.json holds: the flights, and the flights deleted (by key, with when),
/// so a deletion on one Mac also removes the flight on the others.
struct HistoryFile: Codable, Equatable, Sendable {
    var flights: [PastFlight]
    var tombstones: [String: Date]

    init(flights: [PastFlight], tombstones: [String: Date]) {
        self.flights = flights
        self.tombstones = tombstones
    }

    private enum CodingKeys: String, CodingKey { case flights, removed, removedAt }

    /// Deletions saved before sync existed carry no date; they count as long ago.
    private static let legacyDeletion = Date(timeIntervalSince1970: 0)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        flights = Self.sorted(try c.decode([PastFlight].self, forKey: .flights))
        var t = try c.decodeIfPresent([String: Date].self, forKey: .removedAt) ?? [:]
        for k in try c.decodeIfPresent([String].self, forKey: .removed) ?? [] where t[k] == nil {
            t[k] = Self.legacyDeletion
        }
        tombstones = t
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(flights, forKey: .flights)
        try c.encode(tombstones.keys.sorted(), forKey: .removed)
        try c.encode(tombstones, forKey: .removedAt)
    }

    static func decode(_ data: Data) -> HistoryFile? {
        try? JSONDecoder().decode(HistoryFile.self, from: data)
    }

    func encoded() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }

    /// Newest first; ties broken the same way on every Mac, so the file doesn't flip-flop.
    static func sorted(_ list: [PastFlight]) -> [PastFlight] {
        list.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.key != $1.key { return $0.key < $1.key }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Both copies together: the newer edit of each flight wins, the same flight added on
    /// two Macs is kept once, and a deletion removes copies older than it.
    static func merge(_ a: HistoryFile, _ b: HistoryFile) -> HistoryFile {
        var tombs = a.tombstones
        for (k, t) in b.tombstones { tombs[k] = max(tombs[k] ?? t, t) }

        var byID: [UUID: PastFlight] = [:]
        for f in a.flights + b.flights {
            if let old = byID[f.id], !newer(f, than: old) { continue }
            byID[f.id] = f
        }
        var byKey: [String: PastFlight] = [:]
        for f in byID.values {
            if let old = byKey[f.key], !newer(f, than: old) { continue }
            byKey[f.key] = f
        }
        let kept = byKey.values.filter { f in
            guard let gone = tombs[f.key] else { return true }
            return (f.modified ?? .distantPast) > gone
        }
        for f in kept { tombs[f.key] = nil }
        return HistoryFile(flights: sorted(kept), tombstones: tombs)
    }

    private static func newer(_ x: PastFlight, than y: PastFlight) -> Bool {
        let mx = x.modified ?? .distantPast, my = y.modified ?? .distantPast
        if mx != my { return mx > my }
        if x == y { return false }
        // Same time, different content: pick the same one everywhere.
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let sx = (try? e.encode(x)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let sy = (try? e.encode(y)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return sx > sy
    }
}

/// The copy of history.json in iCloud Drive (iCloud Drive/Jet Setter/history.json).
/// A plain file, so it needs no iCloud entitlement; macOS asks once for access.
enum CloudHistory {
    struct Failure: Error { let message: String }

    static var drive: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }
    static var folder: URL { drive.appendingPathComponent("Jet Setter", isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("history.json") }

    static func modificationDate() -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Reads the iCloud copy (and any conflicting copies iCloud kept), merges this Mac's
    /// history in, and writes the result back if it changed. Runs off the main thread:
    /// the first read may wait for iCloud to download the file.
    static func exchange(_ local: HistoryFile) -> Result<(HistoryFile, Date?), Failure> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: drive.path) else {
            return .failure(Failure(message: "iCloud Drive is off on this Mac. Turn it on in System Settings › Apple Account › iCloud."))
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return .failure(describe(error))
        }

        var remote: HistoryFile?
        if fm.fileExists(atPath: file.path) {
            var readError: Error?
            var coordError: NSError?
            var data: Data?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordError) { u in
                do { data = try Data(contentsOf: u) } catch { readError = error }
            }
            if let e = readError ?? coordError { return .failure(describe(e)) }
            guard let d = data, let h = HistoryFile.decode(d) else {
                return .failure(Failure(message: "The history file in iCloud Drive couldn't be read, so it was left alone."))
            }
            remote = h
        }

        var merged = remote.map { HistoryFile.merge($0, local) } ?? local
        let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? []
        for v in conflicts {
            if let d = try? Data(contentsOf: v.url), let h = HistoryFile.decode(d) {
                merged = HistoryFile.merge(merged, h)
            }
        }

        if merged != remote || !conflicts.isEmpty {
            var writeError: Error?
            var coordError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { u in
                do { try merged.encoded().write(to: u, options: .atomic) } catch { writeError = error }
            }
            if let e = writeError ?? coordError { return .failure(describe(e)) }
            if !conflicts.isEmpty {
                conflicts.forEach { $0.isResolved = true }
                try? NSFileVersion.removeOtherVersionsOfItem(at: file)
            }
        }
        return .success((merged, modificationDate()))
    }

    static func describe(_ error: Error) -> Failure {
        let e = error as NSError
        let denied = (e.domain == NSCocoaErrorDomain && [257, 513].contains(e.code))
            || (e.domain == NSPOSIXErrorDomain && [1, 13].contains(e.code))
        if denied {
            return Failure(message: "Jet Setter isn't allowed to use iCloud Drive. Allow it in System Settings › Privacy & Security › Files & Folders.")
        }
        return Failure(message: e.localizedDescription)
    }
}
