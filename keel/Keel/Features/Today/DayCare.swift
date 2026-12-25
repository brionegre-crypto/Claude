import SwiftUI
import SwiftData

// MARK: - Day care: an overload guard, a rest mode for sick days, and progress without shame
//
// • Overload guard (Sunsama caps the day; Motion is faulted for over-packing it): when today holds more than a day
//   can, the Captain offers to keep the few that matter and spread the rest over the coming days.
// • Rest mode (Gentler Streak's "Wellbeing Path", Finch's no-penalty days): sick or worn out, Keel pauses habits
//   without breaking their streaks, plans a light day and stops nagging.
// • Momentum: what you did, never a "0-day streak".

/// How full today is, against what a day (your day, today) can really hold.
@MainActor
enum DayLoad {
    struct Load {
        var tasks: [TaskItem]          // due today or overdue, open
        var minutes: Int               // their realistic length
        var capacity: Int              // free minutes left today, scaled by your energy
        /// Things to do, counting a job (a list's steps, a routine run) once, and only flexible tasks as movable.
        @MainActor var units: Int { DayJobs.group(tasks).count }
        var movable: Int { tasks.filter { !$0.hasDueTime && $0.recurrence == nil }.count }
        @MainActor var overloaded: Bool { movable > 3 && (units > maxTasks + 4 || minutes > Int(Double(capacity) * 1.15)) }
        var maxTasks: Int { RestMode.isOn ? 3 : 8 }
    }

    static func todays(_ open: [TaskItem], now: Date = Date()) -> [TaskItem] {
        let end = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        return open.filter { !$0.isDone && !$0.isSomeday && !$0.isWaitingOn && ($0.dueDate.map { $0 < end } ?? false) }
    }

    static func load(_ open: [TaskItem]) -> Load {
        let t = todays(open)
        let minutes = t.reduce(0) { $0 + max(5, ADHDCoach.calibratedMinutes($1)) }
        let free = CalendarService.shared.freeSlots(minMinutes: 15, from: Date(), until: 19)
            .reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
        return Load(tasks: t, minutes: minutes, capacity: max(60, Int(free * Replanner.energyShare)))
    }

    /// The few worth keeping today: fixed times first (meetings, appointments), then pinned, then the most important
    /// and the ones that keep slipping. Everything else is flexible.
    static func keepers(_ tasks: [TaskItem], count: Int) -> [TaskItem] {
        // Only flexible (untimed) tasks are candidates: timed ones stay where they are regardless.
        let flexible = tasks.filter { !$0.hasDueTime }.sorted { a, b in
            func score(_ t: TaskItem) -> Int { (t.isPinned ? 100 : 0) + t.priority.rawValue * 10 + min(t.timesRescheduled, 5) * 2 + (t.dueDate.map { $0 < Calendar.current.startOfDay(for: Date()) } == true ? 1 : 0) }
            return score(a) > score(b)
        }
        return Array(flexible.prefix(count))
    }

    struct Moved: Codable { var id: UUID; var due: Date? }
    static let undoKey = "dayload.undo"

    /// Keeps `keep` today and spreads the rest over the next days, a few per day, most important first.
    /// Returns how many moved; the old dates are saved so it can be undone.
    @discardableResult
    static func lighten(_ open: [TaskItem], keep: [TaskItem], ctx: ModelContext) -> Int {
        let keepIds = Set(keep.map(\.id))
        // Timed tasks keep their time and their day; routines' and lists' repeating steps stay too.
        let move = todays(open).filter { !keepIds.contains($0.id) && !$0.hasDueTime && $0.recurrence == nil }
            .sorted { ($0.priority.rawValue, -$0.timesRescheduled) > ($1.priority.rawValue, -$1.timesRescheduled) }
        guard !move.isEmpty else { return 0 }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        // What's already on each coming day, so nothing lands on a day that's already full.
        var perDay: [Date: Int] = [:]
        for t in open where !t.isDone { if let d = t.dueDate, d >= today.addingTimeInterval(86_400) { perDay[cal.startOfDay(for: d), default: 0] += 1 } }
        let cap = max(3, TaskGoals.daily)
        var undo: [Moved] = []
        var day = today
        for t in move {
            repeat { day = cal.date(byAdding: .day, value: 1, to: day)! } while (perDay[day] ?? 0) >= cap && day < today.addingTimeInterval(30 * 86_400)
            undo.append(Moved(id: t.id, due: t.dueDate))
            t.dueDate = day
            t.scheduledBlockStart = nil
            t.timesRescheduled += 1
            t.updatedAt = Date()
            perDay[day, default: 0] += 1
            if (perDay[day] ?? 0) < cap { day = cal.date(byAdding: .day, value: -1, to: day)! }   // fill this day before moving on
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(undo), forKey: undoKey)
        try? ctx.save()
        Haptics.success()
        return move.count
    }

