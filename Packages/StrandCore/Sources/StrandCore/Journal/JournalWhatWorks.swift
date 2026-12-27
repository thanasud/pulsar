// i18n: data (verdicts, behaviour and outcome keys; the words live in the app layer, `JournalWhatWorksText`)
import Foundation
import StrandAnalytics
import WhoopStore

/// "What works" on the journal (Forge rounds, wave 2): per behaviour the wearer logs, the one statement the journal can
/// stand behind, with the days it rests on. Nothing new is computed: it reads the stored rows of `JournalEffectEngine`
/// and says which of its states a behaviour is in, under the engine's own rules (`finishStage`):
///
/// - **clear**: enough days on both sides and the corrected p-value passes `SignificanceRule.fdrQ`;
/// - **tendency**: a first tendency the engine shows (corrected at the looser `tendencyQ`);
/// - **noDifference**: enough days on both sides, but no difference passes the check;
/// - **unchanged**: the answer did not change in 30 days, so no difference can show;
/// - **tooFew**: too few days on one side for any statement; `daysNeeded` and `side` say what is missing, from the one
///   resolver the journal's progress lines use (`JournalInsights.progress`).
///
/// Only the body's outcomes (Charge, HRV, resting heart rate, Rest, deep sleep); the wearer's feelings are never a
/// behaviour here. The same summaries feed the journal card, the learned page and the unlock record
/// (`ForgeUnlocks`), so the three never disagree.
///
/// Analysis migration required: no. Reads the stored rows; computes nothing that is stored.
public enum JournalWhatWorks {
    public enum Verdict: String, Codable, Sendable, CaseIterable {
        case clear, tendency, noDifference, unchanged, tooFew

        /// A statement the wearer can act on: a clear finding or a first tendency.
        public var isResult: Bool { self == .clear || self == .tendency }
    }

    public struct Summary: Codable, Equatable, Sendable {
        public let behaviourId: String
        public let verdict: Verdict
        /// The comparison the line rests on: the strongest shown one for a result, else the Charge comparison (or the
        /// first body outcome that has one). Nil while the behaviour has no comparison at all.
        public let row: BehaviourEffectRow?
        /// For `tooFew`: the days still needed on `side` (`with` or `without`).
        public let daysNeeded: Int?
        public let side: String?

        public init(behaviourId: String, verdict: Verdict, row: BehaviourEffectRow?, daysNeeded: Int? = nil,
                    side: String? = nil) {
            self.behaviourId = behaviourId; self.verdict = verdict; self.row = row
            self.daysNeeded = daysNeeded; self.side = side
        }
    }

    /// The outcomes a behaviour is judged on.
    public static let outcomes = JournalEffectEngine.bodyOutcomes

