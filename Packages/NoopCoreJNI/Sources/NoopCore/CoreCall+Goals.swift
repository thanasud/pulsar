import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore

extension CoreCall {
    /// The goal, weight and Momentum operations that need the open store, split out of `CoreCall.perform` (code-health 2026-12-14,
    /// item 1). Nil when `op` is not one of them, so `perform` asks the next group.
    static func performGoals(_ op: String, _ args: [String: Any], store: WhoopStore,
                             reader: StoreReader) async -> String? {
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func int(_ k: String, _ fallback: Int) -> Int { (args[k] as? NSNumber)?.intValue ?? fallback }
        func double(_ k: String, _ fallback: Double) -> Double { (args[k] as? NSNumber)?.doubleValue ?? fallback }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        switch op {
        case "weight.snapshot", "weight.saveSettings", "weight.saveEvent", "weight.deleteEvent", "weight.adoptPlanGoal",
             "weight.nextReminder", "weight.weighedToday", "weight.linkedPlan",
             "weight.updateWeight":
            return await CoreWeight.run(op, args, store: store, reader: reader) ?? #"{"error":"unknown"}"#
        case "goals.snapshot", "goals.setup":
            let settings = CoreGoalEnergy.settings(args)
            do {
                return op == "goals.snapshot"
                    ? CoreRead.json(try await CoreGoals.snapshot(reader: reader, settings: settings))
                    : CoreRead.json(try await CoreGoals.setup(reader: reader, settings: settings))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "goals.lines":
            do {
                return CoreRead.json(try await CoreGoals.lines(reader: reader, settings: CoreGoalEnergy.settings(args),
                    workoutId: args["workoutId"] as? String, day: args["day"] as? String,
                    draft: args["draft"] as? Bool ?? false))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "goals.addPeriod":
            return CoreRead.json(await CoreGoals.addPeriodGoal(store: store, metric: string("metric"),
                period: string("period"), target: (args["target"] as? NSNumber)?.doubleValue ?? 0,
                threshold: (args["threshold"] as? NSNumber)?.doubleValue, habitKey: args["habitKey"] as? String,
                habitWantsYes: args["habitWantsYes"] as? Bool ?? true))
        case "goals.changePeriod":
            return CoreRead.json(await CoreGoals.changePeriodGoal(store: store, id: string("id"), action: string("action"),
                target: (args["target"] as? NSNumber)?.doubleValue, reason: args["reason"] as? String,
                periodStart: args["periodStart"] as? String))
        case "goals.saveDaily":
            return CoreRead.json(await CoreGoals.saveDaily(store: store, slot: string("slot"),
                value: (args["value"] as? NSNumber)?.doubleValue ?? 0, runs: string("runs"),
                endsOn: args["endsOn"] as? String, weekdays: (args["weekdays"] as? [NSNumber])?.map(\.intValue) ?? Array(1...7),
                showsAsRing: args["showsAsRing"] as? Bool ?? true))
        case "goals.turnOffDaily":
            return CoreRead.json(await CoreGoals.turnOffDaily(store: store, slot: string("slot")))
        case "goals.catalog", "goals.ltDraft", "goals.ltCreate":
            let settings = CoreGoalEnergy.settings(args)
            let weight = (args["profileWeightKg"] as? NSNumber)?.doubleValue ?? 0
            let state = (args["state"] as? String).flatMap {
                try? JSONDecoder().decode(CoreLongTermGoals.State.self, from: Data($0.utf8))
            } ?? CoreLongTermGoals.State()
            do {
                switch op {
                case "goals.catalog":
                    return CoreRead.json(try await CoreLongTermGoals.catalog(reader: reader, settings: settings,
                        profileWeightKg: weight,
                        noMaxStrength: GoalCatalog.noMaxStrength(safetyJSON: args["safety"] as? String,
                                                                 age: (args["age"] as? NSNumber)?.intValue)))
                case "goals.ltDraft":
                    return CoreRead.json(try await CoreLongTermGoals.draft(reader: reader, settings: settings,
                        profileWeightKg: weight, state: state, action: string("action")))
                default:
                    return CoreRead.json(await CoreLongTermGoals.create(reader: reader, settings: settings,
                        profileWeightKg: weight, state: state, replacing: args["replacing"] as? String,
                        keepBoth: args["keepBoth"] as? Bool ?? false, riskReason: args["riskReason"] as? String))
                }
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "goals.changeLongTerm":
            return CoreRead.json(await CoreLongTermGoals.change(store: store, id: string("id"), action: string("action"),
                                                                reason: args["reason"] as? String,
                                                                value: (args["value"] as? NSNumber)?.doubleValue))
        case "goals.motivation":
            return CoreRead.json(await CoreGoals.changeMotivation(store: store, seen: args["seen"] as? [String] ?? [],
                                                                  enabled: args["enabled"] as? Bool))
        case "goals.notices":
            var host = CoreGoalNotices.Host(kinds: args["kinds"] as? [String] ?? [], quiet: args["quiet"] as? Bool ?? false,
                eveningMinute: int("eveningMinute", 19 * 60), workoutInProgress: args["workoutInProgress"] as? Bool ?? false,
                appIsActive: args["appIsActive"] as? Bool ?? false, state: args["noticeState"] as? String)
            host.periodKinds = args["periodKinds"] as? [String] ?? []
            host.firstWeekday = int("firstWeekday", 2)
            host.quietEnabled = args["quietEnabled"] as? Bool ?? false
            host.quietStartMinutes = int("quietStartMinutes", 22 * 60)
            host.quietEndMinutes = int("quietEndMinutes", 7 * 60)
            do {
                return CoreRead.json(try await CoreGoalNotices.evaluate(reader: reader, settings: CoreGoalEnergy.settings(args),
                                                                        host: host))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "goals.journey":
            do {
                return CoreRead.json(try await CoreLongTermGoals.journey(reader: reader, settings: CoreGoalEnergy.settings(args),
                                                                         id: string("id")))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "goals.longTermPage":
            do {
                return CoreRead.json(try await CoreLongTermGoals.page(reader: reader, settings: CoreGoalEnergy.settings(args),
                                                                      id: string("id")))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "momentum.feed":
            let settings = CoreGoalEnergy.settings(args)
            do {
                return CoreRead.json(try await CoreMomentum.feed(reader: reader, settings: settings,
                    hrvEpoch: (args["hrvEpoch"] as? NSNumber)?.doubleValue ?? 0,
                    recoveryEpoch: (args["recoveryEpoch"] as? NSNumber)?.doubleValue ?? 0,
                    snoozedRaw: string("snoozed"), lastKind: string("lastKind"),
                    lastAt: (args["lastAt"] as? NSNumber)?.doubleValue ?? 0,
                    healthAlertCopy: (args["healthAlert"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    strapHoursRemaining: (args["strapHoursRemaining"] as? NSNumber)?.doubleValue,
                    cyclePhase: args["cyclePhase"] as? String,
                    cycleDayLow: (args["cycleDayLow"] as? NSNumber)?.intValue,
                    cycleDayHigh: (args["cycleDayHigh"] as? NSNumber)?.intValue,
                    dismissedWorkouts: args["dismissedWorkouts"] as? [String] ?? [],
                    patternsShown: args["patternsShown"] as? Bool,
                    distanceSystem: args["distanceSystem"] as? String,
                    inbox: args["inbox"] as? String,
                    ratingPrompt: args["ratingPrompt"] as? String))
            } catch {
                return #"{"error":"goalState"}"#
            }
        case "onboarding.packages":
            return CoreRead.json(CoreOnboarding.packages())
        case "onboarding.tiles":
            // The tiles the ranked picks propose (`OnboardingPackage.tiles`); `save` keeps the picks.
            return CoreRead.json(CoreOnboarding.tiles(picked: args["picked"] as? [String] ?? [],
                                                      save: args["save"] as? Bool ?? false))
        case "onboarding.heartLine":
            return CoreRead.json(["text": CoreOnboarding.heartLine(int("bpm", 0))])
        case "momentum.answer":
            // A tapped answer under the morning talk or an honoured workout (`LivelyMomentsText.answer`).
            await CoreMomentum.answer(store: store, kind: string("kind"), key: string("key"), value: int("value", 0))
            return ok(true)
        case "momentum.snooze":
            return CoreRead.json(["snoozed": await CoreMomentum.snooze(kind: string("kind"), snoozedRaw: string("snoozed"))])
        case "momentum.tileHidden":
            // The kinds put away from Today's Momentum tile for today (`MomentumResolver.tileHiddenKey`, the snooze's
            // format, hiding nothing on the page).
            return CoreRead.json(["kinds": await MainActor.run { MomentumResolver.snoozedKinds(string("raw")).sorted() }])
        case "goals.toggleAction":
            return CoreRead.json(await CoreGoals.toggleAction(store: store, actionId: string("actionId"), day: string("day")))
        case "goals.answerMissed":
            // "Still open from the last days": Yes or No for one goal's day (`GoalMissedQuestions.answer` on the iPhone).
            return CoreRead.json(await CoreGoals.answerMissed(store: store, actionId: string("actionId"), day: string("day"),
                                                              yes: args["yes"] as? Bool ?? false))
        default:
            return nil
        }
    }
}
