import SwiftUI
import StrandDesign

// Analysis migration required: no. A page that removes everything on request; no derived value changes.

#if os(iOS)
/// "Delete everything on this iPhone" (package E, decision 4 of 2026-12-17), from Your data. The first step names
/// what goes and what stays and offers the export and a backup first; the second is a confirmation that says it
/// cannot be undone. Then NOOP closes, and the next start erases everything (`FullErase`) and shows setup. The
/// Android twin is the delete row on `YourDataPage`.
struct DeleteEverythingView: View {
    @State private var confirm = false
    @State private var failed = false

    var body: some View {
        ScreenScaffold(title: "Delete everything",
                       subtitle: "Removes all of NOOP's data from \(Platform.deviceNounPhrase). NOOP starts again with setup.") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                SettingsListGroup(title: "What goes") {
                    line("waveform.path.ecg", Text("All strap data"),
                         Text("Every night, day, workout and heart rate reading NOOP received or worked out."))
                    line("square.and.pencil", Text("Everything you logged"),
                         Text("Journal, food, weight, lab values, goals and imports."))
                    line("sparkles", Text("The coach"),
                         Text("Conversations, what it remembers and the keys you entered."))
                    line("gearshape", Text("Settings"),
                         Text("Your profile, alarms, reminders, layout and every other choice."))
                }
                SettingsListGroup(title: "What stays") {
                    line("folder", Text("Backups in NOOP's folder in Files"),
                         Text("Delete them in the Files app if you want them gone too."))
                    line("heart.text.square", Text("What NOOP wrote into Apple Health"),
                         Text("It belongs to Health now. Delete it in the Health app."))
                }
                SettingsListGroup(title: "Before you delete",
                                  note: Text("Once deleted, nothing can bring it back except a backup you made.")) {
                    NavigationLink(destination: ExportEverythingView()) {
                        SettingsLinkLabel(icon: SettingsIcon("doc.zipper"), title: Text("Export everything first"),
                                          info: Text("Every kind of record as a file you can open."))
                    }
                    .buttonStyle(.plain)
                    NavigationLink(destination: BackupSyncView()) {
                        // Water by topic, which the export above holds; cyan is free.
                        SettingsLinkLabel(icon: SettingsIcon("externaldrive", hue: .cyan), title: Text("Make a backup first"),
                                          info: Text("A file you can restore on this or another phone."))
                    }
                    .buttonStyle(.plain)
                }
                NoopButton("Delete everything", systemImage: "trash", kind: .destructive, fullWidth: true) {
                    confirm = true
                }
            }
        }
        .alert("Delete everything on \(Platform.deviceNounPhrase)?", isPresented: $confirm) {
            Button("Delete and close NOOP", role: .destructive) { deleteNow() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All strap data, logs, the coach and your settings are deleted. This cannot be undone. NOOP closes; when you open it again, it starts with setup.")
        }
        .alert("Couldn't start the deletion", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Nothing was deleted. Try again.")
        }
    }

    private func deleteNow() {
        guard FullErase.schedule() else { failed = true; return }
        AppRestart.now()
    }

    private func line(_ symbol: String, _ title: Text, _ detail: Text) -> some View {
        HStack(alignment: .top, spacing: SettingsListMetrics.gap) {
            SettingsTile(icon: SettingsIcon(symbol))
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.system(.body))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                detail
                    .settingsCaption()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
