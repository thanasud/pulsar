import Foundation
import StrandAnalytics
import WhoopStore

/// Everything the Trends page is built from, read once: the three scores, the measures of "What changed", the slow
/// values and the events its lines are marked with. A range, the balance and the day-before switch are drawn from this
/// without another read. One read for both phones and the Mac (Android: op `trends.page`).
///
/// Only stored values are read, nothing is scored and nothing is stored. Analysis migration required: no.
public struct TrendsPageInput: Equatable, Sendable {
    public var scores = TrendsScores()
    /// The measures in the order the page lists them.
    public var measures: [TrendsChangeEngine.Series] = []
    /// Measured VO₂max from the phone's health store, or the weekly estimate where there is no measurement.
    public var vo2max: TrendsChangeEngine.Series?
    /// Strap changes, days noted as sick, trips, alcohol and moves to another time zone. Gaps are found per range.
    public var markers: [TrendsMarker] = []
    /// Days with any stored score or measure, for the gaps.
    public var dataDays: Set<String> = []
    /// The first calculated day of each score after an imported history (`ImportedHistoryEnd`).
    public var importEnds: [ImportedHistoryEnd.Score: String] = [:]

    public init() {}
    public var isEmpty: Bool { scores == TrendsScores() && measures.allSatisfy(\.values.isEmpty) }
    public func values(_ key: String) -> [String: Double] { measures.first { $0.key == key }?.values ?? [:] }
}

public enum TrendsPageRead {
    /// The measures besides the scores, in the page's order. Weight has a resolver of its own.
    static let measureKeys = ["hrv", "rhr", "sleep_total_min", "sleep_consistency", "resp_rate", "skin_temp", "stress", "steps"]
    public static let weightKey = "weight"

    public static func input(reader: StoreReader, today: String, suppressedSleepWakeDays: Set<String> = []) async -> TrendsPageInput {
        await WhoopStore.sharingReads {
            await read(reader: reader, today: today, suppressed: suppressedSleepWakeDays)
        }
    }

    private static func read(reader: StoreReader, today: String, suppressed: Set<String>) async -> TrendsPageInput {
        let from = "2000-01-01"
        let rows = await reader.dailyRows(from: from, to: today)
        let series = await reader.exploreSeries(keys: ["recovery", "strain", "sleep_performance"] + measureKeys,
                                                source: MetricResolver.whoopSource, from: from, to: today, dailyRows: rows,
                                                suppressedSleepWakeDays: suppressed)
        func values(_ key: String) -> [String: Double] { byDay(series[key] ?? []) }

        var input = TrendsPageInput()
        input.scores = TrendsScores(charge: values("recovery"), effort: values("strain"), rest: values("sleep_performance"))
        input.measures = measureKeys.map { .init(key: $0, source: MetricResolver.whoopSource, values: values($0), growsOverDay: $0 == "steps") }
        let weights = await WeightSeries.series(reader: reader, from: from, to: today)
        input.measures.append(.init(key: weightKey, source: WhatChanged.weightSource,
                                    values: byDay(weights.map { ($0.day, $0.value) }), sparse: true))
        input.vo2max = await vo2max(reader: reader, from: from, to: today)
        input.dataDays = Set(input.scores.charge.keys).union(input.scores.effort.keys).union(input.scores.rest.keys)
        input.importEnds = await ImportedHistoryEnd.read(reader: reader, to: today)

        let devices = (try? DeviceRegistryStore(dbQueue: reader.store.registryWriter).all()) ?? []
        let answers = await JournalAnswers.read(reader: reader, from: from, to: today)
        let clock = await JetLagBook(store: reader.store).state()
        input.markers = strapChanges(devices, firstDataDay: input.scores.earliestDay)
            + journalMarkers(answers) + timeZoneMoves(clock, today: today)
        return input
    }

    private static func byDay(_ points: [(day: String, value: Double)]) -> [String: Double] {
        Dictionary(points.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    /// The measurement where the phone has one, the weekly estimate otherwise; never the two in one line.
    private static func vo2max(reader: StoreReader, from: String, to: String) async -> TrendsChangeEngine.Series? {
        let measured = (try? await PhoneHealthReads.vo2max(store: reader.store, from: from, to: to)) ?? []
        if let last = measured.last {
            return .init(key: "vo2max", source: last.source, values: byDay(measured.map { ($0.day, $0.value) }), sparse: true)
        }
        let estimate = await reader.exploreSeries(key: "vo2max_est", source: MetricResolver.whoopSource, from: from, to: to,
                                                  dailyRows: [], suppressedSleepWakeDays: [])
        return estimate.isEmpty ? nil : .init(key: "vo2max_est", source: MetricResolver.whoopSource, values: byDay(estimate), sparse: true)
    }

    // MARK: - Events

    /// A wearable that tracks sleep and was paired after another one: from that day on a different sensor may be behind
    /// the readings. Chest straps and gym machines track no sleep, an import is no sensor. One paired before the first
    /// stored day changed nothing on the page.
    static func strapChanges(_ devices: [PairedDevice], firstDataDay: String?) -> [TrendsMarker] {
        guard let firstDataDay else { return [] }
        return devices.filter { ($0.sourceKind == .liveBLE || $0.sourceKind == .historyBLE) && $0.capabilities.contains(.sleep) }
            .sorted { $0.addedAt < $1.addedAt }.dropFirst()
            .compactMap { device in
                let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(device.addedAt)))
                return day > firstDataDay ? TrendsMarker(kind: .strapChange, firstDay: day, detail: device.displayName) : nil
            }
    }

    /// What the wearer answered with yes in the journal: sick, travelling, alcohol.
    static func journalMarkers(_ answers: [JournalEntry]) -> [TrendsMarker] {
        func days(_ key: String) -> [String] { answers.filter { $0.question == key && $0.answeredYes }.map(\.day) }
        return TrendsPatternEngine.stretches(days("sick"), kind: .sick)
            + TrendsPatternEngine.stretches(days("travel"), kind: .travel)
            + TrendsPatternEngine.stretches(days("alcohol"), kind: .alcohol)
    }

    /// The moves to another time zone the phone noticed (`JetLag`): the last one, and the trip on record once begun.
    static func timeZoneMoves(_ state: JetLag.State, today: String) -> [TrendsMarker] {
        let trip = state.trip.flatMap { $0.source == .detected ? $0.startDay : nil }
        return Set([state.body?.day, trip].compactMap { $0 }).filter { $0 <= today }.sorted()
            .map { TrendsMarker(kind: .timeZone, firstDay: $0) }
    }
}
