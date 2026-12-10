import SwiftUI
import SwiftData
import FoundationModels
import UserNotifications

// MARK: - Weekly, monthly and yearly goals
//
// Goals for this week, this month and this year, each either done/not done or measurable ("Read 4 books": 1 of 4).
// A smaller goal can serve a bigger one (this week's "Write 2 chapters" under this year's "Finish the book"), and
// the Captain can break a year goal into this month's and this week's. When a period ends, what wasn't finished is
// offered to carry over; nothing is lost and nothing nags. A gentle reminder to set them: Sunday evening for the
// week, the 1st for the month, January 1 for the year.

enum GoalHorizon: String, CaseIterable, Identifiable {
    case day, week, month, year
    var id: String { rawValue }
    var title: String { switch self { case .day: "Today"; case .week: "This week"; case .month: "This month"; case .year: "This year" } }
    var short: String { switch self { case .day: "Day"; case .week: "Week"; case .month: "Month"; case .year: "Year" } }
    var component: Calendar.Component { switch self { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year } }
    /// "today", "this week"… for sentences.
    var span: String { switch self { case .day: "today"; case .week: "this week"; case .month: "this month"; case .year: "this year" } }

    /// The first day of the period that contains `date`.
    func start(of date: Date = Date()) -> Date {
        Calendar.current.dateInterval(of: component, for: date)?.start ?? Calendar.current.startOfDay(for: date)
    }
    func previousStart(_ date: Date = Date()) -> Date {
        Calendar.current.date(byAdding: component, value: -1, to: start(of: date)) ?? start(of: date)
    }
    func end(of date: Date = Date()) -> Date {
        Calendar.current.dateInterval(of: component, for: date)?.end ?? date
    }
    /// "Dec 1 – 7", "December", "2026".
    func label(_ date: Date = Date()) -> String {
        let s = start(of: date)
        switch self {
        case .day: return s.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .week:
            let last = end(of: date).addingTimeInterval(-1)
            let sameMonth = Calendar.current.isDate(s, equalTo: last, toGranularity: .month)
            return "\(s.formatted(.dateTime.month(.abbreviated).day())) – \(sameMonth ? last.formatted(.dateTime.day()) : last.formatted(.dateTime.month(.abbreviated).day()))"
        case .month: return s.formatted(.dateTime.month(.wide).year())
        case .year: return s.formatted(.dateTime.year())
        }
    }
}

@MainActor
enum PeriodGoals {
    static func isDone(_ g: Goal) -> Bool {
        if let t = g.target, t > 0 { return g.current >= t }
        return g.doneAt != nil
    }
    static func progress(_ g: Goal) -> Double {
        if let t = g.target, t > 0 { return min(1, g.current / t) }
        return g.doneAt == nil ? 0 : 1
    }
    static func progressText(_ g: Goal) -> String {
        if let t = g.target, t > 0 {
            let n = { (x: Double) in x == x.rounded() ? String(Int(x)) : String(format: "%.1f", x) }
            return "\(n(g.current)) of \(n(t))\(g.unit.map { " " + $0 } ?? "")"
        }
        return g.doneAt == nil ? "Not done yet" : "Done"
    }

    static func goals(_ all: [Goal], _ h: GoalHorizon, periodOf date: Date = Date()) -> [Goal] {
        let s = h.start(of: date)
        return all.filter { $0.horizon == h.rawValue && !$0.isArchived && ($0.periodStart.map { Calendar.current.isDate($0, inSameDayAs: s) } ?? false) }
    }

    /// Last period's goals that weren't finished (offered to carry over).
    static func unfinishedLast(_ all: [Goal], _ h: GoalHorizon) -> [Goal] {
        let prev = h.previousStart()
        return all.filter { $0.horizon == h.rawValue && !$0.isArchived && !isDone($0) && ($0.periodStart.map { Calendar.current.isDate($0, inSameDayAs: prev) } ?? false) }
    }

