import SwiftUI

/// A From/To field: type a city or airport, pick from suggestions.
struct PlaceField: View {
    let title: String
    let symbol: String
    @Binding var place: Place?
    /// Called after Return picks a place (e.g. to run the search).
    var onSubmit: (() -> Void)?

    @State private var text = ""
    @State private var suggestions: [Place] = []
    /// Suggestion picked with the arrow keys, if any.
    @State private var highlighted: Int?
    @State private var editingExisting = false
    @FocusState private var focused: Bool

    /// The suggestions on screen.
    private var shown: [Place] { Array(suggestions.prefix(6)) }

    /// Typing: either there's no place yet, or the user clicked to change it.
    private var editing: Bool { editingExisting || place == nil }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16)
            if editing || place == nil {
                TextField(title, text: $text, prompt: Text("\(title): city or airport"))
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        if let i = highlighted, shown.indices.contains(i) {
                            pick(shown[i])
                            onSubmit?()
                        } else {
                            Task { await resolve(orFirst: true); if place != nil { onSubmit?() } }
                        }
                    }
                    .onExitCommand { cancel() }
                    // ↓/↑ move through the suggestions; Return picks the highlighted one.
                    .onKeyPress(.downArrow) {
                        guard !shown.isEmpty else { return .ignored }
                        highlighted = min((highlighted ?? -1) + 1, shown.count - 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard let h = highlighted else { return .ignored }
                        highlighted = h > 0 ? h - 1 : nil
                        return .handled
                    }
            } else if let place {
                Button { startEditing() } label: {
                    HStack(spacing: 6) {
                        Text(place.cityName ?? place.name).foregroundStyle(.primary)
                        Text(place.code).font(.callout.monospaced()).foregroundStyle(.secondary)
                        if place.kind == .city {
                            Text("all airports").font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Change \(title.lowercased())")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        // Suggestions float over whatever is below instead of pushing it down.
        .overlay(alignment: .topLeading) {
            if editing, !suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, p in
                        Button { pick(p) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: p.kind == .city ? "building.2" : "airplane")
                                    .font(.caption).foregroundStyle(.secondary).frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.kind == .city ? p.name : (p.cityName ?? p.name))
                                    Text(p.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(p.code).font(.callout.monospaced()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(highlighted == i ? Color.accentColor.opacity(0.22) : .clear)
                                .padding(.horizontal, 4))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(SuggestionStyle())
                        .onHover { if $0 { highlighted = i } }
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 4))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: 36)
            }
        }
        .zIndex(editing && !suggestions.isEmpty ? 10 : 0)
        .preference(key: DropdownOpenKey.self, value: editing && !suggestions.isEmpty)
        .task(id: text) {
            guard editing else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            suggestions = (try? await Places.search(text)) ?? []
            highlighted = nil
        }
        .onChange(of: focused) { _, f in
            // Leaving the field: take a typed airport code as-is, otherwise put the old place back.
            guard !f, editing else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard !focused, editing else { return }
                Task {
                    await resolve(orFirst: false)
                    if editing { cancel() }
                }
            }
        }
    }

    private func startEditing() {
        text = ""
        suggestions = []
        editingExisting = true
        DispatchQueue.main.async { focused = true }
    }

    /// Picks the suggestion whose code matches what was typed (e.g. "SFO"),
    /// or with `orFirst`, the top suggestion.
    private func resolve(orFirst: Bool) async {
        let typed = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard !typed.isEmpty else { return }
        var list = suggestions
        if list.isEmpty { list = (try? await Places.search(typed)) ?? [] }
        let exact = list.filter { $0.code == typed }
        // A typed code that's both a city and its main airport: prefer the city (all airports).
        if let match = exact.first(where: { $0.kind == .city }) ?? exact.first {
            pick(match)
        } else if orFirst, let first = list.first {
            pick(first)
        }
    }

    private func pick(_ p: Place) {
        highlighted = nil
        place = p
        editingExisting = false
        suggestions = []
        text = ""
        focused = false
    }

    private func cancel() {
        guard place != nil else { return }
        editingExisting = false
        suggestions = []
        text = ""
    }
}

private struct SuggestionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.accentColor.opacity(0.18) : Color.clear)
    }
}

/// True while any airport field below has its suggestion dropdown open.
struct DropdownOpenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
