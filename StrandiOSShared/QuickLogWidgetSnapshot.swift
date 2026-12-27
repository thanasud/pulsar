import AppIntents
import Foundation

/// What the Log widget draws: every entry one tap can log, worded by the app from the core's `QuickLog.board`, so the
/// extension never opens the database. A tile's `token` names what was on screen when it was tapped; the app files the
/// entry under it and swaps it afterwards, so one tile tapped twice logs once.
public struct QuickLogWidgetSnapshot: Codable, Equatable {
    public struct Face: Codable, Equatable {
        public var value: Int
        public var emoji: String
        public var word: String
        public init(value: Int, emoji: String, word: String) { self.value = value; self.emoji = emoji; self.word = word }
    }

    public struct Tile: Codable, Equatable, Identifiable {
        public var id: String
        public var name: String
        /// The amount one tap enters, "80 mg".
        public var detail: String?
        public var symbol: String
        public var amount: Double?
        public var unit: String?
        public var faces: [Face]
        public var loggedAt: Date?
        public var logged: Bool
        /// "2×", the day's water or the mood's word.
        public var tally: String?
        public var scale: Int?
        public var token: String

        public init(id: String, name: String, detail: String?, symbol: String, amount: Double?, unit: String?, faces: [Face],
                    loggedAt: Date?, logged: Bool, tally: String?, scale: Int?, token: String) {
            self.id = id; self.name = name; self.detail = detail; self.symbol = symbol; self.amount = amount
            self.unit = unit; self.faces = faces; self.loggedAt = loggedAt; self.logged = logged; self.tally = tally
            self.scale = scale; self.token = token
        }
    }

    public var tiles: [Tile]
    /// The journal day turns here; what is marked as logged stops being so.
    public var validUntil: Date

    public init(tiles: [Tile], validUntil: Date) { self.tiles = tiles; self.validUntil = validUntil }

    public static let storageKey = "noop.widget.quicklog"
    public static let widgetKind = "NOOPLogWidget"

    public static func load() -> QuickLogWidgetSnapshot? {
        guard let data = UserDefaults(suiteName: WidgetSnapshot.suiteName)?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(QuickLogWidgetSnapshot.self, from: data)
    }

    /// Writes the snapshot; false when nothing changed.
    @discardableResult
    public func save() -> Bool {
        guard let defaults = UserDefaults(suiteName: WidgetSnapshot.suiteName), QuickLogWidgetSnapshot.load() != self,
              let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: QuickLogWidgetSnapshot.storageKey)
        return true
    }

    /// A tile as it reads at `date`: after the day turned, nothing is logged yet.
    public func tile(_ id: String, at date: Date) -> Tile? {
        guard var tile = tiles.first(where: { $0.id == id }) else { return nil }
        if date >= validUntil {
            tile.logged = false; tile.loggedAt = nil; tile.tally = nil; tile.scale = nil
        }
        return tile
    }
}

/// The widget's tap reaches the app through this bridge, as the workout controls do (`WorkoutActivityActions`): the
/// app installs the handler at launch, in the widget process it stays nil and is never called.
@MainActor
enum QuickLogActions {
    static var log: ((_ id: String, _ token: String, _ scale: Int?) async -> Void)?
}

/// One tap on the Log widget. A `LiveActivityIntent` runs in the app's process, which iOS starts in the background
/// when NOOP is not running, so the entry reaches the store without opening the app.
struct LogEntryIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log an entry"
    static let isDiscoverable = false

    @Parameter(title: "Entry") var entryId: String
    @Parameter(title: "Tile") var token: String
    /// 1 to 5 for a mood, 0 for everything else.
    @Parameter(title: "Mood") var scale: Int

    init() {}
    init(entryId: String, token: String, scale: Int = 0) {
        self.entryId = entryId
        self.token = token
        self.scale = scale
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickLogActions.log?(entryId, token, scale > 0 ? scale : nil)
        return .result()
    }
}