    static func undo(ctx: ModelContext) {
        guard let d = UserDefaults.standard.data(forKey: undoKey), let moved = try? JSONDecoder().decode([Moved].self, from: d) else { return }
        let all = (try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? []
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for m in moved { if let t = byId[m.id] { t.dueDate = m.due; t.timesRescheduled = max(0, t.timesRescheduled - 1); t.updatedAt = Date() } }
        UserDefaults.standard.removeObject(forKey: undoKey)
        try? ctx.save()
    }
}

/// Sick, recovering, or just running on empty: a gentler Keel until you end it.
enum RestMode {
    static let untilKey = "rest.until", daysKey = "rest.days", reasonKey = "rest.reason"

    enum Reason: String, CaseIterable, Identifiable {
        case sick, tired, overwhelmed, period, travel
        var id: String { rawValue }
        var label: String {
            switch self {
            case .sick: "I'm sick"; case .tired: "Running on empty"; case .overwhelmed: "Too much going on"
            case .period: "Rough cycle day"; case .travel: "Travelling"
            }
        }
        var icon: String {
            switch self {
            case .sick: "thermometer.medium"; case .tired: "battery.25"; case .overwhelmed: "cloud.rain"
            case .period: "drop.circle"; case .travel: "airplane"
            }
        }
    }

    static var until: Date? {
        let t = UserDefaults.standard.double(forKey: untilKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
    static var isOn: Bool { (until ?? .distantPast) > Date() }
    static var reason: Reason { Reason(rawValue: UserDefaults.standard.string(forKey: reasonKey) ?? "") ?? .tired }

    /// Days you rested (kept so habit streaks can skip over them, now and later).
    static var restDays: Set<Date> {
        let raw = UserDefaults.standard.array(forKey: daysKey) as? [Double] ?? []
        return Set(raw.map { Date(timeIntervalSince1970: $0) })
    }

    @MainActor static func start(days: Int, reason: Reason) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: max(1, days), to: today)!
        UserDefaults.standard.set(end.timeIntervalSince1970, forKey: untilKey)
        UserDefaults.standard.set(reason.rawValue, forKey: reasonKey)
        var set = restDays
        for i in 0..<max(1, days) { set.insert(cal.date(byAdding: .day, value: i, to: today)!) }
        UserDefaults.standard.set(set.filter { $0 > today.addingTimeInterval(-400 * 86_400) }.map(\.timeIntervalSince1970), forKey: daysKey)
        HabitEngine.schedule(ctx: KeelStore.container.mainContext)       // habit nudges pause
        Haptics.success()
    }

    @MainActor static func end() {
        UserDefaults.standard.removeObject(forKey: untilKey)
        HabitEngine.schedule(ctx: KeelStore.container.mainContext)       // and come back
        // Today still counts as a rest day for habits: you rested for at least part of it.
    }

    /// Rest days strictly between two days (habit streaks skip over them instead of spending grace days).
    static func restDaysBetween(_ a: Date, _ b: Date) -> Int {
        let cal = Calendar.current
        let lo = cal.startOfDay(for: min(a, b)), hi = cal.startOfDay(for: max(a, b))
        return restDays.filter { $0 > lo && $0 < hi }.count
    }

