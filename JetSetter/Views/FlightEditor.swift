import SwiftUI

/// Adds one flight to Flight Atlas, or edits one that's there.
struct FlightEditor: View {
    @EnvironmentObject private var history: TripHistory
    @Environment(\.dismiss) private var dismiss

    /// The flight being edited; nil to add a new one.
    let editing: PastFlight?

    @State private var date = Date()
    @State private var from: Place?
    @State private var to: Place?
    @State private var flight = ""
    @State private var departs = ""
    @State private var arrives = ""
    @State private var aircraft = ""
    @State private var registration = ""
    @State private var seat = ""
    @State private var cabin = ""
    @State private var notes = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editing == nil ? "Add a Flight" : "Edit Flight").font(.headline).padding([.horizontal, .top], 18)
            Form {
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    LabeledContent("From") { PlaceField(title: "From", symbol: "airplane.departure", place: $from) }
                    LabeledContent("To") { PlaceField(title: "To", symbol: "airplane.arrival", place: $to) }
                    TextField("Flight", text: $flight, prompt: Text("UA 123"))
                    HStack {
                        TextField("Departs", text: $departs, prompt: Text("07:05"))
                        TextField("Arrives", text: $arrives, prompt: Text("08:40"))
                    }
                }
                Section("Optional") {
                    TextField("Aircraft", text: $aircraft, prompt: Text("A321neo or A21N"))
                    TextField("Registration", text: $registration, prompt: Text("N12345"))
                    HStack {
                        TextField("Seat", text: $seat, prompt: Text("14C"))
                        TextField("Class", text: $cabin, prompt: Text("Economy"))
                    }
                    TextField("Notes", text: $notes, prompt: Text("Why, who with…"), axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            .formStyle(.grouped)
            HStack {
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add Flight" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(from == nil || to == nil)
            }
            .padding([.horizontal, .bottom], 18)
        }
        .frame(width: 460)
        .onAppear(perform: load)
    }

    private static func place(_ code: String) -> Place {
        Place(code: code, name: Places.airportName(code) ?? Places.cityName(code) ?? code,
              cityName: Places.cityFor(code), country: Places.countryFor(code),
              kind: Places.airportName(code) == nil ? .city : .airport)
    }

    private func load() {
        guard let f = editing else { return }
        date = f.date
        from = Self.place(f.from)
        to = Self.place(f.to)
        flight = f.flightCode ?? ""
        departs = f.departs ?? ""
        arrives = f.arrives ?? ""
        aircraft = f.aircraft ?? ""
        registration = f.registration ?? ""
        seat = f.seat ?? ""
        cabin = f.cabin ?? ""
        notes = f.notes ?? ""
    }

    private func save() {
        guard let from, let to else { return }
        guard from.code != to.code else { error = "From and To are the same."; return }
        func clean(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        var f = editing ?? PastFlight(date: date, from: from.code, to: to.code)
        f.date = Calendar.current.startOfDay(for: date)
        f.from = from.code
        f.to = to.code
        if let fl = clean(flight) {
            let split = HistoryImport.splitFlight(fl)
            f.airline = split.airline
            f.flightNumber = split.number
        } else {
            f.airline = nil; f.flightNumber = nil
        }
        f.departs = clean(departs).flatMap(Dates.time) ?? clean(departs)
        f.arrives = clean(arrives).flatMap(Dates.time) ?? clean(arrives)
        f.aircraft = clean(aircraft).map(HistoryImport.aircraft)
        f.registration = clean(registration)?.uppercased()
        f.seat = clean(seat)
        f.cabin = clean(cabin)
        f.notes = clean(notes)
        if editing != nil {
            history.update(f)
        } else if history.add([f]) == 0 {
            error = "That flight is already in Flight Atlas."
            return
        }
        dismiss()
    }
}
