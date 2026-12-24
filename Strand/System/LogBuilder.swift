import Foundation
import StrandAnalytics
import StrandCore
import StrandDesign
import SwiftUI

/// Puts a strap log or a report bundle together and says how far it is, why it failed and when it was stopped.
/// One per screen. The percentages and the reasons are the core's (`LogBuildFlow`, `LogBuildFailure`).
@MainActor
final class LogBuilder: ObservableObject {
    /// Percent done while something is being built, nil otherwise.
    @Published private(set) var percent: Int?
    @Published var failure: LogBuildFailure?
    /// The log came out, but without the part the data store did not answer for.
    @Published private(set) var isPartial = false

    var isBuilding: Bool { percent != nil }

    /// Counts builds, so one that was stopped cannot report into the next.
    private var run = 0
    private var task: Task<Void, Never>?

    /// How long the store may take for one answer, and for all the lines of the strap log together.
    private static let answerSeconds = 5.0
    private static let linesSeconds = 60.0

    func cancel() {
        run += 1
        task?.cancel()
        task = nil
        percent = nil
    }

    /// Clears what the last build said, for a screen that opens anew.
    func reset() {
        cancel()
        failure = nil
        isPartial = false
    }

    /// The strap log with its diagnostic header, offered through the share sheet.
    func shareLog(live: LiveState, repo: Repository) {
        start(.share) { [weak self] id in
            let lines = await self?.lines(repo: repo, id: id)
            guard let self, self.isCurrent(id) else { return }
            self.isPartial = lines == nil
            self.move(.share, .text, 0, id)
            await Task.yield()
            let extra = lines ?? ["(diagnostics left out: the data store did not answer in time)"]
            let text = live.exportableLogText(extraHeaderLines: extra)
            self.finish(id)
            if let error = FileExport.exportText(text, suggestedName: FileExport.timestampedName("noop-strap-log", ext: "txt")) {
                self.failure = LogBuildFailure.of(error)
            }
        }
    }

    private func start(_ flow: LogBuildFlow, _ body: @escaping @MainActor (Int) async -> Void) {
        guard !isBuilding else { return }
        run += 1
        let id = run
        failure = nil
        isPartial = false
        percent = 0
        task = Task { await body(id) }
    }

    private func isCurrent(_ id: Int) -> Bool { id == run && percent != nil }

    private func finish(_ id: Int) {
        guard id == run else { return }
        percent = nil
        task = nil
    }

    private func move(_ flow: LogBuildFlow, _ step: LogBuildStep, _ part: Double, _ id: Int) {
        guard isCurrent(id) else { return }
        percent = max(percent ?? 0, flow.percent(step, part: part))
    }

    private func lines(repo: Repository, id: Int) async -> [String]? {
        await withinSeconds(Self.linesSeconds) { @MainActor [weak self] in
            await DebugDataDiagnostics.dynamicLines(repo: repo) { step, part in
                self?.move(.share, step, part, id)
            }
        }
    }

}

/// The one sentence for each reason a log did not come out.
enum LogBuildWording {
    static func sentence(_ why: LogBuildFailure) -> LocalizedStringKey {
        switch why {
        case .noSpace: return "Your device has no space left for the log. Free some space and try again."
        case .notWritten: return "The log could not be saved. Please try again."
        case .empty: return "There was nothing to put into the log."
        }
    }
}

/// The bar, the way to stop it, and what went wrong. Draws nothing while there is nothing to say.
struct LogBuildStatus: View {
    @ObservedObject var builder: LogBuilder

    var body: some View {
        if let percent = builder.percent {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                ProgressView(value: Double(percent), total: 100).tint(StrandPalette.accent)
                HStack {
                    Text("Preparing the log, \(percent) %")
                        .font(StrandFont.caption.monospacedDigit())
                        .foregroundStyle(StrandPalette.textSecondary)
                    Spacer(minLength: NoopMetrics.space2)
                    Button("Cancel") { builder.cancel() }
                        .buttonStyle(.plain)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.accent)
                }
            }
            .accessibilityElement(children: .contain)
        } else if let why = builder.failure {
            line(LogBuildWording.sentence(why))
        } else if builder.isPartial {
            line("The log is ready, but part of the database did not answer in time and is missing from it.")
        }
    }

    private func line(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
