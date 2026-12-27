import Foundation
import StrandAnalytics
import StrandTraining
import WhoopStore

/// The interval templates the start sheet offers, on both phones: today's guided workouts from the wearer's
/// intervals.icu plan when the shell passes the kept plan (`IntervalsICUPlanCache`), the six built in, then the
/// wearer's own from the store (`intervalTemplate`, so a backup carries them), and today's Studio session when the
/// followed plan has an endurance session today. Also writes the laps a guided workout ran (`workoutLap`).
///
/// Analysis migration required: no.
public enum IntervalLibrary {
    /// The id of the template made from today's Studio session; it is never stored.
    public static let studioTodayID = "studio.today"

    /// Today's intervals.icu plan first (when `planCache` is given; its heart-rate targets read against `zones`,
    /// a workout with one is not offered without them), then the built-ins, then the wearer's own by name.
    public static func all(store: WhoopStore, planCache: IntervalsICUPlanCache? = nil, zones: HRZoneSet? = nil,
                           today: Date = Date()) async -> [IntervalTemplate] {
        var plan: [IntervalTemplate] = []
        if let planCache { plan = await IntervalsICUPlan.templates(for: today, cache: planCache, zones: zones) }
        return plan + IntervalTemplate.builtIns + (await own(store: store))
    }

    public static func own(store: WhoopStore) async -> [IntervalTemplate] {
        let rows = (try? await store.intervalTemplateRows()) ?? []
        let decoder = JSONDecoder()
        return rows.compactMap { row in
            guard let t = try? decoder.decode(IntervalTemplate.self, from: Data(row.json.utf8)), t.builtIn == nil else {
                return nil
            }
            return t
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// One template by id; an intervals.icu plan id (`icu.<event id>`) only from `planCache`, read against `zones`.
    public static func template(id: String, store: WhoopStore, planCache: IntervalsICUPlanCache? = nil,
                                zones: HRZoneSet? = nil) async -> IntervalTemplate? {
        if IntervalsICUPlannedWorkout.isPlanTemplateID(id) {
            guard let planCache else { return nil }
            return await IntervalsICUPlan.template(id: id, cache: planCache, zones: zones)
        }
        if let builtIn = IntervalTemplate.builtIns.first(where: { $0.id == id }) { return builtIn }
        return await own(store: store).first { $0.id == id }
    }

    /// Saves one of the wearer's own templates; false when it is not valid, a built-in, or made from a plan
    /// (Studio's or intervals.icu's), which is read fresh and never stored.
    @discardableResult
    public static func save(_ template: IntervalTemplate, store: WhoopStore,
                            now: Int = Int(Date().timeIntervalSince1970)) async -> Bool {
        guard template.builtIn == nil, template.id != studioTodayID,
              !IntervalsICUPlannedWorkout.isPlanTemplateID(template.id), template.isValid,
              let data = try? JSONEncoder().encode(template) else { return false }
        do {
            try await store.saveIntervalTemplate(id: template.id, json: String(decoding: data, as: UTF8.self),
                                                 updatedAt: now)
            return true
        } catch { return false }
    }

    public static func delete(id: String, store: WhoopStore) async {
        try? await store.deleteIntervalTemplate(id: id)
    }

    /// Moves templates kept by an older version outside the store (the iPhone's settings) into it, once: a template
    /// whose id is already stored is left alone.
    /// Returns the ids now in the store: the shell drops those from the old list, so a deleted one stays deleted.
    @discardableResult
    public static func adoptLegacy(_ templates: [(id: String, name: String, phases: [WorkoutGuidance.Phase])],
                                   store: WhoopStore) async -> Set<String> {
        var stored = Set(((try? await store.intervalTemplateRows()) ?? []).map(\.id))
        for t in templates where !stored.contains(t.id) {
            guard let template = fromPhases(t.phases, id: t.id, name: t.name),
                  await save(template, store: store) else { continue }
            stored.insert(t.id)
        }
        return stored.intersection(templates.map(\.id))
    }

    public static func fromPhases(_ phases: [WorkoutGuidance.Phase], id: String = UUID().uuidString,
                                  name: String) -> IntervalTemplate? {
        var list = phases
        let warmup = list.first?.kind == .warmup ? list.removeFirst() : nil
        let cooldown = list.last?.kind == .cooldown ? list.removeLast() : nil
        var blocks: [IntervalTemplate.Block] = []
        var i = 0
        while i < list.count {
            let work = list[i]
            let recovery = i + 1 < list.count && list[i + 1].kind == .recovery ? list[i + 1] : nil
            blocks.append(.init(work: work, recovery: recovery, repeats: 1))
            i += recovery == nil ? 1 : 2
        }
        let t = IntervalTemplate(id: id, name: name, warmup: warmup, blocks: blocks, cooldown: cooldown)
        return t.isValid ? t : nil
    }

    // MARK: Today's Studio session

    /// Today's endurance session of the followed Studio plan as a template, nil without one.
    public static func studioToday(store: WhoopStore, today: Date = Date()) async -> IntervalTemplate? {
        guard let stored = try? await store.activeStudioPlan(), let plan = stored.plan else { return nil }
        let dayKey = StoreReader.localDayKey(today)
        guard let session = plan.guidedEnduranceSessions(on: dayKey).first else { return nil }
        return fromStudio(session)
    }

    /// A Studio endurance session as phases: its steps unrolled, each by time, distance or pulse, its zone kept.
    public static func fromStudio(_ session: StudioSession) -> IntervalTemplate? {
        guard case .endurance(let e) = session.content else { return nil }
        var phases: [WorkoutGuidance.Phase] = []
        for step in e.flattened {
            let kind: WorkoutGuidance.Phase.Kind
            switch step.role {
            case .warmup: kind = .warmup
            case .cooldown: kind = .cooldown
            case .recover: kind = .recovery
            case .work, .steady, .strides, .drill: kind = .work
            }
            var zone: Int?
            if case .zone(let z) = step.target { zone = min(max(z, 1), 5) }
            switch step.length {
            case .seconds(let s): phases.append(.init(kind: kind, seconds: Double(max(1, s)), targetZone: zone))
            case .meters(let m): phases.append(.init(kind: kind, meters: max(10, m), targetZone: zone))
            case .untilHeartRateBelow(let bpm, let cap):
                phases.append(.init(kind: kind, seconds: Double(max(1, cap)), targetZone: zone, untilBpm: bpm))
            case .open: phases.append(.init(kind: kind, seconds: 300, targetZone: zone))
            }
        }
        guard !phases.isEmpty, phases.count <= 64 else { return nil }
        let t = fromPhases(phases, id: studioTodayID, name: session.title)
        return t
    }

    // MARK: Laps

    /// Stores the phases a guided workout ran as its laps. Nothing is written for a workout without a plan.
    public static func recordLaps(_ guidance: WorkoutGuidance, seconds: Double, meters: Double, key: WorkoutKey,
                                  store: WhoopStore) async {
        let phases = guidance.recordedPhases(seconds: seconds, meters: meters)
        guard !phases.isEmpty else { return }
        let laps = phases.enumerated().map { i, p in
            StoredWorkoutLap(index: i, kind: p.phase.kind.rawValue, seconds: max(0, p.seconds), meters: max(0, p.meters),
                             skipped: p.skipped, targetZone: p.phase.targetZone)
        }
        try? await store.replaceWorkoutLaps(laps, key: key)
    }
}
