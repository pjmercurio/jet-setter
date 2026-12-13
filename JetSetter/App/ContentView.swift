import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case search, explore, alerts, upcoming, tracking, history
    var id: String { rawValue }
    var title: String {
        switch self {
        case .search: return "Search"
        case .explore: return "Explore"
        case .alerts: return "Watching"
        case .upcoming: return "My Upcoming"
        case .tracking: return "Tracking"
        case .history: return "History"
        }
    }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .explore: return "globe.americas"
        case .alerts: return "eye"
        case .upcoming: return "calendar"
        case .tracking: return "dot.radiowaves.left.and.right"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

struct ContentView: View {
    @AppStorage("selectedTab") private var tab = Tab.search
    @EnvironmentObject private var alerts: AlertStore
    @EnvironmentObject private var search: SearchStore
    @EnvironmentObject private var tracking: TrackingStore
    @EnvironmentObject private var upcoming: UpcomingStore
    @EnvironmentObject private var history: TripHistory

    var body: some View {
        VStack(spacing: 0) {
            // Held to the popover's width, so the tabs fit it rather than stretch it.
            header.frame(width: 440)
            Divider()
            Group {
                switch tab {
                case .search: SearchView(goExplore: { tab = .explore })
                case .explore: ExploreView(open: { tab = .search })
                case .alerts: AlertsView(open: { tab = .search })
                case .upcoming: UpcomingView()
                case .tracking: TrackingView()
                case .history: HistoryView()
                }
            }
            // Fits its content: as short as 220, as tall as 600 (then it scrolls).
            .frame(width: 440)
            .frame(minHeight: 220, maxHeight: 600)
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            // Every tab named if they fit; otherwise only the open one is.
            ViewThatFits(in: .horizontal) {
                tabs(compact: false)
                tabs(compact: true)
            }
            Spacer()
            Button { AtlasWindow.show(history: history, upcoming: upcoming) } label: {
                Text(Self.globe).font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .help("Open Flight Atlas")
            .padding(.trailing, 4)
            Menu {
                Button("Flight Atlas…") {
                    DispatchQueue.main.async { AtlasWindow.show(history: history, upcoming: upcoming) }
                }
                Button("Settings…") { DispatchQueue.main.async { SettingsWindow.show() } }
                Divider()
                Button("About Jet Setter") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
                Button("Quit Jet Setter") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Text("⚙️").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// The globe showing your side of the world, going by this Mac's time zone
    /// (so it follows you when you travel, and needs no location permission).
    static var globe: String {
        let hours = Double(TimeZone.current.secondsFromGMT()) / 3600
        if hours <= -2.5 { return "🌎" }   // the Americas
        if hours < 5 { return "🌍" }       // Europe, Africa, the Middle East
        return "🌏"                        // Asia and Oceania
    }

    private func count(_ t: Tab) -> Int {
        switch t {
        case .alerts: return alerts.alerts.count
        case .tracking: return tracking.trackers.count
        default: return 0
        }
    }

    /// Tabs with nothing in them are hidden (unless open). My Upcoming stays
    /// until calendar access is granted, since that's where it's asked for.
    private func shows(_ t: Tab) -> Bool {
        if t == tab { return true }
        switch t {
        case .alerts: return !alerts.alerts.isEmpty
        case .tracking: return !tracking.trackers.isEmpty
        case .history: return !history.flights.isEmpty
        case .upcoming: return upcoming.access != .granted || upcoming.flights.contains { $0.end > Date() }
        default: return true
        }
    }

    private func tabs(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases.filter(shows)) { t in
                Button {
                    // Search tab again while on results: back to the form, results kept below.
                    if t == .search, tab == .search { search.editing = true }
                    // Tracking tab again while on a flight: back to the list.
                    if t == .tracking, tab == .tracking { tracking.selected = nil }
                    tab = t
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: t.symbol)
                        if !compact || tab == t {
                            // Sized for the bold (selected) weight, so tabs don't shift or wrap when picked.
                            Text(t.title).fontWeight(.semibold).hidden()
                                .overlay(Text(t.title))
                        }
                        if count(t) > 0 {
                            Text("\(count(t))")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.2)))
                        }
                    }
                    .font(.callout.weight(tab == t ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tab == t ? Color.accentColor.opacity(0.15) : .clear))
                    .foregroundStyle(tab == t ? Color.accentColor : .primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.title)
            }
        }
    }
}
