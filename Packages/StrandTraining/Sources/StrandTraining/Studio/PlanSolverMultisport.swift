import Foundation

// MARK: - Training Studio: the week of a triathlon or duathlon
//
// The solver's search weighs one session against the next, which suits one sport. A race of several sports asks a
// different question first: how the hours divide between them. So `MultisportWeek` chooses its sessions as a whole, from
// the hours the week has and the shares of the format, places them by the solver's own rules, and the search adds the
// other goals' sessions around them. Each session carries the length it grows to, so the sports drift toward their
// shares whatever the wearer comes from.
//
// Analysis migration required: no. Planning, not derived values.

/// What a session is for in such a week.
enum MultisportPart: Int, Hashable, Sendable {
    case longRide = 1, brickRun, longRun, longSwim, swim, quality, easy
}

enum MultisportWeek {
    typealias Family = PlannedDay.Family

    /// The race of several sports the week is built for: the season's main event, or without an endurance event on a
    /// date the first such goal. A triathlon on the way to a marathon is raced, not trained for.
    static func leading(_ request: StudioRequest) -> StudioGoal? {
        if let anchor = request.goals.anchorEvent(today: request.anchorDay), anchor.isEndurance {
            return anchor.multisport == nil ? nil : anchor
        }
        return request.goals.goals.first { $0.multisport != nil && ($0.dueDay ?? "9") >= request.anchorDay }
    }

    // MARK: Numbers

    /// The shortest session of a sport worth getting ready for. NOOP assumption.
    static func least(_ f: Family) -> Int { f == .cycling ? 30 : 20 }
    /// A usual session of a sport, which decides who gets the next one. NOOP assumption.
    private static func usual(_ f: Family) -> Double { f == .cycling ? 80 : 45 }
    /// Weekly minutes someone starts with in a sport the app has seen nothing of. NOOP assumption.
    private static func starter(_ f: Family) -> Int { f == .swimming ? 45 : 60 }
    /// The first run off the bike, minutes. NOOP assumption.
    static let firstBrick = 10

    /// Minutes the week has for the race's sports, by sport: at the start and at the end of the build.
    struct Targets: Equatable {
        var start: [Family: Int] = [:]
        var peak: [Family: Int] = [:]
        var total: Int { peak.values.reduce(0, +) }
    }

    /// `reserved` minutes belong to the other goals.
    static func targets(_ several: StudioMultisport, request: StudioRequest, strategy: StudioStrategy.Kind,
                        reserved: Int = 0) -> Targets {
        let families = several.format.families
        let own = families.compactMap { request.profile.weeklyMinutes($0) }.reduce(0, +)
        var days = request.availability.days.filter { $0.minutes > 0 }.map { d in
            max(0, d.minutes - request.availability.fixed.filter { $0.weekday == d.weekday }.reduce(0) { $0 + $1.minutes })
        }.sorted(by: >)
        if days.count == 7 { days.removeLast() }   // a day of rest
        let offered = max(0, days.reduce(0, +) - reserved)
        var most = max(several.format.peakWeekMinutes, own)
        if strategy == .minimal { most = most * 3 / 5 }
        let total = Double(min(most, offered))
        let step = strategy == .primaryFirst ? StudioConstants.weeklyCeiling
            : (strategy == .balanced ? StudioConstants.weeklyGrowth : 1)
        var out = Targets()
        for (f, share) in several.shares {
            let peak = Int((total * share).rounded())
            let known = request.profile.weeklyMinutes(f) ?? 0
            out.peak[f] = peak
            out.start[f] = min(peak, known > 0 ? max(least(f), Int(Double(known) * step)) : starter(f))
        }
        return out
    }

    /// What the goal asks of a week, for the solver's scales and the outlooks.
    static func demand(_ goal: StudioGoal, request: StudioRequest, primary: Bool)
        -> (full: SolverNeed, ample: SolverNeed, floor: SolverNeed) {
        guard let several = goal.multisport else { return (SolverNeed(), SolverNeed(), SolverNeed()) }
        let legs = several.format.families.count
        func need(_ strategy: StudioStrategy.Kind, sessions: Int, quality: Int) -> SolverNeed {
            var n = SolverNeed()
            n.enduranceMinutes = targets(several, request: request, strategy: strategy).start.values.reduce(0, +)
            n.enduranceSessions = sessions; n.long = true; n.quality = quality
            return n
        }
        let full = need(.balanced, sessions: legs + 2, quality: 1)
        var floor = SolverNeed()
        floor.enduranceSessions = legs
        floor.enduranceMinutes = full.enduranceMinutes / 3
        floor.long = primary
        return (full, need(.primaryFirst, sessions: legs + 3, quality: 1), floor)
    }

