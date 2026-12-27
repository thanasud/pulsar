#if os(iOS)
import Foundation

/// Food blocks handed over while the Food page was not on screen: by the shortcut "Log Food from Text" (plan "Topf
/// aus Zutaten", Q9) and later the push inbox (plan 2), through `put(_:)`. They wait in a queue in the app group's
/// defaults, so the intent and the page share it, oldest first; the Food page takes them one after another
/// (`take()`) and opens each in the preview, which decides whether anything is logged.
enum FoodBlockInbox {
    /// The single text the first version kept; read once into the queue.
    static let key = "food.blockInbox"
    static let queueKey = "food.blockInbox.queue"
    /// Counts every `put`, so a page on screen sees a new text arrive.
    static let revisionKey = "food.blockInbox.revision"
    static var defaults: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.suiteName) }

    /// Serializes every read-modify-write of the queue: the push runner's background round, the shortcut and the
    /// Food page reach it at the same time, and two unlocked writers lose or repeat a block.
    private static let lock = NSLock()

    /// Queues a text for the preview; false when nothing was kept (blank text, or no app-group defaults), so a
    /// caller that acknowledges the text elsewhere (the push inbox) can leave it where it came from.
    @discardableResult
    static func put(_ text: String) -> Bool {
        guard let d = defaults, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        d.set(pending(d) + [text], forKey: queueKey)
        d.removeObject(forKey: key)
        d.set(d.integer(forKey: revisionKey) &+ 1, forKey: revisionKey)
        return true
    }

    /// The oldest waiting text, left on the queue until its preview closes (`done(_:)`), so a block survives the
    /// app being closed while its preview is open; nil when none waits.
    static func peek() -> String? {
        guard let d = defaults else { return nil }
        lock.lock(); defer { lock.unlock() }
        return pending(d).first
    }

    /// Takes the text a closed preview showed off the queue (its first copy, as `peek` hands out the oldest).
    static func done(_ text: String) {
        guard let d = defaults else { return }
        lock.lock(); defer { lock.unlock() }
        var queue = pending(d)
        guard let index = queue.firstIndex(of: text) else { return }
        queue.remove(at: index)
        d.set(queue, forKey: queueKey)
        d.removeObject(forKey: key)
    }

    static var hasPending: Bool { defaults.map { !pending($0).isEmpty } ?? false }

    private static func pending(_ d: UserDefaults) -> [String] {
        var queue = d.stringArray(forKey: queueKey) ?? []
        if let legacy = d.string(forKey: key), !legacy.isEmpty { queue.insert(legacy, at: 0) }
        return queue
    }
}
#endif
