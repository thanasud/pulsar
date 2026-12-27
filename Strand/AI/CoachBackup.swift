import Foundation
import StrandCore

/// The coach's own state inside a `.noopbak`, as an optional entry of its own beside `settings.json`.
///
/// Until this existed a device migration restored every health row and lost most of the coach: who it
/// is, how it speaks, the facts it has remembered, the plan book, the digests of past conversations and
/// every consent it had been given. For the one feature whose whole value is what it has learned about
/// someone over months, that is the worst thing in the file to drop.
///
/// **Why an entry of its own and not `settings.json`.** That file is a cross-platform whitelist
/// (`BackupSettings`), and a `.noopbak` has to keep moving between this fork and `ryanbr/noop` in both
/// directions. New keys there would make the two disagree about a shared file. A new entry does not:
/// the archive skips entries it does not recognise, so upstream reads a fork backup exactly as it
/// always did, and a backup written by upstream simply carries no `coach.json` — in which case the
/// local coach is left alone rather than cleared.
///
/// **What it is NOT.** `settings.json` is documented as safe to attach to a GitHub issue. This is not:
/// it carries remembered facts, which are about the person. It travels inside a backup that already
/// holds the whole health database, so it adds no new class of sensitivity, but nobody should later
/// mistake it for something shareable.
///
/// **What it deliberately leaves out.** API keys (the Keychain, never a file), the Custom provider's
/// base URL and auth header (a local URL can name a home network), the selected model and the role
/// models (provider-specific, and a restore may land on another provider), every `last…Day` scheduling
/// stamp and the usage counters (about this install's clock, not the person), the settings page's own
/// section layout, the derived semantic index (rebuildable), and the master switch `coach.featureEnabled`: a restore
/// must never switch on a coach the wearer has not switched on, which is also what makes carrying the
/// consents below safe, since nothing can be sent while the coach is off. Full coach chats travel in
/// their own optional entry (`coach-chats.json`), separate from `coach.json`, which still carries only
/// the thread digests.
///
/// **It carries no key the goals bundle already carries.** `GoalBackupBundle` puts the goals system
/// into `settings.json` under one whitelisted key. A value that travelled in both places could come
/// back differently depending on which was applied last, so the two lists are disjoint and a test
/// holds them that way.
enum CoachBackup {

    /// Canonical entry name inside the `.noopbak` ZIP.
    static let entryName = "coach.json"

    /// Canonical entry name for full coach chats inside the `.noopbak` ZIP, separate from `coach.json`.
    static let chatsEntryName = "coach-chats.json"

    /// Payload version. Absent or unknown means the payload is ignored rather than guessed at.
    static let version = 1

    /// Payload version for `coach-chats.json`.
    static let chatsVersion = 1

    /// Default byte limit for the encoded `coach-chats.json` payload (6 MB, capped by the archive limit).
    static let defaultMaxChatsBytes = min(6_291_456, Int(BackupArchive.maxExtraEntryBytes))

    /// Conversation store file name inside Application Support.
    static let conversationsFileName = "coach-conversations.json"

    // MARK: - The allowlist

    /// Plain `UserDefaults` values carried verbatim, by storage key. Listed one by one rather than
    /// swept by prefix: `ai.` and `coach.` also hold the base URL, the scheduling stamps, the usage
    /// counters and this device's layout, none of which belong in a backup.
    static let carriedKeys: [String] = [
        // Who the coach is and how it speaks.
        "coach.identity", "ai.persona", "ai.verbosity", "ai.allowEmoji", "ai.proactiveLevel", "coach.studioWeeklyReview",
        "ai.autoSummarize", "ai.systemPrompt",
        // Chat and daily-letter preferences (never `autoReadAloud`, `sendAudio`, `voiceIdentifier`, or stamps).
        CoachChatPrefs.replyLanguageKey, CoachChatPrefs.keepDaysKey,
        CoachChatPrefs.dailyLimitKey, CoachChatPrefs.showSuggestionsKey,
        CoachDailyLetters.lengthKey, CoachDailyLetters.Kind.morning.enabledKey,
        CoachDailyLetters.Kind.evening.enabledKey, CoachDailyLetters.earliestKey,
        // What it is allowed to see. Safe to carry because the master switch is not carried.
        "ai.dataConsent", "ai.toolConsent", "ai.includeOnDeviceSignals",
        "coach.semanticMemory.enabled",
        // What it has learned and agreed, minus everything `GoalBackupBundle` already carries.
        "ai.memory.facts", "ai.goal", "ai.trainingGoal",
        "coach.goalSetupProposals.v1", "coach.planGoalAttribution.v2"
    ]

