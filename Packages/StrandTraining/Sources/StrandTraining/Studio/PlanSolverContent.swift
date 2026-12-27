import Foundation

// MARK: - Training Studio: the solver's day rules and session content
//
// The day arithmetic and heavy-legs rule shared by the solver's search and its season, and the content of endurance,
// mobility, race and field-test sessions built from the existing ladders (`LadderCatalog`, `LadderProgress`).
// PlanSolver.swift describes the method.
//
// Analysis migration required: no. Plans are input.

/// Day arithmetic and the heavy-legs rule, shared by the search and the content.
enum SolverRules {
    /// Days from `a` forward to `b` in a week that wraps.
    static func forward(_ a: TrainingWeekday, _ b: TrainingWeekday) -> Int { (b.rawValue - a.rawValue + 7) % 7 }
    /// Days between two weekdays either way round.
    static func distance(_ a: TrainingWeekday, _ b: TrainingWeekday) -> Int { min(forward(a, b), forward(b, a)) }
    static func next(_ d: TrainingWeekday) -> TrainingWeekday { TrainingWeekday(rawValue: d.rawValue % 7 + 1)! }

    /// Whether heavy legs on `day` sit within `heavyLegsBeforeKeyRunHours` before a key session: the same day
    /// counts too, since the order of two sessions on one day is the scheduler's to set.
    static func legsTooClose(_ day: TrainingWeekday, keys: [TrainingWeekday]) -> Bool {
        keys.contains { forward(day, $0) * 24 <= StudioConstants.heavyLegsBeforeKeyRunHours }
    }

    /// Whether `day` comes within `hoursAfterThreshold` after a hard endurance session the plan placed: only easy work
    /// then, no heavy legs (a second hard session or a long one is already held 48 hours away).
    static func dayAfterHard(_ day: TrainingWeekday, hard: [TrainingWeekday]) -> Bool {
        hard.contains { (1...StudioConstants.hoursAfterThreshold).contains(forward($0, day) * 24) }
    }

    /// The most heavy leg days a week may hold beside its hard endurance: what `maxHardSessions` leaves. The wearer's
    /// own hard sessions count too, but never take the last leg day away.
    static func legDaysAllowed(_ placed: [SolverPlaced], ctx: SolverContext) -> Int {
        let days = Set(placed.filter(\.item.countsTowardDayLimit).map(\.weekday)
            + ctx.fixed.filter(\.countsTowardDayLimit).map(\.weekday)).count
        let hard = placed.filter(\.item.isHard).count + ctx.fixedKeyDays.count
        return max(1, StudioConstants.maxHardSessions(trainingDays: days) - hard)
    }

    static func keyDays(_ placed: [SolverPlaced], ctx: SolverContext) -> [TrainingWeekday] {
        placed.filter(\.item.isKey).map(\.weekday) + ctx.fixedKeyDays
    }

    /// Which split template each strength day gets, so no heavy-legs template sits too close before a key session, on
    /// the day after a hard one or next to another leg day, and no more of them than `legDaysAllowed`.
    /// Templates keep their order where they can (the first valid permutation in lexicographic order). When no order
    /// works, a heavy-legs template on such a day is kept without its leg lifts
    /// (`upperOnly`, an upper-body and trunk session), so a week whose every free day comes before a match still
    /// gets its strength (S28); the search prefers weeks that need none of that (`SolverWeights.legsDropped`).
    static func strengthAssignment(_ placed: [SolverPlaced], ctx: SolverContext)
        -> [(weekday: TrainingWeekday, template: Int, legs: Bool, upperOnly: Bool)]? {
        let days = placed.filter { $0.item.kind == .strength }.map(\.weekday).sorted { $0.rawValue < $1.rawValue }
        guard !days.isEmpty else { return [] }
        let legs = ctx.legsTemplates(days.count)
        let keys = keyDays(placed, ctx: ctx)
        let hard = placed.filter(\.item.isHard).map(\.weekday)
        let safe = days.map { !legsTooClose($0, keys: keys) && !dayAfterHard($0, hard: hard) }
        let allowed = legDaysAllowed(placed, ctx: ctx)
        let legDays = legs.filter { $0 }.count
        if legDays <= min(allowed, safe.filter { $0 }.count) {
            var order = Array(0..<days.count)
            repeat {
                if zip(order, safe).allSatisfy({ !legs[$0.0] || $0.1 }),
                   !zip(days, order).contains(where: { day, t in
                       legs[t] && zip(days, order).contains { legs[$0.1] && $0.0 == next(day) }
                   }) {
                    return zip(days, order).map { ($0.0, $0.1, legs[$0.1], false) }
                }
            } while nextPermutation(&order)
        }
        // Legs where they are safe, in day order; the other leg templates lose their leg lifts.
        var chosen: Set<TrainingWeekday> = []
        for (i, day) in days.enumerated() where safe[i] && chosen.count < min(allowed, legDays) {
            if !chosen.contains(where: { distance($0, day) == 1 }) { chosen.insert(day) }
        }
        var legsLeft = legs.indices.filter { legs[$0] }
        var plain = legs.indices.filter { !legs[$0] }
        return days.map { day -> (weekday: TrainingWeekday, template: Int, legs: Bool, upperOnly: Bool) in
            if chosen.contains(day) { return (day, legsLeft.removeFirst(), true, false) }
            // A leg template is kept back for every leg day still to come.
            if !plain.isEmpty { return (day, plain.removeFirst(), false, false) }
            return (day, legsLeft.removeFirst(), false, true)
        }
    }

