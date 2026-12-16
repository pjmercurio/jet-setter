import AppKit
import Contacts
import Foundation

/// The file in a shared atlas folder: one person's flights, without the private bits
/// they chose to leave out.
struct SharedAtlasFile: Codable, Sendable {
    static let fileName = "Jet Setter Atlas.json"

    var app = "Jet Setter"
    var version = 1
    /// The same on every Mac of the owner's (kept in their iCloud Drive), so their own
    /// shared folder isn't listed as a friend's.
    var ownerID: String
    var owner: String
    var updated: Date
    var flights: [PastFlight]
}

/// Someone else's atlas, shared with this Mac's iCloud account (or added by hand).
struct FriendAtlas: Identifiable, Hashable {
    var id: String { folder.path }
    let folder: URL
    let owner: String
    let updated: Date
    let flights: [PastFlight]

    var firstName: String { owner.split(separator: " ").first.map(String.init) ?? owner }
}

/// Sharing your Flight Atlas, and finding the ones people shared with you.
///
/// Sharing is a folder at the top of iCloud Drive ("Paul's Flight Atlas") holding a
/// copy of your flights, kept up to date as your history changes. You invite people
/// to it with iCloud's own sharing (view only); it then appears in their iCloud Drive,
/// where Jet Setter finds it.
@MainActor
final class AtlasPeople: ObservableObject {
    static let shared = AtlasPeople()

    @Published private(set) var friends: [FriendAtlas] = []
    /// Contact photos, by owner name.
    @Published private(set) var photos: [String: NSImage] = [:]
    @Published private(set) var sharedFolder: URL?
    @Published private(set) var scanning = false
    @Published var problem: String?

    nonisolated static let folderKey = "atlasShareFolder"
    nonisolated static let nameKey = "atlasShareName"
    nonisolated static let seatsKey = "atlasShareSeats"
    nonisolated static let notesKey = "atlasShareNotes"
    nonisolated static let registrationsKey = "atlasShareRegistrations"
    private static let addedKey = "atlasFriendFolders"
    private static let hiddenKey = "atlasHiddenFolders"
    private static let lookKey = "atlasLookForFriends"

    private let defaults = UserDefaults.standard

