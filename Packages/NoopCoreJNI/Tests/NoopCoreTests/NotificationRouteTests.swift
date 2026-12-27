import XCTest
import StrandCore
@testable import NoopCore

/// The one table that says where a tapped notification leads, and the core op Android reads it through.
final class NotificationRouteTests: XCTestCase {
    private func page(_ id: String, voice: NotificationVoice? = nil, letters: Bool = true) -> NotificationRoute.Page {
        NotificationRoute.page(identifier: id, voice: voice?.rawValue, lettersOn: letters)
    }

    /// The kinds that only opened the app before.
    func testTheKindsThatOnlyOpenedTheAppOpenTheirPage() {
        XCTAssertEqual(page(AppMessageKind.batteryLow.rawValue, voice: .battery), .devices)
        XCTAssertEqual(page("wind-down.weekday.2", voice: .windDown), .windDown)
        XCTAssertEqual(page("food.morning", voice: .food), .food)
        XCTAssertEqual(page("weight.daily", voice: .weight), .weight)
        XCTAssertEqual(page("jetLag.profile", voice: .sleepNotices), .jetLag)
        XCTAssertEqual(page("smart-alarm-wake.1"), .alarms)
        XCTAssertEqual(page("training-rest-1"), .activeWorkout)
        XCTAssertEqual(page("something else"), .today)
    }

    /// A tap and the message list agree for every kind: the destination a message names is a page of the table.
    func testEveryMessagesDestinationIsAPage() {
        for kind in AppMessageKind.allCases {
            guard let key = kind.destination else { continue }
            let route = NotificationRoute.page(message: kind, lettersOn: false)
            if kind == .helpTip || kind == .didYouKnow { continue }
            XCTAssertEqual(route.rawValue, key, "\(kind)")
        }
        XCTAssertEqual(NotificationRoute.page(message: .nightMissing, lettersOn: true).rawValue,
                       AppMessageKind.nightMissing.destination)
    }

    func testALetterOpensAsALetterUnlessLettersAreOff() {
        XCTAssertEqual(page(AppMessageKind.morningLetter.rawValue), .letter)
        XCTAssertNotEqual(page(AppMessageKind.morningLetter.rawValue, letters: false), .letter)
    }

    /// What the message is about wins over the voice it speaks with.
    func testTheMessageWinsOverItsVoice() {
        XCTAssertEqual(page(AppMessageKind.batteryLow.rawValue, voice: .coachBrief), .devices)
    }

    func testAndroidReadsTheSameTable() throws {
        func route(_ args: [String: Any]) throws -> [String: Any] {
            let json = try XCTUnwrap(CoreMessages.run("messages.route", args))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }
        var inbox = AppMessageInbox()
        inbox.upsert(kind: .batteryLow, id: "b", title: "t", body: "12", now: Int(Date().timeIntervalSince1970))
        let battery = try route(["inbox": inbox.encoded(), "kind": AppMessageKind.batteryLow.rawValue, "id": "b", "letters": "off"])
        XCTAssertEqual(battery["page"] as? String, "devices")
        XCTAssertEqual(battery["inList"] as? Bool, true)
        XCTAssertEqual(battery["coach"] as? Bool, false)
        let gone = try route(["inbox": "", "kind": AppMessageKind.batteryLow.rawValue, "id": "x"])
        XCTAssertEqual(gone["inList"] as? Bool, false)
        XCTAssertEqual(try route(["inbox": "", "voice": "wind-down"])["page"] as? String, "windDown")
        XCTAssertEqual(try route(["inbox": "", "identifier": "smart-alarm-wake"])["page"] as? String, "alarms")
        // The keys Android's notifiers send are voices of the core.
        for voice in NotificationVoice.allCases {
            XCTAssertEqual(try route(["inbox": "", "voice": voice.rawValue])["page"] as? String,
                           NotificationRoute.page(voice: voice).rawValue)
        }
    }
}
