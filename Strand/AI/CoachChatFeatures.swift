import Foundation
import StrandCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The chat's own functions (COACH_CHAT_PLAN.md, part B): topics, per-chat reply length, private chats,
// branching from an older question, earlier versions of a reply, ratings, the question queue, photos and
// voice messages. Engine code, so the iOS chat and the Android shell (through `NoopCoreJNI`) share it.

// MARK: - Topic

/// What a chat is about. A chat with a topic keeps its answers there unless the wearer moves it.
enum CoachChatTopic: String, Codable, CaseIterable, Identifiable, Sendable {
    case sleep, training, food, recovery, stress

    var id: String { rawValue }

    /// Catalogue key of the name shown on the chip.
    var label: String {
        switch self {
        case .sleep: return "Sleep"
        case .training: return "Training"
        case .food: return "Food"
        case .recovery: return "Recovery"
        case .stress: return "Stress"
        }
    }

    var symbol: String {
        switch self {
        case .sleep: return "moon.fill"
        case .training: return "figure.strengthtraining.traditional"
        case .food: return "fork.knife"
        case .recovery: return "bolt.heart.fill"
        case .stress: return "waveform.path.ecg"
        }
    }

    /// The instruction the model gets for a chat with this topic. Not shown to the wearer.
    var promptClause: String {
        let area: String
        switch self {
        case .sleep: area = "sleep: nights, sleep need, timing and what affects them"
        case .training: area = "training: workouts, load, strength and cardio"
        case .food: area = "food: meals, energy balance and protein"
        case .recovery: area = "recovery: Charge, heart rate variability, resting heart rate and rest days"
        case .stress: area = "stress: daily stress, calm periods and what raises or lowers it"
        }
        return "The wearer opened this chat about \(area). Keep answers within that area and use its data "
            + "first. If they clearly ask about something else, answer that too."
    }
}

// MARK: - Preferences

/// The coach chat's own settings. Plain `UserDefaults` keys, read fresh, so a change applies at once on
/// both platforms (Android reaches them through `coach.settings.set`).
enum CoachChatPrefs {
    static let keepDaysKey = "coach.chat.keepDays"
    static let sendAudioKey = "coach.chat.sendAudio"
    static let autoReadAloudKey = "coach.chat.autoReadAloud"
    static let voiceIdentifierKey = "coach.chat.voiceIdentifier"
    static let dailyLimitKey = "coach.chat.dailyQuestionLimit"
    static let replyLanguageKey = "coach.chat.replyLanguage"
    static let showSuggestionsKey = "coach.chat.showSuggestions"

    /// Days a chat is kept after its last change; 0 keeps every chat (the default).
    static var keepDays: Int { UserDefaults.standard.integer(forKey: keepDaysKey) }

    /// The choices offered for `keepDays`.
    static let keepDaysChoices = [0, 30, 90, 365]

    /// Whether a voice message may go to the provider as audio. On unless the wearer turns it off
    /// (owner, 2026-12-08); off hides the voice-message button.
    static var sendAudio: Bool {
        UserDefaults.standard.object(forKey: sendAudioKey) as? Bool ?? true
    }

    /// Read every finished reply aloud. Off by default.
    static var autoReadAloud: Bool { UserDefaults.standard.bool(forKey: autoReadAloudKey) }

    /// The device voice chosen for reading aloud; nil follows the reply language's default voice.
    static var voiceIdentifier: String? {
        let value = UserDefaults.standard.string(forKey: voiceIdentifierKey)
        return value?.isEmpty == false ? value : nil
    }

    /// Questions allowed per day; 0 means no limit (the default).
    static var dailyQuestionLimit: Int { max(0, UserDefaults.standard.integer(forKey: dailyLimitKey)) }

    static let dailyLimitChoices = [0, 10, 25, 50, 100]

    /// The sentence shown when today's limit is reached, or nil while questions are still allowed.
    /// Pure over its inputs apart from the stored limit, which `limit` can replace in tests.
    static func dailyLimitMessage(asked: Int, limit: Int? = nil) -> String? {
        let cap = limit ?? dailyQuestionLimit
        guard cap > 0, asked >= cap else { return nil }
        return String(localized: "You reached today's limit of \(cap) questions. You can change it in Coach settings under Provider and model.")
    }

