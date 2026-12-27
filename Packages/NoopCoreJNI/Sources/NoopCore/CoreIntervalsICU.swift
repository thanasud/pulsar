import Foundation
import StrandAnalytics
import StrandCore
import StrandImport
import WhoopStore

/// The `intervalsICU.*` ops: the intervals.icu lane on Android, from the same `IntervalsICUSync` the iPhone runs
/// (docs/fork/intervals-icu/PLAN.md). The HTTP goes out from the core through `IntervalsICUURLSessionTransport`, as
/// Hevy's does through `CoreHevyClient`; Kotlin carries no request.
///
/// What Kotlin keeps and passes in, as Hevy's lane does: the API key from its encrypted store (`key`, never stored or
/// logged by the core), the settings and the status as JSON objects in its own SharedPreferences (`settings`,
/// `status`). An op that changes the status answers the new one under `status` and the directions it recorded under
/// `touched`, for Kotlin to merge into what it stores by direction (another op may have stored another meanwhile).
/// Common arguments: `athleteId` (falls back to `settings.athleteID`), `key`, `settings`, `status`,
/// `suppressedWakeDays` (wake days of deleted nights), `pounds` (preview weight in lb), `now` (unix seconds, tests),
/// `maxHR` and `zoneBpmEdges` (the wearer's zones, which the plan's heart-rate targets are read against; without
/// them a planned workout with a heart-rate target is listed, not guided). Reference: docs/fork/intervals-icu/FACADE.md.
///
/// Analysis migration required: no.
actor CoreIntervalsICU {
    static let shared = CoreIntervalsICU()
    /// The kept intervals.icu plan, one copy for the plan run and the interval start sheet (`intervals.list`).
    /// Android sets HOME to the app's own directory, as for `CoreProject.cacheDirectory`.
    static let planCache = IntervalsICUPlanCache.shared(
        directory: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("IntervalsICU", isDirectory: true))

    /// The wearer's zones from `maxHR` and `zoneBpmEdges` (six edges), nil when neither is passed.
    static func zones(_ args: [String: Any]) -> HRZoneSet? {
        let maxHR = (args["maxHR"] as? NSNumber)?.doubleValue
        let edges = (args["zoneBpmEdges"] as? [NSNumber])?.map(\.doubleValue)
        guard maxHR != nil || edges != nil else { return nil }
        let max = maxHR ?? Double(StrainScorer.defaultMaxHR())
        return edges.map { HRZones.zones(bpmEdges: $0, maxHR: max) } ?? HRZones.zones(maxHR: max)
    }
    /// One send at a time, so two taps cannot put the same day on the wire twice.
    private var busy = false

    /// False while another send is in flight; the caller answers `{"error":"busy"}` then.
    func begin() -> Bool {
        guard !busy else { return false }
        busy = true
        return true
    }

    func end() { busy = false }
}