    static func nextPermutation(_ a: inout [Int]) -> Bool {
        guard a.count > 1 else { return false }
        var i = a.count - 2
        while i >= 0 && a[i] >= a[i + 1] { i -= 1 }
        guard i >= 0 else { return false }
        var j = a.count - 1
        while a[j] <= a[i] { j -= 1 }
        a.swapAt(i, j)
        a[(i + 1)...].reverse()
        return true
    }
}

extension SolverRules {
    static func isLong(_ s: StudioSession) -> Bool { s.reasons.contains(.keyLongSession) }
}

/// Session content from the existing ladders.
enum SolverContent {
    /// NOOP: strides, four times twenty seconds fast with seventy seconds easy (common practice).
    static let strides = (count: 4, fastS: 20, easyS: 70)
    /// Critical-speed bands from science.md topic 7: easy at most `easyCeilingFractionOfCS` (its lower edge ten
    /// points under, NOOP), threshold 90 to 100 %, intervals 105 to 120 %. Proposed for StudioConstants.
    static let thresholdCS = 0.90...1.00
    static let intervalCS = 1.05...1.20
    static var easyCS: ClosedRange<Double> {
        (StudioConstants.easyCeilingFractionOfCS - 0.10)...StudioConstants.easyCeilingFractionOfCS
    }
    /// Recovery between intervals ends below the vigorous edge of the heart-rate reserve (60 %, ACSM, science.md
    /// topic 11) when both heart rates are known, else after two minutes.
    static let recoverReserve = 0.60
    static let recoverMaxS = 120


    static func reasons(_ base: [StudioReason], serves: [String], primaryId: String?) -> [StudioReason] {
        (primaryId.map { serves.contains($0) } ?? false ? [.servesPrimaryGoal] : []) + base
    }

    /// What a quality session needs to know about its week and season besides its own day.
    struct Setting {
        /// Phases of the same kind before this one: the next one brings another kind of session.
        var turn = 0
        /// The week's running minutes, which the volume limits of a run read.
        var weekMinutes = 0.0
        /// How long the goal's race takes, nil without one.
        var goalMinutes: Int?
        /// Legs the wearer asked to spare: no hills.
        var flat = false
        /// The long swim goes to open water while the plan builds.
        var openWater = false
    }

