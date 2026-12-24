import Foundation

// MARK: - Marker dictionary (non-diagnostic)
//
// MarkerCatalog.swift — a small dictionary of common, NON-DIAGNOSTIC marker
// definitions so the user can pick a marker by name (with a sensible canonical unit
// and decimal precision prefilled) instead of typing everything free-hand.
//
// Per the Health Records design spec (2026-06-19-v5-health-records-design.md,
// §"New" and §"Non-clinical / legal framing"):
//   - This ships NO reference-range tables. `referenceTextHint` is a neutral
//     placeholder prompting the user to copy the range FROM THEIR OWN REPORT — NOOP
//     never defines, computes, or asserts a normal range.
//   - `higherIsBetter` is intentionally `nil` for every entry: NOOP makes no value
//     judgement about a marker's direction. The field exists only so a future
//     descriptive sparkline could phrase a trend, never a clinical verdict.
//   - The catalog is NOT a gate: a user can always add a custom marker (free name +
//     unit), so the store is never limited by this dictionary.
//
// Pure data — no DB, no I/O. Mirrors the flat, deterministic style of the other
// StrandImport model files.

/// A non-diagnostic marker definition: how to label and format one marker the user
/// chooses from the picker. Carries NO clinical thresholds.
public struct MarkerDefinition: Sendable, Equatable, Codable {
    /// Stable key stored on every `LabMarker` (e.g. `"ldl"`, `"bp_systolic"`).
    public let key: String
    /// Human display name (e.g. `"LDL cholesterol"`).
    public let displayName: String
    /// Organisational category for grouping in the Lab Book.
    public let category: LabMarkerCategory
    /// Canonical unit prefilled in the editor (e.g. `"mmol/L"`, `"mmHg"`).
    public let canonicalUnit: String
    /// How many decimal places to show for this marker's values.
    public let decimals: Int
    /// Neutral placeholder prompting the user to copy the range from their own
    /// report. NOT a shipped reference range (see file header). `nil` where a range
    /// makes no sense (e.g. body measurements, notes).
    public let referenceTextHint: String?
    /// Direction hint — ALWAYS `nil` (NOOP makes no value judgement). Present only as
    /// a deliberate, documented placeholder so no caller infers a default of `true`.
    public let higherIsBetter: Bool?

    public init(
        key: String,
        displayName: String,
        category: LabMarkerCategory,
        canonicalUnit: String,
        decimals: Int,
        referenceTextHint: String? = nil,
        higherIsBetter: Bool? = nil
    ) {
        self.key = key
        self.displayName = displayName
        self.category = category
        self.canonicalUnit = canonicalUnit
        self.decimals = decimals
        self.referenceTextHint = referenceTextHint
        self.higherIsBetter = higherIsBetter
    }
}

/// The built-in, non-diagnostic marker dictionary. Extensible at runtime via custom
/// markers — see `custom(key:displayName:unit:)`.
public enum MarkerCatalog {

    /// A neutral hint shown in the range field — the user copies their own report's
    /// range here; NOOP ships none.
    private static let fromReport = "From your own report (optional)"

