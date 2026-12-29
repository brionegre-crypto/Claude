import EventKit
import SwiftData
import SwiftUI

// Press and hold on Today (right-click on a Mac): the same menus wherever a task, an event, free time, a finished
// task, water or a card shows up. Anything that moves or hides something offers Undo.

// MARK: - What a menu opens

/// A menu closes before what it asked for opens, so the sheets live at the app's root, not on the row.
@MainActor @Observable final class HoldCenter {
    static let shared = HoldCenter()
    enum Sheet: Identifiable {
        case when(TaskItem, remind: Bool), event(EKEvent), prep(EKEvent), newEvent(Date)
        var id: String {
            switch self {
            case .when(let t, _): "when" + t.id.uuidString
            case .event(let e): "event" + e.calendarItemIdentifier
            case .prep(let e): "prep" + e.calendarItemIdentifier
            case .newEvent(let d): "new\(d.timeIntervalSince1970)"
            }
        }
    }
    enum Ask {
        case deleteEvent(EKEvent), deleteRepeat(TaskItem)
        var title: String {
            switch self {
            case .deleteEvent(let e): "Delete “\(e.title ?? "this event")”?"
            case .deleteRepeat(let t): "“\(t.title)” repeats"
            }
        }
    }
    var sheet: Sheet?
    var ask: Ask?
    var renaming: TaskItem?
}

struct HoldSheets: ViewModifier {
    @State private var center = HoldCenter.shared
    @State private var name = ""
    @Environment(\.modelContext) private var ctx

    func body(content: Content) -> some View {
        content
            .sheet(item: $center.sheet) { s in
                switch s {
                case .when(let t, let remind): HoldWhenSheet(task: t, remind: remind)
                case .event(let e): EventSheet(event: e) { close() }
                case .prep(let e): NavigationStack { MeetingPrepView(event: e).macClose() }
                case .newEvent(let d): EventEditor(event: nil, start: d) { close() }.ignoresSafeArea()
                }
            }
            .confirmationDialog(center.ask?.title ?? "", isPresented: Binding(get: { center.ask != nil }, set: { if !$0 { center.ask = nil } }),
                                titleVisibility: .visible, presenting: center.ask) { a in
                switch a {
                case .deleteEvent(let e): Button("Delete event", role: .destructive) { EventDo.delete(e) }
                case .deleteRepeat(let t):
                    Button("Skip just this time") { TaskActions.skip(t) }
                    Button("Delete it and every repeat", role: .destructive) { TaskActions.delete(t, ctx: ctx); try? ctx.save() }
                }
            } message: { a in
                switch a {
                case .deleteEvent(let e):
                    Text("It comes off your calendar everywhere, and this can't be undone." + (e.hasRecurrenceRules ? " Only this one goes; the others in the series stay." : "")
                         + (e.hasAttendees ? " The people invited may be told." : ""))
                case .deleteRepeat: Text("Deleting removes every repeat. It stays in Recently Deleted for 30 days.")
                }
            }
            .alert("Rename", isPresented: Binding(get: { center.renaming != nil }, set: { if !$0 { center.renaming = nil } }), presenting: center.renaming) { t in
                TextField("Task", text: $name)
                Button("Save") {
                    let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !new.isEmpty, new != t.title { TaskDo.app(ctx).edit(t, said: "Renamed") { t.title = new } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: center.renaming?.id) { _, _ in name = center.renaming?.title ?? "" }
    }
    private func close() { center.sheet = nil; CalendarService.shared.invalidateEvents(); NextSkip.shared.touch() }
}

/// Any day, and a time if you want one.
private struct HoldWhenSheet: View {
    let task: TaskItem
    let remind: Bool
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var timed = false
    @State private var alert = true

    var body: some View {
        NavigationStack {
            Form {
                Section(task.title) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        quick("Today", 0); quick("Tomorrow", 1)
                        quick("Weekend", Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: DayMath.weekend(after: Date())).day ?? 5)
                        quick("Next week", 7)
                        if task.recurrence == nil {
                            chip("No date") { TaskDo.app(ctx).edit(task, said: "No date") { task.dueDate = nil; task.alertOffsetMinutes = nil } }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    DatePicker("Day", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
                    Toggle("At a time", isOn: $timed.animation())
                    if timed {
                        DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                        Toggle("Remind me then", isOn: $alert)
                    }
                }
            }
            .navigationTitle("When?").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { TaskDo.app(ctx).set(task, to: date, timed: timed, alert: timed && alert, before: task.alertOffsetMinutes ?? 0); dismiss() }
                }
            }
            .onAppear {
                timed = task.hasDueTime
                date = max(task.dueDate ?? Date(), Calendar.current.startOfDay(for: Date()))
                if !timed { date = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date }
                alert = remind || !timed || task.alertOffsetMinutes != nil
                if remind {                                   // a reminder is about a time still to come
                    if !timed || date <= Date() { date = TaskDo.soon(60) ?? Date().addingTimeInterval(3_600) }
                    timed = true
                }
            }
        }
        .presentationDetents([.large])
    }

