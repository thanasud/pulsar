import Foundation

/// Plain (non-observable) holder of numbers typed into the logger's set fields and not yet written.
/// Commits synchronously on blur, Done, set check, plate calculator, Finish, backgrounding, or
/// after 0.6 s of idle typing so the logger never redraws on every keystroke and never loses input.
@MainActor
public final class TypedFieldCoordinator<Field: Hashable> {
    private var pending: [Field: (text: String, commit: (String) -> Void)] = [:]
    private var debounceTasks: [Field: Task<Void, Never>] = [:]

    public init() {}

    /// Each field keeps its own text and its own writer, so one field can never write another's number.
    public func textChanged(_ field: Field, text: String, commit: @escaping (String) -> Void) {
        pending[field] = (text, commit)
        debounceTasks[field]?.cancel()
        debounceTasks[field] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.commit(field)
        }
    }

    public func commit(_ field: Field) {
        debounceTasks.removeValue(forKey: field)?.cancel()
        guard let entry = pending.removeValue(forKey: field) else { return }
        entry.commit(entry.text)
    }

    public func commitAll() {
        for field in Array(pending.keys) { commit(field) }
    }
}
