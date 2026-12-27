import Foundation
import WhoopStore

// FoodBlockMatch.swift — which food each line of a food block is (plan "Topf aus Zutaten", Q4, Q5, Q6, N3).
//
// A fixed match, without the coach: the wearer's own foods first, then the BLS, then the installed packs, searched
// with the line's German search name. The chat's own choice of food is never trusted; its values per 100 g only
// check NOOP's choice. A line is sure (green) when it hits one of the wearer's own products, or when the chat's values
// agree with the table food chosen. It asks to be checked (yellow) when the chat's values differ clearly, when there
// are none to check a table food against (a name alone, however exact, never makes a table food green), or when the
// amount is a piece. It is unresolved (red) when nothing is found or the amount is missing; a red line is never
// logged.
//
// Analysis migration required: no. Nothing derived is stored.

public enum FoodBlockMatch {
    /// The colour a line shows.
    public enum Status: String, Equatable, Sendable, Codable {
        /// Green: logged without a question.
        case sure
        /// Yellow: a food was found, but the wearer should look at it.
        case check
        /// Red: nothing to log until the wearer resolves it.
        case unresolved
    }

    /// Why a line has its colour, for the preview's one-line explanation.
    public enum Reason: String, Equatable, Sendable, Codable {
        /// One of the wearer's own products.
        case ownProduct
        /// The chat's values agree with the food found.
        case checked
        /// The name matched and the chat stated no values to check: yellow, since only values confirm a table food.
        case nameMatched
        /// The chat's values differ clearly from the food found.
        case checkDiffers
        /// A figure the line names (a fat share, "3,5 %") is not the one of the wearer's own product.
        case figuresDiffer
        /// The name matched only once words were left out, and no values confirm the food.
        case looseName
        /// The amount is a piece, a spoon or a pack, never guessed in grams.
        case pieceAmount
        /// The line states no amount.
        case noAmount
        /// No food was found.
        case notFound
    }

    public struct Result: Equatable, Sendable, Codable {
        public var line: FoodBlock.Line
        public var item: FoodItem?
        /// Other foods the search found, best first, for the preview's quick swap.
        public var alternatives: [FoodItem]
        public var status: Status
        public var reasons: [Reason]

        public init(line: FoodBlock.Line, item: FoodItem?, alternatives: [FoodItem] = [], status: Status,
                    reasons: [Reason]) {
            self.line = line; self.item = item; self.alternatives = alternatives; self.status = status
            self.reasons = reasons
        }

        /// The amount to log: grams (or millilitres), only for a line that names them.
        public var grams: Double? { line.grams }
    }

    // MARK: Tolerance

    /// Energy agrees within 30 % of the larger value or 25 kcal, whichever is wider: lean mince (175 kcal) passes
    /// for the BLS's beef mince (224 kcal), mixed mince (250 kcal) does not, and a vegetable's few kcal never fail
    /// on rounding.
    public static let kcalShare = 0.30, kcalFloor = 25.0
    /// Protein, fat and carbohydrate agree within 40 % of the larger value or 5 g.
    public static let macroShare = 0.40, macroFloorG = 5.0

    /// A difference that changes the line by at most this much energy is not worth a question: 8 g of garlic at
    /// 140 or at 97 kcal per 100 g.
    public static let kcalImmaterial = 15.0

    /// Whether the chat's values per 100 g agree with `food`. A value the chat did not state, or the food does
    /// not carry, is not held against it. With `grams`, an energy difference too small to matter at that amount
    /// passes as well.
    public static func agrees(_ check: FoodBlock.Check, with food: FoodItem, grams: Double? = nil) -> Bool {
        func close(_ a: Double?, _ b: Double?, share: Double, floor: Double) -> Bool {
            guard let a, let b else { return true }
            return abs(a - b) <= max(floor, share * max(a, b))
        }
        let kcalClose = close(check.kcal, food.per100g[.energyKcal], share: kcalShare, floor: kcalFloor)
            || (grams.map { g in
                guard let a = check.kcal, let b = food.per100g[.energyKcal] else { return false }
                return abs(a - b) * g / 100 <= kcalImmaterial
            } ?? false)
        return kcalClose
            && close(check.proteinG, food.per100g[.proteinG], share: macroShare, floor: macroFloorG)
            && close(check.fatG, food.per100g[.fatG], share: macroShare, floor: macroFloorG)
            && close(check.carbsG, food.per100g[.carbsG], share: macroShare, floor: macroFloorG)
    }

