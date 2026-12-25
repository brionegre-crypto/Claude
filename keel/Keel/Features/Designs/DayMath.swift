import Foundation

// The sums behind Clear day, Time left and Plain words: where the free time is, how tall a block is, what fits
// before the next thing, and how a length of time reads. Plain Foundation, so it's tested on its own.

/// Something with a place on today's clock, in minutes after midnight.
struct DaySpan: Equatable {
    let id: String
    let start: Int
    let end: Int
}

enum DayMath {
    /// Free time between busy spans, from `from` to `to`. Overlapping and nested spans count once.
    static func gaps(_ busy: [DaySpan], from: Int, to: Int, atLeast: Int = 20) -> [DaySpan] {
        guard to > from else { return [] }
        var out: [DaySpan] = []
        var cursor = from
        for s in busy.sorted(by: { $0.start < $1.start }) {
            if s.start >= to { break }
            if s.start - cursor >= atLeast { out.append(DaySpan(id: "gap:\(cursor)", start: cursor, end: s.start)) }
            cursor = max(cursor, s.end)
        }
        if to - cursor >= atLeast { out.append(DaySpan(id: "gap:\(cursor)", start: cursor, end: to)) }
        return out
    }

    /// How tall a block is: longer things are taller, but a 5-minute one stays easy to tap and a long one doesn't
    /// push the rest of the day off the screen.
    static func height(minutes: Int) -> Double {
        min(168, max(56, 40 + Double(max(0, minutes)) * 1.05))
    }

    /// Which of these fit in the time you have, one after the other, keeping their order.
    static func inARow(_ minutes: [Int], within total: Int) -> Int {
        var left = total, n = 0
        for m in minutes {
            guard m <= left else { break }
            left -= m
            n += 1
        }
        return n
    }

    /// "5 min", "1 h", "1 h 45".
    static func length(_ minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60)"
    }

    /// The big countdown: "40" with "minutes" under an hour, "2:15" with "hours" over it.
    static func big(_ minutes: Int) -> (number: String, unit: String) {
        let m = max(0, minutes)
        if m < 60 { return ("\(m)", m == 1 ? "minute" : "minutes") }
        return ("\(m / 60):" + String(format: "%02d", m % 60), "hours")
    }

    /// How full the page is: a full page is `whole` minutes or more, and it drains to nothing.
    static func fill(left: Double, whole: Double) -> Double {
        guard whole > 0 else { return 0 }
        return min(1, max(0, left / whole))
    }

    private static let words = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten"]
    /// "Two", "Ten", "14".
    static func word(_ n: Int) -> String { n >= 0 && n < words.count ? words[n] : "\(n)" }

    /// A title in the middle of a sentence or at its start: "Send the invoice." has no full stop doubled up.
    static func sentence(_ title: String, tail: String = "") -> String {
        var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, ".!…".contains(last) { t.removeLast() }
        guard let first = t.first else { return "" }
        let start = first.uppercased() + t.dropFirst()
        let end = tail.isEmpty ? "" : " " + tail
        return start + end + (start.hasSuffix("?") && tail.isEmpty ? "" : ".")
    }

    /// About how long an answer takes: reading it, then a couple of minutes to write back.
    static func minutesToAnswer(characters: Int) -> Int {
        min(12, max(2, 2 + characters / 1_200))
    }

    /// The coming Saturday (today, on a Saturday).
    static func weekend(after now: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: now)
        let ahead = (7 - calendar.component(.weekday, from: start)) % 7
        return calendar.date(byAdding: .day, value: ahead, to: start) ?? start
    }

    /// Pausing a timer moves its start later by the time you were away, so what's left stays the same.
    static func resumedStart(_ start: Date, pausedAt: Date, now: Date) -> Date {
        start.addingTimeInterval(max(0, now.timeIntervalSince(pausedAt)))
    }

    /// The planned length after adding time. From the end, or from now when the timer already ran out.
    static func extended(start: Date, planned: Int, by more: Int, now: Date) -> Int {
        let end = max(start.addingTimeInterval(Double(planned * 60)), now).addingTimeInterval(Double(more * 60))
        return Int((end.timeIntervalSince(start) / 60).rounded(.up))
    }
}