    private init() {
        sharedFolder = defaults.string(forKey: Self.folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var shareName: String {
        defaults.string(forKey: Self.nameKey) ?? NSFullUserName()
    }

    private var added: [String] { defaults.stringArray(forKey: Self.addedKey) ?? [] }
    private var hidden: [String] { defaults.stringArray(forKey: Self.hiddenKey) ?? [] }

    /// Only look in iCloud Drive once the person has used something that lives there,
    /// so opening the Atlas doesn't bring up the iCloud Drive permission prompt by itself.
    var looks: Bool {
        sharedFolder != nil || TripHistory.sync || defaults.bool(forKey: Self.lookKey) || !added.isEmpty
    }

    // MARK: Finding friends' atlases

    func refresh(force: Bool = false) async {
        if force { defaults.set(true, forKey: Self.lookKey) }
        guard looks, !scanning else { return }
        scanning = true
        defer { scanning = false }
        let extra = added
        let hide = Set(hidden)
        let result = await Task.detached(priority: .utility) { Self.scan(extra: extra, hidden: hide) }.value
        switch result {
        case .failure(let e):
            problem = e.message
        case .success(let found):
            problem = nil
            friends = found.friends
            // Shared from another of this person's Macs: keep it up to date from here too.
            if sharedFolder == nil, let own = found.own {
                defaults.set(own.folder.path, forKey: Self.folderKey)
                defaults.set(own.owner, forKey: Self.nameKey)
                sharedFolder = own.folder
            }
            if let own = sharedFolder, !FileManager.default.fileExists(atPath: own.path) {
                // Deleted in Finder.
                forgetShare()
            }
        }
        await loadPhotos()
    }

    private struct Found: Sendable {
        var friends: [FriendAtlas] = []
        var own: (folder: URL, owner: String)?
    }

    nonisolated private static func scan(extra: [String], hidden: Set<String>) -> Result<Found, CloudHistory.Failure> {
        let fm = FileManager.default
        var dirs: [URL] = []
        if fm.fileExists(atPath: CloudHistory.drive.path) {
            do {
                let items = try fm.contentsOfDirectory(at: CloudHistory.drive, includingPropertiesForKeys: [.isDirectoryKey],
                                                       options: [.skipsHiddenFiles])
                dirs = items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            } catch {
                return .failure(CloudHistory.describe(error))
            }
        } else if extra.isEmpty {
            return .failure(CloudHistory.Failure(message: "iCloud Drive is off on this Mac. Turn it on in System Settings › Apple Account › iCloud."))
        }
        dirs += extra.map { URL(fileURLWithPath: $0, isDirectory: true) }

        let me = myID()
        var found = Found()
        var seen = Set<String>()
        for dir in dirs where seen.insert(dir.standardizedFileURL.path).inserted {
            let file = dir.appendingPathComponent(SharedAtlasFile.fileName)
            guard fm.fileExists(atPath: file.path), let atlas = read(file) else { continue }
            if atlas.ownerID == me {
                found.own = (dir, atlas.owner)
                continue
            }
            if hidden.contains(dir.path) { continue }
            found.friends.append(FriendAtlas(folder: dir, owner: atlas.owner, updated: atlas.updated, flights: atlas.flights))
        }
        found.friends.sort { $0.owner.localizedCaseInsensitiveCompare($1.owner) == .orderedAscending }
        return .success(found)
    }

    nonisolated private static func read(_ file: URL) -> SharedAtlasFile? {
        var data: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &err) { u in data = try? Data(contentsOf: u) }
        return data.flatMap { try? JSONDecoder().decode(SharedAtlasFile.self, from: $0) }
    }

    /// Adds an atlas folder by hand (Atlas › People › Add a Friend's Atlas…).
    func addFolder(_ url: URL) async -> Bool {
        var dir = url
        if url.lastPathComponent == SharedAtlasFile.fileName { dir = url.deletingLastPathComponent() }
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(SharedAtlasFile.fileName).path) else {
            problem = "That folder doesn't have a shared Jet Setter atlas in it."
            return false
        }
        defaults.set(Array(Set(added + [dir.path])), forKey: Self.addedKey)
        defaults.set(hidden.filter { $0 != dir.path }, forKey: Self.hiddenKey)
        await refresh(force: true)
        return true
    }

    /// Takes an atlas off the list. (It stays shared until its owner stops sharing,
    /// or you remove the folder from iCloud Drive in Finder.)
    func hide(_ friend: FriendAtlas) {
        if added.contains(friend.folder.path) {
            defaults.set(added.filter { $0 != friend.folder.path }, forKey: Self.addedKey)
        } else {
            defaults.set(Array(Set(hidden + [friend.folder.path])), forKey: Self.hiddenKey)
        }
        friends.removeAll { $0.id == friend.id }
    }

    func showAllHidden() async {
        defaults.removeObject(forKey: Self.hiddenKey)
        await refresh(force: true)
    }

    var hasHidden: Bool { !hidden.isEmpty }

    // MARK: Contact photos