    /// A session of the ride or run library, nil when the day is too short for one or the phase asks for the plain
    /// ladder session.
    static func fromLibrary(id: String, kind: SolverItem.Kind, family: PlannedDay.Family, minutes m: Int,
                            weekday: TrainingWeekday, phase: StudioPhase.Kind, nth: Int, model: StudioPeriodization,
                            profile: AthleteProfile, serves: [String], primaryId: String?,
                            setting: Setting) -> StudioSession? {
        let taper: [StudioReason] = phase == .taper ? [.taper] : []
        if family == .cycling {
            var kinds: [StudioRideKind] = []
            if kind == .quality {
                kinds = StudioRides.kinds(phase: phase, nth: nth, turn: setting.turn, model: model,
                                          goalMinutes: setting.goalMinutes)
            } else if kind == .long, phase == .peak, (setting.goalMinutes ?? 0) > StudioRides.longGoalMinutes {
                kinds = [.lateEfforts]
            }
            for k in kinds {
                guard let ride = StudioRides.ride(k, minutes: m, turn: setting.turn) else { continue }
                let base: [StudioReason] = kind == .long ? [.keyLongSession]
                    : (k == .fastLegs ? [.easyVolume] : [.keyIntervals]) + taper
                return StudioRides.session(ride, id: id, minutes: m, weekday: weekday, profile: profile, serves: serves,
                                           reasons: reasons(base, serves: serves, primaryId: primaryId))
            }
            return nil
        }
        guard family == .running, kind == .quality else { return nil }
        let base = phase == .base || phase == .recovery
        // The first quality run of a base phase stays easy with strides.
        if base && nth == 0 { return nil }
        let kinds = base ? [StudioRunKind.progression]
            : StudioRuns.kinds(phase: phase, nth: nth, turn: setting.turn, model: model, flat: setting.flat)
        for k in kinds {
            guard let steps = StudioRuns.steps(k, id: id, minutes: m, weekMinutes: setting.weekMinutes,
                                               profile: profile) else { continue }
            return StudioSession(id: id, family: .running, effort: k.effort, title: k.title.english(.running),
                                 weekday: weekday, minutes: m, isKey: true, serves: serves,
                                 content: .endurance(StudioEndurance(steps: steps)),
                                 reasons: reasons([.keyIntervals] + taper, serves: serves, primaryId: primaryId))
        }
        return nil
    }

    static func endurance(id: String, kind: SolverItem.Kind, family: PlannedDay.Family, minutes m: Int,
                          weekday: TrainingWeekday, phase: StudioPhase.Kind, nth: Int, model: StudioPeriodization,
                          profile: AthleteProfile, serves: [String], primaryId: String?,
                          pool: Int = 25, setting: Setting = Setting()) -> StudioSession {
        if let made = fromLibrary(id: id, kind: kind, family: family, minutes: m, weekday: weekday, phase: phase,
                                  nth: nth, model: model, profile: profile, serves: serves, primaryId: primaryId,
                                  setting: setting) {
            return made
        }
        if family == .swimming, setting.openWater, kind == .long, [.build, .peak].contains(phase),
           let open = StudioSwim.openWater(id: id, minutes: m, weekday: weekday, isKey: true, serves: serves,
                                           primaryId: primaryId) {
            return open
        }
        if family == .swimming {
            return StudioSwim.session(id: id, kind: kind, minutes: m, weekday: weekday, phase: phase,
                                      profile: profile, pool: pool, serves: serves, primaryId: primaryId)
        }
        let walking = family == .walking || family == .hiking
        let cs = family == .running ? profile.criticalSpeed : nil
        let cp = family == .cycling ? profile.criticalPower : nil
        let recover = recovery(profile)
        var step: LadderStep
        var effort = StudioEffort.easy
        var isKey = false
        var title: String
        var base: [StudioReason]
        var withStrides = false
        switch kind {
        case .long:
            step = LadderStep(id: "long", intent: .easy, blocks: [LadderBlock(walking ? .walk : .easyRun, Double(m))])
            isKey = true; title = StudioSessionTitle.long.english(family); base = [.keyLongSession]
        case .easy:
            step = LadderStep(id: "easy", intent: .easy, blocks: [LadderBlock(walking ? .walk : .easyRun, Double(m))])
            title = StudioSessionTitle.easy.english(family); base = [.easyVolume]
            withStrides = !walking && family != .cycling && nth == 0 && [.build, .peak, .race].contains(phase) && m >= 25
            if phase == .taper || phase == .race { base.append(.taper) }
        case .quality, .strength, .mobility:
            if walking {
                let ladder = LadderCatalog.walking
                let range: ClosedRange<Int> = phase == .base ? 6...9 : (phase == .build ? 10...13 : 11...14)
                let fits = range.filter { $0 < ladder.count && ladder[$0].minutes <= m }
                step = fits.last.map { ladder[$0] }
                    ?? LadderStep(id: "brisk", intent: .moderate, blocks: [LadderBlock(.briskWalk, Double(m))])
                effort = .steady; isKey = true; title = StudioSessionTitle.brisk.english(family); base = [.keyIntervals]
            } else if phase == .base || phase == .recovery {
                step = LadderStep(id: "easy", intent: .easy, blocks: [LadderBlock(.easyRun, Double(m))])
                withStrides = m >= 25 && family != .cycling
                title = (family == .cycling ? StudioSessionTitle.easy : .easyWithStrides).english(family)
                base = [.easyVolume]
            } else {
                let threshold = model == .pyramidal && nth == 0 && (phase == .build || phase == .intensification)
                step = LadderProgress.step(threshold ? .threshold : .intervals, minutes: m)
                effort = threshold ? .threshold : .hard
                isKey = true; title = (threshold ? StudioSessionTitle.threshold : .intervals).english(family)
                base = [.keyIntervals]
                if phase == .taper { base.append(.taper) }
            }
        }
        var steps = convert(step, id: id, cs: cs, cp: cp, recover: recover)
        if withStrides, let last = steps.last, case .seconds(let s) = last.length, s > (strides.fastS + strides.easyS) * strides.count {
            let cut = (strides.fastS + strides.easyS) * strides.count
            steps[steps.count - 1].length = .seconds(s - cut)
            steps.append(StudioStep(id: "\(id)-strides", role: .strides, length: .seconds(0),
                                    children: [StudioStep(id: "\(id)-stride", role: .strides,
                                                          length: .seconds(strides.fastS), target: .effort(.sprint)),
                                               StudioStep(id: "\(id)-stride-easy", role: .recover,
                                                          length: .seconds(strides.easyS), target: .effort(.easy))],
                                    repeats: strides.count, cue: "strides"))
        }
        return StudioSession(id: id, family: family, effort: effort, title: title, weekday: weekday,
                             minutes: step.minutes, isKey: isKey, serves: serves,
                             content: .endurance(StudioEndurance(steps: steps)),
                             reasons: reasons(base, serves: serves, primaryId: primaryId))
    }

