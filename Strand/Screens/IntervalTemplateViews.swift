import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// Intervals in every workout (owner 2026-12-12): the picker in the start panel, the list of templates in the training
// settings, and the editor (warm-up, blocks of work and recovery repeated, cool-down; a step ends by time, distance or
// pulse with a longest time; an optional zone). The templates and every word come from the core (`IntervalLibrary`,
// `IntervalText`); choosing one writes its phases as the next workout's plan (`WorkoutGuidancePreferences`).
//
// Analysis migration required: no.

/// Loads the templates the start panel and the settings list show.
@MainActor
final class IntervalTemplateModel: ObservableObject {
    @Published private(set) var builtIns: [IntervalTemplate] = IntervalTemplate.builtIns
    @Published private(set) var own: [IntervalTemplate] = []
    @Published private(set) var studio: IntervalTemplate?
    /// Today's guided workouts from the wearer's intervals.icu plan (`IntervalsICUPlan`), offered first. Read from
    /// the kept plan against the current zones, so they show offline after the last fetch; empty until connected.
    @Published private(set) var intervalsICU: [IntervalTemplate] = []

    func load(repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        let legacy = WorkoutGuidancePreferences.templates()
        if !legacy.isEmpty {
            let adopted = await IntervalLibrary.adoptLegacy(legacy.map {
                (id: $0.id.uuidString, name: $0.name, phases: $0.phases)
            }, store: store)
            WorkoutGuidancePreferences.deleteTemplates(ids: Set(legacy.map(\.id).filter {
                adopted.contains($0.uuidString)
            }))
        }
        own = await IntervalLibrary.own(store: store)
        studio = await IntervalLibrary.studioToday(store: store)
        if IntervalsICUApp.isConnected {
            intervalsICU = await IntervalsICUPlan.templates(for: Date(), cache: IntervalsICUApp.planCache,
                                                            zones: IntervalsICUApp.currentZones())
        } else {
            intervalsICU = []
        }
    }

    func save(_ t: IntervalTemplate, repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        await IntervalLibrary.save(t, store: store)
        own = await IntervalLibrary.own(store: store)
    }

    func delete(_ id: String, repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        await IntervalLibrary.delete(id: id, store: store)
        own = await IntervalLibrary.own(store: store)
    }

    func template(id: String) -> IntervalTemplate? {
        if studio?.id == id { return studio }
        return (intervalsICU + builtIns + own).first { $0.id == id }
    }
}

/// The start panel's "With intervals" row: none, today's Studio session, the built-ins and the wearer's own, then
/// "New template" and "Edit". The choice becomes the plan the workout starts with.
struct IntervalStartPicker: View {
    let gpsEnabled: Bool
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = IntervalTemplateModel()
    @AppStorage(WorkoutGuidancePreferences.enabledKey) private var planEnabled = false
    @AppStorage(WorkoutGuidancePreferences.selectedTemplateKey) private var selectedID = ""
    @State private var editing: IntervalTemplate?
    @State private var listing = false

    private var selected: IntervalTemplate? { planEnabled ? model.template(id: selectedID) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Menu {
                Button(IntervalText.none) { choose(nil) }
                if !model.intervalsICU.isEmpty {
                    Section(String(localized: "From intervals.icu")) {
                        ForEach(model.intervalsICU) { t in Button(t.name) { choose(t) } }
                    }
                }
                if let studio = model.studio {
                    Section { Button(IntervalText.name(studio)) { choose(studio) } }
                }
                Section(IntervalText.builtInSection) {
                    ForEach(model.builtIns) { t in Button(IntervalText.name(t)) { choose(t) } }
                }
                if !model.own.isEmpty {
                    Section(IntervalText.ownSection) {
                        ForEach(model.own) { t in Button(t.name) { choose(t) } }
                    }
                }
                Section {
                    Button(IntervalText.newTemplate, systemImage: "plus") {
                        editing = IntervalTemplate.blank(name: IntervalText.newTemplateName)
                    }
                    Button(IntervalText.edit, systemImage: "pencil") { listing = true }
                }
            } label: {
                HStack(spacing: NoopMetrics.space2) {
                    Label(IntervalText.title, systemImage: "repeat")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: NoopMetrics.space2)
                    Text(selected.map(IntervalText.name) ?? IntervalText.none)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.accent)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            if let selected {
                Text(selected.requiresGPS && !gpsEnabled ? IntervalText.needsGPS : IntervalText.summary(selected))
                    .font(StrandFont.footnote)
                    .foregroundStyle(selected.requiresGPS && !gpsEnabled ? StrandPalette.statusWarningForeground
                                                                          : StrandPalette.textSecondary)
            }
        }
        .task { await model.load(repo: repo) }
        .sheet(item: $editing) { t in
            IntervalTemplateEditorView(template: t) { saved in
                Task {
                    await model.save(saved, repo: repo)
                    choose(saved)
                }
            }
        }
        .sheet(isPresented: $listing, onDismiss: { Task { await model.load(repo: repo) } }) {
            IntervalTemplatesView(standalone: true)
        }
    }

    private func choose(_ t: IntervalTemplate?) {
        guard let t else {
            planEnabled = false
            return
        }
        selectedID = t.id
        WorkoutGuidancePreferences.save(WorkoutGuidance(phases: t.phases))
        planEnabled = true
    }
}

