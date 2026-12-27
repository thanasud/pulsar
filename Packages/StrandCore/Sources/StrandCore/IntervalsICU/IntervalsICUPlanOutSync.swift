import Foundation
import StrandImport
import StrandTraining
import WhoopStore

// Sending the followed plan to the wearer's intervals.icu calendar (training overhaul S5.1): what would go, the send
// itself with the removals, and taking everything off again. `IntervalsICUPlanOut` decides, this carries.
//
// The switch (`IntervalsICUSettings.sendsPlannedSessions`) is only ever set by the wearer pressing Send under the
// preview, so nothing reaches the calendar before they saw it once. After that the automatic runs keep it up to date.
//
// Analysis migration required: no.

/// What the plan is read with: the host's thresholds and the session names in the wearer's language.
public struct IntervalsICUPlanOutInput: Sendable {
    public var profile: AthleteProfile?
    public var name: @Sendable (StudioSession) -> String
    public var populationMaxHeartRate: Double?

    public init(profile: AthleteProfile?, populationMaxHeartRate: Double? = nil,
                name: @escaping @Sendable (StudioSession) -> String) {
        self.profile = profile; self.populationMaxHeartRate = populationMaxHeartRate; self.name = name
    }
}

public struct IntervalsICUPlanOutResult: Codable, Equatable, Sendable {
    public var sent = 0
    public var removed = 0
    public init(sent: Int = 0, removed: Int = 0) { self.sent = sent; self.removed = removed }
}

/// A send as the wearer sees it before pressing Send.
public struct IntervalsICUPlanOutPreview: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var day: String
        public var name: String
        public var minutes: Int
        /// An endurance session whose steps could not be written, so no device can guide it.
        public var stepsMissing: Bool
    }
    public var rows: [Row]
    /// Entries of Forge's that are no longer in the plan and will be taken off.
    public var removing: Int
    /// Sessions that are on the calendar as they are.
    public var unchanged: Int

    public init(_ changes: IntervalsICUPlanOut.Changes) {
        rows = changes.send.map {
            Row(id: $0.uid, day: $0.day, name: $0.name, minutes: $0.seconds / 60,
                stepsMissing: changes.withoutSteps[$0.uid] != nil)
        }.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
        removing = changes.remove.count
        unchanged = changes.unchanged
    }

    /// Nothing to send and nothing there yet: no plan is followed, or it has no session in the next two weeks.
    public var isEmpty: Bool { rows.isEmpty && removing == 0 && unchanged == 0 }
}

extension IntervalsICUSync {
    public func previewPlanOut(_ input: IntervalsICUPlanOutInput) async throws -> IntervalsICUPlanOutPreview {
        IntervalsICUPlanOutPreview(try await planOutChanges(input))
    }

    /// What a send would do now, as if the switch were already on. Reads only.
    public func planOutChanges(_ input: IntervalsICUPlanOutInput) async throws -> IntervalsICUPlanOut.Changes {
        var on = settings
        on.sendsPlannedSessions = true
        return try await planOutChanges(input, settings: on)
    }

    /// Sends what is new or changed and takes off what left the plan; nil without the wearer's switch. A batch that
    /// went through is remembered before the next one, so a failure halfway sends nothing twice.
    @discardableResult
    public func sendPlan(_ input: IntervalsICUPlanOutInput) async throws -> IntervalsICUPlanOutResult? {
        guard settings.sendsPlannedSessions else { return nil }
        let context = try context(now: clock())
        let changes = try await planOutChanges(input, settings: settings)
        var result = IntervalsICUPlanOutResult()
        for start in stride(from: 0, to: changes.send.count, by: IntervalsICUPlanUpload.batchSize) {
            let batch = Array(changes.send[start..<min(start + IntervalsICUPlanUpload.batchSize, changes.send.count)])
            for request in IntervalsICUPlanUpload.requests(athleteID: context.credentials.athleteID, sessions: batch) {
                let answer = try IntervalsICUPlanUpload.parse(try await context.send(request))
                let links = IntervalsICUPlanOut.links(sent: batch.map(IntervalsICUPlanOut.Sent.init), answer: answer,
                                                      now: Int(clock().timeIntervalSince1970))
                for link in links {
                    try await reader.store.upsertIntervalsICULink(
                        kind: link.kind, localKey: link.localKey, remoteID: link.remoteID, day: link.day,
                        payloadHash: link.payloadHash, updatedAt: link.updatedAt)
                }
                result.sent += links.count
            }
        }
        result.removed = try await takeOff(changes.remove, context)
        return result
    }

