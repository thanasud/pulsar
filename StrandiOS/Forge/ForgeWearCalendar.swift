#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

/// The Trends calendar's second view: one cell per day, laid out like the Charge calendar (weeks as columns,
/// Monday on top) so switching between the two keeps every day in the same place. A day is empty when the
/// strap stored nothing, lightly filled when it was worn and fully filled when it was worn and active. The
/// states are the core's (`WearCalendar`); this view only draws them, in the page's own accent, never in
/// traffic-light colours, because wearing the strap is not good or bad.
struct ForgeWearStrip: View {
    let days: [WearCalendar.Day]

    private let cellSize: CGFloat = 12
    private let spacing: CGFloat = 3
    private let gutterWidth: CGFloat = 28

    private struct Week: Identifiable {
        let id: Int
        var cells: [WearCalendar.State?]
        var monthLabel: String?
    }

    private static let keyParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .current
        return c
    }()

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("MMM")
        return f
    }()

    /// Monday-first week columns. Built from the day keys in UTC, the zone they are banked in, so a day never
    /// slips into its neighbour's row.
    private var weeks: [Week] {
        var out: [Week] = []
        var current = Week(id: 0, cells: Array(repeating: nil, count: 7), monthLabel: nil)
        var lastMonth = -1
        var started = false
        for day in days {
            guard let date = Self.keyParser.date(from: day.day) else { continue }
            let row = (Self.utcCalendar.component(.weekday, from: date) + 5) % 7
            if row == 0 && started {
                out.append(current)
                current = Week(id: out.count, cells: Array(repeating: nil, count: 7), monthLabel: nil)
            }
            started = true
            current.cells[row] = day.state
            let month = Self.utcCalendar.component(.month, from: date)
            if month != lastMonth {
                current.monthLabel = Self.monthFormatter.string(from: date)
                lastMonth = month
            }
        }
        if started { out.append(current) }
        return out
    }

    /// Monday, Wednesday, Friday and Sunday in the reader's language, the rows between left blank.
    private static let rowLabels: [String] = {
        let symbols = DateFormatter().veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        let mondayFirst = Array(symbols[1...]) + [symbols[0]]
        return mondayFirst.enumerated().map { i, s in i % 2 == 0 ? s : "" }
    }()

    var body: some View {
        let weeks = self.weeks
        VStack(alignment: .leading, spacing: spacing) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(height: 14)
                ForEach(weeks) { week in
                    if let label = week.monthLabel {
                        Text(verbatim: label)
                            .font(.system(.caption2))
                            .foregroundStyle(ForgeColor.tertiary)
                            .fixedSize()
                            .offset(x: gutterWidth + spacing + CGFloat(week.id) * (cellSize + spacing))
                    }
                }
            }
            HStack(alignment: .top, spacing: spacing) {
                VStack(alignment: .trailing, spacing: spacing) {
                    ForEach(0..<7, id: \.self) { r in
                        Text(verbatim: Self.rowLabels[r])
                            .font(.system(.caption2))
                            .foregroundStyle(ForgeColor.tertiary)
                            .frame(width: gutterWidth, height: cellSize, alignment: .trailing)
                    }
                }
                ForEach(weeks) { week in
                    VStack(spacing: spacing) {
                        ForEach(0..<7, id: \.self) { row in
                            cell(week.cells[row])
                        }
                    }
                }
            }
        }
        // The cells are pure shapes; VoiceOver hears the whole calendar as one sentence.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.summary(days)))
    }

    @ViewBuilder private func cell(_ state: WearCalendar.State?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
        switch state {
        case .wornActive?:
            shape.fill(ForgeColor.accent).frame(width: cellSize, height: cellSize)
        case .worn?:
            shape.fill(ForgeColor.accent.opacity(ForgeWearStrip.wornOpacity)).frame(width: cellSize, height: cellSize)
        case .notWorn?:
            shape.fill(ForgeColor.fill).frame(width: cellSize, height: cellSize)
        case nil:
            Color.clear.frame(width: cellSize, height: cellSize)
        }
    }

    /// How strongly a worn but quiet day is filled: clearly there, clearly lighter than an active one.
    static let wornOpacity = 0.38

    /// "Wear calendar, 212 of 365 days worn, 96 of them active."
    static func summary(_ days: [WearCalendar.Day]) -> String {
        let t = WearCalendar.tally(days)
        guard t.wornTotal > 0 else { return String(localized: "Wear calendar, no days worn yet") }
        return String(localized: "Wear calendar, \(t.wornTotal) of \(days.count) days worn, \(t.active) of them active")
    }
}

/// The three states named under the wear calendar, in the cells' own fills.
struct ForgeWearLegend: View {
    var body: some View {
        // One line where the three fit, else under each other: no label is cut off.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                items
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var items: some View {
        item(ForgeColor.fill, Text("Not worn"))
        item(ForgeColor.accent.opacity(ForgeWearStrip.wornOpacity), Text("Worn"))
        item(ForgeColor.accent, Text("Worn and active"))
    }

    private func item(_ fill: Color, _ label: Text) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(fill).frame(width: 10, height: 10)
                .accessibilityHidden(true)
            label.font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(1)
        }
    }
}
#endif
