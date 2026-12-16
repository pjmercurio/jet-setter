import AppKit
import Photos
import ServiceManagement
import SwiftUI

/// API keys and preferences, in a small window of its own.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        (NSApp.delegate as? AppDelegate)?.closePopover()
        if window == nil {
            guard let history = (NSApp.delegate as? AppDelegate)?.history else { return }
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView().environmentObject(history)))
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
    @State private var serpapi = Keys.value(.serpapi) ?? ""
    @State private var usage: SerpApi.Usage?
    @State private var saved = false
    @AppStorage(Prefs.currencyKey) private var currency = "USD"
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage(TripHistory.autoAddKey) private var autoAdd = false
    @AppStorage(TripHistory.syncKey) private var syncHistory = false
    @EnvironmentObject private var history: TripHistory
    @ObservedObject private var saver = SaverFeedBuilder.shared
    @State private var saverInstalled = SaverInstaller.installed
    @State private var saverProblem: String?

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
                Toggle(isOn: $syncHistory) {
                    Text("Sync Flight Atlas with iCloud Drive")
                    Text(syncDetail)
                }
                .onChange(of: syncHistory) { _, _ in history.syncSettingChanged() }
                if case .failed(let message) = history.syncState, syncHistory {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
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

            saverSection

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
            } header: {
                Text("API keys")
            } footer: {
                Text("Keys are saved in a private file in ~/Library/Application Support/Jet Setter.").font(.caption).foregroundStyle(.tertiary)
            }

            HStack {
                if saved { Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                Spacer()
                Button("Save") {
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
        .onChange(of: serpapi) { _, _ in saved = false }
        .task { usage = await SerpApi.usage() }
    }

    // MARK: Screen saver

    private var saverSection: some View {
        Section("Screen Saver") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Flight Atlas screen saver")
                    Text(saverStatus).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if saverInstalled {
                    Button("Open Settings…") { SaverInstaller.openSettings() }
                } else {
                    Button("Install") { installSaver() }.disabled(SaverInstaller.bundled == nil)
                }
            }
            if let p = saver.photoProblem, saverProblem == nil {
                HStack(alignment: .firstTextBaseline) {
                    Label(p, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open Privacy Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
                    }
                    .controlSize(.small)
                }
            }
            if let saverProblem {
                Label(saverProblem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if saverInstalled {
                HStack {
                    if saver.building {
                        ProgressView().controlSize(.small)
                        Text("Picking routes and photos…").font(.caption).foregroundStyle(.secondary)
                    } else if let s = saver.summary {
                        Text("Ready: \(s)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Refresh") { Task { await saver.build(history.flights) } }
                        .controlSize(.small).disabled(saver.building)
                    Button("Remove", role: .destructive) {
                        SaverInstaller.uninstall()
                        saverInstalled = false
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var saverStatus: String {
        let savior = SaverInstaller.screenSaviorURL != nil
        if saverInstalled {
            return savior ? "Installed. Pick Jet Setter in Screen Savior’s menu, or in System Settings › Screen Saver."
                          : "Installed. Pick Jet Setter in System Settings › Screen Saver."
        }
        return "Flies each of your routes on a globe, then shows photos from the trip."
            + (savior ? " Appears in Screen Savior and in System Settings." : " Adds it to System Settings › Screen Saver.")
    }

    private func installSaver() {
        do {
            try SaverInstaller.install()
            saverInstalled = true
            saverProblem = nil
            Task { await saver.build(history.flights) }
        } catch {
            saverProblem = "Couldn’t install the screen saver: \(error.localizedDescription)"
        }
    }

    private var syncDetail: String {
        let base = "Keeps your flights in iCloud Drive › Jet Setter, so every Mac signed in to your Apple ID has them."
        switch history.syncState {
        case .synced(let d) where syncHistory:
            return base + " Last synced \(d.formatted(date: .omitted, time: .shortened))."
        case .syncing where syncHistory:
            return base + " Syncing…"
        default:
            return base
        }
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