    // MARK: Which sessions

    /// The most sessions of the race's sports a week holds, the run off the bike not counted. NOOP assumption.
    private static func mostSessions(_ format: StudioMultisport.Format, experience: TrainingExperience,
                                     strategy: StudioStrategy.Kind) -> Int {
        if strategy == .minimal { return format.families.count + 1 }
        let most: Int
        switch format {
        case .triSprint: most = 6
        case .triOlympic: most = 8
        case .triHalf: most = 9
        case .triFull: most = 10
        case .duSprint: most = 5
        case .duStandard: most = 6
        }
        return experience == .beginner ? max(format.families.count, most - 1) : most
    }

    /// How many sessions each sport gets out of `n`: one each first (the ride, then the swim, then the run, since the
    /// ride brings a run with it), then the next one where the most minutes wait for each session. The weak side is
    /// asked earlier, because it learns from coming back often.
    static func split(_ n: Int, _ several: StudioMultisport, targets: Targets) -> [Family: Int] {
        let order: [Family] = several.format.isTriathlon ? [.cycling, .swimming, .running] : [.cycling, .running]
        var count = Dictionary(uniqueKeysWithValues: order.prefix(n).map { ($0, 1) })
        while count.values.reduce(0, +) < n {
            func waiting(_ f: Family) -> Double {
                Double(targets.peak[f] ?? 0) / usual(f) / Double(count[f] ?? 1) * (several.weakLeg == f ? 1.6 : 1)
            }
            let open = order.filter { f in
                let next = (count[f] ?? 0) + 1
                return next <= 4 && (targets.peak[f] ?? 0) / next >= least(f) + 5
                    && (targets.start[f] ?? 0) / next >= least(f)
            }
            guard let f = open.max(by: { waiting($0) < waiting($1) }) else { break }
            count[f, default: 0] += 1
        }
        return count
    }

    /// The sessions for `n` places, with at most `hard` hard ones.
    static func items(_ n: Int, _ several: StudioMultisport, targets: Targets, ctx: SolverContext, hard: Int)
        -> [SolverItem] {
        let format = several.format
        let counts = split(n, several, targets: targets)
        var out: [SolverItem] = []
        var spare: [(family: Family, item: Int)] = []   // sessions that may become the hard ones
        var keys = 0
        for f in [Family.cycling, .running, .swimming] {
            guard let c = counts[f] else { continue }
            let brick = f == .running && counts[.cycling] != nil
            let peak = max(least(f), (targets.peak[f] ?? 0) - (brick ? format.brickMinutes : 0))
            let start = max(least(f), (targets.start[f] ?? 0) - (brick ? firstBrick : 0))
            let share = [1: 1.0, 2: 0.6, 3: 0.5][c] ?? 0.42
            let long = min(format.longestMinutes(f), max(least(f), Int(Double(peak) * share)))
            let other = c > 1 ? max(least(f), (peak - long) / (c - 1)) : 0
            let ratio = min(1, Double(start) / Double(peak))
            for i in 0..<c {
                let grows = i == 0 ? long : min(other, max(long, least(f)))
                let size = min(grows, ctx.sessionCap(f), max(least(f), Int(Double(grows) * ratio)))
                let kind: SolverItem.Kind, part: MultisportPart
                switch (f, i) {
                case (.cycling, 0): (kind, part) = (.long, .longRide)
                case (.running, 0) where grows >= 45: (kind, part) = (.long, .longRun)
                case (.swimming, 0): (kind, part) = (.easy, .longSwim)
                case (.swimming, _): (kind, part) = (.easy, .swim)
                default: (kind, part) = (.easy, .easy)
                }
                if kind == .long { keys += 1 }
                if i > 0 || (f == .running && kind == .easy), grows >= 30 { spare.append((f, out.count)) }
                let room = grows + (part == .longRide ? format.brickMinutes : 0)
                out.append(SolverItem(kind: kind, family: f, size: size, minimum: min(size, least(f)),
                                      growsTo: max(room, size), part: part))
            }
        }
        // Hard sessions: the weak side first, then the ride, the run and the swim, one for each sport at most. The
        // long ride and the long run are key days already, and a week holds three with two days between them.
        let order = [several.weakLeg, .cycling, .running, .swimming].compactMap { $0 }
        var left = min(hard, 3 - keys), done: Set<Family> = []
        for f in order where left > 0 && !done.contains(f) {
            guard let s = spare.first(where: { $0.family == f }) else { continue }
            let old = out[s.item]
            out[s.item] = SolverItem(kind: .quality, family: f, size: max(old.size, min(30, old.growsTo ?? 30)),
                                     minimum: min(old.size, 30), growsTo: old.growsTo, part: .quality)
            done.insert(f); left -= 1
        }
        return out
    }

