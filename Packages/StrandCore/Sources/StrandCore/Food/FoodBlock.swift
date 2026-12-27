import Foundation

// FoodBlock.swift — the pre-formatted food block (plan "Topf aus Zutaten", Q1, Q3, Q6, Q8, Q12, N3).
//
// The wearer plans a dish in a chat with ChatGPT, Claude or Gemini and asks for it "for NOOP". The chat answers with
// one short block: the dish, its portions and every ingredient with its raw or dry weight and a German search name.
// The chat never computes nutrients for NOOP: NOOP takes them from its own table (`FoodBlockMatch`). The values per
// 100 g a block may carry are a check on the chosen food and are never stored.
//
// The format is specified in `docs/FOOD_BLOCK_FORMAT.md`. Every example there is a test case
// (`FoodBlockFormatDocTests`), and the template the app offers is the one the document quotes, so a change of format
// without the document and the template fails a test.
//
// Analysis migration required: no. A parser; nothing derived is stored.
//
// The template is a prompt the wearer copies into a chat app; it is never shown as a screen's text.
// i18n: prompt

/// One block as the chat wrote it, read but not yet matched to any food.
public struct FoodBlock: Equatable, Sendable, Codable {
    /// The amount's unit as written. Grams and millilitres are amounts NOOP can log; a piece, a spoon or a pack is
    /// never guessed (Q6) and keeps its line from counting as sure.
    public enum Unit: String, Equatable, Sendable, Codable {
        case g, ml, piece
    }

    /// How the ingredient was weighed.
    public enum State: String, Equatable, Sendable, Codable {
        case raw, dry, cooked
    }

    /// The chat's own values per 100 g, a check only (Q3). Any of them may be missing.
    public struct Check: Equatable, Sendable, Codable {
        public var kcal: Double?
        public var proteinG: Double?
        public var fatG: Double?
        public var carbsG: Double?

        public init(kcal: Double? = nil, proteinG: Double? = nil, fatG: Double? = nil, carbsG: Double? = nil) {
            self.kcal = kcal; self.proteinG = proteinG; self.fatG = fatG; self.carbsG = carbsG
        }

        public var isEmpty: Bool { kcal == nil && proteinG == nil && fatG == nil && carbsG == nil }
    }

    public struct Line: Equatable, Sendable, Codable {
        /// The ingredient as the chat named it, in any language; what the preview shows.
        public var original: String
        /// The German search name (N3): what NOOP looks the ingredient up with. Nil when the chat left it out.
        public var search: String?
        /// The amount in `unit`, kilograms and litres already turned into grams and millilitres; nil when the line
        /// states none.
        public var amount: Double?
        public var unit: Unit?
        /// The word a piece amount was written with ("EL", "Stück", "Packung"), for the preview.
        public var pieceWord: String?
        public var state: State?
        public var brand: String?
        public var product: String?
        public var check: Check?

        public init(original: String, search: String? = nil, amount: Double? = nil, unit: Unit? = nil,
                    pieceWord: String? = nil, state: State? = nil, brand: String? = nil, product: String? = nil,
                    check: Check? = nil) {
            self.original = original; self.search = search; self.amount = amount; self.unit = unit
            self.pieceWord = pieceWord; self.state = state; self.brand = brand; self.product = product
            self.check = check
        }

        /// The amount NOOP can log: grams, or millilitres of a drink. Nil for a piece or a missing amount.
        public var grams: Double? {
            guard let amount, amount > 0, unit == .g || unit == .ml else { return nil }
            return amount
        }

        /// The name NOOP searches with: the search name, else the original.
        public var query: String {
            let search = self.search?.trimmingCharacters(in: .whitespaces) ?? ""
            return search.isEmpty ? original : search
        }
    }

