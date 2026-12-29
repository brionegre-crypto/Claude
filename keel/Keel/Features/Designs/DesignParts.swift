import SwiftUI
import SwiftData

// The pieces every design's blocks are made from: what you can do to a task, a task row, buttons, and today's line.

/// What the blocks can do to a task. Everything that moves or hides one offers Undo.
@MainActor struct TaskDo {
    let ctx: ModelContext
    let start: (TaskItem?) -> Void
    let open: (TaskItem) -> Void
    var changed: () -> Void = {}

    private func save(_ t: TaskItem) {
        t.updatedAt = Date()
        try? ctx.save()
        changed()
    }

    func done(_ t: TaskItem) {
        let rolled = TaskActions.setDone(t, true)
        try? ctx.save()
        changed()
        Haptics.success()
        if let rolled { UndoCenter.shared.notify("Repeats. Next: \(rolled.formatted(.relative(presentation: .named)))") }
    }
    func undone(_ t: TaskItem) { _ = TaskActions.setDone(t, false); try? ctx.save(); changed(); Haptics.tap() }

    func move(_ t: TaskItem, to day: Date, said: String) {
        let old = t.dueDate, parked = t.isSomeday, times = t.timesRescheduled
        t.isSomeday = false
        TaskActions.reschedule(t, to: day)
        save(t)
        Haptics.tap()
        UndoCenter.shared.offer("Moved to \(said)", undo: { putBack(t, old, parked, times) })
    }
    private func putBack(_ t: TaskItem, _ old: Date?, _ parked: Bool, _ times: Int) {
        if let old { TaskActions.reschedule(t, to: old) } else { t.dueDate = nil; TaskAlerts.schedule(t) }
        t.isSomeday = parked
        t.timesRescheduled = times
        save(t)
    }

    func today(_ t: TaskItem) { move(t, to: Calendar.current.startOfDay(for: Date()), said: "today") }
    func tomorrow(_ t: TaskItem) { move(t, to: TaskDo.tomorrowDate, said: "tomorrow") }
    func weekend(_ t: TaskItem) { move(t, to: DayMath.weekend(after: Date()), said: "the weekend") }
    static var tomorrowDate: Date { Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date() }

    /// Any change to a task, with an Undo that puts back everything a menu can change.
    func edit(_ t: TaskItem, said: String, _ change: () -> Void) {
        let title = t.title, due = t.dueDate, parked = t.isSomeday, times = t.timesRescheduled, alert = t.alertOffsetMinutes
        let priority = t.priority, length = t.estimatedMinutes, pinned = t.isPinned, steps = t.microSteps, block = t.scheduledBlockStart
        change()
        settle(t)
        Haptics.tap()
        UndoCenter.shared.offer(said, undo: {
            guard t.modelContext != nil else { return }
            t.title = title; t.isSomeday = parked; t.timesRescheduled = times; t.alertOffsetMinutes = alert
            t.priority = priority; t.estimatedMinutes = length; t.isPinned = pinned; t.microSteps = steps
            if block != t.scheduledBlockStart { restore(t, due: due, block: block) } else { t.dueDate = due; settle(t) }
        })
    }

    /// Several at once, with one Undo.
    func allTomorrow(_ list: [TaskItem]) {
        let before = list.map { ($0, $0.dueDate, $0.isSomeday, $0.timesRescheduled) }
        for t in list { TaskActions.reschedule(t, to: TaskDo.tomorrowDate); t.updatedAt = Date() }
        try? ctx.save()
        changed()
        Haptics.success()
        UndoCenter.shared.offer("Moved \(list.count) to tomorrow", undo: { for b in before { putBack(b.0, b.1, b.2, b.3) } })
    }

    func letGo(_ t: TaskItem) {
        TaskMeta.setWontDo(t, true)
        save(t)
        Haptics.tap()
        UndoCenter.shared.offer("Let go", undo: { TaskMeta.setWontDo(t, false); TaskAlerts.schedule(t); save(t) })
    }

    /// Not now: the next one is offered instead, and this one stays on today.
    func later(_ t: TaskItem) { NextSkip.shared.add(t.id); changed(); Haptics.tap() }

