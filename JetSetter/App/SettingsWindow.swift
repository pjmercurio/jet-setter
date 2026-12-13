import AppKit
import ServiceManagement
import SwiftUI

/// API keys and preferences, in a small window of its own.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        (NSApp.delegate as? AppDelegate)?.closePopover()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Jet Setter Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func close() { window?.close() }
}

struct SettingsView: View {
    @State private var duffel = Keys.value(.duffel) ?? ""
    @State private var travelpayouts = Keys.value(.travelpayouts) ?? ""
    @State private var marker = Keys.value(.marker) ?? ""
    @State private var serpapi = Keys.value(.serpapi) ?? ""
    @State private var usage: SerpApi.Usage?
    @State private var saved = false
    @AppStorage(Prefs.currencyKey) private var currency = "USD"
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage(TripHistory.autoAddKey) private var autoAdd = false

    var body: some View {
        Form {
            Section("Preferences") {
                Picker("Currency", selection: $currency) {
                    ForEach(Prefs.currencies, id: \.self) { Text($0).tag($0) }
                }
                Toggle(isOn: $autoAdd) {
                    Text("Auto-add completed flights to Flight Atlas")
                    Text("Flights you track live are added an hour after landing, and flights in your calendar once they're over.")
                }
                .onChange(of: autoAdd) { _, on in
                    if on { UserDefaults.standard.set(Date(), forKey: TripHistory.autoAddSinceKey) }
                }
                Toggle("Launch at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section {
                keyField("SerpApi key", text: $serpapi, prompt: "64-character key")
                Text("Google Flights results for route searches. [Free plan](https://serpapi.com/pricing): 250 searches a month; each search uses one.")
                    .font(.caption).foregroundStyle(.secondary)
                if let u = usage {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(u.left) of \(u.perMonth) searches left this month")
                                .font(.caption.weight(.semibold)).monospacedDigit()
                            Spacer()
                            if let r = u.renews, let d = Fmt.day(r) {
                                Text("Resets \(d.formatted(.dateTime.month(.abbreviated).day()))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: Double(u.left), total: Double(max(u.perMonth, 1)))
                            .tint(u.left < u.perMonth / 10 ? .red : u.left < u.perMonth / 4 ? .orange : .green)
                    }
                }
                keyField("Duffel access token", text: $duffel, prompt: "duffel_live_… or duffel_test_…")
                Text("Live fares straight from airlines, used for route searches and watched trips. Free to search. [Sign up at duffel.com](https://duffel.com) and create an access token in the dashboard; read-only is enough.")
                    .font(.caption).foregroundStyle(.secondary)
                if duffel.hasPrefix("duffel_test_") {
                    Label("This is a test token, so Jet Setter ignores it (test searches only return made-up \"Duffel Airways\" fares) and uses Travelpayouts. Add a live token (duffel_live_…) for live fares.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                keyField("Travelpayouts API token", text: $travelpayouts, prompt: "32-character token")
                Text("Recent cached prices from Aviasales, used for the price calendar, Explore, and searches when there's no Duffel token. [Sign up at travelpayouts.com](https://www.travelpayouts.com) and copy the API token from your account.")
                    .font(.caption).foregroundStyle(.secondary)
                keyField("Affiliate marker (optional)", text: $marker, prompt: "Travelpayouts marker", secure: false)
            } header: {
                Text("API keys")
            } footer: {
                Text("Keys are saved in a private file in ~/Library/Application Support/Jet Setter.").font(.caption).foregroundStyle(.tertiary)
            }

            HStack {
                if saved { Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                Spacer()
                Button("Save") {
                    Keys.set(.duffel, duffel)
                    Keys.set(.travelpayouts, travelpayouts)
                    Keys.set(.marker, marker)
                    Keys.set(.serpapi, serpapi)
                    saved = true
                    SettingsWindow.close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: duffel) { _, _ in saved = false }
        .onChange(of: travelpayouts) { _, _ in saved = false }
        .onChange(of: marker) { _, _ in saved = false }
        .onChange(of: serpapi) { _, _ in saved = false }
        .task { usage = await SerpApi.usage() }
    }

    private func keyField(_ title: String, text: Binding<String>, prompt: String, secure: Bool = true) -> some View {
        Group {
            if secure {
                SecureField(title, text: text, prompt: Text(prompt))
            } else {
                TextField(title, text: text, prompt: Text(prompt))
            }
        }
        .textFieldStyle(.roundedBorder)
    }
}
