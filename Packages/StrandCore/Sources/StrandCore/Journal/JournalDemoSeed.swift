import Foundation
import StrandAnalytics
import WhoopStore

/// Four months of journal answers for the demo stores (`--demo-seed` and `--demo-data` on Apple, the demo flavour
/// on Android), so the journal page, an entry's history, "What went together" and the coach's journal reads show
/// what a kept journal looks like, with patterns that are really in the data.
///
/// The demo's mornings are already written by whichever seeder ran first (the Apple seeder or `DemoDataset`), and
/// the two draw their physiology differently. So this seeder does not invent effects on top of them: it reads the
/// stored mornings and lets each habit lean on them, the way the habit would have shaped them. A drink is more
/// likely before a morning whose HRV came in low, a sauna before one whose HRV came in high, late caffeine before a
/// night that slept badly. The comparison the daily pass then runs finds those links on both phones, from one piece
/// of code, without a figure on any other screen changing. Magnesium is taken almost every day with no link at
/// all, so the demo also shows what "no difference yet" looks like.
///
/// Deterministic: a fixed seed and a generator written out here. Synthetic throughout; nothing is anybody's diary.
/// Seeds only into a journal that holds no events, and runs the journal's comparison once afterwards so the cards
/// are there on first open rather than after the next daily pass.
///
/// Analysis migration required: no. The rows are ordinary stored inputs, and only demo builds write them.
public enum JournalDemoSeed {

    /// The days answered, counted back from yesterday. Today stays open, as it would be in the morning.
    public static let days = 120
    /// The device whose mornings both demo seeders write.
    public static let deviceId = "my-whoop"

    /// What the demo wearer is asked, in page order.
    static let asked: [String] = [
        "mood", "tension", "energy",
        "caffeine", "alcohol", "magnesium", "late_meal",
        "screen_in_bed", "read_in_bed", "sleep_quality_felt",
        "sauna", "outdoors", "meditation", "muscle_soreness",
        "sick", "travel",
    ]

    @discardableResult
    public static func seedIfEmpty(store: WhoopStore, now: Date = Date(), calendar: Calendar = .current) async -> Int {
        let today = StoreReader.localDayKey(now)
        let first = WeeklyDigestEngine.addDays(today, -(days + 1))
        guard ((try? await store.journalEvents(from: "0000-01-01", to: "9999-12-31")) ?? []).isEmpty,
              let mornings = try? await store.dailyMetrics(deviceId: deviceId, from: first, to: today),
              mornings.count >= 30 else { return 0 }
        let plan = build(mornings: mornings, today: today, calendar: calendar)
        do {
            try await store.upsertJournalBehaviourSettings(plan.settings)
            try await store.upsertJournalEvents(plan.events)
        } catch {
            return 0
        }
        let reader = StoreReader(store: store, activeDeviceId: deviceId, registeredWhoopIds: [deviceId])
        await JournalEffectsPass.run(reader: reader, now: now, force: true)
        return plan.events.count
    }

    /// What the seed writes, built without a store so a test can read it.
    public struct Plan {
        public let settings: [JournalBehaviourSetting]
        public let events: [JournalEvent]
    }

