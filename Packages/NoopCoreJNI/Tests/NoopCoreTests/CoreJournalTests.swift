import XCTest
import StrandCore
import WhoopStore
@testable import NoopCore

/// The journal on Android: the page, the writes, stacks, the tidy-up and the legacy adoption go through the
/// shared `JournalBook`, so a row answered on Android reads exactly as on the iPhone.
final class CoreJournalTests: XCTestCase {
    private func call(_ op: String, _ args: [String: Any], _ reader: StoreReader) async throws -> Any {
        let json = String(data: try JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
        let out = await CoreJournal.run(op, args: args, json: json, reader: reader)
        return try JSONSerialization.jsonObject(with: Data(out.utf8), options: .fragmentsAllowed)
    }
    private func dict(_ op: String, _ args: [String: Any], _ reader: StoreReader) async throws -> [String: Any] {
        let value = try await call(op, args, reader)
        return try XCTUnwrap(value as? [String: Any])
    }
    private func list(_ op: String, _ args: [String: Any], _ reader: StoreReader) async throws -> [[String: Any]] {
        let value = try await call(op, args, reader)
        return try XCTUnwrap(value as? [[String: Any]])
    }

    func testPageAnswerStackAndTidyUp() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let day = "2026-12-07"

        let page = try await dict("journal.page", ["day": day, "today": day, "lang": "de"], reader)
        XCTAssertEqual((page["dayCheck"] as? [[String: Any]])?.map { $0["id"] as? String }, ["mood", "tension", "energy"])

        let ok = try await dict("journal.answer", ["day": day, "today": day, "id": "mood", "answer": true, "scale": 4], reader)
        XCTAssertEqual(ok["ok"] as? Bool, true)
        let after = try await dict("journal.page", ["day": day, "today": day], reader)
        let mood = (after["dayCheck"] as? [[String: Any]])?.first
        XCTAssertEqual(mood?["state"] as? String, "answered")
        XCTAssertEqual(mood?["scale"] as? Int, 4)

        let stack: [String: Any] = ["stack": ["id": "s1", "name": "Morgen", "sortIndex": 0, "updatedTs": 1,
                                              "items": [["behaviourId": "creatine", "amount": 5, "unit": "g"],
                                                        ["behaviourId": "magnesium", "amount": 300, "unit": "mg"]]]]
        _ = try await call("journal.stackSave", stack, reader)
        _ = try await call("journal.stackApply", ["id": "s1", "day": day, "minute": 480], reader)
        let events = try await list("journal.events", ["from": day, "to": day], reader)
        XCTAssertEqual(Set(events.compactMap { $0["behaviourId"] as? String }), ["mood", "creatine", "magnesium"])

        try await store.upsertJournal([JournalEntry(day: day, question: "Walked the dog?", answeredYes: true, notes: nil)],
                                      deviceId: "my-whoop")
        let unsorted = try await list("journal.unsorted", ["today": day], reader)
        XCTAssertEqual(unsorted.first?["wording"] as? String, "Walked the dog?")
        _ = try await call("journal.decide", ["wording": "Walked the dog?", "behaviourId": "outdoors"], reader)
        let none = try await list("journal.unsorted", ["today": day], reader)
        XCTAssertTrue(none.isEmpty)

        let hints = try await list("journal.hints", ["day": day, "today": day], reader)
        XCTAssertTrue(hints.allSatisfy { $0["kind"] is String })

        let history = try await list("journal.history", ["id": "magnesium", "today": day], reader)
        XCTAssertEqual(history.first?["amount"] as? Double, 300)
        // Yesterday was never filled in, and the wearer has answered before: the morning sheet opens.
        let morning = try await dict("journal.morningDue", ["today": "2026-12-08", "hour": 7], reader)
        XCTAssertEqual(morning["due"] as? Bool, true)
        let shown = try await dict("journal.morningDue", ["today": "2026-12-08", "hour": 7, "shownOn": "2026-12-08"], reader)
        XCTAssertEqual(shown["due"] as? Bool, false)
    }

