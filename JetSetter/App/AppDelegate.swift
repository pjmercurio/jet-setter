import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    let search = SearchStore()
    let alerts = AlertStore()
    let upcoming = UpcomingStore()
    let tracking = TrackingStore()
    let history = TripHistory()
    private var historyTimer: Timer?
    private var iconTimer: Timer?
    private var showingFlyingIcon = false
    /// The in-flight icon's frames (clouds drifting by), made once, and what plays them.
    private var flightFrames: [NSImage] = []
    private var frameTimer: Timer?
    private var frame = 0
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        search.onResults = { [weak alerts] q, offers in alerts?.recordSearch(q, offers: offers) }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = FourEngineIcon.image()
            button.image?.accessibilityDescription = "Jet Setter"
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        let root = ContentView()
            .environmentObject(search)
            .environmentObject(alerts)
            .environmentObject(upcoming)
            .environmentObject(tracking)
            .environmentObject(history)
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        // Menu bar title: the biggest current price drop among watched trips.
        alerts.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateTitle() } }
            .store(in: &cancellables)
        updateTitle()

        // Menu bar icon: the plane among clouds while one of your flights is in the air.
        Publishers.Merge(upcoming.objectWillChange, tracking.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }
            .store(in: &cancellables)
        upcoming.load()
        iconTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateIcon() }
        }

        Task { await Places.loadDirectories() }

        // Trip history: landed tracked flights, and calendar flights once they're over.
        tracking.onLanded = { [weak history] t in history?.addTracked(t) }
        tracking.expire()
        Task { await history.sweepCalendar(upcoming) }
        historyTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.history.sweepCalendar(self.upcoming)
                SaverFeedBuilder.shared.rebuildIfStale()
                self.upcoming.load()
            }
        }

        // Screen saver: refresh an installed copy after an app update, and its photos daily.
        SaverInstaller.updateIfNeeded()
        SaverFeedBuilder.shared.rebuildIfStale()

        // No home airport chosen yet: fill From with the one nearest to you.
        if Prefs.home == nil {
            Task {
                guard let p = await NearestAirport.shared.find() else { return }
                if search.from == nil { search.from = p }
            }
        }

        // No keys yet: open Settings so there's something to do first.
        if !Keys.hasSerpApi {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { SettingsWindow.show() }
        }
    }

    /// Whether one of your calendar flights is in the air now: between its departure and
    /// arrival, unless you're tracking it and it has already landed.
    private var flyingNow: Bool {
        let now = Date()
        func code(_ s: String) -> String { s.uppercased().filter { $0.isLetter || $0.isNumber } }
        return upcoming.flights.contains { f in
            guard f.start <= now, now <= f.end else { return false }
            guard let c = f.flightCode.map(code) else { return true }
            return !tracking.trackers.contains { code($0.input) == c && $0.landedAt != nil }
        }
    }

    private func updateIcon() {
        let flying = flyingNow
        guard flying != showingFlyingIcon, let button = statusItem?.button else { return }
        showingFlyingIcon = flying
        frameTimer?.invalidate()
        frameTimer = nil
        if !flying {
            button.image = FourEngineIcon.image()
            button.image?.accessibilityDescription = "Jet Setter"
        } else if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            button.image = FourEngineIcon.flying()
            button.image?.accessibilityDescription = "Jet Setter: in flight"
        } else {
            // Clouds drifting past, 72 frames looping every 3.6 seconds.
            if flightFrames.isEmpty { flightFrames = Self.makeFlightFrames(count: 72) }
            frame = 0
            let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.flightFrames.isEmpty, let button = self.statusItem?.button else { return }
                    self.frame = (self.frame + 1) % self.flightFrames.count
                    button.image = self.flightFrames[self.frame]
                }
            }
            RunLoop.main.add(t, forMode: .common)
            frameTimer = t
            button.image = flightFrames[0]
        }
    }

    /// The flying icon at each point round its loop, drawn into bitmaps up front so
    /// playing them costs next to nothing. Sized to fit the menu bar's height.
    private static func makeFlightFrames(count: Int) -> [NSImage] {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        return (0..<count).map { i in
            let drawn = FourEngineIcon.flying(pointSize: 14, phase: CGFloat(i) / CGFloat(count))
            let size = drawn.size
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                       pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            drawn.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            let image = NSImage(size: size)
            image.addRepresentation(rep)
            image.isTemplate = true
            image.accessibilityDescription = "Jet Setter: in flight"
            return image
        }
    }

    private func updateTitle() {
        guard let button = statusItem?.button else { return }
        let drops = alerts.alerts.compactMap { a -> (PriceAlert, Double)? in
            guard let c = a.change, c <= -0.03, let p = a.lastPrice else { return nil }
            return (a, p)
        }
        if let best = drops.min(by: { ($0.0.change ?? 0) < ($1.0.change ?? 0) }) {
            button.title = " ↓\(Fmt.price(best.1, best.0.currency))"
        } else {
            button.title = ""
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func closePopover() {
        if popover.isShown { popover.performClose(nil) }
    }

    /// Opens the popover on the Alerts tab (from a notification).
    func showAlerts() {
        UserDefaults.standard.set(Tab.alerts.rawValue, forKey: "selectedTab")
        if !popover.isShown { togglePopover(nil) }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in self.showAlerts() }
        completionHandler()
    }
}
