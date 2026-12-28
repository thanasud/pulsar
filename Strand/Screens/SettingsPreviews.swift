import SwiftUI
import StrandDesign

/// A choice shown as pictures: one large tile per option with a drawing of what it changes and its name, the
/// chosen one filled and outlined in the page's colour. For every setting whose effect can be seen.
struct SettingsPreviewTiles<Value: Hashable, Preview: View>: View {
    let title: LocalizedStringKey
    var info: Text? = nil
    let options: [(value: Value, label: Text)]
    @Binding var selection: Value
    var columns: Int? = nil
    var height: CGFloat = 68
    @ViewBuilder let preview: (Value) -> Preview

    @Environment(\.settingsTint) private var pageTint

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            SettingsRowLabel(title: Text(title), info: info)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopMetrics.space2),
                                     count: columns ?? max(2, options.count)),
                      spacing: NoopMetrics.space2) {
                ForEach(options, id: \.value) { option in
                    tile(option.value, option.label)
                }
            }
        }
        .padding(.vertical, NoopMetrics.space1)
    }

    private func tile(_ value: Value, _ label: Text) -> some View {
        let selected = value == selection
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { selection = value } label: {
            VStack(spacing: NoopMetrics.space2) {
                preview(value)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                label
                    .font(.system(.subheadline, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            }
            .padding(NoopMetrics.space2)
            .frame(maxWidth: .infinity)
            .background(shape.fill(selected ? pageTint.opacity(0.18) : Color.primary.opacity(0.06)))
            .overlay(shape.strokeBorder(selected ? pageTint : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A tiny screen in light, dark or both halves.
struct ThemePreview: View {
    let mode: AppearanceMode

    var body: some View {
        switch mode {
        case .light: screen(dark: false)
        case .dark: screen(dark: true)
        case .system:
            HStack(spacing: 0) {
                screen(dark: false)
                screen(dark: true)
            }
        }
    }

    private func screen(dark: Bool) -> some View {
        let page = dark ? Color.black : Color(white: 0.93)
        let card = dark ? Color(white: 0.16) : Color.white
        return VStack(spacing: 6) {
            Circle().trim(from: 0, to: 0.72).stroke(StrandPalette.chargeColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 26, height: 26)
            RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 10)
            RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 10)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(page)
    }
}

/// Three nested rings in a colour profile's own colours.
struct ProfilePreview: View {
    let colors: [Color]

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .trim(from: 0, to: [0.8, 0.65, 0.5][index])
                    .stroke(colors[index % colors.count], style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(CGFloat(index) * 8)
            }
        }
        .frame(width: 54, height: 54)
    }
}

/// The score ring exactly as the app draws it in one of its three styles.
struct RingStylePreview: View {
    let style: ScoreRingStyle

    private let model = OrganicScoreVisualModel.resolve(metric: .charge, value: 72, scaleMaximum: 100)

    var body: some View {
        ScoreRing(model: model, tint: StrandPalette.chargeColor, score: 72, decimals: 0, frame: .still,
                  diameter: 80, memoKey: "settings.preview", namesBand: false, style: style)
    }
}

/// A few bars in the colours one chart style gives the data.
struct ChartColorPreview: View {
    let style: ChartStyle

    var body: some View {
        let colors = StrandPalette.swatch(for: style)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(colors.enumerated()), id: \.offset) { index, color in
                Capsule().fill(color).frame(width: 7, height: [22, 34, 46, 30, 40][index % 5])
            }
        }
    }
}

/// A night drawn in the chosen sleep-chart shape.
struct SleepChartPreview: View {
    let style: SleepChartStyle

    private let levels = [1, 2, 3, 2, 0, 1, 2, 1, 0]

    private func color(_ level: Int) -> Color {
        switch level {
        case 0: return StrandPalette.sleepAwake
        case 1: return StrandPalette.sleepREM
        case 2: return StrandPalette.sleepLight
        default: return StrandPalette.sleepDeep
        }
    }

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 8
            let width = (size.width - inset * 2) / CGFloat(levels.count)
            let step = (size.height - inset * 2) / 4
            for (index, level) in levels.enumerated() {
                let x = inset + CGFloat(index) * width
                let y = inset + CGFloat(level) * step
                let fill: Color
                switch style {
                case .classic, .filled: fill = color(level)
                case .garminFilled: fill = [Color.pink, Color.purple, Color.cyan, Color.blue][level]
                case .ribbon: fill = [Color.orange.opacity(0.6), Color.mint, Color.cyan, Color.blue][level]
                }
                let rect: CGRect
                switch style {
                case .classic: rect = CGRect(x: x, y: y, width: width - 1, height: step - 3)
                case .filled, .garminFilled: rect = CGRect(x: x, y: y, width: width + 0.5, height: size.height - inset - y)
                case .ribbon: rect = CGRect(x: x, y: y + step * 0.2, width: width + 0.5, height: step * 0.55)
                }
                context.fill(Path(roundedRect: rect, cornerRadius: style == .classic ? 3 : 0), with: .color(fill))
            }
        }
    }
}

/// A trend drawn as a line or as bars.
struct TrendPreview: View {
    let bars: Bool

    private let values: [CGFloat] = [0.35, 0.55, 0.45, 0.7, 0.6, 0.85, 0.75]

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 12
            let step = (size.width - inset * 2) / CGFloat(values.count - 1)
            let height = size.height - inset * 2
            if bars {
                for (index, value) in values.enumerated() {
                    let rect = CGRect(x: inset + CGFloat(index) * step - 3, y: size.height - inset - value * height,
                                      width: 6, height: value * height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(StrandPalette.effortColor))
                }
            } else {
                var path = Path()
                for (index, value) in values.enumerated() {
                    let point = CGPoint(x: inset + CGFloat(index) * step, y: size.height - inset - value * height)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.stroke(path, with: .color(StrandPalette.effortColor),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// The scene artwork of one motif at midday.
struct MotifPreview: View {
    let motif: SceneMotif

    var body: some View {
        Color.clear.overlay(
            Image(DayCycleScene.assetName(hour: 12, motif: motif))
                .resizable()
                .scaledToFill()
        )
    }
}

#if os(iOS)
/// The app icon as it would sit on the Home Screen (a small copy of each icon's artwork).
struct AppIconPreview: View {
    let navy: Bool

    var body: some View {
        Image(navy ? "icon-preview-navy" : "icon-preview-default")
            .resizable()
            .scaledToFit()
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}
#endif

/// Blocks standing for a layout: how a workout screen or a list of exercises is arranged.
struct LayoutPreview: View {
    /// Heights of the blocks from top to bottom.
    let blocks: [CGFloat]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, height in
                RoundedRectangle(cornerRadius: 4)
                    .fill(index == 0 ? StrandPalette.chargeColor.opacity(0.8) : Color.primary.opacity(0.18))
                    .frame(height: height)
            }
        }
        .padding(.horizontal, 14)
    }
}

/// A night as one bar with the part the value is measured over lit.
struct NightWindowPreview: View {
    let deepOnly: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "moon.stars.fill").foregroundStyle(StrandPalette.restColor)
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    Capsule()
                        .fill(!deepOnly || index == 1 || index == 3 ? StrandPalette.restColor : Color.primary.opacity(0.15))
                        .frame(height: 10)
                }
            }
            .padding(.horizontal, 14)
        }
    }
}

/// A large symbol for a choice that has a picture of its own.
struct SymbolPreview: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(.largeTitle))
            .foregroundStyle(tint.gradient)
    }
}
