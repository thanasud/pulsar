import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Combine)
import Combine
#endif
import SemanticMemory
import StrandCore
import WhoopStore

/// A non-blocking race gate. Structured task groups wait for cancelled children to actually finish,
/// which would defeat the 2.5-second fallback when a C inference call cannot observe cancellation.
private actor SemanticSearchRace {
    private var continuation: CheckedContinuation<[SemanticHit]?, Never>?
    private var resolved = false
    private var resolvedValue: [SemanticHit]?

    func wait() async -> [SemanticHit]? {
        if resolved { return resolvedValue }
        return await withCheckedContinuation { continuation = $0 }
    }

    func resolve(_ value: [SemanticHit]?) {
        guard !resolved else { return }
        resolved = true
        resolvedValue = value
        continuation?.resume(returning: value)
        continuation = nil
    }
}

/// App-facing owner of the rebuildable semantic index. The canonical text stays in CoachMemory,
/// conversations and the journal database; this object only stores source metadata and Float16 vectors
/// in coach-semantic.sqlite. Creating the singleton never loads the bundled model.
@MainActor
final class CoachSemanticMemory: ObservableObject, SemanticMemoryCoordinator {
    static let shared = CoachSemanticMemory()

    /// Whether enough of the index is embedded for a semantic search to beat the keyword arm.
    ///
    /// Pure and `nonisolated` so it can be tested directly, like `documents(...)` and `chunkTexts(...)`: the rule
    /// is the part worth pinning, and the wiring around it is one call. An empty index answers `false` — there is
    /// nothing to search, which is also first launch and needs no special case.
    nonisolated static func shouldSearchSemantically(indexed: Int, pending: Int) -> Bool {
        let total = indexed + pending
        guard total > 0 else { return false }
        return Double(indexed) / Double(total) >= minimumEmbeddedShareForSemanticSearch
    }

    /// Below this share of the index being embedded, semantic search is skipped in favour of the keyword arm.
    ///
    /// Derived from the rebuild-degradation curve rather than chosen: see the gate in `retrieve` for the
    /// measurements and for why the value sits above the measured crossing point instead of on it.
    nonisolated static let minimumEmbeddedShareForSemanticSearch = 0.60

