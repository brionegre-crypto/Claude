import Foundation

/// The order of a page you can arrange: a list of ids, saved as text. Pure, so it can be tested.
enum Arrange {
    /// Written first on every list you've changed by hand, so an emptied page isn't mistaken for a new one, and so a page
    /// saved before cards could go anywhere can still be told apart.
    static let mark = "v2"

    static func decode(_ raw: String, defaults: [String], known: (String) -> Bool) -> [String] {
        let parts = raw.split(separator: ",").map(String.init)
        var seen = Set<String>()
        // A card from a newer Keel on another device is skipped here, not shown as a blank.
        return (raw.isEmpty ? defaults : parts).filter { $0 != mark && known($0) && seen.insert($0).inserted }
    }
    static func encode(_ list: [String]) -> String { ([mark] + list).joined(separator: ",") }
    static func byHand(_ raw: String) -> Bool { raw == mark || raw.hasPrefix(mark + ",") }

    static func moved(_ list: [String], _ id: String, by step: Int) -> [String] {
        guard let i = list.firstIndex(of: id), list.indices.contains(i + step) else { return list }
        var l = list
        l.swapAt(i, i + step)
        return l
    }
    /// Dropped on another card: takes its place.
    static func dropped(_ list: [String], _ id: String, on other: String) -> [String] {
        guard id != other, let from = list.firstIndex(of: id), let to = list.firstIndex(of: other) else { return list }
        var l = list
        l.remove(at: from)
        l.insert(id, at: to)
        return l
    }
    static func inserted(_ list: [String], _ new: [String], at place: Int?) -> [String] {
        var l = list
        l.insert(contentsOf: new.filter { !list.contains($0) }, at: min(max(0, place ?? l.count), l.count))
        return l
    }
    /// One card swapped for several, in the same place (your Today cards, split up).
    static func split(_ list: [String], _ id: String, into parts: [String]) -> [String] {
        guard let i = list.firstIndex(of: id) else { return list }
        let had = Set(list)
        var l = list
        l.replaceSubrange(i...i, with: parts.filter { !had.contains($0) })
        return l
    }

    struct Row: Identifiable, Equatable {
        var ids: [String]
        var id: String { ids.first ?? "" }
    }
    /// Small tiles next to each other share a row, two at a time.
    static func pairs(_ list: [String], half: (String) -> Bool) -> [Row] {
        var out: [Row] = []
        for i in list {
            if half(i), let last = out.last, last.ids.count == 1, half(last.ids[0]) { out[out.count - 1].ids.append(i) } else { out.append(Row(ids: [i])) }
        }
        return out
    }
    /// Sections next to each other share a grid; full-width cards break it.
    static func grids(_ list: [String], wide: (String) -> Bool) -> [Row] {
        var out: [Row] = []
        for i in list {
            if !wide(i), let last = out.last, !wide(last.ids[0]) { out[out.count - 1].ids.append(i) } else { out.append(Row(ids: [i])) }
        }
        return out
    }
}
