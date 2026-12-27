#if canImport(AppKit)
import AppKit
import SwiftUI
import XCTest
@testable import StrandDesign

/// A card that starts empty loads, appears, and costs the page nothing while it is empty. Hosted in a real window,
/// because that is the only place SwiftUI runs a task at all.
@MainActor
final class TaskEvenWhileEmptyTests: XCTestCase {
    private final class Log: ObservableObject {
        var plain = 0
        var loads: [Int] = []
        var cancelled = 0
        @Published var id = 0
        @Published var answer: String?
        @Published var shows = true
        /// The places of the two lines around the card.
        var top: CGFloat = 0, bottom: CGFloat = 0
        var gap: CGFloat { bottom - top }
    }

    private struct Card: View {
        @ObservedObject var log: Log
        @State private var words: String?
        var body: some View {
            Group { if let words { Text(words).frame(height: 40) } }
                .taskEvenWhileEmpty(id: log.id) {
                    log.loads.append(log.id)
                    words = log.answer
                    do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { log.cancelled += 1 }
                }
        }
    }

    /// The shape the modifier replaces.
    private struct DeadCard: View {
        let log: Log
        @State private var words: String?
        var body: some View {
            Group { if let words { Text(words) } }
                .task { log.plain += 1; words = "loaded" }
        }
    }

    private struct Page: View {
        @ObservedObject var log: Log
        let card: Bool
        let lazy: Bool
        var body: some View {
            ScrollView {
                if lazy { LazyVStack(spacing: 14) { rows } } else { VStack(spacing: 14) { rows } }
            }
            .frame(width: 300, height: 300)
        }
        @ViewBuilder private var rows: some View {
            line { log.top = $0 }
            if card, log.shows { Card(log: log) }
            line { log.bottom = $0 }
        }
        private func line(_ note: @escaping (CGFloat) -> Void) -> some View {
            Color.clear.frame(height: 20).background(GeometryReader { g in
                let y = g.frame(in: .global).minY
                Color.clear.onAppear { note(y) }.onChangeCompat(of: y) { note($0) }
            })
        }
    }

    private var windows: [NSWindow] = []

    private func host(_ view: some View) {
        let window = NSWindow(contentRect: NSRect(x: -4_000, y: -4_000, width: 300, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        windows.append(window)
    }

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows = []
    }

    private func wait(until done: () -> Bool) async {
        for _ in 0..<60 where !done() { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    func testAnEmptyCardLoadsAndLeavesThePageAsItIsWithoutIt() async {
        for lazy in [false, true] {
            let with = Log(), without = Log()
            host(Page(log: with, card: true, lazy: lazy))
            host(Page(log: without, card: false, lazy: lazy))
            await wait { with.loads == [0] && without.gap > 0 && with.gap > 0 }
            XCTAssertEqual(with.loads, [0], "lazy \(lazy)")
            XCTAssertEqual(without.gap, 34, accuracy: 0.5)
            XCTAssertEqual(with.gap, without.gap, accuracy: 0.5, "an empty card moved the page, lazy \(lazy)")

            // The next load has something to say: the card stands there, and one more finds nothing again.
            with.answer = "loaded"; with.id = 1
            await wait { with.gap > 80 }
            XCTAssertEqual(with.gap, 34 + 40 + 14, accuracy: 0.5, "lazy \(lazy)")
            with.answer = nil; with.id = 2
            await wait { with.gap < 40 }
            XCTAssertEqual(with.gap, without.gap, accuracy: 0.5, "lazy \(lazy)")
            XCTAssertEqual(with.loads, [0, 1, 2], "one load per id, lazy \(lazy)")

            // Each new id cancelled the load before it, and the card's end cancels the last. A lazy stack keeps a
            // removed card's state for later, so there the last load runs to its end.
            XCTAssertEqual(with.cancelled, 2, "lazy \(lazy)")
            if lazy { continue }
            with.shows = false
            await wait { with.cancelled == 3 }
            XCTAssertEqual(with.cancelled, 3)
        }
    }

    /// Why the modifier exists. If this ever fails, SwiftUI runs the plain task on an empty group and the modifier
    /// and its lint can go.
    func testThePlainTaskStillDoesNotRunOnAnEmptyGroup() async {
        let log = Log(), beside = Log()
        host(VStack { Text("a"); DeadCard(log: log); Card(log: beside) })
        await wait { beside.loads == [0] }
        XCTAssertEqual(beside.loads, [0])
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(log.plain, 0)
    }
}
#endif
