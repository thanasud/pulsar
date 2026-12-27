import SwiftUI
import StrandDesign
import StrandCore

/// "How accurate is Forge?" (wave 2 of the Forge round of 2026-12-17): the sleep-lab results in plain words, what each
/// heart figure is, what is not known, and that the data stays on the device while the code is open. The words come
/// from the shared `AccuracyText` over the core's `AccuracyClaims`, which Android's `ForgeAccuracyPage` reads too, so
/// the two pages cannot state a different figure. Built like "What Forge learned": a quiet header line, sections of
/// plain rows, no pictures of its own besides the page picture.
///
/// Opened from Settings › About (a sheet, `onClose` set), from the footer of "What Forge learned" and from the
/// onboarding page that introduces the scores.
///
/// Analysis migration required: no. Presentation only.
struct AccuracyView: View {
    /// Set when the page is shown in a sheet of its own; it then carries a Done button.
    var onClose: (() -> Void)? = nil

    private let page = AccuracyText.page()

    var body: some View {
        ScreenScaffold(title: "How accurate is Forge?",
                       subtitle: classicOnlySubtitle("What was checked against a sleep lab and what was not. Every figure says what it rests on.")) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                #if os(iOS)
                // The page's photograph, decorative only; it lives in the iOS catalogue.
                GoalHeroImage(name: "accuracyHero")
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
                #endif
                if NoopVisualStyle.skin == .forge {
                    Text(page.intro)
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(page.sections, id: \.id) { section in
                    sectionView(section)
                }
                Text(page.footer)
                    .settingsCaption()
                    .padding(.horizontal, 6)
            }
        }
        .pagePicture("checkmark.seal.fill", accent: "moon.zzz.fill", tint: .indigo)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onClose) }
            }
        }
    }

    // MARK: - Parts

    private func sectionView(_ section: AccuracyText.Section) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(section.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 6)
            SettingsList {
                ForEach(section.rows, id: \.id) { row in
                    rowView(row)
                }
            }
            if let note = section.note {
                Text(note).settingsCaption().padding(.horizontal, 6)
            }
            // The lab sets once per section, each naming the rows it stands behind, instead of under every row.
            if !section.sources.isEmpty {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    ForEach(section.sources, id: \.self) { line in
                        Text(line)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: AccuracyText.Row) -> some View {
        if let link = row.link, let url = URL(string: link) {
            Link(destination: url) {
                HStack(alignment: .top, spacing: NoopMetrics.space3) {
                    rowText(row)
                    Image(systemName: "arrow.up.right")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .padding(.top, NoopMetrics.space1)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            rowText(row)
        }
    }

    private func rowText(_ row: AccuracyText.Row) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Text(row.title)
                .font(SettingsRowFont.value)
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(row.text)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let limit = row.limit {
                Text(limit).settingsCaption()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, NoopMetrics.space3)
        .accessibilityElement(children: .combine)
    }
}
