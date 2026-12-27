import XCTest
@testable import Strand

/// The coach's own entry in a `.noopbak`.
///
/// A device migration used to restore every health row and lose most of the coach: who it is, how it
/// speaks, the facts it had remembered, the plan book, the digests of past conversations and every
/// consent. These run against a suite-scoped `UserDefaults` and a throwaway folder, never the
/// runner's own domain or files.
final class CoachBackupTests: XCTestCase {

    private var tmp: URL!
    private var suites: [String] = []

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("coachbackup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "coachbackup-test-\(UUID().uuidString)"
        guard let d = UserDefaults(suiteName: name) else {
            throw NSError(domain: "CoachBackupTests", code: 1)
        }
        suites.append(name)
        return d
    }

    // MARK: - The round trip

    func testWhoTheCoachIsAndWhatItLearnedSurviveTheTrip() throws {
        let source = try freshDefaults()
        source.set("Smith", forKey: "coach.identity")
        source.set("dry", forKey: "ai.persona")
        source.set(true, forKey: "ai.dataConsent")
        source.set(false, forKey: "ai.allowEmoji")
        source.set(3, forKey: "ai.proactiveLevel")
        source.set(Data("two remembered facts".utf8), forKey: "ai.memory.facts")

        let plans = tmp.appendingPathComponent("coach-plans.json")
        try Data(#"[{"title":"Base block"}]"#.utf8).write(to: plans)

        let payload = try XCTUnwrap(CoachBackup.snapshot(defaults: source, supportDirectory: tmp))

        let target = try freshDefaults()
        let targetDir = tmp.appendingPathComponent("restored", isDirectory: true)
        CoachBackup.apply(payload, defaults: target, supportDirectory: targetDir)

        XCTAssertEqual(target.string(forKey: "coach.identity"), "Smith")
        XCTAssertEqual(target.string(forKey: "ai.persona"), "dry")
        XCTAssertEqual(target.object(forKey: "ai.dataConsent") as? Bool, true)
        XCTAssertEqual(target.object(forKey: "ai.allowEmoji") as? Bool, false,
                       "a stored false must come back false, not as 0")
        XCTAssertEqual(target.object(forKey: "ai.proactiveLevel") as? Int, 3)
        XCTAssertEqual(target.data(forKey: "ai.memory.facts"), Data("two remembered facts".utf8))
        XCTAssertEqual(try Data(contentsOf: targetDir.appendingPathComponent("coach-plans.json")),
                       try Data(contentsOf: plans))
    }

    /// Nothing to carry means no entry, which is the same right degrade `settings.json` makes: a fresh
    /// install writes a backup without one rather than an empty object.
    func testAFreshInstallCarriesNoEntryAtAll() throws {
        let empty = try freshDefaults()
        XCTAssertNil(CoachBackup.snapshot(defaults: empty,
                                          supportDirectory: tmp.appendingPathComponent("nothing-here")))
    }

    /// The master switch stays with the device. A restore must never switch on a coach the wearer has
    /// not switched on, which is also what makes carrying the consents safe.
    func testTheMasterSwitchIsNotCarried() {
        XCTAssertFalse(CoachBackup.carriedKeys.contains(CoachFeaturePrefs.enabledKey))
    }

    /// A value that travelled in both the coach entry and the goals bundle could come back differently
    /// depending on which was applied last. One key, one place.
    func testNoKeyTravelsInTheGoalsBundleAsWell() {
        for key in CoachBackup.carriedKeys {
            XCTAssertFalse(GoalBackupBundle.fixedKeys.contains(key),
                           "\(key) already travels in the goals bundle")
            XCTAssertFalse(key.hasPrefix("goals."),
                           "\(key) is swept into the goals bundle by its prefix")
        }
    }

    /// Neither the API keys nor anything that names this install's clock, screen or server may travel.
    func testNothingThatBelongsToThisDeviceTravels() {
        let forbidden = ["ai.customBaseURL", "ai.customAuthHeader", "ai.customConnected",
                         "ai.keyProvider", "ai.model", "ai.provider", "ai.memoryModel", "ai.cardModel",
                         "ai.deepModel", "ai.lastBriefDay", "ai.lastCheckInDay", "ai.usage.dayTotal",
                         "ai.openRouterModelPrices", "coach.settings.entry",
                         CoachChatPrefs.autoReadAloudKey,
                         "coach.chat.sendAudio", "coach.chat.voiceIdentifier",
                         CoachDailyLetters.Kind.morning.lastDayKey,
                         CoachDailyLetters.Kind.evening.lastDayKey,
                         CoachDailyLetters.morningRewrittenKey,
                         CoachDailyLetters.morningSleptMinutesKey]
        for key in forbidden {
            XCTAssertFalse(CoachBackup.carriedKeys.contains(key), "\(key) must not travel")
        }
    }

    func testChatAndLetterPreferencesRoundTripAndStampsStayOut() throws {
        let source = try freshDefaults()
        source.set("th", forKey: CoachChatPrefs.replyLanguageKey)
        source.set(90, forKey: CoachChatPrefs.keepDaysKey)
        source.set(25, forKey: CoachChatPrefs.dailyLimitKey)
        source.set(false, forKey: CoachChatPrefs.showSuggestionsKey)
        source.set("short", forKey: CoachDailyLetters.lengthKey)
        source.set(false, forKey: CoachDailyLetters.Kind.morning.enabledKey)
        source.set(true, forKey: CoachDailyLetters.Kind.evening.enabledKey)
        source.set(450, forKey: CoachDailyLetters.earliestKey)
        // Must not travel.
        source.set(true, forKey: CoachChatPrefs.autoReadAloudKey)
        source.set(true, forKey: "coach.chat.sendAudio")
        source.set("com.apple.voice.compact.en-US.Samantha", forKey: "coach.chat.voiceIdentifier")
        source.set("2026-12-27", forKey: CoachDailyLetters.Kind.morning.lastDayKey)
        source.set("2026-12-27", forKey: CoachDailyLetters.Kind.evening.lastDayKey)
        source.set("2026-12-27", forKey: CoachDailyLetters.morningRewrittenKey)
        source.set("2026-12-27:420", forKey: CoachDailyLetters.morningSleptMinutesKey)

        let payload = try XCTUnwrap(CoachBackup.snapshot(defaults: source, supportDirectory: tmp))
        let target = try freshDefaults()
        CoachBackup.apply(payload, defaults: target, supportDirectory: tmp)

        XCTAssertEqual(target.string(forKey: CoachChatPrefs.replyLanguageKey), "th")
        XCTAssertEqual(target.object(forKey: CoachChatPrefs.keepDaysKey) as? Int, 90)
        XCTAssertEqual(target.object(forKey: CoachChatPrefs.dailyLimitKey) as? Int, 25)
        XCTAssertEqual(target.object(forKey: CoachChatPrefs.showSuggestionsKey) as? Bool, false)
        XCTAssertEqual(target.string(forKey: CoachDailyLetters.lengthKey), "short")
        XCTAssertEqual(target.object(forKey: CoachDailyLetters.Kind.morning.enabledKey) as? Bool, false)
        XCTAssertEqual(target.object(forKey: CoachDailyLetters.Kind.evening.enabledKey) as? Bool, true)
        XCTAssertEqual(target.object(forKey: CoachDailyLetters.earliestKey) as? Int, 450)

        XCTAssertNil(target.object(forKey: CoachChatPrefs.autoReadAloudKey))
        XCTAssertNil(target.object(forKey: "coach.chat.sendAudio"))
        XCTAssertNil(target.object(forKey: "coach.chat.voiceIdentifier"))
        XCTAssertNil(target.object(forKey: CoachDailyLetters.Kind.morning.lastDayKey))
        XCTAssertNil(target.object(forKey: CoachDailyLetters.Kind.evening.lastDayKey))
        XCTAssertNil(target.object(forKey: CoachDailyLetters.morningRewrittenKey))
        XCTAssertNil(target.object(forKey: CoachDailyLetters.morningSleptMinutesKey))
    }

    func testAnUnknownVersionAppliesNothing() throws {
        let target = try freshDefaults()
        let alien = try JSONSerialization.data(withJSONObject: [
            "v": CoachBackup.version + 7,
            "defaults": ["coach.identity": ["kind": "string", "value": "Nope"]]
        ])
        CoachBackup.apply(alien, defaults: target, supportDirectory: tmp)
        XCTAssertNil(target.string(forKey: "coach.identity"))
        XCTAssertFalse(CoachBackup.isApplicable(alien))
    }

    /// A hand-edited file must not be able to write a key the allowlist does not name.
    func testAPayloadCannotWriteAKeyTheAllowlistDoesNotName() throws {
        let target = try freshDefaults()
        let hostile = try JSONSerialization.data(withJSONObject: [
            "v": CoachBackup.version,
            "defaults": ["ai.customBaseURL": ["kind": "string", "value": "http://10.0.0.5:1234"]]
        ])
        CoachBackup.apply(hostile, defaults: target, supportDirectory: tmp)
        XCTAssertNil(target.string(forKey: "ai.customBaseURL"))
    }

    // MARK: - Staged, and applied on the next launch

    func testAStagedPayloadIsAppliedOnceAndThenGone() throws {
        let source = try freshDefaults()
        source.set("Smith", forKey: "coach.identity")
        let payload = try XCTUnwrap(CoachBackup.snapshot(defaults: source, supportDirectory: tmp))

        CoachBackup.stage(payload, supportDirectory: tmp)
        let target = try freshDefaults()

        XCTAssertTrue(CoachBackup.applyStagedRestoreIfPresent(defaults: target, supportDirectory: tmp))
        XCTAssertEqual(target.string(forKey: "coach.identity"), "Smith")
        XCTAssertFalse(CoachBackup.applyStagedRestoreIfPresent(defaults: target, supportDirectory: tmp),
                       "the staged payload is removed once applied")
    }

    /// Restoring a backup without a coach entry clears a payload that had not been applied yet, so it
    /// cannot land on top of the database the newer restore just put in place. The coach's own state is
    /// not touched by that.
    func testABackupWithoutACoachEntryClearsAPendingPayload() throws {
        let source = try freshDefaults()
        source.set("Smith", forKey: "coach.identity")
        CoachBackup.stage(try XCTUnwrap(CoachBackup.snapshot(defaults: source, supportDirectory: tmp)),
                          supportDirectory: tmp)

        CoachBackup.stage(nil, supportDirectory: tmp)

        let target = try freshDefaults()
        XCTAssertFalse(CoachBackup.applyStagedRestoreIfPresent(defaults: target, supportDirectory: tmp))
        XCTAssertNil(target.string(forKey: "coach.identity"))
    }

    // MARK: - Thread digests

    func testOnlySummarisedThreadsTravelAndTheirMessagesDoNot() throws {
        var summarised = CoachConversation(title: "Knee and cycling")
        summarised.summary = "Prefers easy cycling when the knee hurts."
        summarised.messages = [ChatMessage(role: .user, text: "my knee hurts")]
        let unsummarised = CoachConversation(title: "Nothing distilled yet")
        let file = tmp.appendingPathComponent("coach-conversations.json")
        try JSONEncoder().encode([summarised, unsummarised]).write(to: file)

        let digests = CoachBackup.conversationDigests(supportDirectory: tmp)
        XCTAssertEqual(digests.count, 1)
        XCTAssertEqual(digests[0]["summary"] as? String, "Prefers easy cycling when the knee hurts.")
        XCTAssertEqual(digests[0]["title"] as? String, "Knee and cycling")
        XCTAssertNil(digests[0]["messages"], "a digest carries what was learned, never the chat")

        // Restored into a device that has none, and restoring the same backup twice must not double it.
        let targetDir = tmp.appendingPathComponent("digest-target", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        CoachBackup.restoreDigests(digests, supportDirectory: targetDir)
        CoachBackup.restoreDigests(digests, supportDirectory: targetDir)

        let restored = try JSONDecoder().decode(
            [CoachConversation].self,
            from: try Data(contentsOf: targetDir.appendingPathComponent("coach-conversations.json")))
        XCTAssertEqual(restored.count, 1)
        XCTAssertTrue(restored[0].messages.isEmpty)
        XCTAssertTrue(restored[0].archived, "a digest belongs in the archived section, not in the list")
        XCTAssertEqual(restored[0].summary, "Prefers easy cycling when the knee hurts.")
    }

    // MARK: - Full coach chats

    private func writeConversations(_ conversations: [CoachConversation], to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(conversations)
        try data.write(to: dir.appendingPathComponent(CoachBackup.conversationsFileName), options: .atomic)
    }

    private func readConversations(from dir: URL) throws -> [CoachConversation] {
        let data = try Data(contentsOf: dir.appendingPathComponent(CoachBackup.conversationsFileName))
        return try JSONDecoder().decode([CoachConversation].self, from: data)
    }

    func testChatsRoundTripWithMessagesAndStripsAttachmentRefs() throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        var chat = CoachConversation(
            title: "Tempo run",
            createdAt: now.addingTimeInterval(-600),
            updatedAt: now,
            messages: [
                ChatMessage(role: .user, text: "Check this photo", photoFile: "img-1.jpg", voiceFile: "v-1.m4a"),
                ChatMessage(role: .assistant, text: "Looks relaxed.")
            ],
            summary: "Tempo run form check.",
            pinned: true
        )
        chat.archived = false
        try writeConversations([chat], to: tmp)

        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(json["v"] as? Int, CoachBackup.chatsVersion)
        let rawChats = try XCTUnwrap(json["chats"] as? [[String: Any]])
        XCTAssertEqual(rawChats.count, 1)
        let rawMessages = try XCTUnwrap(rawChats[0]["messages"] as? [[String: Any]])
        XCTAssertNil(rawMessages[0]["photoFile"])
        XCTAssertNil(rawMessages[0]["voiceFile"])
        XCTAssertEqual(rawMessages[0]["text"] as? String, "Check this photo")

        let targetDir = tmp.appendingPathComponent("chats-roundtrip", isDirectory: true)
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)
        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].id, chat.id)
        XCTAssertEqual(restored[0].title, "Tempo run")
        XCTAssertEqual(restored[0].summary, "Tempo run form check.")
        XCTAssertTrue(restored[0].pinned)
        XCTAssertEqual(restored[0].messages.map(\.text), ["Check this photo", "Looks relaxed."])
        XCTAssertNil(restored[0].messages[0].photoFile)
        XCTAssertNil(restored[0].messages[0].voiceFile)
    }

    func testPrivateAndEmptyChatsNeverTravel() throws {
        let privateChat = CoachConversation(
            title: "Secret",
            messages: [ChatMessage(role: .user, text: "do not back up")],
            isPrivate: true
        )
        let emptyChat = CoachConversation(title: "Empty")
        try writeConversations([privateChat, emptyChat], to: tmp)
        XCTAssertNil(CoachBackup.chatsSnapshot(supportDirectory: tmp))

        let normalChat = CoachConversation(
            title: "Public",
            messages: [ChatMessage(role: .user, text: "keep me")]
        )
        try writeConversations([privateChat, emptyChat, normalChat], to: tmp)
        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let targetDir = tmp.appendingPathComponent("public-only", isDirectory: true)
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)
        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.map(\.id), [normalChat.id])
    }

    func testChatsSizeLimitKeepsPinnedAndNewestAndSkipsOversizedChat() throws {
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let pinnedOld = CoachConversation(
            title: "Pinned",
            createdAt: base.addingTimeInterval(-10_000),
            updatedAt: base.addingTimeInterval(-9_000),
            messages: [ChatMessage(role: .user, text: "short pinned")],
            pinned: true
        )
        let hugeNew = CoachConversation(
            title: "Huge",
            createdAt: base,
            updatedAt: base,
            messages: [ChatMessage(role: .user, text: String(repeating: "x", count: 4_000))]
        )
        let smallOlder = CoachConversation(
            title: "Small",
            createdAt: base.addingTimeInterval(-500),
            updatedAt: base.addingTimeInterval(-400),
            messages: [ChatMessage(role: .user, text: "short newer")]
        )
        try writeConversations([smallOlder, hugeNew, pinnedOld], to: tmp)

        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp, maxBytes: 1_500))
        XCTAssertLessThanOrEqual(payload.count, 1_500)
        let targetDir = tmp.appendingPathComponent("size-limit", isDirectory: true)
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)
        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(Set(restored.map(\.id)), Set([pinnedOld.id, smallOlder.id]),
                       "pinned and smaller chat fit while the oversized chat is skipped")

        XCTAssertNil(CoachBackup.chatsSnapshot(supportDirectory: tmp, maxBytes: 10))
    }

    func testRestoringSameChatsTwiceAddsNothing() throws {
        let chat = CoachConversation(
            title: "Sleep",
            updatedAt: Date(timeIntervalSince1970: 1_760_000_000),
            messages: [ChatMessage(role: .user, text: "How was my sleep?")]
        )
        try writeConversations([chat], to: tmp)
        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))

        let targetDir = tmp.appendingPathComponent("twice", isDirectory: true)
        let defaults = try freshDefaults()
        CoachBackup.applyChats(payload, defaults: defaults, supportDirectory: targetDir)
        CoachBackup.applyChats(payload, defaults: defaults, supportDirectory: targetDir)

        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].id, chat.id)
    }

    func testNewerLocalChatWinsAndOnlyStrictlyLaterReplaces() throws {
        let id = UUID()
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let local = CoachConversation(
            id: id,
            title: "Local newer",
            createdAt: base,
            updatedAt: base.addingTimeInterval(100),
            messages: [ChatMessage(role: .user, text: "local message")]
        )
        let targetDir = tmp.appendingPathComponent("merge-newer", isDirectory: true)
        try writeConversations([local], to: targetDir)

        let olderBackup = CoachConversation(
            id: id,
            title: "Backup older",
            createdAt: base,
            updatedAt: base,
            messages: [ChatMessage(role: .user, text: "older backup")]
        )
        try writeConversations([olderBackup], to: tmp)
        let olderPayload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let defaults = try freshDefaults()
        CoachBackup.applyChats(olderPayload, defaults: defaults, supportDirectory: targetDir)
        XCTAssertEqual(try readConversations(from: targetDir)[0].title, "Local newer")

        let equalBackup = CoachConversation(
            id: id,
            title: "Backup equal",
            createdAt: base,
            updatedAt: base.addingTimeInterval(100),
            messages: [ChatMessage(role: .user, text: "equal backup")]
        )
        try writeConversations([equalBackup], to: tmp)
        let equalPayload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        CoachBackup.applyChats(equalPayload, defaults: defaults, supportDirectory: targetDir)
        XCTAssertEqual(try readConversations(from: targetDir)[0].title, "Local newer")

        let newerBackup = CoachConversation(
            id: id,
            title: "Backup newer",
            createdAt: base,
            updatedAt: base.addingTimeInterval(200),
            messages: [ChatMessage(role: .user, text: "newer backup")]
        )
        try writeConversations([newerBackup], to: tmp)
        let newerPayload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        CoachBackup.applyChats(newerPayload, defaults: defaults, supportDirectory: targetDir)
        XCTAssertEqual(try readConversations(from: targetDir)[0].title, "Backup newer")
    }

    func testDuplicateChatIDsInPayloadKeepLaterTimestamp() throws {
        let id = UUID()
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let earlier = CoachConversation(
            id: id,
            title: "Earlier",
            createdAt: base,
            updatedAt: base,
            messages: [ChatMessage(role: .user, text: "first")]
        )
        let later = CoachConversation(
            id: id,
            title: "Later",
            createdAt: base,
            updatedAt: base.addingTimeInterval(60),
            messages: [ChatMessage(role: .user, text: "second")]
        )
        let rawEarlier = try JSONSerialization.jsonObject(with: JSONEncoder().encode(earlier))
        let rawLater = try JSONSerialization.jsonObject(with: JSONEncoder().encode(later))
        let payload = try JSONSerialization.data(withJSONObject: [
            "v": CoachBackup.chatsVersion,
            "chats": [rawEarlier, rawLater]
        ])

        let targetDir = tmp.appendingPathComponent("dup-ids", isDirectory: true)
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)
        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].title, "Later")
    }

    func testDamagedChatInPayloadIsSkippedAndValidChatsRestore() throws {
        let valid = CoachConversation(
            title: "Valid",
            updatedAt: Date(timeIntervalSince1970: 1_760_000_000),
            messages: [ChatMessage(role: .user, text: "still here")]
        )
        let rawValid = try JSONSerialization.jsonObject(with: JSONEncoder().encode(valid))
        let payload = try JSONSerialization.data(withJSONObject: [
            "v": CoachBackup.chatsVersion,
            "chats": [["title": "broken"], "not-an-object", rawValid]
        ])

        let targetDir = tmp.appendingPathComponent("damaged-entry", isDirectory: true)
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)
        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.map(\.id), [valid.id])
    }

    func testBackupWithoutChatsEntryLeavesExistingChatsAloneAndClearsPendingStage() throws {
        let existing = CoachConversation(
            title: "Local",
            updatedAt: Date(timeIntervalSince1970: 1_760_000_000),
            messages: [ChatMessage(role: .user, text: "keep local")]
        )
        let targetDir = tmp.appendingPathComponent("old-backup", isDirectory: true)
        try writeConversations([existing], to: targetDir)

        let source = try freshDefaults()
        source.set("Smith", forKey: "coach.identity")
        let coachPayload = try XCTUnwrap(CoachBackup.snapshot(defaults: source, supportDirectory: tmp))
        try writeConversations([
            CoachConversation(title: "Pending", messages: [ChatMessage(role: .user, text: "pending")])
        ], to: tmp)
        let chatsPayload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))

        CoachBackup.stage(coachPayload, supportDirectory: targetDir)
        CoachBackup.stageChats(chatsPayload, supportDirectory: targetDir)
        // Newer restore without coach-chats.json clears only the pending chats file.
        CoachBackup.stageChats(nil, supportDirectory: targetDir)

        let target = try freshDefaults()
        XCTAssertTrue(CoachBackup.applyStagedRestoreIfPresent(defaults: target, supportDirectory: targetDir))
        XCTAssertEqual(target.string(forKey: "coach.identity"), "Smith")
        XCTAssertEqual(try readConversations(from: targetDir).map(\.id), [existing.id])
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: targetDir.appendingPathComponent(CoachBackup.stagedChatsFileName).path))
    }

    func testMessageLessArchivedDigestIsReplacedByRestoredChatWithSameSummary() throws {
        let digest = CoachConversation(
            title: "Old digest",
            updatedAt: Date(timeIntervalSince1970: 1_759_000_000),
            summary: "Easy cycling helps knee recovery.",
            archived: true
        )
        let targetDir = tmp.appendingPathComponent("replace-digest", isDirectory: true)
        try writeConversations([digest], to: targetDir)

        let fullChat = CoachConversation(
            title: "Full chat",
            updatedAt: Date(timeIntervalSince1970: 1_760_000_000),
            messages: [ChatMessage(role: .user, text: "My knee feels better after cycling.")],
            summary: "Easy cycling helps knee recovery."
        )
        try writeConversations([fullChat], to: tmp)
        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)

        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].id, fullChat.id)
        XCTAssertEqual(restored[0].messages.count, 1)
    }

    func testDigestIsSkippedWhenSummaryIsInLocalOrSamePayloadAndDigestsDoNotRepeat() throws {
        let sharedID = UUID()
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let targetDir = tmp.appendingPathComponent("digest-skip", isDirectory: true)
        let localNewer = CoachConversation(
            id: sharedID,
            title: "Local newer",
            createdAt: base,
            updatedAt: base.addingTimeInterval(500),
            messages: [ChatMessage(role: .user, text: "local newer turn")],
            summary: nil
        )
        try writeConversations([localNewer], to: targetDir)

        let payloadChat = CoachConversation(
            id: sharedID,
            title: "Payload chat",
            createdAt: base,
            updatedAt: base,
            messages: [ChatMessage(role: .user, text: "payload turn")],
            summary: "Shared summary from payload"
        )
        try writeConversations([payloadChat], to: tmp)
        let chatsPayload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let coachPayload = try JSONSerialization.data(withJSONObject: [
            "v": CoachBackup.version,
            "threadDigests": [
                ["title": "Dup 1", "summary": "Shared summary from payload", "updatedAt": base.timeIntervalSince1970],
                ["title": "Fresh A", "summary": "Fresh summary", "updatedAt": base.timeIntervalSince1970],
                ["title": "Fresh B", "summary": "Fresh summary", "updatedAt": base.timeIntervalSince1970]
            ]
        ])

        CoachBackup.stageChats(chatsPayload, supportDirectory: targetDir)
        CoachBackup.stage(coachPayload, supportDirectory: targetDir)
        XCTAssertTrue(CoachBackup.applyStagedRestoreIfPresent(defaults: try freshDefaults(),
                                                              supportDirectory: targetDir))

        let result = try readConversations(from: targetDir)
        XCTAssertEqual(result.count, 2, "local chat plus one copy of the fresh digest only")
        XCTAssertTrue(result.contains { $0.id == sharedID && $0.title == "Local newer" })
        XCTAssertEqual(result.filter { $0.summary == "Fresh summary" }.count, 1)
        XCTAssertFalse(result.contains { $0.summary == "Shared summary from payload" })
    }

    func testUnreadableConversationsFileIsMovedAsideNotWiped() throws {
        let targetDir = tmp.appendingPathComponent("unreadable", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let badBytes = Data("{not valid json".utf8)
        try badBytes.write(to: targetDir.appendingPathComponent(CoachBackup.conversationsFileName))

        let incoming = CoachConversation(
            title: "Restored",
            updatedAt: Date(timeIntervalSince1970: 1_760_000_000),
            messages: [ChatMessage(role: .user, text: "hello")]
        )
        try writeConversations([incoming], to: tmp)
        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        CoachBackup.applyChats(payload, defaults: try freshDefaults(), supportDirectory: targetDir)

        let files = try FileManager.default.contentsOfDirectory(atPath: targetDir.path)
        let aside = try XCTUnwrap(files.first {
            $0.hasPrefix("coach-conversations.unreadable-") && $0.hasSuffix(".json")
        })
        XCTAssertEqual(try Data(contentsOf: targetDir.appendingPathComponent(aside)), badBytes)
        XCTAssertEqual(try readConversations(from: targetDir).map(\.id), [incoming.id])
    }

    func testDigestStaysWhenItsChatIsTooOldToKeep() throws {
        let summary = "Easy cycling helps knee recovery."
        let targetDir = tmp.appendingPathComponent("old-chat", isDirectory: true)
        try writeConversations([CoachConversation(title: "Digest", updatedAt: Date(), summary: summary, archived: true)],
                               to: targetDir)
        try writeConversations([CoachConversation(title: "Old chat", updatedAt: Date().addingTimeInterval(-400 * 86_400),
                                                  messages: [ChatMessage(role: .user, text: "hi")], summary: summary)],
                               to: tmp)
        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let defaults = try freshDefaults()
        defaults.set(30, forKey: CoachChatPrefs.keepDaysKey)
        XCTAssertEqual(CoachBackup.applyChats(payload, defaults: defaults, supportDirectory: targetDir), [])
        XCTAssertEqual(try readConversations(from: targetDir).map(\.title), ["Digest"])
    }

    func testAPrivateChatLeavesNoDigest() throws {
        try writeConversations([CoachConversation(title: "Secret", messages: [ChatMessage(role: .user, text: "hi")],
                                                  summary: "Private matter.", isPrivate: true)], to: tmp)
        XCTAssertTrue(CoachBackup.conversationDigests(supportDirectory: tmp).isEmpty)
    }

    func testNormalRetentionAndCapLimitsApplyToRestoredChats() throws {
        let now = Date()
        var chats: [CoachConversation] = []
        for idx in 0..<(CoachConversationStore.maxConversations + 5) {
            chats.append(CoachConversation(
                title: "Chat \(idx)",
                createdAt: now.addingTimeInterval(-Double(idx) * 60),
                updatedAt: now.addingTimeInterval(-Double(idx) * 60),
                messages: [ChatMessage(role: .user, text: "msg \(idx)")]
            ))
        }
        let oldPinned = CoachConversation(
            title: "Old pinned",
            createdAt: now.addingTimeInterval(-400 * 86_400),
            updatedAt: now.addingTimeInterval(-400 * 86_400),
            messages: [ChatMessage(role: .user, text: "pin me")],
            pinned: true
        )
        let oldUnpinned = CoachConversation(
            title: "Old unpinned",
            createdAt: now.addingTimeInterval(-400 * 86_400),
            updatedAt: now.addingTimeInterval(-400 * 86_400),
            messages: [ChatMessage(role: .user, text: "drop me")]
        )
        chats.append(oldPinned)
        chats.append(oldUnpinned)
        try writeConversations(chats, to: tmp)

        let payload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let defaults = try freshDefaults()
        defaults.set(30, forKey: CoachChatPrefs.keepDaysKey)
        let targetDir = tmp.appendingPathComponent("limits", isDirectory: true)
        CoachBackup.applyChats(payload, defaults: defaults, supportDirectory: targetDir)

        let restored = try readConversations(from: targetDir)
        XCTAssertEqual(restored.count, CoachConversationStore.maxConversations)
        XCTAssertTrue(restored.contains { $0.id == oldPinned.id }, "pinned chat survives keepDays and cap")
        XCTAssertFalse(restored.contains { $0.id == oldUnpinned.id }, "old unpinned chat is dropped by keepDays")
    }

    /// B0: `applyStagedRestoreIfPresent` applies `coach.json`'s `defaults` before `applyChats`, so a
    /// payload carrying a longer `keepDays` than the target device retains its old chats.
    func testStagedDefaultsApplyBeforeChatsSoLongerKeepDaysKeepsOldChats() throws {
        let oldChat = CoachConversation(
            title: "Old chat",
            updatedAt: Date().addingTimeInterval(-100 * 86_400),
            messages: [ChatMessage(role: .user, text: "keep me")]
        )
        try writeConversations([oldChat], to: tmp)
        let chatsPayload = try XCTUnwrap(CoachBackup.chatsSnapshot(supportDirectory: tmp))
        let coachPayload = try JSONSerialization.data(withJSONObject: [
            "v": CoachBackup.version,
            "defaults": [
                CoachChatPrefs.keepDaysKey: ["kind": "int", "value": 365]
            ]
        ])

        let targetDir = tmp.appendingPathComponent("staged-keep-days", isDirectory: true)
        CoachBackup.stage(coachPayload, supportDirectory: targetDir)
        CoachBackup.stageChats(chatsPayload, supportDirectory: targetDir)

        let target = try freshDefaults()
        target.set(30, forKey: CoachChatPrefs.keepDaysKey)
        XCTAssertTrue(CoachBackup.applyStagedRestoreIfPresent(defaults: target, supportDirectory: targetDir))

        XCTAssertEqual(target.integer(forKey: CoachChatPrefs.keepDaysKey), 365)
        XCTAssertEqual(try readConversations(from: targetDir).map(\.id), [oldChat.id])
    }
}
