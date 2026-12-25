import Foundation

/// Lists kept in settings (symptoms, blood pressure, routines, budget, most small tools) are combined item by item when
/// two devices changed them, instead of the last device to sync replacing the other's whole list and losing what was
/// added there. Works on the saved bytes, so every list gets it without knowing about it: a list of things with an `id`
/// (or a `day`), or a table keyed by day or id. Anything else returns nil and syncs as one value, as before.
enum SyncMerge {
    private enum Shape: Equatable { case list, savedTable, table }
    private struct Items { var order: [String] = []; var values: [String: NSObject] = [:]; var shape: Shape? }

    private static func read(_ v: Any?) -> Items? {
        guard let v else { return nil }
        if let d = v as? Data {
            guard let c = d.first, c == 0x5B || c == 0x7B, let j = try? JSONSerialization.jsonObject(with: d) else { return nil }
            if let table = j as? [String: Any] { return read(table: table, .savedTable) }
            guard let list = j as? [Any] else { return nil }
            var out = Items()
            for e in list {
                guard let o = e as? [String: Any], let id = (o["id"] as? String) ?? (o["day"] as? String), out.values[id] == nil else { return nil }
                out.order.append(id)
                out.values[id] = NSDictionary(dictionary: o)
            }
            if !list.isEmpty { out.shape = .list }
            return out
        }
        if let table = v as? [String: Any] { return read(table: table, .table) }
        return nil
    }
    /// Only tables keyed by day or id: one with field names is a single thing, and mixing two would make a third.
    private static func read(table: [String: Any], _ shape: Shape) -> Items? {
        var out = Items()
        for k in table.keys.sorted() {
            guard k.utf8.count >= 6, k.contains(where: { $0.isNumber }) else { return nil }
            out.order.append(k)
            out.values[k] = [table[k]!] as NSArray
        }
        if !table.isEmpty { out.shape = shape }
        return out
    }
    private static func write(_ i: Items) -> Any? {
        switch i.shape {
        case .list?:
            return try? JSONSerialization.data(withJSONObject: i.order.compactMap { i.values[$0] }, options: [.sortedKeys])
        case .savedTable?, .table?:
            var t: [String: Any] = [:]
            for k in i.order { if let a = i.values[k] as? NSArray { t[k] = a[0] } }
            return i.shape == .table ? t : try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys])
        case nil:
            return nil
        }
    }

    static func isList(_ v: Any?) -> Bool { read(v)?.shape != nil }

    /// `last`: what this device last sent or received, to tell which side changed an item. `dead`: deleted somewhere.
    /// The same bytes come back when a side already has everything, so two devices never rewrite each other in turns.
    static func merge(mine: Any, theirs: Any, last: Any?, dead: (String) -> Bool) -> Any? {
        guard let m = read(mine), let t = read(theirs) else { return nil }
        guard let shape = t.shape ?? m.shape else { return theirs }              // both empty
        guard m.shape == nil || m.shape == shape else { return nil }
        let l = read(last)
        var out = Items(shape: shape)
        for id in t.order where !dead(id) {
            out.order.append(id)
            // Changed only here: ours. Otherwise the one that arrived.
            if let a = m.values[id], let b = t.values[id], let was = l?.values[id], was.isEqual(b) { out.values[id] = a } else { out.values[id] = t.values[id] }
        }
        // Ours that they don't have, each after the item it follows here (newest-first and newest-last lists both keep their order).
        // First time these two meet: the same starter items made on each device have different ids, so they'd double up.
        let known = last == nil && shape == .list ? Set(t.values.values.map(bare)) : []
        var after = 0
        for id in m.order where !dead(id) {
            if out.values[id] == nil, !known.isEmpty, let v = m.values[id], known.contains(bare(v)) { continue }
            if out.values[id] != nil {
                if let at = out.order.firstIndex(of: id) { after = max(after, at + 1) }
            } else {
                out.values[id] = m.values[id]
                out.order.insert(id, at: after)
                after += 1
            }
        }
        if same(out, t) { return theirs }
        if same(out, m) { return mine }
        if out.order.isEmpty { return shape == .table ? [String: Any]() : Data((shape == .list ? "[]" : "{}").utf8) }
        return write(out)
    }
    /// An item without its ids, to spot the same thing made twice.
    private static func bare(_ v: NSObject) -> NSObject {
        func strip(_ a: Any) -> Any {
            if let d = a as? [String: Any] { return d.filter { $0.key != "id" }.mapValues(strip) }
            if let l = a as? [Any] { return l.map(strip) }
            return a
        }
        guard let d = v as? NSDictionary, let o = d as? [String: Any] else { return v }
        return NSDictionary(dictionary: strip(o) as? [String: Any] ?? o)
    }
    private static func same(_ a: Items, _ b: Items) -> Bool {
        (a.order == b.order || a.shape != .list && Set(a.order) == Set(b.order)) && a.order.allSatisfy { a.values[$0]?.isEqual(b.values[$0]) ?? false }
    }

    /// What was deleted and added here since `last`.
    static func changes(last: Any?, mine: Any) -> (gone: [String], added: [String]) {
        guard let l = read(last), let m = read(mine) else { return ([], []) }
        return (l.order.filter { m.values[$0] == nil }, m.order.filter { l.values[$0] == nil })
    }

    // MARK: What was deleted ("list|item" → when; negative: added back)

    static func mergeMarks(_ a: [String: Double], _ b: [String: Double]) -> [String: Double] {
        var out = a.merging(b) { x, y in abs(x) == abs(y) ? max(x, y) : abs(x) > abs(y) ? x : y }
        if out.count > 500 {                                       // the newest 500 are plenty: older deletions reached everyone
            let old = out.sorted { (abs($0.value), $0.key) > (abs($1.value), $1.key) }.dropFirst(500)
            for (k, _) in old { out[k] = nil }
        }
        return out
    }
}