    /// The morning sheet's rating is the journal page's own sleep answer for the evening before.
    func testTheMorningRatingIsThePagesSleepAnswer() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let none = try await dict("journal.sleepRating", ["day": "2026-12-08"], reader)
        XCTAssertNil(none["rating"])
        _ = try await call("journal.sleepRatingSave", ["day": "2026-12-08", "rating": 3], reader)
        let rated = try await dict("journal.sleepRating", ["day": "2026-12-08"], reader)
        XCTAssertEqual(rated["rating"] as? Int, 3)
        let history = try await list("journal.history", ["id": "sleep_quality_felt", "today": "2026-12-08"], reader)
        XCTAssertEqual(history.map { $0["day"] as? String }, ["2026-12-07"])
        _ = try await call("journal.sleepRatingSave", ["day": "2026-12-08"], reader)
        let cleared = try await dict("journal.sleepRating", ["day": "2026-12-08"], reader)
        XCTAssertNil(cleared["rating"])
    }

    func testCleanupAndAssistantGoThroughTheCoreChecks() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let prompt = try await dict("journal.cleanupPrompt", ["wordings": ["Walked the dog?"], "lang": "en"], reader)
        XCTAssertTrue((prompt["user"] as? String)?.contains("1. Walked the dog?") == true)
        let parsed = try await list("journal.cleanupParse", ["reply": "MAP 1 outdoors", "wordings": ["Walked the dog?"]], reader)
        XCTAssertEqual(parsed.first?["behaviourId"] as? String, "outdoors")
        let applied = try await dict("journal.cleanupApply", ["suggestions": parsed], reader)
        XCTAssertEqual(applied["count"] as? Int, 1)
        let bad = try await dict("journal.cleanupParse", ["reply": "Looks fine", "wordings": ["Walked the dog?"]], reader)
        XCTAssertEqual(bad["error"] as? String, "invalid")
        let entry = try await dict("journal.assistantParse", ["reply": "CATALOGUE sauna"], reader)
        XCTAssertEqual(entry["catalogue"] as? String, "sauna")
    }

    func testAdoptionRunsOnceFromTheAndroidPreferences() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let args: [String: Any] = [
            "catalog": [["canonical": "Did you take magnesium?", "isNumeric": false, "group": "supplements",
                         "hidden": false, "custom": false, "aliases": ["Magnesium genommen?"]]],
            "caffeine": [["id": "c1", "at": 1_765_000_000, "mg": 80]],
        ]
        let first = try await dict("journal.adopt", args, reader)
        XCTAssertEqual(first["skipped"] as? Int, 0)
        XCTAssertEqual(first["events"] as? Int, 1)
        let second = try await dict("journal.adopt", args, reader)
        XCTAssertEqual(second["skipped"] as? Int, 1)
    }

    func testRoundTwoOpsTidyUpReleaseMergeAndSuggestions() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let day = "2026-12-07"
        try await store.upsertJournal([
            JournalEntry(day: day, question: "Walked the dog?", answeredYes: true, notes: nil),
            JournalEntry(day: day, question: "Dog walk?", answeredYes: true, notes: nil),
            JournalEntry(day: day, question: "Watered plants?", answeredYes: true, notes: nil),
            JournalEntry(day: day, question: "Koffein konsumiert?", answeredYes: true, notes: nil),
        ], deviceId: "my-whoop")

        _ = try await call("journal.decideMany", ["wordings": ["Watered plants?"]], reader)
        let own: [String: Any] = ["own": ["name": "Dog walk", "category": "movement", "captures": [String](),
                                          "section": "daily", "askWhen": "morning"],
                                  "wordings": ["Walked the dog?", "Dog walk?"]]
        let created = try await dict("journal.createFrom", own, reader)
        let id = try XCTUnwrap(created["id"] as? String)
        let sorted = try await list("journal.unsorted", ["today": day], reader)
        XCTAssertTrue(sorted.isEmpty)

        let asked = try await list("journal.askedAs", ["id": "caffeine", "today": day], reader)
        XCTAssertEqual(asked.first?["origin"] as? String, "table")
        _ = try await call("journal.release", ["wording": "Koffein konsumiert?"], reader)
        let back = try await list("journal.unsorted", ["today": day], reader)
        XCTAssertEqual(back.map { $0["wording"] as? String }, ["Koffein konsumiert?"])
        let hints = try await list("journal.hints", ["day": day, "today": day], reader)
        XCTAssertTrue(hints.contains { $0["kind"] as? String == "unsorted" && $0["count"] as? Int == 1 })

        _ = try await call("journal.merge", ["id": id, "into": "outdoors"], reader)
        let entries = try await list("journal.entries", ["today": day], reader)
        XCTAssertEqual(entries.first { $0["id"] as? String == id }?["mergedInto"] as? String, "outdoors")
        _ = try await call("journal.split", ["id": id], reader)
        let again = try await list("journal.entries", ["today": day], reader)
        XCTAssertNil(again.first { $0["id"] as? String == id }?["mergedInto"] as? String)

        let due = try await dict("journal.suggestDue", [:], reader)
        XCTAssertEqual(due["due"] as? Bool, true)
        let computed = try await call("journal.suggestComputed", ["today": day], reader)
        XCTAssertNotNil(computed as? [Any])
        let prompt = try await dict("journal.suggestPrompt", ["today": day, "lang": "de", "goals": ["Sleep more"]], reader)
        XCTAssertTrue((prompt["user"] as? String)?.contains("- Sleep more") == true)
        let parsed = try await list("journal.suggestParse", ["today": day, "reply": "ADD bedroom_warm | Warm nights."], reader)
        XCTAssertEqual(parsed.first?["behaviourId"] as? String, "bedroom_warm")
        _ = try await call("journal.suggestAccept", ["suggestion": ["behaviourId": "bedroom_warm", "byCoach": true]], reader)
        _ = try await call("journal.suggestMarkSet", [:], reader)
        let later = try await dict("journal.suggestDue", [:], reader)
        XCTAssertEqual(later["due"] as? Bool, false)
    }
}
