import Foundation

/// When a scheduled app block is on. Shared by Keel and its Focus helper, so both agree. A window that ends earlier
/// than it starts (10 PM to 6 AM) runs overnight, into the next morning.
enum BlockWindow {
    /// iOS doesn't run anything shorter.
    static let shortest = 15
    static let schedulesKey = "focus.schedules.v1"
    static let oneOffsKey = "focus.block.windows"            // focus blocks from the calendar: id → [start, end]

    static func length(start: Int, end: Int) -> Int { end > start ? end - start : end < start ? 1440 - start + end : 0 }

    static func covers(start: Int, end: Int, weekdays: Set<Int>, weekday: Int, minute: Int) -> Bool {
        if start == end { return false }
        if end > start { return weekdays.contains(weekday) && minute >= start && minute < end }
        let yesterday = weekday == 1 ? 7 : weekday - 1
        return (weekdays.contains(weekday) && minute >= start) || (weekdays.contains(yesterday) && minute < end)
    }

    private struct Saved: Decodable { var id: UUID; var start: Int; var end: Int; var weekdays: Set<Int>; var on: Bool }

    /// Something should be blocking right now. `except`: the window that is just ending.
    static func blocking(_ d: UserDefaults?, now: Date = Date(), except: String = "") -> Bool {
        guard let d else { return false }
        let c = Calendar.current.dateComponents([.weekday, .hour, .minute], from: now)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0), weekday = c.weekday ?? 1
        if let data = d.data(forKey: schedulesKey), let all = try? JSONDecoder().decode([Saved].self, from: data) {
            for s in all where s.on && !except.contains(s.id.uuidString) {
                if covers(start: s.start, end: s.end, weekdays: s.weekdays, weekday: weekday, minute: minute) { return true }
            }
        }
        let t = now.timeIntervalSince1970
        for (id, w) in d.dictionary(forKey: oneOffsKey) as? [String: [Double]] ?? [:] where w.count == 2 && !except.contains(id) {
            if t >= w[0] && t < w[1] { return true }
        }
        return false
    }
}
