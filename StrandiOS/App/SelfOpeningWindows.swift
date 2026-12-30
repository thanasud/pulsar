import SwiftUI
import UIKit
import StrandCore
import WhoopStore

/// The windows that open by themselves (PLAN_smooth.C.md, C4): one question window or one letter from the coach for
/// each opening of the app, never over anything else. Today is drawn first, and what is open is asked again after
/// every wait, since a tap or a link can be faster.
///
/// Analysis migration required: no.
struct SelfOpeningWindows: ViewModifier {
    @Binding var moment: JournalMomentWindow?
    @Binding var letter: AppMessage?
    @Binding var badges: NewBadges?
    /// False while a launch page (What's New, onboarding, terms) is up.
    let isReady: Bool
    /// Nothing of the shell is open or about to open.
    let isClear: () -> Bool
    let repo: Repository

    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var router: NavRouter
    /// Used up by the first window, or by whatever else this opening of the app brought; back after the background.
    @State private var mayOpen = true
    /// When the app came up without a window of its own, for a badge the opening's sync brings; nil otherwise.
    @State private var openedFreeAt: Date?

    /// A letter waits this long after a window was closed.
    private static let letterGap = 10 * 60
    /// A badge that comes in this soon after the app opened is still shown; a later one waits for the next opening.
    private static let badgeGrace: TimeInterval = 60

    private struct Key: Equatable { let phase: ScenePhase; let isReady: Bool }

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, new in if new == .background { mayOpen = true; openedFreeAt = nil } }
            .onReceive(GoalTrackingStore.shared.$motivation) { motivation in
                guard let openedFreeAt, Date().timeIntervalSince(openedFreeAt) < Self.badgeGrace else { return }
                if celebrate(motivation) { self.openedFreeAt = nil }
            }
            .task(id: Key(phase: phase, isReady: isReady)) { await openNext() }
    }

    private func openNext() async {
        guard phase == .active, mayOpen else { return }
        #if DEBUG
        // A capture start opens one page; a window would cover it. `--demo-route journal-<slot>` opens one on purpose.
        let args = CommandLine.arguments
        if ["--demo-tab", "--demo-route", "--demo-screen"].contains(where: args.contains) {
            mayOpen = false
            if let i = args.firstIndex(of: "--demo-route"), i + 1 < args.count {
                moment = await JournalMomentWindow.demo(args[i + 1], repo: repo)
            }
            return
        }
        #endif
        try? await Task.sleep(nanoseconds: 800_000_000)
        guard !Task.isCancelled else { return }
        // A tapped notification opens its own page; no window over it.
        guard isReady, isNothingOpen, !router.openedByNotification() else { mayOpen = false; return }
        if celebrate(GoalTrackingStore.shared.motivation) { mayOpen = false; return }
        let moments = JournalMomentStore.shared
        let next = await moments.next(repo: repo, isBusy: { !isNothingOpen })
        // Interrupted, by a call or the notification centre: the app coming back starts over.
        guard !Task.isCancelled else { return }
        mayOpen = false
        let nowTs = Int(Date().timeIntervalSince1970)
        if let next {
            guard isNothingOpen else { return }
            moments.update {
                $0.recordOpened(at: nowTs)
                $0.recordShown(next.ask, at: nowTs)
            }
            moment = next
            return
        }
        guard isNothingOpen else { return }
        moments.update { $0.recordOpened(at: nowTs) }
        let closed = moments.memory.lastClosedTs ?? 0
        if nowTs - closed >= Self.letterGap { letter = UpdateStore.shared.nextLetter() }
        if letter == nil {
            openedFreeAt = Date()
            // The goals may have been read while the questions were looked up.
            if celebrate(GoalTrackingStore.shared.motivation) { openedFreeAt = nil }
        }
    }

    /// Opens the window of the badges not looked at yet; false when there is none or something else is open.
    private func celebrate(_ motivation: GoalMotivationSnapshot?) -> Bool {
        guard let unseen = motivation?.unseen, !unseen.isEmpty, phase == .active, isNothingOpen else { return false }
        badges = NewBadges(badges: unseen)
        return true
    }

    /// Also what the shell does not own: a page's sheet, a dialog, an alert, the store's long first migration.
    private var isNothingOpen: Bool {
        guard !Task.isCancelled, moment == nil, letter == nil, badges == nil, isClear(),
              !StoreMigrationStatus.current.worthShowing else { return false }
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.allSatisfy { $0.rootViewController?.presentedViewController == nil }
    }
}

#if DEBUG
extension JournalMomentWindow {
    /// The windows of the approved picture on the demo data, for screenshots. `journal-keep` and `journal-stop` show
    /// the two offers to ask less.
    static func demo(_ route: String, repo: Repository) async -> JournalMomentWindow? {
        typealias Question = JournalMoment.Question
        let today = JournalBookModel.today, yesterday = JournalBookModel.day(offset: 1)
        let ask: JournalMoment.Ask
        switch route {
        case "journal-morning":
            ask = .init(slot: .morning, day: Repository.localDayKey(Date()), content: .questions([
                Question(id: LivelyMoments.sleepScale, day: yesterday, kind: .scale),
                Question(id: "bedroom_warm", day: yesterday, kind: .yesNo, reason: .needsDays(4)),
                Question(id: "screen_in_bed", day: yesterday, kind: .yesNo),
            ]))
        case "journal-afternoon":
            ask = .init(slot: .afternoon, day: today, content: .questions([
                Question(id: "caffeine", day: today, kind: .cups(presetId: JournalMoment.coffeePresetId, mg: JournalMoment.coffeePresetMg)),
                Question(id: "morning_light", day: today, kind: .yesNo),
            ]))
        case "journal-workout":
            let start = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) - 86_400 + (19 * 60 + 2) * 60
            let parts: [JournalMoment.WorkoutAsk.Part] = [(0, 19), (36, 58), (79, 99)].map {
                .init(startTs: start + $0.0 * 60, endTs: start + $0.1 * 60)
            }
            ask = .init(slot: .workout, day: "demo", content: .workout(.init(
                sessionId: "demo", sport: "Soccer", startTs: start, endTs: start + 99 * 60, durationS: 61 * 60, parts: parts)))
        case "journal-evening", "journal-stop":
            ask = .init(slot: .evening, day: today, content: .questions([
                Question(id: JournalMoment.dayCheckBlockId, day: today, kind: .scale, ids: JournalBehaviourCatalog.dayCheck),
                Question(id: "alcohol", day: today, kind: .yesNo, offerStop: route == "journal-stop"),
            ]))
        case "journal-keep":
            ask = .init(slot: .afternoon, day: today, content: .keepAsking(.afternoon))
        default: return nil
        }
        return await JournalMomentWindow(ask: ask, repo: repo)
    }
}
#endif
