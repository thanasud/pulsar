import Foundation
import StrandCore

/// The app's search on Android (`SearchWords`, the matcher and word table the iPhone uses). Kotlin hands over what was
/// typed and the rows it could show, each as its title and search words; the core answers which rows belong in the
/// list. The language is the one the catalogue was loaded for. Needs no store. Analysis migration required: no.
enum CoreSearch {
    static func hits(_ args: [String: Any]) -> String? {
        struct Wire: Encodable { let hits: [Int] }
        let words = SearchWords(args["query"] as? String ?? "", language: CoreLocalization.language ?? "en")
        return CoreRead.json(Wire(hits: words.hits(in: args["rows"] as? [[String]] ?? [])))
    }
}