    static func make(_ title: String, _ h: GoalHorizon, target: Double?, unit: String?, area: LifeArea, parent: UUID?, ctx: ModelContext) -> Goal {
        let g = Goal(title: title, area: area)
        g.horizon = h.rawValue
        g.periodStart = h.start()
        g.target = target.flatMap { $0 > 0 ? $0 : nil }
        g.unit = unit.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        g.parentId = parent
        g.targetDate = h.end().addingTimeInterval(-1)
        g.emoji = h == .day ? "☀️" : h == .week ? "📅" : h == .month ? "🗓️" : "🏔️"
        ctx.insert(g)
        try? ctx.save()
        return g
    }

    /// Moves an unfinished goal into this period (keeping its progress), archiving nothing.
    static func carryOver(_ g: Goal, _ h: GoalHorizon, ctx: ModelContext) {
        g.periodStart = h.start()
        g.targetDate = h.end().addingTimeInterval(-1)
        try? ctx.save()
    }

    // MARK: The Captain breaks a bigger goal down

    @Generable
    struct Breakdown {
        @Guide(description: "One goal for this month that moves the bigger goal forward, short and concrete") var month: String
        @Guide(description: "One goal for this week toward this month's goal, small enough to finish this week") var week: String
        @Guide(description: "The number for this week's goal if it's countable (pages, workouts, dollars), else 0") var weekTarget: Int
        @Guide(description: "The unit for that number, like 'workouts', or empty") var weekUnit: String
    }

    /// "Finish the book this year" → this month: "Draft chapters 3 and 4", this week: "Write 2,000 words".
    static func breakDown(_ g: Goal, ctx: ModelContext) async -> (month: Goal?, week: Goal?) {
        var monthTitle = "", weekTitle = "", target = 0, unit = ""
        if case .available = SystemLanguageModel.default.availability {
            let s = LanguageModelSession(instructions: "You help someone with ADHD turn a big goal into a realistic goal for this month and one for this week. Be concrete and modest; this week's goal should feel doable.")
            if let out = try? await s.respond(to: "Bigger goal: \(g.title)" + (g.why.isEmpty ? "" : " (why: \(g.why))"), generating: Breakdown.self).content {
                monthTitle = out.month; weekTitle = out.week; target = out.weekTarget; unit = out.weekUnit
            }
        }
        if monthTitle.isEmpty { monthTitle = "Make clear progress on: \(g.title)" }
        if weekTitle.isEmpty { weekTitle = "Take the first step on: \(g.title)" }
        let m = goals((try? ctx.fetch(FetchDescriptor<Goal>())) ?? [], .month).first { $0.parentId == g.id }
            ?? make(monthTitle, .month, target: nil, unit: nil, area: g.area, parent: g.id, ctx: ctx)
        let w = make(weekTitle, .week, target: target > 0 ? Double(target) : nil, unit: unit, area: g.area, parent: m.id, ctx: ctx)
        return (m, w)
    }

    // MARK: Reminders to set them (once each: Sunday 6 PM, the 1st at 9 AM, January 1 at 10 AM)

    static let remindKey = "goals.period.remind"
    static var remindOn: Bool { UserDefaults.standard.object(forKey: remindKey) as? Bool ?? true }

    static func scheduleReminders() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["goals.week", "goals.month", "goals.year"])
        guard remindOn else { return }
        func add(_ id: String, _ title: String, _ body: String, _ comps: DateComponents) {
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default
            c.userInfo = ["deeplink": "com.keel.app://tool/goals"]
            center.addKeel(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)))
        }
        add("goals.week", "Set this week's goals", "Two or three things that would make this week a good one. Last week's unfinished ones can carry over.", DateComponents(hour: 18, minute: 0, weekday: 1))
        add("goals.month", "A new month: set its goals", "What would make this month count? Keel shows what's left from last month.", DateComponents(day: 1, hour: 9, minute: 0))
        add("goals.year", "A new year: set its goals", "Pick a theme and a few goals for the year. The Captain can break them into months and weeks.", DateComponents(month: 1, day: 1, hour: 10, minute: 0))
    }
}

