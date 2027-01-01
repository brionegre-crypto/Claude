import Foundation

// The sums behind the calendar's designs: how full a day is, which things overlap, where a drop lands, what goes in
// which gap, and the sentences Plain words writes. Plain Foundation, so it's tested on its own.

enum ChartMath {
    /// What the label between the arrows says: Today, Tomorrow, Next week, In 3 months. `unit` is .day, .weekOfYear or .month.
    static func away(_ date: Date, unit: Calendar.Component, now: Date, cal: Calendar = .current) -> String {
        let name = unit == .day ? "day" : unit == .month ? "month" : "week"
        guard let a = cal.dateInterval(of: unit, for: now)?.start, let b = cal.dateInterval(of: unit, for: date)?.start else { return "Today" }
        // Counted in whole days, so a clock change can't make a week one short.
        let n = unit == .month ? cal.dateComponents([.month], from: a, to: b).month ?? 0
            : (cal.dateComponents([.day], from: a, to: b).day ?? 0) / (unit == .day ? 1 : 7)
        switch n {
        case 0: return unit == .day ? "Today" : "This \(name)"
        case 1: return unit == .day ? "Tomorrow" : "Next \(name)"
        case -1: return unit == .day ? "Yesterday" : "Last \(name)"
        default: return n > 0 ? "In \(n) \(name)s" : "\(-n) \(name)s ago"
        }
    }

    /// One day, week or month on. A month opens on its first day, or on today when it's this month.
    static func step(_ date: Date, by dir: Int, unit: Calendar.Component, now: Date, cal: Calendar = .current) -> Date {
        guard unit == .month else { return cal.date(byAdding: unit, value: dir, to: date) ?? date }
        guard let first = cal.dateInterval(of: .month, for: date)?.start, let to = cal.date(byAdding: .month, value: dir, to: first) else { return date }
        return cal.isDate(to, equalTo: now, toGranularity: .month) ? cal.startOfDay(for: now) : to
    }

    static func start(of unit: Calendar.Component, at date: Date, cal: Calendar = .current) -> Date { cal.dateInterval(of: unit, for: date)?.start ?? date }

    /// Every day in the day, week or month `date` is in.
    static func dates(of unit: Calendar.Component, at date: Date, cal: Calendar = .current) -> [Date] {
        guard unit != .day, let i = cal.dateInterval(of: unit, for: date) else { return [cal.startOfDay(for: date)] }
        let n = cal.dateComponents([.day], from: i.start, to: i.end).day ?? 7
        return (0..<n).compactMap { cal.date(byAdding: .day, value: $0, to: i.start) }
    }

    /// What you can scroll through: about two years of days, or ten of weeks or months, either side.
    static func pages(around date: Date, unit: Calendar.Component, cal: Calendar = .current) -> [Date] {
        let n = unit == .day ? 730 : unit == .month ? 120 : 520
        return (-n...n).compactMap { cal.date(byAdding: unit, value: $0, to: date) }.map { start(of: unit, at: $0, cal: cal) }
    }

    /// Minutes taken between `from` and `to`. Things on top of each other count once.
    static func busy(_ spans: [DaySpan], from: Int, to: Int) -> Int {
        var total = 0, cursor = from
        for s in spans.sorted(by: { $0.start < $1.start }) {
            let a = max(cursor, s.start), b = min(to, s.end)
            if b > a { total += b - a; cursor = b }
        }
        return total
    }

    /// 0 (free) to 4 (full), for the month map's shades.
    static func level(_ load: Double) -> Int {
        if load <= 0.02 { return 0 }
        if load < 0.2 { return 1 }
        if load < 0.4 { return 2 }
        return load < 0.6 ? 3 : 4
    }