    // MARK: The week

    /// The race's sessions placed on the days, nil when the plan is not built around such a race or not even one ride
    /// fits. What cannot be placed is given up from the end: first a hard session turns easy, then the last one goes.
    static func seed(_ search: SolverSearch) -> (items: [SolverItem], layout: SolverLayout)? {
        let ctx = search.ctx, request = ctx.request
        guard let several = leading(request)?.multisport else { return nil }
        var days = ctx.days.filter { ctx.free($0) > 0 }
        if days.count == 7, let least = days.min(by: { ctx.free($0) < ctx.free($1) }) {
            days.removeAll { $0.weekday == least.weekday }
        }
        let places = days.reduce(0) { sum, d in
            sum + max(0, (d.allowsDouble ? 2 : 1) - (ctx.fixedCount[d.weekday] ?? 0))
        }
        guard places > 0 else { return nil }
        // Strength keeps its place: what the other goals ask for, once each sport has its session.
        let families = several.format.families.count
        let wanted = search.demands.map { $0.need(search.strategy).strengthSessions }.max() ?? 0
        let strength = min(wanted, max(0, places - families))
        let minutes = request.setup.strength?.length?.minutes ?? 45
        let targets = targets(several, request: request, strategy: search.strategy, reserved: strength * minutes)
        let beginner = request.setup.experience == .beginner
        let hardest = days.count >= 5 && !beginner && search.strategy != .minimal ? 2 : (days.count >= 3 ? 1 : 0)
        let most = min(places - strength, mostSessions(several.format, experience: request.setup.experience,
                                                       strategy: search.strategy))
        for n in stride(from: max(1, most), through: 1, by: -1) {
            for hard in stride(from: hardest, through: 0, by: -1) {
                let items = items(n, several, targets: targets, ctx: ctx, hard: hard)
                if let layout = search.place(items) { return (items, layout) }
            }
        }
        return nil
    }

    /// The layout with a run off the bike behind the long ride: the ride gives it room when the day is full.
    static func withBrick(_ layout: SolverLayout, ctx: SolverContext) -> SolverLayout {
        guard let several = leading(ctx.request)?.multisport,
              let i = layout.placed.firstIndex(where: { $0.item.part == .longRide }),
              let day = ctx.days.first(where: { $0.weekday == layout.placed[i].weekday }) else { return layout }
        let ride = layout.placed[i]
        let others = layout.placed.filter { $0.weekday == ride.weekday }.reduce(0) { $0 + $1.minutes } - ride.minutes
        let room = ctx.free(day) - others
        guard room >= least(.cycling) + firstBrick else { return layout }
        var out = layout
        out.placed[i] = SolverPlaced(item: ride.item, weekday: ride.weekday, minutes: min(ride.minutes, room - firstBrick))
        // A week too short for a run of its own lets this one grow to a real run.
        let alone = !layout.placed.contains { $0.item.family == .running }
        let grows = alone ? max(several.format.brickMinutes, 30) : several.format.brickMinutes
        let item = SolverItem(kind: .easy, family: .running, size: firstBrick, minimum: firstBrick, growsTo: grows,
                              part: .brickRun)
        out.placed.append(SolverPlaced(item: item, weekday: ride.weekday, minutes: firstBrick))
        return out
    }

