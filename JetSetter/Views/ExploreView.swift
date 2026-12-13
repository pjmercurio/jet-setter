import SwiftUI

/// "Explore everywhere": the cheapest places to fly from home in a given month.
struct ExploreView: View {
    var open: () -> Void
    @EnvironmentObject private var e: ExploreStore
    @EnvironmentObject private var search: SearchStore

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    PlaceField(title: "From", symbol: "airplane.departure", place: $e.from)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        .zIndex(1)
                    if let f = e.from, Prefs.home?.code != f.code {
                        Button { Prefs.home = f; e.objectWillChange.send() } label: { Image(systemName: "house") }
                            .help("Make \(f.cityName ?? f.name) your home airport")
                    }
                }
                .zIndex(1)
                HStack(spacing: 8) {
                    Picker("Month", selection: $e.month) {
                        ForEach(e.months, id: \.self) { m in
                            Text(m.formatted(.dateTime.month(.wide).year())).tag(m)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Picker("Trip", selection: $e.isReturn) {
                        Text("One way").tag(false)
                        Text("Round Trip").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Toggle("Direct", isOn: $e.directOnly).toggleStyle(.checkbox).fixedSize()
                    Spacer()
                    Button("Explore") { e.load() }
                        .buttonStyle(.borderedProminent)
                        .disabled(e.from == nil)
                }
                .font(.callout)
            }
            .padding(12)
            .zIndex(1) // let the airport dropdown float over the results
            .onAppear {
                // Snap the month to the picker's first-of-month values.
                if let m = e.months.first(where: { Calendar.current.isDate($0, equalTo: e.month, toGranularity: .month) }) {
                    e.month = m
                }
                if e.results.isEmpty, e.from != nil, Keys.hasTravelpayouts { e.load() }
            }
            .onChange(of: e.month) { _, _ in e.load() }
            .onChange(of: e.isReturn) { _, _ in e.load() }
            .onChange(of: e.directOnly) { _, _ in e.load() }
            .onChange(of: e.from) { _, _ in e.load() }

            Divider()

            if e.loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = e.error {
                VStack(spacing: 10) {
                    Image(systemName: "globe.americas").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if err.contains("Settings") { Button("Open Settings…") { SettingsWindow.show() } }
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if e.results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "globe.americas").font(.system(size: 34)).foregroundStyle(.tertiary)
                    Text("Pick where you're leaving from to see the cheapest places to go.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FitScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(e.results) { o in row(o) }
                    }
                    .padding(12)
                }
                Text("Recent prices found on Aviasales · per person")
                    .font(.caption2).foregroundStyle(.tertiary).padding(.bottom, 6)
            }
        }
    }

    private func row(_ o: Offer) -> some View {
        let code = e.destination(o)
        let city = Places.cityName(code) ?? code
        return Button { go(o, code: code, city: city) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(city).font(.callout.weight(.semibold))
                        Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Text([Places.country(code), dates(o), Fmt.stops(o.maxStops)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.price(o.price, o.currency))
                        .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(o.airline).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Search \(e.from?.code ?? "") to \(city) on these dates")
    }

    private func dates(_ o: Offer) -> String {
        [o.outbound.departs.shortDate, o.inbound?.departs.shortDate].compactMap { $0 }.joined(separator: " – ")
    }

    /// Opens the deal as a search on the Search tab.
    private func go(_ o: Offer, code: String, city: String) {
        search.from = e.from
        search.to = Place(code: code, name: city, cityName: nil, country: Places.country(code), kind: .city)
        if let d = Fmt.day(o.outbound.departs.text) {
            search.depart = d
        }
        if let r = o.inbound.flatMap({ Fmt.day($0.departs.text) }) {
            search.isReturn = true
            search.returning = r
        } else {
            search.isReturn = false
        }
        search.search()
        open()
    }
}
