import Foundation

/// Reads a pasted list of tasks to delete and finds them among your open tasks. Whole titles only, never a near match.
///
///   Mop hard floors                     that task, in any list
///   Tidy up [Household]                 that task in that list
///   Household:                          the lines under it are in that list (a blank line ends it)
///   Everything in Household             every open task in that list
enum CleanupText {
    struct Open: Equatable { let title: String; let list: String }
    /// `sure`: indexes that are ticked for you. `check`: the same title is in more than one list, so you choose.
    struct Found: Equatable { var sure: [Int] = []; var check: [Int] = []; var missing: [String] = [] }

    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }

    /// Bullets, numbers and checkboxes off the front.
    static func bare(_ s: String) -> String {
        s.replacingOccurrences(of: #"^\s*(?:(?:[-*•·▪◦☐☑✓✔]|\[[ xX]?\]|\d{1,3}[.)])\s+)+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func find(_ text: String, in open: [Open]) -> Found {
        var found = Found()
        var picked = Set<Int>()
        let titles = open.map { fold($0.title) }
        let lists = open.map { fold($0.list) }
        let known = Set(lists)
        var heading: String? = nil

        for raw in text.components(separatedBy: .newlines) {
            let whole = raw.trimmingCharacters(in: .whitespaces)
            if whole.isEmpty { heading = nil; continue }
            // As written first: a title may itself start with a number or a dash.
            let line = titles.contains(fold(whole)) ? whole : bare(whole)
            let f = fold(line)
            if f.isEmpty { continue }

            if f.hasPrefix("everything in ") {
                var name = String(f.dropFirst("everything in ".count))
                while let last = name.last, last == "." || last == ":" { name.removeLast() }
                let hits = lists.indices.filter { lists[$0] == name }
                if hits.isEmpty { found.missing.append(line) }
                for i in hits {
                    picked.insert(i)
                    found.check.removeAll { $0 == i }
                    if !found.sure.contains(i) { found.sure.append(i) }
                }
                heading = nil
                continue
            }
            if f.hasSuffix(":"), known.contains(String(f.dropLast()).trimmingCharacters(in: .whitespaces)), !titles.contains(f) {
                heading = String(f.dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }

            var title = f
            var list = heading
            var hits = titles.indices.filter { titles[$0] == title && (list == nil || lists[$0] == list) }
            if hits.isEmpty, f.hasSuffix("]"), let at = f.lastIndex(of: "[") {
                title = String(f[..<at]).trimmingCharacters(in: .whitespaces)
                let named = String(f[f.index(after: at)...].dropLast()).trimmingCharacters(in: .whitespaces)
                list = named
                hits = titles.indices.filter { titles[$0] == title && lists[$0] == named }
            }
            if hits.isEmpty { found.missing.append(line); continue }
            let unclear = Set(hits.map { lists[$0] }).count > 1
            for i in hits {
                if picked.insert(i).inserted {
                    if unclear { found.check.append(i) } else { found.sure.append(i) }
                } else if !unclear, let at = found.check.firstIndex(of: i) {
                    found.check.remove(at: at)                   // named clearly on a later line
                    found.sure.append(i)
                }
            }
        }
        return found
    }
}
