import SwiftUI
import StrandDesign
import StrandCore
import StrandAnalytics

// The morning sheet (journal plan 2026-12-07, section 2 item 1): on the first opening after waking, yesterday's
// journal comes up over Today, before the figures. Whoever sees the Charge first rates their energy by it.
//
// Analysis migration required: no.

/// When the sheet opens. The rule is the core's (`JournalBook.morningDue`); this keeps the switch and the day it
/// last opened.
@MainActor
enum JournalMorning {
    nonisolated static let enabledKey = "journal.morning.enabled"
    private static let shownOnKey = "journal.morning.shownOn"

    /// On unless the wearer turned it off.
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// Whether to open the sheet now. Marks the day as shown when it says yes, so it opens once a morning.
    static func due(repo: Repository, now: Date = Date()) async -> Bool {
        guard isEnabled, let store = await repo.storeHandle() else { return false }
        // Awake after 04:00 without having slept is still the evening, not a morning.
        let today = JournalBookModel.today
        guard today == Repository.localDayKey(now) else { return false }
        let shownOn = UserDefaults.standard.string(forKey: shownOnKey)
        let hour = Calendar.current.component(.hour, from: now)
        guard shownOn != today, (4..<12).contains(hour) else { return false }
        let reader = repo.storeReader(store)
        let yesterday = WeeklyDigestEngine.addDays(today, -1)
        let recent = await JournalObservations.read(reader: reader, from: WeeklyDigestEngine.addDays(today, -30), to: today)
        let page = await JournalBook.dayPage(reader: reader, day: yesterday, today: today, languageTag: JournalLanguage.tag)
        let due = JournalBook.morningDue(yesterday: page, today: today, shownOn: shownOn, hour: hour,
                                         hasHistory: recent.contains { $0.provenance == .wearer })
        if due { UserDefaults.standard.set(today, forKey: shownOnKey) }
        return due
    }
}

/// Yesterday's page alone, with a title that says which day it is.
struct JournalMorningSheet: View {
    @StateObject private var model = JournalBookModel()
    @State private var offset = 1
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    #if os(iOS)
                    // Last night's span and the sleep rating from the 13.1 "Last night" sheet: the morning keeps one sheet.
                    ForgeLastNightHeader()
                    #endif
                    JournalDayCard(model: model, dayOffset: $offset, fixedDay: true,
                                   title: String(localized: "How was yesterday?"),
                                   subtitle: String(localized: "Before you look at today's figures: a few taps on yesterday."))
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
