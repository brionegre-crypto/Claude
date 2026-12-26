import Foundation

// The Mac Home board's layout: where each block goes, how blocks fill the window, and how a day is drawn to scale.
// Plain Foundation, so it's tested on its own.

/// One block and the size you gave it, in columns and rows.
struct BoardBlock: Codable, Equatable, Identifiable {
    var id: String
    var w: Int
    var h: Int
    var color: String?          // a DesignColor, "plain" for none, nil for the block's own
}

/// Where a block ended up.
struct BoardSpot: Equatable, Identifiable {
    let id: String
    var x: Int
    var y: Int
    var w: Int
    var h: Int
}

enum BoardMath {
    static let maxW = 4, maxH = 10

    /// The board you start with.
    static let start: [BoardBlock] = [
        BoardBlock(id: "now", w: 2, h: 2), BoardBlock(id: "replies", w: 1, h: 5), BoardBlock(id: "day", w: 1, h: 7),
        BoardBlock(id: "tasks", w: 1, h: 5), BoardBlock(id: "body", w: 1, h: 3), BoardBlock(id: "water", w: 1, h: 2), BoardBlock(id: "jot", w: 1, h: 2),
    ]

    static func columns(width: Double) -> Int { width >= 1_060 ? 4 : width >= 780 ? 3 : width >= 520 ? 2 : 1 }

    /// Puts blocks in order into the first space each one fits. `fill` then grows them into any space left beside or
    /// under them, so the board has no holes.
    static func pack(_ blocks: [BoardBlock], columns: Int, fill: Bool = true) -> [BoardSpot] {
        let cols = max(1, columns)
        var taken: [[Bool]] = []
        func free(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Bool {
            for r in y..<(y + h) where r < taken.count {
                for c in x..<(x + w) where taken[r][c] { return false }
            }
            return true
        }
        func take(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
            while taken.count < y + h { taken.append(Array(repeating: false, count: cols)) }
            for r in y..<(y + h) { for c in x..<(x + w) { taken[r][c] = true } }
        }
        var out: [BoardSpot] = []
        for b in blocks {
            let w = min(max(1, b.w), cols), h = min(max(1, b.h), maxH)
            var y = 0
            var placed = false
            while !placed {
                for x in 0...(cols - w) where free(x, y, w, h) {
                    take(x, y, w, h)
                    out.append(BoardSpot(id: b.id, x: x, y: y, w: w, h: h))
                    placed = true
                    break
                }
                y += 1
            }
        }
        guard fill else { return out }
        let rows = taken.count
        for i in out.indices {
            while out[i].y + out[i].h < rows, free(out[i].x, out[i].y + out[i].h, out[i].w, 1) {
                take(out[i].x, out[i].y + out[i].h, out[i].w, 1)
                out[i].h += 1
            }
        }
        for i in out.indices {
            while out[i].x + out[i].w < cols, free(out[i].x + out[i].w, out[i].y, 1, out[i].h) {
                take(out[i].x + out[i].w, out[i].y, 1, out[i].h)
                out[i].w += 1
            }
            while out[i].x > 0, free(out[i].x - 1, out[i].y, 1, out[i].h) {
                take(out[i].x - 1, out[i].y, 1, out[i].h)
                out[i].x -= 1
                out[i].w += 1
            }
        }
        return out
    }

    static func rows(_ spots: [BoardSpot]) -> Int { spots.map { $0.y + $0.h }.max() ?? 0 }

    /// One row's height: the board fills the window when it can, and scrolls when it can't.
    static func unit(height: Double, rows: Int, gap: Double) -> Double {
        guard rows > 0 else { return 96 }
        return min(190, max(84, (height - gap * Double(rows - 1)) / Double(rows)))
    }

    static func resized(_ b: BoardBlock, w: Int, h: Int) -> BoardBlock {
        var n = b
        n.w = min(maxW, max(1, w))
        n.h = min(maxH, max(1, h))
        return n
    }

    // MARK: Saving

    static func decode(_ raw: String, known: (String) -> Bool) -> [BoardBlock] {
        guard let d = raw.data(using: .utf8), let list = try? JSONDecoder().decode([BoardBlock].self, from: d) else { return start }
        var seen = Set<String>()
        return list.filter { known($0.id) && seen.insert($0.id).inserted }.map { resized($0, w: $0.w, h: $0.h) }
    }
    static func encode(_ list: [BoardBlock]) -> String {
        (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    /// Dropped on another block: takes its place.
    static func dropped(_ list: [BoardBlock], _ id: String, on other: String) -> [BoardBlock] {
        guard id != other, let from = list.firstIndex(where: { $0.id == id }), let to = list.firstIndex(where: { $0.id == other }) else { return list }
        var l = list
        let b = l.remove(at: from)
        l.insert(b, at: to)
        return l
    }

    // MARK: The day, drawn to scale

    struct Lane: Equatable { let lane: Int; let of: Int }
    /// Things at the same time sit side by side.
    static func lanes(_ spans: [DaySpan]) -> [String: Lane] {
        var out: [String: Lane] = [:]
        var group: [(id: String, lane: Int)] = []
        var ends: [Int] = []
        func close() {
            for g in group { out[g.id] = Lane(lane: g.lane, of: ends.count) }
            group = []
            ends = []
        }
        for s in spans.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if let last = ends.max(), s.start >= last { close() }
            if let i = ends.firstIndex(where: { $0 <= s.start }) {
                ends[i] = s.end
                group.append((s.id, i))
            } else {
                ends.append(s.end)
                group.append((s.id, ends.count - 1))
            }
        }
        close()
        return out
    }

    /// The hours to draw: from the first thing (or an hour ago) to the last thing or bedtime, never less than six.
    static func hours(_ spans: [DaySpan], now: Int, bed: Int) -> ClosedRange<Int> {
        let first = min(spans.map(\.start).min() ?? now, max(0, now - 60))
        let last = max(spans.map(\.end).max() ?? bed, bed)
        let from = min(18, max(0, first / 60))
        return from...min(24, max(from + 6, (last + 59) / 60))
    }

    /// Where a drop lands, to the nearest quarter of an hour.
    static func minute(at y: Double, top: Double, perHour: Double, from hour: Int) -> Int {
        let m = Double(hour * 60) + (y - top) / max(1, perHour) * 60
        return min(23 * 60 + 45, max(0, Int((m / 15).rounded(.down)) * 15))
    }
}
