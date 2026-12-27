#if os(iOS)
import SwiftUI

// The run card and the handlebar strip as a PDF to print or share (G36). Black on white at the size it is meant to be
// carried: a card of 10 by 15 cm, or a strip of 6 cm for the handlebar, both as long as their lines need.
//
// Analysis migration required: no.

@MainActor
enum RaceSheetPDF {
    static func share(_ sheet: RaceSheetModel) {
        TrendsReportRenderer.exportPDF(page: RaceSheetPage(sheet: sheet),
                                       suggestedName: FileExport.timestampedName(sheet.strip ? "handlebar-card" : "run-card", ext: "pdf"))
    }
}

struct RaceSheetPage: View {
    let sheet: RaceSheetModel
    private var width: CGFloat { sheet.strip ? 170 : 283 }
    private var size: CGFloat { sheet.strip ? 8 : 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(sheet.title).font(.system(size: size + 4, weight: .bold))
            Text(sheet.subtitle).font(.system(size: size, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 3) {
                GridRow { ForEach(Array(sheet.columns.enumerated()), id: \.offset) { Text($0.element).fontWeight(.semibold) } }
                ForEach(Array(sheet.rows.enumerated()), id: \.offset) { _, row in
                    Rectangle().fill(Color.black.opacity(0.25)).frame(height: 0.5)
                    GridRow {
                        Text(row.place)
                        Text(row.target).fontWeight(.bold)
                        Text(row.clock)
                        Text(row.note).font(.system(size: size - 1.5))
                    }
                }
            }
            .font(.system(size: size)).monospacedDigit()
            ForEach(sheet.foot, id: \.self) { Text($0).font(.system(size: size, weight: .semibold)) }
        }
        .foregroundStyle(Color.black)
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}
#endif
