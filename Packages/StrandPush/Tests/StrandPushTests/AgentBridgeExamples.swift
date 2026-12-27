import Foundation
@testable import StrandPush

/// The worked example of `docs/AGENT_BRIDGE.md`: two ingredient entries of one portion of a cooked pot.
enum AgentBridgeExample {
    static let sourceId = "3a3486dd-5030-4e17-a00d-a781399890f9"
    static let window = PushWindow.days(from: "2026-12-16", to: "2026-12-16", timeZone: TimeZone(identifier: "Europe/Berlin")!)!

    static let records: [PushMutableRecord] = [
        PushMutableRecord(key: ["day": "2026-12-16", "id": "e-101"], data: [
            "loggedAt": 1_797_420_600, "meal": "lunch", "name": "Basmati rice, cooked", "brand": nil,
            "foodId": "custom:basmati", "grams": 150.0, "portionLabel": nil, "origin": "recipe",
            "recipeId": "recipe-curry", "portionId": "portion-7f3a",
            "nutrients": .object(["carbs_g": 42.3, "energy_kcal": 195.0, "fat_g": 0.6, "fiber_g": 0.6, "protein_g": 4.1]),
            "per100g": .object(["carbs_g": 28.2, "energy_kcal": 130.0, "fat_g": 0.4, "fiber_g": 0.4, "protein_g": 2.7]),
            "estimatedNutrients": .array([]), "updatedAt": 1_797_420_605,
        ]),
        PushMutableRecord(key: ["day": "2026-12-16", "id": "e-102"], data: [
            "loggedAt": 1_797_420_600, "meal": "lunch", "name": "Red lentils, cooked", "brand": nil,
            "foodId": "custom:lentils", "grams": 120.0, "portionLabel": nil, "origin": "recipe",
            "recipeId": "recipe-curry", "portionId": "portion-7f3a",
            "nutrients": .object(["carbs_g": 24.1, "energy_kcal": 139.2, "iron_mg": 3.0, "protein_g": 10.8]),
            "per100g": .object(["carbs_g": 20.1, "energy_kcal": 116.0, "iron_mg": 2.5, "protein_g": 9.0]),
            "estimatedNutrients": .array(["iron_mg"]), "updatedAt": 1_797_420_605,
        ]),
    ]

    static func batch() throws -> PushBatch {
        try PushProtocol.mutableBatches(version: .v1_1, stream: PushStreams.food, sourceId: sourceId,
                                        deviceId: PushStreams.foodDeviceId, window: window, records: records)[0]
    }

    static func scoreBatch() throws -> PushBatch {
        let score = try PushFoodDayScore(day: "2026-12-16", score: 6.8, provisional: true, uncertain: false,
                                         placedShare: 0.94, processedShare: 0.12).record()
        return try PushProtocol.mutableBatches(version: .v1_1, stream: PushStreams.foodScore, sourceId: sourceId,
                                               deviceId: PushStreams.foodDeviceId, window: window, records: [score])[0]
    }
}