    /// Application Support files carried verbatim, by file name. The legacy single transcript
    /// (`coach-transcript.json`) is not carried; `coach.json` carries thread digests, and full chats
    /// travel separately in `coach-chats.json`.
    static let carriedFiles: [String] = ["coach-plans.json"]

    // MARK: - Snapshot

    /// This device's coach state as the `coach.json` payload, or nil when there is nothing to carry.
    /// A fresh install then writes a backup with no coach entry at all, which is the same right
    /// degrade `settings.json` makes.
    ///
    /// Reads the raw blobs rather than going through `CoachMemory`, `CoachPlanStore` or the identity
    /// store, all of which are `@MainActor`, because the export runs detached. `defaults` and
    /// `supportDirectory` are arguments so the round trip is testable without touching the wearer's own
    /// settings or files.
    static func snapshot(defaults: UserDefaults = .standard,
                         supportDirectory: URL? = applicationSupportDirectory()) -> Data? {
        var payload: [String: Any] = ["v": version]

        var values: [String: Any] = [:]
        for key in carriedKeys {
            guard let raw = defaults.object(forKey: key) else { continue }
            values[key] = encodeValue(raw)
        }
        if !values.isEmpty { payload["defaults"] = values }

        if let supportDirectory {
            var files: [String: String] = [:]
            for name in carriedFiles {
                guard let data = try? Data(contentsOf: supportDirectory.appendingPathComponent(name))
                else { continue }
                files[name] = data.base64EncodedString()
            }
            if !files.isEmpty { payload["files"] = files }
        }

        let digests = conversationDigests(supportDirectory: supportDirectory)
        if !digests.isEmpty { payload["threadDigests"] = digests }

        guard payload.count > 1 else { return nil }
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// This device's coach chats as the `coach-chats.json` payload, or nil when nothing is left.
    /// Private chats and chats without messages are dropped. Attachment references (`photoFile` and
    /// `voiceFile`) are stripped from every message because their files do not travel. Pinned chats
    /// go before unpinned ones, newest first within each group. A chat that does not fit within
    /// `maxBytes` (capped by `BackupArchive.maxExtraEntryBytes`) is skipped so smaller ones after it
    /// can still fit.
    static func chatsSnapshot(supportDirectory: URL? = applicationSupportDirectory(),
                              maxBytes: Int = defaultMaxChatsBytes) -> Data? {
        guard let conversations = loadConversations(supportDirectory: supportDirectory, moveUnreadable: false)
        else { return nil }
        let eligible = conversations
            .filter { !$0.isPrivate && !$0.messages.isEmpty }
            .sorted {
                if $0.pinned != $1.pinned { return $0.pinned && !$1.pinned }
                return $0.updatedAt > $1.updatedAt
            }
        guard !eligible.isEmpty else { return nil }

        let limit = min(maxBytes, Int(BackupArchive.maxExtraEntryBytes))
        let prefix = Data("{\"v\":\(chatsVersion),\"chats\":[".utf8)
        let suffix = Data("]}".utf8)
        guard prefix.count + suffix.count <= limit else { return nil }

        let encoder = JSONEncoder()
        var items: [Data] = []
        var totalBytes = prefix.count + suffix.count

        for chat in eligible {
            guard let encoded = try? encoder.encode(chat),
                  let rawObject = try? JSONSerialization.jsonObject(with: encoded),
                  var object = rawObject as? [String: Any] else { continue }
            if var messages = object["messages"] as? [[String: Any]] {
                for index in messages.indices {
                    messages[index].removeValue(forKey: "photoFile")
                    messages[index].removeValue(forKey: "voiceFile")
                }
                object["messages"] = messages
            }
            guard let sanitized = try? JSONSerialization.data(withJSONObject: object) else { continue }
            let added = (items.isEmpty ? 0 : 1) + sanitized.count
            guard totalBytes + added <= limit else { continue }
            items.append(sanitized)
            totalBytes += added
        }

        guard !items.isEmpty else { return nil }
        var out = Data(capacity: totalBytes)
        out.append(prefix)
        for (index, item) in items.enumerated() {
            if index > 0 { out.append(0x2C) }
            out.append(item)
        }
        out.append(suffix)
        return out
    }

    // MARK: - Apply

    /// Write a decoded payload into this device. Best-effort throughout: an unreadable or
    /// unknown-version payload applies nothing and can never fail a restore, and a key the payload
    /// does not carry is left exactly as it was, so restoring a backup without a `coach.json` leaves
    /// the coach alone instead of wiping it.
    static func apply(_ data: Data,
                      defaults: UserDefaults = .standard,
                      supportDirectory: URL? = applicationSupportDirectory(),
                      extraKnownSummaries: Set<String> = []) {
        guard let payload = decodePayload(data) else { return }
        applyDefaults(from: payload, to: defaults)
        applyFilesAndDigests(from: payload, supportDirectory: supportDirectory,
                             extraKnownSummaries: extraKnownSummaries)
    }

    private static func decodePayload(_ data: Data) -> [String: Any]? {
        guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (payload["v"] as? Int) == version else { return nil }
        return payload
    }

    private static func applyDefaults(from payload: [String: Any], to defaults: UserDefaults) {
        guard let values = payload["defaults"] as? [String: Any] else { return }
        // Driven by `carriedKeys`, never by the payload's own key list, so a hand-edited file
        // cannot write a key this does not carry.
        for key in carriedKeys {
            guard let raw = values[key], let decoded = decodeValue(raw) else { continue }
            defaults.set(decoded, forKey: key)
        }
    }

    private static func applyFilesAndDigests(from payload: [String: Any],
                                             supportDirectory: URL?,
                                             extraKnownSummaries: Set<String>) {
        // Created up front: a restore may land on an install whose Application Support folder does not
        // exist yet, and both the files and the thread digests write into it.
        if let supportDirectory {
            try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        }

        if let supportDirectory, let files = payload["files"] as? [String: String] {
            for name in carriedFiles {
                guard let encoded = files[name], let data = Data(base64Encoded: encoded) else { continue }
                try? data.write(to: supportDirectory.appendingPathComponent(name))
            }
        }

        if let digests = payload["threadDigests"] as? [[String: Any]] {
            restoreDigests(digests, supportDirectory: supportDirectory, knownSummaries: extraKnownSummaries)
        }
    }

    /// Merge a `coach-chats.json` payload into this device's conversations. Decodes chat by chat so
    /// a damaged entry is skipped while valid chats still restore. For a known id only a strictly
    /// later `updatedAt` replaces the local chat. A message-less archived digest whose summary matches
    /// a restored chat's summary is replaced by that chat. Normal limits (50 chats and the wearer's
    /// keep-chats setting) apply to the merged list, sorted newest first.
    ///
    /// Returns the summaries of the payload's chats that are now on this device, which need no digest any
    /// more, or nil when the merged list could not be written.
    @discardableResult
    static func applyChats(_ data: Data,
                           defaults: UserDefaults = .standard,
                           supportDirectory: URL? = applicationSupportDirectory()) -> Set<String>? {
        guard let supportDirectory else { return nil }
        let incoming = decodeChats(from: data)
        guard !incoming.isEmpty else { return [] }
        guard let existing = loadConversations(supportDirectory: supportDirectory, moveUnreadable: true)
        else { return nil }

        var merged = existing
        var indexByID: [UUID: Int] = [:]
        for (index, convo) in merged.enumerated() {
            indexByID[convo.id] = index
        }

        for chat in incoming {
            if let idx = indexByID[chat.id] {
                if chat.updatedAt > merged[idx].updatedAt {
                    merged[idx] = chat
                }
            } else {
                indexByID[chat.id] = merged.count
                merged.append(chat)
            }
        }

        merged.sort { $0.updatedAt > $1.updatedAt }
        let keepDays = defaults.integer(forKey: CoachChatPrefs.keepDaysKey)
        var kept = CoachConversationStore.applyCap(CoachConversationStore.retained(merged, keepDays: keepDays))
        // Only a chat that stays takes the place of its digest.
        let present = Set(kept.map(\.id))
        let covered = Set(incoming.filter { present.contains($0.id) && !$0.messages.isEmpty }
            .compactMap(\.summary)).subtracting([""])
        kept.removeAll { $0.archived && $0.messages.isEmpty && ($0.summary.map(covered.contains) ?? false) }
        return saveConversations(kept, previously: existing, supportDirectory: supportDirectory) ? covered : nil
    }

    private static func decodeChats(from data: Data) -> [CoachConversation] {
        guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (payload["v"] as? Int) == chatsVersion,
              let rawChats = payload["chats"] as? [Any] else { return [] }
        let decoder = JSONDecoder()
        var decoded: [CoachConversation] = []
        for element in rawChats {
            guard JSONSerialization.isValidJSONObject(element),
                  let elementData = try? JSONSerialization.data(withJSONObject: element),
                  let chat = try? decoder.decode(CoachConversation.self, from: elementData),
                  !chat.isPrivate else { continue }
            decoded.append(chat)
        }
        return decoded
    }

    // MARK: - Applied on the next launch, never into the running process

    // A restore must not write the coach's state into a running app. The app asks the wearer to quit
    // and reopen, but it keeps running until they do, and every coach store still holds its OLD state
    // in memory: the conversation list saves itself shortly after any change, and the fact memory, the
    // plan book and the identity each write their whole blob on the next edit. Any of those, in that
    // window, would put the pre-restore state back over what had just been restored.
    //
    // So a restore only STAGES the payload and the next launch applies it, from the app's own start,
    // before a coach store exists to overwrite it. That is also when the restored database takes
    // effect, so the coach and the data it reasons about change over at the same moment, and it holds
    // for every store added later without each one having to know that restores exist.

    /// The staged payload's file name, beside the coach's other files.
    static let stagedFileName = "coach-restore-pending.json"

    /// The staged chats payload's file name, beside the coach's other files.
    static let stagedChatsFileName = "coach-chats-restore-pending.json"

    /// Stage `data` for the next launch, or clear a staged payload when `data` is nil or unusable.
    ///
    /// The last restore wins. Restoring a backup WITHOUT a coach entry clears an earlier pending
    /// payload rather than leaving it to land on top of the database this restore just put in place.
    /// The coach's own state is never cleared by that; only a payload that had not been applied yet.
    static func stage(_ data: Data?, supportDirectory: URL?) {
        guard let supportDirectory else { return }
        let url = supportDirectory.appendingPathComponent(stagedFileName)
        guard let data, isApplicable(data) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Stage a `coach-chats.json` payload for the next launch, or clear a staged one when nil or
    /// unusable. Independent from `stage(_:supportDirectory:)`.
    static func stageChats(_ data: Data?, supportDirectory: URL?) {
        guard let supportDirectory else { return }
        let url = supportDirectory.appendingPathComponent(stagedChatsFileName)
        guard let data, isChatsApplicable(data) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Apply any staged payloads, then remove each one. Called once at launch, before the coach
    /// stores are built. `coach.json`'s `defaults` are applied BEFORE chats so `applyChats` prunes
    /// with the restored `coach.chat.keepDays`; files and thread digests are applied AFTER chats so a
    /// digest whose summary is already in the local chats or in the same chats payload is skipped.
    /// Returns whether anything was applied.
    @discardableResult
    static func applyStagedRestoreIfPresent(defaults: UserDefaults = .standard,
                                            supportDirectory: URL? = applicationSupportDirectory()) -> Bool {
        guard let supportDirectory else { return false }
        var applied = false
        var knownSummaries: Set<String> = []

        let url = supportDirectory.appendingPathComponent(stagedFileName)
        let coachData = try? Data(contentsOf: url)
        let coachPayload = coachData.flatMap(decodePayload)
        if let coachPayload {
            applyDefaults(from: coachPayload, to: defaults)
        }

        let chatsURL = supportDirectory.appendingPathComponent(stagedChatsFileName)
        // Chats that could not be written (a full disk) stay staged for the next launch.
        if let chatsData = try? Data(contentsOf: chatsURL),
           let covered = applyChats(chatsData, defaults: defaults, supportDirectory: supportDirectory) {
            knownSummaries = covered
            try? FileManager.default.removeItem(at: chatsURL)
            applied = true
        }

        if coachData != nil {
            if let coachPayload {
                applyFilesAndDigests(from: coachPayload, supportDirectory: supportDirectory,
                                     extraKnownSummaries: knownSummaries)
            }
            try? FileManager.default.removeItem(at: url)
            applied = true
        }
        return applied
    }

    /// Whether `data` is a payload this build knows how to apply.
    static func isApplicable(_ data: Data) -> Bool {
        guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return (payload["v"] as? Int) == version
    }

    /// Whether `data` is a `coach-chats.json` payload this build knows how to apply.
    static func isChatsApplicable(_ data: Data) -> Bool {
        guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return (payload["v"] as? Int) == chatsVersion
    }

    // MARK: - Thread digests

    /// One past conversation distilled for `coach.json`: its title, the summary the maintainer wrote,
    /// and when it was last touched. Full chat messages travel separately in `coach-chats.json`.
    ///
    /// Restored as archived conversations with no messages, which is what makes them work: the
    /// cross-conversation digest feeds on `summary` and picks them up, `threadsIndex` filters on a
    /// non-empty message list and leaves them out, and the history screen keeps them in its own
    /// Archived section instead of showing a list of rows with nothing in them.
    static func conversationDigests(supportDirectory: URL?) -> [[String: Any]] {
        guard let conversations = loadConversations(supportDirectory: supportDirectory, moveUnreadable: false)
        else { return [] }
        return conversations.compactMap { convo in
            guard !convo.isPrivate, let summary = convo.summary, !summary.isEmpty else { return nil }
            return [
                "title": convo.title,
                "summary": summary,
                "updatedAt": convo.updatedAt.timeIntervalSince1970
            ]
        }
    }

    /// Merge restored digests into whatever conversations this device already has, newest first. A
    /// digest whose summary is already present in local chats, in `knownSummaries`, or earlier in the
    /// same digest list is skipped, so restoring the same backup twice does not double the list.
    static func restoreDigests(_ digests: [[String: Any]],
                               supportDirectory: URL?,
                               knownSummaries: Set<String> = []) {
        guard let supportDirectory else { return }
        guard let existing = loadConversations(supportDirectory: supportDirectory, moveUnreadable: true)
        else { return }
        var updated = existing
        var known = Set(existing.compactMap(\.summary)).union(knownSummaries)

        for digest in digests {
            guard let summary = digest["summary"] as? String, !summary.isEmpty,
                  !known.contains(summary) else { continue }
            known.insert(summary)
            var restored = CoachConversation(title: digest["title"] as? String ?? "", archived: true)
            restored.summary = summary
            if let stamp = digest["updatedAt"] as? Double {
                restored.updatedAt = Date(timeIntervalSince1970: stamp)
            }
            updated.append(restored)
        }
        updated.sort { $0.updatedAt > $1.updatedAt }
        saveConversations(updated, previously: existing, supportDirectory: supportDirectory)
    }

    // MARK: - Conversation file helper

    /// Load `coach-conversations.json`. Returns `[]` when the file does not exist yet. When an
    /// existing file cannot be decoded, read-only callers get `nil`; write callers move it aside to
    /// `coach-conversations.unreadable-<unix time>.json` and return `[]`, or return `nil` without
    /// changing anything if the move fails.
    private static func loadConversations(supportDirectory: URL?,
                                          moveUnreadable: Bool) -> [CoachConversation]? {
        guard let supportDirectory else { return nil }
        let url = supportDirectory.appendingPathComponent(conversationsFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if let data = try? Data(contentsOf: url),
           let conversations = try? JSONDecoder().decode([CoachConversation].self, from: data) {
            return conversations
        }
        guard moveUnreadable else { return nil }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = supportDirectory.appendingPathComponent("coach-conversations.unreadable-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return []
        } catch {
            return nil
        }
    }

    /// Write `coach-conversations.json` atomically, skipping the write when nothing changed. False when it failed.
    @discardableResult
    private static func saveConversations(_ conversations: [CoachConversation],
                                          previously: [CoachConversation],
                                          supportDirectory: URL) -> Bool {
        guard conversations != previously else { return true }
        guard let data = try? JSONEncoder().encode(conversations) else { return false }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let url = supportDirectory.appendingPathComponent(conversationsFileName)
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    // MARK: - Where the files are, and how a value travels

    /// The app's Application Support directory, built exactly as `CoachTranscriptStore` and
    /// `CoachSemanticMemory` build it, so all three name the same folder.
    static func applicationSupportDirectory() -> URL? {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("com.noopapp.noop", isDirectory: true)
    }

    /// JSON carries neither `Data` nor a typed array, and the coach stores both (the encoded fact list,
    /// the consent set). Each value therefore travels tagged with its kind, so `apply` puts back the
    /// same type `UserDefaults` handed over rather than a String that decodes to nothing.
    static func encodeValue(_ raw: Any) -> Any {
        switch raw {
        case let data as Data:      return ["kind": "data", "value": data.base64EncodedString()]
        case let value as Bool:     return ["kind": "bool", "value": value]
        case let value as Int:      return ["kind": "int", "value": value]
        case let value as Double:   return ["kind": "double", "value": value]
        case let value as String:   return ["kind": "string", "value": value]
        case let value as [String]: return ["kind": "stringArray", "value": value]
        default:                    return ["kind": "unsupported"]
        }
    }

    static func decodeValue(_ raw: Any) -> Any? {
        guard let box = raw as? [String: Any], let kind = box["kind"] as? String else { return nil }
        switch kind {
        case "data":        return (box["value"] as? String).flatMap { Data(base64Encoded: $0) }
        // `NSNumber` bridges a JSON bool and a JSON number identically, so the tag, not the runtime
        // type, decides which one goes back. Without it a `false` could return as `0`.
        case "bool":        return (box["value"] as? NSNumber)?.boolValue
        case "int":         return (box["value"] as? NSNumber)?.intValue
        case "double":      return (box["value"] as? NSNumber)?.doubleValue
        case "string":      return box["value"] as? String
        case "stringArray": return box["value"] as? [String]
        default:            return nil
        }
    }
}