    /// Puts a task at a time, today or on another day. It lands on your calendar too when Keel may write there.
    func place(_ t: TaskItem, at minute: Int, on day: Date = Date()) {
        let start = ChartDay.date(day, minute)
        let back = put(t, at: start)
        Haptics.success()
        let said = start.formatted(date: .omitted, time: .shortened) + (Calendar.current.isDateInToday(day) ? "" : ", " + start.formatted(.dateTime.weekday(.wide)))
        UndoCenter.shared.offer("\(t.title) at \(said)", undo: back)
    }

    /// Several at once, with one Undo.
    func placeAll(_ list: [(task: TaskItem, minute: Int, day: Date)]) {
        let back = list.map { put($0.task, at: ChartDay.date($0.day, $0.minute)) }
        guard !back.isEmpty else { return }
        Haptics.success()
        UndoCenter.shared.offer(back.count == 1 ? "Added 1 task" : "Added \(back.count) tasks", undo: { for b in back { b() } })
    }

    /// Takes a task's time away: it keeps its day and goes back to waiting for one.
    func unplace(_ t: TaskItem) {
        let due = t.dueDate, block = t.scheduledBlockStart
        CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false)
        t.scheduledBlockStart = nil
        if t.hasDueTime, let due { t.dueDate = Calendar.current.startOfDay(for: due) }
        settle(t)
        Haptics.tap()
        UndoCenter.shared.offer("\(t.title) has no time now", undo: { restore(t, due: due, block: block) })
    }

    /// Moves it, and hands back what puts it back.
    private func put(_ t: TaskItem, at start: Date) -> () -> Void {
        let due = t.dueDate, block = t.scheduledBlockStart, parked = t.isSomeday, times = t.timesRescheduled
        if due.map({ Calendar.current.isDate($0, inSameDayAs: start) }) != true { TaskActions.reschedule(t, to: Calendar.current.startOfDay(for: start)) }
        t.isSomeday = false
        do { try CalendarService.shared.timeBlock(t, start: start, minutes: max(10, ADHDCoach.minutes(t))) } catch { t.scheduledBlockStart = start }
        save(t)
        return {
            t.isSomeday = parked
            t.timesRescheduled = times
            restore(t, due: due, block: block)
        }
    }
    private func restore(_ t: TaskItem, due: Date?, block: Date?) {
        CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false)
        t.scheduledBlockStart = nil
        t.dueDate = due
        if let block { do { try CalendarService.shared.timeBlock(t, start: block, minutes: max(10, ADHDCoach.minutes(t))) } catch { t.scheduledBlockStart = block } }
        settle(t)
    }
    /// After its date changed by hand: Reminders and its alert follow.
    private func settle(_ t: TaskItem) {
        try? CalendarService.shared.push(t)
        TaskAlerts.schedule(t)
        save(t)
    }

    /// A task dragged from anywhere in Keel, by its id.
    func find(_ dropped: [String]) -> TaskItem? {
        guard let id = dropped.first.flatMap(UUID.init(uuidString:)) else { return nil }
        return try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
    }
}

// MARK: - Buttons and rows

struct DesignButton: View {
    let title: String
    var icon: String? = nil
    var strong = false
    let act: () -> Void
    @Environment(\.designLook) private var look

