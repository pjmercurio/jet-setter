import Foundation

/// Where Jet Setter keeps its files, and the one-time move from when the app was
/// called Flights (bundle local.flights.Flights, folder Application Support/Flights).
enum AppData {
    static let oldBundleID = "local.flights.Flights"

    /// ~/Library/Application Support/Jet Setter
    static let folder: URL = {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Jet Setter", isDirectory: true)
        let old = support.appendingPathComponent("Flights", isDirectory: true)
        if !fm.fileExists(atPath: dir.path), fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: dir)
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }()

    /// Copies settings saved under the old name (tab, gauge style, tracked flights,
    /// home airport…) into this app's, once. Call before any store is made.
    static func migrate() {
        let d = UserDefaults.standard
        let done = "migratedFromFlights"
        guard !d.bool(forKey: done) else { return }
        let domain = oldBundleID as CFString
        if let keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String],
           let values = CFPreferencesCopyMultiple(keys as CFArray, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] {
            for (k, v) in values where d.object(forKey: k) == nil && !k.hasPrefix("NS") {
                d.set(v, forKey: k)
            }
        }
        d.set(true, forKey: done)
        _ = folder
    }
}
