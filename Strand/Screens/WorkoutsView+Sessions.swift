// The All sessions card of Workouts with its wide and compact rows and grid columns, split out of WorkoutsView.swift.
// Members are internal so the rest of WorkoutsView reaches them.

import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore
import Foundation
import StrandCore

extension WorkoutsView {
    // MARK: - All sessions (one NoopCard, uniform fixed-height rows)

    /// Whether the compact-native session list is used. iPhone (.compact) gets full-width rows; macOS and
    /// iPad regular width keep the fixed-column table byte-identical (#64).
    var usesCompactSessions: Bool {
        #if os(iOS)
        return hSizeClass == .compact
        #else
        return false
        #endif
    }

    func sessionsSection(rows: [WorkoutRow]) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader("All Sessions",
                              overline: "Log",
                              trailing: String(localized: "\(rows.count) total"))
                selectPill(rows: rows)
            }
            if selectionMode { selectionToolbar(rows: rows) }
            NoopCard(padding: 0) {
                if usesCompactSessions {
                    // #64: full-width native rows, no horizontal scroll — the iPhone list reads like the
                    // rest of the app (Apple-Fitness x WHOOP), and the Android weight-column list. The
                    // ••• menu is visible per row + the tap-to-detail is natural, so the old hint caption
                    // (that taught the horizontal-scroll table) is gone here.
                    compactSessionsList(rows: rows)
                } else {
                    // macOS / iPad regular: the fixed-width columns total well over an iPhone's width, but
                    // these windows are wide enough to show it all, so they keep the full-width table.
                    sessionsTable(rows: rows)
                }
            }
            #if os(iOS)
            // iPad regular keeps the table's hint (byte-identical to before); the compact list drops it.
            if !usesCompactSessions {
                Text("Tap a workout for its detail · tap ••• to re-label, edit or delete it.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .padding(.horizontal, 4)
            }
            #endif
        }
    }

    /// #64: the "Select" pill in the All-Sessions header trailing slot toggles multi-select mode. Only
    /// shown when at least one row is selectable (manual / detected); a pure-imported list has nothing to
    /// merge or bulk-delete.
    @ViewBuilder
    func selectPill(rows: [WorkoutRow]) -> some View {
        let anySelectable = rows.contains(where: WorkoutMerge.isSelectable)
        if anySelectable {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    selectionMode.toggle()
                    if !selectionMode { selected.removeAll() }
                }
            } label: {
                Text(selectionMode ? String(localized: "Done") : String(localized: "Select"))
                    .font(StrandFont.footnote)
                    .foregroundStyle(selectionMode ? StrandPalette.effortColor : StrandPalette.accent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(
                        (selectionMode ? StrandPalette.effortColor.opacity(0.14)
                                       : StrandPalette.surfaceInset.opacity(0.6)),
                        in: Capsule())
            }
            .accessibilityLabel(selectionMode
                ? String(localized: "Finish selecting")
                : String(localized: "Select sessions to merge or delete"))
        }
    }

    /// #64: the Merge / Delete / Cancel strip shown above the card in selection mode. Merge needs 2+
    /// eligible rows; Delete needs 1+.
    func selectionToolbar(rows: [WorkoutRow]) -> some View {
        let chosen = rows.filter { selected.contains(selectionKey($0)) }
        let canMerge = WorkoutMerge.canMerge(chosen)
        return HStack(spacing: 10) {
            Button {
                beginMerge(chosen)
            } label: {
                Label(String(localized: "Merge (\(chosen.count))"), systemImage: "arrow.triangle.merge")
                    .font(StrandFont.subhead)
            }
            .disabled(!canMerge)
            .foregroundStyle(canMerge ? StrandPalette.effortColor : StrandPalette.textTertiary)

            Button(role: .destructive) {
                // Several sessions ask first; one goes straight to the undo bar (decision 7, 2026-12-17).
                // A row that is several matches asks before that.
                WorkoutRemoval.run(chosen, repo: repo, ask: { removal = $0 }) {
                    if UndoDelete.needsConfirmation(.workout, count: chosen.count) {
                        confirmingBulkDelete = chosen
                    } else {
                        selectionMode = false; selected.removeAll()
                        deleteWithUndo(chosen)
                    }
                }
            } label: {
                Label(String(localized: "Delete (\(chosen.count))"), systemImage: "trash")
                    .font(StrandFont.subhead)
            }
            .disabled(chosen.isEmpty)
            .foregroundStyle(chosen.isEmpty ? StrandPalette.textTertiary : StrandPalette.metricRose)
            .confirmationDialog(String(localized: "Delete \(confirmingBulkDelete.count) workouts?"),
                                isPresented: Binding(get: { !confirmingBulkDelete.isEmpty },
                                                     set: { if !$0 { confirmingBulkDelete = [] } }),
                                titleVisibility: .visible) {
                Button(String(localized: "Delete"), role: .destructive) {
                    let toDelete = confirmingBulkDelete
                    confirmingBulkDelete = []
                    selectionMode = false; selected.removeAll()
                    deleteWithUndo(toDelete)
                }
                Button(String(localized: "Cancel"), role: .cancel) { confirmingBulkDelete = [] }
            } message: {
                Text("You can undo it right after.")
            }

            Spacer(minLength: 0)
            Button(String(localized: "Cancel")) {
                withAnimation(.easeOut(duration: 0.15)) { selectionMode = false; selected.removeAll() }
            }
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.horizontal, NoopMetrics.space3)
        .padding(.vertical, NoopMetrics.space3)
        .background(StrandPalette.effortColor.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// Start a merge: if the chosen rows carry a real sport, merge straight away; if every one is a bare
    /// detected bout, prompt the user to name the merged session first.
    func beginMerge(_ chosen: [WorkoutRow]) {
        guard WorkoutMerge.canMerge(chosen) else { return }
        if WorkoutMerge.resolvedSport(chosen) == nil {
            mergeSportPrompt = MergeSportTarget(rows: chosen)
        } else {
            performMerge(chosen, sport: nil)
        }
    }

    /// Commit a merge through the repository (manual-row path), then rescore + reload. Leaves selection
    /// mode. Imported rows can never reach here (canMerge gates on manual/detected).
    func performMerge(_ chosen: [WorkoutRow], sport: String?) {
        guard let merged = WorkoutMerge.merge(chosen, sport: sport) else { return }
        selectionMode = false; selected.removeAll(); mergeSportPrompt = nil
        Task {
            await repo.mergeWorkouts(chosen, into: merged)
            // `editedWorkouts` — see the note on the manual-save path above: a workout mutation is
            // invisible to the per-day fingerprint, so the affected days must be re-derived explicitly.
            await intelligence.analyzeRecent(editedWorkouts: chosen + [merged])
            await reload()
        }
    }

    /// #64: the compact-native list — full-width NoopCard rows, alternating zebra, tap-to-detail, the
    /// existing ••• menu, and (in selection mode) a leading checkmark / lock glyph.
    @ViewBuilder
    func compactSessionsList(rows: [WorkoutRow]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                compactSessionRow(row)
                    .background(idx % 2 == 1
                                ? StrandPalette.surfaceInset.opacity(0.4)
                                : Color.clear)
                if idx != rows.count - 1 {
                    Divider().overlay(StrandPalette.hairline.opacity(0.5))
                }
            }
        }
    }

    @ViewBuilder
    func sessionsTable(rows: [WorkoutRow]) -> some View {
        LazyVStack(spacing: 0) {
            sessionHeaderRow
            Divider().overlay(StrandPalette.hairline)
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                sessionRow(row)
                    .background(idx % 2 == 1
                                ? StrandPalette.surfaceInset.opacity(0.4)
                                : Color.clear)
                if idx != rows.count - 1 {
                    Divider().overlay(StrandPalette.hairline.opacity(0.5))
                }
            }
        }
    }

    var sessionHeaderRow: some View {
        HStack(spacing: 0) {
            colHeader(String(localized: "DATE"), width: ColWidth.date, align: .leading)
            colHeader(String(localized: "SPORT"), width: ColWidth.sport, align: .leading)
            colHeader(String(localized: "DUR"), width: ColWidth.duration, align: .trailing)
            colHeader(String(localized: "AVG HR"), width: ColWidth.hr, align: .trailing)
            colHeader(String(localized: "KCAL"), width: ColWidth.kcal, align: .trailing)
            colHeader(String(localized: "DIST"), width: ColWidth.dist, align: .trailing)
            // #796 - per-session Effort (the stored 0-100 strain this workout contributed to the day),
            // shown on the user's selected Effort scale. Same value the Effort ring and the detail's
            // Effort card read, surfaced per row so each session's effort is visible without opening it.
            colHeader(String(localized: "EFFORT"), width: ColWidth.effort, align: .trailing)
            Spacer(minLength: 0)
            colHeader(String(localized: "SOURCE"), width: ColWidth.source, align: .trailing)
            // Empty header over the per-row "•••" actions menu column (keeps SOURCE aligned).
            Color.clear.frame(width: ColWidth.action)
        }
        .padding(.horizontal, NoopMetrics.cardPadding)
        .frame(height: RowMetrics.headerHeight)
    }

    func colHeader(_ t: String, width: CGFloat, align: Alignment) -> some View {
        Text(t).strandOverline().frame(width: width, alignment: align)
    }

    func sessionRow(_ row: WorkoutRow) -> some View {
        let selectable = WorkoutMerge.isSelectable(row)
        let isSelected = selected.contains(selectionKey(row))
        // Same liquid press treatment as the compact row: the PRIMARY tap runs through a Button so the row
        // settles inward on press, and the inline ••• Menu still captures its own taps. The fixed-width
        // columns + uniform row height are unchanged (they live inside the Button's label).
        return Button {
            if selectionMode {
                guard selectable else { return }
                withAnimation(.easeOut(duration: 0.12)) { toggleSelection(row) }
            } else {
                openDetail(row)
            }
        } label: {
          HStack(spacing: 0) {
            // #64: leading selection glyph — only rendered in selection mode, so the default table row is
            // byte-identical. A lock replaces the checkmark on imported (read-only) rows.
            if selectionMode {
                compactSelectionGlyph(selectable: selectable, isSelected: isSelected)
                    .frame(width: 28)
                    .padding(.trailing, 4)
            }
            // Date + time
            VStack(alignment: .leading, spacing: 1) {
                Text(dateLabel(row.startTs))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(timeRangeLabel(row.startTs, row.endTs))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .frame(width: ColWidth.date, alignment: .leading)

            // Sport ("detected" reads as "Activity")
            HStack(spacing: 7) {
                Image(systemName: sportIcon(row.sport))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: 16)
                Text(WorkoutSource.localizedDisplaySport(row.sport))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
            }
            .frame(width: ColWidth.sport, alignment: .leading)

            cell(durationLabel(row.durationS), width: ColWidth.duration)
            cell(row.avgHr.map { "\($0)" } ?? "–", width: ColWidth.hr,
                 color: row.avgHr != nil ? StrandPalette.metricRose : nil)
            // Estimated where nothing recorded it, marked with the same tilde the detail tile uses.
            // A dash here beside a figure on the detail screen was the reported confusion.
            let energy = resolvedEnergy(row)
            cell(WorkoutEnergyDisplay.text(energy, marksEstimate: NoopVisualStyle.skin != .forge) ?? "–", width: ColWidth.kcal,
                 color: energy != nil ? StrandPalette.metricAmber : nil)
            cell(distanceLabel(row.distanceM), width: ColWidth.dist)
            // #796 - per-session Effort, on the user's scale, tinted the Effort colour when present.
            cell(Self.effortCellLabel(strain: row.strain, scale: effortScale), width: ColWidth.effort,
                 color: row.strain != nil ? StrandPalette.effortColor : nil)

            Spacer(minLength: 0)

            HStack {
                Spacer(minLength: 0)
                sourceBadge(row.source)
            }
            .frame(width: ColWidth.source, alignment: .trailing)

            // The ••• column keeps its reserved width for alignment inside the button label, but the actual
            // interactive Menu is layered as a trailing overlay OUTSIDE the button (below) so it captures
            // its own taps rather than being swallowed by the row button (the DevicesView #318 idiom).
            Color.clear.frame(width: ColWidth.action)
          }
          .padding(.horizontal, NoopMetrics.cardPadding)
          .frame(height: RowMetrics.rowHeight)
          .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        // Visible per-row actions affordance (#1/#318): the ••• menu sits on top of the row at the trailing
        // edge (over its reserved column) so relabel/edit/dismiss stay discoverable and tappable. Hidden in
        // selection mode (the toolbar owns the actions there).
        .overlay(alignment: .trailing) {
            if !selectionMode {
                rowActionsMenu(row)
                    .frame(width: ColWidth.action, alignment: .trailing)
                    .padding(.trailing, NoopMetrics.cardPadding)
            }
        }
        .contextMenu { if !selectionMode { rowMenu(row) } }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens workout detail")
    }

    // MARK: - Compact session row (#64, iPhone .compact)

    /// A full-width native session row for iPhone. Line 1: sport glyph + name + per-session Effort. Line 2:
    /// a "d MMM · HH:mm–HH:mm · 45m · 388 kcal · 118 bpm" summary, nil fields omitted. Trailing: the source
    /// badge + the existing ••• actions menu. In selection mode a leading checkmark (mergeable rows) or a
    /// lock glyph (imported, read-only) replaces the tap-to-detail gesture.
    func compactSessionRow(_ row: WorkoutRow) -> some View {
        let selectable = WorkoutMerge.isSelectable(row)
        let isSelected = selected.contains(selectionKey(row))
        // The row's PRIMARY tap runs through a Button so it earns the liquid settle-inward press
        // (LiquidPressStyle) like every other tappable liquid surface. The trailing ••• Menu is layered as
        // a trailing overlay OUTSIDE the button (below) so it captures its own taps rather than being
        // swallowed by the row button (#318). Selection-mode taps toggle instead of opening the detail.
        return Button {
            if selectionMode {
                guard selectable else { return }
                withAnimation(.easeOut(duration: 0.12)) { toggleSelection(row) }
            } else {
                openDetail(row)
            }
        } label: {
            HStack(spacing: 12) {
                if selectionMode {
                    compactSelectionGlyph(selectable: selectable, isSelected: isSelected)
                }
                Image(systemName: sportIcon(row.sport))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(Repository.sessionName(row, titles: repo.sessionTitles))
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(Self.effortCellLabel(strain: row.strain, scale: effortScale))
                            .font(StrandFont.number(15))
                            .foregroundStyle(row.strain != nil ? StrandPalette.effortColor : StrandPalette.textTertiary)
                    }
                    Text(compactRowSubtitle(row))
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                sourceBadge(row.source)
                // Reserve the ••• column width inside the label; the interactive Menu is overlaid on top
                // (below) so it captures its own taps instead of being swallowed by the row button (#318).
                if !selectionMode {
                    Color.clear.frame(width: ColWidth.action)
                }
            }
            .padding(.horizontal, NoopMetrics.cardPadding)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        // Visible per-row ••• actions (#1/#318), layered at the trailing edge over its reserved column.
        .overlay(alignment: .trailing) {
            if !selectionMode {
                rowActionsMenu(row)
                    .frame(width: ColWidth.action, alignment: .trailing)
                    .padding(.trailing, NoopMetrics.cardPadding)
            }
        }
        .contextMenu { if !selectionMode { rowMenu(row) } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(compactRowAccessibilityLabel(row, selectable: selectable, isSelected: isSelected))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(selectionMode
            ? (selectable ? String(localized: "Double-tap to select") : String(localized: "Imported history can't be merged"))
            : String(localized: "Opens workout detail"))
    }

    /// The leading selection glyph: a filled/hollow checkmark for a mergeable row, or a lock for imported
    /// history (which can never be merged or bulk-deleted).
    @ViewBuilder
    func compactSelectionGlyph(selectable: Bool, isSelected: Bool) -> some View {
        if selectable {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(isSelected ? StrandPalette.effortColor : StrandPalette.textTertiary)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "lock.fill")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(StrandPalette.textTertiary.opacity(0.6))
                .frame(width: 20)
                .accessibilityHidden(true)
        }
    }

    /// Toggle one row's selection (mergeable rows only).
    func toggleSelection(_ row: WorkoutRow) {
        let key = selectionKey(row)
        if selected.contains(key) { selected.remove(key) } else { selected.insert(key) }
    }

    /// The compact row's second line: "d MMM · HH:mm–HH:mm · 45m · 388 kcal · 118 bpm", nil fields omitted.
    func compactRowSubtitle(_ row: WorkoutRow) -> String {
        var parts: [String] = [dateLabel(row.startTs), timeRangeLabel(row.startTs, row.endTs)]
        if let d = durationLabelOrNil(row.durationS) { parts.append(d) }
        // Estimated where nothing recorded it, with the same tilde the table column and the detail
        // tile use — this subtitle IS the calorie readout on a phone, and it was the empty one.
        if let kcal = WorkoutEnergyDisplay.text(resolvedEnergy(row), marksEstimate: NoopVisualStyle.skin != .forge) { parts.append("\(kcal) kcal") }
        if let d = row.distanceM, d > 0 { parts.append(distanceLabel(row.distanceM)) }
        if let hr = row.avgHr { parts.append(String(localized: "\(hr) bpm")) }
        return parts.joined(separator: " · ")
    }

    /// A full-sentence a11y label for a compact row.
    func compactRowAccessibilityLabel(_ row: WorkoutRow, selectable: Bool, isSelected: Bool) -> String {
        let effort = row.strain != nil
            ? String(localized: "Effort \(Self.effortCellLabel(strain: row.strain, scale: effortScale))")
            : String(localized: "no Effort recorded")
        let base = String(localized: "\(WorkoutSource.localizedDisplaySport(row.sport)), \(compactRowSubtitle(row)), \(effort)")
        guard selectionMode else { return base }
        if !selectable { return String(localized: "\(base). Imported, can't be merged.") }
        return isSelected ? String(localized: "\(base). Selected.") : String(localized: "\(base). Not selected.")
    }

    /// The same actions as `rowMenu`, surfaced as a tappable "•••" button so they're discoverable on
    /// both macOS (no right-click needed) and iOS (no long-press needed). Borderless + hidden
    /// indicator keeps it to a bare glyph that fits the row's metric rhythm.
    func rowActionsMenu(_ row: WorkoutRow) -> some View {
        Menu {
            rowMenu(row)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(width: ColWidth.action, height: RowMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text("Workout actions"))
    }

    /// Right-click actions per row. A grandfathered DETECTED bout can be re-labelled as a real manual
    /// session or dismissed with its legacy marker retained. A MANUAL session can be edited or deleted.
    /// Imported rows are never rewritten; most can be removed from NOOP (`WorkoutSource.removableImport`).
    @ViewBuilder
    func rowMenu(_ row: WorkoutRow) -> some View {
        switch WorkoutSource.classify(row.source) {
        case .detected:
            Menu("Re-label as") {
                ForEach(Self.relabelSports, id: \.self) { sport in
                    Button(sport) { relabel(row, to: sport) }
                }
            }
            Button("Edit details…") { editWorkout(row) }
            Divider()
            Button("Dismiss (not a workout)", role: .destructive) { dismiss(row) }
        case .manual, .confirmed:
            Button("Edit…") { editWorkout(row) }
            Divider()
            Button("Delete", role: .destructive) { delete(row) }
        case .whoop, .apple, .lifting, .activityFile, .hevy, .oura:
            // Imported history is never rewritten; offer a copy-to-manual edit path that doesn't touch it.
            Button("Duplicate as manual…") { editWorkout(asManualCopy(row), isCopy: true) }
            ImportedWorkoutDeleteMenu(row: row) { removeImport(row) }
        }
    }

    /// A manual-source copy of an imported row, so "Duplicate as manual" opens the add sheet pre-filled
    /// without ever mutating the imported original (the sheet saves under the strap source).
    func asManualCopy(_ row: WorkoutRow) -> WorkoutRow { Self.manualCopy(of: row) }

    /// The copy starts one second after the original: an import stored under the strap's id has the same key
    /// (device, start, sport) as the copy, so saving it unchanged replaced the import, and deleting the copy then
    /// lost the session (found 2026-11-22). The form shows minutes, so the second is invisible there.
    static let copyOffsetS = 1

    static func manualCopy(of row: WorkoutRow) -> WorkoutRow {
        WorkoutRow(startTs: row.startTs + copyOffsetS, endTs: row.endTs + copyOffsetS, sport: WorkoutSource.displaySport(row.sport),
                   source: "manual", durationS: row.durationS, energyKcal: row.energyKcal,
                   avgHr: row.avgHr, maxHr: row.maxHr, strain: row.strain, distanceM: row.distanceM,
                   zonesJSON: row.zonesJSON, notes: row.notes, steps: row.steps)
    }

    /// #796 - the per-session Effort cell label: the stored 0-100 strain mapped to the user's Effort scale
    /// (the SAME `UnitFormatter.effortDisplay` every other Effort read-out routes through, so the toggle and
    /// rounding stay consistent), or "–" when the session has no captured strain. Pure + unit-testable.
    static func effortCellLabel(strain: Double?, scale: EffortScale) -> String {
        guard let strain else { return "–" }
        return UnitFormatter.effortDisplay(strain, scale: scale)
    }

    func cell(_ text: String, width: CGFloat, color: Color? = nil) -> some View {
        Text(text)
            .font(StrandFont.number(13, weight: .regular))
            .foregroundStyle(color ?? (text == "–" ? StrandPalette.textTertiary : StrandPalette.textPrimary))
            .frame(width: width, alignment: .trailing)
    }

    /// Source badge built from the locked SourceBadge component (no custom capsule). Four origins:
    /// Whoop (import), Apple (import), Detected (on-device auto-detector — honestly labelled so a
    /// duplicate is recognisable and removable), Manual (user-logged).
    func sourceBadge(_ source: String) -> some View {
        let (label, tint, a11y): (String, Color, String) = {
            switch WorkoutSource.classify(source) {
            case .whoop:    return (String(localized: "Whoop"), StrandPalette.accent, String(localized: "Source Whoop"))
            case .apple:    return (String(localized: "Apple"), StrandPalette.metricCyan, String(localized: "Source Apple Health"))
            case .detected, .confirmed:
                return (String(localized: "Detected"), StrandPalette.metricPurple, String(localized: "Source on-device detected"))
            case .manual:   return (String(localized: "Manual"), StrandPalette.statusWarning, String(localized: "Source manual entry"))
            case .hevy:     return (String(localized: "Hevy"), StrandPalette.zone2, String(localized: "Source synced from Hevy"))
            case .lifting:  return (String(localized: "Lifting"), StrandPalette.zone2, String(localized: "Source imported lifting log"))
            case .activityFile: return (String(localized: "File"), StrandPalette.metricAmber, String(localized: "Source imported activity file"))
            case .oura:     return (String(localized: "Oura"), StrandPalette.metricPurple, String(localized: "Source synced from Oura"))
            }
        }()
        // String interpolation lifts the computed label into a LocalizedStringKey (SourceBadge's type).
        return SourceBadge("\(label)", tint: tint).accessibilityLabel(a11y)
    }

    // MARK: - Grid columns

    var tileColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 168), spacing: NoopMetrics.gap)]
    }
    var breakdownColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 260), spacing: NoopMetrics.gap, alignment: .top)]
    }
}