    /// The most a session grows from week to week in such a plan. NOOP assumption: a little under the general tenth, so
    /// that rounding to whole minutes and pool lengths stays inside it.
    static let weeklyStep = 0.08

    /// The growth of a phase. One rate serves all its sessions, so a session that would pass its target at that rate
    /// waits at its length (`held`). The rate is the one that brings the sessions furthest in proportion, those of the
    /// weak side counted twice: the sport that lags catches up while the one near its target stands.
    static func growth(_ minutes: [Int: Int], caps: [Int: Int], placed: [SolverPlaced], weak: Family?,
                       held: inout Set<Int>, weeks: Int, most: Double) -> Double {
        guard weeks > 0, most > 0 else { return most }
        let top = min(most, weeklyStep)
        // The highest rate each session has room for.
        let rates = minutes.keys.filter { !held.contains($0) }.sorted().map { k -> (k: Int, rate: Double) in
            let room = Double(caps[k] ?? 0) / Double(max(1, minutes[k]!))
            return (k, min(top, pow(max(1, room), 1 / Double(weeks)) - 1))
        }
        var best = (rate: 0.0, gain: 0.0)
        for rate in Set(rates.map(\.rate)).sorted() where rate > 0.001 {
            let gain = rates.filter { $0.rate >= rate }.reduce(0.0) {
                $0 + log(1 + rate) * (placed[$1.k].item.family == weak ? 2 : 1)
            }
            if gain > best.gain + 1e-12 { best = (rate, gain) }
        }
        held.formUnion(rates.filter { $0.rate < best.rate || best.rate == 0 }.map(\.k))
        return best.rate
    }

    /// The most minutes each placed session may grow to: its own target, and together never more than the day holds.
    static func caps(_ placed: [SolverPlaced], ctx: SolverContext) -> [Int: Int] {
        var caps: [Int: Int] = [:]
        for day in ctx.days {
            let here = placed.indices.filter { placed[$0].weekday == day.weekday }
            for k in here { caps[k] = placed[k].minutes }
            var left = ctx.free(day) - here.reduce(0) { $0 + placed[$1].minutes }
            // The long ride's target holds the run behind it, which has a place of its own by now.
            let brick = here.first { placed[$0].item.part == .brickRun }.flatMap { placed[$0].item.growsTo } ?? 0
            func target(_ k: Int) -> Int {
                let p = placed[k]
                guard p.item.isEnduranceKind, let grows = p.item.growsTo else { return p.minutes }
                return max(p.minutes, grows - (p.item.part == .longRide ? brick : 0))
            }
            while left > 0 {
                let open = here.filter { target($0) > caps[$0]! }
                guard !open.isEmpty else { break }
                let each = max(1, left / open.count)
                for k in open where left > 0 {
                    let more = min(each, target(k) - caps[k]!, left)
                    caps[k]! += more; left -= more
                }
            }
        }
        return caps
    }
}

// MARK: - The sessions themselves

enum MultisportContent {
    /// The session for a part of the week; nil where the plain session of that sport is the right one.
    static func session(_ part: MultisportPart, family: PlannedDay.Family, id: String, minutes m: Int, weekday: TrainingWeekday,
                        phase: StudioPhase.Kind, format: StudioMultisport.Format, openWater: Bool, after: String?,
                        profile: AthleteProfile, pool: Int, serves: [String], primaryId: String?) -> StudioSession? {
        let building = phase == .build || phase == .peak
        switch part {
        case .longRide:
            guard building, m >= 60 else { return nil }
            return longRide(id: id, minutes: m, weekday: weekday, peak: phase == .peak, format: format, profile: profile,
                            serves: serves, primaryId: primaryId)
        case .brickRun:
            guard let after else { return nil }
            return brickRun(id: id, minutes: m, weekday: weekday, peak: phase == .peak, format: format, after: after,
                            profile: profile, serves: serves, primaryId: primaryId)
        case .longSwim, .swim:
            if part == .longSwim, openWater, building,
               let open = StudioSwim.openWater(id: id, minutes: m, weekday: weekday, isKey: false, serves: serves,
                                               primaryId: primaryId) {
                return phase == .peak ? withExit(open) : open
            }
            var swim = StudioSwim.session(id: id, kind: part == .longSwim ? .long : .easy, minutes: m, weekday: weekday,
                                          phase: phase, profile: profile, pool: pool, serves: serves,
                                          primaryId: primaryId, sighting: building, fills: true)
            // A steady swim costs the legs nothing: it is long, but no day the week has to be built around.
            swim.isKey = false
            return part == .longSwim && phase == .peak ? withExit(swim) : swim
        case .quality where family == .swimming:
            return StudioSwim.session(id: id, kind: .quality, minutes: m, weekday: weekday, phase: phase, profile: profile,
                                      pool: pool, serves: serves, primaryId: primaryId, sighting: building, fills: true)
        case .longRun, .quality, .easy:
            return nil
        }
    }

