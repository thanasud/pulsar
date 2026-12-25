#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining

/// The reminder sheet of a Studio plan (round-2 plan A.7): the switch, a time for each training weekday, the place and
/// the if-then sentence the two make. The times and the place belong to the plan (`StudioIntention`); the switch to the
/// device. Nothing is sent before the switch is on and permission is given.
struct StudioRemindersSheet: View {
    @ObservedObject var studio: StudioController
    let plan: StudioPlan
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    @State private var on = StudioReminderScheduler.isOn
    @State private var denied = false
    @State private var times: [TrainingWeekday: Int] = [:]
    @State private var place: PlanIntent.Place?
    @State private var saving = false
    @State private var saveFailed = false

    /// The weekdays the plan's current week trains on.
    private var weekdays: [TrainingWeekday] {
        StudioRemindersLogic.weekdays(plan, currentWeek: studio.currentWeekIndex(of: plan))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(String(localized: "Remind me before planned sessions"), isOn: Binding(
                            get: { on }, set: { value in Task { await toggle(value) } }))
                            .font(ForgeFont.body)
                            .tint(ForgeColor.trainingAccent)
                        Text(String(localized: "One quiet note on days with a session, at the time you name. Nothing on rest days, nothing if you skip."))
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if denied {
                            Label(String(localized: "Notifications are off for NOOP. Turn them on in the iPhone settings to get these reminders."),
                                  systemImage: "bell.slash")
                                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .forgeCard()
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(weekdays.enumerated()), id: \.element) { index, weekday in
                            if index > 0 { Divider().padding(.leading, 16) }
                            DatePicker(StudioWeekdayText.name(weekday), selection: Binding(
                                get: { Self.date(times[weekday] ?? 18 * 60) },
                                set: { times[weekday] = Self.minutes($0) }), displayedComponents: .hourAndMinute)
                                .font(ForgeFont.body)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                        }
                    }
                    .padding(.vertical, 8)
                    .forgeCard(padding: 0)
                    VStack(alignment: .leading, spacing: 12) {
                        Picker(String(localized: "Where"), selection: $place) {
                            ForEach(PlanIntent.Place.allCases, id: \.self) { p in
                                Text(PlanIntentText.place(p)).tag(Optional(p))
                            }
                        }
                        .pickerStyle(.segmented)
                        if let sentence {
                            Text(sentence)
                                .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(PlanIntentText.ifThenNote)
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .forgeCard()
                    if saveFailed { SaveFailedNote() }
                }
                .padding(16)
            }
            .background(ForgeColor.canvas.ignoresSafeArea())
            .navigationTitle(String(localized: "Reminders"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) { Task { await save() } }.disabled(saving)
                }
            }
            .onAppear(perform: prefill)
        }
        .tint(ForgeColor.trainingAccent)
    }

    /// "When it is 18:00 on Monday, I train at the gym." for the first training weekday, once a place is chosen.
    private var sentence: String? {
        guard let place, let first = weekdays.first, let minute = times[first] else { return nil }
        let time = StudioReminderScheduler.clock(minute)
        let day = StudioWeekdayText.name(first)
        let where_ = PlanIntentText.place(place)
        return String(localized: "When it is \(time) on \(day), I train \(where_).")
    }

    private func prefill() {
        place = plan.intention?.place
        times.merge(StudioRemindersLogic.prefill(weekdays, plan: plan, profile: studio.profile)) { _, new in new }
    }

    private func toggle(_ value: Bool) async {
        let allowed = await StudioReminderScheduler.set(on: value)
        on = value && allowed
        denied = value && !allowed
    }

    private func save() async {
        saving = true
        saveFailed = false
        defer { saving = false }
        if let changed = StudioRemindersLogic.saving(plan, times: times, place: place) {
            guard await studio.update(changed, repo: repo) else { saveFailed = true; return }
            StrandHaptic.commit.play()
        }
        await StudioReminderScheduler.replan(repo: repo)
        dismiss()
    }

    private static func date(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    private static func minutes(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}
#endif
