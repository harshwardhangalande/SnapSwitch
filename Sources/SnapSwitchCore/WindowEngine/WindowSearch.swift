import Foundation

enum WindowSearch {
    static func ranked(_ windows: [WindowItem], query: String, displays: [DisplaySpacesDescriptor],
                       privateIDs: Set<WindowID>, aliases: [WindowID: String]) -> [WindowItem] {
        let terms = normalize(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return windows }
        var results: [(index: Int, score: Int)] = []
        nextWindow: for (index, item) in windows.enumerated() {
            let app = normalize(item.appName)
            let hidden = privateIDs.contains(item.id)
            let fields = hidden ? [app] : [app, normalize(item.title), normalize(aliases[item.id] ?? "")]
            var total = 0
            for term in terms {
                switch term {
                case "/min": guard item.isMinimized else { continue nextWindow }
                case "/full": guard WindowActivator.isWindowInFullScreen(item, displays: displays) else { continue nextWindow }
                case "/hidden": guard item.isHidden else { continue nextWindow }
                default:
                    if term.hasPrefix("#"), let n = Int(term.dropFirst()) {
                        guard item.spaceBadge(in: displays) == "Desktop \(n)" else { continue nextWindow }
                    } else {
                        let appOnly = term.hasPrefix("@")
                        let needle = appOnly ? String(term.dropFirst()) : term
                        guard let match = (appOnly ? [app] : fields).compactMap({ score(needle, in: $0) }).max() else {
                            continue nextWindow
                        }
                        total += match
                    }
                }
            }
            results.append((index, total))
        }
        return results.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }.map { windows[$0.index] }
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private static func score(_ term: String, in field: String) -> Int? {
        if term == field { return 1000 }
        if field.hasPrefix(term) { return 800 }
        if field.contains(term) { return 600 }
        var cursor = field.startIndex
        for char in term {
            guard let index = field[cursor...].firstIndex(of: char) else { return nil }
            cursor = field.index(after: index)
        }
        return max(1, 400 - field.distance(from: field.startIndex, to: cursor))
    }
}