    /// The coach's own language, a tag from `replyLanguageChoices`; nil follows the app's language.
    static var replyLanguageOverride: String? {
        let value = UserDefaults.standard.string(forKey: replyLanguageKey)
        return value?.isEmpty == false ? value : nil
    }

    /// The languages the coach can be given, as tags `CoachReplyLanguage.resolve` understands.
    static let replyLanguageChoices = ["en", "th"]

    /// Suggestion chips under a reply and in an empty chat. On by default.
    static var showSuggestions: Bool {
        UserDefaults.standard.object(forKey: showSuggestionsKey) as? Bool ?? true
    }
}

// MARK: - Attachments on the device

/// Photos and voice recordings sent in the chat, kept in Application Support beside the transcript.
/// Only their file names travel in `ChatMessage`; nothing here is backed up off the device.
enum CoachChatAttachments {
    static var directory: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("com.noopapp.noop/coach-attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    /// Store `data` under a fresh name with `ext`; nil when the write failed.
    static func save(_ data: Data, ext: String) -> String? {
        let name = UUID().uuidString + "." + ext
        do {
            try data.write(to: url(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func data(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }

    static func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    /// Remove every file no stored message or queued item names any more (a deleted or expired chat).
    static func prune(keeping conversations: [CoachConversation], queued: [CoachQueuedItem] = []) {
        var used = Set(conversations.flatMap { $0.messages.flatMap { [$0.photoFile, $0.voiceFile].compactMap { $0 } } })
        for item in queued {
            if let file = item.attachmentFile { used.insert(file) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in files where !used.contains(file) {
            try? FileManager.default.removeItem(at: url(file))
        }
    }
}

/// A question waiting behind the current coach turn.
struct CoachQueuedItem: Equatable, Identifiable, Sendable {
    enum Payload: Equatable, Sendable {
        case text
        case photo(file: String)
        case voice(file: String, onDevice: Bool)
    }

    let id: UUID
    let text: String
    let payload: Payload

    init(id: UUID = UUID(), text: String, payload: Payload = .text) {
        self.id = id
        self.text = text
        self.payload = payload
    }

    var attachmentFile: String? {
        switch payload {
        case .text: return nil
        case .photo(let file): return file
        case .voice(let file, _): return file
        }
    }
}

// MARK: - Engine

extension AICoachEngine {

    // MARK: Ratings and versions

    /// Rate a reply (1 helpful, -1 not, nil clears). Stays on the device.
    func rate(_ messageID: UUID, _ value: Int?) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }) else { return }
        var msgs = messages
        msgs[idx] = msgs[idx].rated(value)
        messages = msgs
    }

    /// Show another version of a regenerated reply. The chat continues from the version shown.
    func showVersion(_ index: Int, of messageID: UUID) {
        guard !sending, let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
        var msgs = messages
        msgs[idx] = msgs[idx].withVersions(msgs[idx].versions, showing: index)
        messages = msgs
    }

    /// After a regenerated reply lands, keep the earlier ones beside it. When the new reply failed, the
    /// last earlier one comes back, so regenerating never loses an answer.
    func attachPendingVersions() {
        let earlier = pendingVersions
        pendingVersions = []
        guard !earlier.isEmpty else { return }
        let lastUser = messages.lastIndex(where: { $0.role == .user }) ?? -1
        var msgs = messages
        if let idx = msgs.indices.last(where: { $0 > lastUser && msgs[$0].role == .assistant && !msgs[$0].text.isEmpty }) {
            let all = earlier + [msgs[idx].text]
            msgs[idx] = msgs[idx].withVersions(all, showing: all.count - 1)
        } else {
            let restored = ChatMessage(role: .assistant, text: earlier[earlier.count - 1])
            msgs.append(earlier.count > 1 ? restored.withVersions(earlier, showing: earlier.count - 1) : restored)
        }
        messages = msgs
    }

    // MARK: Queue

    /// Keep a question typed while a reply is still arriving; it goes out once that reply is done.
    func enqueue(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        queuedQuestions.append(CoachQueuedItem(text: trimmed, payload: .text))
    }

    /// Save and queue a photo question while a reply is still running.
    func enqueuePhoto(_ jpeg: Data, question: String) {
        guard let file = CoachChatAttachments.save(jpeg, ext: "jpg") else {
            setError(AICoachError.network("That photo could not be opened."))
            return
        }
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let shownQuestion = asked.isEmpty ? String(localized: "What do you see in this photo?") : asked
        queuedQuestions.append(CoachQueuedItem(text: shownQuestion, payload: .photo(file: file)))
    }

    /// Queue a transcribed voice message while a reply is still running.
    func enqueueVoice(file: String?, transcript: String, onDevice: Bool) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let file {
            queuedQuestions.append(CoachQueuedItem(text: trimmed, payload: .voice(file: file, onDevice: onDevice)))
        } else {
            queuedQuestions.append(CoachQueuedItem(text: trimmed, payload: .text))
        }
    }

    /// Send the next waiting question. Only an error of an asked turn holds the queue;
    /// `CoachTurn.shouldDrain` enforces that before this is called.
    func sendNextQueuedQuestion() {
        guard !queuedQuestions.isEmpty, !sending else { return }
        if let limitText = CoachChatPrefs.dailyLimitMessage(asked: CoachUsageLog.shared.dayQuestionCount) {
            setPlainError(limitText)
            return
        }
        let item = queuedQuestions.removeFirst()
        switch item.payload {
        case .text:
            startSend(item.text)
        case .voice(let file, let onDevice):
            startSend(item.text, voice: (file, onDevice))
        case .photo(let file):
            if acceptsChatPhotos, let data = CoachChatAttachments.data(file) {
                startSendChatPhoto(data, question: item.text, existingFile: file)
            } else {
                startSend(item.text)
            }
        }
    }

    /// The wearer sends the waiting questions on after an error held them back.
    func sendQueueNow() {
        guard !sending else { return }
        clearError()
        sendNextQueuedQuestion()
    }

    /// Take a waiting question back out of the queue and remove any saved attachment file it owned.
    func removeQueued(at index: Int) {
        guard queuedQuestions.indices.contains(index) else { return }
        let removed = queuedQuestions.remove(at: index)
        if let file = removed.attachmentFile {
            CoachChatAttachments.remove(file)
        }
    }

    /// Drop every queued item and delete its saved attachment file.
    func clearQueueAndDeleteAttachments() {
        for item in queuedQuestions {
            if let file = item.attachmentFile {
                CoachChatAttachments.remove(file)
            }
        }
        queuedQuestions = []
    }

    // MARK: Per-chat settings

    func setTopic(_ topic: CoachChatTopic?) {
        guard let id = activeConversationID else { return }
        updateConversation(id) { $0.topic = topic }
    }

    func setChatVerbosity(_ value: CoachVerbosity?) {
        guard let id = activeConversationID else { return }
        updateConversation(id) { $0.verbosity = value }
    }

    /// Open a private chat: not saved, not summarised, nothing remembered from it.
    func newPrivateConversation() {
        if let current = activeConversation, current.isPrivate, current.messages.isEmpty { return }
        open(CoachConversation(isPrivate: true))
    }

    // MARK: Branching

    /// Edit a question. The last one is taken back in place; an older one opens a new chat with
    /// everything before it, so the conversation it came from stays as it was. Returns the question's
    /// text for the composer, or nil when nothing could be edited.
    func editQuestion(_ messageID: UUID) -> String? {
        guard !sending, let source = activeConversation,
              let idx = source.messages.firstIndex(where: { $0.id == messageID && $0.role == .user })
        else { return nil }
        if idx == source.messages.lastIndex(where: { $0.role == .user }) { return reclaimLastQuestion() }
        let kept = Array(source.messages[..<idx])
        let keptIDs = Set(kept.map { $0.id.uuidString })
        let branch = CoachConversation(
            title: source.title,
            messages: kept,
            charts: source.charts.filter { keptIDs.contains($0.key) },
            cards: source.cards.filter { keptIDs.contains($0.key) },
            isPrivate: source.isPrivate,
            topic: source.topic,
            verbosity: source.verbosity,
            branchedFrom: source.id)
        let question = source.messages[idx].text
        open(branch)
        return question
    }

    // MARK: Export

    /// Every saved chat as one Markdown text, newest first. Private chats are never part of it.
    func exportAllConversations(coachName: String) -> String {
        conversations
            .filter { !$0.isPrivate && !$0.messages.isEmpty }
            .map { $0.markdownExport(coachName: coachName) }
            .joined(separator: "\n\n---\n\n")
    }

    // MARK: Photos

    /// Whether a photo can go into the chat with the chosen provider.
    var acceptsChatPhotos: Bool {
        CoachFeaturePrefs.isEnabled && isConfigured && provider.client.readsImages
    }

    /// Start a photo question inside `sendTask` so Stop cancels it.
    func startSendChatPhoto(_ jpeg: Data, question: String, existingFile: String? = nil) {
        if sending { enqueuePhoto(jpeg, question: question); return }
        sendTask?.cancel()
        sendTask = Task { [weak self] in
            await self?.sendChatPhoto(jpeg, question: question, existingFile: existingFile)
        }
    }

    /// Send a photo with a question. The picture goes with this one request; the transcript keeps the
    /// question and the photo's file name on the device, and the reply lands as an ordinary answer.
    func sendChatPhoto(_ jpeg: Data, question: String, existingFile: String? = nil) async {
        guard acceptsChatPhotos, !sending, let key = resolvedKey else { return }
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let shownQuestion = asked.isEmpty ? String(localized: "What do you see in this photo?") : asked
        if let limitText = CoachChatPrefs.dailyLimitMessage(asked: CoachUsageLog.shared.dayQuestionCount) {
            setPlainError(limitText)
            return
        }
        clearError()
        let file = existingFile ?? CoachChatAttachments.save(jpeg, ext: "jpg")
        let userMessage = ChatMessage(role: .user, text: shownQuestion, photoFile: file)
        appendMessage(userMessage)
        let conversationID = activeConversationID
        let turn = beginTurn(asked: true)
        var outcome: CoachTurnOutcome = .completed
        defer { endTurn(turn, outcome: outcome) }
        let context = dataConsent ? await buildFullContext() : ""
        // The last few turns ride along as plain text, so "and this one?" still means something.
        let recent = messages.suffix(7).dropLast().map { m in
            (m.role == .user ? "Wearer: " : "Coach: ") + m.text
        }.joined(separator: "\n")
        var text = ""
        if !context.isEmpty { text += context + "\n\n" }
        if !recent.isEmpty { text += "Earlier in this chat:\n" + recent + "\n\n" }
        text += shownQuestion
        do {
            setPhase(.thinking, for: turn)
            let reply = try await CoachUsageLog.countingAQuestion {
                try await provider.client.sendWithImage(
                    key: key, model: requestModel, systemPrompt: systemPrompt(toolsActive: false),
                    text: text, imageBase64: jpeg.base64EncodedString(),
                    // The Log sheet hands over a PNG (first byte 0x89); everything else is a JPEG.
                    mimeType: jpeg.first == 0x89 ? "image/png" : "image/jpeg",
                    session: session)
            }
            let clean = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            if isLiveTurn(turn), activeConversationID == conversationID {
                if clean.isEmpty {
                    outcome = .failed
                    setError(AICoachError.network("The coach returned an empty reply."))
                } else {
                    appendMessage(ChatMessage(role: .assistant, text: clean))
                }
            }
        } catch let e as AICoachError {
            outcome = .failed
            if isLiveTurn(turn) { setError(e) }
        } catch {
            if Self.isCancellation(error) {
                outcome = .stopped
                if isLiveTurn(turn) { stoppedAfterUserMessageID = userMessage.id }
            } else {
                outcome = .failed
                if isLiveTurn(turn) { setError(error) }
            }
        }
    }

    // MARK: Voice messages

    /// Whether the chosen provider turns audio into text itself. Gemini reads audio in an ordinary
    /// request; OpenAI has a transcription endpoint. The others get the device's own transcription.
    var providerTranscribesAudio: Bool {
        switch provider {
        case .gemini, .openAI: return true
        default: return false
        }
    }

    /// Whether a recording leaves the device for this provider right now.
    var voiceMessagesUseProvider: Bool { CoachChatPrefs.sendAudio && providerTranscribesAudio && isConfigured }

    /// Send a voice message. `wav` is the recording (16 kHz mono PCM); `deviceTranscript` is what the
    /// phone understood while recording, used when the provider does not transcribe or fails to.
    /// The recording is kept on the device so it can be played back from its bubble.
    /// If a reply is already running, the transcribed message is queued instead of dropped.
    func sendVoiceMessage(wav: Data, deviceTranscript: String) async {
        guard !transcribingVoice else { return }
        let file = CoachChatAttachments.save(wav, ext: "wav")
        var transcript = deviceTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        var onDevice = true
        if voiceMessagesUseProvider, let key = resolvedKey {
            transcribingVoice = true
            defer { transcribingVoice = false }
            if let heard = try? await transcribe(wav: wav, key: key),
               !heard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                transcript = heard.trimmingCharacters(in: .whitespacesAndNewlines)
                onDevice = false
            }
        }
        guard !transcript.isEmpty else {
            if let file { CoachChatAttachments.remove(file) }
            setPlainError(String(localized: "The voice message could not be understood. Try again or type the question."))
            return
        }
        if sending {
            enqueueVoice(file: file, transcript: transcript, onDevice: onDevice)
        } else {
            startSend(transcript, voice: file.map { ($0, onDevice) })
        }
    }

    /// The provider's transcription of `wav`, in the coach's language where the provider takes a hint.
    func transcribe(wav: Data, key: String) async throws -> String {
        switch provider {
        case .gemini:
            return try await Self.geminiTranscription(wav: wav, key: key, model: model(for: .cardAnalysis),
                                                      session: session)
        case .openAI:
            return try await Self.openAITranscription(wav: wav, key: key, session: session)
        default:
            throw AICoachError.network("no transcription for this provider")
        }
    }

    /// The instruction Gemini gets with a recording.
    nonisolated static let transcriptionInstruction = "Transcribe this voice message word for word in the language it "
        + "is spoken in. Reply with the transcript only: no quotes, no notes, no translation."

    nonisolated static func geminiTranscription(wav: Data, key: String, model: String, session: URLSession) async throws -> String {
        guard let url = URL(string: "\(AIProvider.gemini.endpoint.absoluteString)/\(model):generateContent") else {
            throw AICoachError.network("invalid model id")
        }
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": [
                ["inline_data": ["mime_type": "audio/wav", "data": wav.base64EncodedString()]],
                ["text": transcriptionInstruction],
            ]]],
            "generationConfig": ["temperature": 0],
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await performRequest(req, session: session)
        return geminiText(json)
    }

    /// Pure: the text parts of Gemini's first candidate, joined.
    nonisolated static func geminiText(_ json: [String: Any]) -> String {
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let content = candidates.first?["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]] ?? []
        return parts.compactMap { $0["text"] as? String }.joined()
    }

    nonisolated static func openAITranscription(wav: Data, key: String, session: URLSession) async throws -> String {
        guard let url = URL(string: "https://api.openai.com/v1/audio/transcriptions") else {
            throw AICoachError.network("invalid url")
        }
        let boundary = "noop-" + UUID().uuidString
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = multipartBody(boundary: boundary, fields: ["model": "gpt-4o-mini-transcribe"],
                                     fileField: "file", fileName: "voice.wav", mimeType: "audio/wav",
                                     file: wav)
        let json = try await performRequest(req, session: session)
        return json["text"] as? String ?? ""
    }

    /// Pure: a multipart/form-data body with text fields and one file.
    nonisolated static func multipartBody(boundary: String, fields: [String: String], fileField: String,
                              fileName: String, mimeType: String, file: Data) -> Data {
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(name)\"")
            line("")
            line(value)
        }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"")
        line("Content-Type: \(mimeType)")
        line("")
        body.append(file)
        line("")
        line("--\(boundary)--")
        return body
    }
}
