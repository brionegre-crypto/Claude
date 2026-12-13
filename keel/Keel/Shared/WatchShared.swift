import Foundation

/// What the iPhone sends to Apple Watch (compiled into the iPhone app, the watch app and its complications).
/// Fields added later are optional so an older watch app can still read a newer payload.
struct WatchPayload: Codable {
    struct TaskRow: Codable, Identifiable, Hashable {
        var id: UUID
        var title: String
        var due: Date?
        var hasTime: Bool
        var priority: Int
    }
    struct HabitRow: Codable, Identifiable, Hashable {
        var id: UUID
        var name: String
        var icon: String
        var stack: String
        var doneToday: Bool
    }
    struct EventRow: Codable, Hashable {
        var title: String
        var start: Date
        var end: Date
        var video: String? = nil        // "Zoom", "Teams"… when the event has a call link
    }
    struct MailRow: Codable, Identifiable, Hashable {
        var id: String            // EmailMessage.id
        var from: String
        var subject: String
        var summary: String
    }
    struct PersonRow: Codable, Identifiable, Hashable {
        var id: UUID
        var name: String
        var phone: String
        var lastContact: Date?
    }
    struct ProjectRow: Codable, Hashable {
        var name: String
        var emoji: String
        var done: Int
        var total: Int
    }
    struct WeatherRow: Codable, Hashable {
        var temperature: String
        var symbol: String
        var condition: String
        var high: String
        var low: String
        var rainFrom: Date?
    }
    struct MoodDay: Codable, Hashable {
        var day: Date
        var mood: Int
        var energy: Int?
    }
    struct MedRow: Codable, Hashable {
        var id: UUID
        var name: String
        var slot: Int             // minutes after midnight
        var takenAt: Date?
    }
    struct DeliveryRow: Codable, Hashable {
        var title: String
        var carrier: String
        var status: String        // human label: "Arriving today", "Out for delivery"…
    }
    struct SuggestionRow: Codable, Hashable, Identifiable {
        var id: UUID
        var title: String
        var detail: String
        var accept: String
        var icon: String
    }
    struct CountdownRow: Codable, Hashable {
        var title: String
        var emoji: String
        var date: Date
    }

    var nextThing: String?
    var nextThingStep: String?
    var tasks: [TaskRow] = []
    var habits: [HabitRow] = []
    var events: [EventRow] = []
    var focusEndsAt: Date?
    var updatedAt = Date()

    // Added for the full watch app
    var energy: Int? = nil                // 1 low, 2 steady, 3 locked in
    var checkedInMood: Int? = nil         // today's check-in, if any
    var mail: [MailRow]? = nil            // important unread
    var promises: [String]? = nil         // promises due today/overdue
    var followUps: [String]? = nil        // people who haven't replied
    var people: [PersonRow]? = nil        // keep in touch: due now
    var countdowns: [CountdownRow]? = nil
    var doneToday: Int? = nil
    var focusMinutesWeek: Int? = nil
    var projects: [ProjectRow]? = nil
    var weather: WeatherRow? = nil
    var focusDays: [Int]? = nil           // minutes focused, oldest → today (7 days)
    var moodWeek: [MoodDay]? = nil
    var meds: [MedRow]? = nil
    var momentum: Int? = nil              // today's 0–100 momentum score
    var achievementsUnlocked: Int? = nil
    var scheduledMail: Int? = nil
    var briefing: String? = nil
    var deliveries: [DeliveryRow]? = nil
    var subscriptionsMonthly: String? = nil
    var nextTrip: String? = nil           // "✈︎ UA 1234 SFO → JFK · Fri 7:05 AM · ABC123"
    var unreadCount: Int? = nil
    var worldClock: [String]? = nil       // time zone identifiers
    var calm: Bool? = nil
    var weekDone: Int? = nil              // tasks completed in the last 7 days
    var doneStreak: Int? = nil            // days in a row with something done
    var dopamine: [String]? = nil         // quick boosts from the dopamine menu
    var suggestions: [SuggestionRow]? = nil   // Autopilot, waiting for approval
    var routines: [Routine]? = nil            // step-by-step routines with timers
    var savePoint: String? = nil              // "Replying to Sam: Budget", what you were in the middle of
    var focusWindow: String? = nil            // today's best focus window, e.g. "10:00 AM–12:30 PM"
    var food: [String]? = nil                 // today's food: goals, 🟢🟡🔴, brain foods, what you ate
    var body: BodyScores? = nil               // Tide, Swell, Anchor
}

/// Today's Tide (recovery), Swell (effort) and Anchor (sleep): shared by the app, its widgets, Apple Watch and its complications.
struct BodyScores: Codable, Hashable {
    var day: Date
    var tide: Int?
    var swell: Int
    var anchor: Int?
    var asleepMinutes: Int?
    var bedtime: Date?            // recommended tonight
    var calibrating: Bool
    var swellLow: Int = 30
    var swellHigh: Int = 60
    var calmHours: [Int] = []     // hours you're usually calmest (for focus)

