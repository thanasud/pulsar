import Foundation
import StrandTraining
import WhoopStore

// MARK: - Weather: consent, when to ask again, and the last answers (S1.6, G25 to G27)
//
// The phones fetch, the core decides. Nothing is asked before the wearer said yes once, and one switch ends it and
// drops what was kept. A request carries a position rounded to about 10 km and dates (`OpenMeteo`), nothing about the
// wearer. The answers are kept in the app's database so the page works offline.
//
// Analysis migration required: no. A cache of public weather data; no stored score reads it.

/// A place and day weather is wanted for.
public struct WeatherWish: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var lat: Double
    public var lon: Double
    /// yyyy-MM-dd
    public var day: String

    /// The position is rounded here, before anything else sees it.
    public init(id: String, lat: Double, lon: Double, day: String) {
        self.id = id; self.lat = OpenMeteo.rounded(lat); self.lon = OpenMeteo.rounded(lon); self.day = day
    }

    /// Today's training, at the place of the newest recorded route.
    public static let trainingId = "training"
}

public struct SavedWeather: Codable, Equatable, Sendable {
    public var wish: WeatherWish
    public var kind: OpenMeteo.Kind?
    public var answers: [OpenMeteo.Answer]
    /// When the answers came, nil while there are none.
    public var fetchedAt: Int?
    /// The last try, successful or not.
    public var triedAt: Int
    /// The last try failed.
    public var failed: Bool
}

public enum RaceWeatherKeeper {

    /// `coreSetting`: 1 yes, 0 no, absent never asked. Both phones and a backup share it.
    public static let consentKey = "weather.openMeteo"

    public static func consent(_ store: WhoopStore) async -> Bool? {
        ((try? await store.coreSetting(consentKey)) ?? nil).map { $0 > 0 }
    }

    public static func setConsent(_ on: Bool, store: WhoopStore) async {
        try? await store.setCoreSetting(consentKey, on ? 1 : 0)
        if !on { try? await store.deleteRaceRecords(.weather) }
    }

    public static func saved(_ id: String, store: WhoopStore) async -> SavedWeather? {
        guard let row = try? await store.raceRecord(.weather, id: id) else { return nil }
        return RaceLibrary.read(row)
    }

    /// Seconds an answer stays good. Usual weather comes from past years and barely changes; a forecast is read daily
    /// and several times a day in the last week (assumptions, inside Open-Meteo's free use).
    static func goodFor(_ kind: OpenMeteo.Kind, daysLeft: Int) -> Int {
        if kind == .usual { return 30 * 86_400 }
        return daysLeft <= 2 ? 3 * 3_600 : (daysLeft <= 7 ? 6 * 3_600 : 20 * 3_600)
    }
    /// The pause after a failed try.
    static let retryAfterS = 1_800

    /// What to fetch now. Empty while the saved answers are good, after the day, and always without consent.
    public static func due(_ wish: WeatherWish, saved: SavedWeather?, consent: Bool?, today: String, now: Int)
        -> [OpenMeteo.Request] {
        guard consent == true, let left = StudioDay.days(from: today, to: wish.day), left >= 0 else { return [] }
        let requests = OpenMeteo.requests(lat: wish.lat, lon: wish.lon, raceDay: wish.day, today: today)
        guard let kind = requests.first?.kind else { return [] }
        if let s = saved, s.wish == wish {
            if s.failed, now - s.triedAt < retryAfterS, now >= s.triedAt { return [] }
            if s.kind == kind, !s.failed, let at = s.fetchedAt, now >= at, now - at < goodFor(kind, daysLeft: left) { return [] }
        }
        return requests
    }

    /// Stores what came back for `due`'s requests, in their order; nil for one that failed. Old answers stay when
    /// nothing better came. An answer that arrives after the wearer said no is dropped.
    @discardableResult
    public static func store(_ bodies: [Data?], for wish: WeatherWish, kind: OpenMeteo.Kind, store: WhoopStore,
                             now: Int) async -> Bool {
        guard await consent(store) == true else { return false }
        let answers = bodies.compactMap { $0.flatMap { try? OpenMeteo.parse($0) } }.filter { !$0.hours.isEmpty }
        let old = await saved(wish.id, store: store)
        var next: SavedWeather
        if answers.isEmpty {
            next = old.flatMap { $0.wish == wish ? $0 : nil }
                ?? SavedWeather(wish: wish, kind: nil, answers: [], fetchedAt: nil, triedAt: now, failed: true)
            next.triedAt = now; next.failed = true
        } else {
            next = SavedWeather(wish: wish, kind: kind, answers: answers, fetchedAt: now, triedAt: now, failed: false)
        }
        try? await RaceLibrary.write(.weather, id: wish.id, next, store: store, now: now)
        return !answers.isEmpty
    }

    /// Drops answers for races that are no longer planned.
    public static func keepOnly(_ ids: Set<String>, store: WhoopStore) async {
        for row in (try? await store.raceRecords(.weather)) ?? [] where !ids.contains(row.id) {
            try? await store.deleteRaceRecord(.weather, id: row.id)
        }
    }
}

extension SavedWeather {
    /// The hours of a race from its start, nil while there is nothing usable.
    public func race(startMinute: Int?) -> RaceWeather? {
        let start = startMinute ?? RaceWork.usualStart
        switch kind {
        case .forecast: return answers.first.flatMap { RaceWeather.forecast($0, raceDay: wish.day, startMinute: start) }
        case .usual: return RaceWeather.usual(answers, startMinute: start)
        case nil: return nil
        }
    }
}
