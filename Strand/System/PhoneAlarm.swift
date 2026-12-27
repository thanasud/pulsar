/// Weekday to minute of day for the loud phone alarm. Weekday 1 is Sunday and 7 is Saturday.
/// No app types and no AlarmKit, so this file typechecks alone with the iPhoneOS SDK.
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
