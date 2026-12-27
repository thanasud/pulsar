import Foundation
import StrandCore
import StrandAnalytics
import WhoopStore

/// The journal on Android (journal plan 2026-12-07, section H): every `journal.*` operation over the shared
/// `JournalBook`, `JournalInsights` and stores, so the Compose screens lay out exactly what the iPhone shows and
/// hold no journal rule of their own.
enum CoreJournal {
    struct HintWire: Encodable { var kind: String; var behaviourId: String?; var count: Int? }
    struct LegacyItemWire: Decodable {
        var canonical: String, displayName: String?, isNumeric: Bool, numericUnit: String?, group: String
        var hidden: Bool, custom: Bool, aliases: [String]
    }
    struct LegacyCaffeineWire: Decodable { var id: String; var at: Int; var mg: Double?; var externalId: String? }
    struct AdoptWire: Decodable { var catalog: [LegacyItemWire]; var caffeine: [LegacyCaffeineWire] }
    struct StackWire: Decodable { var stack: JournalStack }
    struct OwnWire: Decodable { var own: JournalBook.OwnEntry }
    struct OwnFromWire: Decodable { var own: JournalBook.OwnEntry; var wordings: [String] }
    struct SuggestionWire: Decodable { var suggestion: JournalSuggestions.Suggestion }
    struct HealthWire: Decodable { var samples: [JournalSources.HealthSample]? }
    struct CleanupWire: Decodable { var suggestions: [JournalCleanup.Suggestion] }
    struct AssistantWire: Encodable { var own: JournalBook.OwnEntry?; var catalogue: String? }
    struct DoseWire: Encodable {
        var behavior: String, outcome: String, perUnit: Double, userSlope: Double?, priorSlope: Double, weight: Double
        var nUser: Int, priorDominated: Bool, contradictsPrior: Bool, confidence: String, curve: [[Double]]
    }
    struct DayWire: Encodable { var day: String; var answer: Bool?; var amount: Double?; var scale: Int? }

