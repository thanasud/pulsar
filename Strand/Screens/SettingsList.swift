import SwiftUI
import StrandDesign

/// The dimensions for settings rows, their glyph column and their controls.
enum SettingsListMetrics {
    /// The row tile's side: Apple's Settings size, from the one menu tile (`MenuSymbolTile`).
    static let tile: CGFloat = MenuSymbolTile.rowSize
    static let gap: CGFloat = 13
    static let radius: CGFloat = 26
    static let rowHeight: CGFloat = 52
    static let segmentHeight: CGFloat = 40
    static var separatorInset: CGFloat { tile + gap }
}

/// The glyph of a row's tile. In the new design every menu symbol sits on an Apple Settings tile in the colour of
/// its topic (`MenuTopic`, `MenuSymbolTile`, owner decisions 2026-12-18): a row names its topic where the symbol alone is ambiguous, and
/// names an explicit `hue` where a second row of the same topic would repeat a colour on its page. `tint` is
/// for a colour that means something (a destructive row in red) and wins over both.
struct SettingsIcon {
    let symbol: String
    var topic: MenuTopic? = nil
    var hue: AppleInspiredColorRole? = nil
    var tint: Color? = nil

    init(_ symbol: String, topic: MenuTopic? = nil, hue: AppleInspiredColorRole? = nil, tint: Color? = nil) {
        self.symbol = symbol
        self.topic = topic
        self.hue = hue
        self.tint = tint
    }

    /// The menu hue of the symbol: the explicit hue, else the named topic, else red for a destructive symbol,
    /// else the topic its symbol stands for.
    var menuRole: AppleInspiredColorRole? {
        if let hue { return hue }
        if let topic { return topic.role }
        if Self.destructiveSymbols.contains(symbol) { return .red }
        return Self.symbolTopics[symbol]?.role
    }

    /// Symbols of rows that delete or erase: red wherever they appear.
    static let destructiveSymbols: Set<String> = ["trash", "trash.fill", "xmark.bin.fill", "exclamationmark.octagon.fill"]

    var subjectColor: Color? { tint ?? menuRole?.menuColor }

    /// The topic a symbol stands for wherever it appears. A symbol that can mean two things is left out, and
    /// its rows name their topic.
    static let symbolTopics: [String: MenuTopic] = {
        let topics: [(MenuTopic, [String])] = [
            (.heart, ["heart.fill", "heart.text.square.fill", "bolt.heart.fill", "waveform.path.ecg", "lungs.fill",
                      "stethoscope", "waveform.path.ecg.rectangle", "heart.circle.fill", "cross.case.fill"]),
            (.sleep, ["moon.fill", "moon.stars.fill", "moon.zzz.fill", "bed.double.fill", "alarm", "alarm.fill",
                      "powersleep", "sunrise.fill"]),
            (.training, ["figure.run", "dumbbell", "dumbbell.fill", "figure.strengthtraining.traditional",
                         "figure.strengthtraining.functional", "gauge.with.needle", "flame.fill", "timer",
                         "stopwatch.fill", "figure.walk", "figure.walk.motion", "plusminus", "figure.cooldown",
                         "bolt.fill", "flame", "chair.lounge.fill", "chart.line.uptrend.xyaxis", "chart.bar.xaxis",
                         "gauge.with.dots.needle.33percent"]),
            (.food, ["fork.knife", "cup.and.saucer.fill", "leaf.fill", "battery.100percent", "battery.75percent",
                     "bolt.batteryblock.fill", "battery.25", "battery.25percent", "hourglass"]),
            (.water, ["drop.fill", "arrow.triangle.2.circlepath", "square.and.arrow.down", "externaldrive",
                      "externaldrive.fill", "doc.zipper", "square.and.arrow.up.on.square", "arrow.down.doc.fill",
                      "icloud.fill", "link", "internaldrive", "folder", "folder.fill", "icloud.and.arrow.up",
                      "externaldrive.fill.badge.icloud", "square.and.arrow.up", "square.and.arrow.up.fill",
                      "arrow.down.circle", "arrow.down.circle.fill", "tablecells", "doc.on.doc"]),
            (.coach, ["sparkles", "brain.head.profile", "flask.fill", "flask", "testtube.2", "brain", "lightbulb.fill",
                      "text.bubble", "text.bubble.fill", "bubble.left.and.bubble.right"]),
            (.body, ["scalemass", "scalemass.fill", "ruler", "ruler.fill", "figure.stand", "person.fill",
                     "figure.arms.open", "person.text.rectangle", "camera.fill", "drop.circle.fill", "thermometer.medium",
                     "hand.raised.fill"]),
            (.device, ["iphone", "applewatch", "sensor.tag.radiowaves.forward.fill", "sensor.tag.radiowaves.forward", "antenna.radiowaves.left.and.right",
                       "iphone.radiowaves.left.and.right", "hand.tap.fill", "slider.horizontal.3", "gearshape.fill",
                       "circle.lefthalf.filled", "paintpalette.fill", "eyedropper", "dock.rectangle", "hand.draw.fill",
                       "square.grid.2x2.fill", "textformat", "globe", "gyroscope", "heart.square.fill",
                       "app.badge.fill", "bell.badge.fill", "bell.fill", "bell.badge", "wand.and.stars", "clock.fill",
                       "lock.iphone", "eye.fill", "square.stack.3d.up.fill", "speaker.wave.2.fill", "key.fill",
                       "dot.radiowaves.up.forward", "antenna.radiowaves.left.and.right.slash", "shield", "lock.shield",
                       "shield.lefthalf.filled", "sun.max.fill"]),
            (.mind, ["wind", "face.smiling", "brain.filled.head.profile", "leaf.circle.fill"]),
            (.journal, ["book.fill", "book.closed.fill", "note.text", "questionmark.circle.fill", "info.circle.fill",
                        "map", "map.fill", "doc.text", "doc.text.fill", "graduationcap.fill", "text.book.closed.fill",
                        "chevron.left.forwardslash.chevron.right"]),
            (.goals, ["target", "star.fill", "trophy", "trophy.fill", "flag.fill", "rosette", "flag.checkered"]),
        ]
        return Dictionary(topics.flatMap { topic, symbols in symbols.map { ($0, topic) } },
                          uniquingKeysWith: { first, _ in first })
    }()
}

