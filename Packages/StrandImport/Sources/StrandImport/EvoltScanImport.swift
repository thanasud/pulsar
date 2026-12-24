import Foundation

// MARK: - Evolt 360 body scan PDF text parser (review required)
//
// Pure text parser for the PDFKit text of an Evolt 360 body scan sheet (page 1).
// Returns nil unless the header, date, height/weight line, five composition rows,
// and total checks all match, so the caller can fall back to `LabReportTextImport`.

/// One parsed Evolt 360 scan, with its Gregorian calendar date and extracted candidates.
public struct EvoltScan: Sendable, Equatable {
    public let date: DateComponents
    public let candidates: [LabReportTextCandidate]

    public init(date: DateComponents, candidates: [LabReportTextCandidate]) {
        self.date = date
        self.candidates = candidates
    }
}

public enum EvoltScanImport {
    public static func parse(text: String) -> EvoltScan? {
        guard text.count <= LabReportTextImport.maxCharacters else { return nil }
        guard text.range(of: "360 body scan", options: .caseInsensitive) != nil else { return nil }

        guard let date = parseDate(in: text) else { return nil }

        let lines = text.components(separatedBy: .newlines)
        guard let (bodyLineIndex, height, weight) = parseBodyLine(in: lines) else { return nil }
        guard height > 0, weight > 0 else { return nil }

        let rows = parseCompositionRows(in: lines, startingAt: bodyLineIndex + 1)
        guard rows.count == 5 else { return nil }

        let lean = rows[0][0]
        let fat = rows[0][1]
        let visceralLevel = rows[0][2]
        let skeletalMuscle = rows[1][0]
        let subcutaneousFat = rows[1][1]
        let visceralFatMass = rows[2][1]
        let visceralFatArea = rows[3][1]
        let bmr = rows[3][2]
        let bodyWater = rows[4][0]
        let bodyFatPct = rows[4][1]

        guard lean > 0, fat > 0 else { return nil }
        guard abs(lean + fat - weight) <= 0.5 else { return nil }
        guard abs(fat / weight * 100.0 - bodyFatPct) <= 1.0 else { return nil }

        var candidates: [LabReportTextCandidate] = []
        func add(_ key: String, _ value: Double) {
            guard value.isFinite, let def = MarkerCatalog.definition(for: key) else { return }
            candidates.append(LabReportTextCandidate(
                markerKey: def.key,
                category: def.category,
                value: value,
                unit: def.canonicalUnit
            ))
        }

        add("height", height)
        add("weight", weight)
        add("lean_mass", lean)
        add("fat_mass", fat)
        add("visceral_fat_level", visceralLevel)
        add("skeletal_muscle", skeletalMuscle)
        add("subcutaneous_fat_mass", subcutaneousFat)
        add("visceral_fat_mass", visceralFatMass)
        add("visceral_fat_area", visceralFatArea)
        add("scan_bmr", bmr)
        add("body_water", bodyWater)
        add("body_fat", bodyFatPct)

        if let segments = parseSegments(in: text, expectedLean: lean, expectedFat: fat) {
            for (key, value) in segments {
                add(key, value)
            }
        }

        return EvoltScan(date: date, candidates: candidates)
    }

    // MARK: - Date

    private static func parseDate(in text: String) -> DateComponents? {
        let pattern = "\\b([0-9]{2})-([0-9]{2})-([0-9]{4})\\s+[0-9]{1,2}:[0-9]{2}\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let dayRange = Range(match.range(at: 1), in: text),
              let monthRange = Range(match.range(at: 2), in: text),
              let yearRange = Range(match.range(at: 3), in: text),
              let day = Int(text[dayRange]),
              let month = Int(text[monthRange]),
              let year = Int(text[yearRange]),
              LabMarkerCsvImport.validDay(year: year, month: month, day: day) != nil
        else { return nil }

        return DateComponents(year: year, month: month, day: day)
    }

    // MARK: - Height and weight line

