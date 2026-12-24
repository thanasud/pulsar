import Foundation
import StrandCore
import StrandTraining
import WhoopStore

// MARK: - get_data_overview: "what do you know about me?"
//
// The coach used to answer this from whatever happened to be in its context, or from the metric catalog, which
// sees only the imported metric series and is closed without the long-history grant. This tool reads each area
// under its own purpose grant, exactly as the read tools do, and hands `CoachDataInventory` (StrandCore) only
// names, generic source labels, day keys and counts. Areas whose purpose is off are named as not shared, never
// counted, so withholding a purpose also withholds whether any such data exists.

extension CoachPurpose {
    /// The purpose as the Data access page's switch names it, with what it covers, in English for the model: the
    /// coach can then tell the user which switch to turn on (`CoachSettingsView`, the Android rows in `CoreCoach`).
    var inventoryName: String {
        switch self {
        case .coreBiometrics: return "Core biometrics (Charge, sleep, readiness and today's readings)"
        case .longHistory: return "Long-term trend (months or years, as short summaries)"
        case .workouts: return "Workouts (sessions, heart rate zones, strength, the user's own ratings)"
        case .planning: return "Planning (training plans and goals)"
        case .stress: return "Stress (today's stress level)"
        case .logs: return "Logging (journal, caffeine, hydration, mood and Lab Book)"
        case .sensitiveLogs: return "Sensitive journal (separately approved journal entries)"
        case .memory: return "Memory tools (facts the coach saved about the user, past chats)"
        case .patterns: return "Patterns (the user's strongest personal patterns)"
        case .food: return "Food (the food log)"
        }
    }
}

extension AICoachEngine {
    /// `get_data_overview`. Metadata only: coverage, counts and generic source labels per area, the coach's own
    /// saved facts with the memory grant, the purposes that are off, and data the app keeps that no tool reads.
    func dataOverviewTool(now: Date = Date()) async -> String {
        let today = StoreReader.localDayKey(now)
        let store = await repo.storeHandle()
        let granted = toolConsent.enabled
        func tools(_ list: [CoachTool]) -> [String] { list.filter { toolConsent.allows($0) }.map(\.rawValue) }
        func day(_ ts: Int) -> String { CoachDataInventory.dayKey(ts) }
        var areas: [CoachDataInventory.Area] = []
        var storedOnly: [CoachDataInventory.StoredOnly] = []

        if granted.contains(.coreBiometrics) {
            areas.append(.init(name: "Profile", coverage: nil,
                               detail: "age, sex, height, weight and heart-rate zones as set in the app",
                               readWith: tools([.biometricSummary])))
            // Every source's rows, not the coach's windowed or imported-only reads: an inventory that missed the
            // nights NOOP computed from the strap would tell a wearer with a year of data that nothing is stored.
            let daily = (try? await store?.dailyMetricDaysBySource()) ?? [:]
            areas.append(.init(name: "Daily summaries (Charge, Effort, Rest, HRV, resting heart rate, steps and more)",
                               noun: ("day", "days"), coverage: .of(dayKeys: Set(daily.values.joined())),
                               sources: Self.sourceLabels(daily.filter { !$0.value.isEmpty }.keys),
                               readWith: tools([.biometricSummary, .readiness, .chargeDrivers, .rangeReport, .plotMetric])))
            let nights = (try? await store?.sleepSessionEndsBySource()) ?? [:]
            let wakeDays = Set(nights.values.joined().map(StoreReader.sleepEndDayKey))
            areas.append(.init(name: "Sleep", noun: ("night", "nights"), coverage: .of(dayKeys: wakeDays),
                               sources: Self.sourceLabels(nights.filter { !$0.value.isEmpty }.keys),
                               readWith: tools([.sleepDetail])))
            let weights = await repo.weightSeries()
            // The weight series tags every imported weigh-in as Apple Health, on Android too, where it came
            // from Health Connect; the overview names the platform's own health store instead.
            #if os(Android)
            let importedWeightLabel = "Health Connect"
            #else
            let importedWeightLabel = "Apple Health"
            #endif
            let weightSources = Set(weights.map { $0.source == .manual ? "Weigh-ins logged in Pulsar" : importedWeightLabel })
            areas.append(.init(name: "Body weight", noun: ("weigh-in", "weigh-ins"),
                               coverage: .of(dayKeys: weights.map(\.day)), sources: weightSources.sorted(),
                               readWith: tools([.bodyMetrics, .energyBalance])))
            let catalog = await repo.metricCatalog()
            areas.append(contentsOf: importedSeriesAreas(catalog))
            if CycleAwarenessPrefs.coachMayReadPhase() {
                areas.append(.init(name: "Cycle phase", coverage: nil, detail: "today's phase only, shared by the user's own choice",
                                   readWith: tools([.readiness])))
            }
            let ecg = (try? await store?.ecgReadings()) ?? []
            storedOnly.append(.init(name: "ECG recordings", coverage: .of(dayKeys: ecg.map { day($0.startTs) }),
                                    noun: "recordings"))
        }
        await appendTrainingAreas(to: &areas, store: store, today: today, tools: tools, day: day)
        await appendLogAreas(to: &areas, store: store, today: today, tools: tools, day: day)

        if granted.contains(.stress) {
            areas.append(.init(name: "Stress", coverage: nil, detail: "today's stress level only, from today's heart rhythm",
                               readWith: tools([.stressIndex])))
        }
        if granted.contains(.patterns) {
            areas.append(.init(name: "Personal patterns", coverage: nil,
                               detail: "worked out on the device from the user's own logs and scores",
                               readWith: tools([.personalPatterns, .trainingPreferences])))
        }

        let memory: CoachDataInventory.Memory? = granted.contains(.memory) ? memoryInventory(now: now) : nil
        let withheld = CoachPurpose.allCases.filter { !granted.contains($0) }.map(\.inventoryName)
        return CoachDataInventory.report(today: today, areas: areas, memory: memory, withheld: withheld,
                                         storedOnly: storedOnly)
    }

