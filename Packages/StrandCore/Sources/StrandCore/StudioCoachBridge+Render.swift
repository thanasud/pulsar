import Foundation
import StrandTraining

// MARK: - Training Studio: what the coach reads back
//
// Compact JSON for the coach: the athlete profile with every value's basis and range, the solver's strategies, the
// validator's findings and the audit. Weeks are summarised (one line per phase, one week of sessions per strategy)
// rather than spelled out, so a reply stays a few kilobytes however long the season is. Weeks are numbered from 1
// here, as in the coach's input. Units are plain and sit in the key names (`_kg`, `_bpm`, `_min`); paces read
// "m:ss" per kilometre.
//
// Analysis migration required: no. Read-only formatting.
//
// Every string here is read by the coach (a language model), never shown on a screen.
// i18n: prompt

extension StudioCoachBridge {

    // MARK: What the wearer said

    /// What the wearer said about the plan in the last six weeks (round-2 plan B.2.8): feeling per kind, the last week
    /// answers, liked and disliked exercises, spared body parts and sessions said too long or too short twice. Empty
    /// when there is nothing, so the context stays silent. Text only, on the device, within the coach consent.
    public static func renderFeedback(_ rows: [StudioFeedback], spared: Set<BodyCare.Part>, active: StudioPlan?,
                                      today: String, titles: [String: String]) -> String {
        let s = StudioFeedbackSummary.make(rows, today: today)
        guard !s.isEmpty || !spared.isEmpty else { return "" }
        var lines = ["What the wearer said (last 6 weeks):"]
        if !s.feelingByFamily.isEmpty {
            let kinds = s.feelingByFamily.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key.rawValue) \(String(format: "%+.1f", $0.value.mean)) (\($0.value.n))" }
            lines.append("- Feeling by kind, -2 rough to +2 great (answers): " + kinds.joined(separator: ", "))
        }
        if let rough = s.unpleasant { lines.append("- \(rough.rawValue) felt rough the last three times") }
        if !s.weekAnswers.isEmpty {
            let words = s.weekAnswers.map { $0 > 0 ? "too much" : $0 < 0 ? "too little" : "about right" }
            lines.append("- Last week answers, newest first: " + words.joined(separator: ", "))
        }
        let name = { (id: String) in titles[id] ?? id }
        if !s.liked.isEmpty { lines.append("- Likes: " + s.liked.sorted().map(name).joined(separator: ", ")) }
        if !s.disliked.isEmpty { lines.append("- Dislikes: " + s.disliked.sorted().map(name).joined(separator: ", ")) }
        if !spared.isEmpty {
            lines.append("- Spared body parts now: " + spared.map(\.rawValue).sorted().joined(separator: ", "))
        }
        let sessions = active.map { p in (0..<p.totalWeeks).flatMap { p.week($0) } } ?? []
        for id in s.lengthSessions {
            guard let trend = s.lengthTrend(sessionId: id) else { continue }
            let title = sessions.first { $0.id == id }?.title ?? id
            lines.append("- \(title): said too \(trend > 0 ? "long" : "short") twice")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Plan context

    /// What the coach needs before planning (`get_plan_context`): the athlete profile, the safety limits the
    /// planner holds, the saved equipment, the followed plan and the drafts.
    public static func renderPlanContext(profile: AthleteProfile?, limits: PlanLimits, equipment: Set<String>,
                                         active: StudioPlan?, drafts: [StudioPlan], today: String,
                                         titles: [String: String]) -> String {
        var limitLines: [J] = []
        if limits.stop { limitLines.append(.string("stop: warning signs are open; no plan is built until a doctor has checked them")) }
        if limits.holdWeights { limitLines.append(.string("hold weights: no load increases while this lasts")) }
        if limits.noMaxStrength { limitLines.append(.string("no maximal strength: no working set under \(PlanLimits.minimumReps) reps")) }
        if limits.clearance { limitLines.append(.string("suggest a doctor's clearance before starting")) }
        var o: [(String, J)] = [
            ("today", .string(today)),
            ("weeks_numbered_from", .int(1)),
            ("profile", profile.map { profileJSON($0, titles: titles) } ?? .string("no athlete model yet; plans use typical values")),
            ("safety_limits", limitLines.isEmpty ? .string("none") : .array(limitLines)),
            ("equipment", equipment.isEmpty ? .string("full gym (nothing saved)") : .array(equipment.sorted().map(J.string))),
        ]
        if let active {
            o.append(("followed_plan", outlineSummary(active, today: today)))
        } else {
            o.append(("followed_plan", .string("none")))
        }
        o.append(("drafts", .array(drafts.prefix(8).map { outlineSummary($0, today: today) })))
        return J.object(o).text
    }

    static func profileJSON(_ p: AthleteProfile, titles: [String: String]) -> J {
        var strength: [(String, J)] = []
        if !p.oneRepMax.isEmpty {
            strength.append(("one_rep_max_kg", .array(p.oneRepMax.sorted { $0.value.value > $1.value.value }.prefix(12).map { key, e in
                .object([("lift", .string(titles[key] ?? key)), ("id", .string(key))] + estimate(e))
            })))
        }
        if let g = p.strengthGainPerWeek { strength.append(("gain_per_week_pct", .object(estimate(g, scale: 100)))) }
        if !p.volumeTolerance.isEmpty {
            strength.append(("hard_sets_tolerated_per_week", .object(p.volumeTolerance.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { ($0.key.rawValue, J.object(estimate($0.value))) })))
        }
        var endurance: [(String, J)] = []
        if let cs = p.criticalSpeed, cs.value > 0 {
            // Faster speed is a shorter pace: the range flips.
            var e: [(String, J)] = [("v", .string(pace(1000 / cs.value)))]
            if cs.low != cs.high, cs.low > 0, cs.high > 0 {
                e.append(("range", .array([.string(pace(1000 / cs.high)), .string(pace(1000 / cs.low))])))
            }
            e += [("basis", .string(cs.basis.rawValue)), ("n", .int(cs.observations))]
            endurance.append(("critical_speed_pace_per_km", .object(e)))
        }
        if let d = p.dPrime { endurance.append(("d_prime_m", .object(estimate(d)))) }
        if let x = p.maxHeartRate { endurance.append(("max_hr_bpm", .object(estimate(x)))) }
        if let x = p.restingHeartRate { endurance.append(("resting_hr_bpm", .object(estimate(x)))) }
        if let x = p.vo2max { endurance.append(("vo2max_ml_kg_min", .object(estimate(x)))) }
        if let x = p.aerobicDecoupling { endurance.append(("aerobic_decoupling_pct", .object(estimate(x)))) }
        if let x = p.recentRunMinutesPerWeek { endurance.append(("recent_run_min_per_week", .int(x))) }
        if let weekly = p.recentMinutesPerWeek?.filter({ $0.key != .running }), !weekly.isEmpty {
            endurance.append(("recent_min_per_week", .object(weekly.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { ($0.key.rawValue, J.int($0.value)) })))
        }
        if !p.longestRecentMinutes.isEmpty {
            endurance.append(("longest_recent_min", .object(p.longestRecentMinutes.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { ($0.key.rawValue, J.int($0.value)) })))
        }
        var habits: [(String, J)] = []
        if !p.adherenceByWeekday.isEmpty {
            habits.append(("sessions_done_pct_by_weekday", .object(p.adherenceByWeekday.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { (dayName($0.key), J.object(estimate($0.value, scale: 100))) })))
        }
        if !p.usualStartByWeekday.isEmpty {
            habits.append(("usual_start_by_weekday", .object(p.usualStartByWeekday.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { (dayName($0.key), J.string(clock($0.value))) })))
        }
        if let k = p.durationKept { habits.append(("share_of_planned_length_trained_pct", .object(estimate(k, scale: 100)))) }
        var o: [(String, J)] = [("computed_for", .string(p.computedFor)), ("experience", .string(p.experience.rawValue)),
                                ("sex", .string(p.sex.rawValue))]
        if !strength.isEmpty { o.append(("strength", .object(strength))) }
        if !endurance.isEmpty { o.append(("endurance", .object(endurance))) }
        if !p.recoveryHours.isEmpty {
            o.append(("hours_to_recover", .object(p.recoveryHours.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { ($0.key.rawValue, J.object(estimate($0.value))) })))
        }
        if !habits.isEmpty { o.append(("habits", .object(habits))) }
        o.append(("basis_means", .string("measured: a test or logged max; personal: the wearer's own data; population: a typical value until their data says more. n: observations.")))
        return .object(o)
    }

    static func estimate(_ e: StudioEstimate, scale: Double = 1) -> [(String, J)] {
        var o: [(String, J)] = [("v", .number(e.value * scale))]
        if e.low != e.high { o.append(("range", .array([.number(e.low * scale), .number(e.high * scale)]))) }
        o.append(("basis", .string(e.basis.rawValue)))
        if e.observations > 0 { o.append(("n", .int(e.observations))) }
        return o
    }

    // MARK: Strategies

    /// The solver's strategies (`solve_plan`): per strategy the coverage of each goal as a word and its expected
    /// band, the weekly minutes, conflicts, what it gives up, its phases and its first week.
    public static func renderCandidates(_ candidates: [StudioCandidate], notes: [String] = [], titles: [String: String]) -> String {
        guard !candidates.isEmpty else {
            return J.object([("candidates", .array([])),
                             ("why", .string("no plan: the safety limits stop planning or there is no goal"))]).text
        }
        var o: [(String, J)] = [("weeks_numbered_from", .int(1))]
        if !notes.isEmpty { o.append(("notes", .array(notes.map(J.string)))) }
        o.append(("candidates", .array(candidates.map { c in
            let goals = c.plan.goals
            var entry: [(String, J)] = [
                ("strategy", .string(c.strategy.rawValue)),
                ("title", .string(c.plan.title)),
                ("start_day", .string(c.plan.startDay)),
                ("weeks", .int(c.plan.totalWeeks)),
                ("phases", .string(phaseLine(c.plan))),
                ("weekly_minutes", .int(c.weeklyMinutes)),
                ("goals", .array(c.outlooks.map { outlook in
                    var g: [(String, J)] = [("goal", .string(outlook.goalId))]
                    if let kind = goals.goals.first(where: { $0.id == outlook.goalId })?.kind { g.append(("kind", .string(kind.rawValue))) }
                    g.append(("coverage", .string(coverageWord(outlook.coverage))))
                    g += outlookBand(outlook)
                    return .object(g)
                })),
            ]
            if !c.sacrifices.isEmpty { entry.append(("gives_up", .array(c.sacrifices.map(J.string)))) }
            if !c.conflicts.isEmpty {
                entry.append(("conflicts", .array(c.conflicts.map {
                    .object([("code", .string($0.code.rawValue)), ("goals", .array($0.goalIds.map(J.string)))])
                })))
            }
            entry.append(("week_1", .array(c.plan.week(0).sorted(by: sessionOrder).map { sessionJSON($0, titles: titles) })))
            return .object(entry)
        })))
        return J.object(o).text
    }

    /// Coverage as the strategy grid words it: what share of what the goal could use the plan supplies.
    public static func coverageWord(_ c: Double) -> String {
        switch c {
        case 0.95...: return "full"
        case 0.8..<0.95: return "most"
        case 0.5..<0.8: return "part"
        case 0.2..<0.5: return "little"
        default: return "none"
        }
    }

    static func outlookBand(_ o: StudioGoalOutlook) -> [(String, J)] {
        func format(_ v: Double) -> J {
            switch o.measure {
            case .raceTimeS: return .string(raceTime(Int(v.rounded())))
            case .criticalSpeed: return v > 0 ? .string(pace(1000 / v)) : .null
            default: return .number(v)
            }
        }
        let unit: String
        switch o.measure {
        case .raceTimeS: unit = "race time h:mm:ss"
        case .oneRepMaxKg: unit = "estimated 1RM kg, goal lifts summed"
        case .hardSetsPerWeek: unit = "hard sets a week"
        case .activeMinutesPerWeek: unit = "active minutes a week"
        case .criticalSpeed: unit = "critical speed pace per km"
        }
        var out: [(String, J)] = [("measure", .string(unit))]
        if let now = o.now { out.append(("now", format(now))) }
        if let e = o.expected {
            out.append(("expected", format(e.value)))
            if e.low != e.high {
                // A pace or a time reads best from fastest to slowest; the numbers from low to high.
                let ends = o.measure == .criticalSpeed ? [e.high, e.low] : [e.low, e.high]
                out.append(("range", .array(ends.map(format))))
            }
            out.append(("basis", .string(e.basis.rawValue)))
        } else {
            out.append(("expected", .string("no model for this goal yet; coverage only")))
        }
        return out
    }

    // MARK: Review: findings and audit

    /// What `audit_plan`, `propose_training_plan`, `revise_training_plan` and `import_training_plan` return: the plan
    /// in outline (with the session ids a revision names), the validator's findings and the audit.
    public static func renderReview(plan: StudioPlan, findings: [StudioFinding], audit: StudioAudit?, notes: [String] = [],
                                    status: String? = nil, today: String, titles: [String: String]) -> String {
        var o: [(String, J)] = [("weeks_numbered_from", .int(1))]
        if let status { o.append(("status", .string(status))) }
        if !notes.isEmpty { o.append(("notes", .array(notes.map(J.string)))) }
        o.append(("plan", outline(plan, today: today, titles: titles)))
        o.append(("findings", findingsJSON(findings)))
        if let audit { o.append(("audit", auditJSON(audit, plan: plan))) }
        return J.object(o).text
    }

    /// The findings, one entry per code, severity, session and values, with the weeks it appears in.
    static func findingsJSON(_ findings: [StudioFinding]) -> J {
        guard !findings.isEmpty else { return .array([]) }
        var order: [String] = []
        var groups: [String: (f: StudioFinding, weeks: [Int])] = [:]
        for f in findings {
            let key = [f.code.rawValue, f.severity.rawValue, f.sessionId ?? "",
                       f.values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")]
                .joined(separator: "|")
            if groups[key] == nil { order.append(key); groups[key] = (f, []) }
            if let w = f.weekIndex, !(groups[key]!.weeks.contains(w + 1)) { groups[key]!.weeks.append(w + 1) }
        }
        let rank: [StudioFinding.Severity: Int] = [.blocking: 0, .notice: 1, .repaired: 2, .info: 3]
        let sorted = order.compactMap { groups[$0] }.sorted { (rank[$0.f.severity] ?? 9) < (rank[$1.f.severity] ?? 9) }
        var out: [J] = sorted.prefix(40).map { g in
            var e: [(String, J)] = [("code", .string(g.f.code.rawValue)), ("severity", .string(g.f.severity.rawValue))]
            if !g.weeks.isEmpty { e.append(("weeks", .string(weekRanges(g.weeks)))) }
            if let s = g.f.sessionId { e.append(("session", .string(s))) }
            if !g.f.values.isEmpty {
                e.append(("values", .object(g.f.values.sorted { $0.key < $1.key }.map { ($0.key, J.string($0.value)) })))
            }
            return .object(e)
        }
        if sorted.count > 40 { out.append(.string("and \(sorted.count - 40) more")) }
        return .array(out)
    }

    static func auditJSON(_ a: StudioAudit, plan: StudioPlan) -> J {
        var total: [StudioEffort: Int] = [:]
        for week in a.effortMinutes { for (e, m) in week { total[e, default: 0] += m } }
        let all = total.values.reduce(0, +)
        let easy = total.filter { $0.key.isEasy }.values.reduce(0, +)
        var o: [(String, J)] = [("weeks", .int(plan.totalWeeks))]
        if all > 0 {
            o.append(("endurance_min_by_effort", .object(StudioEffort.allCases.compactMap { e in
                total[e].map { (e.rawValue, J.int($0)) }
            })))
            o.append(("easy_share_pct", .int(Int((Double(easy) / Double(all) * 100).rounded()))))
            o.append(("endurance_min_by_week", .array(a.effortMinutes.map { J.int($0.values.reduce(0, +)) })))
        }
        var regions: [TrainingBodyRegion: [Double]] = [:]
        for (i, week) in a.hardSets.enumerated() {
            for (r, n) in week { regions[r, default: Array(repeating: 0, count: a.hardSets.count)][i] = n }
        }
        if !regions.isEmpty {
            o.append(("hard_sets_per_week_by_region", .object(regions.sorted { $0.key.rawValue < $1.key.rawValue }.map { r, list in
                (r.rawValue, J.object([("min", .number(list.min() ?? 0)), ("max", .number(list.max() ?? 0)),
                                       ("avg", .number(list.reduce(0, +) / Double(max(1, list.count))))]))
            })))
        }
        o.append(("load_by_week", .array(a.weeklyLoad.map { J.int(Int($0.rounded())) })))
        var steepest: (pct: Int, week: Int)?
        for i in a.weeklyLoad.indices.dropFirst() where a.weeklyLoad[i - 1] > 0 {
            let pct = Int(((a.weeklyLoad[i] / a.weeklyLoad[i - 1] - 1) * 100).rounded())
            if pct > (steepest?.pct ?? 0) { steepest = (pct, i + 1) }
        }
        if let steepest { o.append(("steepest_rise", .string("+\(steepest.pct)% into week \(steepest.week)"))) }
        let gaps = a.hardSpacingHours.flatMap { $0 }
        if let shortest = gaps.min() { o.append(("shortest_gap_between_hard_sessions_h", .int(shortest))) }
        o.append(("goal_coverage", .object(plan.goals.goals.map { g in
            let c = a.goalCoverage[g.id] ?? 0
            return (g.id, J.object([("pct", .int(Int((c * 100).rounded()))), ("word", .string(coverageWord(c)))]))
        })))
        o.append(("findings", findingsJSON(a.findings)))
        return .object(o)
    }

    // MARK: Plan outline

    /// A plan in outline: its frame, each phase with its template sessions and growth, and the rewritten weeks.
    public static func renderPlanOutline(_ plan: StudioPlan, today: String, titles: [String: String]) -> String {
        outline(plan, today: today, titles: titles).text
    }

    static func outline(_ plan: StudioPlan, today: String, titles: [String: String]) -> J {
        var o: [(String, J)] = [
            ("id", .string(plan.id)), ("title", .string(plan.title)), ("origin", .string(plan.origin.rawValue)),
            ("start_day", .string(plan.startDay)), ("weeks", .int(plan.totalWeeks)),
            ("periodization", .string(plan.periodization.rawValue)),
        ]
        if let w = currentWeek(plan, today: today) { o.append(("current_week", .int(w))) }
        if let s = plan.strategy { o.append(("strategy", .string(s.rawValue))) }
        o.append(("goals", .array(plan.goals.goals.map(goalJSON))))
        o.append(("days", .array(plan.availability.days.map { d in
            var e: [(String, J)] = [("weekday", .string(dayName(d.weekday))), ("minutes", .int(d.minutes))]
            if let s = d.preferredStart { e.append(("start", .string(clock(s)))) }
            if d.allowsDouble { e.append(("double", .bool(true))) }
            return .object(e)
        })))
        if !plan.availability.fixed.isEmpty {
            o.append(("fixed", .array(plan.availability.fixed.map { sessionJSON($0, titles: titles) })))
        }
        var first = 1
        o.append(("phases", .array(plan.phases.enumerated().map { k, p in
            var e: [(String, J)] = [("n", .int(k + 1)), ("id", .string(p.id)), ("kind", .string(p.kind.rawValue)),
                                    ("weeks", .string(p.weeks == 1 ? "\(first)" : "\(first)-\(first + p.weeks - 1)"))]
            first += p.weeks
            let g = p.growth
            var growth: [(String, J)] = []
            if g.enduranceStep > 0 { growth.append(("endurance_step", .number(g.enduranceStep))) }
            if g.addSetEveryWeeks > 0 { growth.append(("add_set_every_weeks", .int(g.addSetEveryWeeks))) }
            if g.lighterEvery > 0 {
                growth.append(("lighter_every", .int(g.lighterEvery)))
                growth.append(("lighter_share", .number(g.lighterShare)))
            }
            if !growth.isEmpty { e.append(("growth", .object(growth))) }
            e.append(("sessions", .array(p.template.sorted(by: sessionOrder).map { sessionJSON($0, titles: titles) })))
            return .object(e)
        })))
        if !plan.overrides.isEmpty {
            o.append(("rewritten_weeks", .array(plan.overrides.keys.sorted().map { i in
                .object([("week", .int(i + 1)),
                         ("sessions", .array((plan.overrides[i] ?? []).sorted(by: sessionOrder).map { sessionJSON($0, titles: titles) }))])
            })))
        }
        if let n = plan.coachNotes { o.append(("coach_notes", .string(n))) }
        if !plan.critiques.isEmpty {
            o.append(("critiques", .array(plan.critiques.map {
                .object([("wish", .string($0.wish)), ("recommendation", .string($0.recommendation)), ("why", .string($0.why)),
                         ("accepted", .bool($0.accepted))])
            })))
        }
        return .object(o)
    }

    /// A plan in one line per fact, for lists (the followed plan, the drafts).
    static func outlineSummary(_ plan: StudioPlan, today: String) -> J {
        var o: [(String, J)] = [("id", .string(plan.id)), ("title", .string(plan.title)),
                                ("origin", .string(plan.origin.rawValue)), ("start_day", .string(plan.startDay)),
                                ("weeks", .int(plan.totalWeeks)), ("phases", .string(phaseLine(plan)))]
        if let w = currentWeek(plan, today: today) { o.append(("current_week", .int(w))) }
        o.append(("goals", .array(plan.goals.goals.map(goalJSON))))
        return .object(o)
    }

    static func currentWeek(_ plan: StudioPlan, today: String) -> Int? {
        guard let d = StudioDay.days(from: plan.startDay, to: today), d >= 0, d / 7 < plan.totalWeeks else { return nil }
        return d / 7 + 1
    }

    static func phaseLine(_ plan: StudioPlan) -> String {
        plan.phases.map { "\($0.kind.rawValue) \($0.weeks)" }.joined(separator: ", ")
    }

    static func goalJSON(_ g: StudioGoal) -> J {
        var o: [(String, J)] = [("id", .string(g.id)), ("kind", .string(g.kind.rawValue))]
        if let d = g.dueDay { o.append(("due_day", .string(d))) }
        if let t = g.effectiveTier { o.append(("tier", .string(t.rawValue))) }
        if let f = g.family { o.append(("sport_family", .string(f.rawValue))) }
        if let m = g.multisport {
            o.append(("multisport", .string(m.format.rawValue)))
            if let w = m.weakLeg { o.append(("weak_side", .string(w.rawValue))) }
        }
        if g.openWater == true { o.append(("open_water", .bool(true))) }
        if let d = g.distanceM { o.append(("distance_m", .number(d))) }
        if let t = g.targetTimeS { o.append(("target_time", .string(raceTime(t)))) }
        if let w = g.targetWeightKg { o.append(("target_weight_kg", .number(w))) }
        if !g.lifts.isEmpty { o.append(("lifts", .array(g.lifts.map { .string($0.exerciseId) }))) }
        if !g.regions.isEmpty { o.append(("regions", .array(g.regions.map { .string($0.rawValue) }))) }
        if let s = g.sport { o.append(("sport", .string(s.rawValue))) }
        if let d = g.seasonStart { o.append(("season_start", .string(d))) }
        if let d = g.seasonEnd { o.append(("season_end", .string(d))) }
        return .object(o)
    }

    static func sessionOrder(_ a: StudioSession, _ b: StudioSession) -> Bool {
        (a.weekday.rawValue, a.startMinute ?? 0) < (b.weekday.rawValue, b.startMinute ?? 0)
    }

    static func sessionJSON(_ s: StudioSession, titles: [String: String]) -> J {
        var o: [(String, J)] = [("id", .string(s.id)), ("day", .string(dayName(s.weekday))), ("title", .string(s.title)),
                                ("family", .string(s.family.rawValue)), ("effort", .string(s.effort.rawValue)),
                                ("min", .int(s.minutes))]
        if let start = s.startMinute { o.append(("start", .string(clock(start)))) }
        if s.isKey { o.append(("key", .bool(true))) }
        if s.isRace { o.append(("race", .bool(true))) }
        if let before = s.brickAfter { o.append(("follows", .string(before))) }
        if !s.serves.isEmpty { o.append(("serves", .array(s.serves.map(J.string)))) }
        let what = contentLine(s.content, titles: titles)
        if !what.isEmpty { o.append(("what", .string(what))) }
        return .object(o)
    }

    /// The session's content in one line: "Back Squat [noop:back-squat] 4x5 RIR2 rest 3:00; ...",
    /// "warmup 10 min easy; 5x(work 3 min hard, recover 2 min recovery)", "hip-90-90 60 s/side x2".
    public static func contentLine(_ c: StudioContent, titles: [String: String]) -> String {
        switch c {
        case .strength(let st):
            return st.exercises.map { ex in
                let name = titles[ex.exerciseId].map { "\($0) [\(ex.exerciseId)]" } ?? ex.exerciseId
                let warm = ex.sets.filter { $0.kind == .warmup }.count
                var groups: [(set: StudioSet, n: Int)] = []
                for set in ex.sets where set.kind != .warmup {
                    if let last = groups.last, last.set == set { groups[groups.count - 1].n += 1 } else { groups.append((set, 1)) }
                }
                var parts = [name] + groups.map { setLine($0.set, count: $0.n) }
                if warm > 0 { parts.append("+\(warm) warm-up") }
                parts.append("rest \(span(ex.restSeconds))")
                if let g = ex.supersetGroup { parts.append("superset \(g)") }
                return parts.joined(separator: " ")
            }.joined(separator: "; ")
        case .endurance(let e):
            return e.steps.map(stepLine).joined(separator: "; ")
        case .mobility(let drills):
            return drills.map { d in
                let name = d.exerciseId.map { id in titles[id].map { "\($0) [\(id)]" } ?? id } ?? d.key ?? "drill"
                return "\(name) \(d.seconds) s\(d.perSide ? "/side" : "")\(d.rounds > 1 ? " x\(d.rounds)" : "")"
            }.joined(separator: "; ")
        case .fixed: return "fixed: the wearer's own session"
        case .rest: return ""
        }
    }

    static func setLine(_ s: StudioSet, count: Int) -> String {
        var reps: String
        if let lo = s.repsMin, let hi = s.repsMax { reps = lo == hi ? "\(lo)" : "\(lo)-\(hi)" }
        else if let d = s.durationS { reps = "\(d) s" }
        else { reps = "max" }
        var out = s.kind == .working ? "\(count)x\(reps)" : "\(count)x\(reps) \(s.kind.rawValue)"
        if let r = s.rir { out += " RIR\(trim(r))" }
        if let p = s.percent1RM { out += " @\(Int((p * 100).rounded()))%" }
        if let w = s.weightKg { out += " \(trim(w)) kg" }
        if let t = s.tempo { out += " tempo \(t)" }
        if let b = s.backoffShare { out += " at \(Int((b * 100).rounded()))% of top" }
        return out
    }

    static func stepLine(_ s: StudioStep) -> String {
        if s.isGroup { return "\(s.repeats)x(" + s.children.map(stepLine).joined(separator: ", ") + ")" }
        var out = "\(s.role.rawValue) \(lengthLine(s.length))"
        if let t = s.target { out += " " + targetLine(t) }
        return out
    }

    static func lengthLine(_ l: StudioStepLength) -> String {
        switch l {
        case .seconds(let x): return x % 60 == 0 && x >= 60 ? "\(x / 60) min" : span(x)
        case .meters(let m): return m >= 1000 ? "\(trim(m / 1000)) km" : "\(Int(m.rounded())) m"
        case .untilHeartRateBelow(let bpm, let maxS): return "until HR < \(bpm) (max \(span(maxS)))"
        case .open: return "open"
        }
    }

    static func targetLine(_ t: StudioTarget) -> String {
        switch t {
        case .effort(let e): return e.rawValue
        case .zone(let z): return "zone \(z)"
        case .pace(let fast, let slow): return "\(pace(Double(fast)))-\(pace(Double(slow)))/km"
        case .heartRate(let lo, let hi): return "\(lo)-\(hi) bpm"
        case .power(let lo, let hi): return "\(lo)-\(hi) W"
        case .criticalSpeedShare(let lo, let hi): return "\(Int((lo * 100).rounded()))-\(Int((hi * 100).rounded()))% CS"
        case .criticalPowerShare(let lo, let hi): return "\(Int((lo * 100).rounded()))-\(Int((hi * 100).rounded()))% CP"
        case .cssShare(let lo, let hi): return "\(Int((lo * 100).rounded()))-\(Int((hi * 100).rounded()))% CSS"
        }
    }

    // MARK: Exercise search

    /// Searches the wearer's exercise catalogue (`find_exercises`), one entry per exercise (`ExerciseIdentity`).
    /// Every word of `query` must appear in the name or an alias; `pattern` is a `TrainingMovementPattern`;
    /// `muscle` a muscle id or a body region; `equipment` an equipment id. `available` marks what the wearer's saved
    /// equipment does not cover. The only place the coach learns an exercise id.
    public static func findExercises(_ catalog: [TrainingExercise], query: String?, pattern: String?, muscle: String?,
                                     equipment: String?, available: Set<String> = [], limit: Int = 15) -> String {
        var problems: [String] = []
        let wantedPattern: TrainingMovementPattern? = pattern.flatMap { raw in
            let f = StudioCoachReader.folded(raw)
            if let p = TrainingMovementPattern.allCases.first(where: { StudioCoachReader.folded($0.rawValue) == f }) { return p }
            problems.append("pattern \"\(raw)\" is unknown; one of " + TrainingMovementPattern.allCases.map(\.rawValue).joined(separator: ", "))
            return nil
        }
        let muscleKey = muscle.map { StudioCoachReader.folded($0) }
        let region = muscleKey.flatMap { m in TrainingBodyRegion.allCases.first { $0.rawValue == m } }
        let gear = equipment.map(TrainingEquipmentCatalog.canonical)
        if let gear, !TrainingEquipmentCatalog.isKnown(gear) {
            problems.append("equipment \"\(equipment!)\" is unknown; one of " + TrainingEquipmentCatalog.known.sorted().joined(separator: ", "))
        }
        guard problems.isEmpty else { return J.object([("error", .array(problems.map(J.string)))]).text }

        let words = (query ?? "").lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        struct Hit { let e: TrainingExercise; let a: ExerciseAnatomy?; let score: Int }
        var hits: [Hit] = []
        for e in ExerciseIdentity.distinct(catalog) {
            let a = TrainingMuscleProjection.anatomy(for: e)
            if let wantedPattern, a?.movementPattern != wantedPattern { continue }
            let muscles = Set([e.primaryMuscleId].compactMap { $0 } + e.secondaryMuscleIds
                              + (a?.primaryMuscleIds ?? []) + (a?.secondaryMuscleIds ?? []))
            if let muscleKey {
                if let region {
                    if !muscles.contains(where: { TrainingBodyRegion.forMuscle($0) == region }) { continue }
                } else if !muscles.contains(where: { StudioCoachReader.folded($0) == muscleKey }) { continue }
            }
            let ownGear = Set((e.equipmentIds + (a?.equipmentIds ?? [])).map(TrainingEquipmentCatalog.canonical))
            if let gear, !ownGear.contains(gear) { continue }
            var score = 0
            if !words.isEmpty {
                let title = e.title.lowercased()
                let haystack = ([title] + e.aliases + (a?.aliases ?? [])).map { $0.lowercased() }.joined(separator: " | ")
                guard words.allSatisfy({ haystack.contains($0) }) else { continue }
                if title == words.joined(separator: " ") { score -= 100 }
                if words.allSatisfy({ title.contains($0) }) { score -= 10 }
                score += title.count / 4
            }
            if e.source == .noop { score -= 5 }
            hits.append(Hit(e: e, a: a, score: score))
        }
        hits.sort { ($0.score, $0.e.title) < ($1.score, $1.e.title) }
        let n = max(1, min(limit, 40))
        var o: [(String, J)] = [("matches", .int(hits.count))]
        o.append(("exercises", .array(hits.prefix(n).map { h in
            var x: [(String, J)] = [("id", .string(h.e.id)), ("title", .string(h.e.title))]
            if let p = h.a?.movementPattern { x.append(("pattern", .string(p.rawValue))) }
            let primary = h.a?.primaryMuscleIds ?? [h.e.primaryMuscleId].compactMap { $0 }
            x.append(("primary", .array(primary.map(J.string))))
            let gearList = h.e.equipmentIds.isEmpty ? (h.a?.equipmentIds ?? []) : h.e.equipmentIds
            x.append(("equipment", .array(gearList.map(J.string))))
            if !available.isEmpty, !TrainingEquipmentCatalog.matches(gearList, available: available) {
                x.append(("missing_gear", .bool(true)))
            }
            return .object(x)
        })))
        if hits.count > n { o.append(("more", .string("\(hits.count - n) more; narrow the search"))) }
        if hits.isEmpty { o.append(("hint", .string("nothing matched; try fewer words, another name or only a pattern or muscle"))) }
        return J.object(o).text
    }

    /// Titles by exercise id, for the readouts.
    public static func titles(_ catalog: [TrainingExercise]) -> [String: String] {
        var out: [String: String] = [:]
        for e in catalog where out[e.id] == nil { out[e.id] = e.title }
        return out
    }

    // MARK: Formatting

    static func dayName(_ d: TrainingWeekday) -> String {
        ["", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"][d.rawValue]
    }

    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    /// Seconds per kilometre as "m:ss".
    static func pace(_ secondsPerKm: Double) -> String {
        guard secondsPerKm.isFinite, secondsPerKm > 0 else { return "-" }
        let s = Int(secondsPerKm.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func raceTime(_ s: Int) -> String { String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }

    /// A rest or a step as "90 s" or "2:30".
    static func span(_ s: Int) -> String { s < 120 ? "\(s) s" : String(format: "%d:%02d", s / 60, s % 60) }

    static func trim(_ d: Double) -> String {
        let r = (d * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    static func weekRanges(_ weeks: [Int]) -> String {
        let w = weeks.sorted()
        var out: [String] = []
        var i = 0
        while i < w.count {
            var j = i
            while j + 1 < w.count, w[j + 1] == w[j] + 1 { j += 1 }
            out.append(i == j ? "\(w[i])" : "\(w[i])-\(w[j])")
            i = j + 1
        }
        return out.joined(separator: ",")
    }

    // MARK: JSON with ordered keys

    /// A JSON value that keeps its keys in the order written, so the coach reads the important fields first.
    indirect enum J {
        case string(String), int(Int), number(Double), bool(Bool), array([J]), object([(String, J)]), null

        var text: String {
            var out = ""
            write(&out)
            return out
        }

        func write(_ out: inout String) {
            switch self {
            case .string(let s): J.quote(s, &out)
            case .int(let i): out += String(i)
            case .number(let d):
                guard d.isFinite else { out += "null"; return }
                let r = (d * 100).rounded() / 100
                out += r == r.rounded() && abs(r) < 1e15 ? String(Int(r)) : String(r)
            case .bool(let b): out += b ? "true" : "false"
            case .null: out += "null"
            case .array(let a):
                out += "["
                for (k, v) in a.enumerated() {
                    if k > 0 { out += "," }
                    v.write(&out)
                }
                out += "]"
            case .object(let o):
                out += "{"
                for (k, (key, v)) in o.enumerated() {
                    if k > 0 { out += "," }
                    J.quote(key, &out)
                    out += ":"
                    v.write(&out)
                }
                out += "}"
            }
        }

        static func quote(_ s: String, _ out: inout String) {
            out += "\""
            for u in s.unicodeScalars {
                switch u {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\r": out += "\\r"
                case "\t": out += "\\t"
                case _ where u.value < 0x20: out += String(format: "\\u%04x", u.value)
                default: out.unicodeScalars.append(u)
                }
            }
            out += "\""
        }
    }

    /// The wearer's reasons in a hard week (round-2 plan C.P2.6): a lighter week, two or more missed sessions, or a
    /// week the wearer called too much. Empty otherwise, and empty without reasons. The own words only with consent.
    public static func renderMotives(_ plan: StudioPlan, today: String, missed: Int, lastWeekAnswer: Int?,
                                     sharesOwnWhy: Bool) -> String {
        let motives = plan.motives ?? []
        let own = sharesOwnWhy ? StudioMotive.ownWhy(plan.ownWhy) : nil
        guard !motives.isEmpty || own != nil else { return "" }
        let lighter = plan.weekIndex(of: today).map { plan.isLighterWeek($0) } ?? false
        let tooMuch = lastWeekAnswer == PlanFeedback.WeekAnswer.tooMuch.rawValue
        guard lighter || missed >= 2 || tooMuch else { return "" }
        var lines = ["hard_week: yes" + (missed >= 2 ? " (\(missed) sessions missed)" : lighter ? " (lighter week)" : " (week felt too much)")]
        if !motives.isEmpty { lines.append("The wearer's reasons: " + motives.map(\.rawValue).joined(separator: ", ")) }
        if let own { lines.append("In their own words: \"\(own)\"") }
        return lines.joined(separator: "\n")
    }
}
