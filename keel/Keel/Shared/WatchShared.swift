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
    var water: WatchWater? = nil              // today's drinks, the goal and what can be logged
    var bodyMore: WatchBody? = nil            // everything behind the three scores
}

// MARK: - Water on Apple Watch

/// Today's water as the iPhone knows it.
struct WatchWater: Codable, Hashable {
    struct Row: Codable, Hashable, Identifiable {
        var id = UUID()
        var kind: String
        var at: Date
        var ml: Int
        var caffeine: Int
    }
    struct Size: Codable, Hashable { let label: String; let ml: Int }
    struct Kind: Codable, Hashable { let kind: String; let label: String; let icon: String; let ml: Int; let caffeine: Int }

    var day: Date
    var drinks: [Row] = []
    var otherML = 0                 // from a smart bottle or another app, through Apple Health
    var sources: [String] = []
    var goal = 2_000
    var baseGoal = 2_000            // without today's heat or exercise
    var reasons: [String] = []      // "+8 fl oz: Hot day (high 84°)"
    var sizes: [Size] = []
    var kinds: [Kind] = []
    var cutoff: Date?               // last caffeine
    var week: [Int] = []            // ml logged in Keel, oldest to today
    var ounces = true

    var total: Int { otherML + drinks.reduce(0) { $0 + $1.ml } }
    var caffeine: Int { drinks.reduce(0) { $0 + $1.caffeine } }
    var left: Int { max(0, goal - total) }
    var share: Double { goal > 0 ? min(1, Double(total) / Double(goal)) : 0 }

    func text(_ ml: Int) -> String {
        if ounces { return "\(Int((Double(ml) / 29.5735).rounded())) oz" }
        return ml >= 1_000 ? String(format: "%.1f L", Double(ml) / 1_000) : "\(ml) ml"
    }

    /// Before the iPhone has sent anything.
    static func blank(now: Date = Date(), ounces: Bool = Locale.current.measurementSystem == .us) -> WatchWater {
        var w = WatchWater(day: Calendar.current.startOfDay(for: now))
        w.ounces = ounces
        w.sizes = ounces ? [Size(label: "8 oz glass", ml: 237), Size(label: "12 oz", ml: 355), Size(label: "16.9 oz bottle", ml: 500)]
                         : [Size(label: "Glass 250 ml", ml: 250), Size(label: "330 ml", ml: 330), Size(label: "Bottle 500 ml", ml: 500)]
        return w
    }

    /// The iPhone's count with your taps on the Watch it doesn't have yet. Each drink has its own id, so one that has
    /// reached the iPhone is never counted twice. After midnight the count starts again without waiting for the iPhone.
    func with(_ taps: WatchTaps, now: Date = Date()) -> WatchWater {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var w = self
        let gap = cal.dateComponents([.day], from: cal.startOfDay(for: day), to: today).day ?? 0
        if gap != 0 {
            w.day = today; w.drinks = []; w.otherML = 0; w.sources = []; w.reasons = []; w.goal = baseGoal; w.cutoff = nil
            if gap > 0, !week.isEmpty { w.week = Array((week + Array(repeating: 0, count: min(gap, week.count))).suffix(week.count)) }
        }
        let known = Set(w.drinks.map(\.id))
        let extra = taps.added.filter { !known.contains($0.id) && !taps.removed.contains($0.id) && cal.isDate($0.at, inSameDayAs: now) }
        let gone = w.drinks.filter { taps.removed.contains($0.id) }
        w.drinks = (w.drinks.filter { !taps.removed.contains($0.id) } + extra).sorted { $0.at < $1.at }
        if !w.week.isEmpty {
            let change = extra.reduce(0) { $0 + $1.ml } - gone.reduce(0) { $0 + $1.ml }
            w.week[w.week.count - 1] = max(0, w.week[w.week.count - 1] + change)
        }
        return w
    }
}

/// Drinks logged or undone on the Watch, kept there until the iPhone's own count has them.
struct WatchTaps: Codable, Hashable {
    var added: [WatchWater.Row] = []
    var removed: [UUID] = []

    static let key = "watch.taps"
    static func load() -> WatchTaps {
        guard let d = UserDefaults(suiteName: BodyScores.group)?.data(forKey: key) else { return WatchTaps() }
        return WatchCoding.decode(WatchTaps.self, d) ?? WatchTaps()
    }
    func save() { UserDefaults(suiteName: BodyScores.group)?.set(WatchCoding.encode(self), forKey: Self.key) }

    /// Forgets what the iPhone has now, and anything older than two days.
    mutating func settle(with w: WatchWater, now: Date = Date()) {
        let known = Set(w.drinks.map(\.id))
        added.removeAll { known.contains($0.id) || now.timeIntervalSince($0.at) > 2 * 86_400 }
        removed = Array(removed.suffix(40))
    }
}

// MARK: - Body on Apple Watch

/// What's behind Tide, Swell and Anchor, worked out on the iPhone.
struct WatchBody: Codable, Hashable {
    struct Vital: Codable, Hashable { let name: String; let value: String; let usual: String?; let flag: Int }      // flag: -1 lower than usual, 1 higher
    struct Workout: Codable, Hashable { let name: String; let start: Date; let minutes: Int; let kcal: Int? }
    struct Day: Codable, Hashable { let day: Date; let tide: Int?; let swell: Int; let anchor: Int?; let asleep: Int }
    struct Pick: Codable, Hashable { let title: String; let detail: String; let minutes: Int; let icon: String }

    var day: Date
    var advice = ""
    var notes: [String] = []
    var vitals: [Vital] = []
    var asleep = 0, inBed = 0, deep = 0, rem = 0, core = 0, awake = 0        // minutes
    var fell: Date?
    var woke: Date?
    var needTonight = 0             // minutes
    var debt = 0                    // minutes short over the last 7 nights
    var stress: [Int?] = []         // 8 AM on, one per hour: 0 calm, 1 some, 2 high
    var workouts: [Workout] = []
    var week: [Day] = []
    var pick: Pick?
    var energyLeft: Int?
    var load = ""

    static func time(_ minutes: Int) -> String { minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m" }

    /// Today's value against your own last month: is it out of your normal range? Needs five days to say.
    static func flag(_ value: Double, among past: [Double]) -> (usual: Double, flag: Int)? {
        guard past.count >= 5 else { return nil }
        let mean = past.reduce(0, +) / Double(past.count)
        let sd = (past.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(past.count)).squareRoot()
        guard sd > 0 else { return (mean, 0) }
        let z = (value - mean) / sd
        return (mean, z > 1.5 ? 1 : z < -1.5 ? -1 : 0)
    }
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
    case logDrink(WatchWater.Row)
    case undoDrink(UUID)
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
