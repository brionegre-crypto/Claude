import Foundation

/// "Friday", "6pm", "tomorrow at 3", "in 2 hours", "the 15th": exactly when someone means, or nil when any of the
/// words aren't about time. Never a guess: the Captain only moves things to a date it fully understood.
struct CaptainWhen: Equatable {
    /// Start of the day meant; nil when only a time was given ("6pm" keeps the thing's own day).
    var day: Date?
    /// Minutes after midnight; nil when only a day was given.
    var minute: Int?

    private static let days = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
                               "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let numbers = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "ten": 10, "couple": 2]

    init?(_ said: String, now: Date = Date(), calendar cal: Calendar = .current) {
        var s = " " + CaptainText.plain(said) + " "
        let today = cal.startOfDay(for: now)
        func plus(_ n: Int, _ from: Date? = nil) -> Date { cal.date(byAdding: .day, value: n, to: from ?? today) ?? today }
        func take(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let whole = Range(m.range, in: s) else { return nil }
            let parts = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]).trimmingCharacters(in: .whitespaces) } ?? "" }
            s.replaceSubrange(whole, with: " ")
            return parts
        }
        func count(_ w: String) -> Int { Int(w) ?? Self.numbers[w] ?? 1 }

        // "in 20 minutes" is a moment, not a day.
        if let m = take(#" in (\d{1,3}|an?|one|two|three|four|five|six|ten|a couple of) (minute|min|hour|hr)s? "#) {
            let n = m[1] == "a couple of" ? 2 : count(m[1])
            let at = now.addingTimeInterval(Double(n) * (m[2].hasPrefix("h") ? 3600 : 60))
            day = cal.startOfDay(for: at)
            minute = cal.component(.hour, from: at) * 60 + cal.component(.minute, from: at)
        }
        // The time.
        if minute == nil, let m = take(#" (?:at |by |around )?(\d{1,2})(?::(\d\d))? ?(am|pm) "#) {
            guard let h = Int(m[1]), (1...12).contains(h), let mm = Int(m[2].isEmpty ? "0" : m[2]), mm < 60 else { return nil }
            minute = (h % 12 + (m[3] == "pm" ? 12 : 0)) * 60 + mm
        } else if minute == nil, let m = take(#" (?:at |by |around )?(\d{1,2}):(\d\d) "#) ?? take(#" (?:at|around) (\d{1,2})( )?(?:o ?clock )?"#) {
            guard let h = Int(m[1]), h < 24, let mm = Int(m[2].isEmpty ? "0" : m[2]), mm < 60 else { return nil }
            minute = (h >= 1 && h <= 6 ? h + 12 : h) * 60 + mm                                   // "at 3" is the afternoon
        }
        if minute == nil {
            for (word, at) in [("noon", 720), ("lunchtime", 720), ("midday", 720)] where take(" (?:at |by )?\(word) ") != nil { minute = at }
        }
        // Part of the day: only a time when none was given; "at 8 in the morning" and "tomorrow at 9 tonight" keep theirs.
        for (pattern, at) in [(#" (?:in the |this )?morning "#, 540), (#" (?:in the |this )?afternoon "#, 840), (#" (?:in the |this )?evening "#, 1080)] {
            if take(pattern) != nil {
                if let m = minute { if at == 540, m >= 780, m < 1140 { minute = m - 720 } else if at == 1080, m < 720, m >= 420 { minute = m + 720 } } else { minute = at }
            }
        }
        if take(" tonight ") != nil {
            day = today
            if let m = minute { if m < 720, m >= 420 { minute = m + 720 } } else { minute = 1200 }
        }
        // The day.
        if day == nil {
            if take(" (?:the )?day after tomorrow ") != nil { day = plus(2) }
            else if take(" (?:tomorrow|tmrw|tomorow|tommorow|tommorrow) ") != nil { day = plus(1) }
            else if take(" today ") != nil { day = today }
            else if let m = take(#" in (\d{1,3}|an?|one|two|three|four|five|six|seven|ten) (day|week|month)s? "#) {
                day = cal.date(byAdding: m[2] == "day" ? .day : m[2] == "week" ? .weekOfYear : .month, value: count(m[1]), to: today)
            }
            else if let m = take(#" (?:on )?(this |next |the following )?("# + Self.days.keys.sorted { $0.count > $1.count }.joined(separator: "|") + ") "), let w = Self.days[m[2]] {
                var gap = (w - cal.component(.weekday, from: today) + 7) % 7
                if gap == 0 { gap = 7 }
                // "Next Friday" said on a Tuesday is the one after this week's.
                if m[1] == "next" || m[1] == "the following" {
                    let d = plus(gap)
                    if cal.isDate(d, equalTo: today, toGranularity: .weekOfYear) { gap += 7 }
                }
                day = plus(gap)
            }
            else if take(" next week ") != nil { day = plus((2 - cal.component(.weekday, from: today) + 7) % 7 == 0 ? 7 : (2 - cal.component(.weekday, from: today) + 7) % 7) }
            else if take(" (?:this |the )?weekend ") != nil { let g = (7 - cal.component(.weekday, from: today) + 7) % 7; day = plus(g) }
            else if let m = take(" (?:on )?(\(Self.months.map { "\($0)|\($0.prefix(3))" }.joined(separator: "|")))(?: the)? (\\d{1,2})(?:st|nd|rd|th)? ")
                        ?? take(" (?:on )?(?:the )?(\\d{1,2})(?:st|nd|rd|th)? (?:of )?(\(Self.months.map { "\($0)|\($0.prefix(3))" }.joined(separator: "|"))) ").map({ [$0[0], $0[2], $0[1]] }) {
                guard let mo = Self.months.firstIndex(where: { $0.hasPrefix(m[1]) }), let d = Int(m[2]) else { return nil }
                day = Self.next(month: mo + 1, day: d, today, cal)
                if day == nil { return nil }
            }
            else if let m = take(#" (?:on )?the (\d{1,2})(?:st|nd|rd|th) "#), let d = Int(m[1]) {
                guard let next = Self.next(month: nil, day: d, today, cal) else { return nil }
                day = next
            }
        }
        // Anything left over means part of it wasn't understood.
        let left = s.split(separator: " ").filter { !["at", "on", "by", "the", "in", "for", "around", "instead", "please", "then", "later"].contains(String($0)) }
        guard left.isEmpty, day != nil || minute != nil else { return nil }
    }

    private static func next(month: Int?, day d: Int, _ today: Date, _ cal: Calendar) -> Date? {
        var c = DateComponents(); c.day = d; c.month = month
        guard (1...31).contains(d) else { return nil }
        return cal.nextDate(after: today.addingTimeInterval(-1), matching: c, matchingPolicy: .strict).map { cal.startOfDay(for: $0) }
    }

    /// The date for something now at `old`: its own time of day and its own day fill in what wasn't said.
    func date(from old: Date?, timed: Bool, now: Date = Date(), calendar cal: Calendar = .current) -> (date: Date, timed: Bool) {
        let base = day ?? cal.startOfDay(for: max(old ?? now, cal.startOfDay(for: now)))
        var m = minute
        if m == nil, timed, let old { m = cal.component(.hour, from: old) * 60 + cal.component(.minute, from: old) }
        guard let m else { return (base, false) }
        var d = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: base) ?? base
        // "6pm" said at 7pm about something of today's means tomorrow.
        if day == nil, d < now, cal.isDate(base, inSameDayAs: now) { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
        return (d, true)
    }

    /// "tomorrow at 6 PM", the way the Captain says it back.
    static func say(_ d: Date, timed: Bool, now: Date = Date(), calendar cal: Calendar = .current) -> String {
        let gap = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        let day = gap == 0 ? "today" : gap == 1 ? "tomorrow" : gap == -1 ? "yesterday"
            : gap > 1 && gap < 7 ? d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) : d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return timed ? "\(day) at \(d.formatted(date: .omitted, time: .shortened))" : day
    }
}

enum CaptainText {
    /// Lower case, straight quotes, no punctuation except inside times ("10:30").
    static func plain(_ s: String) -> String {
        var t = s.lowercased().replacingOccurrences(of: "’", with: "'").folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
        t = t.replacingOccurrences(of: #"\b([ap])\.\s?m\.?"#, with: "$1m", options: .regularExpression)
        t = t.replacingOccurrences(of: "'", with: "")
        t = t.replacingOccurrences(of: #"(?<!\d):|:(?!\d)|[^a-z0-9: ]"#, with: " ", options: .regularExpression)
        return t.split(separator: " ").joined(separator: " ")
    }
    static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: "^(?:\(pattern))$"), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
}