    /// ~30 common markers across the categories. Order is the suggested picker order.
    /// Reference hints are neutral prompts only; `higherIsBetter` is `nil` everywhere.
    public static let builtIn: [MarkerDefinition] = [
        // Lipids (blood panel)
        .init(key: "total_cholesterol", displayName: "Total cholesterol", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 2, referenceTextHint: fromReport),
        .init(key: "ldl", displayName: "LDL cholesterol", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 2, referenceTextHint: fromReport),
        .init(key: "hdl", displayName: "HDL cholesterol", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 2, referenceTextHint: fromReport),
        .init(key: "triglycerides", displayName: "Triglycerides", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 2, referenceTextHint: fromReport),
        // Glucose
        .init(key: "fasting_glucose", displayName: "Fasting glucose", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 1, referenceTextHint: fromReport),
        .init(key: "hba1c", displayName: "HbA1c", category: .bloodPanel, canonicalUnit: "mmol/mol", decimals: 0, referenceTextHint: fromReport),
        // Iron studies
        .init(key: "ferritin", displayName: "Ferritin", category: .bloodPanel, canonicalUnit: "µg/L", decimals: 0, referenceTextHint: fromReport),
        .init(key: "iron", displayName: "Serum iron", category: .bloodPanel, canonicalUnit: "µmol/L", decimals: 1, referenceTextHint: fromReport),
        .init(key: "transferrin_saturation", displayName: "Transferrin saturation", category: .bloodPanel, canonicalUnit: "%", decimals: 0, referenceTextHint: fromReport),
        .init(key: "haemoglobin", displayName: "Haemoglobin", category: .bloodPanel, canonicalUnit: "g/L", decimals: 0, referenceTextHint: fromReport),
        // Vitamins
        .init(key: "vitamin_d", displayName: "Vitamin D", category: .bloodPanel, canonicalUnit: "nmol/L", decimals: 0, referenceTextHint: fromReport),
        .init(key: "vitamin_b12", displayName: "Vitamin B12", category: .bloodPanel, canonicalUnit: "ng/L", decimals: 0, referenceTextHint: fromReport),
        .init(key: "folate", displayName: "Folate", category: .bloodPanel, canonicalUnit: "µg/L", decimals: 1, referenceTextHint: fromReport),
        // Thyroid
        .init(key: "tsh", displayName: "TSH", category: .bloodPanel, canonicalUnit: "mIU/L", decimals: 2, referenceTextHint: fromReport),
        .init(key: "free_t4", displayName: "Free T4", category: .bloodPanel, canonicalUnit: "pmol/L", decimals: 1, referenceTextHint: fromReport),
        // Inflammation
        .init(key: "crp", displayName: "C-reactive protein (CRP)", category: .bloodPanel, canonicalUnit: "mg/L", decimals: 1, referenceTextHint: fromReport),
        // Kidney
        .init(key: "egfr", displayName: "eGFR", category: .bloodPanel, canonicalUnit: "mL/min/1.73m²", decimals: 0, referenceTextHint: fromReport),
        .init(key: "creatinine", displayName: "Creatinine", category: .bloodPanel, canonicalUnit: "µmol/L", decimals: 0, referenceTextHint: fromReport),
        // Liver
        .init(key: "alt", displayName: "ALT", category: .bloodPanel, canonicalUnit: "U/L", decimals: 0, referenceTextHint: fromReport),
        .init(key: "ast", displayName: "AST", category: .bloodPanel, canonicalUnit: "U/L", decimals: 0, referenceTextHint: fromReport),
        .init(key: "ggt", displayName: "GGT", category: .bloodPanel, canonicalUnit: "U/L", decimals: 0, referenceTextHint: fromReport),
        // Electrolytes
        .init(key: "sodium", displayName: "Sodium", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 0, referenceTextHint: fromReport),
        .init(key: "potassium", displayName: "Potassium", category: .bloodPanel, canonicalUnit: "mmol/L", decimals: 1, referenceTextHint: fromReport),
        // Blood pressure (the paired marker — see LabBookProjection.bpSystolicKey/bpDiastolicKey)
        .init(key: "bp_systolic", displayName: "Blood pressure (systolic)", category: .bloodPressure, canonicalUnit: "mmHg", decimals: 0, referenceTextHint: fromReport),
        .init(key: "bp_diastolic", displayName: "Blood pressure (diastolic)", category: .bloodPressure, canonicalUnit: "mmHg", decimals: 0, referenceTextHint: fromReport),
        .init(key: "resting_pulse", displayName: "Resting pulse", category: .bloodPressure, canonicalUnit: "bpm", decimals: 0, referenceTextHint: fromReport),
        // Body measurements
        .init(key: "weight", displayName: "Weight", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "body_fat", displayName: "Body fat", category: .bodyMeasurement, canonicalUnit: "%", decimals: 1),
        .init(key: "waist", displayName: "Waist circumference", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "height", displayName: "Height", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        // Circumferences. Only `waist` has an Apple Health counterpart; the rest are NOOP-local, which
        // the Body page states so their absence from Health does not read as a sync fault. Sided sites
        // are separate keys rather than one key with a side field: the store projects by key, and a
        // left/right difference is only readable when each side has its own series.
        .init(key: "neck", displayName: "Neck", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "shoulders", displayName: "Shoulders", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "chest", displayName: "Chest", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        // Hevy tracks waist and abdomen as SEPARATE sites (waist at the narrowest point, abdomen at the
        // navel), and people who have been logging there have two different series. Collapsing them
        // into one key would silently merge two measurements taken at different heights.
        .init(key: "abdomen", displayName: "Abdomen", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "hips", displayName: "Hips", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "thigh_l", displayName: "Thigh (left)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "thigh_r", displayName: "Thigh (right)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "calf_l", displayName: "Calf (left)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "calf_r", displayName: "Calf (right)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "biceps_l", displayName: "Biceps (left)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "biceps_r", displayName: "Biceps (right)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "forearm_l", displayName: "Forearm (left)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        .init(key: "forearm_r", displayName: "Forearm (right)", category: .bodyMeasurement, canonicalUnit: "cm", decimals: 1),
        // Body scan composition & segments (excluded from generic text extraction via bodyScanKeys).
        .init(key: "lean_mass", displayName: "Lean body mass", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "skeletal_muscle", displayName: "Skeletal muscle", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "fat_mass", displayName: "Fat mass", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "subcutaneous_fat_mass", displayName: "Subcutaneous fat mass", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "visceral_fat_mass", displayName: "Visceral fat mass", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "visceral_fat_area", displayName: "Visceral fat area", category: .bodyMeasurement, canonicalUnit: "cm²", decimals: 0),
        .init(key: "visceral_fat_level", displayName: "Visceral fat level", category: .bodyMeasurement, canonicalUnit: "", decimals: 0),
        .init(key: "body_water", displayName: "Body water", category: .bodyMeasurement, canonicalUnit: "L", decimals: 1),
        .init(key: "scan_bmr", displayName: "Basal rate (body scan)", category: .bodyMeasurement, canonicalUnit: "kcal", decimals: 0),
        .init(key: "lean_arm_l", displayName: "Lean mass, left arm", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "lean_arm_r", displayName: "Lean mass, right arm", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "lean_torso", displayName: "Lean mass, torso", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "lean_leg_l", displayName: "Lean mass, left leg", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "lean_leg_r", displayName: "Lean mass, right leg", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "fat_arm_l", displayName: "Fat mass, left arm", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "fat_arm_r", displayName: "Fat mass, right arm", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "fat_torso", displayName: "Fat mass, torso", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "fat_leg_l", displayName: "Fat mass, left leg", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
        .init(key: "fat_leg_r", displayName: "Fat mass, right leg", category: .bodyMeasurement, canonicalUnit: "kg", decimals: 1),
    ]

    /// Keys added for body scans. Kept out of `LabReportTextImport` so lines like "Visceral fat: 6"
    /// or "Fat mass: 20 kg" in ordinary reports do not change what the general text reader finds.
    public static let bodyScanKeys: Set<String> = [
        "lean_mass", "skeletal_muscle", "fat_mass", "subcutaneous_fat_mass",
        "visceral_fat_mass", "visceral_fat_area", "visceral_fat_level",
        "body_water", "scan_bmr",
        "lean_arm_l", "lean_arm_r", "lean_torso", "lean_leg_l", "lean_leg_r",
        "fat_arm_l", "fat_arm_r", "fat_torso", "fat_leg_l", "fat_leg_r",
    ]

    /// The circumference sites, in head-to-toe order — the order the capture sheet and the Body page
    /// list them in. Kept here rather than in the view so both surfaces cannot drift apart, and so a
    /// site added to the catalog appears everywhere at once.
    public static let circumferenceKeys = [
        "neck", "shoulders", "chest", "waist", "abdomen", "hips",
        "biceps_l", "biceps_r", "forearm_l", "forearm_r",
        "thigh_l", "thigh_r", "calf_l", "calf_r",
    ]

    /// Fast lookup by key. Built once from `builtIn`.
    private static let byKey: [String: MarkerDefinition] = {
        var m: [String: MarkerDefinition] = [:]
        for d in builtIn { m[d.key] = d }
        return m
    }()

    /// The built-in definition for `key`, or `nil` if it's a custom marker.
    public static func definition(for key: String) -> MarkerDefinition? {
        byKey[key]
    }

    /// Build a definition for a user-added custom marker. Categorised as `.other`
    /// with no reference hint and no direction judgement — the store is never gated
    /// by the built-in dictionary.
    public static func custom(key: String, displayName: String, unit: String, decimals: Int = 1) -> MarkerDefinition {
        MarkerDefinition(
            key: key,
            displayName: displayName,
            category: .other,
            canonicalUnit: unit,
            decimals: decimals,
            referenceTextHint: nil,
            higherIsBetter: nil
        )
    }
}