/// Where mail that doesn't need you goes on the Clear day and Plain words inboxes.
enum MailPile: String, CaseIterable, Identifiable {
    case people, receipts, newsletters, notifications
    var id: String { rawValue }
    var title: String {
        switch self {
        case .people: return "People"; case .receipts: return "Receipts and orders"; case .newsletters: return "Newsletters"; case .notifications: return "Notifications"
        }
    }
    var icon: String {
        switch self {
        case .people: return "person.2"; case .receipts: return "bag"; case .newsletters: return "newspaper"; case .notifications: return "bell"
        }
    }

    private static let receiptWords = ["receipt", "invoice", "your order", "order #", "order confirm", "shipped", "delivered", "out for delivery",
                                       "delivery", "tracking", "payment", "refund", "booking", "reservation", "statement", "e-ticket"]
    static func sort(subject: String, realPerson: Bool, newsletter: Bool) -> MailPile {
        if newsletter { return .newsletters }
        if realPerson { return .people }
        let s = subject.lowercased()
        return receiptWords.contains(where: { s.contains($0) }) ? .receipts : .notifications
    }
}

// MARK: - What you've changed on a page

/// One block on a page and everything you've set on it. Everything is optional, so pages saved today still open
/// after new settings are added.
struct BlockPrefs: Codable, Equatable, Identifiable {
    var kind: String
    var title: String?
    var hideTitle: Bool?
    var hideIcon: Bool?
    var style: String?          // plain, card, filled, glass
    var color: String?          // DesignColor
    var text: Int?              // -1 small, 0, 1 large, 2 larger
    var corner: Int?
    var half: Bool?
    var when: String?           // always, morning, afternoon, evening, weekdays, weekends
    var hideEmpty: Bool?
    var lock: Bool?
    var noStart: Bool?
    var tap: String?            // open, start, done
    var hold: String?           // menu, start, done, tomorrow
    var count: Int?
    var side: String?           // left or right on a wide screen; nil decides by what it is
    var id: String { kind }

    init(_ kind: String) { self.kind = kind }

    func shows(at date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        switch when ?? "always" {
        case "morning": return hour < 12
        case "afternoon": return hour >= 12 && hour < 17
        case "evening": return hour >= 17
        case "weekdays": return !calendar.isDateInWeekend(date)
        case "weekends": return calendar.isDateInWeekend(date)
        default: return true
        }
    }
}

struct PagePrefs: Codable, Equatable {
    var blocks: [BlockPrefs]?       // nil: the design's own
    var background: String?         // DesignColor, "photo", or nil for the design's own
    var font: String?               // system, rounded, serif, mono
    var columns: Int?               // 0 fits the screen, 1, 2
    var spacing: Int?               // 0 tight, 1, 2 roomy
    var hideDate: Bool?
    var hideSummary: Bool?
    var heading: String?
    var night: String?              // system, evening, never
    var still: Bool?                // no movement
    var placed: Bool?               // you've placed the blocks by hand, so nothing is added for you

    static func decode(_ raw: String) -> PagePrefs {
        guard let d = raw.data(using: .utf8), let p = try? JSONDecoder().decode(PagePrefs.self, from: d) else { return PagePrefs() }
        return p
    }
    var encoded: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// Lays blocks out in rows: two halves next to each other share a row.
    static func rows(_ blocks: [BlockPrefs]) -> [[BlockPrefs]] {
        var out: [[BlockPrefs]] = []
        for b in blocks {
            if b.half == true, let last = out.last, last.count == 1, last[0].half == true { out[out.count - 1].append(b) } else { out.append([b]) }
        }
        return out
    }
}

/// A page you saved to come back to.
struct SavedPage: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var design: String
    var prefs: PagePrefs

    static func decode(_ raw: String) -> [SavedPage] {
        guard let d = raw.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([SavedPage].self, from: d)) ?? []
    }
    static func encode(_ list: [SavedPage]) -> String {
        (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