    // MARK: Search words

    /// Words that say a food comes from a tin or jar, drained or not.
    static let cannedWords: Set<String> = ["dose", "dosen", "konserve", "abgetropft", "canned", "tinned", "drained"]
    /// Words that say a food was bought frozen.
    static let frozenWords: Set<String> = ["tk", "tiefgekuhlt", "tiefgefroren", "gefroren", "frozen"]
    /// Words that ask for the leaner kind of a food ("Mozzarella light"): the table names it by its fat share.
    static let lightWords: Set<String> = ["light", "leicht", "lite"]
    /// Words that say how a food was weighed, not what it is: left out of the search and used to rank.
    static let stateWords: Set<String> = Set(["roh", "raw", "trocken", "dry", "ungekocht", "uncooked", "gekocht",
                                              "cooked", "frisch", "fresh", "gegart"]).union(cannedWords)
        .union(frozenWords).union(lightWords)

    /// The search words of a line: its search name without state words and without figures ("10 %").
    static func words(_ query: String) -> [String] {
        FoodSearchText.tokens(query).filter { !stateWords.contains($0) && !$0.allSatisfy(\.isNumber) }
    }

    /// The state a line asks for: its state column, else a state word of its names ("Kichererbsen gekocht"), and
    /// whether it names a tin, a frozen food or a light one ("Kidneybohnen Dose abgetropft", "Blattspinat TK").
    struct Wanted: Equatable {
        var state: FoodBlock.State?
        var canned = false
        var frozen = false
        var light = false
        /// Every word of the line's names, state words included.
        var words: Set<String> = []

        init(_ line: FoodBlock.Line) {
            let tokens = FoodSearchText.tokens([line.query, line.original, line.product ?? ""].joined(separator: " "))
            words = Set(tokens)
            state = line.state ?? FoodSearchText.tokens(line.query).lazy.compactMap { FoodBlockFormat.state($0) }.first
            canned = !words.isDisjoint(with: cannedWords)
            frozen = !words.isDisjoint(with: frozenWords)
            light = !words.isDisjoint(with: lightWords)
        }
    }

    /// A chat word as a German food table writes it: the chat says "Vollkornreis", the BLS "Reis unpoliert". `from`
    /// is the whole search name (state words and figures left out, any order), `to` the query that replaces it,
    /// `id` the BLS row it must reach for a line without a state (pinned by a test).
    struct Synonym: Equatable {
        var from: [String]
        var to: [String]
        var id: String
    }

    static let synonyms: [Synonym] = {
        let table: [(from: [String], to: String, id: String)] = [
            (["vollkornreis", "naturreis", "braunreis", "brauner reis", "reis vollkorn", "vollkorn reis"],
             "reis unpoliert", "C351000"),
            (["reis", "basmatireis", "basmati reis", "basmati", "jasminreis", "jasmin reis", "weisser reis",
              "langkornreis"], "reis poliert", "C352000"),
            (["parboiled reis", "parboiledreis", "reis parboiled"], "reis parboiled poliert", "C359000"),
            (["vollkornnudeln", "vollkornspaghetti", "vollkornpasta", "vollkornpenne", "vollkornteigwaren",
              "nudeln vollkorn", "spaghetti vollkorn", "pasta vollkorn", "teigwaren vollkorn"],
             "vollkornteigwaren eifrei", "E510000"),
            (["nudeln", "spaghetti", "penne", "pasta", "fusilli", "makkaroni", "farfalle", "rigatoni", "linguine",
              "hartweizennudeln", "teigwaren"], "teigwaren eifrei", "E401000"),
            (["eiernudeln", "eierteigwaren"], "eierteigwaren", "E432000"),
            (["lachsfilet", "lachs"], "lachs", "T410100"),
            (["butter"], "sussrahmbutter", "Q630000"),
            (["sahne", "schlagsahne"], "schlagsahne", "M173800"),
            (["zucker", "weisser zucker", "haushaltszucker"], "zucker weiss", "S111000"),
            (["ei", "eier", "huhnereier", "huhnerei"], "huhnerei", "E111100"),
            (["griechischer joghurt", "griechische joghurt", "griechisch joghurt", "joghurt griechisch",
              "joghurt griechische art"], "sahnejoghurt", "M141500"),
            (["rote linsen", "rote linse", "linsen rot", "linse rot"], "linse rot", "H730000"),
            (["hahnchenschenkel", "hahnchenkeule", "hahnchen schenkel", "hahnchen keule"], "hahnchen oberschenkel",
             "V4A5100"),
            (["huttenkase", "cottage cheese"], "korniger frischkase", "M711100"),
            (["blattspinat"], "spinat", "G211100"),
        ]
        return table.flatMap { row in
            row.from.map { Synonym(from: words($0), to: words(row.to), id: row.id) }
        }
    }()

