#if os(iOS) && canImport(AlarmKit) && !targetEnvironment(macCatalyst)
import AlarmKit
import Foundation
import SwiftUI
#endif

/// Weekday to minute of day for the loud phone alarm. Weekday 1 is Sunday and 7 is Saturday.
/// PhoneAlarmPlan itself has no app types and no AlarmKit.
enum PhoneAlarmPlan {
    struct Ring: Equatable, Sendable {
        let weekday: Int
        let minute: Int
    }

    /// The ring for each chosen weekday (1...7). `delay` moves it later, past midnight into the next weekday, which is
    /// why the key stays the chosen day: Sunday 23:59 and Monday 07:00 both ring on a Monday.
    /// An empty `weekdays` set means all seven days. `minutes` outside 0..<1440 yields an empty plan.
    /// A bad weekday or a bad override is ignored.
    static func slots(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int], delay: Int) -> [Int: Ring] {
        guard (0..<1440).contains(minutes), (0..<1440).contains(delay) else { return [:] }
        let days = weekdays.isEmpty ? Set(1...7) : weekdays.filter { (1...7).contains($0) }
        var plan: [Int: Ring] = [:]
        for day in days {
            let own = overrides[day].flatMap { (0..<1440).contains($0) ? $0 : nil }
            let total = (own ?? minutes) + delay
            plan[day] = Ring(weekday: (day - 1 + total / 1440) % 7 + 1, minute: total % 1440)
        }
        return plan
    }
}

#if os(iOS) && canImport(AlarmKit) && !targetEnvironment(macCatalyst)
/// Fixed ids, one per weekday 1...7 (Sunday is 1). The same seven are always reused.
@available(iOS 26.1, *)
private enum PhoneAlarmID {
    static let byWeekday: [Int: UUID] = [
        1: UUID(uuidString: "B14A0001-7A6E-4B01-8A01-000000000001")!,
        2: UUID(uuidString: "B14A0002-7A6E-4B01-8A01-000000000002")!,
        3: UUID(uuidString: "B14A0003-7A6E-4B01-8A01-000000000003")!,
        4: UUID(uuidString: "B14A0004-7A6E-4B01-8A01-000000000004")!,
        5: UUID(uuidString: "B14A0005-7A6E-4B01-8A01-000000000005")!,
        6: UUID(uuidString: "B14A0006-7A6E-4B01-8A01-000000000006")!,
        7: UUID(uuidString: "B14A0007-7A6E-4B01-8A01-000000000007")!,
    ]
}

@available(iOS 26.1, *)
struct PhoneAlarmMetadata: AlarmMetadata, Codable, Hashable, Sendable {}

@available(iOS 26.1, *)
@MainActor
enum PhoneAlarm {
    enum ApplyResult: Equatable, Sendable {
        case scheduledAll
        case nothingScheduled(Reason)
        case superseded

        enum Reason: Equatable, Sendable {
            case notAuthorized
            case empty
            case failed
        }
    }

    private static var generation = 0
    private static var tail: Task<Void, Never> = Task {}

    /// Schedules one weekly alert per slot. An empty map cancels ours.
    static func apply(slots: [Int: PhoneAlarmPlan.Ring]) async -> ApplyResult {
        generation += 1
        let mine = generation
        let previous = tail
        let task = Task { @MainActor () -> ApplyResult in
            await previous.value
            guard mine == generation else { return .superseded }
            return await performApply(slots, mine: mine)
        }
        tail = Task { _ = await task.value }
        return await task.value
    }

    /// Cancels the seven fixed ids. A cancel error for one id is ignored.
    static func cancelAll() async {
        generation += 1
        let mine = generation
        let previous = tail
        let task = Task { @MainActor in
            await previous.value
            guard mine == generation else { return }
            for id in PhoneAlarmID.byWeekday.values {
                cancel(id)
            }
        }
        tail = Task { _ = await task.value }
        await task.value
    }

