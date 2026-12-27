import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The shared coach (`AICoachEngine`) for the Android screens (Android parity plan, Coach extraction): one engine
/// over the store the shadow session opened, driven by `CoreCall` operations. Kotlin keeps the settings screen
/// and the encrypted key store; it hands both in with `coach.configure` before the coach is used, and reads the
/// transcript back with `coach.state` while a reply streams.
@MainActor
enum CoreCoach {
    private static var engine: AICoachEngine?
    private static var engineData: CoreCoachData?
    private static var engineDeviceId: String?
    /// The host settings Kotlin last handed in with `coach.configure` (the profile, the stress lens, the energy,
    /// hydration and journal choices), its keys left out. A turn carries only its own arguments (`coach.send` is
    /// `{"text": ...}`, a brief `{}`), so the engine's data is read again with these underneath the call's own
    /// arguments: replacing them reset the wearer's settings to defaults from the second turn on.
    private static var hostArgs: [String: Any] = [:]
    /// What `hostArgs` never keeps: the provider key lives in the secret vault, the Hevy key in its credentials.
    private static let secretArgs: Set<String> = ["key", "hevyKey"]

    /// The settings for an operation: the configured host settings, overridden by any the call names itself.
    static func hostSettings(_ args: [String: Any]) -> CoreGoals.Settings {
        CoreGoalEnergy.settings(hostArgs.merging(args) { _, call in call })
    }

    /// The operations whose answer reads the wearer's days: every turn the coach starts or is asked for, and the
    /// reads that weigh a plan or a meal against them. Each of these reads the store again first (`engine`).
    static let freshDataOps: Set<String> = [
        "coach.send", "coach.sendPhoto", "coach.brief", "coach.regenerate", "coach.deeper", "coach.card",
        "coach.morning", "coach.morning.set", "coach.morning.confirmWake", "coach.morning.decide",
        "coach.plan.compare", "coach.messages.compose", "coach.foodLogCart", "coach.foodClassifyKept", "coach.foodCart",
    ]

    /// The engine for this store and strap, made on first use and kept for the process, so the transcript and a
    /// running reply survive between calls. Its data does not: on Apple `Repository` keeps its days current as
    /// data lands, and the one stand-in for that here is to read the store again before an operation that
    /// answers from it (`freshDataOps`), never while a reply is still streaming from the days it began with.
    private static func engine(reader: StoreReader, settings: CoreGoals.Settings,
                               fresh: Bool = false, now: Date = Date()) async -> AICoachEngine {
        if let engine, let engineData, engineDeviceId == reader.activeDeviceId {
            if fresh, !engine.sending { await engineData.reload(settings: settings, now: now) }
            return engine
        }
        let data = CoreCoachData(reader: reader, settings: settings, now: now)
        await data.load()
        let made = AICoachEngine(repo: data, memory: coachMemoryIndex())
        engine = made
        engineData = data
        engineDeviceId = reader.activeDeviceId
        return made
    }

    /// Test seam: the engine as an operation would get it, so a test can show it answers from the newest day.
    static func engineForTesting(reader: StoreReader, settings: CoreGoals.Settings, op: String,
                                 now: Date) async -> AICoachEngine {
        await engine(reader: reader, settings: settings, fresh: freshDataOps.contains(op), now: now)
    }

    static var engineSettingsForTesting: CoreGoals.Settings? { engineData?.currentSettings }

    /// Test seam: forget the process's engine, as a fresh process would start.
    static func resetForTesting() { engine = nil; engineData = nil; engineDeviceId = nil; hostArgs = [:] }

    static func run(_ op: String, args: [String: Any], reader: StoreReader) async -> String {
        await perform(op, args: args, reader: reader)
    }

