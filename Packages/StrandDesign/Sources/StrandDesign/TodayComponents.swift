import SwiftUI

// MARK: - Today surfaces

/// The visual surface used by Today-only cards. It deliberately lives beside the global component
/// system instead of changing `NoopCard`: the Today refresh can therefore evolve without silently
/// restyling cards on Sleep, Health, Trends, or Settings.
public struct TodayCardSurface: View {
    private let tint: Color?
    /// Forge only: a wash of the measure's colour from the top edge, as the cards above carry it.
    private let wash: Color?
    private let cornerRadius: CGFloat
    private let surfaceOpacity: Double
    /// nil follows the subtree default (`noopCardKind(_:)`), `.data` unless a screen sets it.
    private let kind: NoopCardKind?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.noopCardKind) private var environmentKind
    @Environment(\.noopQuietCardRims) private var quietRims

    public init(tint: Color? = nil,
                wash: Color? = nil,
                cornerRadius: CGFloat = NoopMetrics.cardRadius,
                surfaceOpacity: Double = 1,
                kind: NoopCardKind? = nil) {
        self.tint = tint
        self.wash = wash
        self.cornerRadius = cornerRadius
        self.surfaceOpacity = surfaceOpacity
        self.kind = kind
    }

    #if os(iOS)
    private static let quietEdges = true
    #else
    private static let quietEdges = false
    #endif

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let opacity = reduceTransparency ? 1 : max(0, min(1, surfaceOpacity))
        let chrome = NoopCardChrome.resolve(
            kind: kind ?? environmentKind,
            isLight: colorScheme == .light,
            isTransparent: opacity < 0.99,
            increasedContrast: contrast == .increased,
            quietEdges: Self.quietEdges,
            quietRims: quietRims)

        shape
            .fill(StrandPalette.surfaceRaised.opacity(opacity))
            .overlay {
                if let tint {
                    shape.fill(tint.opacity((colorScheme == .dark ? 0.075 : 0.045) * opacity))
                }
            }
            .overlay {
                if NoopVisualStyle.skin == .forge, let wash {
                    shape.fill(LinearGradient(colors: [wash.opacity(colorScheme == .dark ? 0.14 : 0.13), wash.opacity(0)],
                                              startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.7)))
                }
            }
            .overlay {
                // Forge cards catch light from above: a rim that fades out down the side.
                if NoopVisualStyle.skin == .forge {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(colorScheme == .light ? 0.9 : 0.10), .white.opacity(0)],
                                       startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35)),
                        lineWidth: 1)
                }
            }
            .overlay {
                // The redesign's cards have no edge of their own.
                switch NoopVisualStyle.skin == .forge ? .none : chrome.rim {
                case .none:
                    EmptyView()
                case .hairline:
                    shape.strokeBorder(StrandPalette.hairline, lineWidth: NoopMetrics.hairlineWidth)
                case .strong:
                    shape.strokeBorder(colorScheme == .light ? StrandPalette.hairline : StrandPalette.hairlineStrong,
                                       lineWidth: 1.5)
                case .tinted, .tintedStrong:
                    shape.strokeBorder((tint ?? StrandPalette.hairlineStrong).opacity(chrome.rim == .tintedStrong ? 0.85 : 0.45),
                                       lineWidth: chrome.rim == .tintedStrong ? 1.5 : 1)
                }
            }
            .shadow(color: NoopVisualStyle.skin == .forge && colorScheme == .light ? NoopVisualStyle.shadowTint.opacity(0.10) : .clear,
                    radius: 3, x: 0, y: 1)
            .shadow(
                color: colorScheme == .dark ? .black.opacity(0.18)
                                            : (NoopVisualStyle.skin == .forge ? NoopVisualStyle.shadowTint.opacity(0.12) : (chrome.shadow ? .black.opacity(NoopCardChrome.lightShadowOpacity) : .clear)),
                radius: colorScheme == .dark ? 12 : NoopCardChrome.lightShadowRadius,
                x: 0,
                y: colorScheme == .dark ? 6 : NoopCardChrome.lightShadowOffsetY
            )
    }
}

