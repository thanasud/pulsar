import Foundation
@testable import StrandPush

let sourceA = "3a3486dd-5030-4e17-a00d-a781399890f9"
let sourceB = "4b4597ee-6141-4f28-b11e-b8924a9a9010"
let utc = TimeZone(identifier: "UTC")!
let berlin = TimeZone(identifier: "Europe/Berlin")!

func isUUID(_ s: String) -> Bool { PushProtocol.isCanonicalUUID(s) }

func hrRecord(_ position: Int64, ts: Int64, bpm: Int64 = 60) -> PushAppendRecord {
    PushAppendRecord(position: position, key: ["ts": .int(ts)], data: ["bpm": .int(bpm)])
}

func journalRecord(_ day: String, _ question: String, notes: String? = nil) -> PushMutableRecord {
    PushMutableRecord(key: ["day": .string(day), "question": .string(question)],
                      data: ["answeredYes": true, "notes": notes.map(PushValue.string) ?? .null, "numericValue": nil])
}

func sleepRecord(startTs: Int64, efficiency: Double) -> PushMutableRecord {
    PushMutableRecord(key: ["startTs": .int(startTs)], data: [
        "endTs": .int(startTs + 8 * 3600), "efficiency": .double(efficiency), "restingHr": nil, "avgHrv": nil,
        "stagesJSON": nil, "userEdited": false, "startTsAdjusted": nil, "motionJSON": nil, "sleepStateJSON": nil,
        "stagingSparse": nil,
    ])
}

func lines(_ body: Data) -> [PushFields] {
    String(decoding: body, as: UTF8.self).split(separator: "\n").map {
        (try! PushJSON.parse(Data($0.utf8))).objectValue!
    }
}

func text(_ body: Data) -> String { String(decoding: body, as: UTF8.self) }
