import Foundation

/// Days written as text ("2026-12-25"), always in your own time zone. Apple's ISO formatters use London time unless
/// told otherwise, so "due Friday" from an email landed on Thursday evening in the US, and "today" became tomorrow
/// from about 7 PM.
struct LocalDay: Sendable {
    func string(from d: Date) -> String { Self.string(d) }
    func date(from s: String) -> Date? { Self.date(s) }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone.current
        return c
    }

    static func string(_ d: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    /// The start of that day here. Anything after the day ("2026-12-25T09:00") is ignored; a day that doesn't exist is nil.
    static func date(_ s: String) -> Date? {
        let parts = s.trimmingCharacters(in: .whitespaces).prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        let cal = calendar
        guard let out = cal.date(from: DateComponents(year: y, month: m, day: d)), cal.component(.day, from: out) == d else { return nil }
        return out
    }

    /// A date from another app or an AI: with a time zone, with a time but no zone (taken as yours), or only the day.
    static func moment(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 10 else { return nil }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: t) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = format
            if let d = f.date(from: t) { return d }
        }
        return t.count == 10 ? date(t) : nil
    }
}