    /// One tap and it's moved, at the same time of day if it has one.
    private func quick(_ name: String, _ days: Int) -> some View {
        chip(name) { TaskDo.app(ctx).shift(task, toDaysFromNow: days) }
    }
    private func chip(_ name: String, _ go: @escaping () -> Void) -> some View {
        Button { go(); dismiss() } label: {
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44).background(DS.Palette.accent.opacity(0.12), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
    }
}

// MARK: - Tasks

extension TaskDo {
    /// For rows with nowhere of their own to open a task or a timer.
    static func app(_ ctx: ModelContext) -> TaskDo {
        TaskDo(ctx: ctx, start: { t in
            if let t { NowTimer.start(t, ctx: ctx); try? ctx.save() }
            AppRouter.shared.showFocus = true
        }, open: { AppRouter.shared.openTaskId = $0.id })
    }

    /// The next step still to do.
    static func step(_ t: TaskItem) -> MicroStep? { t.microSteps.first { !$0.done } }

    /// "In 1 hour", as a time today. Rounded up to 5 minutes; nothing past midnight.
    static func soon(_ minutes: Int, from now: Date = Date()) -> Date? {
        let s = (now.timeIntervalSinceReferenceDate + Double(minutes * 60)) / 300
        let d = Date(timeIntervalSinceReferenceDate: s.rounded(.up) * 300)
        return Calendar.current.isDate(d, inSameDayAs: now) ? d : nil
    }

    func set(_ t: TaskItem, to date: Date, timed: Bool, alert: Bool, before: Int = 0) {
        let day = Calendar.current.isDateInToday(date) ? "today" : date.formatted(.dateTime.weekday(.wide).month().day())
        let said = timed ? (alert ? "Reminding you " : "Set for ") + day + " at " + date.formatted(date: .omitted, time: .shortened) : "Moved to \(day)"
        edit(t, said: said) {
            t.isSomeday = false
            t.dueDate = timed ? date : Calendar.current.startOfDay(for: date)
            t.alertOffsetMinutes = alert ? before : nil
            if t.scheduledBlockStart != nil { CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false); t.scheduledBlockStart = nil }
        }
    }
    /// Another day, keeping its time of day and its reminder.
    func shift(_ t: TaskItem, toDaysFromNow days: Int) {
        let cal = Calendar.current
        var d = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date())) ?? Date()
        if t.hasDueTime, let old = t.dueDate {
            let c = cal.dateComponents([.hour, .minute], from: old)
            d = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: d) ?? d
        }
        set(t, to: d, timed: t.hasDueTime, alert: t.alertOffsetMinutes != nil, before: t.alertOffsetMinutes ?? 0)
    }
    func someday(_ t: TaskItem) { edit(t, said: "Parked for someday") { t.isSomeday = true; t.dueDate = nil } }

    func tickStep(_ t: TaskItem) {
        guard let s = TaskDo.step(t) else { return }
        edit(t, said: "Ticked “\(s.text)”") { if let i = t.microSteps.firstIndex(where: { $0.id == s.id }) { t.microSteps[i].done = true } }
    }

    /// Asks the AI for small steps (on this device unless you've connected one).
    func split(_ t: TaskItem) {
        UndoCenter.shared.notify("Splitting it into steps…", seconds: 20)
        Task { @MainActor in
            let steps = await AIRouter.shared.breakDown(t.title, minutesAvailable: ADHDCoach.minutes(t))
            guard !steps.isEmpty, t.modelContext != nil else { UndoCenter.shared.notify("Couldn't split it just now"); return }
            edit(t, said: "Split into \(steps.count) steps") { t.microSteps = steps }
        }
    }

    func delete(_ t: TaskItem) {
        if t.recurrence != nil { HoldCenter.shared.ask = .deleteRepeat(t); return }
        TaskActions.delete(t, ctx: ctx)
        try? ctx.save()
        changed()
    }

    func again(_ t: TaskItem) {
        let c = TaskItem(title: t.title, dueDate: TaskDo.tomorrowDate, priority: t.priority)
        c.notes = t.notes; c.listName = t.listName; c.tags = TaskMeta.visibleTags(t); c.estimatedMinutes = t.estimatedMinutes
        c.microSteps = t.microSteps.map { MicroStep(text: $0.text, minutes: $0.minutes) }
        c.projectId = t.projectId; c.goalId = t.goalId; c.energy = t.energy
        ctx.insert(c)
        try? CalendarService.shared.push(c)
        try? ctx.save()
        changed()
        Haptics.success()
        UndoCenter.shared.offer("Again tomorrow", undo: {
            TaskAlerts.cancel(c); CalendarService.shared.removeReminder(for: c); ctx.delete(c); try? ctx.save(); changed()
        })
    }
}