    struct Lane: Equatable { let lane: Int; let of: Int }
    /// Things that overlap sit side by side: which lane each is in, and how many that group needs.
    static func lanes(_ spans: [DaySpan]) -> [String: Lane] {
        var out: [String: Lane] = [:]
        var group: [(String, Int)] = []
        var ends: [Int] = []
        var groupEnd = Int.min
        func close() {
            for g in group { out[g.0] = Lane(lane: g.1, of: max(1, ends.count)) }
            group = []; ends = []
        }
        for s in spans.sorted(by: { $0.start == $1.start ? $0.end > $1.end : $0.start < $1.start }) {
            if s.start >= groupEnd { close() }
            if let free = ends.firstIndex(where: { $0 <= s.start }) { ends[free] = s.end; group.append((s.id, free)) } else { ends.append(s.end); group.append((s.id, ends.count - 1)) }
            groupEnd = max(groupEnd, s.end)
        }
        close()
        return out
    }

    /// The time at a height on the page, to the nearest quarter hour.
    static func minute(atY y: Double, height: Double, from: Int, to: Int) -> Int {
        guard height > 0, to > from else { return from }
        let m = Double(from) + y / height * Double(to - from)
        return min(to - 15, max(from, Int((m / 15).rounded()) * 15))
    }

    /// The time at a point on the ring: midnight at the bottom, noon at the top. Nil in the middle or outside.
    static func minute(onRingX x: Double, y: Double, size: Double, width: Double) -> Int? {
        let dx = x - size / 2, dy = y - size / 2
        let r = (dx * dx + dy * dy).squareRoot()
        guard r > size / 2 - width * 1.4, r < size / 2 + 12 else { return nil }
        var a = atan2(-dx, dy) / (2 * .pi)
        if a < 0 { a += 1 }
        return Int(a * 1440) % 1440
    }

    /// The hours to draw: yours, stretched when something is earlier or later, so nothing is hidden.
    static func window(from: Int, to: Int, spans: [DaySpan]) -> (from: Int, to: Int) {
        let first = spans.map(\.start).min() ?? from, last = spans.map(\.end).max() ?? to
        let a = min(from, first / 60 * 60), b = max(to, min(1440, (last + 59) / 60 * 60))
        return (a, max(b, a + 60))
    }

    struct Placement: Equatable { let task: Int; let day: Int; let start: Int }
    /// Puts tasks into free time, in the order given, with ten minutes to breathe after each. Over several days they're
    /// spread out: the day with the fewest so far goes first.
    static func fill(_ minutes: [Int], into days: [[DaySpan]], perDay: Int) -> [Placement] {
        var free = days
        var count = Array(repeating: 0, count: days.count)
        var out: [Placement] = []
        for (n, m) in minutes.enumerated() {
            let order = free.indices.filter { count[$0] < perDay }.sorted { count[$0] == count[$1] ? $0 < $1 : count[$0] < count[$1] }
            for d in order {
                guard let g = free[d].firstIndex(where: { $0.end - $0.start >= m }) else { continue }
                let gap = free[d][g]
                out.append(Placement(task: n, day: d, start: gap.start))
                let next = (gap.start + m + 10 + 4) / 5 * 5
                if next < gap.end { free[d][g] = DaySpan(id: "gap:\(next)", start: next, end: gap.end) } else { free[d].remove(at: g) }
                count[d] += 1
                break
            }
        }
        return out
    }

    /// Day, week or month, remembered for each layout: "clearday=week,timeleft=day".
    static func span(_ raw: String, layout: String) -> String? {
        for part in raw.split(separator: ",") {
            let p = part.split(separator: "=")
            if p.count == 2, p[0] == layout { return String(p[1]) }
        }
        return nil
    }
    static func setting(_ raw: String, layout: String, to span: String) -> String {
        let rest = raw.split(separator: ",").map(String.init).filter { !$0.hasPrefix(layout + "=") }
        return (rest + [layout + "=" + span]).joined(separator: ",")
    }