    /// The search words as the table writes them, when the whole search name is a synonym (any order); else nil.
    static func synonym(_ words: [String]) -> [String]? {
        let set = Set(words)
        return synonyms.first { Set($0.from) == set && $0.from.count == words.count }?.to
    }

    /// One query to try, and whether a match on it still counts as the name (or only as a loose match).
    struct Variant: Equatable {
        var words: [String]
        var loose: Bool
        /// How many words of the name this query left out.
        var dropped = 0
        /// A German respelling (a plural made singular, a compound split): held to the German name only, since
        /// "beeren" made "beer" is no English word the chat wrote.
        var respelled = false
    }

    /// The queries to try, in order. First the name as written, then the same name spelled the way a table might
    /// (a compound written apart, a plural as singular), and only then shorter queries, which count as loose.
    static func variants(_ words: [String]) -> [Variant] {
        guard !words.isEmpty else { return [] }
        var out: [Variant] = [Variant(words: words, loose: false)]
        func add(_ next: [String], loose: Bool, dropped: Int = 0, respelled: Bool) {
            let clean = next.filter { !$0.isEmpty }
            guard !clean.isEmpty, !out.contains(where: { $0.words == clean }) else { return }
            out.append(Variant(words: clean, loose: loose, dropped: dropped, respelled: respelled))
        }
        // Spellings of the same name.
        for (index, word) in words.enumerated() {
            for singular in singulars(word) {
                var next = words; next[index] = singular; add(next, loose: false, respelled: true)
            }
            for split in compoundSplits(word) {
                var next = words; next.replaceSubrange(index...index, with: split); add(next, loose: false, respelled: true)
            }
        }
        let spelled = out
        // Shorter queries: the head word kept, trailing words left out one at a time, then the head alone.
        for variant in spelled where variant.words.count > 1 {
            for drop in stride(from: variant.words.count - 1, through: 1, by: -1) {
                var next = variant.words; next.remove(at: drop)
                add(next, loose: true, dropped: 1, respelled: variant.respelled)
            }
            add(Array(variant.words.prefix(2)), loose: true, dropped: variant.words.count - 2, respelled: variant.respelled)
            add([variant.words[0]], loose: true, dropped: variant.words.count - 1, respelled: variant.respelled)
        }
        return out
    }

    /// A plural as a table writes the singular: "champignons", "zwiebeln", "tomaten".
    static func singulars(_ word: String) -> [String] {
        guard word.count >= 5 else { return [] }
        var out: [String] = []
        for ending in ["en", "n", "s", "e"] where word.hasSuffix(ending) {
            out.append(String(word.dropLast(ending.count)))
        }
        return out
    }

    /// A compound split where a table writes its parts apart: "rinderhackfleisch" as "rind hackfleisch",
    /// "hahnchenbrust" as "hahnchen brust". Each part at least four letters, joining letters ("er", "s", "n",
    /// "en", "e") taken off the first part as well.
    static func compoundSplits(_ word: String) -> [[String]] {
        let chars = Array(word)
        guard chars.count >= 9 else { return [] }
        var out: [[String]] = []
        for cut in 4...(chars.count - 4) {
            let head = String(chars[..<cut]), tail = String(chars[cut...])
            out.append([head, tail])
            for joint in ["er", "en", "es", "s", "n", "e"] where head.hasSuffix(joint) && head.count - joint.count >= 3 {
                out.append([String(head.dropLast(joint.count)), tail])
            }
        }
        return out
    }

