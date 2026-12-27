import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Menu symbol colours by topic (owner decisions 2026-12-18)
//
// Every menu row (Settings pages and hubs, the You page, the "More about" lists, the log sheet, About,
// Notifications, Help, the journal's lists) shows its symbol on an Apple Settings tile in the colour of its
// topic (`MenuSymbolTile`): the same colour for the same topic everywhere, on iOS and Android. No colour
// appears twice on one page; where two rows of one page share a topic, the less central one names a free
// hue explicitly. Destructive rows stay red, score rows keep their score colours. Android mirrors the table
// in `ForgeMenuHues.kt`.

/// What a menu row is about, which decides the colour of its symbol.
public enum MenuTopic: String, CaseIterable, Sendable {
    /// Heart rate, vitals, live, ECG, heart rhythm, blood oxygen.
    case heart
    /// Sleep, alarms, wind-down, time zone and jet lag, quiet hours.
    case sleep
    /// Workouts, strength, cardio, training load, interval plans.
    case training
    /// Nutrition, meals, energy intake, power saving and battery.
    case food
    /// Hydration, Apple Health, data sources, sync and integrations.
    case water
    /// The coach, insights, what Forge learned, intelligence, the lab.
    case coach
    /// Cycle, body, weight, measurements, body photos.
    case body
    /// Strap, watch, ring, devices, connection, general settings, appearance.
    case device
    /// Stress, breathing, mood, mind.
    case mind
    /// Journal, notes, help, about, documentation.
    case journal
    /// Goals, achievements, records, momentum.
    case goals
    /// Only when nothing else fits and the page already uses the free hues.
    case neutral

    /// The hue of the topic.
    public var role: AppleInspiredColorRole {
        switch self {
        case .heart: return .red
        case .sleep: return .indigo
        case .training: return .orange
        case .food: return .green
        case .water: return .teal
        case .coach: return .purple
        case .body: return .pink
        case .device: return .blue
        case .mind: return .mint
        case .journal: return .brown
        case .goals: return .yellow
        case .neutral: return .gray
        }
    }

    /// The colour of the topic, whatever the "App icon colours" switch says.
    public var color: Color { role.menuColor }
}

/// Menu symbol colours honouring the "App icon colours" switch.
public enum MenuHues {
    /// A menu symbol's colour: the hue while the switch is on, the secondary text colour while it is off.
    public static func color(_ role: AppleInspiredColorRole, enabled: Bool) -> Color {
        enabled ? role.menuColor : StrandPalette.textSecondary
    }
}

/// The Apple Settings tile every menu row's symbol sits on (owner, 2026-12-18, revision 2): a rounded square in
/// the row's hue with the symbol white and filled, or ink on a hue too bright for white. One view for every menu
/// on iOS and macOS, so the tiles cannot drift apart: 29 pt in list rows as in Apple's Settings, larger in grids
/// and on feature cards, always the same shape. While the "App icon colours" switch is off a menu symbol shows
/// plain in the secondary text colour without a tile; a tile that is content rather than a menu symbol passes
/// `followsColourSwitch: false` and keeps its colour.
public struct MenuSymbolTile: View {
    /// The tile's side in list rows, Apple's Settings size.
    public static let rowSize: CGFloat = 29
    /// The corner radius as a share of the side (Apple's Settings tiles).
    public static let cornerShare: CGFloat = 0.225
    /// The symbol's point size as a share of the side.
    public static let glyphShare: CGFloat = 0.6

    let symbol: String
    let tint: Color
    let size: CGFloat
    let followsColourSwitch: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var enabled = AppleInspiredColorsPrefs.defaultEnabled

    /// A menu symbol in an explicit hue.
    public init(symbol: String, role: AppleInspiredColorRole, size: CGFloat = MenuSymbolTile.rowSize) {
        self.init(symbol: symbol, tint: role.menuColor, size: size)
    }

    /// A menu symbol in its topic's hue.
    public init(symbol: String, topic: MenuTopic, size: CGFloat = MenuSymbolTile.rowSize) {
        self.init(symbol: symbol, tint: topic.color, size: size)
    }

    /// A symbol on a tile of any colour: a colour that means something (a destructive red, a status grey).
    public init(symbol: String, tint: Color, size: CGFloat = MenuSymbolTile.rowSize, followsColourSwitch: Bool = true) {
        self.symbol = symbol
        self.tint = tint
        self.size = size
        self.followsColourSwitch = followsColourSwitch
    }

    public var body: some View {
        Group {
            if followsColourSwitch && !enabled {
                Image(systemName: symbol)
                    .font(.system(size: size * Self.glyphShare, weight: .semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: symbol)
                    .symbolVariant(.fill)
                    .font(.system(size: size * Self.glyphShare, weight: .semibold))
                    .foregroundStyle(Self.glyph(on: tint, dark: scheme == .dark))
                    .frame(width: size, height: size)
                    .background(tile)
            }
        }
        .accessibilityHidden(true)
    }

    /// The tile: its hue with Apple's soft light from above, a tone shift inside the one hue (never a second hue),
    /// and a hairline edge in the same hue so it holds on a white or black list.
    private var tile: some View {
        let shape = RoundedRectangle(cornerRadius: size * Self.cornerShare, style: .continuous)
        return shape.fill(tint)
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0)],
                                               startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
    }

    /// White on a colour dark enough for it, ink otherwise (relative luminance above 0.45 needs ink: mint,
    /// yellow, cyan and the like), decided from the colour itself in the given appearance.
    public static func glyph(on tint: Color, dark: Bool) -> Color {
        guard let rgb = resolvedRGB(tint, dark: dark) else { return .white }
        return LegibleText.luminance(r: rgb.r, g: rgb.g, b: rgb.b) > 0.45 ? StrandPalette.inkOnBright : .white
    }

    private static func resolvedRGB(_ color: Color, dark: Bool) -> (r: Double, g: Double, b: Double)? {
        #if canImport(UIKit) && !os(watchOS)
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return (Double(r), Double(g), Double(b))
        #elseif canImport(AppKit)
        var rgb: (r: Double, g: Double, b: Double)?
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        appearance.performAsCurrentDrawingAppearance {
            if let c = NSColor(color).usingColorSpace(.sRGB) {
                rgb = (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
            }
        }
        return rgb
        #else
        return nil
        #endif
    }
}