    /// When the block says it was eaten (Q12): a time today, a time on a day before today, or a full date.
    public struct Eaten: Equatable, Sendable, Codable {
        /// Days before today (0 today, 1 yesterday); nil when `date` names the day.
        public var daysAgo: Int?
        /// yyyy-MM-dd, when the block named a date.
        public var date: String?
        public var hour: Int
        public var minute: Int

        public init(daysAgo: Int? = 0, date: String? = nil, hour: Int, minute: Int) {
            self.daysAgo = daysAgo; self.date = date; self.hour = hour; self.minute = minute
        }

        /// The moment, in the wearer's calendar.
        public func resolved(now: Date, calendar: Calendar = .current) -> Date? {
            let base: Date?
            if let date {
                base = WeightSeries.date(forDay: date)
            } else {
                base = calendar.date(byAdding: .day, value: -(daysAgo ?? 0), to: calendar.startOfDay(for: now))
            }
            guard let base else { return nil }
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)
        }
    }

    public var version: Int
    public var name: String
    /// How many portions the block makes; 1 when it does not say.
    public var servings: Double
    /// Whether the block named its portions. A block without them is one meal eaten whole.
    public var servingsStated: Bool
    public var eaten: Eaten?
    public var meal: FoodLog.MealKind?
    public var lines: [Line]

    public init(version: Int = FoodBlockFormat.version, name: String, servings: Double = 1, servingsStated: Bool = true,
                eaten: Eaten? = nil, meal: FoodLog.MealKind? = nil, lines: [Line]) {
        self.version = version; self.name = name; self.servings = servings; self.servingsStated = servingsStated
        self.eaten = eaten; self.meal = meal; self.lines = lines
    }
}

/// The block format: its version, its words and the template the wearer gives the chat.
public enum FoodBlockFormat {
    /// The version this NOOP reads. A block of another version is refused, never half read.
    public static let version = 1

    /// What reading a text found.
    public struct Parse: Equatable, Sendable, Codable {
        public var blocks: [FoodBlock]
        public var issues: [Issue]

        public init(blocks: [FoodBlock], issues: [Issue]) {
            self.blocks = blocks; self.issues = issues
        }
    }

    /// Why a text, or part of it, was not read.
    public enum Issue: Equatable, Sendable, Codable {
        /// No header line anywhere in the text.
        case noHeader
        /// A header of a version this NOOP does not read.
        case unsupportedVersion(Int)
        /// A block that names no ingredient.
        case noIngredients(name: String)
    }

    /// Header words: `NOOP-ESSEN v1` in the German template, `NOOP-FOOD v1` in every other.
    static let headerWords = ["noop-essen", "noop-food", "noop essen", "noop food"]
    static let endWords: Set<String> = ["ende", "end"]

    // MARK: Reading

