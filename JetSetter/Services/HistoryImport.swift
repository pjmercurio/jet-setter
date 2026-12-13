import Foundation

/// Reads past flights from a spreadsheet: CSV, TSV or Excel (.xlsx). Columns are
/// matched loosely by name (Date, Airline, Flight, From, To, Departs, Arrives,
/// Aircraft, Registration, Seat, Class, Notes), so exports from Flightradar24's
/// My Flights, Flighty, OpenFlights and hand-made sheets all work.
enum HistoryImport {
    struct Result {
        var flights: [PastFlight]
        /// Rows that couldn't be read, with why, e.g. "Row 12: unknown airport “XYZ”".
        var skipped: [String]
    }

    enum Failure: LocalizedError {
        case unreadable, oldExcel, noColumns(found: [String]), empty
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn't read that file."
            case .oldExcel: return "Old Excel files (.xls) aren't supported. Save it as .xlsx or .csv and try again."
            case .noColumns(let found):
                return "Couldn't find From and To columns (and a date). The file's columns are: \(found.joined(separator: ", "))."
            case .empty: return "That file has no rows."
            }
        }
    }

    @MainActor
    static func read(_ url: URL) async throws -> Result {
        await Places.loadDirectories()
        let rows: [[String]]
        switch url.pathExtension.lowercased() {
        case "xlsx", "xlsm": rows = try Xlsx.rows(url)
        case "xls": throw Failure.oldExcel
        default:
            guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
            rows = Csv.rows(text)
        }
        return try parse(rows)
    }

    // MARK: Columns

    enum Field: CaseIterable {
        case date, from, to, airline, flight, departs, arrives, aircraft, registration, seat, cabin, notes

        /// Header names that mean this field, normalized (lower case, letters and digits only).
        var names: [String] {
            switch self {
            case .date: return ["date", "flightdate", "departuredate", "depdate", "day", "datelocal", "departuredatelocal"]
            case .from: return ["from", "origin", "departure", "dep", "departureairport", "depairport", "fromairport",
                                "originairport", "departurecode", "fromcode", "origincode"]
            case .to: return ["to", "destination", "dest", "arrival", "arr", "arrivalairport", "arrairport", "toairport",
                              "destinationairport", "arrivalcode", "tocode", "destinationcode"]
            case .airline: return ["airline", "carrier", "airlinecode", "airlinename", "operator", "operatedby"]
            case .flight: return ["flight", "flightno", "flightnumber", "flightnum", "flightcode", "number", "fltno"]
            case .departs: return ["departs", "departuretime", "deptime", "std", "scheduleddeparture", "depart", "timedeparture",
                                   "gatedeparture", "takeoff"]
            case .arrives: return ["arrives", "arrivaltime", "arrtime", "sta", "scheduledarrival", "arrive", "timearrival",
                                   "gatearrival", "landing"]
            case .aircraft: return ["aircraft", "aircrafttype", "plane", "type", "equipment", "planetype", "model", "aircraftmodel"]
            case .registration: return ["registration", "reg", "tail", "tailnumber", "aircraftregistration"]
            case .seat: return ["seat", "seatnumber", "seatno"]
            case .cabin: return ["class", "cabin", "flightclass", "cabinclass", "fareclass", "travelclass"]
            case .notes: return ["notes", "note", "comment", "comments", "reason", "flightreason", "memo"]
            }
        }
    }

    static func norm(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    static func parse(_ all: [[String]]) throws -> Result {
        let rows = all.filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard !rows.isEmpty else { throw Failure.empty }
        // The header is the first of the top few rows that names both airports.
        var headerIndex = 0
        var columns: [Field: Int] = [:]
        for (i, r) in rows.prefix(10).enumerated() {
            let c = match(r)
            if c[.from] != nil, c[.to] != nil { headerIndex = i; columns = c; break }
        }
        guard columns[.from] != nil, columns[.to] != nil else {
            throw Failure.noColumns(found: rows[0].filter { !$0.isEmpty })
        }

        var flights: [PastFlight] = []
        var skipped: [String] = []
        for (i, r) in rows.enumerated() where i > headerIndex {
            func v(_ f: Field) -> String? {
                guard let c = columns[f], c < r.count else { return nil }
                let s = r[c].trimmingCharacters(in: .whitespacesAndNewlines)
                return s.isEmpty ? nil : s
            }
            let line = "Row \(i + 1)"
            guard let fromText = v(.from), let toText = v(.to) else { skipped.append("\(line): missing an airport"); continue }
            guard let from = airport(fromText) else { skipped.append("\(line): unknown airport “\(fromText)”"); continue }
            guard let to = airport(toText) else { skipped.append("\(line): unknown airport “\(toText)”"); continue }
            // A date of its own, or one in the departure time ("2024-03-02 07:05").
            guard let date = v(.date).flatMap(Dates.parse) ?? v(.departs).flatMap(Dates.parse) else {
                skipped.append("\(line): no date it could read (“\(v(.date) ?? "")”)"); continue
            }

            var f = PastFlight(date: date, from: from, to: to)
            let flight = v(.flight).map(splitFlight)
            f.airline = v(.airline).flatMap(airline) ?? flight?.airline
            f.flightNumber = flight?.number
            f.departs = v(.departs).flatMap(Dates.time)
            f.arrives = v(.arrives).flatMap(Dates.time)
            f.aircraft = v(.aircraft).map(aircraft)
            f.registration = v(.registration).map { $0.uppercased() }
            f.seat = v(.seat)
            f.cabin = v(.cabin)
            f.notes = v(.notes)
            flights.append(f)
        }
        return Result(flights: flights, skipped: skipped)
    }

    private static func match(_ header: [String]) -> [Field: Int] {
        var out: [Field: Int] = [:]
        let names = header.map(norm)
        // Exact names first, then names that start with one ("From (IATA)").
        for f in Field.allCases {
            if let i = names.firstIndex(where: { f.names.contains($0) }) { out[f] = i }
        }
        for f in Field.allCases where out[f] == nil {
            let taken = Set(out.values)
            if let i = names.indices.first(where: { i in
                !taken.contains(i) && f.names.contains { $0.count > 2 && names[i].hasPrefix($0) }
            }) { out[f] = i }
        }
        return out
    }

    // MARK: Values

    private static let codeInParens = try! NSRegularExpression(pattern: #"\(([A-Z0-9]{2,3})(?:/[A-Z0-9]{3,4})?\)"#)
    private static let bareCode = try! NSRegularExpression(pattern: #"\b([A-Z]{3})\b"#)

    /// "SAN", "San Diego (SAN)", "San Diego / San Diego International (SAN/KSAN)", or a city name.
    static func airport(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.count == 3, Places.isPlace(t.uppercased()) { return t.uppercased() }
        let ns = t as NSString
        let all = NSRange(location: 0, length: ns.length)
        if let m = codeInParens.firstMatch(in: t, range: all) {
            let c = ns.substring(with: m.range(at: 1))
            if Places.isPlace(c) { return c }
        }
        for m in bareCode.matches(in: t, range: all) {
            let c = ns.substring(with: m.range(at: 1))
            if Places.isPlace(c) { return c }
        }
        let city = t.split(separator: ",").first.map(String.init) ?? t
        return Places.cityCode(named: city.trimmingCharacters(in: .whitespaces))
            ?? Places.cityCode(named: t.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? t)
    }

    /// "UA", "United Airlines", "United Airlines (UA/UAL)".
    static func airline(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.count == 2, Places.airlineName(t) != nil { return t.uppercased() }
        let ns = t as NSString
        if let m = codeInParens.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) {
            let c = ns.substring(with: m.range(at: 1))
            if c.count == 2 { return c }
        }
        let name = t.components(separatedBy: " (").first ?? t
        return Places.airlineCode(named: name)
    }

    /// "UA123", "UA 123", "DL0712" → ("UA", "123"); "123" → (nil, "123").
    static func splitFlight(_ text: String) -> (airline: String?, number: String) {
        let t = text.uppercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        guard let p = LiveFlights.parse(t), p.airline.count == 2 else { return (nil, text) }
        return (p.airline, p.number)
    }

    /// "Airbus A321neo (A21N)" → "A21N"; anything else as written.
    static func aircraft(_ text: String) -> String {
        let ns = text as NSString
        let re = try! NSRegularExpression(pattern: #"\(([A-Z0-9]{3,4})\)"#)
        if let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        return text
    }
}

// MARK: - Dates

enum Dates {
    private static let formats = [
        "yyyy-MM-dd", "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy/MM/dd",
        "M/d/yyyy", "M/d/yy", "M/d/yyyy H:mm", "M/d/yyyy h:mm a", "M/d/yy H:mm",
        "d.M.yyyy", "d.M.yy", "d-MMM-yyyy", "d-MMM-yy", "d MMM yyyy", "d MMMM yyyy",
        "MMM d, yyyy", "MMMM d, yyyy", "MMM d yyyy", "EEE, MMM d, yyyy", "EEEE, MMMM d, yyyy",
    ]
    private static let formatters: [DateFormatter] = formats.map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = $0
        f.isLenient = false
        return f
    }

    /// A date in any common spelling, or an Excel day number.
    static func parse(_ text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespaces)
        // Excel stores dates as days since 30 Dec 1899.
        if let n = Double(t), n > 10_000, n < 80_000 {
            return Date(timeIntervalSince1970: (n - 25_569) * 86_400).addingTimeInterval(-Double(TimeZone.current.secondsFromGMT()))
        }
        // A two-digit year can also match a four-digit pattern (as year 23), so check the year.
        for f in formatters {
            if let d = f.date(from: t), (1940...2100).contains(Calendar.current.component(.year, from: d)) { return d }
        }
        return nil
    }

    /// "07:05", "7:05 AM", "2024-03-02 07:05", or an Excel time fraction → "07:05".
    static func time(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let n = Double(t), n >= 0 {
            let minutes = Int(((n - n.rounded(.down)) * 1440).rounded())
            guard minutes > 0 || n < 1 else { return nil }
            return String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60)
        }
        let re = try! NSRegularExpression(pattern: #"(\d{1,2}):(\d{2})(?::\d{2})?\s*([AaPp][Mm])?"#)
        let ns = t as NSString
        guard let m = re.matches(in: t, range: NSRange(location: 0, length: ns.length)).last else { return nil }
        var h = Int(ns.substring(with: m.range(at: 1))) ?? 0
        let min = Int(ns.substring(with: m.range(at: 2))) ?? 0
        if m.range(at: 3).location != NSNotFound {
            let pm = ns.substring(with: m.range(at: 3)).lowercased() == "pm"
            if pm, h < 12 { h += 12 }
            if !pm, h == 12 { h = 0 }
        }
        return String(format: "%02d:%02d", h, min)
    }
}