    static var bannerText: String {
        let u = until ?? Date()
        let when = Calendar.current.isDateInTomorrow(u) ? "tomorrow" : u.formatted(.dateTime.weekday(.wide))
        switch reason {
        case .sick: return "Rest mode until \(when). Habits are paused without breaking, today's plan is light. Fluids, rest, and nothing to catch up on."
        case .travel: return "Travel mode until \(when). Habits are paused without breaking, and the plan stays light."
        default: return "Rest mode until \(when). Habits are paused without breaking, today's plan is light, and nothing is overdue in a way that matters."
        }
    }
}

/// What you did, said kindly: never a "0-day streak".
@MainActor
enum KindProgress {
    /// "3 done today", "11 this week", "Best week this month", or a fresh-start line.
    static func line(done: [TaskItem]) -> (text: String, icon: String) {
        let cal = Calendar.current
        let real = done.filter { !TaskMeta.isWontDo($0) }
        let today = real.filter { $0.completedAt.map(cal.isDateInToday) ?? false }.count
        let weekStart = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let week = real.filter { ($0.completedAt ?? .distantPast) >= weekStart }.count
        if RestMode.isOn { return (today > 0 ? "\(today) done while resting. That's plenty." : "Resting counts. Nothing to catch up on.", "leaf.fill") }
        if isBestWeek(real, week: week) && week >= 5 { return ("\(week) this week: your best week this month", "trophy.fill") }
        if today > 0 { return ("\(today) done today", "checkmark.seal.fill") }
        if week > 0 { return ("\(week) done this week", "chart.line.uptrend.xyaxis") }
        return ("Fresh start. One small thing counts.", "sunrise.fill")
    }

    static func isBestWeek(_ done: [TaskItem], week: Int) -> Bool {
        let cal = Calendar.current
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: Date())?.start else { return false }
        for back in 1...3 {
            guard let s = cal.date(byAdding: .weekOfYear, value: -back, to: thisWeek) else { continue }
            let e = s.addingTimeInterval(7 * 86_400)
            if done.filter({ ($0.completedAt ?? .distantPast) >= s && ($0.completedAt ?? .distantPast) < e }).count >= week { return false }
        }
        return true
    }

    /// Days with at least one thing done in the last `days` (a count, not a chain to break).
    static func activeDays(_ dates: [Date], days: Int = 30) -> Int {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: Date()))!
        return Set(dates.filter { $0 >= start }.map { cal.startOfDay(for: $0) }).count
    }
}

// MARK: - The card on Today

/// Rest mode's banner, or the overload guard when today holds more than a day can.
struct DayCheckCard: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @AppStorage(RestMode.untilKey) private var restUntil = 0.0
    @AppStorage("dayload.dismissed") private var dismissedDay = ""
    @State private var result: String?
    @State private var load: DayLoad.Load?          // worked out when tasks change, not on every redraw of Today
    @State private var choosing = false
    @State private var picking = false

    private var todayKey: String { LocalDay.string(Date()) }

    var body: some View {
        VStack(spacing: 0) { content }
            .task(id: open.count) { load = DayLoad.load(open) }     // calendar free time is read only when tasks change
    }

    @ViewBuilder private var content: some View {
        let _ = restUntil
        if RestMode.isOn {
            restBanner
        } else if let result {
            HStack {
                Label(result, systemImage: "checkmark.circle.fill").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
                Spacer()
                Button("Undo") { DayLoad.undo(ctx: ctx); self.result = nil; dismissedDay = "" }.font(DS.Font.caption.weight(.semibold))
            }
            .padding(DS.Space.m).background { PremiumSurface() }
        } else if dismissedDay != todayKey, let load, load.overloaded {
            overload(load)
        } else {
            Color.clear.frame(height: 0)
        }
    }

    private var restBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: RestMode.reason.icon).font(.title3).foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 8) {
                Text(RestMode.bannerText).font(DS.Font.body).foregroundStyle(DS.Palette.ink)
                Button("I'm feeling better") { RestMode.end(); restUntil = 0 }.buttonStyle(.bordered).font(DS.Font.caption.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.m)
        .background { PremiumSurface(tint: .teal) }
    }

    private func overload(_ load: DayLoad.Load) -> some View {
        let keep = DayLoad.keepers(load.tasks, count: load.capacity < 180 ? 3 : 5)
        let hours = Double(load.minutes) / 60, cap = Double(load.capacity) / 60
        return VStack(alignment: .leading, spacing: 10) {
            Label("The Captain", systemImage: "steeringwheel").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
            Text("Today holds \(load.units) things, about \(String(format: "%.0f", hours)) hours of work, and you have about \(String(format: "%.0f", max(1, cap))) good hours left. Your timed things and routines stay. Of the \(load.movable) flexible tasks, keep these \(keep.count) and I'll spread the rest over the coming days?")
                .font(DS.Font.body).foregroundStyle(DS.Palette.ink)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(keep) { t in
                    Label(t.title, systemImage: t.hasDueTime ? "clock" : (t.isPinned ? "pin.fill" : "circle"))
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.ink).lineLimit(1)
                }
            }
            HStack {
                Button("Keep these \(keep.count)") {
                    let n = DayLoad.lighten(open, keep: keep, ctx: ctx)
                    result = "Kept \(keep.count) for today. \(n) spread over the coming days."
                    dismissedDay = todayKey
                }
                .buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                Button("Not today") { dismissedDay = todayKey }.buttonStyle(.bordered)
                Spacer()
                Menu {
                    Button("Sick or worn out: rest mode", systemImage: "leaf") { choosing = true }
                    Button("Let me choose", systemImage: "hand.tap") { picking = true }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .accessibilityLabel("More options")
            }
            .font(DS.Font.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.m)
        .background { PremiumSurface(tint: DS.Palette.accent) }
        .sheet(isPresented: $choosing) { RestModeSheet() }
        .sheet(isPresented: $picking) { NavigationStack { TasksPlanTodayList() } }
    }
}