    /// The last lengths end the way the race swim ends, so leaving the water is no surprise.
    private static func withExit(_ s: StudioSession) -> StudioSession {
        guard case .endurance(var e) = s.content, let last = e.steps.indices.last else { return s }
        e.steps[last].cue = StudioCue.swimExit
        var out = s
        out.content = .endurance(e)
        return out
    }

    /// The effort word of a leg, by how long the race takes. NOOP assumption.
    static func effort(_ format: StudioMultisport.Format) -> StudioEffort {
        switch format {
        case .triSprint, .duSprint: return .threshold
        case .triOlympic, .duStandard: return .tempo
        case .triHalf, .triFull: return .steady
        }
    }

    /// The aim of the race ride: watts around the share when the wearer's threshold power is known.
    static func rideTarget(_ format: StudioMultisport.Format, profile: AthleteProfile) -> StudioTarget {
        guard profile.criticalPower != nil else { return .effort(effort(format)) }
        let share = MultisportRace.rideShare(format)
        return .criticalPowerShare(low: share - 0.02, high: share + 0.02)
    }

    /// The long ride of the build: blocks at the effort of the race inside easy riding, a seventh of the ride in the
    /// build and a fifth in the last weeks. NOOP assumption.
    private static func longRide(id: String, minutes m: Int, weekday: TrainingWeekday, peak: Bool,
                                 format: StudioMultisport.Format, profile: AthleteProfile, serves: [String],
                                 primaryId: String?) -> StudioSession {
        let easy = SolverContent.target(.easy, cs: nil, cp: profile.criticalPower)
        let blocks = peak ? 3 : 2
        let block = max(4, m / (peak ? 5 : 7) / blocks), rest = max(3, block / 3)
        let warm = 15, cool = 10
        let left = max(5, m - warm - cool - blocks * (block + rest))
        let steps = [
            StudioStep(id: "\(id)-warm", role: .warmup, length: .seconds(warm * 60), target: easy),
            StudioStep(id: "\(id)-easy", role: .steady, length: .seconds(left * 60), target: easy),
            StudioStep(id: "\(id)-race", role: .work, length: .seconds(0), children: [
                StudioStep(id: "\(id)-r", role: .work, length: .seconds(block * 60),
                           target: rideTarget(format, profile: profile), cue: StudioCue.raceEffort),
                StudioStep(id: "\(id)-rr", role: .recover, length: .seconds(rest * 60), target: easy),
            ], repeats: blocks),
            StudioStep(id: "\(id)-cool", role: .cooldown, length: .seconds(cool * 60), target: easy),
        ]
        return StudioSession(id: id, family: .cycling, effort: .easy, title: StudioSessionTitle.long.english(.cycling),
                             weekday: weekday, minutes: m, isKey: true, serves: serves,
                             content: .endurance(StudioEndurance(steps: steps)),
                             reasons: SolverContent.reasons([.keyLongSession, .raceEffort], serves: serves,
                                                            primaryId: primaryId))
    }

