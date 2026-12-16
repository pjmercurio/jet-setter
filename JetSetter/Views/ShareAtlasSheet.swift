import AppKit
import SwiftUI

/// Atlas › People › Share My Atlas…: what to share, then inviting people.
struct ShareAtlasSheet: View {
    @EnvironmentObject private var history: TripHistory
    @EnvironmentObject private var people: AtlasPeople
    @Environment(\.dismiss) private var dismiss

    @State private var name = AtlasPeople.shared.shareName
    @State private var seats = AtlasPeople.shared.options.seats
    @State private var notes = AtlasPeople.shared.options.notes
    @State private var registrations = AtlasPeople.shared.options.registrations
    @State private var working = false
    @State private var error: String?
    @State private var confirmStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill").font(.system(size: 28)).foregroundStyle(.blue.gradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text(people.sharedFolder == nil ? "Share Your Flight Atlas" : "Sharing Your Flight Atlas")
                        .font(.title2.weight(.semibold))
                    Text("People you invite see your globe and statistics in their Jet Setter. They can't change anything.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            Form {
                TextField("Your name", text: $name, prompt: Text(NSFullUserName()))
                Section("Also share") {
                    Toggle("Seats and cabin class", isOn: $seats)
                    Toggle("Notes", isOn: $notes)
                    Toggle("Aircraft registrations", isOn: $registrations)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 210)

            if let folder = people.sharedFolder {
                invite(folder)
            } else {
                Text("This makes a folder called “\(firstName)’s Flight Atlas” in iCloud Drive with a copy of your \(history.flights.count) flights, kept up to date as you fly. Then you invite people to it.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if people.sharedFolder != nil {
                    Button("Stop Sharing…", role: .destructive) { confirmStop = true }
                }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button(people.sharedFolder == nil ? "Cancel" : "Done") {
                    if people.sharedFolder != nil { Task { await save(); dismiss() } } else { dismiss() }
                }
                .keyboardShortcut(people.sharedFolder == nil ? .cancelAction : .defaultAction)
                if people.sharedFolder == nil {
                    Button("Share") { Task { await save() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(working)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .confirmationDialog("Stop sharing your Flight Atlas?", isPresented: $confirmStop) {
            Button("Stop Sharing", role: .destructive) { people.stopSharing(); dismiss() }
        } message: {
            Text("The shared folder moves to the Trash, and everyone you invited loses access. Your own flights aren't touched.")
        }
    }

    private var firstName: String {
        let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? NSFullUserName() : name
        return n.split(separator: " ").first.map(String.init) ?? n
    }

    private func invite(_ folder: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Shared atlas ready: iCloud Drive › \(folder.lastPathComponent)", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium)).foregroundStyle(.green)
            Text("Now invite people. Choose **Collaborate** (or **Share Folder**), set access to **Only invited people** and permission to **View only**, then pick people from your contacts. Once they accept, your atlas shows up in their Jet Setter under People.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                SharePickerButton(title: "Invite People…", url: folder)
                    .frame(width: 130, height: 24)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            }
            Text("If Invite People doesn't offer iCloud sharing, use Show in Finder, then Control-click the folder and choose Share.")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func save() async {
        working = true
        defer { working = false }
        let opts = AtlasPeople.Options(seats: seats, notes: notes, registrations: registrations)
        switch await people.share(name: name, options: opts, flights: history.flights) {
        case .success: error = nil
        case .failure(let e): error = e.message
        }
    }
}

/// A push button that opens the system share menu for a file, anchored to itself.
struct SharePickerButton: NSViewRepresentable {
    let title: String
    let url: URL

    func makeNSView(context: Context) -> NSButton {
        let b = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.open(_:)))
        b.bezelStyle = .rounded
        return b
    }

    func updateNSView(_ b: NSButton, context: Context) {
        b.title = title
        context.coordinator.url = url
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject {
        var url: URL
        init(url: URL) { self.url = url }

        @objc func open(_ sender: NSButton) {
            let picker = NSSharingServicePicker(items: [url])
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}