    /// Generic labels for raw source ids, deduplicated and sorted (`CoachLocalSourceLabel`).
    static func sourceLabels<S: Sequence>(_ ids: S) -> [String] where S.Element == String {
        Set(ids.map(CoachLocalSourceLabel.label)).sorted()
    }

    /// The imported metric series per generic source (Apple Health, Health Connect, other wearables; Lab Book and the
    /// other series the app writes from the wearer's logs only with the Logs grant, `CoachLocalSourceAccess`), merged per source so a source with forty keys is one line rather than forty. Their coverage
    /// rides the overview's own grant; reading their values stays with the long-history tools.
    private func importedSeriesAreas(_ catalog: [MetricCatalogEntry]) -> [CoachDataInventory.Area] {
        let entries = CoachDataCatalog.entriesVisibleToCoach(catalog, access: CoachLocalSourceAccess(toolConsent))
        var bySource: [String: [MetricCatalogEntry]] = [:]
        for entry in entries { bySource[CoachLocalSourceLabel.label(entry.source), default: []].append(entry) }
        let readWith = [CoachTool.dataCatalog, .metricHistory, .plotMetric]
            .filter { toolConsent.allows($0) }.map(\.rawValue)
        return bySource.keys.sorted().compactMap { label -> CoachDataInventory.Area? in
            let series = bySource[label] ?? []
            let parts = series.map {
                CoachDataInventory.Coverage(firstDay: $0.earliestDay, lastDay: $0.latestDay, days: nil, entries: $0.pointCount)
            }
            guard let coverage = CoachDataInventory.Coverage.merging(parts) else { return nil }
            let kinds = Set(series.map(\.key)).count
            return .init(name: "Stored measurement series from \(label)", noun: ("reading", "readings"),
                         coverage: coverage, detail: "\(kinds) \(kinds == 1 ? "kind" : "kinds") of measurement",
                         readWith: readWith)
        }
    }

    private func appendTrainingAreas(to areas: inout [CoachDataInventory.Area], store: WhoopStore?, today: String,
                                     tools: ([CoachTool]) -> [String], day: (Int) -> String) async {
        let granted = toolConsent.enabled
        if granted.contains(.workouts) {
            // `reconcileHrCap: 0`: this counts sessions and reads no heart rate (see `dataCatalogTool`).
            let workouts = await repo.workoutRows(days: 4_000, reconcileHrCap: 0)
            areas.append(.init(name: "Workouts", noun: ("session", "sessions"),
                               coverage: .of(dayKeys: workouts.map { day($0.startTs) }),
                               sources: Set(workouts.map { CoachLocalSourceLabel.label($0.source) }).sorted(),
                               readWith: tools([.recentWorkouts, .zoneMinutes, .trainingLoad])))
            let strength = await repo.resolvedStrengthHistory()
            areas.append(.init(name: "Strength sessions with exercises and sets", noun: ("session", "sessions"),
                               coverage: .of(dayKeys: strength.sessions.map { day($0.startTs) }),
                               readWith: tools([.strengthHistory])))
            if let store {
                let ratings = await SessionRPEEntry.read(store: store, from: 0, to: Int.max)
                areas.append(.init(name: "The user's own ratings of how hard a session felt (1 to 10)",
                                   noun: ("rating", "ratings"), coverage: .of(dayKeys: ratings.map { day($0.startTs) }),
                                   readWith: tools([.recentWorkouts])))
                let feel = (try? await store.muscleRecoveryFeedback(since: 0)) ?? []
                areas.append(.init(name: "The user's answers on how their muscles feel", noun: ("answer", "answers"),
                                   coverage: .of(dayKeys: feel.map { day($0.ts) }),
                                   readWith: tools([.strengthHistory])))
            }
            // The window the strength history quotes them in, so the overview never counts a report the read
            // tool will not show.
            let pain = CoachSelfReports.jointPainReportsInWindow(
                ExerciseSwap.decode(UserDefaults.standard.string(forKey: ExerciseSwap.settingsKey)), today: today)
            areas.append(.init(name: "The user's reports that an exercise hurt a joint "
                                   + "(last \(CoachSelfReports.jointPainWindowDays) days)",
                               noun: ("report", "reports"), coverage: .of(dayKeys: pain.map(\.day)),
                               readWith: tools([.strengthHistory])))
        }
        if granted.contains(.planning) {
            let proposals = CoachPlanStore.shared.proposals.count
            areas.append(.init(name: "Training plan and goals", coverage: nil,
                               detail: proposals > 0
                                   ? "the active programme, goals and \(proposals) suggested \(proposals == 1 ? "session" : "sessions") with the user's decisions"
                                   : "the active programme and goals, if the user set any",
                               readWith: tools([.trainingPlan, .planAdherence])))
        }
    }