struct TaskMenu: View {
    let task: TaskItem
    let act: TaskDo

    var body: some View {
        let today = task.dueDate.map { Calendar.current.isDateInToday($0) } ?? false
        Section {
            Button { act.start(task) } label: { Label("Start, \(DayMath.length(ADHDCoach.minutes(task)))", systemImage: "play.fill") }
            Button { act.done(task) } label: { Label("Done", systemImage: "checkmark.circle") }
            if let s = TaskDo.step(task) { Button { act.tickStep(task) } label: { Label("Tick “\(s.text)”", systemImage: "checklist") } }
            Button { task.recurrence == nil ? act.later(task) : TaskActions.skip(task) } label: {
                Label(task.recurrence == nil ? "Not now" : "Skip this time", systemImage: "forward")
            }
        }
        Section {
            Menu { remind } label: { Label("Remind me today", systemImage: "bell") }
            Menu {
                if !today { Button { act.today(task) } label: { Label("Today", systemImage: "sun.max") } }
                Button { act.tomorrow(task) } label: { Label("Tomorrow", systemImage: "sunrise") }
                Button { act.weekend(task) } label: { Label("Weekend", systemImage: "calendar") }
                Button { act.move(task, to: Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) ?? Date(), said: "next week") } label: {
                    Label("Next week", systemImage: "calendar.badge.clock")
                }
                Button { act.someday(task) } label: { Label("Someday", systemImage: "moon.zzz") }
            } label: { Label("Move to", systemImage: "arrow.right.circle") }
            Button { HoldCenter.shared.sheet = .when(task, remind: false) } label: { Label("Change date…", systemImage: "calendar") }
            Menu { change } label: { Label("Change", systemImage: "slider.horizontal.3") }
        }
        Section {
            Button { act.open(task) } label: { Label("Open", systemImage: "arrow.up.right") }
            ShareLink(item: words) { Label("Share", systemImage: "square.and.arrow.up") }
            Button { act.letGo(task) } label: { Label("Let it go", systemImage: "leaf") }
            Button(role: .destructive) { act.delete(task) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    @ViewBuilder private var remind: some View {
        ForEach([(30, "In 30 minutes"), (60, "In 1 hour"), (120, "In 2 hours")], id: \.0) { m, name in
            if let d = TaskDo.soon(m) {
                Button("\(name), \(d.formatted(date: .omitted, time: .shortened))") { act.set(task, to: d, timed: true, alert: true) }
            }
        }
        if let six = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()), six > Date() {
            Button("This evening, \(six.formatted(date: .omitted, time: .shortened))") { act.set(task, to: six, timed: true, alert: true) }
        }
        Button { HoldCenter.shared.sheet = .when(task, remind: true) } label: { Label("Pick a time…", systemImage: "clock") }
    }

    @ViewBuilder private var change: some View {
        Button { HoldCenter.shared.renaming = task } label: { Label("Rename…", systemImage: "pencil") }
        Menu {
            ForEach(TaskDuration.presets, id: \.self) { m in
                Button { act.edit(task, said: TaskDuration.label(m)) { task.estimatedMinutes = m } } label: { tick(TaskDuration.label(m), task.estimatedMinutes == m) }
            }
        } label: { Label("How long", systemImage: "clock") }
        Menu {
            ForEach(TaskPriority.allCases.reversed(), id: \.self) { p in
                Button { act.edit(task, said: "Priority: \(p.label)") { task.priority = p } } label: { tick(p.label, task.priority == p) }
            }
        } label: { Label("Priority", systemImage: "flag") }
        Button { act.edit(task, said: task.isPinned ? "Unpinned" : "Pinned") { task.isPinned.toggle() } } label: {
            Label(task.isPinned ? "Unpin" : "Pin", systemImage: task.isPinned ? "pin.slash" : "pin")
        }
        if task.microSteps.isEmpty { Button { act.split(task) } label: { Label("Split into small steps", systemImage: "square.split.1x2") } }
        Button { TaskActions.duplicate(task, ctx: act.ctx); act.changed() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
    }
    @ViewBuilder private func tick(_ s: String, _ on: Bool) -> some View {
        if on { Label(s, systemImage: "checkmark") } else { Text(s) }
    }
    private var words: String { ([task.title] + task.microSteps.map { ($0.done ? "✓ " : "• ") + $0.text }).joined(separator: "\n") }
}

/// A calendar on each task: tap it to change the day or time.
struct DateButton: View {
    let task: TaskItem
    var tint: Color = DS.Palette.inkSoft
    var body: some View {
        Button { Haptics.tap(); HoldCenter.shared.sheet = .when(task, remind: false) } label: {
            Image(systemName: "calendar").font(.subheadline.weight(.medium)).foregroundStyle(tint)
                .frame(width: 34, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Change the date")
        .accessibilityLabel("Change the date of \(task.title)")
    }
}

struct DoneMenu: View {
    let task: TaskItem
    let act: TaskDo
    var body: some View {
        Button { act.undone(task) } label: { Label("Not done after all", systemImage: "arrow.uturn.backward") }
        if task.recurrence == nil { Button { act.again(task) } label: { Label("Do it again tomorrow", systemImage: "repeat") } }
        Button { act.open(task) } label: { Label("Open", systemImage: "arrow.up.right") }
        Button(role: .destructive) { act.delete(task) } label: { Label("Delete", systemImage: "trash") }
    }
}

/// Holding a task: a closer look at it, with the menu underneath.
struct TaskHold: ViewModifier {
    let task: TaskItem
    var act: TaskDo?
    @Environment(\.modelContext) private var ctx
    func body(content: Content) -> some View {
        content.contextMenu { TaskMenu(task: task, act: act ?? .app(ctx)) } preview: { TaskPeek(task: task) }
    }
}

private struct TaskPeek: View {
    let task: TaskItem
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(task.title).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(4)
            Text(facts).font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            ForEach(task.microSteps.prefix(5)) { s in
                Label { Text(s.text).strikethrough(s.done).lineLimit(1) } icon: { Image(systemName: s.done ? "checkmark.circle.fill" : "circle") }
                    .font(.subheadline).foregroundStyle(s.done ? DS.Palette.inkSoft : DS.Palette.ink)
            }
            if task.microSteps.count > 5 { Text("and \(task.microSteps.count - 5) more steps").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
            if !task.notes.isEmpty { Text(task.notes).font(.subheadline).foregroundStyle(DS.Palette.inkSoft).lineLimit(4) }
        }
        .padding(18).frame(width: 320, alignment: .leading).background(DS.Palette.elevated)
    }
    private var facts: String {
        var out = [DayMath.length(ADHDCoach.minutes(task))]
        if let d = task.dueDate {
            let day = Calendar.current.isDateInToday(d) ? "Today" : d.formatted(.dateTime.weekday(.wide).month().day())
            out.insert(task.hasDueTime ? "\(day), \(d.formatted(date: .omitted, time: .shortened))" : day, at: 0)
        }
        if task.listName != "Inbox" { out.append(task.listName) }
        if task.recurrence != nil { out.append("Repeats") }
        return out.joined(separator: " · ")
    }
}

// MARK: - Events

@MainActor enum EventDo {
    /// The exact occurrence on screen. (Asking the calendar by id alone gives a repeating event's first one.)
    static func find(_ e: HomeDay.Entry) -> EKEvent? {
        guard e.task == nil, let at = e.time, e.id.count > 2 else { return nil }
        let day = Calendar.current.startOfDay(for: at)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? at
        return CalendarService.shared.events(from: day, to: end).first { $0.eventIdentifier == String(e.id.dropFirst(2)) && $0.startDate == at }
    }
    /// Only your own events move with one tap: moving one with guests sends them all an update.
    static func canMove(_ e: EKEvent) -> Bool { e.calendar?.allowsContentModifications == true && !e.hasAttendees }

    static func move(_ e: EKEvent, by seconds: TimeInterval) { move(e, to: e.startDate.addingTimeInterval(seconds)) }
    static func tomorrow(_ e: EKEvent) { if let d = Calendar.current.date(byAdding: .day, value: 1, to: e.startDate) { move(e, to: d) } }
    private static func move(_ e: EKEvent, to d: Date) {
        let old = e.startDate ?? d
        do {
            try CalendarService.shared.move(e, to: d)
            NextSkip.shared.touch()
            Haptics.success()
            let when = (Calendar.current.isDateInToday(d) ? "" : d.formatted(.dateTime.weekday(.wide)) + ", ") + d.formatted(date: .omitted, time: .shortened)
            UndoCenter.shared.offer("Moved to \(when)", undo: { try? CalendarService.shared.move(e, to: old); NextSkip.shared.touch() })
        } catch { UndoCenter.shared.notify("That event couldn't be moved") }
    }
    static func delete(_ e: EKEvent) {
        do {
            try CalendarService.shared.delete(e)
            NextSkip.shared.touch()
            Haptics.success()
            UndoCenter.shared.notify("Event deleted")
        } catch { UndoCenter.shared.notify("That event couldn't be deleted") }
    }
    static func prepare(_ e: EKEvent, ctx: ModelContext) {
        let t = TaskItem(title: "Get ready for \(e.title ?? "the event")", dueDate: Calendar.current.startOfDay(for: Date()))
        t.estimatedMinutes = 15
        ctx.insert(t)
        try? CalendarService.shared.push(t)
        try? ctx.save()
        Haptics.success()
        UndoCenter.shared.offer("Added to today", undo: { CalendarService.shared.removeReminder(for: t); ctx.delete(t); try? ctx.save() })
    }
    static func place(_ e: EKEvent) -> String? {
        guard let l = e.location?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty, !l.lowercased().contains("http") else { return nil }
        return l
    }
}

struct EventMenu: View {
    let event: EKEvent
    @Environment(\.modelContext) private var ctx
    @Environment(\.openURL) private var openURL

    var body: some View {
        let e = event
        Section {
            if let link = MeetingLink.find(e) { Button { openURL(link) } label: { Label("Join \(MeetingLink.service(link) ?? "")", systemImage: "video") } }
            if let p = EventDo.place(e) {
                Button {
                    var c = URLComponents(string: "maps://")!
                    c.queryItems = [URLQueryItem(name: "q", value: p.replacingOccurrences(of: "\n", with: ", "))]
                    if let u = c.url { openURL(u) }
                } label: { Label("Directions", systemImage: "map") }
            }
            Button { HoldCenter.shared.sheet = .event(e) } label: { Label("Open", systemImage: "arrow.up.right") }
            if e.hasAttendees { Button { HoldCenter.shared.sheet = .prep(e) } label: { Label("Prepare for it", systemImage: "doc.text.magnifyingglass") } }
        }
        Section {
            if e.hasAttendees || MeetingLink.find(e) != nil {
                Button { AppRouter.shared.showRecorder = true } label: { Label("Record meeting notes", systemImage: "mic") }
            }
            if e.startDate.timeIntervalSinceNow < 3 * 3_600 {
                Button {
                    AppRouter.shared.textDraft = TextDraft(body: AppleMessages.runningLate(e.title, start: e.startDate, minutes: 10), context: "Running late to \(e.title ?? "an event")")
                } label: { Label("Text “running late”…", systemImage: "message") }
            }
            Button { EventDo.prepare(e, ctx: ctx) } label: { Label("Add a “get ready” task", systemImage: "checklist") }
        }
        Section {
            if EventDo.canMove(e) {
                Menu {
                    Button("15 minutes later") { EventDo.move(e, by: 900) }
                    Button("30 minutes later") { EventDo.move(e, by: 1_800) }
                    Button("1 hour later") { EventDo.move(e, by: 3_600) }
                    Button("Tomorrow, same time") { EventDo.tomorrow(e) }
                } label: { Label("Move it", systemImage: "arrow.right.circle") }
            }
            Button { AppRouter.shared.tab = .calendar } label: { Label("Show in calendar", systemImage: "calendar") }
            if e.calendar?.allowsContentModifications == true {
                Button(role: .destructive) { HoldCenter.shared.ask = .deleteEvent(e) } label: { Label("Delete…", systemImage: "trash") }
            }
        }
    }
}

struct EventHold: ViewModifier {
    let entry: HomeDay.Entry
    func body(content: Content) -> some View {
        if let e = EventDo.find(entry) { content.modifier(CalendarEventHold(event: e)) } else { content }
    }
}
struct CalendarEventHold: ViewModifier {
    let event: EKEvent
    func body(content: Content) -> some View { content.contextMenu { EventMenu(event: event) } preview: { EventPeek(event: event) } }
}
private struct EventPeek: View {
    let event: EKEvent
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(event.title ?? "Event").font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(4)
            Text("\(event.startDate.formatted(date: .omitted, time: .shortened)) to \(event.endDate.formatted(date: .omitted, time: .shortened))").font(.subheadline)
            if let p = EventDo.place(event) { Label(p, systemImage: "mappin").font(.subheadline).lineLimit(2) }
            let who = (event.attendees ?? []).compactMap(\.name)
            if !who.isEmpty { Label(who.prefix(4).joined(separator: ", ") + (who.count > 4 ? " and \(who.count - 4) more" : ""), systemImage: "person.2").font(.subheadline).lineLimit(2) }
            if let c = event.calendar?.title { Label(c, systemImage: "calendar").font(.subheadline) }
        }
        .foregroundStyle(DS.Palette.inkSoft)
        .padding(18).frame(width: 320, alignment: .leading).background(DS.Palette.elevated)
    }
}

/// Whatever a line on Today is: a task's menu or an event's.
struct EntryHold: ViewModifier {
    let entry: HomeDay.Entry
    var act: TaskDo?
    func body(content: Content) -> some View {
        if let t = entry.task { content.modifier(TaskHold(task: t, act: act)) } else { content.modifier(EventHold(entry: entry)) }
    }
}
struct LineHold: ViewModifier {
    let item: LineItem?
    let act: TaskDo?
    func body(content: Content) -> some View {
        switch item?.kind {
        case .task(let t): content.modifier(TaskHold(task: t, act: act))
        case .event(let e): content.modifier(EventHold(entry: e))
        case .routine(let r): content.modifier(RoutineLongPress(routine: r))
        case nil: content
        }
    }
}

// MARK: - Free time, water, energy

struct GapMenu: View {
    let gap: DaySpan
    let fits: [TaskItem]
    let act: TaskDo
    var body: some View {
        let list = fits.filter { ADHDCoach.minutes($0) <= gap.end - gap.start }.prefix(8)
        Section(list.isEmpty ? "No open task fits here" : "Put here") {
            ForEach(Array(list)) { t in
                Button("\(t.title), \(DayMath.length(ADHDCoach.minutes(t)))") { act.place(t, at: gap.start) }
            }
        }
        Section {
            Button { HoldCenter.shared.sheet = .newEvent(ChartDay.date(Date(), gap.start)) } label: { Label("New event at \(DayLine.clock(gap.start))", systemImage: "calendar.badge.plus") }
            Button { AppRouter.shared.showCapture = true } label: { Label("New task or note", systemImage: "plus") }
            Button { act.start(nil) } label: { Label("Focus", systemImage: "timer") }
        }
    }
}

struct WaterMenu: View {
    let changed: () -> Void
    var body: some View {
        ForEach(Drinks.waterSizes, id: \.ml) { s in Button { Drinks.addWater(ml: s.ml); changed() } label: { Label(s.label, systemImage: "drop") } }
        Divider()
        if !Drinks.today.isEmpty { Button { Drinks.undoLast(); changed() } label: { Label("Take back the last drink", systemImage: "arrow.uturn.backward") } }
        Button { AppRouter.shared.openTool = ToolRoute(id: "drinks") } label: { Label("All drinks", systemImage: "list.bullet") }
    }
}

struct EnergyMenu: View {
    @AppStorage("energy") private var raw = EnergyLevel.medium.rawValue
    @AppStorage("energy.day") private var day = ""
    var body: some View {
        Section("How's your energy? Keel's next pick follows it.") {
            ForEach(EnergyLevel.allCases) { l in
                Button { raw = l.rawValue; day = LocalDay.string(Date()); NextSkip.shared.touch(); Haptics.tap() } label: { Label(l.label, systemImage: raw == l.rawValue ? "checkmark" : l.icon) }
            }
        }
    }
}

// MARK: - Cards

/// Moves a card past its neighbour on screen. Cards with nothing to say today are stepped over, not swapped with.
enum HoldOrder {
    static func moved(_ all: [String], _ id: String, by step: Int, among shown: [String]) -> [String]? {
        guard let s = shown.firstIndex(of: id), shown.indices.contains(s + step), let from = all.firstIndex(of: id) else { return nil }
        var out = all
        out.remove(at: from)
        guard let to = out.firstIndex(of: shown[s + step]) else { return nil }
        out.insert(id, at: step > 0 ? to + 1 : to)
        return out
    }
}

struct CardMenu: View {
    let title: String
    var up: (() -> Void)?
    var down: (() -> Void)?
    var hide: (() -> Void)?
    var look: (() -> Void)?
    var edit: (() -> Void)?
    var body: some View {
        Section(title) {
            if let up { Button(action: up) { Label("Move up", systemImage: "arrow.up") } }
            if let down { Button(action: down) { Label("Move down", systemImage: "arrow.down") } }
            if let look { Button(action: look) { Label("Change how it looks…", systemImage: "paintpalette") } }
            if let edit { Button(action: edit) { Label("Edit page", systemImage: "slider.horizontal.3") } }
            if let hide { Button(action: hide) { Label("Hide this card", systemImage: "eye.slash") } }
        }
    }
}

private struct InCardStackKey: EnvironmentKey { static let defaultValue = false }
private struct BlockMenuKey: EnvironmentKey { static let defaultValue: (() -> AnyView)? = nil }
extension EnvironmentValues {
    /// A block's own menu, for blocks that draw their own heading.
    var blockMenu: (() -> AnyView)? {
        get { self[BlockMenuKey.self] }
        set { self[BlockMenuKey.self] = newValue }
    }
    /// Set by "Your Today cards", so a card knows whose list it's in.
    var inCardStack: Bool {
        get { self[InCardStackKey.self] }
        set { self[InCardStackKey.self] = newValue }
    }
}

/// A card inside "Your Today cards".
struct StackCardHold: ViewModifier {
    let module: HomeModule?
    @Environment(\.inCardStack) private var inStack
    @AppStorage(HomeModules.key) private var raw = ""

    func body(content: Content) -> some View {
        if inStack, let m = module {
            let list = HomeModules.current(raw)
            content.contextMenu {
                CardMenu(title: m.title, up: list.first == m ? nil : { shift(m, -1) }, down: list.last == m ? nil : { shift(m, 1) },
                         hide: list.count < 2 ? nil : { save(list.filter { $0 != m }, "Card hidden") })
            }
        } else { content }
    }
    private func shift(_ m: HomeModule, _ by: Int) {
        let ids = HomeModules.current(raw).map(\.rawValue)
        if let new = HoldOrder.moved(ids, m.rawValue, by: by, among: ids) { save(new.compactMap(HomeModule.init(rawValue:)), "Card moved") }
    }
    private func save(_ list: [HomeModule], _ said: String) {
        let old = raw
        withAnimation(DS.spring) { raw = list.map(\.rawValue).joined(separator: ",") }
        Haptics.tap()
        UndoCenter.shared.offer(said, undo: { withAnimation(DS.spring) { raw = old } })
    }
}