// MARK: - CSV

enum Csv {
    /// Rows of cells; handles quoted cells, doubled quotes, and commas, semicolons or tabs.
    static func rows(_ text: String) -> [[String]] {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let sep: Character = [",", ";", "\t"].max { a, b in
            firstLine.filter { $0 == a }.count < firstLine.filter { $0 == b }.count
        } ?? ","
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var chars = text.makeIterator()
        var pending: Character?
        while let c = pending ?? chars.next() {
            pending = nil
            if quoted {
                if c == "\"" {
                    if let n = chars.next() {
                        if n == "\"" { cell.append("\"") } else { quoted = false; pending = n }
                    } else { quoted = false }
                } else { cell.append(c) }
            } else if c == "\"" && cell.isEmpty {
                quoted = true
            } else if c == sep {
                row.append(cell); cell = ""
            } else if c == "\n" || c == "\r" || c == "\r\n" {
                row.append(cell); cell = ""
                rows.append(row); row = []
            } else {
                cell.append(c)
            }
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        // Drop a byte-order mark on the first cell.
        if var first = rows.first, let c = first.first, c.hasPrefix("\u{FEFF}") {
            first[0] = String(c.dropFirst()); rows[0] = first
        }
        return rows
    }
}

// MARK: - Excel

/// The first sheet of an .xlsx file. An .xlsx is a zip of XML files: the sheet's
/// cells, and a shared table of the text they use.
enum Xlsx {
    static func rows(_ url: URL) throws -> [[String]] {
        guard let list = unzip(url, ["-Z1"]) .flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw HistoryImport.Failure.unreadable
        }
        let names = list.split(separator: "\n").map(String.init)
        let sheets = names.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard let sheet = sheets.first, let sheetData = unzip(url, ["-p", sheet]) else {
            throw HistoryImport.Failure.unreadable
        }
        var shared: [String] = []
        if names.contains("xl/sharedStrings.xml"), let d = unzip(url, ["-p", "xl/sharedStrings.xml"]) {
            let p = SharedStrings()
            let x = XMLParser(data: d)
            x.delegate = p
            x.parse()
            shared = p.strings
        }
        let p = Sheet(shared: shared)
        let x = XMLParser(data: sheetData)
        x.delegate = p
        x.parse()
        return p.rows
    }