    static func recovery(_ profile: AthleteProfile) -> StudioStepLength {
        guard let max = profile.maxHeartRate?.value, let rest = profile.restingHeartRate?.value, max > rest else {
            return .seconds(recoverMaxS)
        }
        return .untilHeartRateBelow(bpm: Int((rest + recoverReserve * (max - rest)).rounded()), maxSeconds: recoverMaxS)
    }

    static func effort(_ k: LadderBlock.Kind) -> StudioEffort {
        switch k {
        case .walk, .easyRun: return .easy
        case .briskWalk, .incline: return .steady
        case .steadyRun: return .threshold
        case .hardRun: return .hard
        }
    }

    static func target(_ effort: StudioEffort, cs: StudioEstimate?, cp: StudioEstimate? = nil) -> StudioTarget {
        if cp != nil, cs == nil {
            // Cycling with a critical power: the same efforts as shares of CP (`StudioTargetResolver`).
            switch effort {
            case .recovery, .easy, .threshold, .hard:
                let band = StudioTargetResolver.criticalPowerShare[effort == .recovery ? .easy : effort]!
                return .criticalPowerShare(low: band.lowerBound, high: band.upperBound)
            default: return .effort(effort)
            }
        }
        guard cs != nil else { return .effort(effort) }
        switch effort {
        case .recovery, .easy: return .criticalSpeedShare(low: easyCS.lowerBound, high: easyCS.upperBound)
        case .threshold: return .criticalSpeedShare(low: thresholdCS.lowerBound, high: thresholdCS.upperBound)
        case .hard: return .criticalSpeedShare(low: intervalCS.lowerBound, high: intervalCS.upperBound)
        default: return .effort(effort)
        }
    }

    /// A ladder step as Studio steps: an easy first block is the warm-up, an easy last block the cool-down, a pair of
    /// blocks with the same repeats a repeated group of work and recovery.
    static func convert(_ step: LadderStep, id: String, cs: StudioEstimate?, cp: StudioEstimate? = nil,
                        recover: StudioStepLength) -> [StudioStep] {
        let blocks = step.blocks
        var out: [StudioStep] = []
        var i = 0
        while i < blocks.count {
            let b = blocks[i]
            let e = effort(b.kind)
            if b.repeats > 1, i + 1 < blocks.count, blocks[i + 1].repeats == b.repeats {
                let rest = blocks[i + 1]
                let restLength: StudioStepLength = e.isHard ? recover : .seconds(Int(rest.minutes * 60))
                out.append(StudioStep(id: "\(id)-g\(i)", role: .work, length: .seconds(0),
                                      children: [StudioStep(id: "\(id)-w\(i)", role: .work,
                                                            length: .seconds(Int(b.minutes * 60)),
                                                            target: target(e, cs: cs, cp: cp),
                                                            cue: b.kind == .incline ? "incline" : nil),
                                                 StudioStep(id: "\(id)-r\(i)", role: .recover, length: restLength,
                                                            target: target(effort(rest.kind), cs: cs, cp: cp))],
                                      repeats: b.repeats))
                i += 2
                continue
            }
            let role: StudioStep.Role
            if blocks.count > 1 && i == 0 && e.isEasy { role = .warmup }
            else if blocks.count > 1 && i == blocks.count - 1 && e.isEasy { role = .cooldown }
            else { role = e > .easy ? .work : .steady }
            out.append(StudioStep(id: "\(id)-b\(i)", role: role, length: .seconds(Int(b.minutes * 60)),
                                  target: target(e, cs: cs, cp: cp), cue: b.kind == .incline ? "incline" : nil))
            i += 1
        }
        return out
    }

