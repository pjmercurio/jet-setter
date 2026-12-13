import Combine
import Foundation

/// Flights followed live in the Tracking tab. They're kept between launches
/// for a day and a half, and polled only while the tab is on screen.
@MainActor
final class TrackingStore: ObservableObject {
    @Published private(set) var trackers: [LiveFlightTracker] = []
    /// The flight whose live page is open.
    @Published var selected: UUID?

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var watchers: [UUID: AnyCancellable] = [:]
    private var active = false

    private struct Saved: Codable, Equatable {
        var id: UUID
        var input: String
        var added: Date
        var landedAt: Date?
        var expectedArrival: Date?
        var inHistory: Bool?
    }
    /// Flights already handed to the trip history.
    private var reported: Set<UUID> = []
    private var lastSaved: [Saved] = []
    private var timer: Timer?
    /// Called with each flight that landed, as it leaves (for the trip history).
    var onLanded: ((LiveFlightTracker) -> Void)?

    private static let key = "trackedFlights"
    private static let keepFor: TimeInterval = 36 * 3600

    init() {
        let saved = (UserDefaults.standard.data(forKey: Self.key))
            .flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? []
        for s in saved where Date().timeIntervalSince(s.added) < Self.keepFor {
            add(LiveFlightTracker(input: s.input, scheduled: nil, id: s.id, added: s.added,
                                  landedAt: s.landedAt, expectedArrival: s.expectedArrival))
            if s.inHistory == true { reported.insert(s.id) }
        }
        lastSaved = saved
        // Tidy up even while the Tracking tab isn't open.
        timer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.expire() }
        }
    }

    /// Drops flights that landed over an hour ago (except one whose page is open)
    /// and ones older than a day and a half.
    func expire() {
        let done = trackers.filter {
            $0.id != selected && ($0.finished || Date().timeIntervalSince($0.added) > Self.keepFor)
        }
        // Into the trip history as soon as it's down (while its route is known).
        if let onLanded {
            for t in trackers where !reported.contains(t.id) && t.route != nil && (t.landedAt != nil || t.finished) {
                reported.insert(t.id)
                onLanded(t)
            }
        }
        done.forEach { remove($0.id) }
        save()
    }

    func tracker(_ id: UUID?) -> LiveFlightTracker? { trackers.first { $0.id == id } }

    /// Starts following a flight number (or reopens it if it's already followed) and opens its page.
    func track(_ input: String, scheduled: CalendarFlight?) {
        let code = LiveFlights.parse(input).map { "\($0.airline) \($0.number)" } ?? input.uppercased()
        if let t = trackers.first(where: { $0.code == code }) {
            selected = t.id
            return
        }
        let t = LiveFlightTracker(input: code, scheduled: scheduled)
        add(t)
        save()
        selected = t.id
    }

    func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        watchers[id] = nil
        trackers.removeAll { $0.id == id }
        if selected == id { selected = nil }
        save()
    }

    /// Polls every tracked flight while true.
    func setActive(_ on: Bool) {
        active = on
        if on {
            expire()
            for t in trackers { start(t) }
        } else {
            tasks.values.forEach { $0.cancel() }
            tasks = [:]
        }
    }

    private func add(_ t: LiveFlightTracker) {
        trackers.append(t)
        // Redraw the list and map when any flight updates.
        watchers[t.id] = t.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
            // After the change lands: keep its landing time saved, and drop it once it's done.
            DispatchQueue.main.async { self?.expire() }
        }
        if active { start(t) }
    }

    private func start(_ t: LiveFlightTracker) {
        guard tasks[t.id] == nil else { return }
        tasks[t.id] = Task { await t.run() }
    }

    private func save() {
        let s = trackers.map { Saved(id: $0.id, input: $0.input, added: $0.added,
                                     landedAt: $0.landedAt, expectedArrival: $0.expectedArrival,
                                     inHistory: reported.contains($0.id) ? true : nil) }
        guard s != lastSaved else { return }
        lastSaved = s
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: Self.key)
    }
}