private struct SettingsTintKey: EnvironmentKey {
    static let defaultValue: Color = .blue
}

extension EnvironmentValues {
    /// The colour of the tiles on the current Settings page: the classic look's fallback, and the new design's
    /// for a symbol that names no topic.
    var settingsTint: Color {
        get { self[SettingsTintKey.self] }
        set { self[SettingsTintKey.self] = newValue }
    }
}

/// A settings glyph in a fixed column: on the shared menu tile in its topic's colour in the new design
/// (`MenuSymbolTile`), on the classic tile outside it.
struct SettingsTile: View {
    let icon: SettingsIcon
    var size: CGFloat = SettingsListMetrics.tile
    @Environment(\.settingsTint) private var pageTint

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        let glyph = Image(systemName: icon.symbol)
            .font(.system(size: size * 0.54, weight: .semibold))
        let tint = icon.subjectColor ?? pageTint
        Group {
            if NoopVisualStyle.skin == .forge {
                MenuSymbolTile(symbol: icon.symbol, tint: tint, size: size)
            } else {
                glyph.foregroundStyle(tint.gradient)
                    .frame(width: size, height: size)
                    .background(shape.fill(LinearGradient(colors: [Color.primary.opacity(0.10), Color.primary.opacity(0.01)],
                                                          startPoint: .top, endPoint: .bottom))
                        .background(shape.fill(StrandPalette.surfaceBase)))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
            }
        }
        .accessibilityHidden(true)
        .preference(key: SettingsRowHasTileKey.self, value: true)
    }
}

/// Tile, name and the info symbol right behind the name.
struct SettingsRowLabel: View {
    var icon: SettingsIcon? = nil
    let title: Text
    var info: Text? = nil
    var subtitle: Text? = nil

    var body: some View {
        HStack(spacing: SettingsListMetrics.gap) {
            if let icon { SettingsTile(icon: icon) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    title
                        .font(.system(.body))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let info {
                        // Without the row's name: it stands right beside the symbol that opened this.
                        SettingsInfoButton(text: info)
                    }
                }
                subtitle?.settingsCaption().multilineTextAlignment(.leading)
            }
        }
    }
}

/// One switch as one row.
struct SettingsToggleRow: View {
    var icon: SettingsIcon? = nil
    let title: LocalizedStringKey
    var info: Text? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsRowLabel(icon: icon, title: Text(title), info: info)
        }
        .toggleStyle(.switch)
        .tint(StrandPalette.chargeColor)
    }
}

/// The label of a row that opens something: an optional value and a chevron at the end.
struct SettingsLinkLabel: View {
    var icon: SettingsIcon? = nil
    let title: Text
    var info: Text? = nil
    var value: String? = nil
    var subtitle: Text? = nil

    var body: some View {
        HStack(spacing: 8) {
            SettingsRowLabel(icon: icon, title: title, info: info, subtitle: subtitle)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(.system(.body)).foregroundStyle(StrandPalette.textSecondary).lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: SettingsListMetrics.rowHeight - 16)
        .contentShape(Rectangle())
    }
}

/// Set by a row's tile, so the line under that row starts at the name rather than at the card's edge.
private struct SettingsRowHasTileKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Lays every child out as a row of its own and draws the hairline between them.
private struct SettingsRows: _VariadicView_UnaryViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        VStack(alignment: .leading, spacing: 0) {
            ForEach(children) { child in
                child
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: SettingsListMetrics.rowHeight, alignment: .leading)
                    .overlayPreferenceValue(SettingsRowHasTileKey.self, alignment: .bottom) { hasTile in
                        if child.id != last {
                            Rectangle()
                                .fill(StrandPalette.hairline)
                                .frame(height: 0.5)
                                .padding(.leading, hasTile ? SettingsListMetrics.separatorInset : 0)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }
}

/// A group of settings rows on a flat surface in Forge.
struct SettingsList<Content: View>: View {
    @AppStorage(CardAppearancePrefs.opacityKey) private var opacityPercent = CardAppearancePrefs.defaultPercent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let content: Content