    var body: some View {
        Button(action: act) {
            HStack(spacing: 6) {
                if let icon, !look.noIcon { Image(systemName: icon) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(look.font(.subheadline, .semibold))
            .foregroundStyle(strong ? look.onAccent : look.ink)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(strong ? AnyShapeStyle(look.accent) : AnyShapeStyle(look.ink.opacity(0.08)), in: .rect(cornerRadius: look.design == .plainWords ? 10 : 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// What tapping and holding a task do, from the block's settings.
struct TaskTouch: ViewModifier {
    let task: TaskItem
    let act: TaskDo
    @Environment(\.designLook) private var look

    func body(content: Content) -> some View {
        let tappable = Button { run(look.tap) } label: { content.contentShape(Rectangle()) }.buttonStyle(.plain)
        if look.hold == "menu" {
            tappable.modifier(TaskHold(task: task, act: act))
        } else {
            tappable.highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in run(look.hold) })
        }
    }
    private func run(_ what: String) {
        switch what {
        case "start": act.start(task)
        case "done": act.done(task)
        case "tomorrow": act.tomorrow(task)
        default: act.open(task)
        }
    }
}

struct DoneCircle: View {
    let task: TaskItem
    let act: TaskDo
    @Environment(\.designLook) private var look
    var body: some View {
        Button { act.done(task) } label: {
            Image(systemName: "circle").font(.title3).foregroundStyle(look.soft).frame(width: 36, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Mark \(task.title) done")
    }
}

/// A task with its circle, title, one quiet line under it, and how long it takes.
struct DesignTaskRow: View {
    let task: TaskItem
    let act: TaskDo
    var bar: Double? = nil                   // Time left: how much of the longest one this is
    @Environment(\.designLook) private var look

    /// A row can redraw once more after its task is deleted; reading a deleted task stops the app.
    var body: some View { if task.modelContext != nil { row } }

    private var row: some View {
        HStack(spacing: 6) {
            DoneCircle(task: task, act: act)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(task.title).font(look.font(.body, .medium)).foregroundStyle(look.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(DayMath.length(ADHDCoach.minutes(task))).font(look.font(.footnote)).monospacedDigit().foregroundStyle(look.soft)
                }
                if let bar {
                    GeometryReader { g in
                        Capsule().fill(look.accent.opacity(0.8)).frame(width: max(8, g.size.width * CGFloat(bar)))
                    }
                    .frame(height: 6).accessibilityHidden(true)
                } else if let line = under {
                    Text(line).font(look.font(.footnote)).foregroundStyle(look.soft).lineLimit(1)
                }
            }
            .modifier(TaskTouch(task: task, act: act))
            DateButton(task: task, tint: look.soft)
        }
        .frame(minHeight: 48)
        .draggable(task.id.uuidString)
    }

    private var under: String? {
        if let s = task.microSteps.first(where: { !$0.done }) { return "First: \(s.text)" }
        if task.isWaitingOn { return nil }
        guard let d = task.dueDate, !Calendar.current.isDateInToday(d) || task.hasDueTime else { return nil }
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        return d.formatted(.dateTime.weekday(.wide).month().day())
    }
}

/// "Show 4 more" under a list.
struct DesignList: View {
    let tasks: [TaskItem]
    let act: TaskDo
    var limit = 6
    var bars = false
    var carded = true
    @Environment(\.designLook) private var look
    @State private var all = false

    var body: some View {
        let n = look.count ?? limit
        let longest = Double(max(1, tasks.map { ADHDCoach.minutes($0) }.max() ?? 1))
        let shown = all ? tasks : Array(tasks.prefix(n))
        let list = VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { t in
                DesignTaskRow(task: t, act: act, bar: bars ? Double(ADHDCoach.minutes(t)) / longest : nil).padding(.vertical, 3)
                if t.id != shown.last?.id && !bars { Rectangle().fill(look.line.opacity(0.6)).frame(height: 0.7).padding(.leading, 42) }
            }
            if tasks.count > n {
                Button { withAnimation(DS.spring) { all.toggle() } } label: {
                    Text(all ? "Show fewer" : "Show \(tasks.count - n) more").font(look.font(.footnote, .semibold)).foregroundStyle(look.soft)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        if carded && look.design == .clearDay {
            list.padding(.horizontal, 8).padding(.vertical, 4).background(look.card, in: .rect(cornerRadius: 20))
        } else { list }
    }
}

// MARK: - Today's line

/// One thing on today's line.
struct LineItem: Identifiable {
    enum Kind { case task(TaskItem), event(HomeDay.Entry), routine(Routine) }
    let id: String
    let title: String
    let start: Int
    let minutes: Int
    let kind: Kind
    var note: String?

    var color: DayKind {
        switch kind { case .task: .task; case .event: .event; case .routine: .personal }
    }
    var icon: String {
        switch kind { case .task: "checkmark.circle"; case .event: "calendar"; case .routine(let r): r.icon }
    }
}

/// Today from now to bedtime: what's on it, the free time between, and what has no time yet.
@MainActor struct DayLine {
    enum Row: Identifiable {
        case item(LineItem), gap(DaySpan)
        var id: String { switch self { case .item(let i): i.id; case .gap(let g): g.id } }
        var start: Int { switch self { case .item(let i): i.start; case .gap(let g): g.start } }
    }
    let now: Int
    let bed: Int
    let items: [LineItem]
    let gaps: [DaySpan]
    let anytime: [TaskItem]           // no time, or its time has gone by

    static var bedtime: Int { UserDefaults.standard.object(forKey: "voyage.bedtime") as? Int ?? 22 * 60 + 30 }

    static func minute(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
    static func clock(_ minute: Int) -> String {
        let d = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minute * 60))
        return d.formatted(date: .omitted, time: .shortened)
    }

    init(_ day: HomeDay, without skip: UUID? = nil) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: day.now)
        let nowMin = DayLine.minute(day.now)
        now = nowMin
        // After midnight bedtimes (00:30) count as the end of the day.
        let b = DayLine.bedtime
        bed = b < 12 * 60 ? 24 * 60 - 1 : b
        var list: [LineItem] = []
        var loose: [TaskItem] = []
        let openIDs = Set(day.waypoints.compactMap { $0.task?.id })

        for e in day.events {
            if let id = e.blockOf, openIDs.contains(id) { continue }          // shown as the task itself
            guard let s = e.time else { continue }
            let start = s < today ? 0 : DayLine.minute(s)
            let length = Int((e.end ?? s).timeIntervalSince(max(s, today)) / 60)
            var note = e.place
            if let l = e.leave, l > day.now { note = "Leave at \(l.formatted(date: .omitted, time: .shortened))" }
            list.append(LineItem(id: e.id, title: e.title, start: start, minutes: max(5, length), kind: .event(e), note: note))
        }
        for e in day.waypoints {
            guard let t = e.task, t.id != skip else { continue }
            let block = t.scheduledBlockStart.flatMap { cal.isDate($0, inSameDayAs: day.now) ? $0 : nil }
            let timed = t.hasDueTime ? t.dueDate.flatMap { $0 >= today ? $0 : nil } : nil
            let length = max(5, ADHDCoach.minutes(t))
            guard let at = block ?? timed, DayLine.minute(at) + length > nowMin else { loose.append(t); continue }
            let first = t.microSteps.first(where: { !$0.done })?.text
            list.append(LineItem(id: e.id, title: t.title, start: DayLine.minute(at), minutes: length, kind: .task(t), note: first.map { "First: \($0)" }))
        }
        let progress = RoutineProgress.shared
        for r in progress.todays {
            guard let s = r.startMinute, !progress.isComplete(r), !progress.activeSteps(r).isEmpty else { continue }
            let length = max(5, progress.minutesLeft(r))
            guard s + length > nowMin else { continue }
            let left = progress.remaining(r).count
            list.append(LineItem(id: "r:" + r.id.uuidString, title: r.name, start: s, minutes: length, kind: .routine(r), note: "\(left) \(left == 1 ? "step" : "steps") left"))
        }
        items = list.sorted { $0.start < $1.start }
        anytime = loose
        let from = nowMin + (5 - nowMin % 5) % 5
        gaps = DayMath.gaps(items.map { DaySpan(id: $0.id, start: $0.start, end: $0.start + $0.minutes) }, from: from, to: bed)
    }

    var rows: [Row] { (items.map(Row.item) + gaps.map(Row.gap)).sorted { $0.start < $1.start } }

    /// What's happening this minute, if something with a set time is.
    var current: LineItem? { items.first { $0.start <= now && $0.start + $0.minutes > now && $0.color == .event } }
    /// The next thing with a set time.
    var next: LineItem? { items.first { $0.start > now } }

    static func gapText(_ g: DaySpan) -> String {
        let n = g.end - g.start
        let lunch = g.start < 13 * 60 + 15 && g.end > 12 * 60 + 15 && min(g.end, 14 * 60) - max(g.start, 11 * 60 + 30) >= 30
        return n < 60 ? "\(n) min free\(lunch ? ". Lunch?" : "")" : "\(DayMath.length(n)) free\(lunch ? ". Lunch?" : "")"
    }
}