// MARK: - Views

/// Goals → This week / This month / This year.
struct PeriodGoalsSection: View {
    let horizon: GoalHorizon
    let goals: [Goal]
    @Environment(\.modelContext) private var ctx
    @State private var adding = false

    var body: some View {
        let mine = PeriodGoals.goals(goals, horizon)
        let left = PeriodGoals.unfinishedLast(goals, horizon)
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(horizon.title).font(DS.Font.headline)
                    Text(horizon.label()).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
                let done = mine.filter(PeriodGoals.isDone).count
                if !mine.isEmpty { Text("\(done) of \(mine.count) done").font(DS.Font.caption).foregroundStyle(DS.Palette.calm) }
                Button { adding = true } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                    .accessibilityLabel("Add a goal for \(horizon.title.lowercased())")
            }
            if mine.isEmpty {
                Button { adding = true } label: {
                    Text(horizon == .day ? "One or two things that would make today a win. Keel can suggest them from your month goals." : horizon == .week ? "What would make this week a good one? Two or three is plenty." : horizon == .month ? "What would make this month count?" : "A few goals for the year. The Captain can break them into months and weeks.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(DS.Space.m)
                        .background(DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.chip))
                }
                .buttonStyle(.plain)
            }
            ForEach(mine) { g in PeriodGoalRow(goal: g, all: goals) }
            if !left.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Not finished last \(horizon.short.lowercased())").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                    ForEach(left) { g in
                        HStack {
                            Text(g.title).font(DS.Font.caption).lineLimit(1)
                            Spacer()
                            Button("Carry over") { withAnimation { PeriodGoals.carryOver(g, horizon, ctx: ctx) } }.font(.caption.weight(.semibold))
                            Button("Let go") { withAnimation { g.isArchived = true; try? ctx.save() } }.font(.caption).tint(DS.Palette.inkSoft)
                        }
                    }
                }
                .padding(DS.Space.m)
                .background(DS.Palette.warmth.opacity(0.08), in: .rect(cornerRadius: DS.Radius.chip))
            }
        }
        .sheet(isPresented: $adding) { NewPeriodGoalSheet(horizon: horizon, all: goals) }
    }
}

struct PeriodGoalRow: View {
    @Bindable var goal: Goal
    let all: [Goal]
    @Environment(\.modelContext) private var ctx
    @State private var breaking = false
    @State private var makingTasks = false
    @Query private var linked: [TaskItem]