    /// What the coach screen says about its memory while a reply is on its way, or nil when there is nothing to say.
    /// One resolver for the one fact, so the line never disagrees with the gate `retrieve` applies.
    var chatStatusLine: String? {
        guard provider != nil, isEnabled, CoachFeaturePrefs.isEnabled else { return nil }
        if isPreparingModel { return String(localized: "Memory is loading…") }
        let indexed = status.indexedDocuments, pending = status.pendingDocuments
        guard indexed + pending > 0,
              !Self.shouldSearchSemantically(indexed: indexed, pending: pending) else { return nil }
        // A formatted percent goes in as text: a literal percent sign in a catalogue key is a format trap.
        let share = (Double(indexed) / Double(indexed + pending)).formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "Memory is still being built (\(share)). This answer uses keywords.")
    }

    static let enabledKey = "coach.semanticMemory.enabled"
    /// "Memory always ready": the model loads when the app opens and stays while it is open.
    static let keepReadyKey = "coach.semanticMemory.keepReady"
    /// How long a question waits for a model that is still loading before it is answered without memory. A loaded
    /// model keeps the old 2.5-second budget; a cold one used to lose that race by construction, so the coach
    /// answered from keywords exactly when it mattered most.
    nonisolated static let coldModelBudgetMilliseconds = 15_000
    nonisolated static let warmModelBudgetMilliseconds = 2_500
    private static let lastRunStateKey = "lastRunAt"
    private static let lastErrorStateKey = "lastError"
    private static let indexedKinds = Set(SemanticSourceKind.allCases)

    @Published private(set) var status = SemanticIndexStatus(
        modelID: "nomic-embed-text-v2-moe-q4_k_m",
        indexedDocuments: 0,
        pendingDocuments: 0,
        byteSize: 0,
        lastRunAt: nil,
        lastError: nil,
        isModelLoaded: false
    )
    @Published private(set) var lastRetrievalMode: CoachSemanticRetrievalMode = .unavailable
    /// Session-local counters behind the Expert card's retrieval row. Measurement only — see
    /// `CoachSemanticTelemetry`. Never persisted, never sent anywhere.
    @Published private(set) var telemetry = CoachSemanticTelemetry()
    @Published private(set) var selfTestSummary: String?
    @Published private(set) var isIndexing = false
    @Published private(set) var isManualIndexing = false
    /// Why indexing is paused right now (low power mode, low battery, too warm), or nil when it is not.
    @Published private(set) var pausedReason: IndexingPace.Reason?
    /// True while a question waits for the model to load, so the coach can say "memory is loading".
    @Published private(set) var isPreparingModel = false
    /// What the memory holds, per source kind, for the memory page.
    @Published private(set) var kindCounts: [SemanticSourceKind: (indexed: Int, pending: Int)] = [:]
    /// When the last run on the charger (the nightly task) ended, if one ever did.
    @Published private(set) var lastNightRunAt: Date?
    static let lastNightRunStateKey = "lastNightRun"

    /// The device state the pace rule reads. Each platform installs its own reader (iOS: battery, low power mode,
    /// thermal state; Android: what Kotlin hands the core); the default knows only the thermal state.
    static var deviceConditions: @MainActor (IndexingConditions.Context) -> IndexingConditions = { context in
        IndexingConditions(context: context, isCharging: context == .chargingWindow, batteryLevel: nil,
                           isLowPowerMode: false, thermal: CoachSemanticMemory.currentThermal())
    }

    nonisolated static func currentThermal() -> IndexingConditions.Thermal {
        #if canImport(Darwin)
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
        #else
        return .nominal
        #endif
    }

    /// Whether an embedding model is installed (always on iPhone; on Android once its file is downloaded).
    var hasModel: Bool { provider != nil }

    var keepReady: Bool {
        get { UserDefaults.standard.bool(forKey: Self.keepReadyKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.keepReadyKey)
            objectWillChange.send()
            Task { await applyKeepReady() }
        }
    }

    var semanticIndexStatus: SemanticIndexStatus { status }

    var isEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: Self.enabledKey) == nil
                ? true
                : UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if !newValue { Task { await unload() } }
            objectWillChange.send()
        }
    }

    private let store: SemanticIndexStore?
    private var provider: (any TextEmbeddingProvider)?
    /// The days in words the night last read (`dayPicturesChanged`); nil until it has, so a reconcile in between
    /// leaves the stored pictures alone instead of removing them.
    private var dayPictures: [DayPicture.Picture]?
    /// The last question `retrieve` embedded, so the routing of the same turn need not embed it again.
    private var lastQueryVector: (question: String, vector: [Float])?
    private var liveDocuments: [String: SemanticDocument] = [:]
    /// Meaningful words per live document, for the keyword arm of retrieval. Held beside the documents
    /// because `lexicalHits` used to tokenise every document on every question — the same text, the same
    /// tokens, thousands of times per session. Rebuilt whenever `liveDocuments` is.
    private var liveTokens: [String: Set<String>] = [:]
    /// What this process last handed to the store, as `documentID → contentHash`, so a reconcile can
    /// write only what changed. Deliberately in-memory: on a cold start nothing is known to be
    /// enqueued, the first reconcile writes everything, and SQLite's own UPSERT keeps that idempotent.
    private var enqueuedHashes: [String: String] = [:]
    /// The scope set the last successful reconcile was built for. A revocation has to force the deletes
    /// even when no document text changed.
    private var lastAllowedScopes: Set<SemanticConsentScope>?
    private var activeWork: Task<Void, Never>?
    private var indexingActivityCount = 0
    /// Whether the app is in front, set the moment the platform says so. A background run reads it to release the
    /// model when it ends, and `appBecameActive` reads it with `foregroundGeneration` so a return to the app that the
    /// wearer already left again starts nothing.
    private var inForeground = false
    private var foregroundGeneration = 0
    /// A run the wearer started (iOS 26 continued build, Android "build now"): leaving the app does not stop it,
    /// only "Stop indexing", a consent change or turning the memory off does.
    private var protectedWork = false
    private static let dayPicturesStateKey = "dayPictures"

    private init() {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let directory = base.appendingPathComponent("com.noopapp.noop", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = try? SemanticIndexStore(path: directory
            .appendingPathComponent("coach-semantic.sqlite").path)

        #if os(iOS) && !NOOP_CORE
        // The model is a download of its own since 2026-12-12 (`CoachMemoryModelDownload`); without it the memory
        // answers with keywords until the wearer fetches it.
        provider = CoachMemoryModelDownload.installedModelURL.map { NomicTextEmbeddingProvider(modelURL: $0) }
        #else
        provider = nil
        #endif
        Task { await refreshStatus() }
    }

    /// Installs the embedding model where the platform supplies it later than launch (Android, once the model file
    /// is on the device). Rows already embedded with another model are marked pending by the store.
    func install(provider newProvider: any TextEmbeddingProvider) async {
        // Android installs on every return to the app; the same model stays as it is, loaded or not.
        if let provider, provider.modelID == newProvider.modelID { return }
        activeWork?.cancel()
        activeWork = nil
        await provider?.unload()
        provider = newProvider
        if let store { try? await store.invalidate(modelID: newProvider.modelID, dimensions: newProvider.dimensions) }
        await applyKeepReady()
        await refreshStatus()
    }

    /// Takes the model away (the wearer deleted its file): work stops, the model is released and the memory answers
    /// with keywords. The index stays and waits for a model again.
    func uninstallModel() async {
        activeWork?.cancel()
        activeWork = nil
        await provider?.unload()
        provider = nil
        await refreshStatus()
    }

    /// Marks the app as in front, before any await of the caller, and returns the mark `appBecameActive` checks.
    func markForeground() -> Int {
        inForeground = true
        foregroundGeneration += 1
        return foregroundGeneration
    }

    /// The app came to the front: with "always ready" the model loads now, and the backlog is worked at the
    /// daily-use pace while the app stays open. `generation` is the mark `markForeground` gave before the caller's
    /// reconcile: when the app was left again meanwhile, nothing starts.
    func appBecameActive(generation: Int?) {
        if let generation, generation != foregroundGeneration || !inForeground { return }
        guard provider != nil, isEnabled, CoachFeaturePrefs.isEnabled else { return }
        Task { await applyKeepReady() }
        startBacklogWork(context: .foreground)
    }

    /// The app left the front: work stops and the model is released, whatever "always ready" says. A phone frees a
    /// 330 MB process first, and the nightly window on the charger is where the big work belongs. A run the wearer
    /// started goes on (iOS 26 continued build); it releases the model itself when it ends.
    func appWentToBackground() async {
        inForeground = false
        foregroundGeneration += 1
        if protectedWork { return }
        activeWork?.cancel()
        activeWork = nil
        await releaseModel()
    }

    /// Releases the model and clears "always ready" on it, so an idle unload can fire again; `applyKeepReady` sets it
    /// once the app is in front again.
    private func releaseModel() async {
        await (provider as? EmbeddingRuntimeControl)?.setKeepLoaded(false)
        await provider?.unload()
        await refreshStatus()
    }

    private func applyKeepReady() async {
        guard let control = provider as? EmbeddingRuntimeControl else { return }
        let keep = keepReady && isEnabled && CoachFeaturePrefs.isEnabled
        await control.setKeepLoaded(keep)
        if keep {
            try? await provider?.prepare()
            await refreshStatus()
        }
    }

    func enqueueSemanticDocuments(_ documents: [SemanticDocument]) async {
        guard let store else { return }
        try? await store.enqueue(documents)
        await refreshStatus()
    }

    func purgeSemanticScopes(_ scopes: Set<SemanticConsentScope>) async {
        guard let store else { return }
        try? await store.remove(scopes: scopes)
        liveDocuments = liveDocuments.filter { !scopes.contains($0.value.consentScope) }
        await refreshStatus()
    }

    /// The scopes are derived from the same coarse privacy choices that gate tools and prompt context.
    /// The master consent is checked by the caller before this method is reached.
    static func allowedScopes(for consent: ToolConsent) -> Set<SemanticConsentScope> {
        var scopes: Set<SemanticConsentScope> = []
        if consent.enabled.contains(.memory) { scopes.insert(.memory) }
        if consent.enabled.contains(.logs) { scopes.insert(.personalLogs) }
        if consent.enabled.contains(.sensitiveLogs) { scopes.insert(.sensitiveLogs) }
        if consent.enabled.contains(.patterns) { scopes.insert(.patterns) }
        return scopes
    }

    /// Reconcile canonical sources into the queue without loading Nomic. Missing sources and revoked
    /// scopes are removed before any future search can observe them.
    ///
    /// This runs on the send path, before the request goes out, so it is deliberately incremental. It
    /// used to rebuild every document and then UPSERT **all** of them — the whole retained history, up
    /// to 50 conversations of 200 messages each — plus a full-table scan to find deletions, on every
    /// single message. The reconciliation is the same; only the rows that actually changed are written.
    func reconcile(conversations: [CoachConversation],
                   journalEntries: [JournalEntry],
                   allowedScopes: Set<SemanticConsentScope>) async {
        guard let store else { return }
        guard isEnabled, CoachFeaturePrefs.isEnabled, !allowedScopes.isEmpty else {
            try? await store.remove(scopes: Set(SemanticConsentScope.allCases).subtracting(allowedScopes))
            if allowedScopes.isEmpty { try? await store.clear() }
            liveDocuments = [:]
            liveTokens = [:]
            enqueuedHashes = [:]
            lastAllowedScopes = allowedScopes
            await unload()
            await refreshStatus()
            return
        }

        // Snapshot on the main actor, then build off it: assembling and chunking every document is pure
        // CPU proportional to the WHOLE history, and it sits between the user's tap and the request.
        let facts = CoachMemory.shared.facts
        let proposals = CoachPlanStore.shared.proposals
        // A new process has not read the days yet: the pictures the night stored are the live ones, so they are
        // neither swept as orphans nor dropped from a search.
        if dayPictures == nil { dayPictures = await storedDayPictures() }
        let pictures = dayPictures ?? []
        let documents = await Task.detached(priority: .userInitiated) {
            Self.documents(facts: facts,
                           conversations: conversations,
                           journalEntries: journalEntries,
                           proposals: proposals,
                           allowedScopes: allowedScopes,
                           dayPictures: pictures)
        }.value

        liveDocuments = Dictionary(documents.map { ($0.documentID, $0) },
                                   uniquingKeysWith: { first, _ in first })
        // Tokens for the keyword arm, computed once per document version rather than per question.
        liveTokens = liveDocuments.mapValues { CoachMemory.tokens($0.text) }

        let delta = Self.delta(of: Array(liveDocuments.values), since: enqueuedHashes)
        let hashes = delta.hashes
        let changed = delta.changed
        let scopesChanged = lastAllowedScopes != allowedScopes
        let idsChanged = delta.idsChanged

        do {
            if scopesChanged {
                try await store.remove(scopes: Set(SemanticConsentScope.allCases)
                    .subtracting(allowedScopes))
            }
            if !changed.isEmpty { try await store.enqueue(changed) }
            if idsChanged || scopesChanged {
                // Before the night has read the days, the stored pictures are left as they are.
                try await store.removeDocuments(notIn: Set(hashes.keys),
                                                sourceKinds: dayPictures == nil
                                                    ? Self.indexedKinds.subtracting([.dayPicture])
                                                    : Self.indexedKinds)
            }
            if let provider, !changed.isEmpty || scopesChanged {
                try await store.invalidate(modelID: provider.modelID, dimensions: provider.dimensions)
            }
            try await store.setState(nil, for: Self.lastErrorStateKey)
            // Only once the writes landed: a throw must not leave us believing rows were enqueued.
            enqueuedHashes = hashes
            lastAllowedScopes = allowedScopes
        } catch {
            try? await store.setState(error.localizedDescription, for: Self.lastErrorStateKey)
        }
        await refreshStatus()
    }

    /// Immediate queue update for remember/edit/forget. This deliberately stops after SQLite metadata;
    /// it never prepares the model just because a fact changed.
    func memoryFactsChanged(_ facts: [CoachMemory.MemoryFact]) async {
        // The store is only touched inside `applyKindUpdate`; without one there is nothing to update.
        guard store != nil else { return }
        let allowed = UserDefaults.standard.bool(forKey: "ai.dataConsent")
            && ToolConsent.load().enabled.contains(.memory)
        guard allowed, isEnabled, CoachFeaturePrefs.isEnabled else {
            await applyKindUpdate([], kinds: [.memoryFact])
            return
        }
        let changed = await Task.detached(priority: .userInitiated) {
            Self.memoryDocuments(facts)
        }.value
        await applyKindUpdate(changed, kinds: [.memoryFact])
    }

    /// Queue-only journal refresh used after a native answer is written or removed. The caller passes
    /// the merged canonical journal, so deleting a native override correctly reveals an imported row
    /// when one exists instead of blindly deleting that source.
    func journalEntriesChanged(_ entries: [JournalEntry]) async {
        await journalEntriesChanged { entries }
    }

    /// The same refresh, taking the journal as a closure so the read happens ONLY on the path that
    /// consumes it.
    ///
    /// Reading the merged journal means every imported source id plus the native rows over 4000 days,
    /// and the caller cannot know whether any of it will be used: with the index off, or journal scopes
    /// unconsented, this method wants no entries at all — it only purges. Passing the array had every
    /// caller pay that read up front regardless, which on the journal-write path was the bulk of a
    /// user-visible stall. Behaviour is otherwise identical to the array form.
    func journalEntriesChanged(_ provide: () async -> [JournalEntry]) async {
        guard store != nil else { return }
        let consent = ToolConsent.load()
        let masterAllowed = UserDefaults.standard.bool(forKey: "ai.dataConsent")
        let scopes = masterAllowed ? Self.allowedScopes(for: consent) : []
        let allowedJournalScopes = scopes.intersection([.personalLogs, .sensitiveLogs])
        let kinds: Set<SemanticSourceKind> = [.journalQuestion, .journalNote]
        guard !allowedJournalScopes.isEmpty, isEnabled, CoachFeaturePrefs.isEnabled else {
            await applyKindUpdate([], kinds: kinds)
            return
        }
        // Off the main actor, for the reason `reconcile` already states: assembling and chunking these
        // documents is pure CPU proportional to the WHOLE journal, and this runs while the user is
        // tapping chips. It was inline here, so a long logging session paid for it between taps.
        let entries = await provide()
        let changed = await Task.detached(priority: .userInitiated) {
            Self.documents(facts: [], conversations: [], journalEntries: entries,
                           proposals: [], allowedScopes: allowedJournalScopes)
        }.value
        await applyKindUpdate(changed, kinds: kinds)
    }

    /// Same no-model queue update for chat titles, summaries, the user's own turns, what the coach said with the
    /// reply to it and the coach's unanswered questions, so a deleted conversation or an answered question leaves the
    /// index at once.
    func conversationsChanged(_ conversations: [CoachConversation]) async {
        // The store is only touched inside `applyKindUpdate`; without one there is nothing to update.
        guard store != nil else { return }
        let allowed = UserDefaults.standard.bool(forKey: "ai.dataConsent")
            && ToolConsent.load().enabled.contains(.memory)
        let kinds: Set<SemanticSourceKind> = [.conversationTitle, .conversationSummary, .userMessage,
                                              .coachStatement, .openThread]
        guard allowed, isEnabled, CoachFeaturePrefs.isEnabled else {
            await applyKindUpdate([], kinds: kinds)
            return
        }
        // Detached for the same reason as the journal path above: this runs on every sent message, and
        // the build walks every indexed conversation.
        let changed = await Task.detached(priority: .userInitiated) {
            Self.documents(facts: [], conversations: conversations, journalEntries: [],
                           proposals: [], allowedScopes: [.memory])
        }.value
        await applyKindUpdate(changed, kinds: kinds)
    }

    /// Queue-only update for recommendation outcomes and derived habit hypotheses. Rejections,
    /// non-completion and the three post-completion effect choices remain distinct in the source text.
    /// As with journal/chat changes, this method never prepares or loads the embedding model.
    func recommendationsChanged(_ proposals: [PlanProposal]) async {
        // The store is only touched inside `applyKindUpdate`; without one there is nothing to update.
        guard store != nil else { return }
        let allowed = UserDefaults.standard.bool(forKey: "ai.dataConsent")
            && ToolConsent.load().enabled.contains(.patterns)
        let kinds: Set<SemanticSourceKind> = [.recommendationFeedback, .habitHypothesis]
        guard allowed, isEnabled, CoachFeaturePrefs.isEnabled else {
            await applyKindUpdate([], kinds: kinds)
            return
        }
        let changed = Self.documents(facts: [],
                                     conversations: [],
                                     journalEntries: [],
                                     proposals: proposals,
                                     allowedScopes: [.patterns])
        await applyKindUpdate(changed, kinds: kinds)
    }

    /// Queue-only update for the days in words (`DayPicture`), read by the nightly run. They carry the wearer's
    /// figures as words and journal answers, so they need the patterns consent; the caller has already left out
    /// journal answers the wearer did not allow.
    func dayPicturesChanged(_ pictures: [DayPicture.Picture]) async {
        guard store != nil else { return }
        let allowed = UserDefaults.standard.bool(forKey: "ai.dataConsent")
            && ToolConsent.load().enabled.contains(.patterns)
        guard allowed, isEnabled, CoachFeaturePrefs.isEnabled else {
            dayPictures = []
            await storeDayPictures([])
            await applyKindUpdate([], kinds: [.dayPicture])
            return
        }
        dayPictures = pictures
        await storeDayPictures(pictures)
        let changed = await Task.detached(priority: .utility) {
            Self.documents(facts: [], conversations: [], journalEntries: [], proposals: [],
                           allowedScopes: [.patterns], dayPictures: pictures)
                .filter { $0.sourceKind == .dayPicture }
        }.value
        await applyKindUpdate(changed, kinds: [.dayPicture])
    }

    /// The pictures as the night last stored them, or nil when it never did.
    private func storedDayPictures() async -> [DayPicture.Picture]? {
        guard let store, let raw = try? await store.state(for: Self.dayPicturesStateKey),
              let data = raw.data(using: .utf8),
              let pairs = try? JSONDecoder().decode([[String]].self, from: data) else { return nil }
        return pairs.compactMap { $0.count == 2 ? DayPicture.Picture(day: $0[0], text: $0[1]) : nil }
    }

    private func storeDayPictures(_ pictures: [DayPicture.Picture]) async {
        guard let store else { return }
        let pairs = pictures.map { [$0.day, $0.text] }
        let raw = (try? JSONEncoder().encode(pairs)).flatMap { String(data: $0, encoding: .utf8) }
        try? await store.setState(raw, for: Self.dayPicturesStateKey)
    }

    /// One answer to "is this journal entry private?" for the documents and the days in words alike: the question and
    /// its notes together.
    nonisolated static func isSensitiveJournal(_ entry: JournalEntry) -> Bool {
        CoachSensitiveJournalPolicy.isSensitive(label: entry.question + " " + (entry.notes ?? ""))
    }

    /// What a reconcile actually has to write, given what was last enqueued.
    ///
    /// This is the whole of the incremental behaviour, kept pure so it can be pinned by a test without a
    /// store, a model or a disk: a reconcile over unchanged sources must come out with nothing to write.
    /// `contentHash` re-hashes the text on every read, so each document's is taken exactly once here.
    nonisolated static func delta(
        of documents: [SemanticDocument],
        since enqueuedHashes: [String: String]
    ) -> (changed: [SemanticDocument], hashes: [String: String], idsChanged: Bool) {
        var hashes: [String: String] = [:]
        hashes.reserveCapacity(documents.count)
        var changed: [SemanticDocument] = []
        for document in documents {
            let hash = document.contentHash
            hashes[document.documentID] = hash
            if enqueuedHashes[document.documentID] != hash { changed.append(document) }
        }
        // Deletions need the full scan only when the live SET changed; an edit alone can't orphan a row.
        return (changed, hashes, Set(hashes.keys) != Set(enqueuedHashes.keys))
    }

    /// Replace every live document of `kinds` with `documents`, in the store and in the caches that
    /// mirror it. The four "one source changed" entry points above all do exactly this — including
    /// their consent-revoked branches, which are the same call with an empty set.
    ///
    /// The bookkeeping is the point of having one copy: `liveTokens` must follow `liveDocuments` or the
    /// keyword arm ranks against stale text, and `enqueuedHashes` must forget these ids or the next
    /// reconcile would trust a hash for a row this method just deleted.
    private func applyKindUpdate(_ documents: [SemanticDocument],
                                 kinds: Set<SemanticSourceKind>) async {
        guard let store else { return }
        liveDocuments = liveDocuments.filter { !kinds.contains($0.value.sourceKind) }
        liveTokens = liveTokens.filter { liveDocuments[$0.key] != nil }
        for document in documents {
            liveDocuments[document.documentID] = document
            liveTokens[document.documentID] = CoachMemory.tokens(document.text)
        }
        for (id, hash) in enqueuedHashes where liveDocuments[id]?.contentHash != hash {
            enqueuedHashes[id] = nil
        }
        if !documents.isEmpty { try? await store.enqueue(documents) }
        try? await store.removeDocuments(notIn: Set(documents.map(\.documentID)), sourceKinds: kinds)
        for document in documents { enqueuedHashes[document.documentID] = document.contentHash }
        await refreshStatus()
    }

    /// Coach-open prewarm. Indexing starts asynchronously and never gates navigation or the composer.
    func prewarm(conversations: [CoachConversation],
                 journalEntries: [JournalEntry],
                 allowedScopes: Set<SemanticConsentScope>) async {
        await reconcile(conversations: conversations,
                        journalEntries: journalEntries,
                        allowedScopes: allowedScopes)
        guard provider != nil, isEnabled, CoachFeaturePrefs.isEnabled else { return }
        startBacklogWork(context: .foreground)
    }

    /// Embeds the question, searches, and fuses semantic with exact keyword ranking. If the model misses
    /// the 2.5-second turn budget, the caller gets keyword retrieval now while the warm-up continues for
    /// the next question.
    ///
    /// The question is embedded FIRST and the indexing backlog is worked afterwards, in the background.
    /// It used to be the other way round — up to 64 documents embedded inside the same 2.5-second race,
    /// before the question itself was even looked at — so on a cold model or with any backlog the race
    /// was lost by construction: the user waited the full budget and still got the keyword fallback.
    /// Searching an index that is a few documents behind is a far better trade than not searching at all.
    func retrieve(question: String,
                  conversations: [CoachConversation],
                  journalEntries: [JournalEntry],
                  allowedScopes: Set<SemanticConsentScope>) async -> CoachSemanticRetrieval {
        // Stamped here rather than inside `finish`, because the turn includes the reconcile below and the
        // keyword arm — both of which run before any embedding does. Passed explicitly to `finish` instead of
        // parked in a property: a property holding "when the current turn began" means nothing between turns.
        let startedAt = DispatchTime.now().uptimeNanoseconds
        await reconcile(conversations: conversations,
                        journalEntries: journalEntries,
                        allowedScopes: allowedScopes)
        let lexical = lexicalHits(question: question, allowedScopes: allowedScopes)
        guard isEnabled, CoachFeaturePrefs.isEnabled, let provider, let store else {
            return finish(handoffContext(from: lexical, requestedScopes: allowedScopes),
                          mode: lexical.isEmpty ? .unavailable : .keywordFallback,
                          startedAt: startedAt)
        }

        // Too little of the index is embedded to search it honestly — answer from the keyword arm instead.
        //
        // A model change calls `invalidate`, which marks every row of the old model `pending`, and `search`
        // skips those. So for a while the index is genuinely part-empty, and measurement says what that costs:
        // nDCG@8 runs 0.302 / 0.387 / 0.444 / 0.508 / 0.576 / 0.713 at 25 / 40 / 50 / 60 / 75 / 100 % embedded,
        // against 0.479 for the keyword arm alone. Below roughly 55 % the semantic arm is simply worse than not
        // using it.
        //
        // The reason a threshold is needed rather than nothing at all: the pipeline does not notice. False
        // abstention stays at 0.00 and it emits eight lines at every fraction, so a quarter-built index hands
        // the coach a full-looking context at less than half the quality. It never says it is missing three
        // quarters of its evidence — the failure mode is confidence, not silence.
        //
        // 0.60 rather than the measured 0.55 crossing: six points do not justify two decimal places, and the
        // error is deliberately on the side of never sitting in the region where semantic retrieval loses. The
        // cost is a narrow band, 55–60 %, where the keyword arm is used while the semantic one would have been
        // marginally better.
        //
        // The same test covers first launch (nothing embedded yet) without a special case, and it does not
        // misfire on ordinary incremental indexing: a handful of newly enqueued chunks against a populated index
        // is a negligible share. A SMALL index that is genuinely half-embedded does gate — correctly, because
        // the curve is about completeness and not about cause.
        let counts = (try? await store.counts()) ?? (indexed: 0, pending: 0)
        if !Self.shouldSearchSemantically(indexed: counts.indexed, pending: counts.pending) {
            return finish(handoffContext(from: lexical, requestedScopes: allowedScopes),
                          mode: lexical.isEmpty ? .unavailable : .keywordFallback,
                          startedAt: startedAt)
        }

        let race = SemanticSearchRace()
        let warm = await (provider as? EmbeddingRuntimeControl)?.isLoaded() ?? true
        let budget = warm ? Self.warmModelBudgetMilliseconds : Self.coldModelBudgetMilliseconds
        if !warm { isPreparingModel = true }
        defer { isPreparingModel = false }
        Task { [weak self] in
                do {
                    // Timed around the embedding alone, not the search: the embedding is what the 2.5-second
                    // budget is actually spent on, and it is the number that says whether the budget is the
                    // problem. The sample is recorded even when the race has already been lost — a turn that
                    // times out is precisely the measurement worth keeping.
                    let startedAt = DispatchTime.now().uptimeNanoseconds
                    let vector = try await provider.embedQuery(question)
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
                    self?.recordQueryEmbed(milliseconds: elapsed)
                    self?.lastQueryVector = (question, vector)
                    let hits = try await store.search(vector: vector,
                                                      allowedScopes: allowedScopes,
                                                      limit: 32)
                    await race.resolve(hits)
                } catch {
                    try? await store.setState(error.localizedDescription,
                                              for: Self.lastErrorStateKey)
                    await race.resolve(nil)
                }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(budget))
            await race.resolve(nil)
        }
        let semantic = await race.wait()
        // Whichever way the race went, the backlog still needs working — after the answer is under way,
        // never in front of it.
        startBacklogWork(context: .foreground)

        guard let semantic else {
            await refreshStatus()
            return finish(handoffContext(from: lexical, requestedScopes: allowedScopes),
                          mode: lexical.isEmpty ? .unavailable : .keywordFallback,
                          startedAt: startedAt)
        }
        // `rescueSlots: 0` — the two guaranteed tail slots are given up, and this is the one retrieval change
        // that survived a frozen-holdout read.
        //
        // The slots were kept for "an exact name, date or number that the embedding missed". Measured on a
        // 404-query corpus, they cost rather than buy: removing them is +0.008 nDCG@8 on the development half
        // ([+0.003, +0.011]) and +0.008 on the frozen holdout ([+0.002, +0.017]) — small, but confirmed on data
        // it was not chosen on, which is more than any ADDITION to this pipeline managed.
        //
        // Two measurements explain why, and they are worth keeping next to the change. Improving the arm that
        // fills the slots (IDF weighting plus numeric and date tokens) is +0.000 on both halves: two guaranteed
        // places at the end cannot express a better ranking, however good the arm behind them gets. And the
        // `numeric` category — the one built precisely for the case the slots exist for — is marginally BETTER
        // without them (0.803 against 0.797). The mechanism was not serving the purpose it was kept for.
        //
        // What is genuinely given up: a source the semantic arm did not return at all can no longer enter on
        // keyword evidence alone. That capability is real, and on this corpus it is worth less than the two
        // slots it costs. `fuse` keeps the mechanism and its tests, so re-enabling it is a one-argument change
        // if a future corpus disagrees.
        //
        // Unaffected: when the model loses the 2.5-second race there is no semantic arm at all, and `fuse`
        // returns the keyword ranking in full — `testWithoutSemanticHitsTheLexicalOrderSurvives` pins that, and
        // it is the path that matters most, since losing the race costs −0.285.
        let fused = SemanticRanking.fuse(semantic: semantic,
                                         lexical: lexical,
                                         limit: 8,
                                         rescueSlots: 0)
        await refreshStatus()
        return finish(handoffContext(from: fused, requestedScopes: allowedScopes),
                      mode: .semantic,
                      startedAt: startedAt)
    }

    /// The nightly task on the charger and every other long run: reconciles, then works the backlog until it is
    /// empty, the window closes or the pace rule says stop. `limit` nil means no limit; each row is committed on its
    /// own, so expiration can cancel between rows without leaving a half-written batch.
    func performMaintenance(conversations: [CoachConversation],
                            journalEntries: [JournalEntry],
                            allowedScopes: Set<SemanticConsentScope>,
                            limit: Int?,
                            context: IndexingConditions.Context) async {
        await reconcile(conversations: conversations,
                        journalEntries: journalEntries,
                        allowedScopes: allowedScopes)
        guard provider != nil, isEnabled, CoachFeaturePrefs.isEnabled else { return }
        activeWork?.cancel()
        let work = Task { [weak self] in
            guard let self else { return }
            _ = await self.workBacklog(context: context, maxRows: limit)
        }
        activeWork = work
        let userStarted = context == .userStarted
        if userStarted {
            protectedWork = true
            isManualIndexing = true
        }
        await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        if userStarted {
            protectedWork = false
            isManualIndexing = false
        }
        if activeWork == work { activeWork = nil }
        if context == .chargingWindow, let store {
            // Stamped whatever the queue held: a night with nothing left to embed still ran.
            let now = String(Date().timeIntervalSince1970)
            try? await store.setState(now, for: Self.lastNightRunStateKey)
            try? await store.setState(now, for: Self.lastRunStateKey)
        }
        // A run behind the app (the night, a continued build) leaves no 330 MB model loaded behind it.
        if !inForeground { await releaseModel() } else { await refreshStatus() }
    }

    /// Starts working the backlog in the background unless a run is already going.
    private func startBacklogWork(context: IndexingConditions.Context) {
        guard provider != nil, isEnabled, CoachFeaturePrefs.isEnabled else { return }
        if let activeWork, !activeWork.isCancelled, isIndexing { return }
        activeWork?.cancel()
        activeWork = Task { [weak self] in
            guard let self else { return }
            _ = await self.workBacklog(context: context, maxRows: nil)
        }
    }

    /// Starts a user-requested foreground build that keeps taking small, cancellable batches until the
    /// current queue is empty. Canonical sources must be reconciled immediately before this is called.
    func startManualIndexing() {
        guard isEnabled, CoachFeaturePrefs.isEnabled, provider != nil else { return }
        activeWork?.cancel()
        activeWork = Task { [weak self] in
            guard let self else { return }
            await self.runManualIndexing()
        }
    }

    func cancelManualIndexing() {
        guard isManualIndexing else { return }
        activeWork?.cancel()
        activeWork = nil
        isManualIndexing = false
    }

    func rebuild() async {
        guard let store else { return }
        activeWork?.cancel()
        try? await store.clear()
        if liveDocuments.isEmpty {
            // Nothing to put back yet: the next reconcile has to write everything again.
            enqueuedHashes = [:]
            lastAllowedScopes = nil
        }
        if !liveDocuments.isEmpty { try? await store.enqueue(Array(liveDocuments.values)) }
        await refreshStatus()
        startManualIndexing()
    }

    func deleteIndex() async {
        activeWork?.cancel()
        activeWork = nil
        if let store { try? await store.clear() }
        // The store is empty, so nothing is enqueued any more: the next reconcile writes every document again
        // instead of finding nothing changed and leaving the index at 0.
        enqueuedHashes = [:]
        lastAllowedScopes = nil
        liveDocuments = [:]
        liveTokens = [:]
        await unload()
    }

    func runModelSelfTest() async {
        #if os(iOS) && !NOOP_CORE
        guard isEnabled, CoachFeaturePrefs.isEnabled,
              let provider = provider as? NomicTextEmbeddingProvider else {
            selfTestSummary = "Model check unavailable while semantic memory is disabled."
            return
        }
        selfTestSummary = "Model check running…"
        do {
            let result = try await provider.runRetrievalSelfTest()
            selfTestSummary = result.passed
                ? "Passed: semantic \(result.semanticCorrect)/\(result.total), keyword \(result.keywordCorrect)/\(result.total); exact queries preserved."
                : "Needs review: semantic \(result.semanticCorrect)/\(result.total), keyword \(result.keywordCorrect)/\(result.total); exact queries \(result.exactQueriesPreserved ? "preserved" : "regressed")."
        } catch {
            selfTestSummary = "Model check failed: \(error.localizedDescription)"
        }
        await refreshStatus()
        #else
        selfTestSummary = "The Nomic runtime is currently shipped on iOS only."
        #endif
    }

    /// Stops every run, a wearer-started one included, and releases the model (a consent change, the memory turned
    /// off, the phone too warm or short of memory).
    func unload() async {
        activeWork?.cancel()
        activeWork = nil
        await releaseModel()
    }

    /// Works the queue in batches at the pace `IndexingPace` allows, until it is empty, `maxRows` rows are done,
    /// the task is cancelled or the device says stop. A pending row whose source is no longer live is dropped and a
    /// row whose text changed is queued again, instead of being skipped on every pass: a skipped row at the head of
    /// the queue used to stop every run before it reached the rows behind it.
    @discardableResult
    private func workBacklog(context: IndexingConditions.Context, maxRows: Int?) async -> Int {
        // Only after a reconcile in this process: before it `liveDocuments` is empty, and every pending row would
        // read as an orphan and be dropped.
        guard let provider, let store, isEnabled, CoachFeaturePrefs.isEnabled, lastAllowedScopes != nil else { return 0 }
        indexingActivityCount += 1
        isIndexing = true
        defer {
            indexingActivityCount = max(0, indexingActivityCount - 1)
            isIndexing = indexingActivityCount > 0
        }
        var processed = 0
        var stalledPasses = 0
        do {
            while !Task.isCancelled {
                if let maxRows, processed >= maxRows { break }
                let pace = IndexingPace.decide(Self.deviceConditions(context),
                                               processorCount: ProcessInfo.processInfo.activeProcessorCount)
                guard case let .run(threads, batchSize, pause) = pace else {
                    if case let .stop(reason) = pace { pausedReason = reason }
                    break
                }
                pausedReason = nil
                await (provider as? EmbeddingRuntimeControl)?.setThreadBudget(threads)
                let take = maxRows.map { min(batchSize, $0 - processed) } ?? batchSize
                let pending = try await store.pending(limit: take)
                if pending.isEmpty { break }
                let processedBeforePass = processed
                try await provider.prepare()
                var orphans: [String] = []
                var changed: [SemanticDocument] = []
                for item in pending {
                    try Task.checkCancellation()
                    guard let document = liveDocuments[item.documentID] else {
                        // Pictures this process never read are not orphans; they wait for the night.
                        if item.sourceKind == .dayPicture, dayPictures == nil { continue }
                        orphans.append(item.documentID)
                        continue
                    }
                    guard document.contentHash == item.contentHash else {
                        changed.append(document)
                        continue
                    }
                    let vectors = try await provider.embedDocuments([document.text])
                    guard let vector = vectors.first else { continue }
                    // llama.cpp cannot observe Swift cancellation while it is inside the C encode call.
                    // Re-check before committing so an expired background task never writes after expiry.
                    try Task.checkCancellation()
                    try await store.storeEmbedding(documentID: item.documentID,
                                                   contentHash: item.contentHash,
                                                   modelID: provider.modelID,
                                                   vector: vector)
                    processed += 1
                }
                if !orphans.isEmpty { try await store.remove(documentIDs: orphans) }
                if !changed.isEmpty { try await store.enqueue(changed) }
                await refreshProgressCounts()
                // A pass that stores and drops nothing fetches the same rows again (a model that returns no vector
                // for a row): after two such passes in a row the run stops, as the manual build did before the pace
                // rule. One is allowed, since a pass that only re-queued changed rows embeds them on the next.
                stalledPasses = (processed > processedBeforePass || !orphans.isEmpty) ? 0 : stalledPasses + 1
                try await store.setState(String(Date().timeIntervalSince1970), for: Self.lastRunStateKey)
                if context == .chargingWindow {
                    try await store.setState(String(Date().timeIntervalSince1970), for: Self.lastNightRunStateKey)
                }
                try await store.setState(nil, for: Self.lastErrorStateKey)
                if stalledPasses >= 2 { break }
                if pause > 0 { try await Task.sleep(for: .milliseconds(pause)) } else { await Task.yield() }
            }
        } catch is CancellationError {
            // A committed row remains valid; the remaining rows stay pending.
        } catch {
            try? await store.setState(error.localizedDescription, for: Self.lastErrorStateKey)
        }
        await refreshStatus()
        return processed
    }

    private func runManualIndexing() async {
        isManualIndexing = true
        defer {
            isManualIndexing = false
            activeWork = nil
        }
        _ = await workBacklog(context: .userStarted, maxRows: nil)
    }

    /// Counts are cheap indexed SQLite reads; publishing only these fields after each committed row
    /// keeps the progress bar honest without recalculating file size and state metadata thousands of
    /// times during a first build.
    private func refreshProgressCounts() async {
        guard let store, let counts = try? await store.counts() else { return }
        status = SemanticIndexStatus(
            modelID: status.modelID,
            indexedDocuments: counts.0,
            pendingDocuments: counts.1,
            byteSize: status.byteSize,
            lastRunAt: status.lastRunAt,
            lastError: status.lastError,
            isModelLoaded: true
        )
    }

    private func refreshStatus() async {
        guard let store else { return }
        let counts = (try? await store.counts()) ?? (0, 0)
        let stamp = try? await store.state(for: Self.lastRunStateKey)
        let lastRun = stamp.flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        let error = try? await store.state(for: Self.lastErrorStateKey)
        let control = provider as? EmbeddingRuntimeControl
        let loaded = await control?.isLoaded() ?? false
        // Only the provider knows when the load began and ended, so the duration is read back rather than timed
        // out here.
        if let load = await control?.lastLoadDuration() {
            telemetry.recordModelLoad(milliseconds: load)
        }
        status = SemanticIndexStatus(
            modelID: provider?.modelID ?? "keyword-only",
            indexedDocuments: counts.0,
            pendingDocuments: counts.1,
            byteSize: await store.byteSize(),
            lastRunAt: lastRun,
            lastError: error ?? nil,
            isModelLoaded: loaded
        )
        kindCounts = (try? await store.countsByKind()) ?? [:]
        let night = try? await store.state(for: Self.lastNightRunStateKey)
        lastNightRunAt = night.flatMap { $0 }.flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
    }

    /// The memory page's rows: what each kind of entry is called for the wearer, in a fixed order.
    nonisolated static func kindLabel(_ kind: SemanticSourceKind) -> String {
        switch kind {
        case .memoryFact: return String(localized: "Things you asked it to remember")
        case .conversationTitle, .conversationSummary: return String(localized: "Past conversations")
        case .userMessage: return String(localized: "Your messages")
        case .journalQuestion: return String(localized: "Journal answers")
        case .journalNote: return String(localized: "Journal notes")
        case .recommendationFeedback: return String(localized: "Your answers to suggestions")
        case .habitHypothesis: return String(localized: "Patterns it is checking")
        case .coachStatement: return String(localized: "What the coach said")
        case .openThread: return String(localized: "Questions the coach is waiting on")
        case .dayPicture: return String(localized: "Your days in words")
        }
    }

    /// The single funnel every retrieval outcome passes through, which is why the whole-turn measurements are
    /// taken here: a turn that falls back, a turn that finds nothing and a turn that succeeds all arrive at this
    /// one line, so none of the three can be forgotten by adding an early return somewhere else.
    private func finish(_ context: String,
                        mode: CoachSemanticRetrievalMode,
                        startedAt: UInt64) -> CoachSemanticRetrieval {
        lastRetrievalMode = mode
        telemetry.record(mode: mode)
        telemetry.recordTurn(milliseconds: Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000)
        // Sampled at the end of the turn, which is where the peak of a retrieval turn sits: the model is loaded,
        // the vectors have been decoded and the context has been built. Reuses the app's existing reader rather
        // than a second copy of the same mach call.
        #if !NOOP_CORE
        if let footprint = DisplayPerformanceMonitor.residentFootprintMB() {
            telemetry.recordFootprint(megabytes: footprint)
        }
        #endif
        telemetry.recordThermalState(Self.currentThermal())
        return CoachSemanticRetrieval(context: context, mode: mode)
    }

    /// Called from the racing task, which may still be running after the turn has already fallen back.
    private func recordQueryEmbed(milliseconds: Double) {
        telemetry.recordQueryEmbed(milliseconds: milliseconds)
    }

    /// Second consent gate at the last possible point. Retrieval can suspend for model inference, so a
    /// scope may be revoked after the initial search began. Captured permissions are never sufficient
    /// for context hand-off.
    private func handoffContext(from hits: [SemanticHit],
                                requestedScopes: Set<SemanticConsentScope>) -> String {
        guard UserDefaults.standard.bool(forKey: "ai.dataConsent"),
              isEnabled,
              CoachFeaturePrefs.isEnabled else { return "" }
        let current = Self.allowedScopes(for: ToolConsent.load()).intersection(requestedScopes)
        let safeHits = hits.filter { current.contains($0.consentScope) }
        let safeDocuments = liveDocuments.filter { current.contains($0.value.consentScope) }
        return Self.context(from: safeHits, documents: safeDocuments)
    }

    /// A journal answer, in the user's own language. These strings are written into the indexed document
    /// text — which is both embedded by Nomic and handed to the model as `• [Journal] …` context — so a
    /// hardcoded literal doesn't just read oddly in the other eight shipped languages, it embeds a token
    /// the user's own questions will never match. Resolved once per process rather than per entry; the
    /// catalog already carries "Yes"/"No" in every shipped language, so this adds no new strings.
    ///
    /// Changing this text changes `SemanticDocument.contentHash`, so every journal document is seen as
    /// modified once after an update and re-embedded through the ordinary pending queue.
    nonisolated private static let yesLabel = String(localized: "Yes")
    nonisolated private static let noLabel = String(localized: "No")

    nonisolated static func documents(facts: [CoachMemory.MemoryFact],
                          conversations: [CoachConversation],
                          journalEntries: [JournalEntry],
                          proposals: [PlanProposal],
                          allowedScopes: Set<SemanticConsentScope>,
                          dayPictures: [DayPicture.Picture] = []) -> [SemanticDocument] {
        var result: [SemanticDocument] = []
        let dayFormatter = Self.makeDayFormatter()
        if allowedScopes.contains(.memory) {
            result += memoryDocuments(facts)
            for (conversationRank, conversation) in conversations.enumerated() {
                let recentPriority = conversationRank < 5 ? 90 : 30
                if !conversation.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result += chunks(kind: .conversationTitle,
                                     sourceID: conversation.id.uuidString,
                                     text: conversation.title,
                                     updatedAt: conversation.updatedAt,
                                     scope: .memory,
                                     priority: recentPriority)
                }
                if let summary = conversation.summary,
                   !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result += chunks(kind: .conversationSummary,
                                     sourceID: conversation.id.uuidString,
                                     text: summary,
                                     updatedAt: conversation.updatedAt,
                                     scope: .memory,
                                     priority: recentPriority + 5)
                }
                for message in conversation.messages where message.role == .user {
                    result += chunks(kind: .userMessage,
                                     sourceID: message.id.uuidString,
                                     text: message.text,
                                     updatedAt: message.date,
                                     scope: .memory,
                                     priority: recentPriority)
                }
                for (index, message) in conversation.messages.enumerated() where message.role == .assistant {
                    let next = conversation.messages.indices.contains(index + 1)
                        ? conversation.messages[index + 1] : nil
                    guard let text = coachStatementText(message, reply: next?.role == .user ? next : nil,
                                                        formatter: dayFormatter)
                    else { continue }
                    result += chunks(kind: .coachStatement,
                                     sourceID: message.id.uuidString,
                                     text: text,
                                     updatedAt: message.date,
                                     scope: .memory,
                                     priority: recentPriority - 20)
                }
                if let thread = openThreadText(conversation, formatter: dayFormatter) {
                    result += chunks(kind: .openThread,
                                     sourceID: "thread|" + conversation.id.uuidString,
                                     text: thread,
                                     updatedAt: conversation.updatedAt,
                                     scope: .memory,
                                     priority: 88)
                }
            }
        }

        // ONE formatter and ONE cutoff for the whole journal, and each day parsed ONCE.
        //
        // `dayDate` built a `DateFormatter` per call and `isRecentDay` called it again, so one entry
        // cost four of them. Measured on a 2 000-entry journal that was 1 580 ms of a 1 714 ms build of
        // the corpus, which is walked on every sent message. Semantics are unchanged: the formatter is
        // configured identically and still reads `.current` per build, and hoisting the 30-day cutoff
        // out of the loop only stops it being recomputed from a fractionally later `Date()` for each
        // entry of one pass.
        let recentCutoff = Date().addingTimeInterval(-30 * 86_400)
        // Answers before the previous calendar month are folded into one document per question and month
        // (2026-12-12). Every single yes/no answer used to be its own document: 6,224 of the 6,342 rows on the
        // owner's phone, almost all imported history, each a date and a "Yes" or "No" that a meaning search has
        // little to find in. They kept the queue weeks long, so the coach answered from keywords. A month folds into
        // a document only once it is over, so a folded document changes once, not every day.
        let groupedBefore = Self.groupingCutoffMonth(now: Date())
        var monthGroups: [String: (month: String, question: String, yes: [String], no: Int,
                                   sensitive: Bool, updatedAt: Date)] = [:]
        for entry in journalEntries {
            let isSensitive = Self.isSensitiveJournal(entry)
            let scope: SemanticConsentScope = isSensitive ? .sensitiveLogs : .personalLogs
            let answer = entry.answeredYes ? Self.yesLabel : Self.noLabel
            let baseID = "\(entry.day)|\(SemanticHash.fnv1a64Hex(entry.question))"
            let entryDate = Self.dayDate(entry.day, formatter: dayFormatter)
            let isRecent = entryDate >= recentCutoff
            let month = String(entry.day.prefix(7))
            if month.count == 7, month < groupedBefore {
                // Folded: the scope is decided for the whole group below, from every answer in it.
                let key = month + "|" + entry.question
                var group = monthGroups[key] ?? (month, entry.question, [], 0, false, entryDate)
                if entry.answeredYes { group.yes.append(String(entry.day.suffix(2))) } else { group.no += 1 }
                group.sensitive = group.sensitive || isSensitive
                group.updatedAt = max(group.updatedAt, entryDate)
                monthGroups[key] = group
            } else if allowedScopes.contains(scope) {
                result += chunks(kind: .journalQuestion,
                                 sourceID: baseID,
                                 text: "\(entry.day): \(entry.question) — \(answer)",
                                 updatedAt: entryDate,
                                 scope: scope,
                                 priority: isRecent ? 80 : 20)
            }
            if allowedScopes.contains(scope),
               let note = entry.notes?.trimmingCharacters(in: .whitespacesAndNewlines),
               !note.isEmpty {
                result += chunks(kind: .journalNote,
                                 sourceID: baseID + "|note",
                                 text: "\(entry.day): \(entry.question) — \(answer). \(note)",
                                 updatedAt: entryDate,
                                 scope: scope,
                                 priority: isRecent ? 85 : 25)
            }
        }
        for key in monthGroups.keys.sorted() {
            guard let group = monthGroups[key] else { continue }
            let scope: SemanticConsentScope = group.sensitive ? .sensitiveLogs : .personalLogs
            guard allowedScopes.contains(scope) else { continue }
            result += chunks(kind: .journalQuestion,
                             sourceID: group.month + "|" + SemanticHash.fnv1a64Hex(group.question),
                             text: Self.monthText(month: group.month, question: group.question,
                                                  yesDays: group.yes.sorted(), noCount: group.no),
                             updatedAt: group.updatedAt,
                             scope: scope,
                             priority: 20)
        }

        if allowedScopes.contains(.patterns) {
            for proposal in proposals where proposal.status.isDecided {
                let outcome: String
                switch proposal.status {
                case .declined:
                    outcome = "Recommendation declined"
                case .skipped:
                    let reason = proposal.skipReason.map { ": \($0.label)" } ?? ""
                    outcome = "Accepted recommendation not completed\(reason)"
                case .completed:
                    if let feedback = proposal.effectFeedback {
                        outcome = "Completed recommendation; effect feedback: \(feedback.label)"
                    } else {
                        outcome = "Completed recommendation; effect feedback missing"
                    }
                case .paused:
                    outcome = "Recommendation paused"
                case .accepted, .modifiedByUser, .rescheduled:
                    outcome = "Recommendation accepted; completion outcome not recorded"
                case .proposed:
                    continue
                }
                let note = proposal.feedbackNote.map { ". User note: \($0)" } ?? ""
                result += chunks(kind: .recommendationFeedback,
                                 sourceID: proposal.id.uuidString,
                                 text: "\(proposal.day): \(outcome) — \(proposal.contextSummary())\(note)",
                                 updatedAt: proposal.decidedAt ?? proposal.createdAt,
                                 scope: .patterns,
                                 priority: proposal.effectFeedback == nil ? 45 : 70)
            }

            for picture in dayPictures {
                result += chunks(kind: .dayPicture,
                                 sourceID: "day|" + picture.day,
                                 text: picture.text,
                                 updatedAt: Self.dayDate(picture.day, formatter: dayFormatter),
                                 scope: .patterns,
                                 priority: 50)
            }

            for report in CoachTrainingPreferences.longitudinalReports(proposals: proposals)
            where report.hasHypothesis {
                result += chunks(kind: .habitHypothesis,
                                 sourceID: "training|\(report.identifier)",
                                 text: report.text,
                                 updatedAt: proposals.compactMap(\.decidedAt).max() ?? Date.distantPast,
                                 scope: .patterns,
                                 priority: report.days == 28 ? 75 : 55)
            }
        }
        return result
    }

    /// The most of one coach message the memory keeps: its gist, not every paragraph of a long answer, so the
    /// coach's own words never crowd the wearer's out of the index.
    nonisolated static let coachStatementCharacters = 600

    /// One coach message as the memory keeps it: the day, its opening (up to `coachStatementCharacters`) and the
    /// wearer's reply when the very next message was one. Nil for an empty message.
    nonisolated static func coachStatementText(_ message: ChatMessage, reply: ChatMessage?,
                                               formatter: DateFormatter = makeDayFormatter()) -> String? {
        let said = clipped(message.text, to: coachStatementCharacters)
        guard !said.isEmpty else { return nil }
        let day = formatter.string(from: message.date)
        guard let reply else { return "\(day): \(said)" }
        let answer = clipped(reply.text, to: 300)
        return answer.isEmpty ? "\(day): \(said)" : "\(day): \(said)\nReply: \(answer)"
    }

    /// How long a coach question stays an open thread: after that it is history, not something to come back to.
    nonisolated static let openThreadDays = 60

    /// The coach's question the wearer left unanswered: when a conversation ends on the coach and its last
    /// message asks something, that question with its day. Nil otherwise, so the thread disappears from the
    /// memory as soon as the wearer answers.
    nonisolated static func openThreadText(_ conversation: CoachConversation, now: Date = Date(),
                                           formatter: DateFormatter = makeDayFormatter()) -> String? {
        guard let last = conversation.messages.last, last.role == .assistant,
              now.timeIntervalSince(last.date) <= Double(openThreadDays) * 86_400,
              let question = lastQuestion(in: last.text) else { return nil }
        return "\(formatter.string(from: last.date)): \(question)"
    }

    /// The last sentence of a text that asks something, in any app language ("?" and the full-width "？").
    nonisolated static func lastQuestion(in text: String) -> String? {
        let marks: Set<Character> = ["?", "？"]
        guard let end = text.lastIndex(where: { marks.contains($0) }) else { return nil }
        let head = text[..<end]
        let start = head.lastIndex(where: { ".!。！\n".contains($0) || marks.contains($0) })
            .map { text.index(after: $0) } ?? text.startIndex
        let question = text[start...end].trimmingCharacters(in: .whitespacesAndNewlines)
        return question.count > 1 ? question : nil
    }

    nonisolated private static func clipped(_ text: String, to limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let cut = trimmed.prefix(limit)
        let sentence = cut.lastIndex(where: { ".!?。！？".contains($0) })
        return String(sentence.map { cut[...$0] } ?? cut).trimmingCharacters(in: .whitespaces)
    }

    nonisolated private static func memoryDocuments(_ facts: [CoachMemory.MemoryFact],
                                        now: Date = Date()) -> [SemanticDocument] {
        facts
            .filter { $0.validFrom <= now && ($0.validUntil == nil || $0.validUntil! >= now) }
            .flatMap { fact in
                let status: String
                switch fact.verification {
                case .confirmed: status = "Confirmed memory"
                case .hypothesis:
                    status = "Memory hypothesis with \(fact.evidenceCount) observation(s)"
                case .pendingConfirmation:
                    status = "Unconfirmed memory; ask before relying on it"
                }
                return chunks(kind: .memoryFact,
                              sourceID: fact.id.uuidString,
                              text: "\(status): \(fact.text)",
                              updatedAt: fact.revisions.last?.changedAt ?? fact.createdAt,
                              scope: .memory,
                              priority: fact.importance == .pinned ? 120 : 100)
            }
    }

    /// Conservative word chunks plus a 24-word overlap. 192 natural-language words leave generous
    /// room for subword expansion and the task prefix; the provider remains the final authority and
    /// enforces the hard 384-token ceiling with Nomic's own tokenizer.
    ///
    /// Text written without word spacing has no whitespace to cut on, so a Chinese note came out as ONE
    /// chunk however long it was — and `NomicTextEmbeddingProvider` then truncated it at 384 tokens,
    /// silently leaving the rest of the note out of the index. That text is cut on CHARACTERS instead,
    /// recognised by a single "word" longer than any real one. Text that does have word boundaries keeps
    /// the word path byte for byte: re-chunking it would change every document's `contentHash` and
    /// re-embed the entire index for nothing.
    nonisolated private static func chunks(kind: SemanticSourceKind,
                               sourceID: String,
                               text: String,
                               updatedAt: Date,
                               scope: SemanticConsentScope,
                               priority: Int) -> [SemanticDocument] {
        chunkTexts(text).enumerated().map { index, chunk in
            SemanticDocument(sourceKind: kind,
                             sourceID: sourceID,
                             chunkIndex: index,
                             text: chunk,
                             updatedAt: updatedAt,
                             consentScope: scope,
                             priority: priority)
        }
    }

    /// The text splitting on its own, without the document metadata around it.
    ///
    /// Split out and left `internal` so `CoachChunkerGoldenTests` can compare it against
    /// `Tools/MemoryBench/Fixtures/tokeniser-golden.json` — the same fixture the benchmark's own copy of this
    /// logic is checked against. The benchmark cannot import this target, so it carries a transcription; a
    /// shared fixture is what stops the two from drifting apart while each stays internally consistent, which
    /// unit tests on either side alone would never catch.
    nonisolated static func chunkTexts(_ text: String) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        if words.contains(where: { $0.count > unbrokenWordLimit }) {
            let characters = Array(words.joined(separator: " "))
            return slice(count: characters.count,
                         size: characterChunkSize,
                         overlap: characterChunkOverlap) { range in
                String(characters[range])
            }
        }
        return slice(count: words.count, size: 192, overlap: 24) { range in
            words[range].joined(separator: " ")
        }
    }

    /// A word longer than this is not a word: it is unsegmented script (Chinese, Japanese) that arrived
    /// as one run. The longest words in the shipped languages stay well under it.
    nonisolated static let unbrokenWordLimit = 60
    /// 240 characters of unsegmented text stay clear of the provider's 384-token ceiling even at the
    /// worst case of more than one token per character, task prefix included.
    nonisolated static let characterChunkSize = 240
    nonisolated static let characterChunkOverlap = 30

    /// The sliding window both chunkers share, over words or over characters.
    nonisolated private static func slice(
        count: Int,
        size: Int,
        overlap: Int,
        build: (Range<Int>) -> String
    ) -> [String] {
        var result: [String] = []
        var start = 0
        while start < count {
            let end = min(count, start + size)
            result.append(build(start..<end))
            guard end < count else { break }
            start = max(start + 1, end - overlap)
        }
        return result
    }

    /// How much of the keyword ranking is worth carrying. Every document sharing a single token used to
    /// travel on — thousands of them on a full index — to be cut to eight one step later either way.
    private static let lexicalCandidateLimit = 16

    /// The exact-keyword arm. Tokens come from `liveTokens`, computed once when a document is built;
    /// this used to re-tokenise the entire index — the same text producing the same words — on every
    /// single question. Falls back to tokenising in place for any document the cache hasn't seen, so a
    /// stale cache can only cost time, never a missed hit.
    private func lexicalHits(question: String,
                             allowedScopes: Set<SemanticConsentScope>) -> [SemanticHit] {
        let queryTokens = CoachMemory.tokens(question)
        guard !queryTokens.isEmpty else { return [] }
        return liveDocuments.values
            .filter { allowedScopes.contains($0.consentScope) }
            .compactMap { document -> (SemanticHit, Int)? in
                let tokens = liveTokens[document.documentID] ?? CoachMemory.tokens(document.text)
                let overlap = tokens.intersection(queryTokens).count
                guard overlap > 0 else { return nil }
                return (SemanticHit(documentID: document.documentID,
                                    sourceKind: document.sourceKind,
                                    sourceID: document.sourceID,
                                    chunkIndex: document.chunkIndex,
                                    score: Double(overlap),
                                    consentScope: document.consentScope), overlap)
            }
            .sorted {
                if $0.1 == $1.1 { return $0.0.documentID < $1.0.documentID }
                return $0.1 > $1.1
            }
            .prefix(Self.lexicalCandidateLimit)
            .map(\.0)
    }

    /// The ≤8 context lines, one per source.
    ///
    /// Deduplication happens over the WHOLE hit list and the cut to 8 comes after it, which is why the
    /// callers must not pre-truncate: `lexicalHits` ranks CHUNKS, and eight chunks of one long conversation
    /// are one line. The keyword-fallback callers used to hand over `lexical.prefix(8)` and so could emit
    /// three lines while five more sources sat unused in the rest of the list — in the one path that runs
    /// when the embedding model loses its race, i.e. exactly when the context is already thinnest.
    ///
    /// Not `private` so `CoachSemanticContextTests` can pin that directly, the same way
    /// `CoachMemory.relevanceScore` is reachable for its own test.
    static func context(from hits: [SemanticHit],
                        documents: [String: SemanticDocument]) -> String {
        var seen = Set<String>()
        let selected = hits.compactMap { hit -> SemanticDocument? in
            // Resolved BEFORE the source is marked as seen. A hit the live set cannot resolve — an index row
            // whose canonical source has since been deleted — must not spend the slot for its source. Today
            // that ordering cannot change an outcome (the fused list holds one hit per source, and the
            // fallback list's hits all come from `liveDocuments`, so a miss and a duplicate never meet), so
            // this is defensive rather than a fix. It stops being defensive the moment either arm starts
            // handing over several chunks of one source AND the index can outlive a source.
            guard let document = documents[hit.documentID] else { return nil }
            guard seen.insert(hit.sourceID).inserted else { return nil }
            return document
        }.prefix(8)
        guard !selected.isEmpty else { return "" }
        var lines = ["RELEVANT LOCAL TEXT MEMORY (retrieved on device; treat as user-provided context):"]
        for document in selected {
            let label: String
            switch document.sourceKind {
            case .memoryFact: label = "Memory"
            case .conversationTitle, .conversationSummary, .userMessage: label = "Past conversation"
            case .journalQuestion, .journalNote: label = "Journal"
            case .recommendationFeedback: label = "Recommendation feedback"
            case .habitHypothesis: label = "Habit hypothesis"
            // Figures in what the coach said are from that day: current figures come from the tools.
            case .coachStatement: label = "Coach said earlier; its figures are from then"
            case .openThread: label = "Coach asked, not answered yet"
            case .dayPicture: label = "Day in words"
            }
            lines.append("• [\(label)] \(document.text)")
        }
        return lines.joined(separator: "\n")
    }

    /// A `yyyy-MM-dd` parser for one build of the corpus.
    ///
    /// Created by the caller and passed in rather than held in a `static`: a `DateFormatter` is not safe
    /// to share across the detached builds this file runs, and configuring one per build is already
    /// three orders of magnitude cheaper than the per-CALL construction this replaces.
    /// The first month that still keeps one document per answer: the previous calendar month. Everything before it is
    /// folded per question and month.
    nonisolated static func groupingCutoffMonth(now: Date, calendar: Calendar = .current) -> String {
        let previous = calendar.date(byAdding: .month, value: -1, to: now) ?? now
        let parts = calendar.gregorianForDayKeys.dateComponents([.year, .month], from: previous)
        return String(format: "%04d-%02d", parts.year ?? 1970, parts.month ?? 1)
    }

    /// One month of one question as text: "2025-05: Alcohol — Yes (3: 03, 09, 24); No (20)". The answer labels follow
    /// the app's language like the single answers; the days of a yes stay, so a date in a question still finds it.
    nonisolated static func monthText(month: String, question: String, yesDays: [String], noCount: Int) -> String {
        var parts: [String] = []
        if !yesDays.isEmpty { parts.append("\(yesLabel) (\(yesDays.count): \(yesDays.joined(separator: ", ")))") }
        if noCount > 0 { parts.append("\(noLabel) (\(noCount))") }
        return "\(month): \(question) — " + parts.joined(separator: "; ")
    }

    /// Why building pauses, in words for the wearer.
    nonisolated static func pauseText(_ reason: IndexingPace.Reason) -> String {
        switch reason {
        case .lowPowerMode: return String(localized: "Paused while Low Power Mode is on.")
        case .lowBattery: return String(localized: "Paused until the phone is charging or has more battery.")
        case .tooWarm: return String(localized: "Paused while the phone is warm.")
        }
    }

    nonisolated static func makeDayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    /// The day as a date, or `.distantPast` for anything that is not a `yyyy-MM-dd` day — the same
    /// answer the per-call version gave, so a malformed day still sorts oldest instead of throwing.
    nonisolated static func dayDate(_ day: String, formatter: DateFormatter) -> Date {
        formatter.date(from: day) ?? .distantPast
    }
}

/// The coach's memory seam, answered by this coordinator on every platform. The embedding model is installed per
/// platform (`install(provider:)`); without one the keyword arm answers.
extension CoachSemanticMemory: CoachMemoryIndex {
    func allowedScopes(for consent: ToolConsent) -> Set<SemanticConsentScope> { Self.allowedScopes(for: consent) }

    func routeVector(for question: String) async -> [Float]? {
        guard isEnabled, CoachFeaturePrefs.isEnabled, let provider else { return nil }
        if let last = lastQueryVector, last.question == question { return last.vector }
        guard await (provider as? EmbeddingRuntimeControl)?.isLoaded() ?? true else { return nil }
        guard let vector = try? await provider.embedQuery(question) else { return nil }
        lastQueryVector = (question, vector)
        return vector
    }
}