    public static func build(mornings: [DailyMetric], today: String, calendar: Calendar = .current) -> Plan {
        let byDay = Dictionary(mornings.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let hrv = standardiser(mornings.compactMap(\.avgHrv))
        let recovery = standardiser(mornings.compactMap(\.recovery))
        let rhr = standardiser(mornings.compactMap { $0.restingHr.map(Double.init) })
        let efficiency = standardiser(mornings.compactMap(\.efficiency))
        let stamp = Int(Date().timeIntervalSince1970)

        let settings = asked.enumerated().map { index, id in
            JournalBehaviourSetting(id: id, active: true, sortIndex: index, updatedTs: stamp)
        }

        // One stretch of being ill, five weeks back, and a weekend away a few weeks later.
        let sickDays = Set((36...39).map { WeeklyDigestEngine.addDays(today, -$0) })
        let travelDays = Set((19...21).map { WeeklyDigestEngine.addDays(today, -$0) })

        var events: [JournalEvent] = []
        for back in stride(from: days, through: 1, by: -1) {
            let day = WeeklyDigestEngine.addDays(today, -back)
            let next = WeeklyDigestEngine.addDays(day, 1)
            // A few days go unanswered, as in any real journal; the comparison simply leaves them out.
            // Every entry draws from its own stream for this day, so a change to one entry's pattern leaves the
            // others' draws where they were.
            var draw = Streams(day: day)
            guard draw["answered"].next() > 0.06 else { continue }
            guard let date = dayDate(day, calendar: calendar) else { continue }

            // The morning after the day (what the habit is compared with) and the morning of the day itself.
            let after = byDay[next], morning = byDay[day]
            let hrvAfter = after?.avgHrv.map(hrv) ?? 0
            let recoveryAfter = after?.recovery.map(recovery) ?? 0
            let rhrAfter = after?.restingHr.map { rhr(Double($0)) } ?? 0
            let nightAfter = after?.efficiency.map(efficiency) ?? 0
            let recoveryToday = morning?.recovery.map(recovery) ?? 0
            let weekday = calendar.component(.weekday, from: date)          // 1 = Sunday
            let friSat = weekday == 6 || weekday == 7
            let sick = sickDays.contains(day), away = travelDays.contains(day)

            func at(_ hour: Double) -> Int { Int(date.timeIntervalSince1970 + hour * 3600) }
            func add(_ id: String, yes: Bool, ts: Int? = nil, endTs: Int? = nil, amount: Double? = nil,
                     unit: JournalUnit? = nil, scale: Int? = nil) {
                events.append(JournalEvent(id: "demo-\(id)-\(day)-\(events.count)", behaviourId: id, day: day,
                                           ts: ts, endTs: endTs, amount: amount, unit: unit?.rawValue, scale: scale,
                                           answer: yes, source: JournalEvent.Source.manual, prefillOrigin: .new,
                                           createdTs: ts ?? at(21), updatedTs: ts ?? at(21)))
            }

            // Drinks: coffee in the morning nearly every day; on some days a last cup in the afternoon, more often
            // before a night that went badly.
            if draw["caffeine"].next() < 0.93 {
                add("caffeine", yes: true, ts: at(7.5 + draw["caffeine"].next() * 1.5), amount: [80, 120, 160][Int(draw["caffeine"].next() * 3)],
                    unit: .mg)
                if draw["caffeine_late"].next() < logistic(-0.6 - 3.4 * nightAfter) {
                    add("caffeine", yes: true, ts: at(15.5 + draw["caffeine_late"].next() * 2), amount: [80, 120][Int(draw["caffeine_late"].next() * 2)],
                        unit: .mg)
                }
            } else {
                add("caffeine", yes: false)
            }
            // Alcohol: mostly at the weekend, and more of it before the mornings whose HRV and Charge came in low.
            let drinks = !sick && draw["alcohol"].next() < logistic(-1.7 + (friSat ? 1.1 : 0) - 1.3 * hrvAfter - 0.5 * recoveryAfter)
            if drinks {
                let count = max(1, min(4, Int((1.6 - 0.9 * hrvAfter + draw["alcohol"].gauss(0, 0.6)).rounded())))
                add("alcohol", yes: true, ts: at(19.5 + draw["alcohol"].next() * 2.5), amount: Double(count), unit: .drinks)
            } else {
                add("alcohol", yes: false)
            }
            // Supplements: magnesium every evening, so there is nothing to compare it with and no link to show. A few
            // skipped evenings would leave a without-group of five or six days, small enough for a chance tendency.
            add("magnesium", yes: true, ts: at(21.5), amount: 300, unit: .mg)
            // Food: a late dinner leans on a higher resting heart rate the next morning.
            add("late_meal", yes: draw["late_meal"].next() < logistic(-1.3 + 0.8 * rhrAfter + (friSat ? 0.4 : 0)))

            // Sleep and evening.
            add("screen_in_bed", yes: draw["screen_in_bed"].next() < logistic(0.1 - 0.7 * nightAfter))
            add("read_in_bed", yes: draw["read_in_bed"].next() < logistic(-0.6 + 0.5 * nightAfter))
            add("sleep_quality_felt", yes: true,
                scale: step(3 + 0.9 * nightAfter + 0.4 * recoveryAfter + draw["sleep_quality_felt"].gauss(0, 0.6)))

            // Movement and recovery: the sauna before the mornings with the better HRV, time outside on the
            // brighter days, a few minutes of meditation on the tenser ones.
            if !sick, draw["sauna"].next() < logistic(-1.4 + 1.8 * hrvAfter) {
                let start = at(18.5 + draw["sauna"].next())
                let minutes = [15.0, 20, 25][Int(draw["sauna"].next() * 3)]
                add("sauna", yes: true, ts: start, endTs: start + Int(minutes * 60), amount: minutes, unit: .minutes)
            } else {
                add("sauna", yes: false)
            }
            let outside = !sick && draw["outdoors"].next() < logistic(0.4 + 0.6 * recoveryToday)
            if outside {
                let minutes = Double(Int(20 + draw["outdoors"].next() * 70) / 5 * 5)
                add("outdoors", yes: true, ts: at(12.5 + draw["outdoors"].next() * 4), amount: minutes, unit: .minutes)
            } else {
                add("outdoors", yes: false)
            }
            let tense = step(3 - 0.7 * recoveryToday + (away ? 0.6 : 0) + draw["tension"].gauss(0, 0.7))
            let meditates = draw["meditation"].next() < logistic(-1.0 + 0.5 * Double(tense - 3))
            if meditates {
                add("meditation", yes: true, ts: at(7), amount: [10.0, 15, 20][Int(draw["meditation"].next() * 3)], unit: .minutes)
            } else {
                add("meditation", yes: false)
            }
            add("muscle_soreness", yes: true,
                scale: step(2 + Double(morning?.exerciseCount ?? 0) * 0.8 + draw["muscle_soreness"].gauss(0, 0.7)))

            // Body and surroundings.
            add("sick", yes: sick)
            add("travel", yes: away)

            // The day check: energy follows the morning's Charge, mood follows it a little and time outside a
            // little more, tension falls when there was a calm few minutes.
            add("mood", yes: true, scale: step(3 + 0.5 * recoveryToday + (outside ? 0.6 : -0.2) - (sick ? 1 : 0)
                                                 + draw["mood"].gauss(0, 0.6)))
            add("tension", yes: true, scale: step(Double(tense) - (meditates ? 0.8 : 0)))
            add("energy", yes: true, scale: step(3 + 0.9 * recoveryToday - (sick ? 1.2 : 0) + draw["energy"].gauss(0, 0.6)))
        }
        return Plan(settings: settings, events: events)
    }

    // MARK: - Shaping

    static func logistic(_ x: Double) -> Double { 1 / (1 + exp(-x)) }

    /// A value on the five-step scale.
    static func step(_ x: Double) -> Int { Int(min(max(x.rounded(), 1), 5)) }

    /// A z-score against the demo's own spread of one measure; 0 when it has none.
    static func standardiser(_ values: [Double]) -> (Double) -> Double {
        guard values.count > 1 else { return { _ in 0 } }
        let mean = values.reduce(0, +) / Double(values.count)
        let sd = (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)).squareRoot()
        return sd > 0 ? { ($0 - mean) / sd } : { _ in 0 }
    }

    static func dayDate(_ day: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.gregorianForDayKeys.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// One generator per entry and day, seeded from the day and the entry's id (FNV-1a over UTF-8), so a day's
    /// draws for one entry do not depend on what the other entries drew or on which days the window holds.
    struct Streams {
        let day: String
        private var generators: [String: Generator] = [:]
        init(day: String) { self.day = day }
        subscript(id: String) -> Generator {
            mutating get { generators[id] ?? Self.generator(day: day, id: id) }
            set { generators[id] = newValue }
        }
        static func generator(day: String, id: String) -> Generator {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in "\(day)|\(id)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
            return Generator(seed: 0x10_2026_12_07 ^ hash)
        }
    }

    /// SplitMix64, written out so both platforms draw the same answers for the same mornings.
    struct Generator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
        mutating func gauss(_ mean: Double, _ sd: Double) -> Double {
            let u = max(next(), 1e-12), v = next()
            return mean + sd * (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
        }
    }
}