// MARK: - Today metric tile

/// A compact, modern Today metric tile: a pastel icon disc, strong value hierarchy, an optional
/// progress track, and the existing trend. Callers continue to own all values, routes, order, and state.
public struct TodayMetricTile<Accessory: View>: View {
    private let label: Text
    private let systemImage: String
    private let value: String
    private let unit: String
    private let caption: String?
    private let tint: Color
    private let progress: Double?
    private let reservesProgressSpace: Bool
    private let delta: String?
    private let deltaColor: Color
    private let sparkline: [Double]?
    private let sparkColor: Color
    private let sparklineHeight: CGFloat?
    private let dense: Bool
    private let surfaceOpacity: Double
    /// False keeps the tile's surface neutral and the tint on the icon, bar and sparkline only.
    private let tintsSurface: Bool
    /// The figure alone, without a line under it: set larger to fill the tile.
    private let largeFigure: Bool
    /// The tile's read has not come back yet (`LoadPhase.loading`): soft bars in the shapes of the figure and its
    /// line stand where they will be, and nothing claims there is no data (W2-7). The caption is not drawn then;
    /// it is spoken as the tile's value, so the caller passes the word for loading there.
    private let placeholder: Bool
    @ViewBuilder private let accessory: () -> Accessory

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var regularValueSize: CGFloat = 22
    @ScaledMetric(relativeTo: .title3) private var denseValueSize: CGFloat = 20
    @ScaledMetric(relativeTo: .largeTitle) private var largeValueSize: CGFloat = 34
    @ScaledMetric(relativeTo: .title) private var largeDenseValueSize: CGFloat = 28

    public init(label: Text,
                systemImage: String,
                value: String,
                unit: String = "",
                caption: String? = nil,
                tint: Color,
                progress: Double? = nil,
                reservesProgressSpace: Bool = false,
                delta: String? = nil,
                deltaColor: Color = StrandPalette.textTertiary,
                sparkline: [Double]? = nil,
                sparkColor: Color? = nil,
                sparklineHeight: CGFloat? = nil,
                dense: Bool = false,
                surfaceOpacity: Double = 1,
                tintsSurface: Bool = true,
                largeFigure: Bool = false,
                placeholder: Bool = false,
                @ViewBuilder accessory: @escaping () -> Accessory) {
        self.tintsSurface = tintsSurface
        self.largeFigure = largeFigure
        self.placeholder = placeholder
        self.label = label
        self.systemImage = systemImage
        self.value = value
        self.unit = unit
        self.caption = caption
        self.tint = tint
        self.progress = progress
        self.reservesProgressSpace = reservesProgressSpace
        self.delta = delta
        self.deltaColor = deltaColor
        self.sparkline = sparkline
        self.sparkColor = sparkColor ?? tint
        self.sparklineHeight = sparklineHeight
        self.dense = dense
        self.surfaceOpacity = surfaceOpacity
        self.accessory = accessory
    }

