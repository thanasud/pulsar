import Foundation

/// What a nutrition label said, read from the text the phone recognised on it (Vision on Apple, Tesseract on
/// Android). Pure and platform-neutral, so both apps read a label the same way. The wearer checks every value
/// in a form before anything is saved; this only fills the form.
public struct NutritionLabelReading: Equatable, Sendable {
    public enum Basis: String, Sendable { case per100g, per100ml }

    /// Canonical nutrient keys (`FoodNutrient` raw values in StrandCore) per 100 g or 100 ml.
    public var per100: [String: Double]
    public var basis: Basis
    /// The portion the label names ("Portion (30 g)"), when it names one in grams or millilitres.
    public var servingAmount: Double?

    /// Energy and the three macronutrients were all found: enough to log the food.
    public var isComplete: Bool {
        ["energy_kcal", "protein_g", "carbs_g", "fat_g"].allSatisfy { per100[$0] != nil }
    }
}

public enum NutritionLabelParser {
    /// Label words in German, English and Thai, most specific first, so "davon gesättigte Fettsäuren" is read as
    /// saturated fat before "Fett" can claim it. An empty key marks a label whose value must be ignored (and still
    /// takes a slot in two-column pairing).
    static let labels: [(key: String, patterns: [String])] = [
        ("sat_fat_g", ["gesattigte fettsauren", "gesattigte", "saturates", "saturated fat", "saturated", "ไขมันอิ่มตัว"]),
        ("mono_fat_g", ["einfach ungesattigte", "monounsaturates", "monounsaturated", "ไขมันไม่อิ่มตัวเชิงเดี่ยว"]),
        ("poly_fat_g", ["mehrfach ungesattigte", "polyunsaturates", "polyunsaturated", "ไขมันไม่อิ่มตัวเชิงซ้อน"]),
        ("", ["ไขมันทรานส์", "trans fat", "โคเลสเตอรอล", "คอเลสเตอรอล", "cholesterol", "added sugar", "ไขมันไม่อิ่มตัว"]),
        ("sugar_g", ["zucker", "sugars", "sugar", "น\u{0E49}\u{0E33}ตาล"]),
        ("fiber_g", ["ballaststoffe", "fibre", "fiber", "ใยอาหาร"]),
        ("fat_g", ["fett", "fat", "ไขมันทั้งหมด", "ไขมัน"]),
        ("carbs_g", ["kohlenhydrate", "kohlenhydrat", "carbohydrates", "carbohydrate", "carbs", "คาร์โบไฮเดรต"]),
        ("protein_g", ["eiweiss", "protein", "โปรตีน"]),
        ("salt_g", ["salz", "salt"]),
        ("sodium_mg", ["natrium", "sodium", "โซเดียม"]),
        ("energy_kcal", ["brennwert", "energiewert", "energie", "energy", "kalorien", "calories", "พลังงาน"]),
    ]

    private static let numbersOnlyPattern =
        #"^(?:[\d\s.,<>~()/%]|kcal|kj|mg|ml|g|กิโลแคลอรี|แคลอรี|มิลลิกรัม|มิลลิลิตร|กรัม|มก|มล|ก)+$"#
    private static let energyFromFatPattern = #"\(?\s*(?:พลังงานจากไขมัน|calories from fat)[^)]*\)?"#
    /// "2,000 kcal a day" and "energy per gram: fat = 9" below the table are no values of this food.
    private static let footnotePattern = #"วันละ|ต่อกรัม|calories a day|calorie diet"#
    /// "Net weight 100 g" and "4 servings (100 g)" are the pack, not a column of values per 100 g.
    private static let packPattern = #"สุทธิ|\bnet\s*(?:w|vol|content|\d)|\bservings\b|\bportionen\b"#

