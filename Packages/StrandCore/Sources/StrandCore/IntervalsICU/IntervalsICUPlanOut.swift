import Foundation
import StrandImport
import StrandTraining
import WhoopStore

/// The sessions of the followed plan on the wearer's intervals.icu calendar (training overhaul S5.1, R11): what is new
/// or changed is sent, what left the plan is taken off, what stands there unchanged is left alone. Decides only; the
/// requests come from `IntervalsICUPlanUpload` and somebody else carries them.
///
/// Never without the wearer's switch (`IntervalsICUSettings.sendsPlannedSessions`, off by default), and only from today
/// on: a past day is history on both sides. Entries Forge did not make are never touched.
///
/// Analysis migration required: no. The ledger records an exchange.
public enum IntervalsICUPlanOut {
    /// The days sent, today included, as many as the plan is read down for.
    public static let days = IntervalsICUPlan.defaultDays

    /// Why a session stays out.
    public enum Skip: String, Codable, CaseIterable, Sendable {
        /// Mobility, a fixed training of a club, rest: nothing a device would guide.
        case notAWorkout
        case noLength
    }

    public struct Changes: Equatable, Sendable {
        public var send: [IntervalsICUPlannedSession] = []
        /// Entries to take off: the uid and the event id.
        public var remove: [Removal] = []
        public var unchanged = 0
        /// By uid.
        public var skipped: [String: Skip] = [:]
        /// Sessions that go without their steps, because no file could be written, with the reason.
        public var withoutSteps: [String: SessionFile.Refusal] = [:]

        public init() {}
    }

    public struct Removal: Equatable, Sendable {
        public var uid: String
        public var eventID: Int
    }

    /// `texts` gives each session's name in the wearer's language by session id; without one the plan's own title goes.
    /// Nothing at all while the switch is off, not even a removal.
    public static func changes(plan: StudioPlan?, today: String, settings: IntervalsICUSettings,
                               ledger: [IntervalsICULinkRow], profile: AthleteProfile?, texts: [String: String] = [:],
                               populationMaxHeartRate: Double? = nil) -> Changes {
        var out = Changes()
        guard settings.sendsPlannedSessions else { return out }
        let last = StudioDay.add(today, days - 1)
        let sent = Dictionary(ledger.filter { $0.kind == .planOut }.map { ($0.localKey, $0) }, uniquingKeysWith: { a, _ in a })
        var present: Set<String> = []
        for (uid, day, session) in dated(plan, from: today, to: last) {
            guard let type = type(session) else { out.skipped[uid] = .notAWorkout; continue }
            guard session.minutes > 0 else { out.skipped[uid] = .noLength; continue }
            present.insert(uid)
            var entry = IntervalsICUPlannedSession(uid: uid, day: day, startMinute: session.startMinute, type: type,
                                                   name: texts[session.id] ?? session.title, seconds: session.minutes * 60)
            if case .endurance = session.content {
                // The day as the file's date, so an unchanged session gives the same bytes and is not sent again.
                let options = SessionFile.Options(name: entry.name, poolLengthM: plan?.setup.poolLengthM ?? 25,
                                                  createdAt: noon(day), populationMaxHeartRate: populationMaxHeartRate)
                switch SessionFile.write(session, as: .fit, profile: profile, options: options) {
                case .success(let file): entry.file = .init(name: file.filename, data: Data(file.bytes))
                case .failure(let refusal): out.withoutSteps[uid] = refusal
                }
            }
            if sent[uid]?.payloadHash == hash(entry) { out.unchanged += 1 } else { out.send.append(entry) }
        }
        out.remove = removals(today: today, ledger: ledger).filter { !present.contains($0.uid) }
        return out
    }

    /// Every entry of Forge's from today on, for the wearer who switches the sending off and wants the calendar clean.
    public static func removals(today: String, ledger: [IntervalsICULinkRow]) -> [Removal] {
        ledger.filter { $0.kind == .planOut && ($0.day ?? "") >= today }
            .compactMap { row in Int(row.remoteID).map { Removal(uid: row.localKey, eventID: $0) } }
            .sorted { $0.uid < $1.uid }
    }

    /// The ledger rows an answer to the send stands for. A session the answer does not name gets none, so it goes again.
    public static func links(sent: [Sent], answer: [String: Int], now: Int) -> [IntervalsICULinkRow] {
        sent.compactMap { s in
            answer[s.uid].map {
                IntervalsICULinkRow(kind: .planOut, localKey: s.uid, remoteID: String($0), day: s.day, payloadHash: s.hash,
                                    updatedAt: now)
            }
        }
    }

    /// What is remembered of a session between its request and the answer.
    public struct Sent: Codable, Equatable, Sendable {
        public var uid: String
        public var day: String
        public var hash: String

        public init(_ session: IntervalsICUPlannedSession) {
            uid = session.uid; day = session.day; hash = IntervalsICUPlanOut.hash(session)
        }
    }

    /// What an unchanged session is recognised by.
    public static func hash(_ s: IntervalsICUPlannedSession) -> String {
        var data = Data([s.uid, s.day, s.startMinute.map(String.init) ?? "", s.type, s.name, s.about ?? "",
                         String(s.seconds)].joined(separator: "\u{1F}").utf8)
        if let file = s.file { data.append(file.data) }
        return IntervalsICUActivityImport.sha256Hex(data)
    }

    /// intervals.icu's activity type; nil for what is not sent.
    static func type(_ session: StudioSession) -> String? {
        switch session.content {
        case .rest, .fixed, .mobility: return nil
        case .strength: return "WeightTraining"
        case .endurance:
            switch session.family {
            case .running: return "Run"
            case .cycling: return "Ride"
            case .swimming: return "Swim"
            case .walking: return "Walk"
            case .hiking: return "Hike"
            case .rowing: return "Rowing"
            case .strength, .mobility, .hiit, .other: return "Workout"
            }
        }
    }

    private static func dated(_ plan: StudioPlan?, from: String,
                              to: String) -> [(uid: String, day: String, session: StudioSession)] {
        guard let plan, plan.totalWeeks > 0, to >= plan.startDay else { return [] }
        let first = plan.weekIndex(of: from) ?? (from < plan.startDay ? 0 : plan.totalWeeks)
        return (first..<min(first + 4, max(first, plan.totalWeeks))).flatMap { week in
            plan.datedWeek(week).filter { $0.day >= from && $0.day <= to }.map {
                (uid: IntervalsICUPlanUpload.uid(planID: plan.id, week: week, sessionID: $0.session.id), day: $0.day,
                 session: $0.session)
            }
        }
    }

    private static func noon(_ day: String) -> Int {
        let days = StudioDay.days(from: "1970-01-01", to: day) ?? 0
        return days * 86_400 + 43_200
    }
}
