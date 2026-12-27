import SwiftUI
import StrandCore
import StrandDesign

/// When the journal asks by itself and its daily reminder, the same on the journal page and in Settings.
struct JournalReminderRow: View {
    @State private var isOn = JournalReminder.isEnabled
    @State private var denied = false
    @State private var time = Self.date(minutes: JournalReminder.minutes)
<<<<<<< HEAD
    @ObservedObject private var moments = JournalMomentStore.shared
=======
    @AppStorage(JournalMorning.enabledKey) private var morning = false
>>>>>>> v13.2.0-dx

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            #if os(iOS)
            Text("Ask me when I open the app")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
            asks("Morning", .morning)
            asks("Afternoon", .afternoon)
            asks("After a workout", .workout)
            asks("Before bed", .evening)
            Divider()
            #endif
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                isOn = on
                Task {
                    let outcome = await JournalReminder.setEnabled(on)
                    isOn = outcome == .scheduled
                    denied = outcome == .denied
                }
            })) {
                Text("Daily reminder")
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .appleInspiredTint("settings.controls")
            if isOn {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .onChangeCompat(of: time) { new in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
                        JournalReminder.minutes = (parts.hour ?? 21) * 60 + (parts.minute ?? 0)
                        JournalReminder.refresh()
                    }
            }
            if denied {
                Text("Notifications are turned off for NOOP in system settings, so a reminder would never arrive. Nothing was scheduled.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.statusWarningForeground)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Only on days without a journal entry.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        }
        // Settings and the journal page both show this switch; whichever opens later reads the stored state.
        .onAppear {
            isOn = JournalReminder.isEnabled
            time = Self.date(minutes: JournalReminder.minutes)
        }
    }

    #if os(iOS)
    private func asks(_ title: LocalizedStringKey, _ slot: JournalMoment.Slot) -> some View {
        Toggle(isOn: Binding(get: { !moments.memory.stopped.contains(slot) },
                             set: { on in moments.update { $0.setStopped(slot, !on) } })) {
            Text(title)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .toggleStyle(.switch)
        .appleInspiredTint("settings.controls")
    }
    #endif

    private static func date(minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }
}