    private static func unzip(_ url: URL, _ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = [args[0], url.path] + args.dropFirst()
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    private final class SharedStrings: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = ""
        private var inText = false
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if e == "si" { current = "" }
            if e == "t" { inText = true }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inText { current += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "t" { inText = false }
            if e == "si" { strings.append(current) }
        }
    }

    private final class Sheet: NSObject, XMLParserDelegate {
        let shared: [String]
        var rows: [[String]] = []
        private var row: [String] = []
        private var column = 0
        private var type: String?
        private var value = ""
        private var inValue = false
        init(shared: [String]) { self.shared = shared }

        /// "C12" → 2.
        private static func columnIndex(_ ref: String) -> Int {
            var n = 0
            for c in ref.unicodeScalars where c.properties.isAlphabetic {
                n = n * 26 + Int(c.value) - 64
            }
            return max(0, n - 1)
        }

        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            switch e {
            case "row": row = []
            case "c":
                column = a["r"].map(Self.columnIndex) ?? row.count
                type = a["t"]
                value = ""
            case "v", "t": inValue = true
            default: break
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inValue { value += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "v", "t": inValue = false
            case "c":
                var text = value
                if type == "s", let i = Int(value), i < shared.count { text = shared[i] }
                while row.count < column { row.append("") }
                if row.count == column { row.append(text) } else { row[column] = text }
            case "row": rows.append(row)
            default: break
            }
        }
    }
}
