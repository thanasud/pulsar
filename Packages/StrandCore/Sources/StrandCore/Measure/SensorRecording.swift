import Foundation
import StrandTraining
import WhoopStore

// SensorRecording.swift: the one recording that runs beside a workout, with its file. The packets are written down as
// they came, so a workout that survives a crash of the app gets its sensor values back by reading them again.
//
// The file holds the sensor's own bytes and a number per sensor, nothing about the wearer. It is deleted when the
// workout is saved or thrown away.
//
// Analysis migration required: no.

public final class SensorRecording: @unchecked Sendable {
    public static let shared = SensorRecording()

    private let lock = NSLock()
    private var recorder = SensorRecorder()
    private var file: URL?
    private var handle: FileHandle?
    private var pending = ""
    private var flushedAt = 0.0
    private var numbers: [String: Int] = [:]
    /// Start of the workout this belongs to, unix seconds.
    private var startTs: Int?
    /// What the workout before measured when the next one began before it was saved. It waits here for its `finish`.
    private var unsaved: (startTs: Int, readings: [MeasuredKind: [MeasuredSample]])?

    /// Bytes a journal may reach: about 40 hours of one sensor. Beyond it the recording goes on in memory only.
    static let maxBytes: UInt64 = 40_000_000
    static let flushEvery = 5.0

    public init() {}

    public var isRecording: Bool { lock.withLock { recorder.isRecording } }

    /// A workout started. With `file` its packets survive a crash. What a recording before it measured stays until that
    /// workout is saved or a third one begins.
    public func begin(startTs: Int, file: URL?) {
        lock.withLock {
            unsaved = self.startTs.flatMap { old in recorder.isRecording && old != startTs ? (old, recorder.readings()) : nil }
            close(delete: true)
            recorder = SensorRecorder(isRecording: true)
            self.startTs = startTs
            guard let file else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: file.path, contents: Data("S \(startTs)\n".utf8)) else { return }
            open(file)
        }
    }

    /// The app came back with a workout still running: reads its packets again. False when the file belongs to another
    /// workout or is missing; then a new, empty recording runs.
    @discardableResult
    public func restore(startTs: Int, file: URL) -> Bool {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              text.hasPrefix("S \(startTs)\n") else { begin(startTs: startTs, file: file); return false }
        lock.withLock {
            close(delete: false)
            recorder = Self.replay(text)
            self.startTs = startTs
            open(file)
            // The sensors get new numbers from here; the old ones may be other devices by now.
            next = (Self.highestNumber(text) ?? -1) + 1
        }
        return true
    }

    private var next = 0

    public func packet(sensor: String, uuid16: String, _ bytes: [UInt8], at: Double) {
        lock.withLock {
            guard recorder.packet(sensor: number(sensor), uuid16: uuid16, bytes, at: at) else { return }
            guard recorder.isRecording, !recorder.isPaused else { return }
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            write("P \(number(sensor)) \(uuid16) \(Int(at * 10)) \(hex)\n", at: at)
        }
    }

    public func disconnected(sensor: String, at: Double) {
        lock.withLock {
            recorder.disconnected(number(sensor))
            if recorder.isRecording { write("D \(number(sensor))\n", at: at) }
        }
    }

    public func setPaused(_ paused: Bool, at: Double) {
        lock.withLock {
            guard recorder.isPaused != paused else { return }
            recorder.setPaused(paused)
        }
    }

    public func live(at now: Double) -> SensorRecorder.Live { lock.withLock { recorder.live(at: now) } }

    /// The workout was thrown away. With `end` only a recording that began before it goes: another workout may run by now.
    public func discard(startedBefore end: Int = .max) {
        lock.withLock { if (startTs ?? 0) < end { drop() } }
    }

    private func drop() { close(delete: true); recorder = SensorRecorder(); startTs = nil }

    /// The workout was saved under `key`: stores what the sensors measured with it. Returns the kinds stored, empty when
    /// no sensor said anything. The file goes only after the values are safe.
    @discardableResult
    public func finish(for key: WorkoutKey, endTs: Int, store: WhoopStore) async throws -> [MeasuredKind] {
        let readings: [MeasuredKind: [MeasuredSample]] = lock.withLock {
            if let u = unsaved, u.startTs == key.startTs { return u.readings }
            // A guided session starts its recording a moment before or after its own start, so not the start decides but
            // whether the recording began before this workout ended. One that began later belongs to the next workout.
            guard recorder.isRecording, let began = startTs, began < endTs else { return [:] }
            flush()
            return recorder.readings()
        }
        var kinds: [MeasuredKind] = []
        if !readings.isEmpty {
            kinds = try await SessionMeasures.save(readings, source: .bluetooth, for: key, endTs: endTs, store: store)
        }
        // Only this workout's values go: another one may have the recorder by now, also one begun during the save.
        lock.withLock {
            if unsaved?.startTs == key.startTs { unsaved = nil }
            if let began = startTs, began < endTs { drop() }
        }
        return kinds
    }

    // MARK: - File (inside the lock)

    /// A short number instead of the device's address or name, so the file says nothing about the wearer's devices.
    private func number(_ sensor: String) -> String {
        if let n = numbers[sensor] { return String(n) }
        numbers[sensor] = next; next += 1
        return String(next - 1)
    }

    private func open(_ url: URL) {
        file = url
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    private func write(_ line: String, at: Double) {
        guard handle != nil else { return }
        pending += line
        if abs(at - flushedAt) >= Self.flushEvery { flush(); flushedAt = at }
    }

    private func flush() {
        guard !pending.isEmpty, let handle else { return }
        if let size = try? handle.offset(), size < Self.maxBytes { try? handle.write(contentsOf: Data(pending.utf8)) }
        pending = ""
    }

    private func close(delete: Bool) {
        if !delete { flush() }
        try? handle?.close()
        handle = nil; pending = ""; flushedAt = 0; numbers = [:]; next = 0
        if delete, let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    static func replay(_ text: String) -> SensorRecorder {
        var r = SensorRecorder(isRecording: true)
        for line in text.split(separator: "\n") {
            let p = line.split(separator: " ")
            if p.count == 2, p[0] == "D" { r.disconnected(String(p[1])) }
            // A line cut off by the crash is skipped, not guessed.
            guard p.count == 5, p[0] == "P", let tenths = Double(p[3]), let bytes = hex(p[4]) else { continue }
            r.packet(sensor: String(p[1]), uuid16: String(p[2]), bytes, at: tenths / 10)
        }
        return r
    }

    static func highestNumber(_ text: String) -> Int? {
        text.split(separator: "\n").compactMap { line in
            let p = line.split(separator: " ")
            return p.count == 5 && p[0] == "P" ? Int(p[1]) : nil
        }.max()
    }

    private static func hex(_ s: Substring) -> [UInt8]? {
        guard s.count.isMultiple(of: 2) else { return nil }
        var out: [UInt8] = [], i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            guard let b = UInt8(s[i..<j], radix: 16) else { return nil }
            out.append(b); i = j
        }
        return out
    }
}