/// The training settings' "Interval templates": the built-ins to look at or copy, the wearer's own to change.
struct IntervalTemplatesView: View {
    /// True when presented as its own sheet (from the start panel): it then brings its stack and a Done button.
    var standalone = false
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = IntervalTemplateModel()
    @State private var editing: IntervalTemplate?

    var body: some View {
        if standalone { NavigationStack { list.toolbar { ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() } } } } }
        else { list }
    }

    private var list: some View {
            Form {
                Section(IntervalText.ownSection) {
                    ForEach(model.own) { t in row(t) { editing = t } }
                        .onDelete { offsets in
                            let ids = offsets.map { model.own[$0].id }
                            Task { for id in ids { await model.delete(id, repo: repo) } }
                        }
                    Button(IntervalText.newTemplate, systemImage: "plus") {
                        editing = IntervalTemplate.blank(name: IntervalText.newTemplateName)
                    }
                }
                Section {
                    ForEach(model.builtIns) { t in
                        row(t) { editing = t.ownCopy(name: IntervalText.name(t)) }
                    }
                } header: {
                    Text(IntervalText.builtInSection)
                } footer: {
                    Text(IntervalText.copyToEdit)
                }
            }
            .tint(StrandPalette.accent)
            .forgeListBackground()
            .navigationTitle(IntervalText.templatesTitle)
            .task { await model.load(repo: repo) }
            .sheet(item: $editing) { t in
                IntervalTemplateEditorView(template: t) { saved in Task { await model.save(saved, repo: repo) } }
            }
    }

    private func row(_ t: IntervalTemplate, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(IntervalText.name(t)).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                Text(IntervalText.summary(t)).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }
}

/// One template in blocks: warm-up, work and recovery ×n (as many blocks as wanted, never nested), cool-down.
struct IntervalTemplateEditorView: View {
    @State var template: IntervalTemplate
    let onSave: (IntervalTemplate) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(IntervalText.name) {
                    TextField(IntervalText.name, text: $template.name)
                }
                Section {
                    Toggle(IntervalText.warmup, isOn: Binding(
                        get: { template.warmup != nil },
                        set: { template.warmup = $0 ? .init(kind: .warmup, seconds: 600, targetZone: 2) : nil }))
                    if let shown = template.warmup {
                        IntervalPhaseEditor(phase: phase(\.warmup, shown: shown))
                    }
                }
                ForEach(template.blocks.indices, id: \.self) { i in
                    let shown = template.blocks[i]
                    let current = block(i, shown: shown)
                    Section {
                        Stepper(value: current.repeats, in: 1...IntervalTemplate.Block.maxRepeats) {
                            Text(IntervalText.repeats(shown.repeats)).font(StrandFont.headline)
                        }
                        Text(IntervalText.work).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        IntervalPhaseEditor(phase: current.work)
                        Toggle(IntervalText.recovery, isOn: Binding(
                            get: { current.wrappedValue.recovery != nil },
                            set: { current.wrappedValue.recovery = $0 ? .init(kind: .recovery, seconds: 120,
                                                                               targetZone: 1) : nil }))
                        if let recovery = shown.recovery {
                            IntervalPhaseEditor(phase: Binding(
                                get: { current.wrappedValue.recovery ?? recovery },
                                set: { if current.wrappedValue.recovery != nil { current.wrappedValue.recovery = $0 } }))
                        }
                        if template.blocks.count > 1 {
                            Button(role: .destructive) {
                                if template.blocks.indices.contains(i) { template.blocks.remove(at: i) }
                            } label: {
                                Label(IntervalText.removeBlock, systemImage: "trash")
                            }
                        }
                    }
                }
                Section {
                    Button(IntervalText.addBlock, systemImage: "plus") {
                        template.blocks.append(.init(work: .init(kind: .work, seconds: 60, targetZone: 4),
                                                     recovery: .init(kind: .recovery, seconds: 60, targetZone: 1)))
                    }
                }
                Section {
                    Toggle(IntervalText.cooldown, isOn: Binding(
                        get: { template.cooldown != nil },
                        set: { template.cooldown = $0 ? .init(kind: .cooldown, seconds: 300, targetZone: 1) : nil }))
                    if let shown = template.cooldown {
                        IntervalPhaseEditor(phase: phase(\.cooldown, shown: shown))
                    }
                } footer: {
                    Text(IntervalText.summary(template))
                }
            }
            .tint(StrandPalette.accent)
            .forgeListBackground()
            .navigationTitle(IntervalText.name(template))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(IntervalText.save) {
                        onSave(template)
                        dismiss()
                    }
                    .disabled(!template.isValid)
                }
            }
        }
    }
}