    public static func parse(lines raw: [String]) -> NutritionLabelReading {
        let lines = raw.map(normalise)
            .map { $0.replacingOccurrences(of: energyFromFatPattern, with: "", options: .regularExpression) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: footnotePattern, options: .regularExpression) == nil }
        let has100ml = has100Column(#"(?:ml\b|มล|มิลลิลิตร)"#, in: lines)
        let has100g = has100Column(#"(?:g\b|กรัม|ก\.)"#, in: lines)
        let has100Column = has100ml || has100g
        let servingInfo = serving(in: lines)
        let basis: NutritionLabelReading.Basis
        if has100Column {
            basis = has100ml && !has100g ? .per100ml : .per100g
        } else if let servingInfo {
            basis = servingInfo.isMl ? .per100ml : .per100g
        } else {
            basis = .per100g
        }

        var per100: [String: Double] = [:]
        var waiting: [String] = []   // labels read without a number, for labels printed as a column
        var numberLines: [[Double]] = []

        for line in lines {
            if let key = label(in: line) {
                if key.isEmpty {
                    if numbers(in: line).first == nil { waiting.append("") }
                } else if key == "energy_kcal" {
                    if let kcal = energyKcal(in: line, allowBare: !has100Column) {
                        if per100[key] == nil { per100[key] = kcal }
                    } else if per100[key] == nil {
                        waiting.append(key)
                    }
                } else if let value = numbers(in: afterLabel(line, key)).first {
                    if per100[key] == nil { per100[key] = value }
                } else if per100[key] == nil {
                    waiting.append(key)
                }
            } else if !line.contains(where: \.isLetter) || line.range(of: numbersOnlyPattern,
                                                                     options: .regularExpression) != nil {
                let values = numbers(in: line)
                if !values.isEmpty { numberLines.append(values) }
                if let kcal = energyKcal(in: line), waiting.first == "energy_kcal" {
                    per100["energy_kcal"] = kcal
                    waiting.removeFirst()
                    numberLines.removeLast()
                }
            }
        }
        // A column of labels and a column of numbers, read one after the other: pair them in order.
        for (key, values) in zip(waiting, numberLines) where !key.isEmpty && per100[key] == nil {
            if let first = values.first { per100[key] = first }
        }
        if !has100Column, let amount = servingInfo?.amount {
            let factor = 100.0 / amount
            per100 = per100.mapValues { $0 * factor }
            for (key, value) in per100 { per100[key] = rounded(value, for: key) }
            if per100["salt_g"] == nil, let sodium = per100["sodium_mg"] {
                per100["salt_g"] = rounded(sodium * 2.5 / 1000, for: "salt_g")
            }
            if per100["sodium_mg"] == nil, let salt = per100["salt_g"] {
                per100["sodium_mg"] = rounded(salt / 2.5 * 1000, for: "sodium_mg")
            }
        } else {
            if per100["salt_g"] == nil, let sodium = per100["sodium_mg"] { per100["salt_g"] = sodium * 2.5 / 1000 }
            if per100["sodium_mg"] == nil, let salt = per100["salt_g"] { per100["sodium_mg"] = salt / 2.5 * 1000 }
        }
        per100 = per100.filter { key, value in
            value.isFinite && value >= 0 && (key == "energy_kcal" ? value <= 950 : key == "sodium_mg" ? value <= 40_000 : value <= 100)
        }
        return NutritionLabelReading(per100: per100, basis: basis,
                                     servingAmount: servingInfo.flatMap { $0.amount == 100 ? nil : $0.amount })
    }

    // MARK: Pieces

    /// Thai digits as ASCII, lower case, accents folded, "ำ" normalised, decimal commas as points, OCR slips undone.
    static func normalise(_ line: String) -> String {
        var text = String(line.unicodeScalars.map { scalar -> Character in
            if scalar.value >= 0x0E50 && scalar.value <= 0x0E59 {
                return Character(UnicodeScalar(scalar.value - 0x0E50 + 0x30)!)
            }
            return Character(scalar)
        }).lowercased()
        for (from, to) in [("ä", "a"), ("ö", "o"), ("ü", "u"), ("ß", "ss"), ("é", "e"), ("è", "e"), ("à", "a")] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        // "ำ" can arrive decomposed (U+0E4D [tone] U+0E32) or with a tone mark after U+0E33; fold without NFKC.
        text = text.replacingOccurrences(of: #"\x{0E4D}([\x{0E48}-\x{0E4B}]?)\x{0E32}"#, with: "$1\u{0E33}", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\x{0E33}([\x{0E48}-\x{0E4B}])"#, with: "$1\u{0E33}", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<![\d.,])([1-9]\d{0,2}),(\d{3})(?![\d,.])"#, with: "$1$2", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<=\d)[oO](?=\d|\s?g\b)"#, with: "0", options: .regularExpression)
        return text
    }

    static func label(in line: String) -> String? {
        for entry in labels {
            for pattern in entry.patterns where line.range(of: #"\b"# + pattern, options: .regularExpression) != nil {
                return entry.key
            }
        }
        return nil
    }

    /// The text after the label word, so "Fett 3.1 g" reads 3.1 and not a number before the word.
    static func afterLabel(_ line: String, _ key: String) -> String {
        guard let entry = labels.first(where: { $0.key == key }) else { return line }
        for pattern in entry.patterns {
            if let range = line.range(of: #"\b"# + pattern + #"[a-z]*"#, options: .regularExpression) {
                return String(line[range.upperBound...])
            }
        }
        return line
    }

    /// Whether the values are printed per 100 g or 100 ml. "Per 100 g" says so on any line; a bare "100 g" does not when
    /// it is the amount of a nutrient, the size of the pack or the serving itself.
    private static func has100Column(_ unit: String, in lines: [String]) -> Bool {
        lines.contains { line in
            if line.range(of: #"(?:\bper|\bpro|\bje|ต่อ)\s*100\s*"# + unit, options: .regularExpression) != nil { return true }
            return line.range(of: #"(?<![\d.])100\s*"# + unit, options: .regularExpression) != nil
                && label(in: line) == nil && line.range(of: packPattern, options: .regularExpression) == nil
                && serving(in: [line])?.amount != 100
        }
    }

    /// Numbers in reading order, without the percentages of a daily need. "<0.5" reads 0.5, "Spuren"/"traces" read 0.
    static func numbers(in line: String) -> [Double] {
        let text = line.replacingOccurrences(of: #"\d+(?:\.\d+)?\s*%"#, with: " ", options: .regularExpression)
        if text.range(of: #"\b(spuren|traces?)\b"#, options: .regularExpression) != nil { return [0] }
        let regex = try! NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)"#)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            Double(ns.substring(with: $0.range(at: 1)))
        }
    }

    /// kcal from an energy line: kcal / Thai calorie words first, then kJ / 4.184, then a bare number after the label.
    static func energyKcal(in line: String, allowBare: Bool = false) -> Double? {
        if let match = first(#"(\d+(?:\.\d+)?)\s?(?:kcal|กิโลแคลอรี|แคลอรี)"#, in: line) { return match }
        if let kj = first(#"(\d+(?:\.\d+)?)\s?kj"#, in: line) { return (kj / 4.184 * 10).rounded() / 10 }
        guard allowBare, !line.contains("kj") else { return nil }
        return first(#"^\D*(\d++(?:\.\d++)?+)(?!\s*(?:mg|ml|g\b|%|oz|กรัม|มิลลิกรัม|มิลลิลิตร|มก|มล|ก))"#,
                     in: afterLabel(line, "energy_kcal"))
    }

    static func serving(in lines: [String]) -> (amount: Double, isMl: Bool)? {
        let servingWord = #"(?:หนึ่งหน่วยบริโภค|serving size|pro portion|per portion|per serving|portion(?!en)|serving(?!s))"#
        let unit = #"(ml\b|มล\.?(?=[\s),;/]|$)|มิลลิลิตร|g\b|กรัม|ก\.?(?=[\s),;/]|$))"#
        let bracketed = servingWord + #"[^()]*\([^()]*?(?<![\d.])(\d+(?:\.\d+)?)\s*"# + unit
        let plainPatterns = [
            servingWord + #".{0,24}?(?<![\d.])(\d+(?:\.\d+)?)\s*"# + unit,
            #"(\d+(?:\.\d+)?)\s*"# + unit + #"\s*(?:portion|serving)"#,
        ]
        for line in lines where label(in: line) == nil {
            if let match = firstPair(bracketed, in: line), match.0 > 0 {
                return (match.0, isMlUnit(match.1))
            }
        }
        for line in lines where label(in: line) == nil {
            for pattern in plainPatterns {
                if let match = firstPair(pattern, in: line), match.0 > 0 {
                    return (match.0, isMlUnit(match.1))
                }
            }
        }
        return nil
    }

    private static func rounded(_ value: Double, for key: String) -> Double {
        if key == "sodium_mg" { return value.rounded() }
        if key == "salt_g" { return (value * 100).rounded() / 100 }
        return (value * 10).rounded() / 10
    }

    private static func isMlUnit(_ unit: String) -> Bool {
        unit.hasPrefix("ml") || unit.hasPrefix("มล") || unit.hasPrefix("มิลลิลิตร")
    }

    private static func first(_ pattern: String, in text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return Double(ns.substring(with: match.range(at: 1)))
    }

    private static func firstPair(_ pattern: String, in text: String) -> (Double, String)? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let value = Double(ns.substring(with: match.range(at: 1))) else { return nil }
        return (value, ns.substring(with: match.range(at: 2)))
    }
}