extension CoreCall {
    /// Nil when `op` is not an intervals.icu op, so `perform` asks the next group.
    static func performIntervalsICU(_ op: String, _ args: [String: Any], store: WhoopStore,
                                    reader: StoreReader) async -> String? {
        guard op.hasPrefix("intervalsICU.") else { return nil }
        let settings = icuDecode(IntervalsICUSettings.self, args["settings"]) ?? IntervalsICUSettings()
        let status = icuDecode(IntervalsICUStatus.self, args["status"]) ?? IntervalsICUStatus()
        let now = (args["now"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()

        func makeSync() -> IntervalsICUSync {
            let athlete = (args["athleteId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? settings.athleteID
            let key = args["key"] as? String ?? ""
            let credentials = IntervalsICUCredentials(athleteID: athlete, apiKey: key)
            return IntervalsICUSync.standard(
                transport: IntervalsICUURLSessionTransport(credentials: credentials), credentials: credentials,
                reader: reader, settings: settings, status: status, planCache: CoreIntervalsICU.planCache,
                zones: CoreIntervalsICU.zones(args),
                suppressedSleepWakeDays: Set(args["suppressedWakeDays"] as? [String] ?? []), clock: { now })
        }
        /// The Forge workout id: `workoutId`, or the one `source`, `startTs` and `sport` of a workout row make.
        func workoutID() -> String? {
            if let id = args["workoutId"] as? String, !id.isEmpty { return id }
            guard let source = args["source"] as? String, let start = (args["startTs"] as? NSNumber)?.intValue,
                  let sport = args["sport"] as? String else { return nil }
            return IntervalsICUWorkoutExport.stableID(for: WorkoutRow(
                startTs: start, endTs: start, sport: sport, source: source, durationS: nil, energyKcal: nil, avgHr: nil,
                maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil))
        }
        /// The days asked for: `days`, or the `count` days ending today (two by default, seven for "last 7 days").
        func days() -> [String] {
            if let days = args["days"] as? [String], !days.isEmpty {
                return Array(days.filter { StoreReader.localDay(fromKey: $0) != nil }.prefix(31))
            }
            let count = min(max((args["count"] as? NSNumber)?.intValue ?? 2, 1), 31)
            return IntervalsICUWellnessBuilder.recentDays(count: count, today: IntervalsICUWellnessBuilder.dayKey(now))
        }
        /// The status after `sync`'s runs and the directions they recorded.
        func statusFields(_ sync: IntervalsICUSync) async -> [String: Any] {
            ["status": icuJSON(await sync.status),
             "touched": await sync.touchedDirections.map(\.rawValue).sorted()]
        }
        func failure(_ error: Error, _ sync: IntervalsICUSync) async -> String {
            let code = (error as? IntervalsICUError)?.rawValue ?? (error is CancellationError ? "cancelled" : "network")
            let fields: [String: Any] = ["error": code]
            return icuObject(fields.merging(await statusFields(sync)) { first, _ in first })
        }

        func planOutInput() async -> IntervalsICUPlanOutInput {
            IntervalsICUPlanOutInput(profile: await AthleteModelPass.latest(store: store),
                                     populationMaxHeartRate: (args["populationMaxHR"] as? NSNumber)?.doubleValue) {
                StudioSessionText.title($0)
            }
        }
        /// One send to the calendar or one clearing of it, with the status after it.
        func sendPlan(_ sync: IntervalsICUSync, clear: Bool) async -> [String: Any] {
            let before = icuDecode(IntervalsICUDirectionStatus.self, args["planOutStatus"]) ?? .init()
            let at = Int(now.timeIntervalSince1970)
            do {
                let result: IntervalsICUPlanOutResult?
                if clear { result = .init(removed: try await sync.clearPlan()) }
                else { result = try await sync.sendPlan(await planOutInput()) }
                guard let result else { return ["ran": false] }
                return ["ran": true, "sent": result.sent, "removed": result.removed,
                        "planOutStatus": icuJSON(before.succeeded(count: result.sent + result.removed, now: at))]
            } catch {
                let failure = error as? IntervalsICUError
                var out: [String: Any] = ["ran": true, "error": failure?.rawValue ?? "storeUnavailable"]
                if let failure { out["planOutStatus"] = icuJSON(before.failed(failure, now: at)) }
                return out
            }
        }

        switch op {
        case "intervalsICU.settings.read":
            // The stored settings with every switch spelled out and its default filled in.
            return CoreRead.json(settings.normalized)

        case "intervalsICU.settings.write":
            // One change to the passed settings: `athleteId`, `direction` with `enabled` or `mode`, `field` with `on`,
            // `sendsPlannedSessions`.
            // Answers the normalized settings to store, or an error for a change it does not know.
            var changed = settings
            if let athlete = args["athleteId"] as? String {
                // Another account has its own calendar, so the wearer decides again.
                if athlete != changed.athleteID { changed.sendsPlannedSessions = false }
                changed.athleteID = athlete
            }
            if let raw = args["direction"] as? String {
                guard let direction = IntervalsICUDirection(rawValue: raw) else { return #"{"error":"unknownDirection"}"# }
                if let on = args["enabled"] as? Bool { changed.setEnabled(on, direction) }
                if let raw = args["mode"] as? String {
                    guard let mode = IntervalsICUMode(rawValue: raw) else { return #"{"error":"unknownMode"}"# }
                    changed.setMode(mode, direction)
                }
            }
            if let raw = args["field"] as? String {
                guard let field = IntervalsICUWellnessField(rawValue: raw), let on = args["on"] as? Bool
                else { return #"{"error":"unknownField"}"# }
                changed.setOn(on, field)
            }
            if let on = args["sendsPlannedSessions"] as? Bool { changed.sendsPlannedSessions = on }
            return CoreRead.json(changed.normalized)

        case "intervalsICU.status.read":
            // The status, and which directions have failed long enough for the inbox (three days).
            let at = Int(now.timeIntervalSince1970)
            let inbox = IntervalsICUDirection.allCases.filter { status.needsInbox($0, now: at) }.map(\.rawValue)
            return icuObject(["status": icuJSON(status), "inbox": inbox])

        case "intervalsICU.test":
            do {
                let athlete = try await makeSync().testConnection()
                return icuObject(["ok": true, "athleteId": athlete.id.map { $0 as Any } ?? NSNull(),
                                  "name": athlete.name.map { $0 as Any } ?? NSNull()])
            } catch { return icuObject(["error": (error as? IntervalsICUError)?.rawValue ?? "network"]) }

        case "intervalsICU.calendar.preview":
            // The planned sessions a send would put on the calendar, as if the wearer's switch were on: `rows`
            // `[{id, day, name, minutes, stepsMissing}]`, `removing`, `unchanged`, `empty`, and `left` (entries of
            // Forge's still there from today on). `populationMaxHR` as for a file.
            do {
                let sync = makeSync()
                let preview = try await sync.previewPlanOut(await planOutInput())
                var out = icuJSON(preview) as? [String: Any] ?? [:]
                out["empty"] = preview.isEmpty
                out["left"] = try await sync.planOutRemovals().count
                return icuObject(out)
            } catch { return icuObject(["error": (error as? IntervalsICUError)?.rawValue ?? "storeUnavailable"]) }

        case "intervalsICU.calendar.send", "intervalsICU.calendar.clear":
            // Sends what is new or changed and takes off what left the plan (`ran` false without
            // `settings.sendsPlannedSessions`), or takes every entry from today on off. `planOutStatus` goes in and
            // comes back for Kotlin to store.
            guard await CoreIntervalsICU.shared.begin() else { return #"{"error":"busy"}"# }
            let answer = await sendPlan(makeSync(), clear: op.hasSuffix("clear"))
            await CoreIntervalsICU.shared.end()
            return icuObject(answer)

        case "intervalsICU.preview":
            let preview = await makeSync().previewWellness(days: days(), pounds: args["pounds"] as? Bool ?? false)
            return icuObject(["days": icuJSON(preview)])

        case "intervalsICU.sendWellness":
            guard await CoreIntervalsICU.shared.begin() else { return #"{"error":"busy"}"# }
            let sync = makeSync()
            let answer: String
            do {
                let result = try await sync.sendWellness(days: days())
                answer = icuObject(["result": icuJSON(result)].merging(await statusFields(sync)) { first, _ in first })
            } catch { answer = await failure(error, sync) }
            await CoreIntervalsICU.shared.end()
            return answer

        case "intervalsICU.automaticRun":
            // Kotlin calls this after the core's daily analysis run finished (the core has no signal of its own).
            // Wellness, then every other direction that is on and automatic. `ran`/`result` are the wellness send,
            // `counts`/`errors` by direction, `stoppedBy` a wrong key or a back-off that stopped the rest.
            guard await CoreIntervalsICU.shared.begin() else { return #"{"error":"busy"}"# }
            let sync = makeSync()
            let result = await sync.automaticRun(now: now)
            var answer: [String: Any] = [
                "ran": result.wellness != nil, "result": result.wellness.map { icuJSON($0) } ?? NSNull(),
                "counts": result.counts, "errors": result.errors,
                "stoppedBy": result.stoppedBy.map { $0 as Any } ?? NSNull()]
            answer.merge(await statusFields(sync)) { first, _ in first }
            if result.stoppedBy == IntervalsICUError.unauthorized.rawValue { answer["error"] = result.stoppedBy }
            // The planned sessions last, once the wearer has sent them the first time.
            if result.stoppedBy == nil, settings.sendsPlannedSessions {
                answer["calendar"] = await sendPlan(sync, clear: false)
            }
            await CoreIntervalsICU.shared.end()
            return icuObject(answer)

        case "intervalsICU.run":
            // One direction now: `direction`, `automatic` (an automatic call does nothing for a direction set to the
            // button). Wellness sends `days`/`count` (the last two days by default). `count` is null when the
            // direction did not run (switched off, or automatic against the button).
            guard let direction = IntervalsICUDirection(rawValue: args["direction"] as? String ?? "") else {
                return #"{"error":"unknownDirection"}"#
            }
            let automatic = args["automatic"] as? Bool ?? false
            guard await CoreIntervalsICU.shared.begin() else { return #"{"error":"busy"}"# }
            let sync = makeSync()
            let answer: String
            do {
                var out: [String: Any] = [:]
                if direction == .wellness {
                    let result = automatic ? try await sync.automaticMorningRun(now: now)
                        : (settings.isEnabled(.wellness) ? try await sync.sendWellness(days: days()) : nil)
                    out["count"] = result.map { $0.sentDays.count as Any } ?? NSNull()
                    out["result"] = result.map { icuJSON($0) } ?? NSNull()
                } else {
                    let count = try await sync.run(direction, automatic: automatic)
                    out["count"] = count.map { $0 as Any } ?? NSNull()
                    out["summary"] = await sync.lastSummaries[direction].map(icuSummary) ?? NSNull()
                }
                out.merge(await statusFields(sync)) { first, _ in first }
                answer = icuObject(out)
            } catch { answer = await failure(error, sync) }
            await CoreIntervalsICU.shared.end()
            return answer

        case "intervalsICU.uploadWorkout":
            // The per-workout button: `workoutId` (or `source`, `startTs`, `sport` of the row). `outcome` is `sent`
            // (with `remoteId`), `alreadySent` or `refused` (with `reason`, an `IntervalsICUWorkoutExport.Refusal`).
            guard let id = workoutID() else { return #"{"error":"unknownWorkout"}"# }
            guard await CoreIntervalsICU.shared.begin() else { return #"{"error":"busy"}"# }
            let sync = makeSync()
            let answer: String
            do {
                var out: [String: Any] = ["workoutId": id]
                switch try await sync.uploadWorkout(id: id) {
                case .sent(let remoteID): out["outcome"] = "sent"; out["remoteId"] = remoteID
                case .alreadySent: out["outcome"] = "alreadySent"
                case .refused(let reason): out["outcome"] = "refused"; out["reason"] = reason.rawValue
                }
                out.merge(await statusFields(sync)) { first, _ in first }
                answer = icuObject(out)
            } catch { answer = await failure(error, sync) }
            await CoreIntervalsICU.shared.end()
            return answer

        case "intervalsICU.workoutState":
            // The button's state: `sent` (with `sentAt` unix seconds and `remoteId`), `notSent`, or `unavailable`
            // (with `reason`: notFound, fromIntervals, noTimeWindow), which hides the button.
            guard let id = workoutID() else { return #"{"error":"unknownWorkout"}"# }
            var out: [String: Any] = ["workoutId": id]
            switch await makeSync().workoutUploadState(id: id) {
            case .sent(let at, let remoteID): out["state"] = "sent"; out["sentAt"] = at; out["remoteId"] = remoteID
            case .notSent: out["state"] = "notSent"
            case .unavailable(let reason): out["state"] = "unavailable"; out["reason"] = reason.rawValue
            }
            return icuObject(out)

        case "intervalsICU.plan":
            // The kept plan from today on (offline; `intervalsICU.run` with `direction: plan` fetches it), read
            // against the passed zones, and what the last activities download did (from the passed status).
            let snapshot = await CoreIntervalsICU.planCache.snapshot()
            let items = await IntervalsICUPlan.cachedPlan(cache: CoreIntervalsICU.planCache, today: now,
                                                          zones: CoreIntervalsICU.zones(args))
            let download = status.download
            return icuObject([
                "fetchedAt": snapshot.map { Int($0.fetchedAt.timeIntervalSince1970) as Any } ?? NSNull(),
                "items": items.map { item -> [String: Any] in
                    ["id": item.id, "day": item.day, "name": item.name.map { $0 as Any } ?? NSNull(),
                     "sport": item.sport.map { $0 as Any } ?? NSNull(),
                     "description": item.description.map { $0 as Any } ?? NSNull(),
                     "plannedSeconds": item.plannedSeconds.map { $0 as Any } ?? NSNull(),
                     "guided": item.template != nil,
                     "reason": item.notGuidedReason.map { $0.rawValue as Any } ?? NSNull()]
                },
                "lastDownload": [
                    "at": download.lastSuccessAt.map { $0 as Any } ?? NSNull(),
                    "imported": download.lastCount.map { $0 as Any } ?? NSNull(),
                    "skipped": download.lastSkipped ?? [:], "failed": download.lastFailed ?? [:],
                ] as [String: Any],
            ])

        case "intervalsICU.ledger":
            // What was sent: newest day first, when and which fields.
            let rows = (try? await store.intervalsICULinks(kind: .wellness)) ?? []
            return icuObject(["days": rows.map { row in
                ["day": row.day ?? row.localKey, "sentAt": row.updatedAt,
                 "fields": IntervalsICUWellnessLedger.fields(fromPayloadHash: row.payloadHash).map(\.rawValue)] as [String: Any]
            }])

        case "intervalsICU.forget":
            // "Disconnect": the ledger, the run cursors and the kept plan go; Kotlin clears the key, the settings and
            // the status on its side.
            do { try await IntervalsICUSync.forget(store: store, planCache: CoreIntervalsICU.planCache); return #"{"ok":true}"# }
            catch { return #"{"error":"storeUnavailable"}"# }

        default:
            return #"{"error":"unknownOp"}"#
        }
    }

    /// A value Kotlin passed as a JSON object, decoded through its Codable shape; nil when absent or unreadable.
    private static func icuDecode<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// A run's summary: what went, and what was left out or failed counted by reason.
    private static func icuSummary(_ summary: IntervalsICUTransferSummary) -> Any {
        func counted(_ items: [IntervalsICUTransferSummary.Item]) -> [String: Int] {
            items.reduce(into: [:]) { $0[$1.reason, default: 0] += 1 }
        }
        return ["uploaded": summary.uploaded.count, "imported": summary.imported.count,
                "skipped": counted(summary.skipped), "failed": counted(summary.failed)] as [String: Any]
    }

    /// An Encodable as a JSON object to nest in an answer.
    private static func icuJSON<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return NSNull() }
        return object
    }

    private static func icuObject(_ value: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
}