    private func captionText(_ caption: String) -> some View {
        // The new design reads the line in secondary grey: tertiary sank into a photo behind the card.
        Text(caption)
            .font(StrandFont.footnote)
            .foregroundStyle(NoopVisualStyle.skin == .forge ? StrandPalette.textSecondary : StrandPalette.textTertiary)
            // Two lines in the new design, so a German line such as "Aus deiner Herzfrequenz" wraps in a small
            // tile instead of ending in "Aus deiner Herzf…" (unslop round 2026-12-18).
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : (NoopVisualStyle.skin == .forge ? 2 : 1))
            .minimumScaleFactor(0.7)
    }

    /// The move against the usual. The new design writes it as quiet grey text (owner, 2026-12-18): a coloured
    /// chip on every tile made six spots of colour on one page.
    @ViewBuilder private func deltaView(_ text: String) -> some View {
        if NoopVisualStyle.skin == .forge {
            Text(verbatim: text).font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1)
        } else {
            TrendChip(text: text, color: deltaColor)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: dense ? 5 : 6) {
            HStack(alignment: .center, spacing: dense ? 6 : 8) {
                // The symbol alone in the measure's colour (calm-chrome round, 2026-12-14): the tinted disc
                // behind it made every tile head a coloured badge.
                Image(systemName: systemImage)
                    .font(.system(size: dense ? 13 : 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: dense ? 18 : 20)
                    .accessibilityHidden(true)

                // The new design names a tile in plain 13 pt: 9 to 10 pt tracked labels sat below the
                // readable minimum on a phone.
                label
                    .font(NoopVisualStyle.skin == .forge
                          ? (dense ? Font.caption.weight(.semibold) : Font.footnote.weight(.semibold))
                          : dynamicTypeSize.isAccessibilitySize
                          ? StrandFont.overline
                          : StrandFont.overlineScaled(dense ? 9 : 10))
                    .tracking(NoopVisualStyle.skin == .forge ? 0 : StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                Spacer(minLength: 0)
                accessory()
            }

            // Without a line under it the figure sits at the foot of the tile, so the tile reads as a square
            // with its number in it, not as a tall one with an empty lower half.
            if largeFigure { Spacer(minLength: 0) }
            if placeholder {
                // The figure's slot at the figure's height, then the line's, so the tile keeps its shape and its
                // neighbours' height while it reads.
                let figure = largeFigure ? (dense ? largeDenseValueSize : largeValueSize) : (dense ? denseValueSize : regularValueSize)
                LoadingBar(width: figure * 2.2, height: figure * 0.78)
                    .padding(.vertical, figure * 0.11)
                if !largeFigure { LoadingBar(width: dense ? 56 : 72, height: dense ? 9 : 10).padding(.vertical, 2) }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        // The new design writes figures at medium weight: large, not loud.
                        .font(StrandFont.number(largeFigure ? (dense ? largeDenseValueSize : largeValueSize) : (dense ? denseValueSize : regularValueSize),
                                                weight: NoopVisualStyle.skin == .forge ? .regular : .semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.58)
                    if !unit.isEmpty {
                        Text(unit)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let delta, !dense { deltaView(delta) }
                }

                // Three columns leave no room beside the number, where the chip was cut to "↘ -…". There it
                // leads the caption line instead and keeps its full width; the caption gives way.
                if dense, let delta {
                    HStack(spacing: 5) {
                        deltaView(delta).fixedSize()
                        if let caption { captionText(caption) }
                        Spacer(minLength: 0)
                    }
                } else if let caption {
                    captionText(caption)
                }
            }

            if progress != nil || reservesProgressSpace {
                if let progress {
                    GeometryReader { proxy in
                        let fraction = max(0, min(1, progress))
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous).fill(StrandPalette.surfaceInset)
                            Capsule(style: .continuous)
                                .fill(tint.gradient)
                                .frame(width: proxy.size.width * fraction)
                        }
                    }
                    .frame(height: dense ? 5 : 6)
                    .accessibilityHidden(true)
                } else {
                    Color.clear.frame(height: dense ? 5 : 6).accessibilityHidden(true)
                }
            }

            #if !os(watchOS)
            // The line sits at the foot of the tile: a tile taller than its words (its row follows the tallest)
            // keeps its air between the figure and the line instead of an empty strip below it.
            if sparklineHeight != nil, NoopVisualStyle.skin == .forge { Spacer(minLength: 0) }
            if let sparklineHeight {
                if !placeholder, let sparkline, sparkline.count > 1 {
                    Sparkline(
                        values: sparkline,
                        gradient: Gradient(colors: [sparkColor.opacity(0.42), sparkColor]),
                        lineWidth: NoopVisualStyle.skin == .forge ? 1.5 : 2
                    )
                    .frame(height: sparklineHeight)
                    .accessibilityHidden(true)
                } else {
                    Color.clear.frame(height: sparklineHeight).accessibilityHidden(true)
                }
            } else if let sparkline, sparkline.count > 1 {
                Sparkline(
                    values: sparkline,
                    gradient: Gradient(colors: [sparkColor.opacity(0.42), sparkColor])
                )
                .frame(height: dense ? 18 : 22)
                .accessibilityHidden(true)
            }
            #endif
        }
        .padding(.horizontal, dense ? 12 : 14)
        .padding(.vertical, dense ? 10 : 12)
        // The surface fills the whole slot, so in a grid every tile of a row is as tall as the tallest
        // (a captioned SpO₂ tile no longer stands taller than its neighbour). It used to be drawn around
        // the content only, inside a taller frame.
        .frame(maxWidth: .infinity, minHeight: NoopMetrics.tileHeight, maxHeight: .infinity,
               alignment: .topLeading)
        .background(TodayCardSurface(tint: tintsSurface ? tint : nil, wash: tintsSurface ? tint : nil, cornerRadius: NoopMetrics.groupedRadius,
                                     surfaceOpacity: surfaceOpacity))
        .accessibilityElement(children: .combine)
        // The chip is drawn without a caption and hidden from VoiceOver, so its text is spoken here. A placeholder
        // tile draws no caption: the caller's caption ("loading") is what VoiceOver says for it instead.
        .accessibilityValue(placeholder ? Text(verbatim: caption ?? "")
                            : delta.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
    }
}

