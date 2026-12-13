import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    let search = SearchStore()
    let explore = ExploreStore()
    let alerts = AlertStore()
    let upcoming = UpcomingStore()
    let tracking = TrackingStore()
    let history = TripHistory()
    private var historyTimer: Timer?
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
            .environmentObject(explore)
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

        Task { await Places.loadDirectories() }

        // Trip history: landed tracked flights, and calendar flights once they're over.
        tracking.onLanded = { [weak history] t in history?.addTracked(t) }
        tracking.expire()
        Task { await history.sweepCalendar(upcoming) }
        historyTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.history.sweepCalendar(self.upcoming)
            }
        }

        // No home airport chosen yet: fill From with the one nearest to you.
        if Prefs.home == nil {
            Task {
                guard let p = await NearestAirport.shared.find() else { return }
                if search.from == nil { search.from = p }
                if explore.from == nil { explore.from = p }
            }
        }

        // No keys yet: open Settings so there's something to do first.
        if !Keys.hasDuffel && !Keys.hasTravelpayouts && !Keys.hasSerpApi {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { SettingsWindow.show() }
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