    /// The endings a German plural or an inflected adjective adds to a word.
    static let inflections: Set<String> = ["e", "n", "s", "en", "er", "es", "em", "ern", "nen"]

    /// Whether `a` is `b` with an inflection ending: "zwiebeln" of "zwiebel", "eier" of "ei". Not "mandelol" of
    /// "mandel": the oil is another food.
    static func inflected(_ a: String, of b: String) -> Bool {
        a.count > b.count && a.hasPrefix(b) && inflections.contains(String(a.dropFirst(b.count)))
    }

    /// Two spellings of one word, as "brokkoli" and "broccoli": the same first and last two letters, at least six
    /// letters, at most two edits apart. The ending holds the head of a German compound, so "vollkornreis" is never a
    /// spelling of "vollkornkeks".
    static func sameWord(_ a: String, _ b: String) -> Bool {
        guard a.count >= 6, b.count >= 6, a.prefix(2) == b.prefix(2), a.suffix(2) == b.suffix(2) else { return false }
        return editDistance(a, b) <= 2
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty else { return y.count }
        guard !y.isEmpty else { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[y.count]
    }

    // MARK: Ranking a table's foods

    static let cookedWords = ["gekocht", "gebraten", "geschmort", "gedunstet", "gebacken", "gegrillt", "frittiert",
                              "zubereitet", "boiled", "fried", "baked", "grilled", "stewed", "braised"]

    /// The nouns of a dish or a baked or sweet product: a table name that carries one ("Rote-Linsensuppe",
    /// "Vollkorn-Marmorkuchen", "Milchschokoladen-Riegel") is not the ingredient, unless the line names it too.
    static let dishNouns = ["suppe", "eintopf", "riegel", "kuchen", "torte", "salat", "auflauf", "aglio", "bratling",
                            "pfanne", "gratin", "lasagne", "pizza", "burger", "frikadelle", "keks", "platzchen", "geback",
                            "zwieback", "brei", "sauce", "sosse", "aufstrich"]

    /// How badly a table food fits the line beyond its name: a state other than the one asked for, a cooked dish
    /// for a raw ingredient, a frozen or tinned food nobody asked for or a fresh one where a tin was, a dish, and a
    /// sweet or baked good the line only names a part of. Lower is better.
    static func penalty(_ food: FoodItem, wanted: Wanted, words: [String]) -> Double {
        let tokens = FoodSearchText.normalised(food.name).split(separator: " ").map(String.init)
        let cooked = tokens.contains { token in cookedWords.contains { token.hasPrefix($0) } }
        var out = 0.0
        switch wanted.state {
        case .cooked?:
            if !cooked { out += 10 }
            // "Gekocht" is boiled: a braised, fried or baked row, or boiled and then fried, is another dish.
            let methods = tokens.filter { token in cookedWords.contains { token.hasPrefix($0) } }
            out += Double(methods.filter { !["gekocht", "boiled"].contains($0) }.count)
        case .raw?, .dry?, nil: if cooked { out += 10 }
        }
        let tinned = tokens.contains { $0.hasPrefix("konserve") || $0 == "canned" }
        let frozen = tokens.contains { $0.hasPrefix("tiefgefroren") || $0 == "frozen" }
        if wanted.canned != tinned { out += wanted.canned ? 3 : 4 }
        if wanted.frozen != frozen { out += wanted.frozen ? 3 : 4 }
        if tokens.contains(where: { token in
            ["getrocknet", "eingelegt", "dried"].contains { token.hasPrefix($0) } && !wanted.words.contains(token)
        }) { out += 4 }
        let named = dishNouns.filter { noun in words.contains { $0.contains(noun) } }
        if tokens.contains(where: { token in dishNouns.contains { token.hasSuffix($0) && !named.contains($0) } }) {
            out += 4
        }
        if food.id.hasPrefix("bls:"), let letter = food.id.dropFirst(4).first {
            // A BLS dish (X, Y) is a ready meal, never an ingredient the chat weighed, unless the line names a dish.
            if "XYxy".contains(letter), named.isEmpty { out += 6 }
            // A cake, a biscuit or a sweet (D, S) only when the line names the sweet itself, not a part of it.
            if "DSds".contains(letter), !namesHead(words, of: tokens) { out += 3 }
        }
        // The leaner of two foods named alike, one point per 25 g of fat per 100 g.
        if wanted.light { out += (food.per100g[.fatG] ?? 0) / 25 }
        if food.id.hasPrefix("off:") { out += 1 }
        return out
    }

    /// Whether a search word is a whole word of the name or ends one of its compounds (its head): "Honig" names
    /// "Honig", "Butter" does not name "Butterzwieback", "Vollkorn" does not name "Vollkornkeks".
    static func namesHead(_ words: [String], of tokens: [String]) -> Bool {
        words.contains { word in
            tokens.contains { token in
                token == word || token.hasSuffix(word) || inflected(token, of: word)
                    || (token.count >= 4 && inflected(word, of: token))
            }
        }
    }

    /// What the BLS writes before the plain kind of a food (`nameCost`).
    static let plainModifiers: Set<String> = ["speise", "gemuse", "haushalts"]

    /// Words of a table name that describe rather than name the food: they cost nothing when left over.
    static let neutralWords: Set<String> = stateWords.union(["mit", "ohne", "und", "fett", "tr", "mind", "i", "with",
                                                             "without", "and", "fat"])

    /// How well the search words name a table food, 0 for the very words; nil when one of them is not in its name.
    ///
    /// German puts the head of a compound last: "Speisezwiebel" is an onion, "Zwiebelwurst" a sausage. So a word
    /// that ends a compound costs a little for the letters before it, a word that only starts one costs a lot,
    /// and two words that make a compound together ("Vollkorn" and "Teigwaren" in "Vollkornteigwaren") cost
    /// nothing; letters wedged between them ("Vollkorneierteigwaren") cost. Words of the name the search did not
    /// ask for cost a little, so the plainest row wins.
    ///
    /// The German name decides; the English one only when the German does not hold every word (a line the chat wrote
    /// in English). English writes a compound apart, so its first word is a modifier: "Butter rusk" is a rusk.
    static func nameCost(_ words: [String], _ food: FoodItem, english: Bool = true) -> Double? {
        if let german = nameCost(words, name: food.name) { return german }
        return english ? food.nameEn.flatMap { nameCost(words, name: $0) } : nil
    }

    static func nameCost(_ words: [String], name: String) -> Double? {
        let tokens = FoodSearchText.normalised(name).split(separator: " ").map(String.init)
            .filter { $0.count >= FoodSearchText.minTokenLength }
        guard !words.isEmpty, !tokens.isEmpty else { return nil }
        var touched = Set<Int>()
        var done = Set<String>()
        var cost = 0.0
        // Two words that make one compound together, with or without letters between them.
        for (i, token) in tokens.enumerated() {
            for a in words where !done.contains(a) {
                for b in words where b != a && !done.contains(b) {
                    guard token.hasPrefix(a), token.hasSuffix(b), token.count >= a.count + b.count else { continue }
                    cost += 0.3 * Double(token.count - a.count - b.count)
                    done.formUnion([a, b]); touched.insert(i)
                }
            }
        }
        let joined = FoodSearchText.joinedPairs(name)
        for word in words where !done.contains(word) {
            var best: (Double, Int?)?
            for (i, token) in tokens.enumerated() {
                let c: Double?
                if token == word { c = 0 }
                else if inflected(token, of: word) { c = 0.1 }
                else if token.count >= 4, inflected(word, of: token) { c = 0.1 }
                else if sameWord(token, word) { c = 0.2 }
                else if token.hasSuffix(word) {
                    // The BLS's plain kind of a vegetable carries "Speise-" or "Gemüse-" before its name
                    // ("Speisezwiebel", "Gemüsepaprika"): that is the onion itself, not a kind of it.
                    let modifier = String(token.dropLast(word.count))
                    c = plainModifiers.contains(modifier) ? 0 : 0.15 * Double(modifier.count)
                }
                else if token.hasPrefix(word) { c = 3 + 0.3 * Double(token.count - word.count) }
                else if token.contains(word) { c = 3 + 0.3 * Double(token.count - word.count) }
                else { c = nil }
                if let c, c < (best?.0 ?? .infinity) { best = (c, i) }
            }
            if best == nil, joined.contains(where: { $0.hasPrefix(word) }) { best = (0.5, nil) }
            guard let found = best else { return nil }
            cost += found.0
            if let i = found.1 {
                touched.insert(i)
                // "Weizenbrötchen mit Zwiebeln" is a roll: what follows "mit" is added to the food, not the food.
                if tokens[..<i].contains(where: { ["mit", "with", "in", "auf", "on"].contains($0) }) { cost += 3 }
            }
        }
        for (i, token) in tokens.enumerated() where !touched.contains(i) && !neutralWords.contains(token)
            && !cookedWords.contains(where: { token.hasPrefix($0) }) && !token.allSatisfy(\.isNumber) {
            cost += 0.1 * Double(token.count)
        }
        return cost
    }

    /// Whether every search word names a word of the food.
    static func nameMatches(_ words: [String], _ food: FoodItem) -> Bool { nameCost(words, food) != nil }

    // MARK: Choosing

    /// A table food found for a line, with what its name costs (`nameCost`).
    struct Candidate: Equatable {
        var item: FoodItem
        var nameCost: Double
    }

    /// The pure choice for one line, given the wearer's own products that match it and the table's foods with
    /// their name costs. `loose` says the name matched only once words were left out.
    static func choose(_ line: FoodBlock.Line, ownHits: [FoodItem], candidates: [Candidate], loose: Bool,
                       words: [String]) -> Result {
        let wanted = Wanted(line)
        var reasons: [Reason] = []
        if !ownHits.isEmpty {
            // The first own product nothing in the line contradicts is sure; otherwise the first one, to check.
            let judged = ownHits.map { ($0, ownDisagreement(line, $0)) }
            let (own, differs) = judged.first(where: { $0.1 == nil }) ?? judged[0]
            let alternatives = ownHits.filter { $0.id != own.id }
            return finish(line, item: own, alternatives: alternatives, base: [.ownProduct] + (differs.map { [$0] } ?? []),
                          sure: differs == nil)
        }
        guard !candidates.isEmpty else {
            return Result(line: line, item: nil, status: .unresolved,
                          reasons: line.grams == nil && line.unit != .piece ? [.notFound, .noAmount] : [.notFound])
        }
        let ranked = candidates.enumerated().map { index, candidate in
            (candidate.item, candidate.nameCost + penalty(candidate.item, wanted: wanted, words: words) + Double(index) * 0.001)
        }.sorted { $0.1 < $1.1 }
        var chosen = ranked[0].0
        // A table food is green only when the chat's values confirm it (spec, Matching): a name alone never is.
        var sure = false
        if let check = line.check, !check.isEmpty {
            // Among foods that fit about as well as the best one, the best named one the chat's values agree with:
            // beef mince over a mince of pork and beef. The values only pick between names; they never let a worse
            // name win over a better one that agrees too (egg pasta over egg-free pasta for 3 kcal). Then the check
            // decides the colour.
            let best = ranked[0].1
            let near = ranked.filter { $0.1 <= best + 1 }.map(\.0)
            if let agreeing = near.first(where: { agrees(check, with: $0, grams: line.grams) }) {
                chosen = agreeing
                reasons.append(.checked)
                sure = true
            } else {
                reasons.append(.checkDiffers)
                sure = false
            }
        } else {
            reasons.append(loose ? .looseName : .nameMatched)
        }
        let alternatives = ranked.map(\.0).filter { $0.id != chosen.id }.prefix(6)
        return finish(line, item: chosen, alternatives: Array(alternatives), base: reasons, sure: sure)
    }

    /// Why an own product found by its name is not the food the line means, or nil when nothing contradicts it. Its
    /// name search leaves figures out, so they are compared here: a share the line names ("3,5 % Fett", "10 %") must
    /// be one of the product's own name, and a fat share must match its fat value when its name carries no figure.
    /// The chat's values per 100 g are held against it as against a table food.
    static func ownDisagreement(_ line: FoodBlock.Line, _ own: FoodItem) -> Reason? {
        if let check = line.check, !check.isEmpty, !agrees(check, with: own, grams: line.grams) { return .checkDiffers }
        let text = [line.original, line.product, line.search].compactMap { $0 }.joined(separator: " ")
        let wanted = percentFigures(text)
        guard !wanted.isEmpty else { return nil }
        let have = percentFigures(own.name + " " + (own.brand ?? ""))
        if !have.isEmpty { return wanted.isDisjoint(with: have) ? .figuresDiffer : nil }
        let lower = text.lowercased()
        if lower.contains("fett") || lower.contains("fat"), let fat = own.per100g[.fatG] {
            return wanted.contains(where: { abs($0 - fat) <= 0.5 }) ? nil : .figuresDiffer
        }
        return nil
    }

    /// The shares a text names, "3,5 %" and "10%" as 3.5 and 10.
    static func percentFigures(_ text: String) -> Set<Double> {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s*%"#) else { return [] }
        var out = Set<Double>()
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let range = Range(match.range(at: 1), in: text),
               let value = Double(text[range].replacingOccurrences(of: ",", with: ".")) { out.insert(value) }
        }
        return out
    }

