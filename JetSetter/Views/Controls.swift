import AppKit
import SwiftUI

/// Coloured text that opens a URL: no button frame.
struct TextLink: View {
    let title: String
    let url: URL
    var systemImage: String?
    /// Icon before the text instead of after it.
    var leadingIcon = false
    var color = Color.accentColor

    init(_ title: String, url: URL, systemImage: String? = nil, leadingIcon: Bool = false, color: Color = .accentColor) {
        self.title = title
        self.url = url
        self.systemImage = systemImage
        self.leadingIcon = leadingIcon
        self.color = color
    }

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 3) {
                if leadingIcon, let systemImage { Image(systemName: systemImage).imageScale(.small) }
                Text(title)
                if !leadingIcon, let systemImage { Image(systemName: systemImage).imageScale(.small) }
            }
            .foregroundStyle(color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

/// A date shown as "Tue, Dec 15"; click for a calendar to pick from.
struct DateButton: View {
    let title: String
    @Binding var date: Date
    let from: Date
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.caption2).foregroundStyle(.secondary)
                    Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.callout.weight(.medium))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(open ? 0.09 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            DatePicker(title, selection: Binding(get: { date }, set: { date = $0; open = false }),
                       in: Calendar.current.startOfDay(for: from)..., displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(10)
        }
    }
}

/// Major airlines offered in the preferred-airline menu. "Any" isn't limited
/// to these: it searches every airline.
enum AirlineChoices {
    static let common: [String] = ["DL", "AA", "UA", "AS", "WN", "B6", "VS", "QF", "BA", "AM", "AC",
                                   "HA", "LH", "AF", "EK"]

    static func name(_ code: String) -> String { Places.airlineName(code) ?? code }
}