public extension TodayMetricTile where Accessory == EmptyView {
    init(label: Text,
         systemImage: String,
         value: String,
         unit: String = "",
         caption: String? = nil,
         tint: Color,
         progress: Double? = nil,
         reservesProgressSpace: Bool = false,
         delta: String? = nil,
         deltaColor: Color = StrandPalette.textTertiary,
         sparkline: [Double]? = nil,
         sparkColor: Color? = nil,
         sparklineHeight: CGFloat? = nil,
         dense: Bool = false,
         surfaceOpacity: Double = 1,
         tintsSurface: Bool = true,
         largeFigure: Bool = false,
         placeholder: Bool = false) {
        self.init(
            label: label,
            systemImage: systemImage,
            value: value,
            unit: unit,
            caption: caption,
            tint: tint,
            progress: progress,
            reservesProgressSpace: reservesProgressSpace,
            delta: delta,
            deltaColor: deltaColor,
            sparkline: sparkline,
            sparkColor: sparkColor,
            sparklineHeight: sparklineHeight,
            dense: dense,
            surfaceOpacity: surfaceOpacity,
            tintsSurface: tintsSurface,
            largeFigure: largeFigure,
            placeholder: placeholder,
            accessory: { EmptyView() }
        )
    }
}

// MARK: - Today dashboard row

/// The shared visual label for a dashboard link. Navigation and secondary buttons remain outside this
/// component, keeping the existing independent hit targets and behavior intact.
public struct TodayDashboardRow: View {
    private let systemImage: String
    private let title: String
    private let subtitle: String
    private let value: String
    private let tint: Color
    private let progress: Double?
    private let isPlaceholder: Bool

    public init(systemImage: String,
                title: String,
                subtitle: String,
                value: String,
                tint: Color,
                progress: Double? = nil,
                isPlaceholder: Bool = false) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.tint = tint
        self.progress = progress
        self.isPlaceholder = isPlaceholder
    }

    public var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.13))
                if let progress {
                    Circle()
                        .trim(from: 0, to: max(0, min(1, progress)))
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 38, height: 38)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
            if !value.isEmpty {
                Text(value)
                    .font(StrandFont.rounded(18, weight: .semibold))
                    .foregroundStyle(isPlaceholder ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