    static func run(_ op: String, args: [String: Any], json: String, reader: StoreReader) async -> String {
        let store = reader.store
        func string(_ key: String) -> String? { args[key] as? String }
        func double(_ key: String) -> Double? { (args[key] as? NSNumber)?.doubleValue }
        func int(_ key: String) -> Int? { (args[key] as? NSNumber)?.intValue }
        func bool(_ key: String) -> Bool? { (args[key] as? NSNumber)?.boolValue }
        let lang = string("lang") ?? "en"
        let today = string("today") ?? StoreReader.localDayKey(Date())
        let day = string("day") ?? today
        func page() async -> JournalBook.DayPage {
            await JournalBook.dayPage(reader: reader, day: day, today: today, languageTag: lang)
        }
        func done(_ body: () async throws -> Void) async -> String {
            do { try await body(); return CoreRead.json(["ok": true]) } catch { return #"{"error":"write"}"# }
        }
        switch op {
        case "journal.page": return CoreRead.json(await page())
        case "journal.entries":
            return CoreRead.json(await JournalBook.entries(reader: reader, today: today, languageTag: lang))
        case "journal.label":
            // A stored key or an old question text (an experiment, a habit goal) as the key it means and its name.
            guard let stored = string("stored") else { return #"{"error":"args"}"# }
            _ = await JournalBook.entries(reader: reader, today: today, languageTag: lang)
            return CoreRead.json(["key": JournalAnswers.stableKey(stored),
                                  "name": JournalAnswers.label(forStored: stored, languageTag: lang)])
        case "journal.categories":
            // Every category in the journal's order, named in the app's language (the own-entry picker).
            return CoreRead.json(JournalBehaviourCategory.displayOrder.map {
                ["id": $0.rawValue, "name": JournalBehaviourNames.categoryName($0, languageTag: lang)]
            })
        case "journal.answer":
            guard let id = string("id"), let answer = bool("answer") else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.answer(store: store, day: day, id: id, answer: answer, amount: double("amount"),
                                             unit: string("unit"), minuteOfDay: int("minute"),
                                             durationMinutes: double("duration"), scale: int("scale"),
                                             origin: string("origin").flatMap(JournalEvent.Origin.init(rawValue:)) ?? .new)
            }
        case "journal.add":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.add(store: store, day: day, id: id, amount: double("amount"), unit: string("unit"),
                                          minuteOfDay: int("minute"), durationMinutes: double("duration"))
            }
        case "journal.logIntake":
            // An intake logged outside the journal page (the caffeine card), under a stable key so removing it
            // there removes it here.
            guard let key = string("key"), let id = string("id"), let at = int("at") else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.logIntake(store: store, key: key, id: id,
                                                at: Date(timeIntervalSince1970: TimeInterval(at)),
                                                amount: double("amount"), unit: string("unit"))
            }
        case "journal.removeIntakes":
            return await done { try await JournalBook.removeIntakes(store: store, keys: args["keys"] as? [String] ?? []) }
        case "journal.remove":
            return await done { try await JournalBook.remove(store: store, eventIds: args["ids"] as? [String] ?? []) }
        case "journal.intakes":
            // The shown day's yeses one by one, so two intakes at two times stay two rows.
            return CoreRead.json((try? await JournalBook.intakes(store: store, day: day)) ?? [:])
        case "journal.updateIntake":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.updateIntake(store: store, id: id, amount: double("amount"), unit: string("unit"),
                                                   minuteOfDay: int("minute"), durationMinutes: double("duration"))
            }
        case "journal.removeIntake":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done { try await JournalBook.removeIntake(store: store, id: id) }
        case "journal.events":
            return CoreRead.json((try? await store.journalEvents(from: string("from") ?? day, to: string("to") ?? day,
                                                                behaviourId: string("id"))) ?? [])
        case "journal.confirmAll":
            let p = await page()
            return CoreRead.json(["count": (try? await JournalBook.confirmSuggestions(store: store, page: p)) ?? 0])
        case "journal.restNo":
            let p = await page()
            return CoreRead.json(["count": (try? await JournalBook.restNo(store: store, page: p)) ?? 0])
        case "journal.setting":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.updateSetting(store: store, id: id) { s in
                    if let v = bool("active") { s.active = v }
                    if let v = bool("archived") { s.archived = v }
                    if let v = string("section") { s.section = v }
                    if let v = string("askWhen") { s.askWhen = v }
                    if let v = bool("coachPrivate") { s.coachPrivate = v }
                    if let v = bool("autoMissingIsNo") { s.autoMissingIsNo = v }
                    if let v = string("name") { s.nameOverride = v.isEmpty ? nil : v }
                    if let v = int("sortIndex") { s.sortIndex = v }
                }
            }
        case "journal.create":
            guard let own = try? JSONDecoder().decode(OwnWire.self, from: Data(json.utf8)).own else { return #"{"error":"args"}"# }
            guard let id = try? await JournalBook.create(store: store, own: own, languageTag: lang) else { return #"{"error":"write"}"# }
            return CoreRead.json(["id": id])
        case "journal.stacks": return CoreRead.json((try? await store.journalStacks()) ?? [])
        case "journal.stackSave":
            guard let stack = try? JSONDecoder().decode(StackWire.self, from: Data(json.utf8)).stack else { return #"{"error":"args"}"# }
            return await done { try await store.upsertJournalStack(stack) }
        case "journal.stackDelete":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done { try await store.deleteJournalStack(id: id) }
        case "journal.stackApply":
            guard let id = string("id"), let stack = (try? await store.journalStacks())?.first(where: { $0.id == id })
            else { return #"{"error":"args"}"# }
            return await done { try await JournalBook.apply(stack: stack, store: store, day: day, minuteOfDay: int("minute")) }
        case "journal.history":
            // One entry's days for its history, the same window the iPhone's sheet shows (eight weeks by default).
            guard let id = string("id") else { return #"{"error":"args"}"# }
            let from = string("from") ?? WeeklyDigestEngine.addDays(today, -55)
            let days = await JournalObservations.read(reader: reader, from: from, to: today).filter { $0.behaviourId == id }
            return CoreRead.json(days.map { DayWire(day: $0.day, answer: $0.answer, amount: $0.amount, scale: $0.scale) })
        case "journal.morningDue":
            // The morning sheet's rule (`JournalBook.morningDue`); the caller keeps the day it last opened.
            let yesterday = WeeklyDigestEngine.addDays(today, -1)
            let recent = await JournalObservations.read(reader: reader, from: WeeklyDigestEngine.addDays(today, -30), to: today)
            let p = await JournalBook.dayPage(reader: reader, day: yesterday, today: today, languageTag: lang)
            return CoreRead.json(["due": JournalBook.morningDue(yesterday: p, today: today, shownOn: string("shownOn"),
                                                                 hour: int("hour") ?? 0,
                                                                 hasHistory: recent.contains { $0.provenance == .wearer })])
        case "journal.sleepRating":
            // The morning sheet's "How did you sleep?" for the night that ended on `day` (`SleepRating`).
            var out: [String: Int] = [:]
            out["rating"] = await SleepRating.stored(store: store, wakeDay: day)
            return CoreRead.json(out)
        case "journal.sleepRatingSave":
            return await done { try await SleepRating.save(store: store, wakeDay: day, answer: int("rating")) }
        case "journal.coachLines":
            // The coach's journal lines, the same words the iPhone's coach reads.
            let rows = (try? await store.behaviourEffects(window: "90")) ?? []
            let entries = await JournalBook.entries(reader: reader, today: today, languageTag: lang)
            return CoreRead.json(JournalInsights.coachLines(rows, entries: entries, includePrivate: bool("includePrivate") ?? false,
                                                            limit: int("limit") ?? 3))
        case "journal.dose":
            // The per-unit cards (alcohol per drink, caffeine per 100 mg), each on its usual outcome, from the stored rows.
            var rows = (try? await store.behaviourEffects(window: "90")) ?? []
            if !rows.contains(where: \.shown) { rows = (try? await store.behaviourEffects(window: "all")) ?? [] }
            var out: [DoseWire] = []
            for behavior in DosedBehavior.allCases {
                let outcomeName = DoseResponsePriors.defaultOutcome(for: behavior)
                let key = outcomeName == "HRV" ? "hrv" : "recovery"
                guard let row = rows.first(where: { $0.behaviourId == behavior.rawValue && $0.outcome == key && $0.kind == "amount" }),
                      let r = JournalInsights.doseResponse(row, outcomeName: outcomeName) else { continue }
                out.append(DoseWire(behavior: r.behavior.rawValue, outcome: r.outcome, perUnit: r.perUnit, userSlope: r.userSlope,
                                    priorSlope: r.priorSlope, weight: r.weight, nUser: r.nUser,
                                    priorDominated: r.priorDominated, contradictsPrior: r.contradictsPrior,
                                    confidence: r.confidence.rawValue,
                                    curve: r.curve.map { [Double($0.dose), $0.outcomeDelta] }))
            }
            return CoreRead.json(out)
        case "journal.unsorted":
            return CoreRead.json(JournalBook.unsorted(await JournalObservations.read(reader: reader, from: "2000-01-01", to: today)))
        case "journal.decide":
            guard let wording = string("wording") else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.decide(store: store, wording: wording, behaviourId: string("behaviourId"),
                                             qualifier: string("qualifier"))
            }
        case "journal.decideMany":
            // The tidy-up's batch: several wordings left out (no behaviourId) or put under one entry.
            guard let wordings = args["wordings"] as? [String], !wordings.isEmpty else { return #"{"error":"args"}"# }
            return await done {
                try await JournalBook.decide(store: store, wordings: wordings, behaviourId: string("behaviourId"),
                                             qualifier: string("qualifier"))
            }
        case "journal.createFrom":
            guard let wire = try? JSONDecoder().decode(OwnFromWire.self, from: Data(json.utf8)) else { return #"{"error":"args"}"# }
            guard let id = try? await JournalBook.create(store: store, own: wire.own, fromWordings: wire.wordings,
                                                          languageTag: lang) else { return #"{"error":"write"}"# }
            return CoreRead.json(["id": id])
        case "journal.release":
            guard let wording = string("wording") else { return #"{"error":"args"}"# }
            return await done { try await JournalBook.release(store: store, wording: wording) }
        case "journal.askedAs":
            // One entry's wordings; without an id, every entry's, for the overall list in "Ask about".
            let observations = await JournalObservations.read(reader: reader, from: "2000-01-01", to: today)
            let all = JournalBook.askedAs(observations, resolver: JournalWordingResolver.latest)
            if let id = string("id") { return CoreRead.json(all[id] ?? []) }
            return CoreRead.json(all)
        case "journal.merge":
            guard let id = string("id"), let into = string("into") else { return #"{"error":"args"}"# }
            return await done { try await JournalBook.merge(store: store, id, into: into) }
        case "journal.split":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done { try await JournalBook.split(store: store, id) }
        case "journal.catalogueSeen":
            return await done { try await JournalBook.catalogueSeen(store: store) }
        case "journal.newInCatalogue":
            // The entries the larger catalogue added, for the "New in the catalogue" list (as `newInGeneration2`).
            return CoreRead.json(JournalBehaviourCatalog.newInGeneration2)
        case "journal.leastDifference":
            return CoreRead.json(await JournalBook.leastDifferenceFirst(reader: reader, page: await page()))
        case "journal.suggestDue":
            return CoreRead.json(["due": JournalSuggestions.due(lastTs: await JournalSuggestions.lastSetTs(store: store),
                                                                now: Date())])
        case "journal.suggestComputed":
            // Without the coach: the computed set, at most weekly (the caller marks it shown).
            let context = await JournalSuggestions.context(reader: reader, today: today, languageTag: lang)
            return CoreRead.json(JournalSuggestions.computed(candidates: context.candidates,
                                                             unexplained: context.unexplained.count,
                                                             dailyQuestionCount: context.dailyQuestionCount,
                                                             leastDifference: context.leastDifference))
        case "journal.suggestPrompt":
            // The cheap model's message, the same words the iPhone sends. `messages` are the wearer's own chat lines,
            // used only to find which sensitive entries they named.
            let mentioned = JournalSuggestions.mentioned(in: args["messages"] as? [String] ?? [])
            let context = await JournalSuggestions.context(reader: reader, today: today, languageTag: lang, mentioned: mentioned)
            return CoreRead.json(["system": JournalSuggestions.system,
                                  "user": JournalSuggestions.prompt(
                                    context: context, goals: args["goals"] as? [String] ?? [],
                                    chatMentions: (args["messages"] as? [String] ?? []).isEmpty ? []
                                        : mentioned.sorted().compactMap { JournalBehaviourNames.name($0, languageTag: "en") },
                                    languageTag: lang)])
        case "journal.suggestParse":
            guard let reply = string("reply") else { return #"{"error":"args"}"# }
            let mentioned = JournalSuggestions.mentioned(in: args["messages"] as? [String] ?? [])
            let context = await JournalSuggestions.context(reader: reader, today: today, languageTag: lang, mentioned: mentioned)
            return CoreRead.json(JournalSuggestions.parse(reply, context: context))
        case "journal.suggestMarkSet":
            return await done { try await JournalSuggestions.markSet(store: store) }
        case "journal.suggestAccept":
            guard let wire = try? JSONDecoder().decode(SuggestionWire.self, from: Data(json.utf8)) else { return #"{"error":"args"}"# }
            return await done { try await JournalSuggestions.accept(store: store, wire.suggestion) }
        case "journal.suggestDecline":
            guard let id = string("id") else { return #"{"error":"args"}"# }
            return await done { try await JournalSuggestions.decline(store: store, behaviourId: id) }
        case "journal.answers":
            return CoreRead.json(await JournalAnswers.read(reader: reader, from: string("from") ?? day, to: string("to") ?? day))
        case "journal.effects":
            return CoreRead.json((try? await store.behaviourEffects(window: string("window") ?? "90")) ?? [])
        case "journal.cards":
            let rows = (try? await store.behaviourEffects(window: string("window") ?? "90")) ?? []
            return CoreRead.json(JournalInsights.cards(rows, feelings: bool("feelings") ?? false))
        case "journal.progress":
            return CoreRead.json(JournalInsights.progress((try? await store.behaviourEffects(window: string("window") ?? "all")) ?? []))
        case "journal.hints":
            return CoreRead.json(await JournalBook.hints(reader: reader, page: await page(), today: today).map(wire))
        case "journal.week":
            return CoreRead.json(await JournalBook.week(reader: reader, to: string("to") ?? today))
        case "journal.health":
            // Health Connect samples for a range of journal days; a missing list is a failed read and deletes nothing.
            guard let from = string("from"), let to = string("to"),
                  let wire = try? JSONDecoder().decode(HealthWire.self, from: Data(json.utf8)) else { return #"{"error":"args"}"# }
            return await done {
                try await JournalSources.storeHealth(reader: reader, samples: wire.samples,
                                                     source: JournalEvent.Source.healthConnect, from: from, to: to)
            }
        case "journal.quickBoard", "journal.quickLog", "journal.undo":
            return await CoreQuickLog.run(op, args: args, json: json, reader: reader)
        case "journal.adopt":
            guard let wire = try? JSONDecoder().decode(AdoptWire.self, from: Data(json.utf8)) else { return #"{"error":"args"}"# }
            let catalog = wire.catalog.map {
                JournalAdoption.LegacyCatalogItem(canonical: $0.canonical, displayName: $0.displayName, isNumeric: $0.isNumeric,
                                                  numericUnit: $0.numericUnit, group: $0.group, hidden: $0.hidden,
                                                  custom: $0.custom, aliases: $0.aliases)
            }
            let caffeine = wire.caffeine.map {
                JournalAdoption.LegacyCaffeineIntake(id: $0.id, at: Date(timeIntervalSince1970: TimeInterval($0.at)),
                                                     mg: $0.mg, externalId: $0.externalId)
            }
            guard let report = try? await JournalAdoption.run(reader: reader, catalog: catalog, caffeine: caffeine)
            else { return #"{"error":"write"}"# }
            return CoreRead.json(["events": report.events, "decisions": report.decisions, "settings": report.settings,
                                  "skipped": report.skipped ? 1 : 0])
        case "journal.cleanupPrompt":
            // The coach's tidy-up, the same words the iPhone sends: the unknown wordings unless the caller names them.
            var wordings = args["wordings"] as? [String] ?? []
            if wordings.isEmpty {
                wordings = JournalBook.unsorted(await JournalObservations.read(reader: reader, from: "2000-01-01", to: today))
                    .map(\.wording)
            }
            return CoreRead.json(["system": JournalCleanup.system,
                                  "user": JournalCleanup.prompt(wordings: wordings, languageTag: lang)].merging(
                                    ["wordings": wordings.joined(separator: "\n")], uniquingKeysWith: { a, _ in a }))
        case "journal.cleanupParse":
            guard let reply = string("reply"), let wordings = args["wordings"] as? [String] else { return #"{"error":"args"}"# }
            guard let suggestions = JournalCleanup.parse(reply, wordings: wordings, languageTag: lang) else {
                return #"{"error":"invalid"}"#
            }
            return CoreRead.json(suggestions)
        case "journal.cleanupApply":
            guard let wire = try? JSONDecoder().decode(CleanupWire.self, from: Data(json.utf8)) else { return #"{"error":"args"}"# }
            guard let count = try? await JournalCleanup.apply(store: store, suggestions: wire.suggestions, languageTag: lang)
            else { return #"{"error":"write"}"# }
            return CoreRead.json(["count": count])
        case "journal.assistantPrompt":
            guard let sentence = string("sentence") else { return #"{"error":"args"}"# }
            return CoreRead.json(["system": JournalCleanup.assistantSystem,
                                  "user": JournalCleanup.assistantPrompt(sentence, languageTag: lang)])
        case "journal.assistantParse":
            switch JournalCleanup.parseAssistant(string("reply") ?? "") {
            case .own(let own): return CoreRead.json(AssistantWire(own: own, catalogue: nil))
            case .catalogue(let id): return CoreRead.json(AssistantWire(own: nil, catalogue: id))
            case nil: return #"{"error":"invalid"}"#
            }
        default:
            return #"{"error":"unknownOp"}"#
        }
    }

    static func wire(_ hint: JournalInsights.Hint) -> HintWire {
        switch hint {
        case .weekdayPattern(let id): return HintWire(kind: "weekdayPattern", behaviourId: id)
        case .mostlyCarried(let id): return HintWire(kind: "mostlyCarried", behaviourId: id)
        case .unchanged(let id): return HintWire(kind: "unchanged", behaviourId: id)
        case .unchangedSeveral(let n): return HintWire(kind: "unchangedSeveral", count: n)
        case .manyQuestions(let n): return HintWire(kind: "manyQuestions", count: n)
        case .welcomeBack: return HintWire(kind: "welcomeBack")
        case .unsorted(let n): return HintWire(kind: "unsorted", count: n)
        case .newInCatalogue(let n): return HintWire(kind: "newInCatalogue", count: n)
        }
    }
}