    private static let icons: [(String, [String])] = [
        ("stethoscope", ["doctor", "dentist", "dr ", "clinic", "checkup", "therapy", "hospital"]),
        ("fork.knife", ["lunch", "dinner", "breakfast", "brunch", "supper"]),
        ("cup.and.saucer", ["coffee", "tea with"]),
        ("dumbbell", ["gym", "workout", "training session", "crossfit"]),
        ("figure.run", ["run ", "running", "walk", "yoga", "swim", "practice"]),
        ("birthday.cake", ["birthday", "party", "anniversary"]),
        ("airplane", ["flight", "airport"]),
        ("music.note", ["choir", "concert", "rehearsal", "music", "band"]),
        ("phone", ["call", "phone"]),
        ("car", ["car ", "drive", "pick up", "drop off"]),
        ("cart", ["shopping", "groceries", "market"]),
        ("graduationcap", ["class", "school", "lesson", "exam", "lecture"]),
        ("person.2", ["meeting", "sync", "1:1", "standup", "interview", "review", "workshop"]),
    ]
    /// A picture for an event from the words in its title.
    static func icon(_ title: String) -> String? {
        let t = " " + title.lowercased() + " "
        return icons.first(where: { $0.1.contains(where: { t.contains(" " + $0) }) })?.0
    }
}

/// Your calendar in sentences. Titles go in as you wrote them; the parts with an item can be tapped.
enum ChartWords {
    struct Thing: Equatable { let title: String; let start: Int; let end: Int }
    struct Part: Equatable {
        let text: String
        var item: Int?
        init(_ text: String, _ item: Int? = nil) { self.text = text; self.item = item }
    }

    static func plain(_ parts: [Part]) -> String { parts.map(\.text).joined() }

    static func wait(_ minutes: Int) -> String {
        if minutes <= 1 { return "in a minute" }
        return minutes < 60 ? "in \(minutes) minutes" : "in " + DayMath.length(minutes)
    }

    /// Now, and the thing after it.
    static func today(_ things: [Thing], now: Int, clock: (Int) -> String) -> [Part] {
        let ahead = things.indices.filter { things[$0].end > now }.sorted { things[$0].start < things[$1].start }
        guard let first = ahead.first else { return [Part(things.isEmpty ? "Nothing is planned today. It’s yours." : "That’s everything for today.")] }
        let a = things[first]
        var out: [Part]
        if a.start <= now { out = [Part(a.title, first), Part(" until \(clock(a.end))")] }
        else if a.start - now <= 90 { out = [Part(a.title, first), Part(" " + wait(a.start - now))] }
        else { out = [Part("Nothing until "), Part(a.title, first), Part(" at \(clock(a.start))")] }
        guard let second = ahead.dropFirst().first(where: { things[$0].start >= a.start }) else { return out + [Part(", then nothing else today.")] }
        let b = things[second]
        out.append(Part(b.start - a.end >= 30 ? ", then nothing until " : ", then "))
        return out + [Part(b.title, second), Part(" at \(clock(b.start)).")]
    }

    /// Another day, in a line or two.
    static func day(_ things: [Thing], gaps: [DaySpan], clock: (Int) -> String) -> [Part] {
        guard let last = things.last else { return [Part("Nothing planned.")] }
        var out: [Part] = []
        if things.count <= 3 {
            for (n, t) in things.enumerated() {
                if n > 0 { out.append(Part(n == things.count - 1 ? " and " : ", ")) }
                out += [Part(t.title, n), Part(" at \(clock(t.start))")]
            }
            out.append(Part("."))
        } else {
            out = [Part("\(DayMath.word(things.count)) things, from "), Part(things[0].title, 0), Part(" at \(clock(things[0].start)) to "),
                   Part(last.title, things.count - 1), Part(" at \(clock(last.start)).")]
        }
        if let g = gaps.max(by: { $0.end - $0.start < $1.end - $1.start }), g.end - g.start >= 60 {
            out.append(Part(" \(DayMath.length(g.end - g.start)) free from \(clock(g.start))."))
        } else { out.append(Part(" Hardly a gap in it.")) }
        return out
    }

    /// The day in a few words, for its own page.
    static func heading(count: Int, load: Double, gaps: [DaySpan]) -> String {
        if count == 0 { return "Nothing planned." }
        let free = gaps.map { $0.end - $0.start }.max() ?? 0
        if load >= 0.6 { return free >= 20 ? "A full day. The longest break is \(DayMath.length(free))." : "A full day, with no real break." }
        if load >= 0.35 { return "A steady day, with \(DayMath.length(free)) free in one piece." }
        return count == 1 ? "Just one thing." : "A light day."
    }
}