    private func appendLogAreas(to areas: inout [CoachDataInventory.Area], store: WhoopStore?, today: String,
                                tools: ([CoachTool]) -> [String], day: (Int) -> String) async {
        let granted = toolConsent.enabled
        if granted.contains(.logs) || granted.contains(.sensitiveLogs) {
            let journal = await repo.coachJournalEntries()
            if granted.contains(.logs) {
                let ordinary = journal.filter { !CoachSensitiveJournalPolicy.isSensitive(label: $0.question) }
                areas.append(.init(name: "Journal", noun: ("answer", "answers"), coverage: .of(dayKeys: ordinary.map(\.day)),
                                   readWith: tools([.myLogs])))
                areas.append(.init(name: "Caffeine log", noun: ("intake", "intakes"),
                                   coverage: .of(dayKeys: CaffeineLogStore.shared.intakes.map {
                                       day(Int($0.at.timeIntervalSince1970))
                                   }),
                                   readWith: tools([.myLogs])))
                let hydration = await repo.hydrationHistory(days: 4_000).filter { $0.value > 0 }
                areas.append(.init(name: "Hydration", noun: ("day", "days"), coverage: .of(dayKeys: hydration.map(\.day)),
                                   readWith: tools([.myLogs])))
                let mood = await repo.moodSeries()
                areas.append(.init(name: "Mood check-ins", noun: ("check-in", "check-ins"),
                                   coverage: .of(dayKeys: mood.map(\.day)), readWith: tools([.myLogs])))
                let markerTypes = (try? await store?.markerKeysPresent(deviceId: repo.deviceId).count) ?? 0
                areas.append(.init(name: "Lab Book", coverage: nil,
                                   detail: markerTypes > 0
                                       ? "\(markerTypes) kinds of health marker"
                                       : "nothing stored yet",
                                   readWith: tools([.myLogs])))
            }
            if granted.contains(.sensitiveLogs) {
                let sensitive = journal.filter { CoachSensitiveJournalPolicy.isSensitive(label: $0.question) }
                areas.append(.init(name: "Sensitive journal entries", noun: ("answer", "answers"),
                                   coverage: .of(dayKeys: sensitive.map(\.day)), readWith: tools([.sensitiveLogs])))
            }
        }
        if granted.contains(.food) {
            let food = (try? await store?.foodLogEntries(from: "2000-01-01", to: today)) ?? []
            areas.append(.init(name: "Food log", noun: ("food entry", "food entries"),
                               coverage: .of(dayKeys: food.map(\.day)), readWith: tools([.foodLog])))
        }
    }

    /// The coach's saved facts in force, with their category, pin, confirmation and the day saved. Only called with
    /// the memory grant, the same gate that lets pinned and relevant facts ride a prompt.
    private func memoryInventory(now: Date) -> CoachDataInventory.Memory {
        let memory = CoachMemory.shared
        var items: [CoachDataInventory.MemoryItem] = []
        var expired = 0
        for fact in memory.facts {
            if let until = fact.validUntil, until < now { expired += 1; continue }
            guard memory.isActive(fact, now: now) else { continue }
            let status: CoachDataInventory.MemoryItem.Status
            switch fact.verification {
            case .confirmed: status = .confirmed
            case .hypothesis: status = .hypothesis
            case .pendingConfirmation: status = .unconfirmed
            }
            items.append(.init(category: fact.category.label, text: fact.text,
                               pinned: fact.importance == .pinned && fact.verification == .confirmed,
                               status: status, savedDay: StoreReader.localDayKey(fact.createdAt)))
        }
        return .init(items: items, expired: expired, conversations: conversations.count)
    }
}