    /// The Otago balance moves at their first level, supported (Campbell 1997): knee bends, sit to stand, heel and toe
    /// raises, then the standing and walking balance moves. Every block says to stand next to a counter or a chair.
    static let balanceKeys = ["knee-bend", "sit-to-stand", "heel-raise", "toe-raise", "tandem-stand", "one-leg-stand",
                              "sideways-walk", "backward-walk", "heel-walk", "toe-walk", "tandem-walk", "walk-and-turn"]

    /// The two mobility drills a balance block keeps when the stack also holds a mobility goal, so that goal never
    /// loses its stretches to the balance work (45 seconds a side each).
    static let balanceMobilityKeys = ["hip-90-90", "thoracic-rotation"]

    static func balance(id: String, weekday: TrainingWeekday, minutes: Int, serves: [String],
                        primaryId: String?, withMobility: Bool = false, level: Int = 1) -> StudioSession {
        // NOOP: sixty seconds a move, per side for the one-legged one; time left over gives the strength moves and
        // the standing balance a second round, in that order. The level (`StudioBalanceLevel`) changes the cue of the
        // balance moves and, from level 3, holds the standing ones 90 seconds.
        let level = StudioBalanceLevel.clamped(level)
        let perSide: Set<String> = ["one-leg-stand"]
        let stretches = withMobility
            ? balanceMobilityKeys.map { StudioDrill(key: $0, seconds: 45, perSide: true, rounds: 1) } : []
        let budget = min(max(StudioConstants.balanceMinutes.lowerBound, minutes),
                         StudioConstants.balanceMinutes.upperBound) * 60
            - Int(StudioDuration.drillSeconds(stretches))
        var drills: [StudioDrill] = []
        var used = 0
        for key in balanceKeys {
            let seconds = StudioBalanceLevel.seconds(key, level: level)
            let cost = perSide.contains(key) ? 2 * seconds : seconds
            if used + cost > budget { break }
            drills.append(StudioDrill(key: key, seconds: seconds, perSide: perSide.contains(key), rounds: 1,
                                      cue: StudioBalanceLevel.cue(key, level: level)))
            used += cost
        }
        for key in ["knee-bend", "sit-to-stand", "heel-raise", "toe-raise", "one-leg-stand", "tandem-stand"] {
            guard let i = drills.firstIndex(where: { $0.key == key }) else { continue }
            let cost = drills[i].perSide ? 2 * drills[i].seconds : drills[i].seconds
            if used + cost > budget { continue }
            drills[i].rounds += 1
            used += cost
        }
        used += Int(StudioDuration.drillSeconds(stretches))
        return StudioSession(id: id, family: .mobility, effort: .recovery,
                             title: StudioSessionTitle.balance.english(.mobility), weekday: weekday,
                             minutes: max(1, used / 60), serves: serves, content: .mobility(drills + stretches),
                             reasons: reasons([.balance], serves: serves, primaryId: primaryId))
    }

    /// The general mobility six (NOOP).
    static let mobilityKeys = ["hip-90-90", "thoracic-rotation", "worlds-greatest-stretch", "ankle-rocks",
                               "couch-stretch", "cat-cow"]

