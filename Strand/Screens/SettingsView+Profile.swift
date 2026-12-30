// The Profile card of Settings and the photo and measurement fields it shares with the Background card,
// split out of SettingsView.swift. Members are internal so the page in SettingsView.swift reaches them.

import SwiftUI
import StrandCore
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers
import PhotosUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import StrandTraining
import WhoopProtocol

// Menu colours (2026-12-18): nearly every Profile row is the body or heart topic, so the weight keeps the body's
// pink, the maximum heart rate the heart's red, the activity level training's orange, and every other row names a
// free hue (`hue:`) so no colour repeats on the page.
extension SettingsPageContent {
    // MARK: - Profile

    var profileCard: some View {
        SettingsSection(
            icon: "person.fill",
            title: "Profile",
            blurb: "These power your heart-rate zones, calorie estimates and recovery baselines. Keep them accurate.",
            headerAction: (profileEditing ? "Done" : "Edit", { profileEditing.toggle() })
        ) {
            SettingsRowStack {
                // The new design changes the photo on the head above; the row stays in the shipped one.
                if NoopVisualStyle.skin != .forge {
                    profilePhotoRow
                    rowDivider
                }
                // What the app and the coach call the wearer (the Today greeting, the coach's letters), as Android.
                profileField("The greeting on Today and your coach's letters use it.") {
                    FormRow(icon: SettingsIcon("person.text.rectangle", hue: .blue), label: "Name") {
                        TextField("Name", text: $profile.name)
                            // A field takes every point offered and would squeeze the row's label away (T2-G9).
                            .frame(maxWidth: 200)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .disabled(!profileEditing)
                    }
                }
                rowDivider
                profileField("For calories at rest, the max heart rate estimate and AgeLess.") {
                    FormRow(icon: SettingsIcon("calendar", hue: .yellow), label: "Date of birth") {
                        HStack(spacing: 12) {
                            Text("\(profile.age)")
                                .font(StrandFont.bodyNumber)
                                .foregroundStyle(StrandPalette.textPrimary)
                                .frame(minWidth: 28, alignment: .trailing)
                            // #146: age is derived from the date of birth, so it advances on its own.
                            DatePicker("Date of birth",
                                       selection: $profile.dateOfBirth,
                                       in: ProfileStore.dateOfBirthRange,
                                       displayedComponents: .date)
                                .labelsHidden()
                                .appleInspiredTint("settings.controls")
                                .disabled(!profileEditing)
                                .accessibilityLabel("Date of birth, age \(profile.age) years")
                        }
                    }
                }
                rowDivider
                profileField("For the calorie and Effort formulas, your water goal and AgeLess.") {
                    SettingsChoiceRow(icon: SettingsIcon("person.fill", hue: .indigo), title: "Sex", options: [
                        ("male", Text("Male")),
                        ("female", Text("Female")),
                        ("nonbinary", Text("Non-binary"))],
                                      selection: $profile.sex) {
                        FormRow(label: "Sex") {
                            Picker("Sex", selection: $profile.sex) {
                                Text("Male").tag("male")
                                Text("Female").tag("female")
                                Text("Non-binary").tag("nonbinary")
                            }
                            .labelsHidden()
                            // #43: .menu, not .segmented + .fixedSize(). In FormRow's label(∞)+control HStack a
                            // segmented picker collapses WITHOUT .fixedSize() but OVERFLOWS the screen WITH it once
                            // the labels are long (German "Nicht-binär") or Text Size is enlarged — the oversized
                            // Settings screen users reported. A menu is a compact button that fits any label length.
                            .pickerStyle(.menu)
                            .appleInspiredTint("settings.controls")
                            .disabled(!profileEditing)
                            .accessibilityLabel("Sex")
                        }
                    }
                    .disabled(!profileEditing)
                }
                // Only when the field above cannot select an equation on its own. The Navy body-fat
                // method was fitted separately on a male and a female cohort, and the two take
                // different measurements — so unlike the basal coefficients, which take a midpoint,
                // there is nothing to average. Asked here rather than on the Body page, so the fact
                // lives in one place.
                if profile.sex.lowercased() == "nonbinary" {
                    rowDivider
                    FormRow(label: "Body-composition formula") {
                        Picker("Body-composition formula", selection: $profile.bodyFormulaSex) {
                            Text("Not set").tag("")
                            Text("Male equation").tag("male")
                            Text("Female equation").tag("female")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .settingsMenuTint()
                        .disabled(!profileEditing)
                        .accessibilityLabel("Body composition formula")
                    }
                    Text("Which published equation the body-fat estimate should use. It is a question about body composition rather than about identity, and NOOP has no way to infer it — so it asks instead of assuming.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                rowDivider
                profileField("For calories burned, your food targets and the fitness estimate.") {
                    FormRow(icon: SettingsIcon("scalemass.fill", topic: .body), label: "Weight") {
                        // Imperial mode steps in pounds and stores the kg equivalent; metric steps in kg.
                        if unitSystem == .imperial {
                            poundsField(weightKg: $profile.weightKg)
                        } else {
                            measureField(value: $profile.weightKg, unit: "kg",
                                         range: 30...250, step: 0.5, format: "%.1f",
                                         accessibility: String(localized: "Weight in kilograms"))
                        }
                    }
                }
                rowDivider
                profileField("For calories at rest and the fitness estimate.") {
                    FormRow(icon: SettingsIcon("figure.stand", hue: .teal), label: "Height") {
                        // Imperial mode steps in whole inches and stores the cm equivalent; metric steps in cm.
                        if unitSystem == .imperial {
                            feetInchesField(heightCm: $profile.heightCm)
                        } else {
                            measureField(value: $profile.heightCm, unit: "cm",
                                         range: 120...230, step: 1, format: "%.0f",
                                         accessibility: String(localized: "Height in centimetres"))
                        }
                    }
                }
                rowDivider
                // Waist (optional). Unlike the rows above it, an empty waist is valid (0 = unset).
                // VO₂max is ALWAYS offered (the Uth HR-ratio fallback needs no waist, #1391); a waist just
                // upgrades it to the more accurate Nes waist-based estimate. It does NOT sharpen the Fitness
                // Age itself (the body term cancels in the Nes model), so the note says it makes VO₂max more
                // accurate rather than implying it tunes the age.
                // The new design leaves the waist to the Body page: since the body scalars moved into dated
                // readings the estimate reads the waist from there, so this field set nothing and showed
                // "Not set" beside a measured waist on the Body page.
                if NoopVisualStyle.skin != .forge {
                    FormRow(icon: SettingsIcon("ruler.fill", hue: .mint), label: "Waist (optional)") {
                        // Imperial mode steps in whole inches and stores the cm equivalent; metric steps in cm.
                        if unitSystem == .imperial {
                            waistInchesField(waistCm: $profile.waistCm)
                        } else {
                            waistCentimetresField(waistCm: $profile.waistCm)
                        }
                    }
                    Text("Optional: VO₂max builds from about 4 nights of heart rate; a waist makes it more accurate. The Fitness Age itself doesn't need it. Measure around your middle, at the navel.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    rowDivider
                }
                // The way in to the Body page. The fields above stay editable on purpose: they are a
                // standing value the whole app reads, while the Body page holds DATED measurements with
                // their own history. Removing these rows outright would lose everyone who knows where
                // they are — so this points at the fuller surface rather than replacing them with it.
                // The new design keeps dated measurements where they are read, under Health, Body and
                // nutrition; the profile holds only the standing values the app computes from.
                if NoopVisualStyle.skin != .forge {
                    SettingsNavRow(
                        icon: (symbol: "figure.stand", id: "body"),
                        title: "Body measurements…",
                        subtitle: "Weight, body fat and tape measurements, each with the date it was taken",
                        route: .bodyMeasurements
                    )
                    .accessibilityLabel("Open body measurements")
                    rowDivider
                }
                profileField("For your heart rate zones and your Effort score.") {
                    FormRow(icon: SettingsIcon("heart.fill"), label: "Max heart rate") {
                        VStack(alignment: .trailing, spacing: 6) {
                            hrMaxField
                            Text(maxHeartRateCaption)
                                .font(StrandFont.footnote)
                                .foregroundStyle(profile.hrMaxOverride > 0
                                                 ? StrandPalette.accent
                                                 : StrandPalette.textTertiary)
                            // A changed value counts from today on. A wrong one has to reach the workouts it
                            // already scored, so the wearer can put it over the last 21 days. Only a value they set:
                            // on automatic each past day keeps its own measured level, whatever the dialog would name.
                            if profileEditing && profile.hrMaxOverride > 0 {
                                Button("Use for the last 21 days") { confirmingMaxHeartRateHistory = true }
                                    .font(StrandFont.footnote)
                                    .buttonStyle(.plain)
                                    .foregroundStyle(StrandPalette.accent)
                            }
                        }
                    }
                }
                .confirmationDialog("Use this max heart rate for the last 21 days?",
                                    isPresented: $confirmingMaxHeartRateHistory, titleVisibility: .visible) {
                    Button("Recalculate") {
                        Task { _ = await model.intelligence.applyMaxHeartRateToRecentDays() }
                    }
                    Button("Cancel", role: .cancel) { }
                } message: {
                    Text("A new max heart rate normally counts from today. This recalculates Effort, zones and workouts of the last 21 days with \(profile.hrMax) bpm. Raw data and your corrections stay unchanged.")
                }
                rowDivider
                // The aerobic capacity the energy model scales workouts to (`PeakMETResolver`). Empty is
                // the normal state: a fresh Apple Watch reading or the Jurca estimate then applies.
                profileField("Scales the calories of your workouts.") {
                    FormRow(icon: SettingsIcon("lungs.fill", hue: .cyan), label: "VO₂max") {
                        VStack(alignment: .trailing, spacing: 6) {
                            vo2maxField
                            if profile.vo2maxManual > 0 {
                                Text(vo2maxEnteredCaption)
                                    .font(StrandFont.footnote)
                                    .foregroundStyle(StrandPalette.accent)
                                // Stepping down to auto took one tap per half unit below the value (about sixty
                                // from 40), so a lab value could not reasonably be taken back.
                                if profileEditing {
                                    Button("Back to Auto") { profile.setManualVO2max(nil) }
                                        .font(StrandFont.footnote)
                                        .buttonStyle(.borderless)
                                        .tint(StrandPalette.accent)
                                }
                            }
                        }
                    }
                }
                .task(id: "\(profile.vo2maxManual)|\(profile.heightCm)|\(model.repo.energyPresentationRevision)") {
                    let row = await model.repo.latestWhoopEnergyRow()
                    vo2maxFormulaHint = profile.vo2maxManual <= 0 && PeakMETResolver.measurementAdvised(
                        source: row?.peakMETSource.flatMap(PeakMETResolution.Source.init(rawValue:)),
                        weightKg: row?.weightKg ?? profile.weightKg, heightCm: profile.heightCm)
                }
                if vo2maxFormulaHint {
                    Text("Estimated from a formula that is not validated above a BMI of 40, so it can read well above your real value. A measurement is more accurate: an outdoor walk with an Apple Watch, or a lab value entered here.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                rowDivider
                profileField("Used to estimate your fitness when no VO₂max is known.") {
                    FormRow(icon: SettingsIcon("figure.walk"), label: "Activity level") {
                        Picker("Activity level", selection: $profile.activityLevelOverride) {
                            Text("Auto").tag(0)
                            ForEach(1...5, id: \.self) { level in Text("Level \(level)").tag(level) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .settingsMenuTint()
                        .disabled(!profileEditing)
                        .accessibilityLabel("Activity level")
                    }
                }
                Text("Workout calories are scaled to your aerobic capacity. An entered VO₂max or an Apple Watch reading counts for six months, converted to your current weight. Otherwise it is estimated from resting heart rate, body size and activity level. Changes apply from the next strap sync.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                rowDivider
                // Tap-through to the zone BANDS — where each zone starts, as a share of the max HR
                // above. Separate from HRmax because they answer different questions ("how high can I
                // go" vs "where does Zone 2 begin"), and because only the bands need five values.
                Button {
                    presentedSheet = .heartRateZones
                } label: {
                    FormRow(icon: SettingsIcon("waveform.path.ecg", hue: .green), label: "Heart-rate zones") {
                        HStack(spacing: 8) {
                            Text(hrZoneSummary)
                                .font(StrandFont.footnote)
                                .foregroundStyle(profile.hasCustomHRZones
                                                 ? StrandPalette.accent : StrandPalette.textTertiary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("Heart-rate zones. \(hrZoneSummary). Opens the zone editor.")
                Text("Where each zone starts, as a share of your max heart rate. Changes the zones you see and the ones your coach prescribes — not your Effort score.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // The one loader for both photo pickers (the new design's head and the shipped row): it sits on the
        // card that every profile page draws, never on a skin-gated child. On the photo row alone it was
        // never attached in the new design, so a picked photo was never read and the NOOP mark stayed.
        .onChangeCompat(of: avatarPickerItem, perform: loadProfilePhoto)
    }

    /// A profile field with one grey line under it saying what NOOP uses the value for, so a wearer knows
    /// what changes when they change it. In the new design the line starts under the name, past the tile.
    func profileField<Row: View>(_ purpose: LocalizedStringKey, @ViewBuilder _ row: () -> Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            row()
            Text(purpose)
                .settingsCaption()
                .padding(.leading, NoopVisualStyle.skin == .forge ? SettingsListMetrics.separatorInset : 0)
                .padding(.bottom, NoopMetrics.space1)
        }
    }

    /// The new design's profile head: the photo large, tap it to change it, and the figures the profile
    /// holds in one line under it.
    var forgeProfileHead: some View {
        VStack(spacing: 10) {
            PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                ProfileAvatarView(imageData: profile.avatarImageData, size: 104)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(StrandPalette.surfaceRaised))
                            .overlay(Circle().strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(profile.hasAvatar ? "Change photo" : "Choose photo")
            Text(verbatim: [String(localized: "\(profile.age) years"),
                            "\(Int(profile.heightCm.rounded())) cm",
                            UnitFormatter.massFromKilograms(profile.weightKg, system: .metric)]
                .joined(separator: " · "))
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    #if os(iOS)
    /// The way from the wearer's own page to what they have reached: the badges, the records and the year.
    var forgeProfileAchievements: some View {
        SettingsList {
            NavigationLink(value: ForgeRoute.achievements) {
                ForgeHubRowLabel(icon: SettingsIcon("medal.fill", hue: .orange), title: Text(verbatim: AppPages.title(.achievements)),
                                 subtitle: Text("Badges, records and your year"))
            }
            .buttonStyle(.plain)
        }
    }
    #endif

    /// Compact profile-photo control kept inside the Profile card so the optional avatar does not
    /// consume a second top-level settings section. PhotosUI works on both supported platforms.
    var profilePhotoRow: some View {
        let hasAvatar = profile.hasAvatar
        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            HStack(spacing: NoopMetrics.space3) {
                ProfileAvatarView(
                    imageData: profile.avatarImageData,
                    size: NoopMetrics.profileAvatarDiameter
                )
                    .accessibilityLabel(hasAvatar ? "Your profile photo" : "No profile photo set")

                PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                    Text(hasAvatar ? "Change photo" : "Choose photo")
                }
                .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
                .disabled(!profileEditing)

                if hasAvatar && profileEditing {
                    Button {
                        profile.clearAvatar()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(NoopButtonStyle(.tertiary))
                    .accessibilityLabel("Remove photo")
                    .accessibilityHint("Reverts to the default profile icon")
                }
            }

            Text("Optional. Add a photo for your avatar. It stays on \(Platform.deviceNounPhrase) and is never uploaded.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Load the picked photo's bytes, then hand them to the store (which downscales + persists). Clearing
    /// the selection afterwards lets the user re-pick the same photo if they want. Watched from `profileCard`.
    func loadProfilePhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            defer { avatarPickerItem = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    showImageImportProblem()
                    return
                }
                profile.setAvatar(data)
            } catch {
                showImageImportProblem()
            }
        }
    }

    /// One recent-background preset: a small cropped thumbnail (accent-ringed when active) over its
    /// fill-mode label. Tapping re-applies that image + scaling.
    @ViewBuilder
    func backgroundRecentThumb(thumb: Image?, mode: BackgroundFillMode, active: Bool,
                                       action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if let thumb { thumb.resizable().scaledToFill() } else { StrandPalette.surfaceInset }
                }
                .frame(width: 64, height: 64)
                .clipShape(shape)
                .overlay(shape.strokeBorder(active ? StrandPalette.accent : StrandPalette.hairline,
                                            lineWidth: active ? 2 : 1))
                Text(mode.label)
                    .font(StrandFont.caption)
                    .foregroundStyle(active ? StrandPalette.accent : StrandPalette.textTertiary)
            }
        }
        .buttonStyle(.plain)
    }

    /// The two ways to pick a background picture, laid out by `backgroundImageControls`.
    @ViewBuilder
    func backgroundSourceButtons(hasImage: Bool) -> some View {
        PhotosPicker(selection: $backgroundPickerItem, matching: .images) {
            Text(hasImage ? "Replace from Photos" : "Choose from Photos").lineLimit(1).fixedSize()
        }
        .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))

        Button {
            showBackgroundFileImporter = true
        } label: {
            Text("Browse files").lineLimit(1).fixedSize()
        }
        .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
    }

    /// Custom background image controls (#custom-background): pick from Photos or Browse the files,
    /// choose the fill mode, and (once set) enable / remove. The store downscales + persists a
    /// device-local file — nothing here is uploaded (NOOP is offline), and it is left out of `.noopbak`.
    /// Wrapped in a layout-transparent `Group` so the picker `onChange` + the file importer can hang off
    /// the whole cluster while it still flows inside the appearance VStack.
    @ViewBuilder
    var backgroundImageControls: some View {
        let hasImage = backgroundStore.hasImage
        Group {
            // Side by side when both labels fit on one line, one under the other when they do not: the German
            // "Aus Fotos auswählen" and "Dateien durchsuchen" were cut off side by side (photo round 2026-12-08).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NoopMetrics.space2) { backgroundSourceButtons(hasImage: hasImage) }
                VStack(spacing: NoopMetrics.space2) { backgroundSourceButtons(hasImage: hasImage) }
            }

            if hasImage {
                // Recent presets: tap a thumbnail to re-apply that image + the scaling it was last shown
                // with. The first (accent-ringed) one is the active background.
                if !backgroundStore.recents.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Recent")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                        HStack(spacing: 10) {
                            ForEach(backgroundStore.recents.indices, id: \.self) { index in
                                backgroundRecentThumb(
                                    thumb: backgroundStore.thumbnails.indices.contains(index)
                                        ? backgroundStore.thumbnails[index] : nil,
                                    mode: backgroundStore.recents[index].fillMode,
                                    active: index == 0,
                                    action: { backgroundStore.applyRecent(index) })
                            }
                        }
                    }
                }

                Toggle(isOn: $backgroundStore.enabled) {
                    Text("Custom photo")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)

                FormRow(label: "Fit") {
                    Picker("Fit", selection: Binding(
                        get: { backgroundStore.fillMode },
                        set: { backgroundStore.setFillMode($0) })) {
                        ForEach(BackgroundFillMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .settingsMenuTint(classic: StrandPalette.accent)
                    .accessibilityLabel("Background scaling")
                }

                Button {
                    backgroundStore.clearImage()
                } label: {
                    Text("Remove image")
                }
                .buttonStyle(NoopButtonStyle(.tertiary))
                .accessibilityHint("Removes the custom background and restores the day-cycle sky")
            }

            Text("Your own photo behind every screen, in place of the sky. It stays on \(Platform.deviceNounPhrase) and is never uploaded. Turn on Transparent cards to let it show through.")
                .settingsCaption()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Load the picked photo's bytes, hand them to the store (which downscales + persists), then clear
        // the selection so the same photo can be re-picked. Mirrors the avatar row.
        .onChangeCompat(of: backgroundPickerItem, perform: loadBackgroundPhoto)
        // "Browse files" — the system file browser. The picked URL is security-scoped (outside the
        // sandbox), so bracket the one-time read; we copy the bytes into our own file immediately.
        .fileImporter(isPresented: $showBackgroundFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                backgroundStore.setImage(from: try Data(contentsOf: url))
            } catch {
                showImageImportProblem()
            }
        }
    }

    func loadBackgroundPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            defer { backgroundPickerItem = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    showImageImportProblem()
                    return
                }
                backgroundStore.setImage(from: data)
            } catch {
                showImageImportProblem()
            }
        }
    }

    func showImageImportProblem() {
        backupAlertTitle = String(localized: "Image problem")
        backupAlertMessage = String(localized: "NOOP couldn't read that image. Try another photo or a JPEG or PNG file.")
        showBackupAlert = true
    }

    /// One-line state for the "Steps estimate" tap-through row: manual, the auto-fit confidence, or a
    /// not-yet-calibrated prompt — so the row reflects the current calibration without opening the sheet.
    var stepsCalibrationSummary: String {
        if profile.stepsManualCoefficient > 0 { return String(localized: "Manual") }
        if profile.stepsCalibrationCoefficient > 0 {
            return String(localized: "Auto · \(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) confidence")
        }
        return String(localized: "Not calibrated")
    }

    /// The zone-band row's trailing summary: the five starting bounds when the wearer has set their own,
    /// otherwise the plain "standard bands" note. Shows the actual numbers because they're the whole
    /// point of the row — "Custom" alone would send them into the sheet just to see what they'd set.
    /// The unit marker is built into `bounds` rather than appended to the format string, so the
    /// localized key carries no stray percent sign next to an interpolation.
    var hrZoneSummary: String {
        guard profile.hasCustomHRZones else { return String(localized: "Standard bands") }
        let zones = profile.hrZoneSet.zones
        let bounds: String
        if profile.hrZoneConfig.mode == .bpm {
            bounds = zones.map { String(format: "%.0f", $0.lower.rounded()) }.joined(separator: "/") + " bpm"
        } else {
            bounds = UnitFormatter.percentText(zones.map { HRZoneEditorSheet.percentText($0.lowerPct) }.joined(separator: "/"))
        }
        return String(localized: "Custom · \(bounds)")
    }

    /// Numeric weight/height field: tabular value + small +/- stepper.
    func measureField(value: Binding<Double>, unit: String,
                              range: ClosedRange<Double>, step: Double,
                              format: String, accessibility: String) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                Text(String(format: format, locale: .current, value.wrappedValue))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: NoopMetrics.formValueColumnWidth, alignment: .center)
                Text(unit)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            if profileEditing {
                Stepper(accessibility, value: value, in: range, step: step)
                    .labelsHidden()
                    .accessibilityLabel(accessibility)
            }
        }
        .fixedSize()
    }

    /// Imperial weight entry: shows pounds, steps in 1-lb increments, and writes the kg equivalent back
    /// to the SI-stored profile. Range mirrors the metric 30…250 kg (≈66…551 lb).
    func poundsField(weightKg: Binding<Double>) -> some View {
        let lb = Binding<Double>(
            get: { UnitFormatter.kgToPounds(weightKg.wrappedValue) },
            set: { weightKg.wrappedValue = $0 / UnitFormatter.poundsPerKilogram }
        )
        return HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                Text(String(format: "%.0f", lb.wrappedValue))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: NoopMetrics.formValueColumnWidth, alignment: .center)
                Text("lb")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            if profileEditing {
                Stepper("Weight in pounds", value: lb, in: 66...551, step: 1)
                    .labelsHidden()
                    .accessibilityLabel("Weight, \(Int(lb.wrappedValue.rounded())) pounds")
            }
        }
        .fixedSize()
    }

    /// Imperial height entry: shows feet′ inches″, steps in whole inches, and writes the cm equivalent
    /// back to the SI-stored profile. Range mirrors the metric 120…230 cm (≈47…91 in).
    func feetInchesField(heightCm: Binding<Double>) -> some View {
        let inches = Binding<Double>(
            get: { UnitFormatter.cmToInches(heightCm.wrappedValue).rounded() },
            set: { heightCm.wrappedValue = $0 * UnitFormatter.centimetersPerInch }
        )
        let parts = UnitFormatter.cmToFeetInches(heightCm.wrappedValue)
        return HStack(spacing: NoopMetrics.space2) {
            Text("\(parts.feet)′ \(parts.inches)″")
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NoopMetrics.formWideValueColumnWidth, alignment: .center)
            if profileEditing {
                Stepper("Height in inches", value: inches, in: 47...91, step: 1)
                    .labelsHidden()
                    .accessibilityLabel("Height, \(parts.feet) feet \(parts.inches) inches")
            }
        }
        .fixedSize()
    }

