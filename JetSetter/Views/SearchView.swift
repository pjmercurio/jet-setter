import AppKit
import SwiftUI

/// Route search: the form (collapsing to a summary once there are results),
/// Best / Cheapest / Fastest tabs, a stops filter, and the price calendar.
struct SearchView: View {
    var goExplore: () -> Void
    @EnvironmentObject private var s: SearchStore
    @EnvironmentObject private var alerts: AlertStore
    @EnvironmentObject private var tracking: TrackingStore
    @AppStorage("selectedTab") private var tab = Tab.search
    @State private var showCalendar = false
    @State private var dropdownOpen = false

    var body: some View { searchBody }

    private var searchBody: some View {
        VStack(spacing: 0) {
            // Tracked flights go to the Tracking tab, opened on their live page.
            TrackFlightField { tracking.track($0, scheduled: $1); tab = .tracking }
                .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            Group {
                if s.editing || s.searched == nil { form } else { summary }
            }
            .padding(12)
            .zIndex(1) // let the airport dropdown float over the results
            Divider()
            if showCalendar {
                CalendarView(close: { showCalendar = false })
            } else {
                results
            }
        }
        .onChange(of: s.searched) { _, q in if q != nil { s.editing = false } }
        .onChange(of: s.editing) { _, e in if e { showCalendar = false } }
    }

    // MARK: Form

