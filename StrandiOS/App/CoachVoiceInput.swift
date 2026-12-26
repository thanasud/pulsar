import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
import Speech
import AVFoundation
#endif

/// The Coach composer's microphone (iOS; inert on macOS so the shared chat keeps compiling).
///
/// Two ways to speak, one controller:
/// - **Dictation**: on-device speech recognition writes into the draft, which the wearer reads and sends.
///   Audio never leaves the phone: recognition is on-device only (`requiresOnDeviceRecognition`), and a
///   language the phone can only transcribe on a server gets no dictation at all.
/// - **Voice message** (owner decision 2026-12-08, `decisions.md`): the recording itself is kept as a
///   16 kHz mono WAV and handed to the engine, which sends it to a provider that transcribes audio when
///   the wearer allows that (Privacy switch, on by default). The phone's own transcript runs alongside
///   where it can, as the fallback.
///
/// A recognition request ends by itself after about a minute; a session that is still recording then
/// starts the next one and keeps what was heard so far, so a long dictation is not cut off.
@MainActor
final class CoachVoiceInput: ObservableObject {

    enum Mode { case dictation, voiceMessage }

    /// Whether on-device dictation exists for the coach's language on this phone.
    static var isSupported: Bool {
        #if canImport(UIKit)
        return SFSpeechRecognizer.authorizationStatus() != .restricted && localeSupportsOnDevice
        #else
        return false
        #endif
    }

    /// Whether this device can record a voice message at all.
    static var canRecord: Bool {
        #if canImport(UIKit)
        return true
        #else
        return false
        #endif
    }

    #if canImport(UIKit)
    var authorization: AuthorizationState {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .unavailable
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }
    #else
    var authorization: AuthorizationState { .unavailable }
    #endif

    @Published private(set) var isRecording: Bool = false
    @Published private(set) var mode: Mode = .dictation
    /// Everything heard so far in this session.
    @Published var partialTranscript: String = ""
    /// Input level, 0…1, for the recording strip.
    @Published private(set) var level: Float = 0
    /// When the running session started, for its timer.
    @Published private(set) var startedAt: Date?
    /// Why the microphone could not start; nil while everything works.
    @Published var statusMessage: String?

    init() { Self.onDeviceSupport = nil }

    /// The language dictation listens for: the coach's language, so a German coach on an English phone
    /// still understands German. The phone's own locale wins when it is the same language, keeping its
    /// region.
    static var recognitionLocale: Locale {
        let tag = CoachReplyLanguage.current.identifier
        let language = tag.split(separator: "-").first.map(String.init) ?? tag
        if Locale.current.language.languageCode?.identifier == language { return Locale.current }
        return Locale(identifier: tag)
    }

    /// The last answer of `localeSupportsOnDevice`. Asking builds a speech recognizer, and the composer asks on
    /// every letter. Dropped when a chat opens, since iOS can add a language in between.
    private static var onDeviceSupport: (locale: String, supported: Bool)?

    private static var localeSupportsOnDevice: Bool {
        #if canImport(UIKit)
        let locale = recognitionLocale
        if let known = onDeviceSupport, known.locale == locale.identifier { return known.supported }
        let supported = SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
        onDeviceSupport = (locale.identifier, supported)
        return supported
        #else
        return false
        #endif
    }

    /// True when dictation can run right now.
    var canUseVoice: Bool {
        Self.isSupported && authorization == .authorized
    }

    /// Ask for speech recognition and the microphone. `completion` runs on the main actor.
    func requestAuthorization(completion: @escaping (AuthorizationState) -> Void) {
        #if canImport(UIKit)
        SFSpeechRecognizer.requestAuthorization { speechStatus in
            Task { @MainActor in
                if speechStatus != .authorized {
                    completion(self.mapSpeech(speechStatus))
                    return
                }
                self.requestMicPermission { completion($0 ? .authorized : .denied) }
            }
        }
        #else
        completion(.unavailable)
        #endif
    }

    /// Ask for the microphone alone (a voice message to a provider needs no speech permission).
    func requestMicrophone(completion: @escaping (Bool) -> Void) {
        #if canImport(UIKit)
        requestMicPermission(completion: completion)
        #else
        completion(false)
        #endif
    }

    /// Dictation into the draft: `partial` receives everything heard so far, live.
    func startTranscribing(partial: @escaping (String) -> Void) {
        #if canImport(UIKit)
        guard canUseVoice else {
            statusMessage = Self.localeSupportsOnDevice
                ? String(localized: "Voice input unavailable. Check microphone permission in Settings.")
                : String(localized: "On-device speech not available for \(Self.recognitionLocale.identifier).")
            return
        }
        start(mode: .dictation, partial: partial)
        #else
        partial("")
        #endif
    }

    /// Record a voice message. The device transcript runs alongside when dictation is allowed.
    func startVoiceMessage() {
        #if canImport(UIKit)
        start(mode: .voiceMessage, partial: { _ in })
        #endif
    }

    /// Stop dictation and return what was heard.
    func stopTranscribing(completion: @escaping (String) -> Void) {
        #if canImport(UIKit)
        guard isRecording else { completion(partialTranscript); return }
        finishSession { text, _ in completion(text) }
        #else
        completion("")
        #endif
    }

    /// Stop a voice message and return the device transcript and the recording (nil when it failed).
    func stopVoiceMessage(completion: @escaping (String, Data?) -> Void) {
        #if canImport(UIKit)
        guard isRecording else { completion(partialTranscript, nil); return }
        finishSession(completion: completion)
        #else
        completion("", nil)
        #endif
    }

    /// Throw the running session away: nothing is kept, nothing is sent.
    func cancel() {
        #if canImport(UIKit)
        guard isRecording else { return }
        finishSession { _, _ in }
        partialTranscript = ""
        #endif
    }

