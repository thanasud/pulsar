import SwiftUI
import StrandDesign
import StrandCore

/// Observes the one live heart rate (`LiveHeartRateHub`) for a single leaf, and keeps the hub's clock and its
/// Apple Health read going only while that leaf is on screen. A leaf, so a new reading redraws it and not its page.
struct LiveHeartRateObserver<Content: View>: View {
    @ObservedObject var hub: LiveHeartRateHub
    private let content: (LiveHeartRateHub) -> Content

    init(hub: LiveHeartRateHub, @ViewBuilder content: @escaping (LiveHeartRateHub) -> Content) {
        self.hub = hub
        self.content = content
    }

    var body: some View {
        content(hub)
            .onAppear { hub.attachViewer() }
            .onDisappear { hub.detachViewer() }
    }
}

/// The words every surface uses for a reading's source and age, and for the watch request's state, so two
/// surfaces never describe the same reading differently.
enum LiveHeartRateCopy {
    /// "just now", "1 min ago", "4 min ago": an Apple Health reading's age, read at the hub's own clock.
    static func age(_ reading: LiveHeartRateReading, at now: Date) -> String {
        let minutes = reading.ageMinutes(at: now)
        return minutes == 0 ? String(localized: "just now") : String(localized: "\(minutes) min ago")
    }

    /// Where the figure comes from, in a few words.
    static func source(_ reading: LiveHeartRateReading, at now: Date) -> String {
        switch reading.source {
        case .strap: return String(localized: "Strap · live")
        case .watch: return String(localized: "Apple Watch · live")
        case .healthRecent: return String(localized: "Apple Health · \(age(reading, at: now))")
        }
    }

    /// One sentence on the phone's request for the watch's session, or nil when nothing is asked. Each says only
    /// what the phone saw: whether the watch app is there, whether starting it failed, whether samples arrive.
    static func watchStatus(_ status: LiveHeartRateWatchStatus) -> String? {
        switch status {
        case .idle: return nil
        case .asking: return String(localized: "Asking your Apple Watch for your heart rate.")
        case .streaming: return String(localized: "Live from your Apple Watch. It stops when you leave this page.")
        case .notInstalled:
            return String(localized: "NOOP is not on your Apple Watch, so this shows the latest reading from Apple Health.")
        case .couldNotStart:
            return String(localized: "Your Apple Watch did not open NOOP. Open NOOP on the watch, then come back here.")
        case .noAnswer:
            return String(localized: "No heart rate from your Apple Watch yet. Keep it on your wrist and near your iPhone.")
        }
    }
}

/// Live for a wearer whose active device is the Apple Watch: the figure, where it comes from, and the state of
/// the phone's request for a watch session. Never a spinner and never "choose a wearable": while the watch has
/// not answered, the latest Apple Health reading stands in with its age.
struct LiveWatchHeartCard: View {
    @ObservedObject var hub: LiveHeartRateHub

    private var reading: LiveHeartRateReading? { hub.reading }
    private var tint: Color {
        guard let reading else { return StrandPalette.textTertiary }
        return reading.source.isLive ? StrandPalette.metricRose : StrandPalette.textSecondary
    }

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(verbatim: reading.map { "\($0.bpm)" } ?? "—")
                        .font(StrandFont.rounded(72, weight: .light))
                        .foregroundStyle(tint)
                        .contentTransition(.numericText())
                    Text(verbatim: "bpm")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textTertiary)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(reading.map { Text("Heart rate \($0.bpm) beats per minute") }
                                    ?? Text("Heart rate not available"))
                Label(sourceLine, systemImage: reading?.source == .healthRecent ? "heart.text.square" : "applewatch")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .lineLimit(2)
                if let line = LiveHeartRateCopy.watchStatus(hub.watchStatus) {
                    Text(line)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sourceLine: String {
        guard let reading else { return String(localized: "No heart rate in the last hour") }
        return LiveHeartRateCopy.source(reading, at: hub.resolvedAt)
    }
}