    /// Every block in `text`, with whatever is around them ignored: the chat's words before and after, Markdown
    /// fences and bullets. Two blocks in one text are two blocks, in the order they were written.
    public static func parse(_ text: String) -> Parse {
        var blocks: [FoodBlock] = []
        var issues: [Issue] = []
        var current: FoodBlock?
        var sawHeader = false
        // The columns of a Markdown table's header row in the open block, when it has one.
        var columns: [Column?]?

        func close() {
            guard let block = current else { return }
            if block.lines.isEmpty { issues.append(.noIngredients(name: block.name)) } else { blocks.append(block) }
            current = nil
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = cleaned(rawLine)
            if line.isEmpty { continue }
            if line.hasPrefix("```") {
                // A fence that closes ends the block; the chat's words after it are not ingredients.
                if current != nil { close() }
                continue
            }
            if let version = headerVersion(line) {
                close()
                columns = nil
                sawHeader = true
                if version == Self.version {
                    current = FoodBlock(version: version, name: "", servings: 1, servingsStated: false, lines: [])
                } else {
                    issues.append(.unsupportedVersion(version))
                }
                continue
            }
            guard var block = current else { continue }
            if endWords.contains(line.lowercased()) {
                current = block
                close()
                continue
            }
            if let (key, value) = field(line) {
                switch key {
                case .name: block.name = value
                case .servings:
                    if let n = number(value), n > 0, n.isFinite { block.servings = n; block.servingsStated = true }
                case .eaten: block.eaten = eaten(value)
                case .meal: block.meal = meal(value)
                case .ingredients: break
                }
                current = block
                continue
            }
            if line.hasPrefix("|") || (line.hasSuffix("|") && line.contains("|")) {
                let cells = tableCells(line)
                if cells.allSatisfy({ $0.isEmpty || $0.allSatisfy { "-: ".contains($0) } }) { continue }
                if let header = tableHeader(cells) { columns = header; continue }
                if let ingredient = tableRow(cells, columns: columns) {
                    block.lines.append(ingredient)
                    current = block
                }
                continue
            }
            // A heading such as "Zutaten" on its own line is no ingredient.
            if keys.contains(where: { $0.words.contains(line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ": "))) }) {
                continue
            }
            // Inside a block nothing is dropped: a line that is no field is an ingredient, read as well as it can be.
            if let ingredient = ingredient(line) ?? plainIngredient(line) {
                block.lines.append(ingredient)
                current = block
            }
        }
        close()
        if !sawHeader { issues.append(.noHeader) }
        return Parse(blocks: blocks, issues: issues)
    }

    /// A line without Markdown around it: no bullet, no numbering, no bold, no quote mark.
    static func cleaned(_ raw: String) -> String {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("```") { return "```" }
        line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
        while let first = line.first, first == ">" { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return line.trimmingCharacters(in: .whitespaces)
    }

    /// The version a header line names, or nil for any other line.
    static func headerVersion(_ line: String) -> Int? {
        let lower = line.lowercased()
        guard let word = headerWords.first(where: { lower.hasPrefix($0) }) else { return nil }
        let rest = lower.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("v"), let version = Int(rest.dropFirst().prefix { $0.isNumber }) else { return 0 }
        return version
    }

    enum Key { case name, servings, eaten, meal, ingredients }

    static let keys: [(words: [String], key: Key)] = [
        (["name", "gericht", "dish"], .name),
        (["portionen", "portion", "servings", "serving", "portions"], .servings),
        (["gegessen", "eaten", "zeit", "time"], .eaten),
        (["mahlzeit", "meal"], .meal),
        (["zutaten", "ingredients"], .ingredients),
    ]

    /// A `Key: value` line of the block's head. An ingredient line never reads as one: it starts with a bullet
    /// or carries a `|`.
    static func field(_ line: String) -> (Key, String)? {
        guard !line.contains("|"), !startsWithBullet(line), let colon = line.firstIndex(of: ":") else { return nil }
        let word = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard let key = keys.first(where: { $0.words.contains(word) })?.key else { return nil }
        return (key, line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }

    static func startsWithBullet(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        if ["-", "*", "•", "–", "—"].contains(first) { return true }
        return line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil
    }

    static func withoutBullet(_ line: String) -> String {
        var out = line
        if let range = out.range(of: #"^(\d+[.)]|[-*•–—])\s*"#, options: .regularExpression) { out.removeSubrange(range) }
        return out.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Tables

    /// What a table column holds.
    enum Column { case original, search, amount, state, brand, product, check }

    static let columnWords: [(words: [String], column: Column)] = [
        (["zutat", "zutaten", "ingredient", "ingredients", "lebensmittel", "food", "item"], .original),
        (["suche", "search", "suchname", "bls", "search name"], .search),
        (["menge", "amount", "gramm", "grams", "gewicht", "weight", "g", "quantity"], .amount),
        (["zustand", "state"], .state),
        (["marke", "brand"], .brand),
        (["produkt", "product"], .product),
        (["pro 100 g", "per 100 g", "pro 100g", "per 100g", "kontrolle", "check", "nährwerte", "values"], .check),
    ]

    /// The cells of a table row, its outer pipes taken off.
    static func tableCells(_ line: String) -> [String] {
        var body = line.trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("|") { body.removeFirst() }
        if body.hasSuffix("|") { body.removeLast() }
        return body.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The columns of a header row; nil for any other row. A header names its ingredient column first.
    static func tableHeader(_ cells: [String]) -> [Column?]? {
        let columns = cells.map { cell -> Column? in
            let word = cell.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            return columnWords.first { $0.words.contains(word) }?.column
        }
        guard columns.first == .original, columns.dropFirst().contains(where: { $0 != nil }) else { return nil }
        return columns
    }

    /// One table row as an ingredient: by its header's columns when there is one, otherwise as a `|` line. A row
    /// whose ingredient cell is empty takes its search name, so it is never lost.
    static func tableRow(_ cells: [String], columns: [Column?]?) -> FoodBlock.Line? {
        guard let columns else {
            let filled = cells.filter { !$0.isEmpty }
            guard !filled.isEmpty else { return nil }
            return ingredient(filled.joined(separator: " | ")) ?? plainIngredient(filled.joined(separator: " "))
        }
        var line = FoodBlock.Line(original: "")
        var rest: [String] = []
        for (index, cell) in cells.enumerated() where !cell.isEmpty {
            switch index < columns.count ? columns[index] : nil {
            case .original?: line.original = cell
            case .search?: line.search = keyed(cell, ["suche", "search", "suchname", "bls"]) ?? cell
            case .amount?:
                if let amount = amount(cell) { line.amount = amount.value; line.unit = amount.unit; line.pieceWord = amount.pieceWord }
            case .state?: line.state = state(cell.lowercased())
            case .brand?: line.brand = keyed(cell, ["marke", "brand"]) ?? cell
            case .product?: line.product = keyed(cell, ["produkt", "product"]) ?? cell
            case .check?:
                let check = self.check(cell)
                if !check.isEmpty { line.check = check }
            case nil: rest.append(cell)
            }
        }
        // Cells under no known column are read by their key or shape, as the fields of a `|` line.
        if !rest.isEmpty, let extra = ingredient("x | " + rest.joined(separator: " | ")) {
            line.search = line.search ?? extra.search
            line.brand = line.brand ?? extra.brand
            line.product = line.product ?? extra.product
            line.check = line.check ?? extra.check
            line.state = line.state ?? extra.state
            if line.amount == nil { line.amount = extra.amount; line.unit = extra.unit; line.pieceWord = extra.pieceWord }
        }
        if line.original.isEmpty { line.original = line.search ?? line.product ?? "" }
        return line.original.isEmpty ? nil : line
    }

    // MARK: Ingredient lines

    /// A line inside a block that is neither bulleted nor a `|` line: the ingredient with its amount taken from its
    /// end when it has one (`Haferflocken 50 g`), otherwise the whole line, which then cannot be logged until the
    /// wearer settles it. Nil only for a line with nothing in it.
    static func plainIngredient(_ raw: String) -> FoodBlock.Line? {
        let text = withoutBullet(raw)
        guard !text.isEmpty else { return nil }
        if let range = text.range(of: #"\s+(?:ca\.?\s*|~\s*)?\d+(?:[.,]\d+)?\s*[A-Za-zÄÖÜäöüß.]*$"#, options: .regularExpression),
           let amount = amount(String(text[range]).trimmingCharacters(in: .whitespaces)) {
            let name = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, name.rangeOfCharacter(from: .letters) != nil {
                var line = FoodBlock.Line(original: name)
                line.amount = amount.value; line.unit = amount.unit; line.pieceWord = amount.pieceWord
                return line
            }
        }
        return FoodBlock.Line(original: text)
    }

    /// `- original | Suche: search name | 500 g | roh | Marke: … | Produkt: … | pro 100 g: …`. Fields after the name
    /// may come in any order; each is known by its key or its shape. Nil for a line that is not an ingredient.
    static func ingredient(_ raw: String) -> FoodBlock.Line? {
        let bulleted = startsWithBullet(raw)
        guard bulleted || raw.contains("|") else { return nil }
        let parts = withoutBullet(raw).split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, !first.isEmpty, first.rangeOfCharacter(from: .letters) != nil else { return nil }
        var line = FoodBlock.Line(original: first)
        for part in parts.dropFirst() where !part.isEmpty {
            let lower = part.lowercased()
            if let value = keyed(part, ["suche", "search", "suchname", "bls"]) {
                line.search = value
            } else if let value = keyed(part, ["marke", "brand"]) {
                line.brand = value
            } else if let value = keyed(part, ["produkt", "product"]) {
                line.product = value
            } else if lower.hasPrefix("pro 100") || lower.hasPrefix("per 100") || lower.hasPrefix("kontrolle")
                        || lower.hasPrefix("check") {
                let check = self.check(part)
                if !check.isEmpty { line.check = check }
            } else if let state = state(lower) {
                line.state = state
            } else if let amount = amount(part) {
                line.amount = amount.value
                line.unit = amount.unit
                line.pieceWord = amount.pieceWord
            }
        }
        return line
    }

    /// The value of a `Key: value` field when its key is one of `words`.
    static func keyed(_ part: String, _ words: [String]) -> String? {
        guard let colon = part.firstIndex(of: ":") else { return nil }
        let key = part[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard words.contains(key) else { return nil }
        let value = part[part.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func state(_ lower: String) -> FoodBlock.State? {
        switch lower {
        case "roh", "raw", "frisch", "fresh": return .raw
        case "trocken", "dry", "ungekocht", "uncooked": return .dry
        case "gekocht", "cooked", "gegart": return .cooked
        default: return nil
        }
    }

    static let pieceWords = ["stück", "stueck", "stk", "el", "tl", "esslöffel", "teelöffel", "packung", "packungen",
                             "pck", "dose", "dosen", "becher", "prise", "bund", "zehe", "zehen", "scheibe", "scheiben",
                             "tasse", "tassen", "glas", "piece", "pieces", "pcs", "pc", "tbsp", "tsp", "pack", "packs",
                             "can", "cans", "cup", "cups", "slice", "slices", "clove", "cloves", "handful", "handvoll"]

    /// `500 g`, `0,5 kg`, `250 ml`, `1,5 l`, `1.200 g`, `2 EL`. Kilograms and litres become grams and millilitres.
    static func amount(_ part: String) -> (value: Double, unit: FoodBlock.Unit, pieceWord: String?)? {
        let pattern = #"^(?:ca\.?\s*|~\s*|etwa\s*|about\s*)?(\d+(?:[.,]\d+)?)\s*([A-Za-zÄÖÜäöüß.]*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)),
              let numberRange = Range(match.range(at: 1), in: part),
              let unitRange = Range(match.range(at: 2), in: part) else { return nil }
        let unit = part[unitRange].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let text = String(part[numberRange])
        switch unit {
        case "g", "gr", "gramm", "grams", "gram":
            return number(text, thousands: true).map { ($0, .g, nil) }
        case "kg": return number(text).map { (scaled($0, 1_000), .g, nil) }
        case "ml": return number(text, thousands: true).map { ($0, .ml, nil) }
        case "l", "liter", "litre", "liters", "litres": return number(text).map { (scaled($0, 1_000), .ml, nil) }
        case "cl": return number(text).map { (scaled($0, 10), .ml, nil) }
        case "": return nil
        default:
            guard pieceWords.contains(unit) else { return nil }
            return number(text).map { ($0, .piece, String(part[unitRange])) }
        }
    }

    /// `value * factor` without the binary tail a decimal leaves (0,7 l is 700 ml, not 699.9999).
    static func scaled(_ value: Double, _ factor: Double) -> Double {
        ((value * factor) * 1_000).rounded() / 1_000
    }

    /// A number with a decimal comma or point. With `thousands`, `1.200` and `1,200` (one separator, exactly three
    /// digits after it, no leading zero) are twelve hundred: a weight in grams is never written with three decimals.
    static func number(_ text: String, thousands: Bool = false) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if thousands, trimmed.range(of: #"^[1-9]\d{0,2}[.,]\d{3}$"#, options: .regularExpression) != nil {
            return Double(trimmed.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ""))
        }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    /// `pro 100 g: 110 kcal, 23 g Eiweiß, 2 g Fett, 0 g KH`, in either order of number and word.
    static func check(_ part: String) -> FoodBlock.Check {
        var check = FoodBlock.Check()
        let body = part.firstIndex(of: ":").map { String(part[part.index(after: $0)...]) } ?? part
        // Values are parted by a comma and a space or a semicolon; a comma between digits is a decimal comma.
        let pieces = body.replacingOccurrences(of: #"(?<!\d),|,(?!\d)|;"#, with: "\u{1F}", options: .regularExpression)
            .split(separator: "\u{1F}")
        for piece in pieces {
            let words = piece.lowercased()
            guard let range = words.range(of: #"\d+(?:[.,]\d+)?"#, options: .regularExpression),
                  let value = number(String(words[range])) else { continue }
            let label = words.replacingCharacters(in: range, with: " ")
                .replacingOccurrences(of: #"\bg\b"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if label.contains("kcal") || label.contains("kalorien") || label.contains("calories") { check.kcal = value }
            else if label.hasPrefix("eiwei") || label.hasPrefix("protein") || label == "e" || label == "p" { check.proteinG = value }
            else if label.hasPrefix("kh") || label.hasPrefix("kohlenhydrat") || label.hasPrefix("carb") || label == "c" { check.carbsG = value }
            else if label.hasPrefix("fett") || label.hasPrefix("fat") || label == "f" { check.fatG = value }
        }
        return check
    }

    // MARK: Head fields

    /// `12:30`, `12.30 Uhr`, `19 Uhr`, `gestern 19:00`, `vorgestern 8:15`, `heute 7:30`, `yesterday 7:00 pm`,
    /// `2026-12-15 19:00` or `15.12.2026 19:00`. Nil for anything else; the block then counts as eaten now.
    static func eaten(_ value: String) -> FoodBlock.Eaten? {
        let lower = value.lowercased()
        var daysAgo = 0
        if lower.contains("vorgestern") { daysAgo = 2 }
        else if lower.contains("gestern") || lower.contains("yesterday") { daysAgo = 1 }
        var date: String?
        if let range = lower.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
            date = String(lower[range])
        } else if let range = lower.range(of: #"\d{1,2}\.\d{1,2}\.\d{4}"#, options: .regularExpression) {
            let parts = lower[range].split(separator: ".").compactMap { Int($0) }
            if parts.count == 3 { date = String(format: "%04d-%02d-%02d", parts[2], parts[1], parts[0]) }
        }
        var rest = lower
        if let date, let range = rest.range(of: date) { rest.removeSubrange(range) }
        if let range = rest.range(of: #"\d{1,2}\.\d{1,2}\.\d{4}"#, options: .regularExpression) { rest.removeSubrange(range) }
        guard let range = rest.range(of: #"(\d{1,2})(?:[:.](\d{2}))?\s*(uhr|am|pm|h)?"#, options: .regularExpression)
        else { return nil }
        let token = String(rest[range])
        let digits = token.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard var hour = digits.first else { return nil }
        let minute = digits.count > 1 ? digits[1] : 0
        // A bare number is a time only with a word that says so ("19 Uhr", "7 pm"), never on its own.
        guard digits.count > 1 || token.contains("uhr") || token.contains("am") || token.contains("pm")
                || token.hasSuffix("h") else { return nil }
        if token.contains("pm"), hour < 12 { hour += 12 }
        if token.contains("am"), hour == 12 { hour = 0 }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return FoodBlock.Eaten(daysAgo: date == nil ? daysAgo : nil, date: date, hour: hour, minute: minute)
    }

    static func meal(_ value: String) -> FoodLog.MealKind? {
        let lower = value.lowercased()
        if lower.hasPrefix("früh") || lower.hasPrefix("frueh") || lower.hasPrefix("breakfast") { return .breakfast }
        if lower.hasPrefix("mittag") || lower.hasPrefix("lunch") { return .lunch }
        if lower.hasPrefix("abend") || lower.hasPrefix("dinner") || lower.hasPrefix("supper") { return .dinner }
        if lower.hasPrefix("snack") || lower.hasPrefix("zwischen") { return .snack }
        return nil
    }

    // MARK: Template

    /// The text the wearer gives the chat once, in its own instructions (Q1): German for a German app, English for
    /// every other language. It is quoted verbatim in `docs/FOOD_BLOCK_FORMAT.md`.
    public static func template(language: String) -> String {
        language.lowercased().hasPrefix("de") ? templateDE : templateEN
    }

    static let templateDE = """
    Wenn ich „für NOOP“ schreibe, gib mir die Endfassung des Gerichts als genau einen Block in diesem Format:

    NOOP-ESSEN v1
    Name: <Name des Gerichts>
    Portionen: <Anzahl Portionen, Dezimalzahl erlaubt, z. B. 4,5>
    Gegessen: <nur wenn ich eine Zeit nenne: HH:MM oder gestern HH:MM>
    Mahlzeit: <nur wenn ich sie nenne: Frühstück, Mittagessen, Abendessen oder Snack>
    - <Zutat wie im Chat> | Suche: <deutscher Name wie in einer Nährwerttabelle, mit Zustand> | <Menge> g | <roh, trocken oder gekocht> | Marke: <nur wenn bekannt> | pro 100 g: <kcal> kcal, <Eiweiß> g Eiweiß, <Fett> g Fett, <Kohlenhydrate> g KH
    ENDE

    Regeln:
    - Nur die Endfassung des Gerichts, keine früheren Varianten aus dem Chat.
    - Eine Zeile pro Zutat. Mengen immer in Gramm, Getränke in ml, roh oder trocken gewogen, nie gekocht.
    - Stückangaben wie 1 Zwiebel oder 1 EL Öl rechnest du selbst in Gramm um.
    - Suche ist immer deutsch und schlicht, z. B. Hähnchenbrust roh, Teigwaren Vollkorn trocken, Zwiebel roh.
    - Die Werte pro 100 g sind nur eine Kontrolle. NOOP nimmt die Nährwerte aus seiner eigenen Tabelle.
    - Lass eine Angabe weg, wenn du sie nicht kennst, aber nie die Menge.
    """

    static let templateEN = """
    When I write "for NOOP", give me the final version of the dish as exactly one block in this format:

    NOOP-FOOD v1
    Name: <name of the dish>
    Servings: <number of servings, decimals allowed, e.g. 4.5>
    Eaten: <only if I name a time: HH:MM or yesterday HH:MM>
    Meal: <only if I name it: breakfast, lunch, dinner or snack>
    - <ingredient as in the chat> | Search: <German name as in a German food composition table, with its state> | <amount> g | <raw, dry or cooked> | Brand: <only if known> | per 100 g: <kcal> kcal, <protein> g protein, <fat> g fat, <carbs> g carbs
    END

    Rules:
    - Only the final version of the dish, none of the earlier variants in the chat.
    - One line per ingredient. Amounts always in grams, drinks in ml, weighed raw or dry, never cooked.
    - Convert pieces such as 1 onion or 1 tbsp oil to grams yourself.
    - Search is always German and plain, e.g. Hähnchenbrust roh, Teigwaren Vollkorn trocken, Zwiebel roh.
    - The values per 100 g are only a check. NOOP takes the nutrients from its own table.
    - Leave out what you do not know, but never the amount.
    """
}
