import SwiftUI

/// A month grid with the cheapest recent fare for each departure day,
/// coloured cheap → pricey. Clicking a day searches that date.
struct CalendarView: View {
    var close: () -> Void
    @EnvironmentObject private var s: SearchStore

    private let cal = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .disabled(cal.compare(s.calendarMonth, to: Date(), toGranularity: .month) != .orderedDescending)
                Spacer()
                VStack(spacing: 1) {
                    Text(s.calendarMonth.formatted(.dateTime.month(.wide).year())).font(.headline)
                    if let from = s.from, let to = s.to {
                        Text("\(from.code) \(s.isReturn ? "⇄" : "→") \(to.code) · cheapest \(s.isReturn ? "return " : "")fare by departure day")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { step(1) } label: { Image(systemName: "chevron.right") }
            }
            .buttonStyle(.borderless)

            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(weekdaySymbols, id: \.self) { d in
                    Text(d).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { cell(day) } else { Color.clear.frame(height: 46) }
                }
            }

            ZStack {
                if s.calendarLoading {
                    ProgressView().controlSize(.small)
                } else if let e = s.calendarError {
                    Text(e).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    HStack(spacing: 12) {
                        legend(.green, "Cheapest")
                        legend(.orange, "Mid")
                        legend(.red, "Priciest")
                        Spacer()
                        Text("Recent prices · per person").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(height: 30)

            HStack {
                Spacer()
                Button("Back to results", action: close).disabled(s.searched == nil)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private var range: (Double, Double)? {
        let p = s.calendar.values.map(\.priceValue)
        guard let lo = p.min(), let hi = p.max() else { return nil }
        return (lo, hi)
    }

    private func cell(_ day: Date) -> some View {
        let key = Fmt.apiDay(day)
        let offer = s.calendar[key]
        let past = day < cal.startOfDay(for: Date())
        let selected = cal.isDate(day, inSameDayAs: s.depart)
        let tint = offer.map { color($0.priceValue) } ?? .clear
        return Button {
            s.choose(day: day)
            close()
        } label: {
            VStack(spacing: 2) {
                Text("\(cal.component(.day, from: day))").font(.callout.weight(selected ? .bold : .regular))
                Text(offer.map { Fmt.price($0.price, $0.currency) } ?? " ")
                    .font(.system(size: 9, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(tint == .clear ? Color.secondary : tint)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 7).fill(tint.opacity(offer == nil ? 0 : 0.14)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(past)
        .opacity(past ? 0.35 : 1)
        .help(offer.map { "\(Fmt.price($0.price, $0.currency)) · \(Fmt.stops($0.outbound.stops)) · \($0.airline)" } ?? "")
    }

    private func color(_ p: Double) -> Color {
        guard let (lo, hi) = range, hi > lo else { return .green }
        let t = (p - lo) / (hi - lo)
        return t < 0.33 ? .green : t < 0.66 ? .orange : .red
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(t).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var weekdaySymbols: [String] {
        let sym = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(sym[first...] + sym[..<first]).enumerated().map { "\($0.element)\(String(repeating: "\u{200B}", count: $0.offset))" }
    }

    /// Leading blanks then each day of the month.
    private var cells: [Date?] {
        guard let start = cal.date(from: cal.dateComponents([.year, .month], from: s.calendarMonth)),
              let days = cal.range(of: .day, in: .month, for: start) else { return [] }
        let lead = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + days.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: start) }
    }

    private func step(_ n: Int) {
        s.calendarMonth = cal.date(byAdding: .month, value: n, to: s.calendarMonth)!
        s.loadCalendar()
    }
}