    static let key = "body.scores"
    static let group = "group.com.briangreenejr.keel"
    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.group)?.set(d, forKey: Self.key)
        UserDefaults.standard.set(d, forKey: "body.shared")      // follows you to your Mac and iPad (settings sync)
    }
    /// On a Mac or iPad (no Apple Health): today's scores from your iPhone.
    static func fromYourIPhone() -> BodyScores? {
        guard let d = UserDefaults.standard.data(forKey: "body.shared"), let s = try? JSONDecoder().decode(BodyScores.self, from: d),
              Calendar.current.isDateInToday(s.day) else { return nil }
        return s
    }
    static func load() -> BodyScores? {
        guard let d = UserDefaults(suiteName: group)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(BodyScores.self, from: d)
    }
    /// Only today's scores count; yesterday's would be misleading on a widget.
    static func today() -> BodyScores? {
        guard let s = load(), Calendar.current.isDateInToday(s.day) else { return nil }
        return s
    }
}

/// A step-by-step routine (morning, evening, leaving the house). Shared by iPhone and Apple Watch.
struct Routine: Codable, Hashable, Identifiable {
    struct Step: Codable, Hashable, Identifiable {
        var id = UUID()
        var title: String
        var minutes: Int
        var optional = false          // can be skipped when you're running late
    }
    var id = UUID()
    var name: String
    var icon: String
    var steps: [Step]
    var finishBy: Int? = nil          // minutes after midnight, e.g. 510 = out the door by 8:30
    var startAt: Int? = nil           // minutes after midnight it begins (shows on Today, and can ring)
    var alarm: Bool? = nil            // full-screen alarm when it's time to start (iPhone)
    var sourceList: String? = nil     // linked to a Reminders / Keel list: its open items are the steps (kept in step by RoutineLists)
    var skipTitles: [String]? = nil   // items of that list taken out of the routine (folded titles)
    var days: [Int]? = nil            // weekdays it runs (1 = Sunday … 7 = Saturday); nil = every day. A theme day ("Bathroom day") is a routine on its days
    var theme: Bool? = nil            // shown as a theme day ("Monday · Bathroom day") rather than a routine
    var checklist: Bool? = nil        // runs as one quick tick-off list (like Leaving home) instead of timed steps
    var popUp: Bool? = nil            // a pop-up at its start time that opens the list (iPhone and Apple Watch)

    var isChecklist: Bool { checklist == true }

    /// Whether it runs on this day.
    func runs(on date: Date = Date()) -> Bool {
        guard let days, !days.isEmpty else { return true }
        return days.contains(Calendar.current.component(.weekday, from: date))
    }
    var isTheme: Bool { theme == true }

    /// When it starts today: its start time, or worked back from "finish by".
    var startMinute: Int? { startAt ?? finishBy.map { $0 - totalMinutes } }

    var totalMinutes: Int { steps.reduce(0) { $0 + $1.minutes } }

    /// Minutes late (positive) or spare (negative) if you start the step at `index` now.
    func slack(at index: Int, stepStarted: Date, now: Date = Date()) -> Int? {
        guard let finishBy, index < steps.count else { return nil }
        let cal = Calendar.current
        guard let deadline = cal.date(bySettingHour: finishBy / 60, minute: finishBy % 60, second: 0, of: now) else { return nil }
        let currentLeft = max(0, Double(steps[index].minutes * 60) - now.timeIntervalSince(stepStarted))
        let rest = steps.dropFirst(index + 1).reduce(0) { $0 + $1.minutes * 60 }
        let projected = now.addingTimeInterval(currentLeft + Double(rest))
        return Int((projected.timeIntervalSince(deadline) / 60).rounded(.up))
    }
}

/// What Apple Watch asks the iPhone to do.
enum WatchAction: Codable {
    case completeTask(UUID)
    case addTask(String)
    case completeHabit(UUID)
    case startFocus(Int)
    case endFocus
    case moveTaskTomorrow(UUID)
    case setEnergy(Int)
    case checkIn(Int)
    case archiveMail(String)
    case loggedContact(UUID)
    case carryOverToday
    case parkThought(String)
    case takeMed(UUID, Int)
    case brainDump(String)
    case capture(String)                 // Watch voice capture → capture inbox
    case addEvent(String)
    case acceptSuggestion(UUID)
    case dismissSuggestion(UUID)
    case loggedBreath(Int, Date)                 // seconds, when it started: goes into the daily log
    case loggedRoutine(String, Int, Int, Date)   // name, steps, minutes, when it finished
}

enum WatchCoding {
    static func encode<T: Encodable>(_ v: T) -> Data? {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        return try? e.encode(v)
    }
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(type, from: data)
    }
}
