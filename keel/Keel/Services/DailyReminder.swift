import Foundation

/// The times to set for something that repeats each day (a medicine, a habit). Normally one repeating alert. When
/// today's is already done but its time hasn't come yet, today is left out, so you're never told to take a dose twice.
enum DailyReminder {
    struct Slot: Equatable {
        var suffix: String
        var comps: DateComponents
        var repeats: Bool
    }

    /// Every ending an alert's id can have, for clearing the ones already on the Lock Screen.
    static let suffixes = [""] + (1...7).map { ".w\($0)" } + [".next"]

    static func slots(minute: Int, weekdays: Set<Int> = Set(1...7), doneToday: Bool, now: Date = Date(),
                      calendar cal: Calendar = .current) -> [Slot] {
        let hour = minute / 60, min = minute % 60
        let c = cal.dateComponents([.weekday, .hour, .minute], from: now)
        let today = c.weekday ?? 1
        let ahead = (c.hour ?? 0) * 60 + (c.minute ?? 0) < minute
        let skip = doneToday && ahead && weekdays.contains(today)
        if !skip && weekdays.count >= 7 {
            return [Slot(suffix: "", comps: DateComponents(hour: hour, minute: min), repeats: true)]
        }
        var out: [Slot] = []
        for d in weekdays.sorted() where !(skip && d == today) {
            out.append(Slot(suffix: ".w\(d)", comps: DateComponents(hour: hour, minute: min, weekday: d), repeats: true))
        }
        if skip, let next = cal.date(byAdding: .day, value: 7, to: now) {
            var n = cal.dateComponents([.year, .month, .day], from: next)
            n.hour = hour; n.minute = min
            out.append(Slot(suffix: ".next", comps: n, repeats: false))
        }
        return out
    }
}