    private func loadPhotos() async {
        let names = Set(friends.map(\.owner)).filter { photos[$0] == nil }
        guard !names.isEmpty else { return }
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { return }
        } else if status != .authorized {
            return
        }
        let keys = [CNContactThumbnailImageDataKey, CNContactImageDataKey] as [CNKeyDescriptor]
        for name in names {
            let matches = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []
            if let data = matches.lazy.compactMap({ $0.thumbnailImageData ?? $0.imageData }).first, let image = NSImage(data: data) {
                photos[name] = image
            }
        }
    }

    // MARK: Sharing your own

    struct Options: Sendable {
        var seats = false
        var notes = false
        var registrations = false
    }

    var options: Options {
        Options(seats: defaults.bool(forKey: Self.seatsKey),
                notes: defaults.bool(forKey: Self.notesKey),
                registrations: defaults.bool(forKey: Self.registrationsKey))
    }

    /// Makes (or updates) the shared folder and writes the flights into it.
    func share(name: String, options: Options, flights: [PastFlight]) async -> Result<URL, CloudHistory.Failure> {
        let name = name.trimmingCharacters(in: .whitespaces).isEmpty ? NSFullUserName() : name.trimmingCharacters(in: .whitespaces)
        defaults.set(name, forKey: Self.nameKey)
        defaults.set(options.seats, forKey: Self.seatsKey)
        defaults.set(options.notes, forKey: Self.notesKey)
        defaults.set(options.registrations, forKey: Self.registrationsKey)
        defaults.set(true, forKey: Self.lookKey)

        let existing = sharedFolder
        let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, CloudHistory.Failure> in
            let fm = FileManager.default
            guard fm.fileExists(atPath: CloudHistory.drive.path) else {
                return .failure(CloudHistory.Failure(message: "iCloud Drive is off on this Mac. Turn it on in System Settings › Apple Account › iCloud."))
            }
            let first = name.split(separator: " ").first.map(String.init) ?? name
            let folder = existing.flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil }
                ?? CloudHistory.drive.appendingPathComponent("\(first)\u{2019}s Flight Atlas", isDirectory: true)
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try Self.write(flights, owner: name, options: options, to: folder)
                return .success(folder)
            } catch {
                return .failure(CloudHistory.describe(error))
            }
        }.value
        if case .success(let folder) = result {
            defaults.set(folder.path, forKey: Self.folderKey)
            sharedFolder = folder
        }
        return result
    }

    /// Moves the shared folder to the Trash, which ends sharing for everyone invited.
    func stopSharing() {
        if let f = sharedFolder { try? FileManager.default.trashItem(at: f, resultingItemURL: nil) }
        forgetShare()
    }

    private func forgetShare() {
        defaults.removeObject(forKey: Self.folderKey)
        sharedFolder = nil
    }

    private nonisolated static let io = DispatchQueue(label: "local.jetsetter.JetSetter.sharedAtlas", qos: .utility)

    /// Keeps the shared copy current; called whenever the history is saved.
    nonisolated static func publish(_ flights: [PastFlight]) {
        let d = UserDefaults.standard
        guard let path = d.string(forKey: folderKey) else { return }
        let owner = d.string(forKey: nameKey) ?? NSFullUserName()
        let options = Options(seats: d.bool(forKey: seatsKey), notes: d.bool(forKey: notesKey),
                              registrations: d.bool(forKey: registrationsKey))
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        io.async {
            guard FileManager.default.fileExists(atPath: folder.path) else { return }
            try? write(flights, owner: owner, options: options, to: folder)
        }
    }

    nonisolated private static func write(_ flights: [PastFlight], owner: String, options: Options, to folder: URL) throws {
        let list = flights.map { f -> PastFlight in
            var f = f
            if !options.seats { f.seat = nil; f.cabin = nil }
            if !options.notes { f.notes = nil }
            if !options.registrations { f.registration = nil }
            return f
        }
        let atlas = SharedAtlasFile(ownerID: myID(), owner: owner, updated: Date(), flights: list)
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let data = try e.encode(atlas)
        let file = folder.appendingPathComponent(SharedAtlasFile.fileName)
        var writeError: Error?
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { writeError = error }
        }
        if let e = writeError ?? coordError { throw e }
    }

    /// An id for this person, kept in their own iCloud Drive so all their Macs agree.
    nonisolated static func myID() -> String {
        let fm = FileManager.default
        let d = UserDefaults.standard
        let file = CloudHistory.folder.appendingPathComponent("me.json")
        if let data = try? Data(contentsOf: file),
           let o = try? JSONDecoder().decode([String: String].self, from: data), let id = o["id"] {
            if d.string(forKey: "atlasOwnerID") != id { d.set(id, forKey: "atlasOwnerID") }
            return id
        }
        let id = d.string(forKey: "atlasOwnerID") ?? UUID().uuidString
        d.set(id, forKey: "atlasOwnerID")
        if fm.fileExists(atPath: CloudHistory.drive.path) {
            try? fm.createDirectory(at: CloudHistory.folder, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(["id": id]) { try? data.write(to: file, options: .atomic) }
        }
        return id
    }
}