    static func mobility(id: String, weekday: TrainingWeekday, minutes: Int, serves: [String],
                         primaryId: String?, balance: Bool = false, balanceLevel: Int = 1,
                         withMobility: Bool = false, sportDrills: [String]? = nil) -> StudioSession {
        if balance {
            return Self.balance(id: id, weekday: weekday, minutes: minutes, serves: serves, primaryId: primaryId,
                                withMobility: withMobility, level: balanceLevel)
        }
        // NOOP: fixed drill keys, forty-five seconds per side, rounds to fill the time; a sport's own drills replace
        // the general six (slice 5).
        let keys = sportDrills ?? mobilityKeys
        let perRound = keys.count * 90
        let rounds = max(1, (minutes * 60) / perRound)
        let drills = keys.map { StudioDrill(key: $0, seconds: 45, perSide: true, rounds: rounds) }
        return StudioSession(id: id, family: .mobility, effort: .recovery, title: StudioSessionTitle.mobility.english(.mobility), weekday: weekday,
                             minutes: min(minutes, max(10, rounds * perRound / 60)), serves: serves,
                             content: .mobility(drills),
                             reasons: reasons(sportDrills == nil ? [] : [.sportSupport], serves: serves,
                                              primaryId: primaryId))
    }

    // MARK: Fitting to the measured length

    /// The session cut until `StudioDuration` (what the validator and the audit measure) reads at most `limit` minutes,
    /// with its declared minutes set to that reading: endurance main steps scaled (`PlanRepair.scale`, a plain steady
    /// block when warm-up and cool-down alone overrun), strength working sets then the last exercises dropped,
    /// mobility drills dropped from the end.
    /// `keepLonger` marks strength exercises that lose a set only after the others with as many sets (a pull, so a
    /// trimmed session never presses more than it pulls, S37).
    static func fitted(_ s: StudioSession, to limit: Int, profile: AthleteProfile,
                       keepLonger: (StudioExercise) -> Bool = { _ in false }) -> StudioSession {
        let cap = Double(limit)
        var out = s
        switch s.content {
        case .endurance(var e):
            for _ in 0..<4 {
                let now = StudioDuration.minutes(out, profile: profile)
                guard now > cap else { break }
                var fixedPart = out
                fixedPart.content = .endurance(StudioEndurance(steps: e.steps.map { PlanRepair.scale($0, 0, mainOnly: true) }))
                let rest = StudioDuration.minutes(fixedPart, profile: profile)
                let main = now - rest
                guard main > 0, rest < cap else { break }
                let f = (cap - rest) / main * 0.995
                e = StudioEndurance(steps: e.steps.map { PlanRepair.scale($0, f, mainOnly: true) })
                out.content = .endurance(e)
            }
            if StudioDuration.minutes(out, profile: profile) > cap {
                var main = e.flattened.first(where: PlanRepair.isMain)?.target ?? .effort(s.effort)
                if main.effort > .steady {
                    // No room for a warm-up and a cool-down leaves no room for hard work either: a key session this
                    // short becomes an easy one instead of one cold block at threshold (found on the owner's data,
                    // 2026-12-11: a 13-minute "threshold ride").
                    main = target(.easy, cs: s.family == .running ? profile.criticalSpeed : nil,
                                  cp: s.family == .cycling ? profile.criticalPower : nil)
                    out.effort = .easy
                    out.isKey = false
                    out.title = StudioSessionTitle.easy.english(s.family)
                    var reasons: [StudioReason] = []
                    for r in out.reasons.map({ $0 == .keyIntervals ? .easyVolume : $0 }) where !reasons.contains(r) {
                        reasons.append(r)
                    }
                    out.reasons = reasons
                }
                out.content = .endurance(StudioEndurance(steps: [
                    StudioStep(id: "\(s.id)-steady", role: .steady, length: .seconds(limit * 60), target: main),
                ]))
            }
        case .strength(var st):
            out.minutes = 0
            while StudioDuration.minutes(out, profile: profile) > cap {
                let working = { (ex: StudioExercise) in ex.sets.filter { $0.kind != .warmup }.count }
                let ranks = st.exercises.map { (working($0), keepLonger($0) ? 0 : 1) }
                if let i = st.exercises.indices.reversed().max(by: { ranks[$0] < ranks[$1] }),
                   working(st.exercises[i]) > 1,
                   let last = st.exercises[i].sets.lastIndex(where: { $0.kind != .warmup }) {
                    st.exercises[i].sets.remove(at: last)
                } else if st.exercises.count > 1 {
                    st.exercises.removeLast()
                } else {
                    break
                }
                out.content = .strength(st)
            }
            let estimate = StudioDuration.minutes(out, profile: profile)
            out.minutes = min(limit, max(10, Int(estimate.rounded(.up))))
            return out
        case .mobility(var drills):
            while drills.count > 1, StudioDuration.drillSeconds(drills) / 60 > cap { drills.removeLast() }
            out.content = .mobility(drills)
            out.minutes = min(limit, max(1, Int((StudioDuration.drillSeconds(drills) / 60).rounded(.up))))
            return out
        default:
            return out
        }
        return declaredAsMeasured(out, profile: profile)
    }

