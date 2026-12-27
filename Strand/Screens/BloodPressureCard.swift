import Charts
import StrandDesign
import SwiftUI
import WhoopStore

/// Blood pressure on the Health records page: both numbers of every reading over time on one mmHg axis, and on the
/// iPhone the switch that reads them from Apple Health. The numbers are shown, never judged here.
struct BloodPressureCard: View {
    @EnvironmentObject private var repo: Repository
    @State private var course = BloodPressureCourse(readings: [])
    @State private var span: Span = .quarter
    @State private var spanChosen = false
    @State private var selected: Date?
    #if os(iOS)
    @State private var on = BloodPressureImport.isOn
    @State private var busy = false
    @State private var outcome: BloodPressureImport.Outcome?
    #endif

    enum Span: Int, CaseIterable, Hashable {
        case month = 30, quarter = 90, year = 365, all = 0
        var label: String {
            switch self {
            case .month: return String(localized: "30 days")
            case .quarter: return String(localized: "90 days")
            case .year: return String(localized: "1 year")
            case .all: return String(localized: "All")
            }
        }
    }

    var body: some View {
        Group {
            if showsCard {
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        Text("Blood pressure").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        if !course.readings.isEmpty { chartBlock }
                        #if os(iOS)
                        if BloodPressureImport.isAvailable { importRow }
                        #endif
                    }
                }
            }
        }
        .taskEvenWhileEmpty(id: repo.refreshSeq) { await load() }
        #if os(iOS)
        .taskEvenWhileEmpty { if on { outcome = await BloodPressureImport.refresh(repo: repo) } }
        #endif
    }

    private var showsCard: Bool {
        #if os(iOS)
        return !course.readings.isEmpty || BloodPressureImport.isAvailable
        #else
        return !course.readings.isEmpty
        #endif
    }

    private func load() async {
        guard let store = await repo.storeHandle(),
              let next = try? await store.bloodPressureCourse(deviceId: repo.deviceId) else { return }
        course = next
        // Until the wearer picks a span, the page opens on one that shows a course.
        if !spanChosen { span = [Span.quarter, .year].first { course(in: $0).readings.count > 1 } ?? .all }
    }

    private func course(in span: Span) -> BloodPressureCourse {
        guard span != .all, let start = Calendar.current.date(byAdding: .day, value: -span.rawValue, to: Date()) else { return course }
        let from = Repository.localDayKey(start)
        return BloodPressureCourse(readings: course.readings.filter { $0.day >= from })
    }

    // MARK: - Chart

    @ViewBuilder private var chartBlock: some View {
        let shown = course(in: span)
        let reading = picked(shown) ?? shown.readings.last
        if let reading {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: [reading.systolic, reading.diastolic].map { "\(Int($0.rounded()))" }.joined(separator: " / "))
                        .font(StrandFont.number(24)).foregroundStyle(StrandPalette.textPrimary)
                    Text(verbatim: Self.unit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
                Text(verbatim: LabBookView.localDay(key: reading.day))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
        SegmentedPillControl(Span.allCases, selection: Binding(get: { span }, set: { span = $0; spanChosen = true; selected = nil }),
                             adaptsToAvailableWidth: true) { $0.label }
        if shown.readings.isEmpty {
            Text("No reading in this period.").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
        } else {
            chart(shown)
            HStack(spacing: NoopMetrics.space3) {
                key("Systolic", Self.systolic)
                key("Diastolic", Self.diastolic)
            }
            .accessibilityHidden(true)
        }
    }

    private static let unit = "mmHg"
    private static var systolic: Color { StrandPalette.metricRose }
    private static var diastolic: Color { StrandPalette.metricCyan }

    private func key(_ name: LocalizedStringKey, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
        }
    }

    private func date(_ reading: BloodPressureReading) -> Date { Date(timeIntervalSince1970: TimeInterval(reading.takenAt)) }

    private func picked(_ shown: BloodPressureCourse) -> BloodPressureReading? {
        guard let selected else { return nil }
        return shown.readings.min { abs(date($0).timeIntervalSince(selected)) < abs(date($1).timeIntervalSince(selected)) }
    }

    private func chart(_ shown: BloodPressureCourse) -> some View {
        let ticks = shown.ticks
        let systolicName = String(localized: "Systolic"), diastolicName = String(localized: "Diastolic")
        let base = Chart {
            ForEach(Array(shown.readings.enumerated()), id: \.offset) { _, reading in
                LineMark(x: .value("Date", date(reading)), y: .value("mmHg", reading.systolic), series: .value("Kind", "systolic"))
                    .foregroundStyle(Self.systolic)
                    .accessibilityHidden(true)
                PointMark(x: .value("Date", date(reading)), y: .value("mmHg", reading.systolic))
                    .foregroundStyle(Self.systolic).symbolSize(28)
                    .accessibilityLabel(Text(verbatim: [systolicName, LabBookView.localDay(key: reading.day)].joined(separator: ", ")))
                LineMark(x: .value("Date", date(reading)), y: .value("mmHg", reading.diastolic), series: .value("Kind", "diastolic"))
                    .foregroundStyle(Self.diastolic)
                    .accessibilityHidden(true)
                PointMark(x: .value("Date", date(reading)), y: .value("mmHg", reading.diastolic))
                    .foregroundStyle(Self.diastolic).symbolSize(28)
                    .accessibilityLabel(Text(verbatim: [diastolicName, LabBookView.localDay(key: reading.day)].joined(separator: ", ")))
            }
            if let reading = picked(shown) {
                RuleMark(x: .value("Date", date(reading))).foregroundStyle(StrandPalette.hairline)
            }
        }
        .chartYScale(domain: Double(ticks.first ?? 40)...Double(ticks.last ?? 180))
        .chartYAxis {
            AxisMarks(position: .trailing, values: ticks) { value in
                AxisGridLine().foregroundStyle(StrandPalette.hairline)
                AxisValueLabel { if let v = value.as(Int.self) { Text(verbatim: "\(v)") } }
            }
        }
        .chartYAxisLabel(position: .top, alignment: .trailing) { Text(verbatim: Self.unit).font(StrandFont.caption) }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(StrandPalette.hairline)
                AxisValueLabel {
                    if let day = value.as(Date.self) {
                        Text(verbatim: day.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale)))
                    }
                }
            }
        }
        .frame(height: 180)
        #if os(iOS)
        return base.chartXSelection(value: $selected)
        #else
        return base
        #endif
    }

    // MARK: - Apple Health

    #if os(iOS)
    private var importRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { on }, set: { flip($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Read from Apple Health").font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                    Text("NOOP only reads the readings. Your own entries stay as they are.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(StrandPalette.accent)
            .disabled(busy)
            if on, let line = outcomeLine {
                Text(line).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var outcomeLine: String? {
        switch outcome {
        case .read(0): return String(localized: "No reading arrived from Apple Health. Access is in the Health app under Sharing, Apps, NOOP.")
        case .failed: return String(localized: "Apple Health could not be read just now.")
        case .read, nil: return nil
        }
    }

    private func flip(_ wanted: Bool) {
        busy = true
        Task {
            if wanted {
                outcome = await BloodPressureImport.turnOn(repo: repo)
                on = BloodPressureImport.isOn
            } else {
                on = false
                outcome = nil
                await BloodPressureImport.turnOff(repo: repo)
            }
            busy = false
        }
    }
    #endif
}