    /// Metric waist entry: 0 = unset (shows a muted "Not set" rather than a misleading 0 cm). Steps in
    /// 1-cm increments; the first increment from unset lands at a sensible 80 cm so the stepper doesn't
    /// crawl up from the range floor. Mirrors `measureField` but tolerant of the optional empty state.
    func waistCentimetresField(waistCm: Binding<Double>) -> some View {
        let set = waistCm.wrappedValue > 0
        return HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                Text(set ? String(format: "%.0f", waistCm.wrappedValue) : String(localized: "Not set"))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(set ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    .frame(minWidth: NoopMetrics.formValueColumnWidth, alignment: .center)
                if set {
                    Text("cm")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize()
                }
            }
            .fixedSize()
            if profileEditing {
                Stepper("Waist in centimetres") {
                    waistCm.wrappedValue = min(160, (set ? waistCm.wrappedValue : 79) + 1)
                } onDecrement: {
                    // Stepping below the 60-cm floor clears it back to unset (optional).
                    let next = waistCm.wrappedValue - 1
                    waistCm.wrappedValue = next < 60 ? 0 : next
                }
                    .labelsHidden()
                    .accessibilityLabel(set ? "Waist, \(Int(waistCm.wrappedValue.rounded())) centimetres" : "Waist not set")
            }
        }
        .fixedSize()
    }

    /// Imperial waist entry: 0 = unset (muted "Not set"); otherwise shows whole inches and stores the cm
    /// equivalent — the same metric/imperial treatment as Height. First increment from unset lands near a
    /// sensible 31″. Range mirrors the metric 60…160 cm (≈24…63 in).
    func waistInchesField(waistCm: Binding<Double>) -> some View {
        let set = waistCm.wrappedValue > 0
        let inches = set ? UnitFormatter.cmToInches(waistCm.wrappedValue).rounded() : 0
        return HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                Text(set ? "\(Int(inches))" : "Not set")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(set ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    .frame(minWidth: NoopMetrics.formValueColumnWidth, alignment: .center)
                if set {
                    Text("in")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize()
                }
            }
            .fixedSize()
            if profileEditing {
                Stepper("Waist in inches") {
                    let nextIn = (set ? inches : 30) + 1
                    waistCm.wrappedValue = min(160, nextIn * UnitFormatter.centimetersPerInch)
                } onDecrement: {
                    let nextIn = inches - 1
                    // Stepping below the ~24″ floor clears it back to unset (optional).
                    waistCm.wrappedValue = nextIn < 24 ? 0 : nextIn * UnitFormatter.centimetersPerInch
                }
                    .labelsHidden()
                    .accessibilityLabel(set ? "Waist, \(Int(inches)) inches" : "Waist not set")
            }
        }
        .fixedSize()
    }

    /// Entered VO₂max: 0 = auto. Half-unit steps; the first step from auto lands at 25 ml/kg/min, and
    /// stepping below 10 clears it back to auto. Every change records today's date and weight.
    var vo2maxField: some View {
        let set = profile.vo2maxManual > 0
        return HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                Text(set ? String(format: "%.1f", locale: .current, profile.vo2maxManual) : String(localized: "Auto"))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(set ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    .frame(minWidth: NoopMetrics.formValueColumnWidth, alignment: .center)
                if set {
                    Text("ml/kg/min")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize()
                }
            }
            .fixedSize()
            if profileEditing {
                Stepper("VO₂max") {
                    profile.setManualVO2max(min(90, set ? profile.vo2maxManual + 0.5 : 25))
                } onDecrement: {
                    let next = profile.vo2maxManual - 0.5
                    profile.setManualVO2max(next < 10 ? nil : next)
                }
                    .labelsHidden()
                    .accessibilityLabel(set ? "VO₂max, \(String(format: "%.1f", profile.vo2maxManual)) millilitres per kilogram per minute" : "VO₂max automatic")
            }
        }
        .fixedSize()
    }

    /// "Entered 29 Sep 2026" under an entered VO₂max.
    var vo2maxEnteredCaption: String {
        let date = WeightSeries.date(forDay: profile.vo2maxManualDay)
            .map { $0.formatted(date: .abbreviated, time: .omitted) } ?? profile.vo2maxManualDay
        return String(localized: "Entered \(date)")
    }

    /// Where the maximum heart rate in use comes from (`MaxHeartRate`), so the number beside it is never
    /// unexplained: the wearer's own value, the level measured in workouts with the day it was last
    /// confirmed, or the estimate from age.
    var maxHeartRateCaption: String {
        switch profile.maxHeartRate.source {
        case .override:
            return String(localized: "Manual override")
        case .measured:
            let day = ProfileStore.measuredMaxHeartRate?.confirmedOn ?? ""
            let date = WeightSeries.date(forDay: day)
                .map { $0.formatted(date: .abbreviated, time: .omitted) } ?? day
            return String(localized: "Measured in your workouts, confirmed \(date)")
        case .gellish:
            return String(localized: "Estimated from your age")
        case .default:
            return String(localized: "Automatic")
        }
    }

    /// HR-max override: 0 = auto. Shown as a compact tabular value with a stepper.
    var hrMaxField: some View {
        HStack(spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space1) {
                // Always a number: the measured or estimated value when automatic (muted), so the column
                // never has to fit a word, and the caption below says where it comes from.
                Text("\(profile.hrMax)")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(profile.hrMaxOverride > 0
                                     ? StrandPalette.textPrimary
                                     : StrandPalette.textTertiary)
                    .frame(width: NoopMetrics.formValueColumnWidth, alignment: .center)
                Text("bpm")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            if profileEditing {
                // Steps from the value on screen: from automatic, one beat either side of the automatic
                // value rather than from 0; below 120 it returns to automatic.
                Stepper("Max heart rate override") {
                    let current = profile.hrMax
                    profile.hrMaxOverride = min(230, current + 1)
                } onDecrement: {
                    let current = profile.hrMax
                    profile.hrMaxOverride = current - 1 < 120 ? 0 : current - 1
                }
                    .labelsHidden()
                    .accessibilityLabel("Max heart rate override, \(profile.hrMaxOverride == 0 ? "automatic" : "\(profile.hrMaxOverride) bpm")")
            }
        }
        .fixedSize()
    }
}
