import StrandDesign
import SwiftUI

/// The label of the thin dashed line where the imported WHOOP history ends on a Trends chart (`ImportedHistoryEnd`):
/// what the line is, its day and one sentence behind the info symbol.
struct ForgeImportedHistoryEndNote: View {
    /// The first calculated day, at midnight UTC as the chart places it.
    let day: Date

    var body: some View {
        HStack(spacing: 8) {
            Path { p in
                p.move(to: CGPoint(x: 0.5, y: 0))
                p.addLine(to: CGPoint(x: 0.5, y: 16))
            }
            .stroke(StrandPalette.textSecondary, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            .frame(width: 1, height: 16)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("From here calculated by Forge").foregroundStyle(ForgeColor.secondary)
                Text(verbatim: day.formatted(Self.format)).foregroundStyle(ForgeColor.tertiary)
            }
            .font(ForgeFont.caption)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            SettingsInfoButton(text: Text("Up to this line the scores come from your WHOOP export. After it Forge works them out on this phone, so a step here can come from the change and not from you."))
        }
    }

    private static let format: Date.FormatStyle = {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.activeLocale)
        style.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return style
    }()
}
