import Foundation
import Security

/// API keys, in a private file (readable only by your user) under
/// ~/Library/Application Support/Flights, cached in memory.
///
/// Not the keychain: this app is signed locally, so every rebuild looks like a
/// new app to the keychain and it asks for your password again.
enum Keys {
    enum Name: String, CaseIterable {
        case duffel = "duffel-token"
        case travelpayouts = "travelpayouts-token"
        case marker = "travelpayouts-marker"
        case serpapi = "serpapi-key"
    }

    private static var cache: [String: String]?
    private static let lock = NSLock()

    private static var file: URL {
        AppData.folder.appendingPathComponent("keys.json")
    }

    private static func load() -> [String: String] {
        if let cache { return cache }
        var keys: [String: String] = [:]
        if let d = try? Data(contentsOf: file), let k = try? JSONDecoder().decode([String: String].self, from: d) {
            keys = k
        } else {
            // First run after the move: bring keys over from the keychain once.
            for n in Name.allCases { if let v = keychainValue(n) { keys[n.rawValue] = v } }
            if !keys.isEmpty { write(keys) }
        }
        cache = keys
        return keys
    }

    private static func write(_ keys: [String: String]) {
        guard let d = try? JSONEncoder().encode(keys) else { return }
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func value(_ name: Name) -> String? {
        lock.lock(); defer { lock.unlock() }
        let v = load()[name.rawValue]
        return v?.isEmpty == false ? v : nil
    }

    static func set(_ name: Name, _ value: String?) {
        lock.lock()
        var keys = load()
        let v = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        keys[name.rawValue] = v.isEmpty ? nil : v
        cache = keys
        write(keys)
        lock.unlock()
        NotificationCenter.default.post(name: .keysChanged, object: nil)
    }

    /// A usable Duffel key. Test tokens are ignored: they only return made-up
    /// "Duffel Airways" fares, so searches use Travelpayouts instead.
    static var hasDuffel: Bool { value(.duffel) != nil && !duffelIsTest }
    /// Duffel test tokens return made-up fares from "Duffel Airways".
    static var duffelIsTest: Bool { value(.duffel)?.hasPrefix("duffel_test_") ?? false }
    static var hasTravelpayouts: Bool { value(.travelpayouts) != nil }
    static var hasSerpApi: Bool { value(.serpapi) != nil }

    /// Where earlier versions kept the keys.
    private static func keychainValue(_ name: Name) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "local.flights.Flights",
                                kSecAttrAccount as String: name.rawValue,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }
}

extension Notification.Name {
    static let keysChanged = Notification.Name("FlightsKeysChanged")
}

/// Small preferences.
enum Prefs {
    static let currencyKey = "currency"
    static let homeKey = "homePlace"

    static var currency: String { UserDefaults.standard.string(forKey: currencyKey) ?? "USD" }

    static var home: Place? {
        get {
            guard let d = UserDefaults.standard.data(forKey: homeKey) else { return nil }
            return try? JSONDecoder().decode(Place.self, from: d)
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: homeKey)
        }
    }

    static let currencies = ["USD", "EUR", "GBP", "CAD", "AUD", "JPY", "MXN"]
}
