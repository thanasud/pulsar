#if DEBUG
import SwiftUI
import StrandCore
import StrandDesign
import WhoopStore

/// The journal's sheets and a run of quick taps, for screenshots (`--demo-screen journal-<part>`): `ask`, `tidy`,
/// `edit`, `own`, `settings`, and `tap`, which answers ten rows at once; with `--journal-slow-store` they show long
/// before they are stored.
///
/// Analysis migration required: no.
struct ForgeJournalDemo: View {
    let part: String
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = JournalBookModel()
    @State private var offset = 0

    var body: some View {
        ZStack {
            // Without anything on screen the load below would not start.
            Color.clear
            switch part {
            case "ask": JournalCatalogSheet(model: model)
            case "tidy": JournalTidyUpSheet(model: model)
            case "edit":
                if let row = model.page?.rows.first(where: { model.entries[$0.id]?.captures.contains("amount") == true })
                    ?? model.entries["caffeine"].map(JournalBook.openRow)
                    ?? model.page?.rows.first {
                    JournalEntryEditor(model: model, row: row)
                }
            case "own": JournalOwnEntrySheet(model: model)
            case "settings": JournalCard { JournalReminderRow() }.padding(16)
            default:
                ScrollView { JournalDayCard(model: model, dayOffset: $offset).padding(16) }
                    .defaultScrollAnchor(.bottom)
                    .environment(\.journalStyle, ForgeJournalView.style(opacity: 1))
            }
        }
        .task {
            if part == "tidy", let store = await repo.storeHandle() {
                let asked = ["Took a cold plunge?", "Slept with a fan on?", "Had a long phone call?"]
                _ = try? await store.upsertJournal((1...4).flatMap { back in
                    asked.map { JournalEntry(day: JournalBookModel.day(offset: back), question: $0, answeredYes: back % 2 == 0, notes: nil) }
                }, deviceId: repo.deviceId)
            }
            await model.load(repo: repo, day: JournalBookModel.today)
            guard part == "tap" else { return }
            for row in (model.page?.rows ?? []).filter({ model.entries[$0.id]?.isFeeling == false }).prefix(10) {
                model.answer(row.id, yes: true)
            }
        }
    }
}
#endif