    var body: some View {
        if NoopVisualStyle.skin == .forge {
            let shape = RoundedRectangle(cornerRadius: NoopVisualStyle.compactRadius, style: .continuous)
            let opacity = reduceTransparency ? 1 : Double(CardAppearancePrefs.effectivePercent(stored: opacityPercent, forge: true)) / 100
            rows.background(NoopVisualStyle.surface.opacity(opacity), in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(StrandPalette.hairlineStrong).allowsHitTesting(false)
                    }
                }
        } else {
            NoopCard(padding: 0, cornerRadius: SettingsListMetrics.radius) { rows }
        }
    }

    private var rows: some View {
        _VariadicView.Tree(SettingsRows()) { content }
            .padding(.horizontal, NoopMetrics.space4)
            .padding(.vertical, NoopMetrics.spaceHalf)
    }
}

/// The name above a card, with the card's info symbol directly behind it.
struct SettingsListTitle: View {
    let title: LocalizedStringKey
    var info: Text? = nil

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if let info {
                SettingsInfoButton(title: Text(title), text: info)
            }
        }
        .padding(.leading, 6)
    }
}

/// A titled card of rows with at most one line under it that must not be missed.
struct SettingsListGroup<Content: View>: View {
    var title: LocalizedStringKey? = nil
    var info: Text? = nil
    var note: Text? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            if let title { SettingsListTitle(title: title, info: info) }
            SettingsList { content }
            if let note {
                note.settingsCaption().padding(.horizontal, 6)
            }
        }
    }
}

/// A short choice as one capsule, with the selected option outlined in the app accent.
struct SettingsSegments<Value: Hashable>: View {
    let options: [(value: Value, label: Text)]
    @Binding var selection: Value
    @Namespace private var pill
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { selection = option.value }
                } label: {
                    option.label
                        .font(.system(.subheadline, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if selected {
                                Capsule().fill(NoopVisualStyle.surfaceTop)
                                    .overlay { Capsule().strokeBorder(StrandPalette.accent) }
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(NoopMetrics.spaceHalf)
        .frame(height: SettingsListMetrics.segmentHeight)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .opacity(isEnabled ? 1 : 0.55)
    }
}

/// A setting with a few short options: the name, and under it the capsule in the new design. The classic look
/// draws the row it always had.
struct SettingsChoiceRow<Value: Hashable, Classic: View>: View {
    let icon: SettingsIcon
    let title: LocalizedStringKey
    var info: Text? = nil
    let options: [(value: Value, label: Text)]
    @Binding var selection: Value
    @ViewBuilder let classic: Classic

    var body: some View {
        if NoopVisualStyle.skin == .forge {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                SettingsRowLabel(icon: icon, title: Text(title), info: info)
                SettingsSegments(options: options, selection: $selection)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text(title))
            }
            .padding(.vertical, NoopMetrics.space1)
        } else {
            classic
        }
    }
}

extension View {
    /// The value of a menu at a row's end: quiet grey in the new design, the classic tint otherwise.
    @ViewBuilder
    func settingsMenuTint(classic: Color? = nil) -> some View {
        if NoopVisualStyle.skin == .forge {
            tint(StrandPalette.textSecondary)
        } else if let classic {
            tint(classic)
        } else {
            appleInspiredTint("settings.controls")
        }
    }
}

/// Rows written one under another: each its own row of the surrounding card in the new design, a plain
/// column in the classic look.
struct SettingsRowStack<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder let content: Content

    var body: some View {
        if NoopVisualStyle.skin == .forge {
            content
        } else {
            VStack(alignment: .leading, spacing: spacing) { content }
        }
    }
}

extension View {
    /// The head of a Settings page in the new design: the name large beside the back button. A page that is
    /// the root of a sheet passes `close`, which draws that button.
    @ViewBuilder
    func settingsHeader(_ title: LocalizedStringKey, close: (() -> Void)? = nil) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let close {
                        ToolbarItem(placement: .topBarLeading) { SettingsCloseButton(close: close) }
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Text(title)
                            .font(.system(.title2, weight: .semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .fixedSize()
                            .accessibilityAddTraits(.isHeader)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    // The centred title would say the same thing a second time.
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0) }
                }
        } else {
            self
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let close {
                        ToolbarItem(placement: .topBarLeading) { SettingsCloseButton(close: close) }
                    }
                }
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct SettingsCloseButton: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) { Image(systemName: "xmark") }
            .accessibilityLabel(Text("Done"))
    }
}
#endif