    /// An endurance session's declared minutes set to what its steps measure, so every reader sees one length.
    static func declaredAsMeasured(_ s: StudioSession, profile: AthleteProfile) -> StudioSession {
        guard case .endurance = s.content else { return s }
        var out = s
        let m = StudioDuration.minutes(s, profile: profile)
        if m > 0 { out.minutes = max(1, Int(m.rounded(.down))) }
        return out
    }

    /// The race itself. Its effort word follows the distance for runs (NOOP: up to 10 km hard, up to the half marathon
    /// at threshold, longer races tempo) and the same split in minutes for other sports (up to 70 minutes hard, up to
    /// 150 threshold); minutes from the target time when there is one.
    /// NOOP: the pace used only to block calendar time for a race with neither a target time nor a critical speed,
    /// a conservative 7 minutes per kilometre. It is never shown as a prediction.
    static let calendarMinutesPerKm = 7.0

    /// Minutes the race itself takes on the calendar: the target time, else the distance at the marathon share of
    /// critical speed (Smyth 2020, the slowest sustained share, so the block is long enough), else the NOOP pace.
    static func raceMinutes(goal: StudioGoal, profile: AthleteProfile) -> Int {
        if let t = goal.targetTimeS { return t / 60 }
        if let several = goal.multisport {
            return MultisportContent.legMinutes(several.format, profile: profile).reduce(0, +)
                + several.format.transitionMinutes
        }
        guard let d = goal.distanceM, d > 0 else { return 0 }
        let family = goal.family ?? .running
        if family != .running {
            // The Studio's round planning pace of the sport: a ride is not timed at a runner's pace.
            return Int((d / 1000 * (StudioDuration.defaultPaceSPerKm[family] ?? calendarMinutesPerKm * 60) / 60)
                .rounded(.up))
        }
        if let cs = profile.criticalSpeed?.value, cs > 0 {
            return Int((d / (cs * PlanSolver.marathonShareOfCS.mean) / 60).rounded(.up))
        }
        return Int((d / 1000 * calendarMinutesPerKm).rounded(.up))
    }

    /// The race as the plan holds it: one session, or one for each leg of a race of several sports.
    static func raceDay(id: String, goal: StudioGoal, weekday: TrainingWeekday, profile: AthleteProfile,
                        isPrimary: Bool) -> [StudioSession] {
        if let several = goal.multisport {
            return MultisportContent.race(several.format, id: id, goal: goal, weekday: weekday, profile: profile,
                                          isPrimary: isPrimary)
        }
        return [race(id: id, goal: goal, weekday: weekday, profile: profile, isPrimary: isPrimary)]
    }

    static func race(id: String, goal: StudioGoal, weekday: TrainingWeekday, profile: AthleteProfile,
                     isPrimary: Bool) -> StudioSession {
        let d = goal.distanceM ?? 0
        let time = raceMinutes(goal: goal, profile: profile)
        let effort: StudioEffort = goal.family ?? .running == .running
            ? (d <= 10_000 ? .hard : (d <= 21_100 ? .threshold : .tempo))
            : (time <= 70 ? .hard : (time <= 150 ? .threshold : .tempo))
        let work = StudioStep(id: "\(id)-race", role: .work, length: d > 0 ? .meters(d) : .open,
                              target: .effort(effort), cue: "race")
        let steps = [StudioStep(id: "\(id)-warm", role: .warmup, length: .seconds(600), target: .effort(.easy)), work,
                     StudioStep(id: "\(id)-cool", role: .cooldown, length: .open, target: .effort(.recovery))]
        let minutes = 10 + time
        return StudioSession(id: id, family: goal.family ?? .running, effort: effort, title: StudioSessionTitle.race.english(goal.family ?? .running), weekday: weekday,
                             minutes: minutes, isKey: true, serves: [goal.id],
                             content: .endurance(StudioEndurance(steps: steps)),
                             reasons: [.raceDay] + (isPrimary ? [.servesPrimaryGoal] : []))
    }

