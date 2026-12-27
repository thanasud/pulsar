import Foundation

/// The app's pages for Android (`pages.all`): the search's rows and every tab's "All in" list, from the table the iPhone
/// reads (`AppPages`), in the loaded language. Kotlin adds the symbol and opens the page. Needs no store.
/// Analysis migration required: no.
enum CoreAppPages {
    private struct Wire: Encodable {
        struct Page: Encodable { let id, title, place: String; let keywords: [String] }
        struct Row: Encodable { let id, title, subtitle, topic: String; let hue: String? }
        struct Group: Encodable { let title: String?; let rows: [Row] }
        let search: [Page]
        let lists: [String: [Group]]
    }

    static func all(_ args: [String: Any]) -> String? {
        func on(_ key: String, _ fallback: Bool) -> Bool { args[key] as? Bool ?? fallback }
        let switches = AppPages.Switches(cycle: on("cycle", false), ageless: on("ageless", true),
                                         dailyRhythm: on("dailyRhythm", false), beatToBeat: on("beatToBeat", true),
                                         coach: on("coach", true))
        let search = AppPages.searchable(switches).map {
            Wire.Page(id: $0.rawValue, title: AppPages.title($0), place: AppPages.place($0), keywords: AppPages.keywords($0))
        }
        let lists = AppPages.Tab.allCases.map { tab in
            (tab.rawValue, AppPages.list(tab, switches).map { group in
                Wire.Group(title: group.title, rows: group.rows.map {
                    Wire.Row(id: $0.id.rawValue, title: AppPages.title($0.id),
                             subtitle: $0.lab ? String(localized: "From the Lab · \($0.subtitle)") : $0.subtitle,
                             topic: $0.topic.rawValue, hue: $0.hue?.rawValue)
                })
            })
        }
        return CoreRead.json(Wire(search: search, lists: Dictionary(uniqueKeysWithValues: lists)))
    }
}