    /// The run off the bike: easy, because the first minutes feel strange to everyone (science.md topic 41). In the
    /// last weeks it ends at the effort of the race run.
    private static func brickRun(id: String, minutes m: Int, weekday: TrainingWeekday, peak: Bool,
                                 format: StudioMultisport.Format, after: String, profile: AthleteProfile,
                                 serves: [String], primaryId: String?) -> StudioSession {
        let easy = SolverContent.target(.easy, cs: profile.criticalSpeed)
        let last = peak && m >= 12 ? min(10, m / 2) : 0
        var steps = [StudioStep(id: "\(id)-run", role: .steady, length: .seconds((m - last) * 60), target: easy,
                                cue: StudioCue.offTheBike)]
        if last > 0 {
            let race: StudioEffort = effort(format) == .threshold ? .tempo : effort(format)
            steps.append(StudioStep(id: "\(id)-race", role: .steady, length: .seconds(last * 60), target: .effort(race),
                                    cue: StudioCue.raceEffort))
        }
        return StudioSession(id: id, family: .running, effort: .easy,
                             title: StudioSessionTitle.offTheBike.english(.running), weekday: weekday, minutes: m,
                             serves: serves, content: .endurance(StudioEndurance(steps: steps)),
                             reasons: SolverContent.reasons([.brickRun], serves: serves, primaryId: primaryId),
                             brickAfter: after)
    }

    // MARK: The race

    /// Minutes each leg takes on the calendar: the wearer's threshold speeds where they are known, else the Studio's
    /// round planning paces. Never shown as a prediction; `MultisportRace` is.
    static func legMinutes(_ format: StudioMultisport.Format, profile: AthleteProfile) -> [Int] {
        format.legs.map { leg in
            let pace = StudioDuration.defaultPaceSPerKm[leg.family] ?? 360
            var seconds = leg.distanceM / 1000 * pace
            if leg.family == .swimming, let css = profile.criticalSwimSpeed?.value, css > 0 {
                seconds = leg.distanceM / (css * MultisportRace.swimShare(format))
            } else if leg.family == .running, let cs = profile.criticalSpeed?.value, cs > 0 {
                seconds = leg.distanceM / (cs * PlanSolver.marathonShareOfCS.mean)
            }
            return max(1, Int((seconds / 60).rounded(.up)))
        }
    }

    /// Race day as one session for each leg, each following the one before. A target time is shared between the legs
    /// by how long each would take.
    static func race(_ format: StudioMultisport.Format, id: String, goal: StudioGoal, weekday: TrainingWeekday,
                     profile: AthleteProfile, isPrimary: Bool) -> [StudioSession] {
        let word = effort(format)
        var minutes = legMinutes(format, profile: profile)
        if let target = goal.targetTimeS {
            let moving = Double(max(1, target / 60 - format.transitionMinutes)), sum = Double(minutes.reduce(0, +))
            minutes = minutes.map { max(1, Int((Double($0) / sum * moving).rounded())) }
        }
        var before: String?
        return format.legs.enumerated().map { i, leg in
            let own = i == 0 ? id : "\(id)-\(i + 1)"
            let target: StudioTarget
            switch leg.family {
            case .cycling: target = rideTarget(format, profile: profile)
            case .swimming where profile.criticalSwimSpeed != nil:
                let share = MultisportRace.swimShare(format)
                target = .cssShare(low: share - 0.02, high: share + 0.02)
            default: target = .effort(word)
            }
            var steps = [StudioStep(id: "\(own)-race", role: .work, length: .meters(leg.distanceM), target: target,
                                    cue: "race")]
            if i == 0 {
                steps.insert(StudioStep(id: "\(own)-warm", role: .warmup, length: .seconds(600), target: .effort(.easy)), at: 0)
            }
            if i == format.legs.count - 1 {
                steps.append(StudioStep(id: "\(own)-cool", role: .cooldown, length: .open, target: .effort(.recovery)))
            }
            let change = i < format.legs.count - 1 ? format.transitionMinutes / 2 : 0
            defer { before = own }
            return StudioSession(id: own, family: leg.family, effort: word,
                                 title: StudioSessionTitle.raceLeg.english(leg.family), weekday: weekday,
                                 minutes: minutes[i] + (i == 0 ? 10 : 0) + change, isKey: true, serves: [goal.id],
                                 content: .endurance(StudioEndurance(steps: steps)),
                                 reasons: [.raceDay] + (isPrimary ? [.servesPrimaryGoal] : []), brickAfter: before)
        }
    }
}
