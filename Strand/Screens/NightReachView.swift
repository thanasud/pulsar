import StrandCore
import StrandDesign
import SwiftUI
import WhoopStore

/// The night test (`NightReach`): the switch, and what each night showed. Reads only; it wakes nobody.
struct NightReachView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var behavior: BehaviorStore
    @AppStorage(NightReachRecorder.enabledKey) private var on = false
    @State private var lines: [NightReachReport.Night] = []
    @State private var past: NightReachReport.Past?
    @State private var loaded = false

    var body: some View {
        ScreenScaffold(title: "Light sleep wake test", subtitle: "Can your phone wake you in light sleep?") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                if !behavior.smartAlarmEnabled {
                    Label("The alarm is off, so there is nothing to test tonight. Turn it on in Sleep, Tonight.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                StrandCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $on) {
                            Text("Test at night").font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                        }
                        .appleInspiredTint("alarms")
                        Text("Checks whether your phone could wake you in light sleep. In the last hour before your strap alarm, Rhova counts how often your live heart rate reaches it. Your alarm does not change. The strap uses a little more battery.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !lines.isEmpty {
                    ForEach(lines) { night in
                        StrandCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: night.title).font(StrandFont.headline)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                ForEach(night.lines, id: \.self) { line in
                                    Text(verbatim: line).font(StrandFont.subhead)
                                        .foregroundStyle(StrandPalette.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else if loaded {
                    Text("No nights yet. Leave Rhova running in the background and look here in the morning.")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let past {
                    StrandCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Your last nights without the test").font(StrandFont.headline)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(verbatim: past.line).font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !lines.isEmpty {
                    ShareLink(item: NightReachReport.text(lines, past)) {
                        Label("Share", systemImage: "square.and.arrow.up").font(StrandFont.subhead)
                    }
                    .tint(StrandPalette.accent)
                }
            }
        }
        .task(id: repo.refreshSeq) {
            let read = await NightReachReport.read(NightReachRecorder.shared.nights, repo: repo)
            (lines, past, loaded) = (read.nights, read.past, true)
        }
    }
}

/// Joins what was counted at night with what the night turned out to be once it was synced and scored.
@MainActor
enum NightReachReport {
    struct Night: Identifiable, Equatable {
        let id: Int
        let title: String
        let lines: [String]
    }

    /// The rule on stored nights, as if the alarm had been set to the moment the wearer woke.
    struct Past: Equatable {
        /// `staged` counts the early rings whose sleep stage is known.
        var nights = 0, early = 0, staged = 0, light = 0
        var line: String {
            let first = String(localized: "An early wake would have rung on \(early) of \(nights) past nights.")
            guard staged > 0 else { return first }
            return first + " " + String(localized: "Of \(staged) with a known sleep stage, \(light) rang in light sleep.")
        }
    }

    static func read(_ recorded: [NightReach], repo: Repository, now: Date = Date()) async
        -> (nights: [Night], past: Past?) {
        let sessions = await repo.allSleepSessions(days: 16)
        var nights: [Night] = []
        for night in recorded.reversed() where Double(night.alarmTs) < now.timeIntervalSince1970 {
            let ring = await earlyRing(alarm: night.alarmTs, sessions: sessions, repo: repo) { ts in
                NightReach.minute(of: Date(timeIntervalSince1970: Double(ts)), before: night.alarmTs)
                    .map(night.heartRates.contains) ?? false
            }
            nights.append(Night(id: night.alarmTs, title: title(night.alarmTs), lines: lines(night, ring)))
        }
        let tested = Set(recorded.map(\.alarmTs))
        var past = Past()
        // Only a real night: a nap has no alarm to ring before.
        for session in sessions.suffix(20) where session.endTs - session.effectiveStartTs >= 3 * 3_600
            && !tested.contains(where: { abs($0 - session.endTs) < 6 * 3_600 }) {
            let ring = await earlyRing(alarm: session.endTs, sessions: [session], repo: repo) {
                // What a phone that got everything would have known: the held hour, not the whole night.
                $0 >= session.endTs - NightReach.heldMinutes * 60
            }
            guard ring.hasHeartRate else { continue }
            past.nights += 1
            if ring.ts != nil { past.early += 1 }
            if ring.stage != nil { past.staged += 1 }
            if ring.stage == "light" { past.light += 1 }
        }
        return (nights, past.nights > 0 ? past : nil)
    }

    struct Ring { var hasHeartRate = false; var ts: Int?; var stage: String? }

    private static func earlyRing(alarm: Int, sessions: [CachedSleepSession], repo: Repository,
                                  reached: (Int) -> Bool) async -> Ring {
        let window = alarm - NightReach.windowMinutes * 60
        let asleep = sessions.first { $0.effectiveStartTs <= window && $0.endTs > window }
        let from = alarm - NightReach.watchedMinutes * 60
        let minutes = await repo.hrBuckets(from: from, to: alarm, bucketSeconds: 60).map { (ts: $0.ts, bpm: $0.bpm) }
        guard minutes.contains(where: { $0.ts >= window }) else { return Ring() }
        guard let ts = LightSleepRule.firstRise(in: minutes, windowStart: window, alarm: alarm, reached: reached)
        else { return Ring(hasHeartRate: true) }
        let stage = asleep.flatMap { session in
            SleepNight.segments(session.stagesJSON, sessionStart: session.effectiveStartTs)?.intervals
                .first { Double(ts - session.effectiveStartTs) >= $0.start && Double(ts - session.effectiveStartTs) < $0.end }?
                .stage
        }
        return Ring(hasHeartRate: true, ts: ts, stage: stage)
    }

    private static func title(_ alarmTs: Int) -> String {
        let date = Date(timeIntervalSince1970: Double(alarmTs))
        return "\(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), \(AppClock.hourMinute(date))"
    }

    static func lines(_ night: NightReach, _ ring: Ring) -> [String] {
        let held = NightReach.heldMinutes, window = NightReach.windowMinutes
        var out = [night.heldFrom.map { String(localized: "Live heart rate was on for the last \($0) minutes.") }
                       ?? String(localized: "Live heart rate could not be turned on that night."),
                   String(localized: "Heart rate arrived in \(night.reached(within: held)) of the last \(held) minutes and \(night.reached(within: window)) of the last \(window). Longest gap: \(night.longestGap(within: held)) min."),
                   String(localized: "Rhova heard the strap in \(night.packets.count) of \(NightReach.watchedMinutes) minutes that night.")]
        if let used = night.batteryUsed {
            out.append(String(localized: "Strap battery in the last hour: \(Int(used.rounded()))% used."))
        }
        if night.launches > 1 {
            out.append(String(localized: "Times iOS closed and restarted Rhova: \(night.launches - 1)."))
        }
        if let ts = ring.ts {
            let time = AppClock.hourMinute(Date(timeIntervalSince1970: Double(ts)))
            switch ring.stage {
            case "light": out.append(String(localized: "Would have woken you at \(time), in light sleep."))
            case "deep": out.append(String(localized: "Would have woken you at \(time), in deep sleep."))
            case "rem": out.append(String(localized: "Would have woken you at \(time), in REM sleep."))
            case "awake": out.append(String(localized: "Would have woken you at \(time), when you were already awake."))
            default: out.append(String(localized: "Would have woken you at \(time). The sleep stage is not known yet."))
            }
        } else if !night.couldTell {
            out.append(String(localized: "Too little heart rate arrived to tell whether it would have woken you."))
        } else if ring.hasHeartRate {
            out.append(String(localized: "Would have let you sleep until your alarm."))
        } else {
            out.append(String(localized: "The night is not synced yet."))
        }
        return out
    }

    static func text(_ nights: [Night], _ past: Past?) -> String {
        (nights.map { ([$0.title] + $0.lines).joined(separator: "\n") } + [past?.line].compactMap { $0 })
            .joined(separator: "\n\n")
    }
}