    private var form: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    PlaceField(title: "From", symbol: "airplane.departure", place: $s.from, onSubmit: submit).zIndex(2)
                    // Stops short of the swap and Go buttons (32 + 6 + 32 + 8 margin) with a gap.
                    Divider().padding(.leading, 34).padding(.trailing, 90)
                    PlaceField(title: "To", symbol: "airplane.arrival", place: $s.to, onSubmit: submit).zIndex(1)
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                .zIndex(1)
                HStack(spacing: 6) {
                    Button { s.swap() } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(.background).shadow(color: .black.opacity(0.15), radius: 2))
                    }
                    .buttonStyle(.plain)
                    .help("Swap From and To")

                    // Go: runs the search (also Return, when no field is being typed in).
                    Button {
                        showCalendar = false
                        s.search()
                    } label: {
                        Text("Go!")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.green.gradient)
                                .shadow(color: .black.opacity(0.25), radius: 3, y: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .disabled(s.query == nil)
                    .opacity(s.query == nil ? 0.45 : 1)
                    .help("Search flights (Return)")
                }
                .padding(.trailing, 8)
                // Above the fields so they're clickable, but out of the way of an open dropdown.
                .zIndex(2)
                .opacity(dropdownOpen ? 0 : 1)
                .allowsHitTesting(!dropdownOpen)
            }
            .onPreferenceChange(DropdownOpenKey.self) { dropdownOpen = $0 }
            .zIndex(1)

            HStack(spacing: 8) {
                Picker("Trip", selection: $s.isReturn) {
                    Text("One way").tag(false)
                    Text("Round Trip").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Stepper("\(s.adults) adult\(s.adults == 1 ? "" : "s")", value: $s.adults, in: 1...9)
                    .fixedSize()
                if Keys.hasDuffel || Keys.hasSerpApi {
                    Picker("Cabin", selection: $s.cabin) {
                        ForEach(Cabin.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            .font(.callout)

            HStack(spacing: 8) {
                DateButton(title: "Depart", date: $s.depart, from: Date())
                if s.isReturn {
                    DateButton(title: "Return", date: $s.returning, from: s.depart)
                }
            }

            HStack(spacing: 6) {
                Text("Airline").font(.callout).foregroundStyle(.secondary)
                Picker("Preferred airline", selection: $s.airline) {
                    Text("Any").tag("")
                    Divider()
                    ForEach(s.airlineOptions, id: \.self) { code in
                        Text("\(AirlineChoices.name(code)) (\(code))").tag(code)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button {
                    s.calendarMonth = s.depart
                    showCalendar = true
                    s.loadCalendar()
                } label: {
                    Label("Price calendar", systemImage: "calendar")
                }
                .disabled(s.from == nil || s.to == nil)
                .help("Cheapest recent fare for each day of the month")
            }
            .onChange(of: s.depart) { _, d in
                if s.returning < d { s.returning = Calendar.current.date(byAdding: .day, value: 7, to: d)! }
            }

        }
    }

    /// Return in From/To: search once both are filled in.
    private func submit() {
        guard s.query != nil else { return }
        showCalendar = false
        s.search()
    }

    private var summary: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let q = s.searched {
                    Text("\(q.from.cityName ?? q.from.name) \(q.isReturn ? "⇄" : "→") \(q.to.cityName ?? q.to.name)")
                        .font(.headline).lineLimit(1)
                    Text("\(q.datesText) · \(q.adults) adult\(q.adults == 1 ? "" : "s")\(Keys.hasDuffel || Keys.hasSerpApi ? " · \(q.cabin.name)" : "")\(s.airline.isEmpty ? "" : " · \(AirlineChoices.name(s.airline))")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let q = s.searched {
                let watching = alerts.isWatching(q)
                Button {
                    alerts.watch(q, currentPrice: s.top(.cheapest))
                } label: {
                    Image(systemName: watching ? "eye.fill" : "eye")
                }
                .disabled(watching)
                .help(watching ? "Watching this trip's price" : "Watch this trip: get a notification when it gets cheaper")
            }
            Button {
                s.calendarMonth = s.depart
                showCalendar.toggle()
                if showCalendar { s.loadCalendar() }
            } label: { Image(systemName: "calendar") }
            .help("Price calendar")
            Button("Edit") { s.editing = true }
        }
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if s.loading {
            VStack(spacing: 10) {
                ProgressView()
                Text(Keys.hasSerpApi ? "Searching Google Flights…" : Keys.hasDuffel ? "Asking airlines for live fares…" : "Finding prices…")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let err = s.error {
            message(err, symbol: "exclamationmark.triangle")
        } else if s.results.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "airplane.circle").font(.system(size: 34)).foregroundStyle(.tertiary)
                Text("Where to?").font(.headline)
                Text("Pick where you're flying from and to, or explore the cheapest places to go.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Explore everywhere", action: goExplore)
                if !Keys.hasDuffel && !Keys.hasTravelpayouts && !Keys.hasSerpApi {
                    Button("Add API keys…") { SettingsWindow.show() }.buttonStyle(.link)
                }
            }
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                sortTabs.padding(.horizontal, 12).padding(.top, 10)
                if s.results.first?.source == .live, Keys.duffelIsTest {
                    Label("Duffel test token: these fares are made up. Add a live token (duffel_live_…) in Settings for real prices.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.top, 8)
                }
                if let i = s.insights, let level = i.level {
                    let color: Color = level == "low" ? .green : level == "high" ? .red : .secondary
                    HStack(spacing: 6) {
                        Image(systemName: level == "low" ? "arrow.down.circle.fill" : level == "high" ? "arrow.up.circle.fill" : "equal.circle.fill")
                            .foregroundStyle(color)
                        Text("Prices are \(level) for these dates")
                            .font(.caption.weight(.semibold))
                        if let r = i.typical {
                            Text("· usually \(Fmt.price(r.lowerBound, Prefs.currency))–\(Fmt.price(r.upperBound, Prefs.currency))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.top, 8)
                }
                if s.searched?.isReturn == true, s.results.first?.roundTrip == true {
                    Text("Round-trip prices; choose the return flight on Google.")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.top, 4)
                }
                if let note = s.note {
                    Label(note, systemImage: "calendar.badge.exclamationmark")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.top, 8)
                }
                HStack {
                    Text("\(s.shown.count) results").font(.caption).foregroundStyle(.secondary)
                    if s.results.first?.source == .cached {
                        Text("· recent prices")
                            .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    } else if s.results.first?.source == .google {
                        Text("· Google Flights\(s.serpUsage.map { " · \($0.left) searches left" } ?? "")")
                            .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Spacer()
                    watchButton
                    Picker("Stops", selection: $s.stops) {
                        ForEach(StopsFilter.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                if s.shown.isEmpty, s.hiddenByAirline > 0 {
                    VStack(spacing: 8) {
                        Text("No \(AirlineChoices.name(s.airline)) flights in these results.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Show all airlines (\(s.hiddenByAirline))") { s.airline = "" }
                    }
                    .padding(.top, 30)
                }
                FitScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(s.shown.prefix(60).enumerated()), id: \.element.id) { i, o in
                            OfferRow(offer: o, badge: i == 0 ? s.sort.rawValue : nil)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
        }
    }

    /// Watch the searched trip's price (shown in the Watching tab).
    @ViewBuilder
    private var watchButton: some View {
        if let q = s.searched {
            let watching = alerts.isWatching(q)
            Button {
                alerts.watch(q, currentPrice: s.top(.cheapest))
            } label: {
                Label(watching ? "Watching" : "Watch", systemImage: watching ? "eye.fill" : "eye")
            }
            .controlSize(.small)
            .disabled(watching)
            .help(watching ? "You're watching this trip's price (see the Watching tab)"
                           : "Watch this trip: get a notification when it gets cheaper")
        }
    }

    private var sortTabs: some View {
        HStack(spacing: 6) {
            ForEach(SortTab.allCases) { t in
                let top = s.top(t)
                Button { s.sort = t } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.rawValue).font(.caption.weight(.semibold))
                        Text(top.map { Fmt.price($0.price, $0.currency) } ?? "—")
                            .font(.callout.weight(.semibold)).monospacedDigit()
                        Text(top.map { Fmt.duration($0.outbound.minutes) } ?? " ")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9)
                        .fill(s.sort == t ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(s.sort == t ? Color.accentColor : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if text.contains("Settings") {
                Button("Open Settings…") { SettingsWindow.show() }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
