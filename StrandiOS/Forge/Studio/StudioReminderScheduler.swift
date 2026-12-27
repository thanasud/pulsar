#if os(iOS)
import Foundation
import WhoopStore
@preconcurrency import UserNotifications
import StrandCore
import StrandTraining

/// Notes before planned Studio sessions (round-2 plan A.7). Which notes the coming days hold is the core's
/// (`StudioReminders.plan`); this file words and delivers them. Off by default like every notification in the project,
/// a device setting rather than part of the backup (notification permission belongs to the device), and switched on only
/// with permission. The next seven days are planned again on launch, after every change to the plan and from the
/// reminder sheet, so a moved, answered or removed session never keeps a stale note.
@MainActor
enum StudioReminderScheduler {
    static let key = "studio.reminders"
    static let window = 7

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Turns the notes on or off. On asks for permission first and stays off when it is refused.
    static func set(on: Bool) async -> Bool {
        guard on else {
            UserDefaults.standard.set(false, forKey: key)
            await removeAll()
            return true
        }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        let status = await center.notificationSettings().authorizationStatus
        let allowed = granted || status == .authorized || status == .provisional
        UserDefaults.standard.set(allowed, forKey: key)
        return allowed
    }

    /// Plans the coming days' notes from the store; removes them all while the switch is off.
    static func replan(repo: Repository, now: Date = .now) async {
        await removeAll()
        guard isOn, let store = await repo.storeHandle(),
              let plan = ((try? await store.studioPlans()) ?? []).first(where: { $0.status == .active })?.plan
        else { return }
        let today = Repository.localDayKey(now)
        let rows = (try? await store.plannedDays(from: today, to: StudioDay.add(today, window), source: .studio)) ?? []
        let profile = await AthleteModelPass.latest(store: store)
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        let notes = StudioReminders.plan(rows: rows, plan: plan, profile: profile, today: today, days: window,
                                         nowMinute: (c.hour ?? 0) * 60 + (c.minute ?? 0))
        for note in notes {
<<<<<<< HEAD
            guard let day = WeightSeries.date(forDay: note.day) else { continue }
            let content = UNMutableNotificationContent()
            content.title = title(note)
            content.body = body(note)
            content.sound = .default
            // Read back through the device's own calendar: a trigger reads its year in it, so 2026 never rang on a
            // Buddhist-calendar iPhone.
            var when = Calendar.current.dateComponents([.year, .month, .day], from: day)
            when.hour = note.minute / 60
            when.minute = note.minute % 60
            try? await center.add(UNNotificationRequest(
=======
            let parts = DayKeyNumbers.of(note.day)
            guard parts.count == 3 else { continue }
            let when = DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                      hour: note.minute / 60, minute: note.minute % 60)
            // The dial, a pause running then and the planned sessions' own switch (decision 3, `VoiceGate`).
            if let fire = Calendar.current.date(from: when), !VoiceGate.mayPlan(.trainingPlan, at: fire) { continue }
            let content = UNMutableNotificationContent()
            content.title = title(note)
            content.body = body(note)
            VoiceGate.dress(content, .trainingPlan, id: "plan.\(note.id)", planned: true)
            await add(UNNotificationRequest(
>>>>>>> v13.2.0-dx
                identifier: note.id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }

    static func title(_ note: StudioReminder) -> String {
        String(localized: "Today at \(clock(note.sessionMinute)): \(note.sessionTitle)")
    }

    static func body(_ note: StudioReminder) -> String {
        let length = note.minutes.map { String(localized: "\($0) min") } ?? note.sessionTitle
        guard let place = note.place else {
            return String(localized: "\(length). If today does not suit, you can move it in the plan.")
        }
        return String(localized: "\(length), \(PlanIntentText.place(place)). If today does not suit, you can move it in the plan.")
    }

    /// A minute of the day as the device writes times ("18:00", "6:00 PM").
    static func clock(_ minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Off the main actor, like `removeAll`: the centre answers from another process and may be slow.
    private nonisolated static func add(_ request: UNNotificationRequest) async {
        try? await UNUserNotificationCenter.current().add(request)
    }

    private nonisolated static func removeAll() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(StudioReminders.idPrefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }
}
#endif