    /// The colour once a food is chosen: the amount can still make a sure line one to check or to resolve.
    static func finish(_ line: FoodBlock.Line, item: FoodItem, alternatives: [FoodItem], base: [Reason], sure: Bool) -> Result {
        var reasons = base
        if line.unit == .piece {
            reasons.append(.pieceAmount)
            return Result(line: line, item: item, alternatives: alternatives, status: .check, reasons: reasons)
        }
        guard line.grams != nil else {
            reasons.append(.noAmount)
            return Result(line: line, item: item, alternatives: alternatives, status: .unresolved, reasons: reasons)
        }
        return Result(line: line, item: item, alternatives: alternatives, status: sure ? .sure : .check, reasons: reasons)
    }

    // MARK: Store and catalogue

    /// The wearer's own products a line names: by its name and brand as the chat wrote them, by its product, or
    /// by its search name. Every word must be a whole word of the product (or that word with a plural ending), so
    /// "Zwiebel" does not find an own "Zwiebelbaguette".
    static func ownHits(_ line: FoodBlock.Line, own: [FoodItem]) -> [FoodItem] {
        let queries = [line.original + " " + (line.brand ?? ""), line.product.map { $0 + " " + (line.brand ?? "") },
                       line.search].compactMap { $0 }
        var out: [FoodItem] = []
        for query in queries {
            let words = Self.words(query)
            guard !words.isEmpty else { continue }
            for food in own where !out.contains(where: { $0.id == food.id }) {
                let tokens = FoodSearchText.tokens(food.name + " " + (food.brand ?? ""))
                let all = words.allSatisfy { word in
                    tokens.contains { $0 == word || ($0.hasPrefix(word) && $0.count - word.count <= 2)
                        || (word.hasPrefix($0) && word.count - $0.count <= 2 && $0.count >= 4) }
                }
                if all { out.append(food) }
            }
        }
        return out
    }