extension IntervalTemplateEditorView {
    /// A warm-up or cool-down that SwiftUI may still read after it was switched off: the read falls back to the
    /// phase last shown and a write into a gone one is dropped.
    private func phase(_ path: WritableKeyPath<IntervalTemplate, WorkoutGuidance.Phase?>,
                       shown: WorkoutGuidance.Phase) -> Binding<WorkoutGuidance.Phase> {
        Binding(get: { template[keyPath: path] ?? shown },
                set: { if template[keyPath: path] != nil { template[keyPath: path] = $0 } })
    }

    /// A block by its place, safe while a removed one is still on screen.
    private func block(_ i: Int, shown: IntervalTemplate.Block) -> Binding<IntervalTemplate.Block> {
        Binding(get: { template.blocks.indices.contains(i) ? template.blocks[i] : shown },
                set: { if template.blocks.indices.contains(i) { template.blocks[i] = $0 } })
    }
}

/// One phase of a template: how it ends (time, distance, or pulse with a longest time) and its zone.
struct IntervalPhaseEditor: View {
    @Binding var phase: WorkoutGuidance.Phase
    @AppStorage(UnitPrefs.systemKey) private var units = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceUnits = ""
    private var system: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: units) ?? .metric, override: distanceUnits)
    }

    private enum Ending: Hashable { case time, distance, pulse }

    private var ending: Ending {
        if phase.untilBpm != nil { return .pulse }
        return phase.meters != nil ? .distance : .time
    }

    var body: some View {
        Picker(IntervalText.endsBy, selection: Binding(get: { ending }, set: { setEnding($0) })) {
            Text(IntervalText.byTime).tag(Ending.time)
            Text(IntervalText.byDistance).tag(Ending.distance)
            Text(IntervalText.byPulse).tag(Ending.pulse)
        }
        .pickerStyle(.segmented)
        switch ending {
        case .time:
            Stepper(value: Binding(get: { phase.seconds ?? 60 }, set: { phase.seconds = $0 }),
                    in: 5...3600, step: (phase.seconds ?? 60) < 60 ? 5 : 15) {
                Text(ActiveWorkoutClock.clock(Int(phase.seconds ?? 60))).font(StrandFont.headline).monospacedDigit()
            }
        case .distance:
            Stepper(value: Binding(get: { phase.meters ?? 400 }, set: { phase.meters = $0 }), in: 50...20000, step: 50) {
                Text(UnitFormatter.distanceFromMeters(phase.meters ?? 400, system: system))
                    .font(StrandFont.headline).monospacedDigit()
            }
        case .pulse:
            Stepper(value: Binding(get: { phase.untilBpm ?? 120 }, set: { phase.untilBpm = $0 }), in: 80...180, step: 5) {
                Text(IntervalText.untilPulse(phase.untilBpm ?? 120)).font(StrandFont.headline).monospacedDigit()
            }
            Stepper(value: Binding(get: { phase.seconds ?? 180 }, set: { phase.seconds = $0 }), in: 30...1800, step: 15) {
                Text("\(IntervalText.maxTime): \(ActiveWorkoutClock.clock(Int(phase.seconds ?? 180)))")
                    .font(StrandFont.subhead).monospacedDigit()
            }
        }
        Picker(IntervalText.zone, selection: $phase.targetZone) {
            Text(IntervalText.noZone).tag(Int?.none)
            ForEach(1...5, id: \.self) { z in Text(IntervalText.zoneNumber(z)).tag(Int?.some(z)) }
        }
    }

    private func setEnding(_ e: Ending) {
        switch e {
        case .time: phase.meters = nil; phase.untilBpm = nil; phase.seconds = phase.seconds ?? 60
        case .distance: phase.seconds = nil; phase.untilBpm = nil; phase.meters = 400
        case .pulse: phase.meters = nil; phase.untilBpm = 120; phase.seconds = max(phase.seconds ?? 180, 30)
        }
    }
}