    /// The summaries, results first (clear before tendency, the stronger first), then no difference, unchanged, and the
    /// ones still collecting with the fewest days missing first.
    ///
    /// - `effects`: the rows the journal's cards show (the last 90 days, or all days when those show nothing).
    /// - `all`: the rows over all days, which the progress lines read.
    /// - `logged`: behaviours the wearer logs; one without any row yet is still collecting.
    /// - `excluded`: behaviours hidden everywhere (archived) or never a cause (the feelings).
    public static func summaries(effects: [BehaviourEffectRow], all: [BehaviourEffectRow], logged: [String] = [],
                                 excluded: Set<String> = []) -> [Summary] {
        func base(_ key: String) -> String { key.split(separator: ".", maxSplits: 1).first.map(String.init) ?? key }
        func counts(_ key: String) -> Bool {
            !excluded.contains(key) && !excluded.contains(base(key))
                && !JournalBehaviourCatalog.outcomeScales.contains(base(key))
        }
        let body = Set(outcomes)
        let usable = { (r: BehaviourEffectRow) in body.contains(r.outcome) && r.kind != "timing" && counts(r.behaviourId) }
        let shown = effects.filter { $0.shown && usable($0) && (JournalInsights.shownDelta($0) ?? 0) != 0 }
        let progress = Dictionary(JournalInsights.progress(all).map { ($0.behaviourId, $0) }, uniquingKeysWith: { a, _ in a })

        var ids: [String] = []
        for id in all.filter(usable).map(\.behaviourId) + effects.filter(usable).map(\.behaviourId)
            + logged.filter(counts) where !ids.contains(id) {
            ids.append(id)
        }

        let out = ids.map { id -> Summary in
            if let best = shown.filter({ $0.behaviourId == id }).max(by: { strength($0) < strength($1) }) {
                return Summary(behaviourId: id, verdict: best.stage == "clear" ? .clear : .tendency, row: best)
            }
            let reference = self.reference(all.filter { $0.behaviourId == id && $0.kind == "occurrence" && usable($0) })
            if reference?.unchanged30 == true {
                return Summary(behaviourId: id, verdict: .unchanged, row: reference)
            }
            if let p = progress[id], p.nextStage == "tendency" {
                return Summary(behaviourId: id, verdict: .tooFew, row: reference, daysNeeded: p.daysNeeded, side: p.side)
            }
            guard let reference else {
                // Logged but never compared: no day on either side yet, the first stage needs its days with it.
                return Summary(behaviourId: id, verdict: .tooFew, row: nil, daysNeeded: JournalEffectEngine.tendencyPairs,
                               side: "with")
            }
            if reference.stage == "collecting" {
                return Summary(behaviourId: id, verdict: .tooFew, row: reference,
                               daysNeeded: reference.daysToNextStage ?? JournalEffectEngine.tendencyPairs,
                               side: reference.needsSide ?? "with")
            }
            return Summary(behaviourId: id, verdict: .noDifference, row: reference)
        }
        return out.sorted { a, b in
            let ra = rank(a.verdict), rb = rank(b.verdict)
            if ra != rb { return ra < rb }
            if a.verdict.isResult, let x = a.row, let y = b.row, strength(x) != strength(y) { return strength(x) > strength(y) }
            if a.verdict == .tooFew, (a.daysNeeded ?? 0) != (b.daysNeeded ?? 0) { return (a.daysNeeded ?? 0) < (b.daysNeeded ?? 0) }
            return a.behaviourId < b.behaviourId
        }
    }

    /// The ranking every journal card uses (`JournalInsights.cards`): clear first, then the size of the difference.
    static func strength(_ r: BehaviourEffectRow) -> Double { abs(r.cohensD ?? 0) + (r.stage == "clear" ? 10 : 0) }

    static func rank(_ v: Verdict) -> Int {
        switch v {
        case .clear: return 0
        case .tendency: return 1
        case .noDifference: return 2
        case .unchanged: return 3
        case .tooFew: return 4
        }
    }

    /// The comparison a behaviour without a result is described by: Charge, else the first body outcome in the order
    /// the cards list them.
    static func reference(_ rows: [BehaviourEffectRow]) -> BehaviourEffectRow? {
        for outcome in JournalInsights.outcomeOrder {
            if let row = rows.first(where: { $0.outcome == outcome }) { return row }
        }
        return rows.first
    }

    /// The summaries as the journal reads them from the store: the same rows and windows as its cards, every
    /// behaviour the wearer asks about, archived ones left out.
    public static func read(store: WhoopStore) async -> [Summary] {
        let all = (try? await store.behaviourEffects(window: "all")) ?? []
        let recent = (try? await store.behaviourEffects(window: "90")) ?? []
        let settings = (try? await store.journalBehaviourSettings()) ?? []
        return summaries(effects: recent.contains(where: \.shown) ? recent : all, all: all,
                         logged: settings.filter { $0.active && !$0.archived }.map(\.id),
                         excluded: Set(settings.filter(\.archived).map(\.id)))
    }
}