    /// Matches one line against the wearer's own foods and the catalogue.
    public static func match(_ line: FoodBlock.Line, store: WhoopStore, catalog: FoodCatalog = .shared) async -> Result {
        let customs = (try? await store.customFoods()) ?? []
        return await match(line, own: customs.map(FoodLibrary.item(for:)), catalog: catalog)
    }

    /// Matches every line of a block, reading the wearer's foods once.
    public static func match(_ block: FoodBlock, store: WhoopStore, catalog: FoodCatalog = .shared) async -> [Result] {
        let own = ((try? await store.customFoods()) ?? []).map(FoodLibrary.item(for:))
        var out: [Result] = []
        for line in block.lines { out.append(await match(line, own: own, catalog: catalog)) }
        return out
    }

    static func match(_ line: FoodBlock.Line, own: [FoodItem], catalog: FoodCatalog) async -> Result {
        let hits = ownHits(line, own: own)
        if !hits.isEmpty {
            let mine = choose(line, ownHits: hits, candidates: [], loose: false, words: [])
            guard mine.status != .sure else { return mine }
            // An own product the line contradicts stays chosen, to check, with the table's foods offered beside it.
            let table = await tableMatch(line, catalog: catalog)
            var result = mine
            var seen = Set(mine.alternatives.map(\.id) + [mine.item?.id].compactMap { $0 })
            for food in [table.item].compactMap({ $0 }) + table.alternatives where seen.insert(food.id).inserted {
                result.alternatives.append(food)
            }
            result.alternatives = Array(result.alternatives.prefix(7))
            return result
        }
        return await tableMatch(line, catalog: catalog)
    }