    // MARK: - iOS

    #if canImport(UIKit)
    private var audioEngine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    /// Text from requests that already ended in this session.
    private var committed = ""
    private var partialHandler: ((String) -> Void)?
    private var recordingFile: AVAudioFile?
    private var recordingURL: URL?
    private var tapSink: TapSink?
    /// Identifies the running session; a late recognizer callback from a stopped one is ignored.
    private var sessionID = UUID()

    private func mapSpeech(_ status: SFSpeechRecognizerAuthorizationStatus) -> AuthorizationState {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .unavailable
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }

    private func requestMicPermission(completion: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor in completion(granted) }
        }
    }

    private func start(mode: Mode, partial: @escaping (String) -> Void) {
        if isRecording { finishSession { _, _ in } }
        self.mode = mode
        committed = ""
        partialTranscript = ""
        statusMessage = nil
        partialHandler = partial
        let token = UUID()
        sessionID = token

        let engine = AVAudioEngine()
        audioEngine = engine
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            if mode == .voiceMessage {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("coach-voice-\(token.uuidString).caf")
                recordingURL = url
                recordingFile = try AVAudioFile(forWriting: url, settings: format.settings)
            }
            if canUseVoice { startRecognition(token: token) }
            let sink = TapSink()
            sink.file = recordingFile
            sink.request = recognitionRequest
            tapSink = sink
            // The buffers go to the recognizer and the file on the audio thread, in order; only the
            // level hops to the main actor.
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                sink.write(buffer)
                let level = Self.rms(buffer)
                Task { @MainActor in
                    guard let self, self.sessionID == token else { return }
                    self.level = level
                }
            }
            engine.prepare()
            try engine.start()
            startedAt = Date()
            isRecording = true
        } catch {
            statusMessage = String(localized: "Couldn't start the microphone: \(error.localizedDescription)")
            finishSession { _, _ in }
        }
    }

    /// One recognition request. When it ends by itself while the session is still recording, the
    /// next one starts and what was heard is kept.
    private func startRecognition(token: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: Self.recognitionLocale) else { return }
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        // On-device only; a language without it never gets here (`canUseVoice`).
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        if #available(iOS 16.0, *) { request.addsPunctuation = true }
        recognitionRequest = request
        tapSink?.setRequest(request)
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.sessionID == token else { return }
                if let result {
                    let heard = result.bestTranscription.formattedString
                    self.partialTranscript = Self.joined(self.committed, heard)
                    self.partialHandler?(self.partialTranscript)
                    if result.isFinal, self.isRecording {
                        self.committed = self.partialTranscript
                        self.startRecognition(token: token)
                    }
                } else if error != nil, self.isRecording {
                    // A request that ended in silence; listen on.
                    self.committed = self.partialTranscript
                    self.startRecognition(token: token)
                }
            }
        }
    }

    private func finishSession(completion: @escaping (String, Data?) -> Void) {
        sessionID = UUID()
        tapSink?.close()
        tapSink = nil
        if let audioEngine {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            self.audioEngine = nil
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        recordingFile = nil
        var wav: Data?
        if let url = recordingURL {
            wav = Self.speechWAV(from: url)
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
        let final = partialTranscript
        isRecording = false
        startedAt = nil
        level = 0
        partialHandler = nil
        completion(final, wav)
    }

    /// Where the audio thread puts each buffer. The recognition request changes when one ends, so it is
    /// swapped under a lock rather than captured once.
    private final class TapSink: @unchecked Sendable {
        private let lock = NSLock()
        var file: AVAudioFile?
        var request: SFSpeechAudioBufferRecognitionRequest?

        func setRequest(_ next: SFSpeechAudioBufferRecognitionRequest) {
            lock.lock(); request = next; lock.unlock()
        }

        func write(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            request?.append(buffer)
            try? file?.write(from: buffer)
        }

        func close() {
            lock.lock(); request = nil; file = nil; lock.unlock()
        }
    }

    nonisolated static func joined(_ a: String, _ b: String) -> String {
        let left = a.trimmingCharacters(in: .whitespaces)
        let right = b.trimmingCharacters(in: .whitespaces)
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return left + " " + right
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += channel[i] * channel[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        return min(1, rms * 8)
    }

    /// The recording as a 16 kHz mono 16-bit WAV, the format every transcription service takes and the
    /// smallest that keeps speech clear (about 32 kB a second).
    nonisolated static func speechWAV(from url: URL) -> Data? {
        guard let source = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                                         interleaved: true),
              let converter = AVAudioConverter(from: source.processingFormat, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: source.processingFormat,
                                           frameCapacity: AVAudioFrameCount(source.length)),
              (try? source.read(into: input)) != nil else { return nil }
        let ratio = 16_000 / source.processingFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return nil }
        let pcm = Data(bytes: samples, count: Int(output.frameLength) * 2)
        return wavHeader(dataBytes: pcm.count, sampleRate: 16_000) + pcm
    }

    nonisolated static func wavHeader(dataBytes: Int, sampleRate: Int) -> Data {
        var header = Data()
        func append32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        func append16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        header.append(contentsOf: Array("RIFF".utf8)); append32(UInt32(36 + dataBytes))
        header.append(contentsOf: Array("WAVE".utf8))
        header.append(contentsOf: Array("fmt ".utf8)); append32(16); append16(1); append16(1)
        append32(UInt32(sampleRate)); append32(UInt32(sampleRate * 2)); append16(2); append16(16)
        header.append(contentsOf: Array("data".utf8)); append32(UInt32(dataBytes))
        return header
    }
    #endif

    enum AuthorizationState {
        case notDetermined
        case authorized
        case denied
        case unavailable
    }
}