    private static func parseBodyLine(in lines: [String]) -> (index: Int, height: Double, weight: Double)? {
        let pattern = "(?i)([0-9]+(?:[.,][0-9]+)?)\\s*cm\\s+([0-9]+(?:[.,][0-9]+)?)\\s*kg\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for (index, line) in lines.enumerated() {
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let hRange = Range(match.range(at: 1), in: line),
                  let wRange = Range(match.range(at: 2), in: line),
                  let height = parseDecimal(String(line[hRange])),
                  let weight = parseDecimal(String(line[wRange]))
            else { continue }
            return (index, height, weight)
        }
        return nil
    }

    // MARK: - Composition rows

    private static func parseCompositionRows(in lines: [String], startingAt start: Int) -> [[Double]] {
        guard start < lines.count else { return [] }
        var rows: [[Double]] = []
        for line in lines[start...] {
            if line.range(of: "segmental analysis", options: .caseInsensitive) != nil {
                break
            }
            if let values = parseRowOfThree(line) {
                rows.append(values)
                if rows.count == 5 { break }
            }
        }
        return rows
    }

    private static func parseRowOfThree(_ line: String) -> [Double]? {
        var cleaned = line
        // Drop bracketed and parenthesised ranges/notes (including unclosed ones to avoid leaking range numbers).
        cleaned = replacing(cleaned, pattern: "\\[[^\\]]*(?:\\]|$)", with: " ")
        cleaned = replacing(cleaned, pattern: "\\([^\\)]*(?:\\)|$)", with: " ")
        // Drop "/ Word" ratings (one or more words).
        cleaned = replacing(cleaned, pattern: "/\\s*[A-Za-z]+(?:\\s+[A-Za-z]+)*", with: " ")
        // Drop units in any case, including when glued to a number.
        cleaned = replacing(cleaned, pattern: "(?i)(?:kcal|cm2|cm²|kg|%)", with: " ")

        let tokens = cleaned.split(whereSeparator: { $0.isWhitespace })
        guard tokens.count == 3 else { return nil }

        var values: [Double] = []
        values.reserveCapacity(3)
        for token in tokens {
            guard let v = parseDecimal(String(token)) else { return nil }
            values.append(v)
        }
        return values
    }

    // MARK: - Segments

    private static func parseSegments(
        in text: String,
        expectedLean: Double,
        expectedFat: Double
    ) -> [(String, Double)]? {
        // The explanations on later pages name the segmental analysis again, so the end mark comes first.
        guard let endRange = text.range(of: "calorie recommendations", options: .caseInsensitive),
              let startRange = text.range(of: "segmental analysis", options: [.caseInsensitive, .backwards],
                                          range: text.startIndex..<endRange.lowerBound)
        else { return nil }
        var section = String(text[startRange.upperBound..<endRange.lowerBound])
        section = replacing(section, pattern: "\\[[^\\]]*(?:\\]|$)", with: " ")
        section = replacing(section, pattern: "\\([^\\)]*(?:\\)|$)", with: " ")

        let pattern = "([0-9]+(?:[.,][0-9]+)?)\\s*/\\s*[A-Za-z]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: section, range: NSRange(section.startIndex..., in: section))
        guard matches.count == 11 else { return nil }

        var values: [Double] = []
        values.reserveCapacity(11)
        for match in matches {
            guard let r = Range(match.range(at: 1), in: section),
                  let v = parseDecimal(String(section[r]))
            else { return nil }
            values.append(v)
        }

        // Between the 6th value (torso fat) and the 7th value (waist-hip ratio) there must be "<n> cm".
        guard let r5 = Range(matches[5].range, in: section),
              let r6 = Range(matches[6].range, in: section),
              r5.upperBound <= r6.lowerBound
        else { return nil }
        let between = section[r5.upperBound..<r6.lowerBound]
        guard between.range(of: "(?i)[0-9]+(?:[.,][0-9]+)?\\s*cm\\b", options: .regularExpression) != nil else {
            return nil
        }

        // Order: left arm lean/fat, right arm lean/fat, torso lean/fat, [ratio skipped], left leg lean/fat, right leg lean/fat.
        let leanArmL = values[0]
        let fatArmL = values[1]
        let leanArmR = values[2]
        let fatArmR = values[3]
        let leanTorso = values[4]
        let fatTorso = values[5]
        let leanLegL = values[7]
        let fatLegL = values[8]
        let leanLegR = values[9]
        let fatLegR = values[10]

        let leanSum = leanArmL + leanArmR + leanTorso + leanLegL + leanLegR
        let fatSum = fatArmL + fatArmR + fatTorso + fatLegL + fatLegR
        // The scan has no segment for the head, so the parts come to less than the total (84 % on a real sheet).
        let share = 0.7...1.05
        guard share.contains(leanSum / expectedLean), share.contains(fatSum / expectedFat) else { return nil }

        return [
            ("lean_arm_l", leanArmL),
            ("fat_arm_l", fatArmL),
            ("lean_arm_r", leanArmR),
            ("fat_arm_r", fatArmR),
            ("lean_torso", leanTorso),
            ("fat_torso", fatTorso),
            ("lean_leg_l", leanLegL),
            ("fat_leg_l", fatLegL),
            ("lean_leg_r", leanLegR),
            ("fat_leg_r", fatLegR),
        ]
    }

    // MARK: - Helpers

    private static func parseDecimal(_ raw: String) -> Double? {
        guard raw.range(of: "^[+-]?[0-9]+(?:[.,][0-9]+)?$", options: .regularExpression) != nil else {
            return nil
        }
        guard let value = Double(raw.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
            return nil
        }
        return value
    }

    private static func replacing(_ s: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(
            in: s,
            range: NSRange(s.startIndex..., in: s),
            withTemplate: replacement
        )
    }
}
