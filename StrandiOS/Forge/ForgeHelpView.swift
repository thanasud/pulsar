#if os(iOS)
import SwiftUI
import StrandDesign

/// How it works (owner 2026-11-28, onboarding round 7): short guides to every part of NOOP, read from the one help
/// source (`HelpCatalog`), with a search field and a "Show me" button that leads to the place itself. The first row
/// of Settings, so someone looking for help finds it at the top of the page they open first.
///
/// Analysis migration required: no. Presentation only.
struct ForgeHelpView: View {
    @EnvironmentObject private var router: NavRouter
    @State private var query = ""
    @State private var tipsOn = HelpTips.isEnabled()

    private var found: [HelpTopic] { HelpCatalog.search(query) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Short answers to where things are and how they work. Show me takes you there.")
                    .font(ForgeFont.body)
                    .foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                searchField
                HStack(spacing: 12) {
                    Button { HelpTour.start(); router.open(help: .today) } label: {
                        Label("Start the tour", systemImage: "hand.tap.fill")
                            .font(.system(.subheadline, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Toggle(isOn: $tipsOn) { Text("Tips").font(.system(.subheadline)) }
                        .fixedSize()
                        .onChange(of: tipsOn) { _, on in HelpTips.setEnabled(on) }
                }
                if found.isEmpty {
                    Text("Nothing found. Try another word or ask the coach.")
                        .font(ForgeFont.body)
                        .foregroundStyle(ForgeColor.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 8)
                }
                ForEach(HelpTopic.Section.allCases, id: \.self) { section in
                    let rows = found.filter { $0.section == section }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.title)
                                .font(.system(.footnote, weight: .semibold))
                                .textCase(.uppercase)
                                .foregroundStyle(ForgeColor.secondary)
                                .padding(.leading, 16)
                                .accessibilityAddTraits(.isHeader)
                            ForgeGroup {
                                ForEach(Array(rows.enumerated()), id: \.element) { index, topic in
                                    if index > 0 { ForgeRowDivider(inset: ForgeRowDivider.menuInset) }
                                    ForgeHelpRow(topic: topic, tint: Self.tint(section)) {
                                        if let target = topic.target { router.open(help: target) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(Text("Quick guide"))
        .navigationBarTitleDisplayMode(.large)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField(String(localized: "Search the guide"), text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(ForgeColor.text)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").tapArea(12) }
                    .accessibilityLabel(Text("Clear"))
            }
        }
        .font(.system(.body))
        .foregroundStyle(ForgeColor.secondary)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: ForgeRadius.inner, style: .continuous).fill(ForgeColor.fill))
    }

    /// One colour per section, the Settings tile colours.
    static func tint(_ section: HelpTopic.Section) -> Color {
        switch section {
        case .today: return ForgeColor.accent
        case .strap: return .green
        case .values: return ForgeColor.charge
        case .training: return ForgeColor.effort
        case .goalsCoach: return .indigo
        case .data: return .gray
        }
    }
}

/// One topic: its symbol, title and text, and "Show me" when it has a place to lead to.
struct ForgeHelpRow: View {
    let topic: HelpTopic
    let tint: Color
    let showMe: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            MenuSymbolTile(symbol: topic.symbol, tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(topic.title)
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(topic.body)
                    .font(.system(.footnote))
                    .foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if topic.target != nil {
                    Button(action: showMe) {
                        Label("Show me", systemImage: "arrow.right.circle.fill")
                            .font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(ForgeColor.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    .accessibilityHint(Text(topic.title))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
#endif