    private static func perform(_ op: String, args: [String: Any], reader: StoreReader) async -> String {
        if op.hasPrefix("coach.chatgpt.") { return await chatGPT(op, args: args) }
        if op == "coach.configure" {
            hostArgs.merge(args.filter { !secretArgs.contains($0.key) }) { _, configured in configured }
        }
        // The swap sheet's comparison reads the wearer's own history through the engine (`planInputs`).
        if op == "coach.plan.compare" {
            let coach = await engine(reader: reader, settings: hostSettings(args), fresh: true)
            return CoreRead.json(await CorePlan.compare(coach, args: args))
        }
        // "Ask coach" on a Momentum row: the row's own words and figures as the card the chat starts from
        // (`MomentumCoachContext`), handed back to Kotlin for `coach.card`.
        if op == "coach.momentumContext" {
            guard let kind = MomentumKind(rawValue: args["kind"] as? String ?? "") else { return #"{"error":"kind"}"# }
            let progress = (args["progress"] as? NSNumber).map {
                MomentumProgress(fraction: $0.doubleValue, label: args["progressLabel"] as? String ?? "")
            }
            let message = MomentumMessage(kind: kind, tone: MomentumTone(rawValue: args["tone"] as? String ?? "") ?? .neutral,
                                          headline: args["headline"] as? String ?? "", detail: args["detail"] as? String ?? "",
                                          actionLine: args["actionLine"] as? String, progress: progress,
                                          deltaText: args["deltaText"] as? String)
            let card = MomentumCoachContext.card(message)
            return CoreRead.json(["title": card.title, "summary": card.summary])
        }
        // The coach's words under today's advice, while they still belong to it (`TodayAdviceWords`).
        if op == "coach.adviceWords" {
            guard let words = TodayAdviceWords.load(day: StoreReader.localDayKey(Date()), adviceKey: args["key"] as? String ?? "")
            else { return "{}" }
            return CoreRead.json(["text": words.text, "messageId": words.messageId])
        }
        // The plan book needs no engine: it is the shared store the coach's tools write into.
        if op.hasPrefix("coach.plan") { return CorePlan.run(op, args: args) }
        // The daily check-in needs no engine either: the learned wake time and its words.
        if op == "coach.today" { return CoreRead.json(await TodayCoachCard(reader: reader)) }
        if op == "coach.checkin" { return CoreRead.json(await CheckInState(reader: reader, fixedMinutes: args["fixedMinutes"] as? Int ?? 480)) }
        let coach = await engine(reader: reader, settings: hostSettings(args), fresh: freshDataOps.contains(op))
        if op == "coach.foodLogCart" {
            // A cart logged with the coach on: the one sequence iOS runs too (`FoodCartLog`), with the coach's
            // gap filling before the save when the wearer asked for it (`fillGaps`) and its classification after
            // the save, which runs on and is read on the page's next load.
            guard let lines = CoreFood.cartLines(args) else { return #"{"error":"invalid"}"# }
            let at = Date(timeIntervalSince1970: (args["at"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970)
            let meal = (args["meal"] as? String).flatMap(FoodLog.MealKind.init(rawValue:))
            let store = reader.store
            guard let logged = await FoodCartLog.log(lines, at: at, meal: meal, store: store,
                                                     coach: coach.foodCartLogCoach(store: store,
                                                                                   fillGaps: args["fillGaps"] as? Bool ?? false))
            else { return #"{"error":"invalid"}"# }
            return CoreRead.json(["entries": logged.entries.map(CoreFood.EntryWire.init)])
        }
        if op == "coach.foodClassifyKept" {
            // The wearer's own foods kept before the coach classified products, once each, a few per call
            // (`AICoachEngine.classifyingKeptFoods`). Answers how many were classified, so the screen knows to
            // work its notes out again.
            return CoreRead.json(["classified": await coach.classifyingKeptFoods(store: reader.store)])
        }
        if op == "coach.foodPhotos" { return CoreRead.json(["reads": coach.readsFoodPhotos]) }
        if op == "coach.foodCart" {
            // A described or photographed meal as cart lines (`CoachFoodLogging`); nothing is saved here.
            guard let result = await coach.foodCart(description: args["description"] as? String ?? "",
                                                    imageBase64: args["image"] as? String,
                                                    mimeType: args["mimeType"] as? String ?? "image/jpeg",
                                                    store: reader.store) else { return #"{"error":"noAnswer"}"# }
            struct Line: Encodable { var item: FoodItem; var grams: Double }
            struct Wire: Encodable { var lines: [Line]; var unmatched: [CoachFoodLogging.Guess] }
            return CoreRead.json(Wire(lines: result.lines.map { Line(item: $0.item, grams: $0.grams) }, unmatched: result.unmatched))
        }
        // The semantic memory (2026-12-12): status, model install and the runs WorkManager starts. Its own prefix, since
        // `coach.memory.*` are the remembered facts below (add, update, remove, ...), which a shared prefix swallowed.
        if op.hasPrefix("coach.semantic.") { return await CoreCoachMemory.run(op, args: args, coach: coach) }
        let id = (args["id"] as? String).flatMap(UUID.init(uuidString:))
        switch op {
        case "coach.models": return await models(coach, args)
        case "coach.configure":
            configure(coach, args)
            return CoreRead.json(["configured": coach.isConfigured])
        case "coach.journalCleanup":
            // Proposals for the imported wordings the journal does not know (`journalCleanupSuggestions`): the
            // stronger model, only the wordings leave the device, nothing applied before the wearer confirms.
            let wordings = args["wordings"] as? [String] ?? []
            guard let suggestions = await coach.journalCleanupSuggestions(for: wordings) else { return #"{"error":"none"}"# }
            return CoreRead.json(["suggestions": suggestions])
        case "coach.journalSuggest":
            // This week's add suggestions from the cheap model, built exactly as the iPhone's journal page builds
            // them: the wearer's own chat lines of the last 30 days (only to find named sensitive entries) and the
            // active goals' titles. No reply is an error and nothing is stored, so the next opening tries again.
            let lang = args["lang"] as? String ?? "en"
            let today = args["today"] as? String ?? StoreReader.localDayKey(Date())
            let since = Date().addingTimeInterval(-30 * 86_400)
            let chat = Array(coach.conversations.flatMap(\.messages)
                .filter { $0.role == .user && $0.date >= since }.suffix(200).map(\.text))
            let goals = CoachGoalStore.shared.goals.filter { $0.status == .active }.map(\.title)
            let mentioned = JournalSuggestions.mentioned(in: chat)
            let context = await JournalSuggestions.context(reader: reader, today: today, languageTag: lang, mentioned: mentioned)
            let names = mentioned.sorted().compactMap { JournalBehaviourNames.name($0, languageTag: "en") }
            let user = JournalSuggestions.prompt(context: context, goals: goals, chatMentions: names, languageTag: lang)
            guard let reply = await coach.cheapComplete(system: JournalSuggestions.system, user: user) else {
                return #"{"error":"none"}"#
            }
            return CoreRead.json(["suggestions": JournalSuggestions.parse(reply, context: context)])
        case "coach.journalAssistant":
            // An own entry from one sentence (`journalAssistantEntry`), or the catalogue entry it already is.
            switch await coach.journalAssistantEntry(for: args["sentence"] as? String ?? "") {
            case .own(let own)?: return CoreRead.json(CoreJournal.AssistantWire(own: own, catalogue: nil))
            case .catalogue(let id)?: return CoreRead.json(CoreJournal.AssistantWire(own: nil, catalogue: id))
            case nil: return #"{"error":"none"}"#
            }
        case "coach.send":
            let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !coach.sending else { return #"{"ok":false}"# }
            coach.startSend(text)
            return #"{"ok":true}"#
        case "coach.acceptsPhotos":
            // Log by photo, as iOS's Log sheet offers it: only while the coach is on and its provider reads images.
            return #"{"accepts":\#(CoachFeaturePrefs.isEnabled && coach.acceptsPhotos)}"#
        case "coach.sendPhoto":
            // One PNG with the question (`AICoachEngine.sendPhoto`): the photo travels with that request only.
            let image = args["image"] as? String ?? ""
            let question = (args["question"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !image.isEmpty, !question.isEmpty, coach.acceptsPhotos, !coach.sending else { return #"{"ok":false}"# }
            coach.startSendPhoto(image, question: question)
            return #"{"ok":true}"#
        case "coach.state":
            return CoreRead.json(State(coach))
        // The chat overhaul (COACH_CHAT_PLAN.md, part B), each op the engine call iOS makes.
        case "coach.rate":
            if let id { coach.rate(id, (args["value"] as? NSNumber)?.intValue) }
            return CoreRead.json(State(coach))
        case "coach.receipt.act":
            // Undo of what a reply wrote, or "Not true" on a suggestion it held back (`CoachWriteReceipt`).
            if let id, let receipt = (args["receipt"] as? String).flatMap(UUID.init(uuidString:)) {
                _ = await coach.actOnReceipt(receipt, in: id)
            }
            return CoreRead.json(State(coach))
        case "coach.letter.misfit":
            // "Doesn't fit" on a letter (`CoachLetterFeedback`): "set" true or false records or takes it back; without
            // "set" it only reads. Answers {"misfit": Bool, "shown": Bool, "words": {...}}; "shown" is false while the
            // coach is off, since nothing else reads the verdict.
            struct Misfit: Encodable { var misfit: Bool, shown: Bool, words: [String: String] }
            let words = ["ask": CoachLetterFeedback.askTitle, "marked": CoachLetterFeedback.markedTitle,
                         "note": CoachLetterFeedback.markedNote]
            guard let letter = args["id"] as? String, !letter.isEmpty, CoachFeaturePrefs.isEnabled else {
                return CoreRead.json(Misfit(misfit: false, shown: false, words: words))
            }
            if let on = args["set"] as? Bool, let kind = AppMessageKind(rawValue: args["kind"] as? String ?? "") {
                await CoachLetterFeedback.setDoesNotFit(on, messageId: letter, kind: kind, store: reader.store)
            }
            return CoreRead.json(Misfit(misfit: await CoachLetterFeedback.doesNotFit(messageId: letter, store: reader.store),
                                        shown: true, words: words))
        case "coach.version":
            if let id { coach.showVersion((args["index"] as? NSNumber)?.intValue ?? 0, of: id) }
            return CoreRead.json(State(coach))
        case "coach.editQuestion":
            let question = id.flatMap { coach.editQuestion($0) }
            return CoreRead.json(Reclaim(question: question, state: State(coach)))
        case "coach.newPrivate":
            coach.newPrivateConversation()
            return CoreRead.json(State(coach))
        case "coach.topic":
            coach.setTopic((args["topic"] as? String).flatMap(CoachChatTopic.init(rawValue:)))
            return CoreRead.json(State(coach))
        case "coach.chatVerbosity":
            coach.setChatVerbosity((args["verbosity"] as? String).flatMap(CoachVerbosity.init(rawValue:)))
            return CoreRead.json(State(coach))
        case "coach.enqueue":
            coach.enqueue(args["text"] as? String ?? "")
            return CoreRead.json(State(coach))
        case "coach.removeQueued":
            coach.removeQueued(at: (args["index"] as? NSNumber)?.intValue ?? -1)
            return CoreRead.json(State(coach))
        case "coach.sendChatPhoto":
            // A JPEG (base64) and the question; the picture is kept on the device for its bubble.
            guard let data = (args["image"] as? String).flatMap({ Data(base64Encoded: $0) }), coach.acceptsChatPhotos,
                  !coach.sending else { return #"{"ok":false}"# }
            let question = args["question"] as? String ?? ""
            coach.startSendChatPhoto(data, question: question)
            return #"{"ok":true}"#
        case "coach.sendVoice":
            // A 16 kHz mono WAV (base64) and what the phone understood while recording.
            guard let data = (args["wav"] as? String).flatMap({ Data(base64Encoded: $0) }), !coach.sending
            else { return #"{"ok":false}"# }
            let heard = args["transcript"] as? String ?? ""
            Task { await coach.sendVoiceMessage(wav: data, deviceTranscript: heard) }
            return #"{"ok":true}"#
        case "coach.exportChat":
            // One chat as Markdown, or every saved chat when no id is given (private chats never).
            let name = CoreCoachIdentity.load().name
            if let id, let convo = coach.conversations.first(where: { $0.id == id }) {
                return CoreRead.json(["text": convo.markdownExport(coachName: name)])
            }
            if args["all"] as? Bool == true { return CoreRead.json(["text": coach.exportAllConversations(coachName: name)]) }
            return CoreRead.json(["text": coach.activeConversation?.markdownExport(coachName: name) ?? ""])
        case "coach.chatPrefs":
            return CoreRead.json(ChatPrefs(coach))
        case "coach.chatPrefs.set":
            let defaults = UserDefaults.standard
            for key in [CoachChatPrefs.keepDaysKey, CoachChatPrefs.dailyLimitKey] {
                if let v = (args[key] as? NSNumber)?.intValue { defaults.set(v, forKey: key) }
            }
            for key in [CoachChatPrefs.sendAudioKey, CoachChatPrefs.autoReadAloudKey, CoachChatPrefs.showSuggestionsKey] {
                if let v = args[key] as? Bool { defaults.set(v, forKey: key) }
            }
            for key in [CoachChatPrefs.voiceIdentifierKey, CoachChatPrefs.replyLanguageKey] {
                if let v = args[key] as? String {
                    if v.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(v, forKey: key) }
                }
            }
            return CoreRead.json(ChatPrefs(coach))
        case "coach.notes":
            // The coach's own notes of the last days for the new design's Today rail, as `ForgeTodayView` gathers
            // them: every message the coach started, split into kicker, headline and body by `ForgeTimeline.splitNote`,
            // with what the wearer asked after it and the answer, until the coach speaks up on its own again.
            struct FollowUp: Encodable { var question: String, answer: String }
            struct Note: Encodable {
                var id: String, date: Double, origin: String, kicker: String?, headline: String, body: String
                var workoutId: String?, basis: String?, replies: [String], followUps: [FollowUp]
                /// What the coach read, as the "Why" sheet lists it: the tools it called and the local context it used.
                var read: [String]
            }
            let cutoff = Date().addingTimeInterval(-Double((args["days"] as? NSNumber)?.intValue ?? 3) * 86_400)
            var notes: [Note] = []
            for conversation in coach.conversations {
                let thread = conversation.messages
                for (index, m) in thread.enumerated() where m.role == .assistant && m.origin.isCoachInitiated && m.date >= cutoff {
                    var followUps: [FollowUp] = []
                    var j = index + 1
                    while j < thread.count, !(thread[j].role == .assistant && thread[j].origin.isCoachInitiated) {
                        if thread[j].role == .user, j + 1 < thread.count, thread[j + 1].role == .assistant {
                            followUps.append(FollowUp(question: thread[j].text, answer: thread[j + 1].text)); j += 2
                        } else { j += 1 }
                    }
                    let split = ForgeTimeline.splitNote(m.text)
                    notes.append(Note(id: m.id.uuidString, date: m.date.timeIntervalSince1970, origin: m.origin.rawValue,
                                      kicker: split.kicker, headline: split.headline, body: split.body, workoutId: m.workoutId,
                                      basis: m.basis, replies: m.replies, followUps: followUps,
                                      read: {
                                          var seen = Set<String>()
                                          return (m.toolsUsed.map {
                                              $0.replacingOccurrences(of: "get_", with: "").replacingOccurrences(of: "_", with: " ")
                                          } + m.localContextUsed.map(\.rawValue)).filter { seen.insert($0).inserted }
                                      }()))
                }
            }
            struct Out: Encodable { var notes: [Note] }
            return CoreRead.json(Out(notes: notes.sorted { $0.date > $1.date }))
        case "coach.goalTip":
            // The coach's tip on a long-term goal's page (`LongTermGoalTipCard`): the tip kept for today, or with
            // `generate` a new one when that is due, which blocks for one cheap call. Without the coach, a connection
            // or the Data access the figures need it answers nothing, and the page shows no card.
            guard let id = (args["goalId"] as? String).flatMap(UUID.init(uuidString:)),
                  let found = try? await CoreLongTermGoals.reading(reader: reader, settings: hostSettings(args), id: id),
                  LongTermGoalTipStore.allowed(found.reading, coach: coach) else { return "{}" }
            let tips = LongTermGoalTipStore.shared
            if args["generate"] as? Bool == true {
                await tips.refreshIfNeeded(goal: found.goal, reading: found.reading, coach: coach)
            }
            guard let tip = tips.current(for: id, state: found.reading.state?.rawValue ?? "none") else { return "{}" }
            let card = LongTermGoalTipStore.cardContext(goal: found.goal, reading: found.reading)
            struct Tip: Encodable { let text, heading, action, title, summary: String; let suggestions: [String] }
            return CoreRead.json(Tip(text: tip.text, heading: String(localized: "Coach tip"),
                                     action: String(localized: "Ask the coach about this goal"),
                                     title: card.title, summary: card.summary, suggestions: card.suggestions))
        case "coach.momentumWords":
            // The day's Momentum rows in the coach's words (`MomentumWords`), as Today does on iOS after its notes.
            // Blocking for the length of one cheap call; the screen reads the feed again when this wrote.
            return CoreRead.json(["wrote": await coach.wordMomentumIfNeeded()])
        case "coach.messages.compose":
            // The coach's own message for the messages page (`CoachMessagePlan`, plan C), at most once a day and five a
            // week; null when none is due. Kotlin posts it to the list and notifies only when `mayNotify`.
            guard let draft = await coach.composeCoachMessageIfDue() else { return "null" }
            struct Wire: Encodable { let kind: String, id: String, title: String, body: String, mayNotify: Bool }
            return CoreRead.json(Wire(kind: draft.kind.rawValue, id: draft.id, title: draft.title, body: draft.body,
                                      mayNotify: draft.mayNotify))
        case "coach.messages.open":
            // A tap on a coach message: a new chat opening with it and what it rests on; `accepted` takes a plan offer.
            return CoreRead.json(["ok": coach.openCoachMessage(id: args["messageId"] as? String ?? "",
                                                               accepted: args["accepted"] as? Bool ?? false)])
        case "coach.yourData":
            // "Your data" (`YourDataView`): every way data can leave, from `DataExits`, with the coach's own state.
            return CoreRead.json(CoreYourData.output(args, coach: coach))
        case "coach.toolsActive":
            // Whether the provider takes tools (`toolCallingActive`): the planner's "Tell the coach about you" waits on it,
            // since only a tool call (`propose_strength_plan`) can fill the cards.
            return CoreRead.json(["ok": coach.toolCallingActive])
        case "coach.openingTurns":
            // On opening the chat, as iOS's CoachView does: the morning brief, then a proactive nudge, a goal look-back
            // and the weekly review, each with its own lock and real-signal gate, and at most one speaks per open.
            guard coach.isConfigured, coach.dataConsent, !coach.sending else { return CoreRead.json(["spoke": false]) }
            if await coach.startBriefIfNeeded() { return CoreRead.json(["spoke": true]) }
            if await coach.runProactiveNudgeIfNeeded() { return CoreRead.json(["spoke": true]) }
            if await coach.runGoalReviewIfNeeded() { return CoreRead.json(["spoke": true]) }
            return CoreRead.json(["spoke": await coach.runWeeklyReviewIfNeeded()])
        case "coach.canChat":
            return CoreRead.json(["ok": coach.canChat])
        case "coach.letter.canWrite":
            return CoreRead.json(["ok": coach.canWriteLetter])
        case "coach.letter.write":
            // The coach's own words for a letter (`AICoachEngine.writeLetter`), or null; one cheap model call.
            guard let kind = AppMessageKind(rawValue: args["kind"] as? String ?? "") else { return "null" }
            guard let text = await coach.writeLetter(kind: kind, id: args["id"] as? String ?? "",
                                                     body: args["body"] as? String ?? "") else { return "null" }
            return CoreRead.json(["text": text])
        case "coach.dailyLetter":
            // The morning or evening letter due now (`dailyLetterIfDue`), written but not yet posted; `draft` null
            // when none is due or the coach could not write. The inbox handed in is only read for the last letters.
            let inbox = AppMessageInbox.decode(args["inbox"] as? String)
            CoachTonightSleep.wakeTomorrow = (args["wakeTomorrow"] as? NSNumber)?.intValue
            // The profile's name lives in Android's own preferences; the letter calls the wearer by it.
            if let name = args["name"] as? String {
                UserDefaults.standard.set(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)),
                                          forKey: CoachDailyLetters.nameKey)
            }
            let now = Date()
            let start = (args["eveningStart"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                ?? Calendar.current.date(bySettingHour: ForgeCoachNotes.eveningStartHour, minute: 0, second: 0, of: now)
                ?? now
            guard let draft = await coach.dailyLetterIfDue(now: now, eveningStart: start,
                                                          quiet: args["quiet"] as? Bool ?? ForgeCoachNotes.isQuiet(now),
                                                          previous: inbox.recentDailyLetters()) else {
                return #"{"draft":null}"#
            }
            guard let data = try? JSONEncoder().encode(draft) else { return #"{"draft":null}"# }
            return CoreStudio.object(["draft": String(decoding: data, as: UTF8.self)])
        case "coach.dailyLetter.post":
            // Posted into the inbox as it is now, not the one the letter was written from: the model call takes
            // long enough for other messages and read marks to change it.
            guard let raw = args["draft"] as? String,
                  let draft = try? JSONDecoder().decode(CoachDailyLetters.Draft.self, from: Data(raw.utf8)) else {
                return #"{"draft":null}"#
            }
            var current = AppMessageInbox.decode(args["inbox"] as? String)
            let isNew = current.postDailyLetter(draft, now: Int(Date().timeIntervalSince1970))
            return CoreStudio.object(["inbox": current.encoded(), "draft": [
                "kind": draft.kind.messageKind.rawValue, "id": draft.id, "title": draft.title,
                "headline": draft.headline, "isNew": isNew,
                "notify": CoachDailyLetters.isEnabled(draft.kind)] as [String: Any]])
        case "coach.letters":
            // The daily letters' switches, for Android's wind-down reminder and its scheduled brief, which step aside.
            return CoreRead.json(["morning": CoachDailyLetters.isEnabled(.morning),
                                  "evening": CoachDailyLetters.isEnabled(.evening)])
        case "coach.letter.open":
            // "Talk about it" under a letter: a new chat that opens with it.
            coach.openLetter(title: args["title"] as? String ?? "", text: args["text"] as? String ?? "")
            return CoreRead.json(["ok": true])
        case "coach.messages.answer":
            // "Annoying" or "not true" on a coach message (`CoachMessagePlan.Feedback`).
            guard let feedback = CoachMessagePlan.Feedback(rawValue: args["feedback"] as? String ?? "") else {
                return #"{"error":"feedback"}"#
            }
            coach.answerCoachMessage(id: args["messageId"] as? String ?? "", feedback: feedback)
            return #"{"ok":true}"#
        case "coach.unseen":
            // The dot on the floating button (`hasUnseenCoachMessage`): a message the coach started, not yet seen.
            return CoreRead.json(["unseen": coach.hasUnseenCoachMessage])
        case "coach.seen":
            coach.markCoachMessagesSeen()
            return CoreRead.json(["unseen": false])
        case "coach.new":
            coach.newConversation()
            return CoreRead.json(State(coach))
        case "coach.stop":
            coach.stop()
            return CoreRead.json(State(coach))
        case "coach.brief":
            // The morning brief as iOS writes it in the background (`generateBriefText`): appended to the chat
            // as the day's brief, and returned for the notification and the widget.
            let text = await coach.generateBriefText()
            return CoreRead.json(["text": text ?? ""])
        case "coach.morning", "coach.morning.set", "coach.morning.confirmWake", "coach.morning.decide":
            return CoreRead.json(await morning(op, coach, args))
        case "coach.regenerate":
            coach.regenerate()
            return CoreRead.json(State(coach))
        case "coach.deeper":
            coach.regenerateDeeply()
            return CoreRead.json(State(coach))
        case "coach.reclaim":
            // "Edit and ask again": the last question back into the composer, its exchange removed.
            let question = coach.reclaimLastQuestion()
            return CoreRead.json(Reclaim(question: question, state: State(coach)))
        case "coach.conversations":
            return CoreRead.json(Conversations(coach))
        case "coach.switch":
            if let id { coach.switchTo(id) }
            return CoreRead.json(Conversations(coach))
        case "coach.rename":
            if let id { coach.renameConversation(id, to: args["title"] as? String ?? "") }
            return CoreRead.json(Conversations(coach))
        case "coach.delete":
            if let id { coach.deleteConversation(id) }
            return CoreRead.json(Conversations(coach))
        case "coach.archive":
            if let id { coach.setArchived(id, args["value"] as? Bool ?? true) }
            return CoreRead.json(Conversations(coach))
        case "coach.pin":
            if let id { coach.setPinned(id, args["value"] as? Bool ?? true) }
            return CoreRead.json(Conversations(coach))
        case "coach.settings":
            return CoreRead.json(SettingsState(coach))
        case "coach.settings.set":
            if let raw = args["persona"] as? String, let v = CoachPersona(rawValue: raw) { coach.persona = v }
            if let raw = args["verbosity"] as? String, let v = CoachVerbosity(rawValue: raw) { coach.verbosity = v }
            if let raw = args["proactive"] as? String, let v = ProactiveLevel(rawValue: raw) { coach.proactiveLevel = v }
            if let v = args["emoji"] as? Bool { coach.allowEmoji = v }
            if let v = args["autoSummarize"] as? Bool { coach.autoSummarize = v }
            if let v = args["memoryModel"] as? String { coach.memoryModel = v }
            if let v = args["cardModel"] as? String { coach.cardModel = v }
            if let v = args["deepModel"] as? String { coach.deepModel = v }
            if let v = args["studioReview"] as? Bool { UserDefaults.standard.set(v, forKey: StudioCoachReview.settingKey) }
            // The daily letters (2026-12-12): each on its own switch, the morning one never before its time.
            if let v = args["morningLetter"] as? Bool { UserDefaults.standard.set(v, forKey: CoachDailyLetters.Kind.morning.enabledKey) }
            if let v = args["eveningLetter"] as? Bool { UserDefaults.standard.set(v, forKey: CoachDailyLetters.Kind.evening.enabledKey) }
            if let v = args["letterLength"] as? String, CoachDailyLetters.Length(rawValue: v) != nil {
                UserDefaults.standard.set(v, forKey: CoachDailyLetters.lengthKey)
            }
            if let v = (args["letterEarliest"] as? NSNumber)?.intValue {
                UserDefaults.standard.set(min(max(v, 0), 24 * 60 - 1), forKey: CoachDailyLetters.earliestKey)
            }
            // A quick preset writes its bundle where each control reads it (`CoachPreset.apply`); the voice
            // lives in the identity the core stores.
            if let raw = args["preset"] as? String, let preset = CoachPreset(rawValue: raw) {
                let v = preset.values
                coach.persona = v.persona
                coach.allowEmoji = v.allowEmoji
                coach.proactiveLevel = v.proactiveLevel
                coach.verbosity = v.verbosity
                var identity = CoreCoachIdentity.load()
                identity.voice = v.voice
                CoreCoachIdentity.save(identity)
            }
            if let raw = args["accessMode"] as? String, let mode = CoachDataAccessMode(rawValue: raw),
               let purposes = mode.purposes {
                coach.toolConsent.enabled = purposes
            }
            if let raw = args["purpose"] as? String, let purpose = CoachPurpose(rawValue: raw), let on = args["on"] as? Bool {
                if on { coach.toolConsent.enabled.insert(purpose) } else { coach.toolConsent.enabled.remove(purpose) }
            }
            return CoreRead.json(SettingsState(coach))
        case "coach.memory", "coach.memory.add", "coach.memory.update", "coach.memory.remove", "coach.memory.expire",
             "coach.memory.unexpire", "coach.memory.clear", "coach.memory.confirm":
            let memory = CoachMemory.shared
            let id = (args["id"] as? String).flatMap(UUID.init(uuidString:))
            switch op {
            case "coach.memory.add":
                let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let category = (args["category"] as? String).flatMap(CoachMemory.Category.init(rawValue:)) ?? .other
                if !text.isEmpty { _ = memory.add(text, category: category, confirmedByUser: true) }
            case "coach.memory.update":
                if let id, let text = args["text"] as? String { _ = memory.update(id, text: text, confirmedByUser: true) }
            case "coach.memory.remove": if let id { memory.remove(id) }
            case "coach.memory.expire": if let id { memory.setValidUntil(id, Date()) }
            case "coach.memory.unexpire": if let id { memory.setValidUntil(id, nil) }
            case "coach.memory.clear": memory.clearAll()
            case "coach.memory.confirm": if let id { memory.confirm(id) }
            default: break
            }
            return CoreRead.json(MemoryState(memory))
        case "coach.prompt", "coach.prompt.set":
            // The coach instructions the editor shows and changes (`customSystemPrompt`); blank restores the default.
            if op == "coach.prompt.set", let prompt = args["prompt"] as? String { coach.customSystemPrompt = prompt }
            return CoreRead.json(["prompt": coach.customSystemPrompt, "custom": coach.hasCustomSystemPrompt ? "1" : ""])
        case "coach.card":
            // "Ask coach" on a Today metric (`TodayView`'s card context): a short read on the card model, then the
            // card's follow-ups. The read runs in the background; the chat follows it through `coach.state`.
            let title = args["title"] as? String ?? ""
            coach.openedFromCard(CoachCardContext(
                title: title, summary: args["summary"] as? String ?? "",
                suggestions: (args["suggestions"] as? [String]) ??
                             [String(localized: "What does this mean for me?"),
                              String(localized: "Is this good, or something to watch?")]))
            Task { @MainActor in await coach.runCardAnalysisIfNeeded() }
            return #"{"ok":true}"#
        case "coach.page":
            // A main page's header button (`CoachEntryPage`, owner 2026-11-21): the page and its day ride the coming
            // questions, its suggestions show as chips. Kotlin hands in the suggestions in the app's language.
            // Without a kind the sheet closed: the page no longer frames the next question.
            guard let kind = CoachEntryPage.Kind(rawValue: args["kind"] as? String ?? "") else {
                coach.clearEntryPage()
                return #"{"ok":true}"#
            }
            coach.openedFromPage(CoachEntryPage(kind: kind, day: args["day"] as? String,
                                                suggestions: args["suggestions"] as? [String] ?? []))
            return #"{"ok":true}"#
        case "coach.card.allowed":
            // Whether a metric card may offer "Ask coach": iOS hides the card buttons when the Data access
            // purposes a card read draws on are off (`CoachCardContext.isAllowed`); the read would stop silently.
            // Data access itself is Kotlin's to check (`AiKeyStore.readConsent`), which hands it in on configure.
            return CoreRead.json(["allowed": CoachCardContext(title: "", summary: "").isAllowed(by: coach.toolConsent)])
        case "coach.test":
            // "Test connection" (`connectionTestRow`): the coach's own wire format, no health data read.
            await coach.testConnection()
            let line: String
            var ok = false
            switch coach.connectionTest {
            case .ok(let model): line = String(localized: "Works — \(model) replied."); ok = true
            case .failed(let message): line = message
            default: line = ""
            }
            return CoreRead.json(["ok": ok ? "1" : "", "line": line])
        case "coach.info", "coach.info.ack":
            // The first-use note and "How Coach works" (`CoachFirstUseSheet`, `CoachInfoView`).
            if op == "coach.info.ack" { UserDefaults.standard.set(true, forKey: CoachInfoState.acknowledgedKey) }
            return CoreRead.json(CoachInfoState(coach))
        case "coach.identity":
            return CoreRead.json(IdentityState(CoreCoachIdentity.load()))
        case "coach.identity.set":
            var identity = CoreCoachIdentity.load()
            if let raw = args["preset"] as? String {
                identity = raw == "marv" ? CoachIdentity.marv : CoachIdentity.svea
            }
            if let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                identity.name = name
            }
            if let raw = args["voice"] as? String, let voice = CoachVoice(rawValue: raw) { identity.voice = voice }
            if let kind = args["avatarKind"] as? String, let value = args["avatarValue"] as? String {
                switch kind {
                case "preset": identity.avatar = .preset(value)
                case "bundled": identity.avatar = .bundled(value)
                case "photo": identity.avatar = .photo(value)
                default: break
                }
            }
            CoreCoachIdentity.save(identity)
            return CoreRead.json(IdentityState(identity))
        default:
            return #"{"error":"unknownOp"}"#
        }
    }

    /// Whether `json` is a sign-in fresher than the one this process holds. Every sign-in and refresh on Android
    /// runs in here, so Kotlin's copy can only equal the stored one or trail it; the expiry tells which. The issued
    /// client id belongs to the installation, not the account, so it says nothing about which is newer.
    private static func chatGPTCredentialIsNewer(_ json: String) -> Bool {
        guard let incoming = ChatGPTSignIn.Credential.from(json: json) else { return false }
        guard let stored = ChatGPTAccount.stored else { return true }
        return incoming.expiresAt > stored.expiresAt
    }

    /// Sign in with ChatGPT for the Android screens. Kotlin runs the loopback listener and the Custom Tab;
    /// everything that checks or stores the sign-in happens here (`ChatGPTLoginFlow`, `ChatGPTAccount`).
    ///  - `coach.chatgpt.begin {port}` → `{url}` for the Custom Tab.
    ///  - `coach.chatgpt.isCallback {target}` → whether a loopback request is the callback.
    ///  - `coach.chatgpt.finish {target}` → the outcome, the page to answer the browser with, and the credential.
    ///  - `coach.chatgpt.cancel`, `coach.chatgpt.signOut`, `coach.chatgpt.account`.
    ///  - `coach.chatgpt.credential` → `{revision, credential}`: Kotlin keeps its encrypted copy in step with this
    ///    process's sign-in, a rotated refresh token or a sign-in OpenAI ended included (`ChatGPTAccount.revision`).
    private static func chatGPT(_ op: String, args: [String: Any]) async -> String {
        struct Finish: Encodable {
            var outcome: String
            var message: String
            var page: String
        }
        switch op {
        case "coach.chatgpt.begin":
            let port = (args["port"] as? NSNumber)?.intValue ?? 0
            guard port > 0 else { return #"{"error":"port"}"# }
            return CoreRead.json(["url": ChatGPTLoginFlow.begin(port: port).absoluteString])
        case "coach.chatgpt.isCallback":
            return CoreRead.json(["callback": ChatGPTLoginFlow.isCallback(args["target"] as? String ?? "")])
        case "coach.chatgpt.finish":
            let outcome = await ChatGPTLoginFlow.finish(requestTarget: args["target"] as? String ?? "",
                                                        session: .shared)
            let page = ChatGPTLoginFlow.callbackPage(outcome)
            switch outcome {
            case .signedIn(let label):
                return CoreRead.json(Finish(outcome: "signedIn", message: label, page: page))
            case .cancelled:
                return CoreRead.json(Finish(outcome: "cancelled", message: "", page: page))
            case .failed(let why):
                return CoreRead.json(Finish(outcome: "failed", message: why, page: page))
            }
        case "coach.chatgpt.cancel":
            ChatGPTLoginFlow.cancel()
            return "{}"
        case "coach.chatgpt.signOut":
            await ChatGPTAccount.signOut(session: .shared)
            return "{}"
        case "coach.chatgpt.account":
            // Android passes its stored copy, since the core holds none until `configure` ran in this process.
            let credential = (args["credential"] as? String).flatMap(ChatGPTSignIn.Credential.from(json:))
                ?? ChatGPTAccount.stored
            return CoreRead.json(["account": credential?.accountLabel ?? ""])
        case "coach.chatgpt.credential":
            struct Credential: Encodable { var revision: Int; var credential: String }
            return CoreRead.json(Credential(revision: ChatGPTAccount.revision,
                                            credential: AIKeyStore.read(owner: ChatGPTAccount.owner) ?? ""))
        default:
            return #"{"error":"unknownOp"}"#
        }
    }

    private struct ModelState: Encodable {
        let models: [String]
        let selected: String
        let additions: [String]
        let recommended: String?
        let daily: Bool
        let follow: Bool
    }

    private enum ModelAction: String {
        case check, signedIn, refresh, reset, daily, follow, dismiss, select
    }

    private static func models(_ coach: AICoachEngine, _ args: [String: Any]) async -> String {
        guard let provider = (args["provider"] as? String).flatMap(AIProvider.init(rawValue:)),
              let action = (args["action"] as? String).flatMap(ModelAction.init(rawValue:)),
              action != .signedIn || provider == .chatGPT else {
            return CoreRead.json(["error": AICoachError.decode.localizedDescription])
        }
        let enabled = args["value"] as? Bool == true
        if [.check, .signedIn, .refresh, .reset, .daily].contains(action) {
            guard args["key"] is String else { return CoreRead.json(["error": AICoachError.noKey.localizedDescription]) }
            configure(coach, args)
        } else if coach.provider != provider {
            coach.provider = provider
        }
        switch action {
        case .check: await coach.checkModelsIfDue()
        case .signedIn: await coach.chatGPTSignedIn()
        case .refresh: await coach.refreshModels()
        case .reset: coach.resetCatalogue(connected: enabled)
        case .daily:
            coach.checkDaily = enabled
            if enabled { await coach.checkModelsIfDue() }
        case .follow: coach.followRecommended = enabled
        case .dismiss: coach.dismissNewModels()
        case .select: coach.setCustomModel(args["model"] as? String ?? "")
        }
        guard coach.provider == provider else { return "{}" }
        if (action == .refresh || action == .signedIn), let error = coach.errorText {
            return CoreRead.json([coach.lastError == .badKey ? "badKey" : "error": error])
        }
        let state = coach.catalogue
        return CoreRead.json(ModelState(models: coach.availableModels, selected: coach.model,
                                        additions: state.additions, recommended: state.recommended,
                                        daily: state.daily, follow: state.follow))
    }

    /// The Android settings in the engine's terms. The key goes to the in-memory secret vault for this process,
    /// owned by the selected provider, so `isConfigured` reads it as Apple's Keychain key.
    private static func configure(_ coach: AICoachEngine, _ args: [String: Any]) {
        // Android's own master switch (`NoopPrefs.coachEnabled`) in the place the engine checks it.
        if let enabled = args["enabled"] as? Bool {
            UserDefaults.standard.set(enabled, forKey: CoachFeaturePrefs.enabledKey)
        }
        if let raw = args["provider"] as? String, let provider = AIProvider(rawValue: raw), coach.provider != provider {
            coach.provider = provider
        }
        if let id = args["model"] as? String, !id.isEmpty || coach.provider.requiresModelChoice {
            let model = coach.provider.restoredModel(id) ?? ""
            if coach.model != model { coach.model = model }
        }
        if let consent = args["consent"] as? Bool, coach.dataConsent != consent { coach.dataConsent = consent }
        if let url = args["customBaseUrl"] as? String, coach.customBaseURL != url { coach.customBaseURL = url }
        if let raw = args["customAuthHeader"] as? String, let header = CustomAIAuthHeader(rawValue: raw),
           coach.customAuthHeader != header {
            coach.customAuthHeader = header
        }
        if let connected = args["customConnected"] as? Bool, coach.customConnected != connected {
            coach.customConnected = connected
        }
        let key = args["key"] as? String ?? ""
        // Per provider on both platforms now: an empty key forgets THIS provider's, and the others keep
        // theirs, rather than every key sharing one slot where saving one destroyed the last.
        if coach.provider == .chatGPT, !key.isEmpty, !chatGPTCredentialIsNewer(key) {
            // The sign-in rotates its refresh token in here; Kotlin's copy can trail it by one refresh, and sending
            // the older refresh token again would end the sign-in.
        } else if key.isEmpty {
            AIKeyStore.clear(owner: coach.provider.rawValue)
        } else {
            AIKeyStore.save(key, owner: coach.provider.rawValue)
        }
        // The Hevy key Android keeps in its own secure store, so the coach's Hevy tools see a connection as on iOS.
        if let hevy = args["hevyKey"] as? String {
            if hevy.isEmpty { HevyCredentials.clear() } else { HevyCredentials.save(hevy) }
        }
        // The joint-pain reports Android keeps, where the shared coach reads them, so a wearer's reports from
        // before the core kept its own copy (or restored from a backup) reach the coach too.
        if let reports = args["jointPainReports"] as? String { CoreJointPain.adopt(reports) }
    }

    /// "Edit and ask again": the question taken back, and the chat after its exchange was removed.
    struct Reclaim: Encodable {
        var question: String?
        var state: State
    }

    /// What the chat screen draws: the active conversation's turns, whether a reply is streaming, and the error.
    struct State: Encodable {
        struct Point: Encodable { var date: Double, value: Double }
        struct Chart: Encodable { var title: String, kind: String, points: [Point], lo: Double, hi: Double }
        struct Row: Encodable { var label: String, value: String }
        struct Card: Encodable { var kind: String, title: String, value: String, caption: String?, rows: [Row], tint: String }
        struct Message: Encodable {
            var id: String, role: String, text: String
            var date: Double = 0
            /// "Your daily brief — the coach got in touch" and the like, for a message the coach started.
            var gotInTouch: String?
            /// The evidence chain: its header and the name of each source the reply read.
            var evidenceHeader: String?
            var evidence: [String] = []
            var chart: Chart?
            var card: Card?
            /// The memory receipt (`memoryReceipt`): what this reply saved, looked up by id so a forgotten
            /// fact drops out and an edited one shows its new text.
            var saved: [Saved] = []
            /// "Show me": the help topic the reply's marker names (`HelpCatalog.split`), whose target the chat opens.
            var showMe: CoreHelp.Row?
            /// Thumbs (1 or -1), the shown version and how many there are, and the files of a photo or voice message.
            var rating: Int?
            var versionIndex: Int?
            var versionCount = 0
            var photoPath: String?
            var voicePath: String?
            var voiceOnDevice = false
            /// What the reply wrote or held back, each with its one control (`CoachWriteReceipt`).
            var receipts: [Receipt] = []
        }
        struct Saved: Encodable { var id: String, line: String, text: String, confirmed: Bool }
        /// One write receipt: its line, its control's title, and once acted on the line that says so.
        struct Receipt: Encodable {
            var id: String, line: String, action: String, undone: Bool, undoneLine: String
            /// A suggestion held back rather than a write: drawn with a pause sign.
            var held: Bool
        }
        /// What leaves the device, said in the composer while it is about to leave (`CoachSendingText`).
        var sendingHints: [String: String] = [:]
        /// The receipt's controls, worded by the iOS catalogue: confirm, edit, forget and the edit dialog's title.
        var receiptLabels = ["confirm": "That's right".localizedCatalogValue, "edit": "Edit".localizedCatalogValue,
                             "forget": "Forget".localizedCatalogValue, "editTitle": "Edit fact".localizedCatalogValue,
                             "cancel": "Cancel".localizedCatalogValue, "save": "Save".localizedCatalogValue]
        var messages: [Message]
        var sending: Bool
        var error: String?
        var configured: Bool
        /// The coach's name, as the iOS chat header and greeting show it (the default identity on Android).
        var name = CoreCoachIdentity.load().name

        /// "reauthenticate", "retry" or "none", from the typed error behind `error`, and how long a retry waits.
        var recovery: String?
        var retryAfter: Int?
        var canDeepen = false
        /// Plan suggestions waiting for the wearer's answer: the dot on the header's plan button and its label.
        var planWaiting = 0
        var planLabel = ""
        /// Off: the chat keeps the iOS hint that answers are generic, with its way to the settings.
        var dataConsent = true
        var consentOff = "Data access is off — Coach can't see your numbers.".localizedCatalogValue
        var turnOn = "Turn on".localizedCatalogValue
        /// The follow-ups the engine offers right after a card read, ahead of the general set.
        var cardSuggestions: [String] = []
        /// The action row under the last reply (`actionRow`).
        var actionLabels = ["breathe": "Breathe".localizedCatalogValue, "live": "Live Session".localizedCatalogValue,
                            "schedule": "Schedule a session".localizedCatalogValue]
        var showMeLabel = String(localized: "Show me")
        @MainActor init(_ coach: AICoachEngine) {
            messages = coach.messages.map { m in
                // The marker never reaches the screen; the topic it names becomes the reply's "Show me".
                let shown = m.role == .assistant ? HelpCatalog.split(m.text) : (text: m.text, topic: nil)
                var out = Message(id: m.id.uuidString, role: m.role.rawValue, text: shown.text)
                out.showMe = shown.topic.flatMap { $0.target == nil ? nil : CoreHelp.row($0) }
                out.date = m.date.timeIntervalSince1970
                out.rating = m.rating
                out.versionIndex = m.shownVersionIndex
                out.versionCount = m.versions.count
                out.photoPath = m.photoFile.map { CoachChatAttachments.url($0).path }
                out.voicePath = m.voiceFile.map { CoachChatAttachments.url($0).path }
                out.voiceOnDevice = m.voiceOnDevice
                out.gotInTouch = m.origin.gotInTouchLine?.localizedCatalogValue
                let tools = ChatMessage.uniqueTools(from: m.toolsUsed)
                if !tools.isEmpty {
                    out.evidenceHeader = String(localized: "Grounded in \(tools.count) of your data sources")
                    out.evidence = tools.map { $0.evidenceTitle.localizedCatalogValue }
                }
                out.receipts = m.receipts.map { r in
                    Receipt(id: r.id.uuidString, line: CoachReceiptText.line(r), action: CoachReceiptText.actionTitle(r),
                            undone: r.isClosed, undoneLine: CoachReceiptText.undoneLine(r), held: r.kind == .heldBack)
                }
                out.saved = m.memoryWrites.compactMap { id in CoachMemory.shared.facts.first(where: { $0.id == id }) }.map { f in
                    Saved(id: f.id.uuidString,
                          line: f.verification == .pendingConfirmation
                              ? String(localized: "Saved, pending your confirmation: \(f.text)")
                              : String(localized: "Saved to memory: \(f.text)"),
                          text: f.text, confirmed: f.verification == .confirmed)
                }
                if let chart = coach.chartsByMessage[m.id] {
                    out.chart = Chart(title: chart.title, kind: chart.kind.rawValue,
                                      points: chart.values.map { Point(date: $0.date.timeIntervalSince1970, value: $0.value) },
                                      lo: chart.valueRange.lowerBound, hi: chart.valueRange.upperBound)
                }
                if let card = coach.cardsByMessage[m.id] {
                    out.card = Card(kind: card.kind.rawValue, title: card.title, value: card.value, caption: card.caption,
                                    rows: card.rows.map { Row(label: $0.label, value: $0.value) }, tint: card.tintName)
                }
                return out
            }
            if let r = coach.lastError?.recovery {
                switch r {
                case .reauthenticate: recovery = "reauthenticate"
                case .retry(let after): recovery = "retry"; retryAfter = after
                case AICoachError.Recovery.none: recovery = "none"
                }
            }
            sendingHints = ["photo": CoachSendingText.photo(coach.provider),
                            "voiceMessage": CoachSendingText.voiceMessage(coach.provider),
                            "dictation": CoachSendingText.dictation]
            canDeepen = coach.hasDeepAnalysisModel
            planWaiting = CoachPlanStore.shared.pending.count
            planLabel = planWaiting == 0 ? "Your plan".localizedCatalogValue
                : String(localized: "Your plan, \(planWaiting) waiting for your decision")
            dataConsent = coach.dataConsent
            cardSuggestions = coach.cardSuggestions
            sending = coach.sending
            error = coach.errorText
            configured = coach.isConfigured
            queued = coach.queuedQuestions.map(\.text)
            transcribing = coach.transcribingVoice
            let coachName = name
            if coach.transcribingVoice {
                thinkingLine = String(localized: "\(coachName) is listening to your voice message…")
            } else if let tool = coach.activeTool {
                thinkingLine = String(localized: "\(coachName) is looking at: \(tool.evidenceTitle.localizedCatalogValue)")
            } else {
                thinkingLine = String(localized: "\(coachName) is writing…")
            }
            // Whether this answer draws on the memory, the line iOS shows under its thinking line (2026-12-12).
            memoryLine = CoachSemanticMemory.shared.chatStatusLine
            let convo = coach.activeConversation
            isPrivate = convo?.isPrivate ?? false
            topic = convo?.topic?.rawValue
            chatVerbosity = convo?.verbosity?.rawValue
            acceptsPhotos = coach.acceptsChatPhotos
            voiceMessages = coach.voiceMessagesUseProvider
            topics = CoachChatTopic.allCases.map { Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue) }
            verbosities = CoachVerbosity.allCases.map { Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue) }
        }

        /// The chat overhaul's state: waiting questions, the thinking line, and the open chat's own settings.
        struct Choice: Encodable { var id: String, label: String }
        var queued: [String] = []
        var transcribing = false
        var thinkingLine: String?
        var memoryLine: String?
        var isPrivate = false
        var topic: String?
        var chatVerbosity: String?
        var acceptsPhotos = false
        var voiceMessages = false
        var topics: [Choice] = []
        var verbosities: [Choice] = []
        /// The suggestion chips, unless the wearer switched them off in the Chat settings.
        var showSuggestions = CoachChatPrefs.showSuggestions
        /// The words of the new chat parts, from the iOS catalogue, so Android needs no strings of its own.
        var chatLabels: [String: String] = Self.chatWords.mapValues { $0.localizedCatalogValue }
        /// The question under the portrait of an empty chat, by time of day (`CoachView.greetingQuestion`).
        var greeting: String = {
            let hour = Calendar.current.component(.hour, from: Date())
            if hour < 11 { return String(localized: "Good morning. What would you like to know?") }
            if hour < 18 { return String(localized: "Good afternoon. What would you like to know?") }
            return String(localized: "Good evening. What would you like to know?")
        }()

        static let chatWords: [String: String] = [
            "copy": "Copy", "readAloud": "Read aloud", "stopReading": "Stop reading", "helpful": "Helpful",
            "notHelpful": "Not helpful", "quote": "Ask about a passage", "share": "Share", "regenerate": "Regenerate",
            "deeper": "Look at this more closely", "earlier": "Earlier version", "later": "Later version",
            "editAgain": "Edit and ask again", "editBranch": "Edit in a new chat from here",
            "search": "Search in this chat", "nextMatch": "Next match", "previousMatch": "Previous match",
            "topic": "Topic of this chat", "anyTopic": "Any topic", "length": "Reply length in this chat",
            "asSettings": "As in settings", "shareChat": "Share this chat", "newPrivate": "New private chat",
            "private": "Private chat", "privateLine": "Private chat: nothing is saved or remembered",
            "privateIntro": "This chat is not saved and the coach remembers nothing from it. It ends when you leave it.",
            "intro": "Ask about your sleep, training or recovery. Answers use your own numbers.",
            "earlierChats": "Earlier conversations", "addPhoto": "Add a photo", "photoLibrary": "Photo library",
            "takePhoto": "Take a photo", "photo": "Photo", "askByVoice": "Ask by voice",
            "recordVoice": "Record a voice message", "stopRecording": "Stop recording",
            "sendVoice": "Send voice message", "discardVoice": "Discard voice message",
            "playVoice": "Play voice message", "pauseVoice": "Pause voice message",
            "voiceProvider": "The recording goes to your provider, which writes down what you said.",
            "voiceDevice": "Transcribes on device. Audio never leaves your iPhone.",
            "waiting": "Waiting to be sent", "remove": "Remove", "jumpLatest": "Jump to the latest message",
            "question": "Question", "cancel": "Cancel", "done": "Done",
        ]
    }

    /// The chat settings (`CoachChatPrefs`) as the Chat and Data pages show them.
    struct ChatPrefs: Encodable {
        var keepDays: Int, keepDaysChoices: [Int]
        var dailyLimit: Int, dailyLimitChoices: [Int], askedToday: Int
        var sendAudio: Bool, autoReadAloud: Bool, showSuggestions: Bool
        var voice: String?, replyLanguage: String?, replyLanguageChoices: [String]
        var providerTranscribes: Bool, providerReadsImages: Bool

        @MainActor init(_ coach: AICoachEngine) {
            keepDays = CoachChatPrefs.keepDays; keepDaysChoices = CoachChatPrefs.keepDaysChoices
            dailyLimit = CoachChatPrefs.dailyQuestionLimit; dailyLimitChoices = CoachChatPrefs.dailyLimitChoices
            askedToday = CoachUsageLog.shared.dayQuestionCount
            sendAudio = CoachChatPrefs.sendAudio; autoReadAloud = CoachChatPrefs.autoReadAloud
            showSuggestions = CoachChatPrefs.showSuggestions
            voice = CoachChatPrefs.voiceIdentifier; replyLanguage = CoachChatPrefs.replyLanguageOverride
            replyLanguageChoices = CoachChatPrefs.replyLanguageChoices
            providerTranscribes = coach.providerTranscribesAudio
            providerReadsImages = coach.provider.client.readsImages
            let provider = coach.provider.displayName
            let asked = askedToday, limit = dailyLimit
            var words = Self.words.mapValues { $0.localizedCatalogValue }
            words["audioMissing"] = String(localized: "\(provider) does not take audio. Voice messages are written down on this phone instead.")
            words["understands"] = String(localized: "What \(provider) understands")
            words["limitDetail"] = limit == 0 ? String(localized: "No limit. Asked today: \(asked).")
                : String(localized: "At most \(limit) questions a day. Asked today: \(asked).")
            let name = CoreCoachIdentity.load().name
            words["sample"] = String(localized: "Hello, I am \(name). This is how I sound.")
            labels = words
        }

        var labels: [String: String] = [:]

        static let words: [String: String] = [
            "personality": "Personality", "personalityDetail": "Who the coach is, how it talks, and your own instructions.",
            "chat": "Chat", "chatDetail": "Reading aloud, suggestions and how long chats are kept.",
            "contact": "When the coach gets in touch", "contactDetail": "Morning brief, check-ins and reminders.",
            "memory": "Memory", "memoryDetail": "What the coach remembers.",
            "privacy": "Data and privacy", "privacyDetail": "What the coach may read, voice messages and photos.",
            "connection": "Provider and model", "connectionDetail": "API key, models, usage and a daily limit.",
            "readAloud": "Read replies aloud",
            "readAloudDetail": "Every reply can be read aloud from its speaker symbol. Switch this on to hear each new reply without tapping. The voice is your phone's own; nothing is sent.",
            "readEvery": "Read every new reply aloud", "voice": "Voice", "automatic": "Automatic",
            "hearSample": "Hear a sample",
            "suggestions": "Suggestions", "suggestionsDetail": "Questions to start from in an empty chat and after each reply.",
            "showSuggestions": "Show suggestions",
            "keep": "Keep chats", "keepDetail": "Older chats are deleted from this device. Pinned chats always stay.",
            "always": "Always", "days30": "30 days", "days90": "90 days", "year": "1 year",
            "exportAll": "Export all chats",
            "exportDetail": "Every saved chat as one text file, to keep or to read elsewhere. Private chats are never part of it.",
            "export": "Export",
            "voiceMessages": "Voice messages",
            "audioOn": "On: a voice message is sent to your provider as audio, which writes down what you said. The recording stays on this phone.",
            "audioOff": "Off: there is no voice-message button. Dictation still works on this phone without sending audio.",
            "sendAudio": "Send voice messages as audio",
            "photos": "Photos",
            "photosDetail": "A photo you add to a question is sent with that one question. The chat keeps it on this phone only.",
            "understandsDetail": "Besides text. What it cannot take is handled on this phone or not offered.",
            "perDay": "Questions per day", "noLimit": "No limit",
            "language": "Coach language",
            "languageDetail": "The language the coach answers in and listens for. Usually the same as the app.",
            "sameAsApp": "Same as the app", "yes": "Yes", "no": "No",
        ]
    }

    /// The history list as `CoachHistoryView` draws it: every thread, newest first, with the preview line.
    struct Conversations: Encodable {
        struct Row: Encodable {
            var id: String, title: String, preview: String, updatedAt: Double, pinned: Bool, archived: Bool, active: Bool
            var searchText: String
        }
        var conversations: [Row]

        @MainActor init(_ coach: AICoachEngine) {
            // A private chat is never listed: it ends when it is left (`CoachHistoryView` filters it the same way).
            conversations = coach.conversations.filter { !$0.isPrivate }.map { c in
                let last = c.messages.last { !$0.text.isEmpty }?.text.replacingOccurrences(of: "\n", with: " ")
                // The engine stores the English placeholder "New chat" for a chat nobody named yet; shown as stored it
                // read English in every other language (iOS's `CoachView.shownTitle`).
                let unnamed = c.title.isEmpty || c.title == "New chat"
                return Row(id: c.id.uuidString, title: unnamed ? String(localized: "New chat") : c.title,
                           preview: last ?? String(localized: "No messages yet"), updatedAt: c.updatedAt.timeIntervalSince1970,
                           pinned: c.pinned, archived: c.archived, active: c.id == coach.activeConversationID,
                           searchText: ([c.title] + c.messages.map(\.text)).joined(separator: "\n"))
            }
        }
    }
}

/// The coach's plan book (`CoachPlanView`): what waits for the wearer's yes, what was agreed, and what happened,
/// with every line worded as the Apple page words it.
@MainActor
enum CorePlan {
    struct Reminder: Encodable { var id: String, at: Double, title: String, body: String }
    struct Output: Encodable {
        var pending: [Row]
        var agreed: [Row]
        var recent: [Row]
        var empty: Bool
        var skipReasons: [Choice]
        var feedbacks: [Choice]
        var intents: [Choice]
    }
    struct Row: Encodable {
        var id: String, summary: String, rationale: String, day: String, dayLabel: String, status: String
        var swappedFrom: String?, statusLine: String, feedback: String?, feedbackLabel: String?
        var sport: String, intent: String, time: Double?
        /// The session's Effort target on the stored 0 to 100 axis and its length, for the week plan's columns.
        var targetEffort: Double? = nil, durationMin: Int? = nil
    }
    struct Choice: Encodable { var id: String, label: String }

    static func run(_ op: String, args: [String: Any]) -> String {
        let store = CoachPlanStore.shared
        if op == "coach.plan.reminders" {
            let scale = EffortScale(rawValue: args["effortScale"] as? String ?? "") ?? .hundred
            return CoreRead.json(["reminders": reminders(store.proposals, scale: scale, now: Date())])
        }
        let id = (args["id"] as? String).flatMap(UUID.init(uuidString:))
        let time = (args["time"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        switch (op, id) {
        case ("coach.plan.accept", let id?): store.accept(id, at: time)
        case ("coach.plan.setTime", let id?): store.setTime(id, at: time)
        case ("coach.plan.clearTime", let id?): store.clearTime(id)
        case ("coach.plan.reschedule", let id?):
            if let day = args["day"] as? String, !day.isEmpty { store.reschedule(id, toDay: day, at: time) }
        case ("coach.plan.swap", let id?):
            let sport = (args["sport"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !sport.isEmpty {
                store.swap(id, toSport: sport, intent: (args["intent"] as? String).flatMap(PlanProposal.Intent.init(rawValue:)))
            }
        case ("coach.plan.decline", let id?): store.decline(id)
        case ("coach.plan.complete", let id?): store.complete(id)
        case ("coach.plan.skip", let id?):
            if let reason = (args["reason"] as? String).flatMap(PlanProposal.SkipReason.init(rawValue:)) {
                store.skip(id, reason: reason)
            }
        case ("coach.plan.feedback", let id?):
            if let feedback = (args["feedback"] as? String).flatMap(PlanProposal.EffectFeedback.init(rawValue:)) {
                store.recordEffect(id, feedback: feedback)
            }
        default: break
        }
        let scale = EffortScale(rawValue: args["effortScale"] as? String ?? "") ?? .hundred
        return CoreRead.json(output(store: store, scale: scale))
    }

    struct Comparison: Encodable { var title: String, sentence: String? }

    /// The inputs `PlanSwapSheet` is handed: read once per sheet on Apple, here kept for a minute so typing an
    /// activity does not read a year of workouts on every keystroke.
    private static var inputs: (PlanConsequence.Inputs, Date)?

    /// `PlanSwapSheet.comparison`: what the wearer's own history says the typed activity costs against the planned
    /// one, nil while the field is empty. The sentence is the shared `PlanConsequence` one, worded as on Apple.
    static func compare(_ coach: AICoachEngine, args: [String: Any]) async -> Comparison {
        let title = "What your history says".localizedCatalogValue
        let sport = (args["sport"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sport.isEmpty, let id = (args["id"] as? String).flatMap(UUID.init(uuidString:)),
              let proposal = CoachPlanStore.shared.proposals.first(where: { $0.id == id }) else {
            return Comparison(title: title, sentence: nil)
        }
        let now = Date()
        let current: PlanConsequence.Inputs
        if let (cached, at) = inputs, now.timeIntervalSince(at) < 60 {
            current = cached
        } else {
            current = await coach.planInputs()
            inputs = (current, now)
        }
        let comparison = PlanConsequence.compare(from: proposal.sport, fromEffort: proposal.targetEffort,
                                                 to: sport, toEffort: nil, inputs: current)
        return Comparison(title: title, sentence: comparison.sentence())
    }

    /// What `PlanReminder.schedule` posts: every agreed, not yet done session with a time still ahead.
    static func reminders(_ proposals: [PlanProposal], scale: EffortScale, now: Date) -> [Reminder] {
        let title = "Time for your planned session".localizedCatalogValue
        return proposals.compactMap { p in
            guard p.status.isCommitment, p.status != .completed, let time = p.time, time > now else { return nil }
            return Reminder(id: p.id.uuidString, at: time.timeIntervalSince1970, title: title, body: p.summary(effortScale: scale))
        }
    }

    static func output(store: CoachPlanStore, scale: EffortScale, now: Date = Date()) -> Output {
        let today = StoreReader.localDayKey(now)
        func row(_ p: PlanProposal) -> Row {
            Row(id: p.id.uuidString, summary: p.summary(effortScale: scale), rationale: p.rationale, day: p.day,
                dayLabel: dayLabel(p.day, now: now), status: p.status.rawValue, swappedFrom: p.swappedFrom,
                statusLine: statusLine(p, now: now), feedback: p.effectFeedback?.rawValue,
                feedbackLabel: p.effectFeedback?.label.localizedCatalogValue, sport: p.sport, intent: p.intent.rawValue,
                time: p.time?.timeIntervalSince1970, targetEffort: p.targetEffort, durationMin: p.durationMin)
        }
        return Output(
            pending: store.pending.map(row),
            agreed: store.commitments(fromDay: today).map(row),
            recent: store.proposals.filter { $0.day < today && $0.status.isDecided }.prefix(10).map(row),
            empty: store.proposals.isEmpty,
            skipReasons: PlanProposal.SkipReason.allCases.map { Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue) },
            feedbacks: PlanProposal.EffectFeedback.allCases.map { Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue) },
            intents: PlanProposal.Intent.allCases.map { Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue) })
    }

    /// `CoachPlanView.statusLine`: neutral wording, a skip states its reason.
    static func statusLine(_ p: PlanProposal, now: Date) -> String {
        switch p.status {
        case .completed:
            if let feedback = p.effectFeedback {
                return String(localized: "completed — \(feedback.label.localizedCatalogValue)")
            }
            return String(localized: "completed — effect not rated")
        case .skipped:
            if let reason = p.skipReason {
                return String(localized: "didn't happen — \(reason.label.localizedCatalogValue)")
            }
            return String(localized: "didn't happen")
        case .declined:
            return String(localized: "you passed on this one")
        case .rescheduled:
            if let from = p.rescheduledFrom {
                return String(localized: "moved from \(dayLabel(from, now: now).localizedCatalogValue)")
            }
            return String(localized: "moved")
        default:
            return p.status.rawValue
        }
    }

    /// `CoachPlanView.dayLabel`: Today, Tomorrow, Yesterday, else a short weekday and date.
    static func dayLabel(_ day: String, now: Date) -> String {
        guard let date = StoreReader.localDay(fromKey: day) else { return day }
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return String(localized: "Today") }
        if let d = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: d) { return String(localized: "Tomorrow") }
        if let d = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: d) { return String(localized: "Yesterday") }
        let out = DateFormatter(); out.locale = AppLanguage.activeLocale; out.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return out.string(from: date)
    }
}

/// The coach's identity on Android, stored as Apple's `CoachIdentityStore` stores it: one JSON blob under
/// `coach.identity` in UserDefaults. A photo is a file the Android app keeps; the identity holds its name only.
enum CoreCoachIdentity {
    static let key = "coach.identity"

    static func load() -> CoachIdentity {
        guard let data = UserDefaults.standard.data(forKey: key),
              let identity = try? JSONDecoder().decode(CoachIdentity.self, from: data) else { return .default }
        return identity
    }

    static func save(_ identity: CoachIdentity) {
        if let data = try? JSONEncoder().encode(identity) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// The identity as the Android editor draws it.
struct IdentityState: Encodable {
    var name: String, avatarKind: String, avatarValue: String, voice: String
    var symbols = CoachAvatar.presetSymbols

    init(_ identity: CoachIdentity) {
        name = identity.name
        voice = identity.voice.rawValue
        switch identity.avatar {
        case .preset(let s): avatarKind = "preset"; avatarValue = s
        case .bundled(let s): avatarKind = "bundled"; avatarValue = s
        case .photo(let s): avatarKind = "photo"; avatarValue = s
        }
    }
}

/// The coaching and data-access settings as the iOS settings pages show them, every label from the iOS catalogue.
struct SettingsState: Encodable {
    struct Choice: Encodable { var id: String, label: String, detail: String }
    struct Purpose: Encodable { var id: String, label: String, detail: String, on: Bool }
    var persona: String, personas: [Choice]
    var verbosity: String, verbosities: [Choice]
    var proactive: String, proactives: [Choice]
    var emoji: Bool, autoSummarize: Bool, autoSummarizeDetail: String
    var accessMode: String, accessModes: [Choice]
    var purposes: [Purpose]
    /// Quick presets, the background models per role and the usage counters, as the iOS Coaching and Connection
    /// pages hold them. The master switch is Android's own (`NoopPrefs.coachEnabled`), handed in by `configure`.
    var presets: [Choice]
    var memoryModel: String, cardModel: String, deepModel: String
    /// The weekly look at a followed Training Studio plan (S52), on unless switched off; shown with normal check-ins.
    var studioReview = StudioCoachReview.isOn(UserDefaults.standard.object(forKey: StudioCoachReview.settingKey) as? Bool)
    /// The morning and evening letters and the morning letter's earliest time, in minutes after midnight.
    var morningLetter = CoachDailyLetters.isEnabled(.morning)
    var eveningLetter = CoachDailyLetters.isEnabled(.evening)
    var letterEarliest = CoachDailyLetters.earliestMinutes()
    /// How detailed both letters are (`CoachDailyLetters.Length`).
    var letterLength = CoachDailyLetters.length().rawValue
    var letterLengths = CoachDailyLetters.Length.allCases.map { Choice(id: $0.rawValue, label: $0.label, detail: "") }
    var usage: [Usage] = []
    struct Usage: Encodable { var title: String, line: String, detail: String? }
    /// The words of those cards, from the iOS catalogue.
    var labels: [String: String] = [:]

    @MainActor init(_ coach: AICoachEngine) {
        presets = CoachPreset.allCases.map {
            Choice(id: $0.rawValue, label: $0.title.localizedCatalogValue, detail: $0.subtitle.localizedCatalogValue)
        }
        memoryModel = coach.memoryModel; cardModel = coach.cardModel; deepModel = coach.deepModel
        let words: [String: String] = [
            "presets": "Quick presets",
            "presetsDetail": "Sets persona, voice, emoji, proactive messages, and reply length together — tweak any of them below afterward.",
            "models": "Background models",
            "modelsDetail": "Optional cheaper models for chat summaries or a manually requested card read. You do not need to choose one for normal coaching, tools or saved facts.",
            "summary": "Chat summaries", "summaryDetail": "Distils a finished chat so the coach can recall it later.",
            "card": "Card analyses", "cardDetail": "A short read when you ask the coach about one health card.",
            "deep": "Closer look",
            "deepDetail": "An optional heavier model for \"Look at this more closely\" on a reply. Leave unset to hide that option.",
            "deepOff": "Off — no closer-look option",
            "feature": "Enable AI Coach",
            "featureOn": "Coach entry points and optional check-ins are available. Data sharing is still a separate choice.",
            "featureOff": "Off by default. Turn this on after you choose to use a provider; chats and local data stay saved.",
            "usage": "Usage so far",
            "usageNote": "Counted on-device from what your provider reports back — not every request format reports usage, so this may undercount rather than overcount.",
            "info": "How Coach works",
            "test": "Test connection", "testing": "Checking…",
            "today": "Show Coach on Today",
            "todayDetail": "Turn off to hide the Coach card and floating button. Per-metric “Ask coach” and the AI that writes your card summaries keep working.",
            "todayAvatar": "Show coach avatar",
            "todayAvatarDetail": "Use your coach’s picture on the Today entry instead of a plain icon.",
            "entry": "Coach entry", "entryDetail": "How you open Coach from Today — pick any combination.",
            "banner": "Banner", "bannerDetail": "A full-width card in Today's card list, movable via Arrange Today",
            "floating": "Floating button", "floatingDetail": "A draggable button that floats over every screen",
            "position": "Button position",
            "dragged": "Dragged freely — tap a corner to pin it. Corners stay clear of the tab bar and header.",
            "lock": "Lock position", "lockDetail": "Stops the button moving if you brush it. Tapping still opens Coach.",
            "askCoach": "Ask your Coach",
            "studio": "Weekly Training Studio review",
            "studioDetail": "Once a week the coach looks at your plan and may suggest one change as a draft. Recommended.",
            "morningLetter": "Morning letter",
            "morningLetterDetail": "Your coach goes through the night and your values and says what today should be. Comes once the night is scored.",
            "notBefore": "Not before",
            "eveningLetter": "Evening letter",
            "eveningLetterDetail": "Your coach looks back on the day, says what tonight needs and asks one journal question. Takes the wind-down reminder's place.",
            "letterLength": "Length of the letters",
        ]
        labels = words.mapValues { $0.localizedCatalogValue }
        // The floating button's corners (`CoachButtonCorner`) and the line naming the pinned one.
        for (id, name) in [("topLeading", "Top left"), ("topTrailing", "Top right"),
                           ("bottomLeading", "Bottom left"), ("bottomTrailing", "Bottom right")] {
            labels["corner.\(id)"] = name.localizedCatalogValue
            labels["pinned.\(id)"] = String(localized: "Pinned: \(name.localizedCatalogValue). Drag the button anytime to place it freely.")
        }
        let log = CoachUsageLog.shared
        if let turn = log.lastTurn, !turn.rounds.isEmpty {
            usage.append(Usage(title: "Last question".localizedCatalogValue, line: CoachUsageLog.summaryLine(for: turn),
                               detail: CoachUsageLog.cacheVerdict(for: turn)))
        }
        if log.dayQuestionCount > 0 {
            usage.append(Usage(title: "Today".localizedCatalogValue,
                               line: CoachUsageLog.cumulativeSummaryLine(for: log.dayTotal, questionCount: log.dayQuestionCount),
                               detail: nil))
            usage.append(Usage(title: "This session".localizedCatalogValue,
                               line: CoachUsageLog.cumulativeSummaryLine(for: log.sessionTotal,
                                                                         questionCount: log.sessionQuestionCount),
                               detail: nil))
        }
        persona = coach.persona.rawValue
        personas = CoachPersona.allCases.map {
            Choice(id: $0.rawValue, label: $0.title.localizedCatalogValue, detail: $0.subtitle.localizedCatalogValue)
        }
        verbosity = coach.verbosity.rawValue
        verbosities = CoachVerbosity.allCases.map {
            Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue, detail: $0.blurb.localizedCatalogValue)
        }
        proactive = coach.proactiveLevel.rawValue
        proactives = ProactiveLevel.allCases.map {
            Choice(id: $0.rawValue, label: $0.label.localizedCatalogValue, detail: $0.blurb.localizedCatalogValue)
        }
        emoji = coach.allowEmoji
        autoSummarize = coach.autoSummarize
        autoSummarizeDetail = (coach.autoSummarize
            ? "On: when you move on from a chat, a cheap model distils it so the coach remembers it later. Sends that chat to your provider."
            : "Off: past chats aren't summarised; the coach only recalls saved facts.").localizedCatalogValue
        let enabled = coach.toolConsent.enabled
        accessMode = CoachDataAccessMode.current(for: enabled).rawValue
        let modeLabels: [CoachDataAccessMode: String] = [.essentials: "Essentials", .personal: "Personal",
                                                         .deepInsights: "Deep insights", .expert: "Expert"]
        accessModes = CoachDataAccessMode.allCases.map {
            Choice(id: $0.rawValue, label: (modeLabels[$0] ?? $0.rawValue).localizedCatalogValue, detail: "")
        }
        // The rows of the iOS Data access page, in its order and words.
        let rows: [(CoachPurpose, String, String)] = [
            (.coreBiometrics, "Core biometrics", "Charge, sleep detail, readiness and charge drivers."),
            (.longHistory, "Long-term trend", "A compact local trend across months or years"),
            (.workouts, "Workouts", "Recent workouts, zone minutes and session outlook."),
            (.planning, "Planning", "Suggesting sessions and checking what you actually did."),
            (.stress, "Stress", "Today's derived stress index."),
            (.logs, "Logging", "Reading and logging caffeine, journal entries and Lab Book markers."),
            (.sensitiveLogs, "Sensitive journal", "Sexual, relationship, illness and cannabis entries need an extra choice."),
            (.memory, "Memory tools", "Saving, correcting and forgetting facts, and searching past chats."),
            // iOS's own Food card on the coach settings (2026-11-21): on with the coach, one switch to keep it private.
            (.food, "Food", "Reading your food log: what you ate, its notes, goals and nutrients."),
            (.patterns, "Also share my patterns & Lab Book",
             enabled.contains(.patterns)
                ? "On: a short summary of your strongest patterns and logged health numbers is added. Summaries only, never raw readings."
                : "Off: only your core metrics are shared, not your patterns or Lab Book."),
        ]
        purposes = rows.map { Purpose(id: $0.0.rawValue, label: $0.1.localizedCatalogValue,
                                      detail: $0.2.localizedCatalogValue, on: enabled.contains($0.0)) }
    }
}

/// The coach's memory as the iOS Memory page lists it: each fact with its category, where it came from and
/// whether it has expired, and the categories a new fact can take.
struct MemoryState: Encodable {
    struct Fact: Encodable {
        var id: String, text: String, category: String, categoryLabel: String, source: String
        var active: Bool, expires: Double?, sensitive: Bool
    }
    struct Category: Encodable { var id: String, label: String }
    var facts: [Fact]
    var categories: [Category]

    @MainActor init(_ memory: CoachMemory) {
        facts = memory.facts.map { f in
            let source: String
            switch f.source {
            case .user: source = "You told the coach this."
            case .coachTool: source = "The coach saved this during a conversation."
            case .conversationSummary: source = "Distilled from a past conversation."
            case .legacy: source = "Saved before the coach recorded where facts came from."
            }
            return Fact(id: f.id.uuidString, text: f.text, category: f.category.rawValue,
                        categoryLabel: f.category.label.localizedCatalogValue, source: source.localizedCatalogValue,
                        active: memory.isActive(f), expires: f.validUntil?.timeIntervalSince1970,
                        sensitive: f.sensitivity != .ordinary)
        }
        categories = CoachMemory.Category.allCases.map { Category(id: $0.rawValue, label: $0.label.localizedCatalogValue) }
    }
}


/// The first-use note shown once before the first conversation, and the fuller "How Coach works" page, in the iOS
/// words. Android leaves out the two paragraphs about the iPhone's on-device semantic search, which it does not have.
struct CoachInfoState: Encodable {
    /// `CoachFirstUse.acknowledgedKey` on Apple.
    static let acknowledgedKey = "coach.firstUseAcknowledged"
    struct Point: Encodable { var title: String, body: String }
    struct Section: Encodable { var title: String, paras: [String] }
    var acknowledged: Bool
    var firstTitle: String, firstSubtitle: String, more: String, gotIt: String
    var points: [Point]
    var infoTitle: String, done: String
    var sections: [Section]

    @MainActor init(_ coach: AICoachEngine) {
        func l(_ key: String) -> String { key.localizedCatalogValue }
        acknowledged = UserDefaults.standard.bool(forKey: Self.acknowledgedKey)
        firstTitle = l("Before you talk to your coach")
        firstSubtitle = l("A quick, honest heads-up — not fine print.")
        more = l("How it works, and exactly what's shared")
        gotIt = l("Got it")
        points = [
            Point(title: l("It's only as good as its model"),
                  body: l("The coach's judgement is the model's judgement. A small or cheap model gives shallow, generic answers; a capable one reasons well over your numbers.")),
            Point(title: l("It's support, not the last word"),
                  body: l("Treat its answers as a helpful second opinion. Don't follow them blindly — keep using your own judgement.")),
            Point(title: l("It's not a doctor, therapist or trainer"),
                  body: l("For anything medical, or anything that really matters, talk to a qualified professional. The coach can be wrong and can miss context you didn't share.")),
            coach.dataConsent
                ? Point(title: l("It works with your data"),
                        body: l("To answer well, it sends a short summary of your relevant metrics to the provider you chose — using your own key, and only when you ask. Nothing is sent otherwise."))
                : Point(title: l("It needs your data, off by default"),
                        body: l("Data sharing is OFF right now, so answers stay generic. Turn on \"Let the coach use my data\" in Settings → Privacy & data to have it answer from your real metrics — using your own key, and only when you ask.")),
        ]
        infoTitle = l("How Coach works")
        done = l("Done")
        let device = String(localized: "this \(l("phone"))")
        let provider = coach.provider.displayName
        sections = [
            Section(title: l("How it works"), paras: [
                l("NOOP first interprets your question locally. Its local data planner checks which categories you allowed and prepares only the relevant compact context — for example recovery, workouts, a journal pattern or a long-term aggregate. The provider never gets direct access to your database."),
                l("The model then writes the answer in plain language. When a specific number is needed, it can use a permitted tool; NOOP checks that tool locally before returning a result."),
            ]),
            Section(title: l("What stays here, what's sent"), paras: [
                String(localized: "Everything is computed on \(device). The coach is the ONE feature in NOOP that talks to the internet."),
                l("When you ask a question with data sharing on, it sends a short text summary or a permitted tool result to your chosen provider — never raw sensor streams or unrestricted database access. With data sharing off, it sends only your question. Nothing leaves until you ask or opt into a Coach automation."),
                l("Deep historical questions use on-device aggregates, not years of daily rows. Sensitive journal information is excluded unless you separately allow it in Data access for an explicitly sensitive question."),
            ]),
            Section(title: l("Provider & model"), paras: [
                String(localized: "You bring your own API key. The provider — right now \(provider) — is who actually receives your data, so it's the real privacy choice: pick one you trust, and check how they handle it."),
                l("The coaching model runs the conversation. Background models for chat summaries or card reads are optional and off unless you set them up (Settings → Connection & model). NOOP never sends more personal data than a request needs."),
            ]),
            Section(title: l("Why the model matters"), paras: [
                l("The coach is only as sharp as the model behind it. A stronger model reasons better over your data and gives advice worth acting on; a weak or very cheap one tends to be shallow or generic. That's why the default coaching model is a capable one, not a mini one — a bad first answer is a bad first impression for no reason you chose."),
            ]),
            Section(title: l("Its limits"), paras: [
                l("It's a support tool, not a medical or clinical authority. It can be wrong, it can miss context you didn't tell it, and it never replaces professional advice. Use it to think — not to obey."),
            ]),
            Section(title: l("Turn it off any time"), paras: [
                l("More → AI Coach lets you disable the whole feature. Its buttons, Today entries and check-ins disappear, while your on-device chats and health data remain saved unless you remove them yourself."),
            ]),
        ]
    }
}

/// The daily check-in as the iOS card words it (`checkInBar`), with the wake time it follows in its "When I wake
/// up" mode, learned from the last nights by the shared rule (`CoachCheckInWake`) over the core's sleep.
struct CheckInState: Encodable {
    var wakeMinutes: Int?
    var labels: [String: String]

    init(reader: StoreReader, fixedMinutes: Int) async {
        let now = Int(Date().timeIntervalSince1970)
        let offset = TimeZone.current.secondsFromGMT()
        let sessions = await reader.allSleepSessions(from: now - (CoachCheckInWake.nights + 5) * 86_400, to: now + 86_400)
        let midsleep = await reader.habitualMidsleepSec(from: now - 4000 * 86_400, to: now + 86_400, offsetSec: offset)
        let minutes = CoachCheckInWake.mainNightWakeMinutes(
            blocks: sessions.map { (start: $0.effectiveStartTs, end: $0.endTs) }, nights: CoachCheckInWake.nights,
            habitualMidsleepSec: midsleep)
        wakeMinutes = CoachCheckInWake.habitualWakeMinutes(fromLocalMinutes: minutes)
        func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
        let words: [String: String] = [
            "title": "Daily check-in", "on": "On: a daily reminder to open your coaching brief.",
            "off": "Off: the coach only responds when you ask.", "fixed": "Fixed time", "wake": "When I wake up",
            "time": "Time", "denied": "Notifications are off. Enable them for NOOP in Settings to use check-ins.",
            "notifTitle": "Your coach has today's brief", "notifBody": "Open NOOP for your readiness and today's plan.",
            "planTitle": "Plan reminders", "planOn": "On: a reminder at the time you set for a planned session.",
            "planOff": "Off: sessions with a time don't remind you.",
            "planDenied": "Notifications are off. Enable them for NOOP in Settings to use reminders.",
        ]
        labels = words.mapValues { $0.localizedCatalogValue }
        if let wake = wakeMinutes {
            let at = clock(wake)
            labels["wakeReadout"] = String(localized: "Tracks your wake time — around \(at) lately. Refreshes each time you open NOOP.")
        } else {
            let fallback = clock(fixedMinutes)
            labels["wakeReadout"] = String(localized: "Learning your wake time from your sleep. Until there's enough, it uses your fixed time (\(fallback)).")
        }
    }
}

/// The coach card on Today (`DashboardCoachCard`) and the words of its launcher (`CoachLauncherSheet`). The sentence
/// is Momentum's own read of today (`MomentumCopy.stateDetail`), so the card can never tell the wearer something
/// different from Today's Momentum card.
/// The morning suggestion on Today (`MorningSuggestionCard`): the card's state resolved by the shared
/// `MorningSuggestionState`, its words from the iOS catalogue, and the switch (`coach.morningSuggestion`).
struct MorningSuggestion: Encodable {
    var on: Bool
    var kind: String
    var id: String?, title: String?, summary: String?, rationale: String?
    /// The detected wake (unix seconds) and the sentence about it, `%@` standing for the time.
    var wake: Int?, wakeText: String?
    var labels: [String: String]
}

extension CoreCoach {
    static let morningKey = "coach.morningSuggestion"
    private static var unsettledWake: Int?
    /// When the verdict above was last read, so a card polled every 1.5 seconds does not re-read it.
    private static var unsettledWakeAt: Date?

    /// Reads the card; `.set` switches it, `.decide` accepts or declines the waiting proposal, `.confirmWake`
    /// vouches for the detected wake. With `generate` it first runs the day's brief as Today opening does on
    /// iOS (`maybeGenerate`), which may take as long as a reply.
    static func morning(_ op: String, _ coach: AICoachEngine, _ args: [String: Any]) async -> MorningSuggestion {
        let defaults = UserDefaults.standard
        if op == "coach.morning.set" { defaults.set(args["on"] as? Bool ?? false, forKey: morningKey) }
        if op == "coach.morning.decide", let id = (args["id"] as? String).flatMap(UUID.init(uuidString:)) {
            if args["accept"] as? Bool == true { CoachPlanStore.shared.accept(id) } else { CoachPlanStore.shared.decline(id) }
        }
        var generate = args["generate"] as? Bool == true
        if op == "coach.morning.confirmWake" {
            CoachBriefStamp.confirmWake(day: LogicalDay.key(Date()))
            unsettledWake = nil
            generate = true
        }
        let on = defaults.bool(forKey: morningKey)
        // The morning note is the timeline's own (`ForgeCoachNotes.Kind.morning`, on unless switched off), as iOS
        // writes it when Today opens; the suggestion switch only decides whether this card shows the proposal.
        // Until 2026-11-28 a wearer with the suggestion off got no morning note on Android at all.
        if generate, on || ForgeCoachNotes.isEnabled(.morning), coach.isConfigured, coach.dataConsent, !coach.sending {
            await coach.startBriefIfNeeded()
        }
        // Outside every coach gate (2026-11-18): whether the strap has finished handing last night over is
        // not a coach question. Inside them, the Android shell — which has no other home for this state —
        // never told a wearer without a provider that their recovery was computed on a truncated night.
        //
        // At most once a minute, because the shell re-reads this card every 1.5 seconds while a brief is
        // running and the verdict costs several store reads. The night does not change that fast.
        if unsettledWakeAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
            unsettledWake = await coach.unconfirmedWakeNeedingReview()
            unsettledWakeAt = Date()
        }
        let scale = EffortScale(rawValue: args["effortScale"] as? String ?? "") ?? .hundred
        let state = MorningSuggestionState.resolve(
            morningOn: on, configured: coach.isConfigured, consent: coach.dataConsent,
            toolsActive: coach.toolCallingActive, sending: coach.sending,
            pending: CoachPlanStore.shared.pending, today: StoreReader.localDayKey(Date()), unsettledWake: unsettledWake)
        return card(state, on: on, scale: scale)
    }

    /// The card for one resolved state, worded from the iOS catalogue.
    static func card(_ state: MorningSuggestionState, on: Bool, scale: EffortScale) -> MorningSuggestion {
        let labels = [
            "setting": "Morning suggestion on Today", "note": "Needs a connected provider and data access, so the coach has something to suggest from.",
            "generating": "Working out today's session…", "accept": "Accept", "change": "Change", "decline": "Not this one",
            // The unsettled-night card, worded as `UnsettledNightReadout` words it on Apple: the headline is
            // about the RESULT, and the line underneath carries the reason, which is the one thing the
            // headline cannot. Both lines travel, because only the Android shell knows whether an offload
            // is running right now; it picks, it does not phrase.
            "wakeTitle": "Still being scored",
            "wakeHint": "If that's not right, today's recovery is off — and so would any plan built on it be.",
            "wakeFetching": "Data up to %@, still coming in.",
            "wakeIdle": "Data up to %@. The strap hasn't handed over the rest yet.",
            "confirm": "That's right", "fix": "Fix it",
            // Shown with the card while the coach is on and today's note waits for this night
            // (`UnsettledNightReadout.coachNoteFollows`, the same catalogue key).
            "wakeCoach": "Your coach's morning note follows once the night is in.",
        ].mapValues(\.localizedCatalogValue)
        var out = MorningSuggestion(on: on, kind: "hidden", labels: labels)
        switch state {
        case .hidden: break
        case .generating: out.kind = "generating"
        case .waiting(let p):
            out.kind = "waiting"
            out.id = p.id.uuidString
            out.title = (p.intent == .rest ? "Rest day suggested" : p.intent == .mobility ? "Mobility suggested" : "Today's session")
                .localizedCatalogValue
            out.summary = p.summary(effortScale: scale)
            out.rationale = p.rationale
        case .confirmWake(let wake):
            out.kind = "confirmWake"
            out.wake = wake
            // The idle wording, for a shell that does not pass its offload state: saying nothing is coming
            // in is the safe half, since claiming otherwise is what must never happen.
            out.wakeText = "Data up to %@. The strap hasn't handed over the rest yet.".localizedCatalogValue
        }
        return out
    }
}

struct TodayCoachCard: Encodable {
    var overline: String, greeting: String, detail: String, badge: String
    var intro: String, ask: String, cancel: String, title: String

    @MainActor init(reader: StoreReader, now: Date = Date()) async {
        let todayKey = LogicalDay.key(now)
        let from = StoreReader.localDayKey(now.addingTimeInterval(-2 * 86_400))
        let to = StoreReader.localDayKey(now.addingTimeInterval(86_400))
        let days = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: to),
                                          computed: await reader.unionComputedDailyMetrics(from: from, to: to))
        let display = days.last { $0.day == todayKey }
        overline = "\("Your coach".localizedCatalogValue) \(CoreCoachIdentity.load().name)".uppercased()
        let h = Calendar.current.component(.hour, from: now)
        let greet = h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
        greeting = "\(greet.localizedCatalogValue) \(h < 17 ? "☀️" : "🌙")"
        detail = MomentumCopy.stateDetail(display)
        badge = "Today's recommendation".localizedCatalogValue
        intro = "Ask about your charge, effort, rest and workouts, grounded in your own numbers.".localizedCatalogValue
        ask = "Ask your coach…".localizedCatalogValue
        cancel = "Cancel".localizedCatalogValue
        title = "Coach".localizedCatalogValue
    }
}