    init(goal: Goal, all: [Goal]) {
        self.goal = goal
        self.all = all
        let id = goal.id
        _linked = Query(filter: #Predicate<TaskItem> { $0.goalId == id })
    }

    var body: some View {
        let done = PeriodGoals.isDone(goal)
        HStack(spacing: DS.Space.m) {
            if goal.target == nil {
                Button {
                    withAnimation(DS.spring) { goal.doneAt = goal.doneAt == nil ? Date() : nil }
                    try? ctx.save(); if goal.doneAt != nil { Haptics.milestone() }
                } label: { Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(done ? DS.Palette.calm : DS.Palette.inkSoft) }
                .buttonStyle(.plain).accessibilityLabel(done ? "Mark \(goal.title) not done" : "Mark \(goal.title) done")
            } else {
                ZStack {
                    TimeRing(progress: PeriodGoals.progress(goal), color: DS.Palette.calm, lineWidth: 4).frame(width: 34, height: 34)
                    if done { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(DS.Palette.calm) }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.title).font(DS.Font.body).strikethrough(done && goal.target == nil).foregroundStyle(DS.Palette.ink)
                HStack(spacing: 6) {
                    if goal.target != nil { Text(PeriodGoals.progressText(goal)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
                    if !linked.isEmpty {
                        Label("\(linked.filter(\.isDone).count) of \(linked.count) tasks", systemImage: "checklist")
                            .font(.caption2).foregroundStyle(linked.allSatisfy(\.isDone) ? DS.Palette.calm : DS.Palette.inkSoft)
                    }
                    if let due = goal.targetDate, !done {
                        let late = due < Calendar.current.startOfDay(for: Date())
                        Label(late ? "Was due \(due.formatted(.dateTime.month(.abbreviated).day()))" : "Due \(due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))",
                              systemImage: "calendar")
                            .font(.caption2).foregroundStyle(late ? DS.Palette.warmth : DS.Palette.inkSoft)
                    }
                    if let p = goal.parentId, let parent = all.first(where: { $0.id == p }) {
                        Label(parent.title, systemImage: "arrow.up.forward").font(.caption2).foregroundStyle(DS.Palette.accent).lineLimit(1)
                    }
                }
            }
            Spacer()
            if goal.target != nil {
                Button { goal.current += 1; try? ctx.save(); Haptics.tap(); if PeriodGoals.isDone(goal) { Haptics.milestone() } } label: {
                    Image(systemName: "plus.circle").font(.title2)
                }
                .buttonStyle(.plain).accessibilityLabel("Add one to \(goal.title)")
            }
        }
        .padding(DS.Space.m)
        .background { PremiumSurface() }
        .contextMenu {
            if goal.target != nil {
                Button("Take one off", systemImage: "minus.circle") { goal.current = max(0, goal.current - 1); try? ctx.save() }
                Button("Mark complete", systemImage: "checkmark.circle") { goal.current = goal.target ?? goal.current; try? ctx.save() }
            }
            if goal.horizon == GoalHorizon.year.rawValue {
                Button("Break into this month and week", systemImage: "steeringwheel") { Task { _ = await PeriodGoals.breakDown(goal, ctx: ctx) } }
            }
            Button("Make tasks…", systemImage: "checklist") { makingTasks = true }
            NavigationLink { LazyView(GoalDetailView(goal: goal)) } label: { Label("Details and tasks", systemImage: "info.circle") }
            Button("Remove", systemImage: "trash", role: .destructive) { goal.isArchived = true; try? ctx.save() }
        }
        .sheet(isPresented: $makingTasks) { GoalTasksSheet(goal: goal) }
        // Every task done and the goal isn't counted: offer to tick the goal itself.
        .overlay(alignment: .bottomTrailing) {
            if goal.target == nil && goal.doneAt == nil && !linked.isEmpty && linked.allSatisfy(\.isDone) {
                Button("All tasks done · tick it") {
                    withAnimation(DS.spring) { goal.doneAt = Date() }; try? ctx.save(); Haptics.milestone()
                }
                .font(.caption2.weight(.semibold)).buttonStyle(.borderedProminent).tint(DS.Palette.calm)
                .padding(6)
            }
        }
    }
}

struct NewPeriodGoalSheet: View {
    @State var horizon: GoalHorizon
    let all: [Goal]
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var measurable = false
    @State private var target = 3.0
    @State private var unit = ""
    @State private var area: LifeArea = .growth
    @State private var parent: UUID?
    @State private var breakDown = true
    @State private var hasDue = false
    @State private var due = Date()
    @State private var makeTasks = false
    @State private var steps = ""

    private var parents: [Goal] {
        all.filter { g in
            guard !g.isArchived else { return false }
            switch horizon {
            case .day: return g.horizon == GoalHorizon.week.rawValue || g.horizon == GoalHorizon.month.rawValue
            case .week: return g.horizon == GoalHorizon.month.rawValue || g.horizon == GoalHorizon.year.rawValue || g.horizon == nil
            case .month: return g.horizon == GoalHorizon.year.rawValue || g.horizon == nil
            case .year: return g.horizon == nil
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("For", selection: $horizon) { ForEach(GoalHorizon.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    HStack(alignment: .top) {
                        TextField(horizon == .day ? "e.g. Write the sermon outline" : horizon == .week ? "e.g. Work out 3 times" : horizon == .month ? "e.g. Pay off the credit card" : "e.g. Finish the book", text: $title, axis: .vertical)
                        KeelMicButton(text: $title, context: .task, separator: " ", size: 20)
                    }
                }
                Section {
                    Toggle("Count it", isOn: $measurable)
                    if measurable {
                        Stepper(value: $target, in: 1...10_000, step: target >= 100 ? 10 : 1) { Text("Target: \(Int(target))") }
                        TextField("Unit (times, books, miles, $)", text: $unit)
                    }
                } footer: { Text(measurable ? "Tap + on the goal each time you do one." : "A goal you tick off when it's done.") }
                Section {
                    Picker("Life area", selection: $area) { ForEach(LifeArea.allCases) { Label($0.title, systemImage: $0.icon).tag($0) } }
                    if !parents.isEmpty {
                        Picker("Serves", selection: $parent) {
                            Text("Nothing bigger").tag(UUID?.none)
                            ForEach(parents) { Text($0.title).tag(Optional($0.id)) }
                        }
                    }
                    if horizon == .year { Toggle("Let the Captain set this month's and this week's goals for it", isOn: $breakDown) }
                }
                Section {
                    Toggle("Due date", isOn: $hasDue)
                    if hasDue { DatePicker("Due", selection: $due, in: Date()..., displayedComponents: .date) }
                } footer: { Text(hasDue ? "Shown on the goal, and the goal's tasks are spread out to finish by then." : "Without one, it's due at the end of \(horizon == .day ? "the day" : horizon == .week ? "the week" : horizon == .month ? "the month" : "the year").") }
                Section {
                    Toggle("Make tasks for this goal", isOn: $makeTasks)
                    if makeTasks { GoalStepsEditor(steps: $steps, title: title, horizon: horizon) }
                } footer: { Text("Each step becomes a task linked to the goal, with due dates spread out to the goal's due date.") }
            }
            .onAppear { due = horizon.end().addingTimeInterval(-1) }           // the end of the week, month or year
            .onChange(of: horizon) { _, h in due = h.end().addingTimeInterval(-1) }
            .navigationTitle("New goal").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let g = PeriodGoals.make(title.trimmingCharacters(in: .whitespacesAndNewlines), horizon, target: measurable ? target : nil,
                                                 unit: measurable ? unit : nil, area: area, parent: parent, ctx: ctx)
                        if hasDue { g.targetDate = Calendar.current.startOfDay(for: due); try? ctx.save() }
                        if makeTasks { GoalTaskMaker.make(steps.split(whereSeparator: \.isNewline).map(String.init), for: g, ctx: ctx) }
                        if horizon == .year && breakDown { Task { _ = await PeriodGoals.breakDown(g, ctx: ctx) } }
                        Haptics.success(); dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Today: this week's goals at a glance, tick or +1 right there.
struct WeekGoalsCard: View {
    @Query(filter: #Predicate<Goal> { !$0.isArchived && $0.horizon != nil }) private var goals: [Goal]

    var body: some View {
        let week = PeriodGoals.goals(goals, .week)
        let today = PeriodGoals.goals(goals, .day)
        VStack(spacing: 8) {
            MonthPlanPrompt(all: goals)
            if !week.isEmpty || !today.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if !today.isEmpty {
                        HStack {
                            Label("Today's goals", systemImage: "sun.max").font(DS.Font.headline)
                            Spacer()
                            Text("\(today.filter(PeriodGoals.isDone).count) of \(today.count)").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
                        }
                        ForEach(today) { PeriodGoalRow(goal: $0, all: goals) }
                    }
                    if !week.isEmpty {
                        HStack {
                            Label("This week's goals", systemImage: "target").font(DS.Font.headline)
                            Spacer()
                            Text("\(week.filter(PeriodGoals.isDone).count) of \(week.count)").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
                        }
                        ForEach(week) { PeriodGoalRow(goal: $0, all: goals) }
                    }
                }
                .padding(DS.Space.m)
                .background { PremiumSurface(tint: DS.Palette.calm) }
            } else {
                Color.clear.frame(height: 0)
            }
        }
    }
}