/// Pick the few to keep yourself; the rest spread over the coming days.
struct TasksPlanTodayList: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @State private var keep: Set<UUID> = []

    var body: some View {
        let today = DayLoad.todays(open).sorted { ($0.priority.rawValue, $0.isPinned ? 1 : 0) > ($1.priority.rawValue, $1.isPinned ? 1 : 0) }
        List {
            Section {
                ForEach(today) { t in
                    Button {
                        if keep.contains(t.id) { keep.remove(t.id) } else { keep.insert(t.id) }
                        Haptics.tap()
                    } label: {
                        HStack {
                            Image(systemName: keep.contains(t.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(keep.contains(t.id) ? DS.Palette.accent : DS.Palette.inkSoft)
                            Text(t.title).foregroundStyle(DS.Palette.ink)
                            Spacer()
                            if t.hasDueTime, let d = t.dueDate { Text(d.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                        }
                    }
                }
            } header: { Text("Tap the ones to keep today") } footer: {
                Text("\(keep.count) kept. Three to five is a good day. Everything else moves to the coming days, a few per day, most important first.")
            }
        }
        .navigationTitle("What stays today")
        .toolbar {
            Button("Done") {
                DayLoad.lighten(open, keep: today.filter { keep.contains($0.id) }, ctx: ctx)
                dismiss()
            }
            .disabled(keep.isEmpty)
        }
        .onAppear { if keep.isEmpty { keep = Set(DayLoad.keepers(today, count: 3).map(\.id)) } }
    }
}

/// Start rest mode: why, and for how long (a sheet from Today's card).
struct RestModeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            RestModeView(onStart: { dismiss() })
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Rest mode: start it (why, how long) or end it. Also in Today → ⊞ → Calm down.
struct RestModeView: View {
    var onStart: () -> Void = {}
    @AppStorage(RestMode.untilKey) private var restUntil = 0.0
    @State private var reason: RestMode.Reason = .sick
    @State private var days = 1

    var body: some View {
        let _ = restUntil
        Form {
            if RestMode.isOn {
                Section {
                    Label(RestMode.bannerText, systemImage: RestMode.reason.icon)
                    Button("I'm feeling better: end rest mode") { RestMode.end(); restUntil = 0 }
                }
            } else {
                Section {
                    Picker("Why", selection: $reason) { ForEach(RestMode.Reason.allCases) { Label($0.label, systemImage: $0.icon).tag($0) } }
                        .pickerStyle(.inline).labelsHidden()
                } header: { Text("What's going on?") }
                Section {
                    Stepper(days == 1 ? "Just today" : "\(days) days", value: $days, in: 1...14)
                    Button("Start rest mode", systemImage: "leaf.fill") {
                        RestMode.start(days: days, reason: reason)
                        restUntil = RestMode.until?.timeIntervalSince1970 ?? 0
                        onStart()
                    }
                } footer: {
                    Text("While you rest: habits pause without breaking their streaks, Today shows at most three things, the Captain plans a light day, and Keel stops nudging about habits.")
                }
            }
        }
        .navigationTitle("Rest mode")
        .navigationBarTitleDisplayMode(.inline)
    }
}
