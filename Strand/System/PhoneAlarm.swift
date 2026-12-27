#if os(iOS) && canImport(AlarmKit) && !targetEnvironment(macCatalyst)
import AlarmKit
import Foundation
import SwiftUI
#endif

/// Weekday to minute of day for the loud phone alarm. Weekday 1 is Sunday and 7 is Saturday.
/// PhoneAlarmPlan itself has no app types and no AlarmKit.
enum PhoneAlarmPlan {
    /// Each key is the weekday the alarm rings (1...7). Each value is the minute of that day (0..<1440).
    /// An empty `weekdays` set means all seven days. `minutes` outside 0..<1440 yields an empty plan.
    /// A bad weekday or a bad override is ignored. `delay` moves the ring later. Past midnight, the weekday moves too.
    static func slots(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int], delay: Int) -> [Int: Int] {
        guard (0..<1440).contains(minutes), delay >= 0 else { return [:] }
        let valid = weekdays.filter { (1...7).contains($0) }
        if !weekdays.isEmpty && valid.isEmpty { return [:] }
        let cleanOverrides = overrides.filter { (1...7).contains($0.key) && (0..<1440).contains($0.value) }
        let days = weekdays.isEmpty ? Array(1...7) : valid.sorted()
        var plan: [Int: Int] = [:]
        for day in days {
            let base = cleanOverrides[day] ?? minutes
            let (total, overflowed) = base.addingReportingOverflow(delay)
            if overflowed { return [:] }
            let dayShift = total / 1440
            let minuteOfDay = total % 1440
            let ringDay = ((day - 1 + dayShift) % 7) + 1
            // One minute per weekday. Two source days can land on the same day after midnight. Keep the earlier ring.
            if let existing = plan[ringDay], existing <= minuteOfDay { continue }
            plan[ringDay] = minuteOfDay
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
    static func apply(slots: [Int: Int]) async -> ApplyResult {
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

    /// Cancels the seven fixed ids. A cancel error for one id is ignored. `keepRinging` leaves one alone that is
    /// waking the wearer right now, for a re-arm that failed rather than an alarm they switched off.
    static func cancelAll(keepRinging: Bool = false) async {
        generation += 1
        let mine = generation
        let previous = tail
        let task = Task { @MainActor in
            await previous.value
            guard mine == generation else { return }
            let ringing = keepRinging
                ? Set(((try? AlarmManager.shared.alarms) ?? []).filter { $0.state == .alerting }.map(\.id)) : []
            for id in PhoneAlarmID.byWeekday.values where !ringing.contains(id) {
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

    private static func performApply(_ slots: [Int: Int], mine: Int) async -> ApplyResult {
        guard mine == generation else { return .superseded }
        let clean = slots.filter { (1...7).contains($0.key) && (0..<1440).contains($0.value) }
        if !clean.isEmpty && !isAuthorized { return .nothingScheduled(.notAuthorized) }
        let current: [Alarm]
        do {
            current = try AlarmManager.shared.alarms
        } catch {
            if clean.isEmpty {
                for id in PhoneAlarmID.byWeekday.values { cancel(id) }
                return .nothingScheduled(.empty)
            }
            return .nothingScheduled(.failed)
        }
        guard mine == generation else { return .superseded }
        if clean.isEmpty {
            for id in PhoneAlarmID.byWeekday.values where current.contains(where: { $0.id == id }) {
                guard mine == generation else { return .superseded }
                cancel(id)
            }
            return .nothingScheduled(.empty)
        }

        var failed = false
        for day in 1...7 {
            guard mine == generation else { return .superseded }
            guard let id = PhoneAlarmID.byWeekday[day] else { continue }
            let existing = current.first { $0.id == id }
            guard let minuteOfDay = clean[day] else {
                if existing != nil { cancel(id) }
                continue
            }
            let hour = minuteOfDay / 60
            let minute = minuteOfDay % 60
            if let existing {
                // A ring in progress stays until its weekday leaves the plan.
                if existing.state == .alerting { continue }
                if scheduleMatches(existing, hour: hour, minute: minute, day: day) { continue }
            }
            switch lookup(id) {
            case .found(let fresh) where fresh.state == .alerting:
                continue
            case .found(let fresh) where scheduleMatches(fresh, hour: hour, minute: minute, day: day):
                continue
            case .unavailable:
                failed = true
                continue
            case .found:
                cancel(id)
            case .absent:
                break
            }
            do {
                try await schedule(id: id, hour: hour, minute: minute, day: day)
            } catch {
                failed = true
            }
        }
        guard mine == generation else { return .superseded }
        return failed ? .nothingScheduled(.failed) : .scheduledAll
    }

    private static func schedule(id: UUID, hour: Int, minute: Int, day: Int) async throws {
        guard let weekday = localeWeekday(day) else { return }
        let relative = Alarm.Schedule.Relative(
            time: Alarm.Schedule.Relative.Time(hour: hour, minute: minute),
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

    private static func scheduleMatches(_ alarm: Alarm, hour: Int, minute: Int, day: Int) -> Bool {
        guard let weekday = localeWeekday(day) else { return false }
        guard alarm.countdownDuration == nil, case .relative(let relative) = alarm.schedule else { return false }
        guard relative.time.hour == hour, relative.time.minute == minute else { return false }
        guard case .weekly(let days) = relative.repeats else { return false }
        return days == [weekday]
    }

    private enum Lookup {
        case found(Alarm)
        case absent
        case unavailable
    }

    private static func lookup(_ id: UUID) -> Lookup {
        let alarms: [Alarm]
        do {
            alarms = try AlarmManager.shared.alarms
        } catch {
            return .unavailable
        }
        if let alarm = alarms.first(where: { $0.id == id }) { return .found(alarm) }
        return .absent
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