    /// The table's choice for a line, the wearer's own products left aside.
    static func tableMatch(_ line: FoodBlock.Line, catalog: FoodCatalog) async -> Result {
        // The search name first; the original name only when the search name finds nothing (a chat that left it
        // out, or a word the table spells in English). Each first as the table writes it (`synonyms`), then as the
        // chat wrote it.
        let queries = [line.query, line.original].flatMap { query -> [[String]] in
            let words = Self.words(query)
            return [synonym(words), words].compactMap { $0 }
        }.reduce(into: [[String]]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
        for loose in [false, true] {
            for words in queries {
                var pool: [String: Candidate] = [:]
                for variant in variants(words) where variant.loose == loose {
                    // A shorter query costs for every word it left out, so the fullest name that finds a food wins.
                    let dropped = Double(variant.dropped)
                    for item in await catalog.search(variant.words.joined(separator: " "), limit: 120)
                        where item.source == .bls || item.source == .off {
                        guard let cost = nameCost(variant.words, item, english: !variant.respelled) else { continue }
                        let total = cost + dropped
                        if total < pool[item.id]?.nameCost ?? .infinity { pool[item.id] = Candidate(item: item, nameCost: total) }
                    }
                }
                if !loose, pool.isEmpty, let fuzzy = await spellingVariant(words, catalog: catalog) {
                    for candidate in fuzzy { pool[candidate.item.id] = candidate }
                }
                if !pool.isEmpty {
                    let candidates = pool.values.sorted { $0.nameCost != $1.nameCost ? $0.nameCost < $1.nameCost : $0.item.id < $1.item.id }
                    return choose(line, ownHits: [], candidates: candidates, loose: loose, words: words)
                }
            }
        }
        return choose(line, ownHits: [], candidates: [], loose: false, words: [])
    }

    /// The same name spelled otherwise ("Brokkoli" for the BLS's "Broccoli"): foods starting with the head word's
    /// first three letters whose word is at most two edits away. Counts as the name.
    static func spellingVariant(_ words: [String], catalog: FoodCatalog) async -> [Candidate]? {
        guard let head = words.first, head.count >= 6 else { return nil }
        let items = await catalog.search(String(head.prefix(3)), limit: 600)
            .filter { $0.source == .bls || $0.source == .off }
        var out: [Candidate] = []
        for item in items {
            let names = [item.name, item.nameEn].compactMap { $0 }
            let respelled = names.compactMap { name -> String? in
                FoodSearchText.tokens(name).first { sameWord($0, head) }
            }.first
            guard let respelled, let cost = nameCost([respelled] + words.dropFirst(), item, english: false) else { continue }
            out.append(Candidate(item: item, nameCost: cost + 0.2))
        }
        return out.isEmpty ? nil : out
    }

    // MARK: The chat's values

    /// The last way out of a red or yellow line (Q5): the chat's own values kept as one of the wearer's foods,
    /// marked as estimated by the chat (`FoodEstimate.aiPrefix`), so the entry says where its numbers came from.
    /// Nil when the chat stated no energy.
    public static func chatValuesFood(_ line: FoodBlock.Line) -> FoodItem? {
        guard let check = line.check, let kcal = check.kcal, kcal >= 0, kcal.isFinite else { return nil }
        var values: [FoodNutrient: Double] = [.energyKcal: kcal]
        values[.proteinG] = check.proteinG
        values[.fatG] = check.fatG
        values[.carbsG] = check.carbsG
        let keys = values.keys.map { FoodEstimate.aiPrefix + $0.rawValue }.sorted()
        return FoodItem(id: "own:new", source: .own, name: line.product ?? line.original, brand: line.brand, per100g: NutrientAmounts(values),
                        estimatedFrom: FoodEstimate.aiSource, estimatedKeys: keys,
                        liquid: line.unit == .ml ? true : nil)
    }
}
