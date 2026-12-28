import SwiftUI
import AVFoundation
import StrandCore
import StrandDesign
#if canImport(UIKit)
import UIKit
#endif

// The pieces of the reworked coach chat (COACH_CHAT_PLAN.md, part A): the portrait at the top, the
// reply's icon row, the status line while the coach works, voice and photo bubbles, the recording strip
// and the start cards. `CoachView` composes them.

// MARK: - Portrait

/// The coach's portrait at the top of a chat: large, on a plain ground (the blurred glow behind it went in
/// the calm-chrome round, 2026-12-14), the name and what the coach is doing. It scrolls away with the chat; the header then shows
/// the small portrait.
struct CoachChatHero<Status: View>: View {
    let name: String
    let isPrivate: Bool
    var size: CGFloat = 96
    @ViewBuilder let status: () -> Status
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            CoachAvatarView(size: size)
                .padding(.vertical, 8)
            VStack(spacing: 3) {
                Text(name)
                    .font(StrandFont.title2.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                HStack(spacing: 5) {
                    if isPrivate {
                        Image(systemName: "eye.slash.fill").accessibilityHidden(true)
                    }
                    status()
                        .contentTransition(.opacity)
                }
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Reply actions

/// The icon row under a finished reply: copy, read aloud, thumbs, share, and on the last reply the ways
/// to try again. Small and quiet, so a long chat does not fill up with buttons.
struct CoachReplyActions: View {
    let message: ChatMessage
    let text: String
    let isLast: Bool
    let sending: Bool
    let hasDeepModel: Bool
    let onRate: (Int?) -> Void
    let onRegenerate: () -> Void
    let onDeeper: () -> Void
    let onVersion: (Int) -> Void
    let onQuote: () -> Void
    @ObservedObject private var speaker = CoachSpeaker.shared
    @State private var copied = false

    var body: some View {
        HStack(spacing: 2) {
            if let shown = message.shownVersionIndex {
                versionStepper(shown)
            }
            icon(copied ? "checkmark" : "doc.on.doc", Text("Copy")) {
                CoachClipboard.copy(text)
                copied = true
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
            }
            icon(speaker.speakingID == message.id ? "stop.circle" : "speaker.wave.2",
                 speaker.speakingID == message.id ? Text("Stop reading") : Text("Read aloud")) {
                speaker.toggle(message.id, text: text)
            }
            if NoopVisualStyle.skin == .forge {
                moreMenu
            } else {
                icon(message.rating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup", Text("Helpful"),
                     tint: message.rating == 1 ? StrandPalette.accent : nil) {
                    onRate(message.rating == 1 ? nil : 1)
                }
                icon(message.rating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown", Text("Not helpful"),
                     tint: message.rating == -1 ? StrandPalette.accent : nil) {
                    onRate(message.rating == -1 ? nil : -1)
                }
                icon("text.quote", Text("Ask about a passage")) { onQuote() }
                ShareLink(item: text) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 30, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Share"))
                if isLast {
                    icon("arrow.clockwise", Text("Regenerate")) { onRegenerate() }
                        .disabled(sending)
                    if hasDeepModel {
                        icon("text.magnifyingglass", Text("Look at this more closely")) { onDeeper() }
                            .disabled(sending)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, -7)
        .font(StrandFont.footnote)
        .foregroundStyle(StrandPalette.textTertiary)
        .buttonStyle(.plain)
    }

    /// The iPhone keeps copy and read aloud in view; the rest are named entries behind "...".
    private var moreMenu: some View {
        Menu {
            Button { onRate(message.rating == 1 ? nil : 1) } label: {
                Label("Helpful", systemImage: message.rating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            Button { onRate(message.rating == -1 ? nil : -1) } label: {
                Label("Not helpful", systemImage: message.rating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            Button { onQuote() } label: { Label("Ask about a passage", systemImage: "text.quote") }
            ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
            if isLast {
                Button { onRegenerate() } label: { Label("Regenerate", systemImage: "arrow.clockwise") }
                    .disabled(sending)
                if hasDeepModel {
                    Button { onDeeper() } label: {
                        Label("Look at this more closely", systemImage: "text.magnifyingglass")
                    }
                    .disabled(sending)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More"))
    }

    private func versionStepper(_ shown: Int) -> some View {
        HStack(spacing: 0) {
            Button { onVersion(shown - 1) } label: {
                Image(systemName: "chevron.left").frame(width: 28, height: 44).contentShape(Rectangle())
            }
            .disabled(shown == 0 || sending)
            .accessibilityLabel(Text("Earlier version"))
            Text("\(shown + 1) of \(message.versions.count)")
                .font(StrandFont.captionNumber)
                .monospacedDigit()
            Button { onVersion(shown + 1) } label: {
                Image(systemName: "chevron.right").frame(width: 28, height: 44).contentShape(Rectangle())
            }
            .disabled(shown >= message.versions.count - 1 || sending)
            .accessibilityLabel(Text("Later version"))
        }
        .padding(.trailing, 4)
    }

    private func icon(_ symbol: String, _ label: Text, tint: Color? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(tint ?? StrandPalette.textTertiary)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

// MARK: - Status while the coach works

/// What the coach is doing, in words, beside its portrait. Driven by the engine's single `CoachPhase`,
/// ticking elapsed time inside the line so the rest of the transcript does not redraw every second.
struct CoachThinkingLine: View {
    let name: String
    let tool: CoachTool?
    let transcribing: Bool
    var phase: CoachPhase = .thinking
    var asked: Bool = true
    var since: Date = Date()
    var avatarSize: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var shimmerPhase: CGFloat = -1

    /// Read on every change, not only on appear: Low Power Mode can switch on while the coach is still working.
    private var still: Bool { motion.poseStill(reduceMotion) }

    private var effectivePhase: CoachPhase {
        if transcribing { return .listening }
        if let tool { return .using(toolKey: tool.rawValue) }
        return phase == .idle ? .thinking : phase
    }

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(since))
            let text = label(elapsed: elapsed)
            HStack(alignment: .center, spacing: 10) {
                CoachAvatarView(size: avatarSize)
                text
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .overlay { if !still { shimmer.mask(text.font(StrandFont.subhead)) } }
                    .contentTransition(.opacity)
                    .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: effectivePhase)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
        .onAppear { setShimmer(running: !still) }
        .onChange(of: still) { nowStill in setShimmer(running: !nowStill) }
        .onChange(of: effectivePhase) { newPhase in
            #if os(iOS)
            let announced = Self.localizedLabel(phase: newPhase, tool: tool, asked: asked, elapsed: 0)
            if !announced.isEmpty {
                UIAccessibility.post(notification: .announcement, argument: announced)
            }
            #endif
        }
    }

    /// Starts the sweep, or parks it at its start with no animation so a later start begins cleanly.
    private func setShimmer(running: Bool) {
        if running {
            shimmerPhase = -1
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { shimmerPhase = 1 }
        } else {
            withTransaction(Transaction(animation: nil)) { shimmerPhase = -1 }
        }
    }

    private func label(elapsed: TimeInterval) -> Text {
        let key = CoachTurn.label(phase: effectivePhase, asked: asked, elapsed: elapsed)
        if case .using = effectivePhase, elapsed < CoachTurn.slowThreshold {
            let toolTitle = tool.map { String(localized: String.LocalizationValue($0.evidenceTitle)) } ?? ""
            return Text(String(format: String(localized: String.LocalizationValue(key)), toolTitle))
        }
        return Text(LocalizedStringKey(key))
    }

    static func localizedLabel(phase: CoachPhase, tool: CoachTool? = nil, asked: Bool = true, elapsed: TimeInterval = 0) -> String {
        let key = CoachTurn.label(phase: phase, asked: asked, elapsed: elapsed)
        guard !key.isEmpty else { return "" }
        if case .using(let toolKey) = phase, elapsed < CoachTurn.slowThreshold {
            let resolvedTool = tool ?? CoachTool(rawValue: toolKey)
            let toolTitle = resolvedTool.map { String(localized: String.LocalizationValue($0.evidenceTitle)) } ?? toolKey
            return String(format: String(localized: String.LocalizationValue(key)), toolTitle)
        }
        return String(localized: String.LocalizationValue(key))
    }

    private var shimmer: some View {
        GeometryReader { geo in
            LinearGradient(colors: [.clear, StrandPalette.textPrimary.opacity(0.55), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geo.size.width * 0.5)
                .offset(x: shimmerPhase * geo.size.width)
        }
        .allowsHitTesting(false)
        .opacity(reduceMotion ? 0 : 1)
    }
}

// MARK: - Voice and photo in the transcript

/// Plays a voice message kept on the device.
@MainActor
final class CoachVoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = CoachVoicePlayer()
    @Published private(set) var playingFile: String?
    private var player: AVAudioPlayer?

    func toggle(_ file: String) {
        if playingFile == file { stop(); return }
        stop()
        guard let data = CoachChatAttachments.data(file), let next = try? AVAudioPlayer(data: data) else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        next.delegate = self
        player = next
        playingFile = file
        next.play()
    }

    func stop() {
        player?.stop()
        player = nil
        playingFile = nil
    }

    static func duration(_ file: String) -> TimeInterval? {
        guard let data = CoachChatAttachments.data(file), let p = try? AVAudioPlayer(data: data) else { return nil }
        return p.duration
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playingFile = nil; self.player = nil }
    }
}

/// A voice message: play, length, and under it what was understood, so a mishearing is visible.
struct CoachVoiceBubble: View {
    let message: ChatMessage
    let file: String
    @ObservedObject private var player = CoachVoicePlayer.shared
    @State private var duration: TimeInterval?

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 10) {
                Button { player.toggle(file) } label: {
                    Image(systemName: player.playingFile == file ? "pause.fill" : "play.fill")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.goldDeepText)
                        .frame(width: 34, height: 34)
                        .background(StrandPalette.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.playingFile == file ? Text("Pause voice message") : Text("Play voice message"))
                CoachWaveBars(seed: message.id.hashValue, active: player.playingFile == file)
                    .frame(width: 96, height: 22)
                    .accessibilityHidden(true)
                if let duration {
                    Text(Duration.seconds(duration.rounded()).formatted(.time(pattern: .minuteSecond)))
                        .font(StrandFont.captionNumber)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .monospacedDigit()
                }
            }
            Text(message.text)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
            Text(message.voiceOnDevice ? "Understood on this device" : "Understood by your provider")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .task(id: file) { duration = CoachVoicePlayer.duration(file) }
    }
}

/// A row of bars standing for a recording; fixed per message so it does not jump between renders.
struct CoachWaveBars: View {
    let seed: Int
    var active: Bool = false
    var level: Float? = nil

    var body: some View {
        GeometryReader { geo in
            let count = 18
            let width = geo.size.width / CGFloat(count) * 0.6
            HStack(alignment: .center, spacing: geo.size.width / CGFloat(count) * 0.4) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(active ? StrandPalette.accent : StrandPalette.textTertiary)
                        .frame(width: width, height: max(3, geo.size.height * height(i)))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func height(_ i: Int) -> CGFloat {
        if let level { return CGFloat(0.2 + 0.8 * Double(level) * (0.6 + 0.4 * sin(Double(i) * 1.3))) }
        var x = UInt64(bitPattern: Int64(seed &+ i &* 2_654_435_761))
        x ^= x >> 13; x &*= 0x5bd1e995; x ^= x >> 15
        return CGFloat(0.25 + Double(x % 75) / 100)
    }
}

/// A photo sent in the chat, as a rounded thumbnail. Decodes once per file name instead of on every body pass.
struct CoachPhotoThumb: View {
    let file: String
    var maxSide: CGFloat = 200
    @State private var loaded: Image?

    var body: some View {
        Group {
            if let loaded {
                loaded
                    .resizable()
                    .scaledToFill()
                    .frame(width: maxSide, height: maxSide * 0.75)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityLabel(Text("Photo"))
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(StrandPalette.surfaceOverlay)
                    .frame(width: maxSide, height: maxSide * 0.75)
                    .accessibilityHidden(true)
            }
        }
        .task(id: file) {
            let fileName = file
            loaded = await Task.detached(priority: .userInitiated) {
                Self.image(fileName)
            }.value
        }
    }

    static func image(_ file: String) -> Image? {
        guard let data = CoachChatAttachments.data(file) else { return nil }
        #if canImport(UIKit)
        return UIImage(data: data).map { Image(uiImage: $0) }
        #elseif canImport(AppKit)
        return NSImage(data: data).map { Image(nsImage: $0) }
        #else
        return nil
        #endif
    }
}

// MARK: - Start cards

/// The empty chat's suggestions as four cards with symbols, instead of a cloud of grey chips.
struct CoachStartCards: View {
    let prompts: [String]
    let disabled: Bool
    let onPick: (String) -> Void

    private static let symbols = ["moon.stars.fill", "bolt.heart.fill", "figure.run", "fork.knife",
                                  "waveform.path.ecg", "target"]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(Array(prompts.prefix(4).enumerated()), id: \.element) { index, prompt in
                Button { onPick(prompt) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: Self.symbol(for: prompt, index: index))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.accent)
                        Text(prompt)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                    .padding(14)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(disabled)
                .accessibilityLabel(Text("Suggested prompt: \(prompt)"))
            }
        }
    }

    /// A symbol that fits the prompt's subject where a word gives it away, else one in turn.
    static func symbol(for prompt: String, index: Int) -> String {
        let p = prompt.lowercased()
        if ["sleep", "schlaf", "night", "nacht", "sueño", "sommeil", "sonno"].contains(where: p.contains) { return "moon.stars.fill" }
        if ["train", "workout", "run", "lauf", "kraft", "strength", "entren"].contains(where: p.contains) { return "figure.run" }
        if ["food", "eat", "essen", "protein", "meal", "kalor", "calor"].contains(where: p.contains) { return "fork.knife" }
        if ["charge", "recover", "erhol", "hrv"].contains(where: p.contains) { return "bolt.heart.fill" }
        if ["stress"].contains(where: p.contains) { return "waveform.path.ecg" }
        if ["goal", "ziel"].contains(where: p.contains) { return "target" }
        return symbols[index % symbols.count]
    }
}

// MARK: - Composer pieces

#if os(iOS)
/// The strip that replaces the text field while a voice message is recorded: cancel, live level, time
/// and send.
struct CoachRecordingStrip: View {
    @ObservedObject var voice: CoachVoiceInput
    let onCancel: () -> Void
    let onSend: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Image(systemName: "trash")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.statusCritical)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Discard voice message"))
            Circle().fill(StrandPalette.statusCritical).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            CoachWaveBars(seed: 0, active: true, level: voice.level)
                .frame(height: 26)
                .animation(.easeOut(duration: 0.1), value: voice.level)
                .accessibilityHidden(true)
            if let start = voice.startedAt {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(Duration.seconds(context.date.timeIntervalSince(start).rounded(.down))
                        .formatted(.time(pattern: .minuteSecond)))
                        .font(StrandFont.captionNumber)
                        .monospacedDigit()
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.goldDeepText)
                    .frame(width: 40, height: 40)
                    .background(StrandPalette.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Send voice message"))
        }
        .padding(.leading, 4)
    }
}
#endif

/// A chip above the composer: the passage being asked about, a photo about to be sent, or a question
/// waiting its turn.
struct CoachComposerChip<Leading: View>: View {
    let text: String
    let onClear: () -> Void
    @ViewBuilder let leading: () -> Leading

    var body: some View {
        HStack(spacing: 8) {
            leading()
            Text(text)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button(action: onClear) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Pick the passage of a reply to ask about. Paragraphs, list items and table rows each stand alone.
struct CoachPassagePicker: View {
    let text: String
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Self.passages(text), id: \.self) { passage in
                Button {
                    onPick(passage)
                    dismiss()
                } label: {
                    Text(passage)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                }
            }
            .navigationTitle(Text("Ask about a passage"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    /// The reply cut into what a person would point at, without Markdown symbols.
    static func passages(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
            .map { CoachSpeaker.plain($0) }
            .filter { $0.count > 12 }
    }

    /// The question as sent: the passage quoted, then what was asked about it.
    static func quoted(_ passage: String, question: String) -> String {
        let quote = passage.split(separator: "\n").map { "> " + $0 }.joined(separator: "\n")
        return quote + "\n\n" + question
    }
}

#if os(iOS)
/// The system camera for a chat photo.
struct CoachCameraPicker: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}

extension UIImage {
    /// A JPEG no longer than `maxSide` on its long edge: enough for a provider to read a plate or a lab
    /// sheet, small enough to send quickly.
    func coachJPEG(maxSide: CGFloat = 1600, quality: CGFloat = 0.8) -> Data? {
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in draw(in: CGRect(origin: .zero, size: target)) }
        return resized.jpegData(compressionQuality: quality)
    }
}
#endif