    /// Takes every session Forge put on the calendar from today on off again, whatever the switch says: the wearer
    /// asked for it. Past days stay.
    @discardableResult
    public func clearPlan() async throws -> Int {
        let context = try context(now: clock())
        return try await takeOff(try await planOutRemovals(), context)
    }

    /// The sessions of Forge's still on the calendar from today on, by what was sent.
    public func planOutRemovals() async throws -> [IntervalsICUPlanOut.Removal] {
        IntervalsICUPlanOut.removals(today: IntervalsICUEvents.dayKey(clock()),
                                     ledger: try await reader.store.intervalsICULinks(kind: .planOut))
    }

    private func planOutChanges(_ input: IntervalsICUPlanOutInput,
                                settings: IntervalsICUSettings) async throws -> IntervalsICUPlanOut.Changes {
        // A failed read throws: an empty plan here would take every session off the calendar.
        let row = try await reader.store.studioPlans(status: .active).first
        let plan = row?.plan
        // The same for a plan this version cannot read (written by a newer one).
        if row != nil, plan == nil { throw IntervalsICUError.decode }
        let today = IntervalsICUEvents.dayKey(clock())
        var names: [String: String] = [:]
        if let plan, plan.totalWeeks > 0 {
            for week in 0..<plan.totalWeeks { for session in plan.week(week) { names[session.id] = input.name(session) } }
        }
        return IntervalsICUPlanOut.changes(
            plan: plan, today: today, settings: settings,
            ledger: try await reader.store.intervalsICULinks(kind: .planOut),
            profile: input.profile.map { plan?.setup.effectiveProfile($0) ?? $0 }, texts: names,
            populationMaxHeartRate: input.populationMaxHeartRate)
    }

    private func takeOff(_ removals: [IntervalsICUPlanOut.Removal], _ context: IntervalsICUContext) async throws -> Int {
        var count = 0
        for start in stride(from: 0, to: removals.count, by: IntervalsICUPlanUpload.batchSize) {
            let batch = removals[start..<min(start + IntervalsICUPlanUpload.batchSize, removals.count)]
            for request in IntervalsICUPlanUpload.deleteRequests(athleteID: context.credentials.athleteID,
                                                                 eventIDs: batch.map(\.eventID)) {
                _ = try await context.send(request)
            }
            for removal in batch { try await reader.store.deleteIntervalsICULink(kind: .planOut, localKey: removal.uid) }
            count += batch.count
        }
        return count
    }
}

/// How sending the plan last went, kept beside the four directions' status and forgotten with it.
extension IntervalsICUDirectionStatus {
    public static let planOutDefaultsKey = "intervalsICU.planOut.status"

    public func succeeded(count: Int, now: Int) -> IntervalsICUDirectionStatus {
        var all = IntervalsICUStatus(plan: self)
        all.recordSuccess(.plan, count: count, now: now)
        return all.plan
    }

    public func failed(_ error: IntervalsICUError, now: Int) -> IntervalsICUDirectionStatus {
        var all = IntervalsICUStatus(plan: self)
        all.recordFailure(.plan, error: error, now: now)
        return all.plan
    }

    public static func loadPlanOut(_ defaults: UserDefaults = .standard) -> IntervalsICUDirectionStatus {
        defaults.data(forKey: planOutDefaultsKey)
            .flatMap { try? JSONDecoder().decode(IntervalsICUDirectionStatus.self, from: $0) } ?? .init()
    }

    public func savePlanOut(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.planOutDefaultsKey)
    }
}