    /// A session turned into an easy one of `minutes`, for the days around a race on the way.
    static func easier(_ s: StudioSession, minutes: Int, profile: AthleteProfile) -> StudioSession {
        guard case .endurance = s.content else { return s }
        var out = s
        out.effort = .easy
        out.isKey = false
        out.title = StudioSessionTitle.easy.english(s.family)
        out.minutes = max(10, minutes)
        out.content = .endurance(StudioEndurance(steps: [
            StudioStep(id: "\(s.id)-steady", role: .steady, length: .seconds(max(10, minutes) * 60),
                       target: target(.easy, cs: s.family == .running ? profile.criticalSpeed : nil,
                                      cp: s.family == .cycling ? profile.criticalPower : nil)),
        ]))
        out.reasons = s.reasons.filter { ![.keyLongSession, .keyIntervals, .easyVolume, .fieldTest].contains($0) }
            + [.easyVolume]
        return out
    }

    /// A field test in place of a quality session: twelve minutes hard for runners (Cooper), a brisk mile for walkers
    /// (Rockport), both after an easy warm-up (science.md topic 14).
    static func fieldTest(from s: StudioSession) -> StudioSession {
        let running = s.family == .running
        let warm = running ? 15 : 5
        let steps = [StudioStep(id: "\(s.id)-t-warm", role: .warmup, length: .seconds(warm * 60), target: .effort(.easy)),
                     StudioStep(id: "\(s.id)-t-work", role: .work,
                                length: running ? .seconds(12 * 60) : .meters(1_609.344),
                                target: .effort(.hard), cue: running ? "fieldTest.cooper12" : "fieldTest.rockport"),
                     StudioStep(id: "\(s.id)-t-cool", role: .cooldown, length: .seconds(10 * 60),
                                target: .effort(.easy))]
        var t = s
        t.title = StudioSessionTitle.fieldTest.english(s.family)
        t.effort = .hard
        t.minutes = warm + (running ? 12 : 15) + 10
        t.content = .endurance(StudioEndurance(steps: steps))
        t.reasons = s.reasons.filter { $0 != .keyIntervals } + [.fieldTest]
        return t
    }

    // MARK: Easy share

    /// Seconds of a session's steps by whether they are easy (`.seconds` steps; a recovery until a heart rate counts
    /// its cap; distance and open steps are not counted).
    static func split(_ steps: [StudioStep]) -> (easy: Int, other: Int) {
        var easy = 0, other = 0
        for s in steps.flatMap(\.flattened) {
            let seconds: Int
            switch s.length {
            case .seconds(let x): seconds = x
            case .untilHeartRateBelow(_, let cap): seconds = cap
            default: seconds = 0
            }
            if (s.target?.effort ?? .easy).isEasy { easy += seconds } else { other += seconds }
        }
        return (easy, other)
    }

    static func easyShare(_ week: [StudioSession]) -> (share: Double, minutes: Int) {
        var easy = 0, other = 0
        for s in week { if case .endurance(let e) = s.content { let x = split(e.steps); easy += x.easy; other += x.other } }
        let total = easy + other
        return (total > 0 ? Double(easy) / Double(total) : 1, total / 60)
    }

    /// Shortens the work of quality sessions (one repeat or block at a time, never below three repeats) while
    /// the week's easy share sits under `easyShareFloor(weeklyEnduranceMinutes:)`.
    static func keepEasyShare(_ week: [StudioSession]) -> [StudioSession] {
        var out = week
        for _ in 0..<40 {
            let (share, minutes) = easyShare(out)
            guard share < StudioConstants.easyShareFloor(weeklyEnduranceMinutes: minutes) else { break }
            var changed = false
            for i in out.indices where out[i].isKey && out[i].effort > .easy
                && (out[i].effort.isHard || [.running, .cycling].contains(out[i].family)) {
                guard case .endurance(var e) = out[i].content else { continue }
                if let g = e.steps.firstIndex(where: { $0.isGroup && $0.repeats > 3 }) {
                    e.steps[g].repeats -= 1
                    out[i].minutes = max(10, out[i].minutes - 5)
                    changed = true
                } else if let w = e.steps.firstIndex(where: { !$0.isGroup && $0.role == .work }),
                          case .seconds(let s) = e.steps[w].length, s > 600 {
                    e.steps[w].length = .seconds(s - 300)
                    out[i].minutes = max(10, out[i].minutes - 5)
                    changed = true
                }
                out[i].content = .endurance(e)
                if changed { break }
            }
            if !changed { break }
        }
        return out
    }
}