    /// The only call that asks for alarm permission.
    static func requestPermission() async -> Bool {
        do {
            return try await AlarmManager.shared.requestAuthorization() == .authorized
        } catch {
            return false
        }
    }

    /// Reads the current authorization. Does not ask.
    static var isAuthorized: Bool {
        AlarmManager.shared.authorizationState == .authorized
    }

    /// Stops any of our seven weekly alarms that is currently ringing (`.alerting`). Never cancels
    /// an alarm, never touches one that is not alerting, and does not wait for `tail`.
    @discardableResult
    static func stopRinging() -> Bool {
        guard isAuthorized else { return false }
        guard let current = try? AlarmManager.shared.alarms else { return false }
        let ours = Set(PhoneAlarmID.byWeekday.values)
        var stopped = false
        for alarm in current where ours.contains(alarm.id) && alarm.state == .alerting {
            do {
                try AlarmManager.shared.stop(id: alarm.id)
                stopped = true
            } catch {
                // One id failing to stop does not stop the others.
            }
        }
        return stopped
    }

    private static func performApply(_ slots: [Int: PhoneAlarmPlan.Ring], mine: Int) async -> ApplyResult {
        guard !slots.isEmpty else { return .nothingScheduled(.empty) }
        guard isAuthorized else { return .nothingScheduled(.notAuthorized) }
        guard let current = try? AlarmManager.shared.alarms else { return .nothingScheduled(.failed) }
        var failed = false
        for day in 1...7 {
            guard mine == generation else { return .superseded }
            guard let id = PhoneAlarmID.byWeekday[day] else { continue }
            let existing = current.first { $0.id == id }
            // An unchanged alarm is left alone, also while it rings. Only a new time, set by hand, replaces one.
            if let existing {
                if let ring = slots[day], scheduleMatches(existing, ring) { continue }
                cancel(id)
            }
            guard let ring = slots[day] else { continue }
            do { try await schedule(id: id, ring) } catch { failed = true }
        }
        guard mine == generation else { return .superseded }
        return failed ? .nothingScheduled(.failed) : .scheduledAll
    }

    private static func schedule(id: UUID, _ ring: PhoneAlarmPlan.Ring) async throws {
        guard let weekday = localeWeekday(ring.weekday) else { return }
        let relative = Alarm.Schedule.Relative(
            time: Alarm.Schedule.Relative.Time(hour: ring.minute / 60, minute: ring.minute % 60),
            repeats: .weekly([weekday]))
        let attributes = AlarmAttributes<PhoneAlarmMetadata>(
            presentation: AlarmPresentation(
                alert: AlarmPresentation.Alert(title: "Wake up")),
            tintColor: .white)
        let configuration = AlarmManager.AlarmConfiguration<PhoneAlarmMetadata>.alarm(
            schedule: .relative(relative),
            attributes: attributes)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    private static func scheduleMatches(_ alarm: Alarm, _ ring: PhoneAlarmPlan.Ring) -> Bool {
        guard let weekday = localeWeekday(ring.weekday) else { return false }
        guard alarm.countdownDuration == nil, case .relative(let relative) = alarm.schedule else { return false }
        guard relative.time.hour * 60 + relative.time.minute == ring.minute else { return false }
        guard case .weekly(let days) = relative.repeats else { return false }
        return days == [weekday]
    }

    private static func cancel(_ id: UUID) {
        do {
            try AlarmManager.shared.cancel(id: id)
        } catch {
            // One id failing to cancel does not stop the others.
        }
    }

    private static func localeWeekday(_ day: Int) -> Locale.Weekday? {
        switch day {
        case 1: return .sunday
        case 2: return .monday
        case 3: return .tuesday
        case 4: return .wednesday
        case 5: return .thursday
        case 6: return .friday
        case 7: return .saturday
        default: return nil
        }
    }
}
#endif
