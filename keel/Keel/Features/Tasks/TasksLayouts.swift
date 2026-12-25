import SwiftUI
import SwiftData

// Three designs that run through the whole app (Clear day is the default), ten more ways to see your tasks, and the original list. Each one works for real:
// ticking off, moving to tomorrow, parking for someday, starting a focus timer and opening a task all happen here.
// Tasks menu → Layout, or Customise → Tasks layout & sections.

enum TasksLayout: String, DesignOption {
    case clearDay, timeLeft, plainWords
    case original, frontPage, board, dayLine, matrix, oneThing, widgets, writtenUp, fastLane, harbour, shelves
    var id: String { rawValue }
    static let standard = TasksLayout.clearDay
    var design: KeelDesign? { KeelDesign(rawValue: rawValue) }
    var title: String {
        switch self {
        case .clearDay, .timeLeft, .plainWords: design?.title ?? ""
        case .original: "Original list"
        case .frontPage: "Front page"
        case .board: "Board"
        case .dayLine: "Day line"
        case .matrix: "Matrix"
        case .oneThing: "Just this one"
        case .widgets: "Widget board"
        case .writtenUp: "Written up"
        case .fastLane: "Fast lane"
        case .harbour: "Harbour"
        case .shelves: "Shelves"
        }
    }
    var detail: String {
        switch self {
        case .clearDay: "Quick ones, longer ones, and your day at the bottom to drop them on."
        case .timeLeft: "Say how long you have and see what fits."
        case .plainWords: "Three things that matter. The rest can wait."
        case .original: "Your lists and smart lists, as before."
        case .frontPage: "The next thing as a headline, the rest in columns."
        case .board: "To do, Doing, Done. Drag cards across."
        case .dayLine: "Morning, afternoon and evening, by the clock."
        case .matrix: "Do now, Plan, Quick, Later: urgent against important."
        case .oneThing: "One task on the screen. Nothing else."
        case .widgets: "The sections you pick, as cards, in your order."
        case .writtenUp: "Your day written as a short paragraph."
        case .fastLane: "One at a time: Done, Today, Tomorrow, Someday."
        case .harbour: "Dark and quiet, for evenings."
        case .shelves: "One shelf per list, side by side."
        }
    }
    var icon: String {
        switch self {
        case .clearDay, .timeLeft, .plainWords: design?.icon ?? "list.bullet"
        case .original: "list.bullet"
        case .frontPage: "newspaper"
        case .board: "rectangle.split.3x1"
        case .dayLine: "clock"
        case .matrix: "square.grid.2x2"
        case .oneThing: "scope"
        case .widgets: "square.grid.3x2"
        case .writtenUp: "text.alignleft"
        case .fastLane: "bolt.horizontal"
        case .harbour: "moon.stars"
        case .shelves: "books.vertical"
        }
    }
}

enum TasksSection: String, DesignOption {
    case next, overdue, today, quickWins, lowBattery, pinned, upcoming, waiting, someday, doneToday
    var id: String { rawValue }
    var title: String {
        switch self {
        case .next: "Next up"
        case .overdue: "Overdue"
        case .today: "Today"
        case .quickWins: "Quick wins"
        case .lowBattery: "Low-battery picks"
        case .pinned: "Pinned"
        case .upcoming: "Next 7 days"
        case .waiting: "Waiting on"
        case .someday: "Someday"
        case .doneToday: "Done today"
        }
    }
    var detail: String { title }
    var icon: String {
        switch self {
        case .next: "arrow.right.circle.fill"
        case .overdue: "exclamationmark.circle"
        case .today: "sun.max"
        case .quickWins: "hare"
        case .lowBattery: "battery.25"
        case .pinned: "pin"
        case .upcoming: "calendar"
        case .waiting: "hourglass"
        case .someday: "moon.zzz"
        case .doneToday: "checkmark.circle"
        }
    }
    var tint: Color {
        switch self {
        case .overdue: .red
        case .quickWins, .doneToday: DS.Palette.calm
        case .lowBattery, .waiting: DS.Palette.warmth
        case .upcoming: DS.Palette.meeting
        default: DS.Palette.accent
        }
    }
}

/// Your tasks, sorted once for every layout.
@MainActor struct TasksSlice {
    let open: [TaskItem]
    let overdue: [TaskItem]
    let today: [TaskItem]            // due today (overdue not included)
    let todayAll: [TaskItem]         // overdue, then today: pinned first, then timed by the clock, then by priority
    let upcoming: [TaskItem]
    let quickWins: [TaskItem]
    let lowBattery: [TaskItem]
    let pinned: [TaskItem]
    let waiting: [TaskItem]
    let someday: [TaskItem]
    let doneToday: [TaskItem]
    let loose: [TaskItem]            // no date, not parked

    init(open all: [TaskItem], done: [TaskItem], now: Date = Date()) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? now
        let week = cal.date(byAdding: .day, value: 8, to: start) ?? now
        let live = all.filter { !$0.isDone && !$0.isSomeday && !$0.isWaitingOn }
        open = live
        overdue = live.filter { ($0.dueDate ?? .distantFuture) < start }.sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }
        let todays = live.filter { guard let d = $0.dueDate else { return false }; return d >= start && d < end && !TaskMeta.isDeferred($0, now: now) }
        today = TasksSlice.order(todays)
        todayAll = TasksSlice.order(overdue + todays)
        upcoming = live.filter { guard let d = $0.dueDate else { return false }; return d >= end && d < week }.sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }
        loose = live.filter { $0.dueDate == nil }.sorted { $0.priority.rawValue > $1.priority.rawValue }
        let candidates = todayAll + loose
        quickWins = candidates.filter { ($0.estimatedMinutes ?? 99) <= 15 }
        lowBattery = candidates.filter { $0.energy == .low }
        pinned = all.filter { !$0.isDone && $0.isPinned }
        waiting = all.filter { !$0.isDone && $0.isWaitingOn }
        someday = all.filter { !$0.isDone && $0.isSomeday }
        doneToday = done.filter { $0.completedAt.map { cal.isDateInToday($0) } ?? false }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    static func order(_ list: [TaskItem]) -> [TaskItem] {
        list.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            if a.hasDueTime != b.hasDueTime { return a.hasDueTime }
            if a.hasDueTime, let da = a.dueDate, let db = b.dueDate, da != db { return da < db }
            return a.priority.rawValue > b.priority.rawValue
        }
    }

    var next: TaskItem? { todayAll.first ?? loose.first }

    func items(_ s: TasksSection) -> [TaskItem] {
        switch s {
        case .next: next.map { [$0] } ?? []
        case .overdue: overdue
        case .today: today
        case .quickWins: quickWins
        case .lowBattery: lowBattery
        case .pinned: pinned
        case .upcoming: upcoming
        case .waiting: waiting
        case .someday: someday
        case .doneToday: doneToday
        }
    }
}

struct TasksLayoutHost: View {
    let layout: TasksLayout
    let openTasks: [TaskItem]
    let doneTasks: [TaskItem]
    var header: AnyView = AnyView(EmptyView())

    @Environment(\.modelContext) private var ctx
    @AppStorage(ScreenDesign.tasks.sectionsKey) private var sectionsRaw = ""
    @AppStorage(ScreenDesign.tasks.lookKey) private var look = "app"
    @State private var opened: TaskItem?
    @State private var skipped: Set<UUID> = []
    @State private var newTitle = ""
    @State private var toast: String?

    /// Sorted once when your tasks change (or the day turns), not on every redraw.
    @State private var cachedSlice: TasksSlice?
    @State private var cachedKey = ""
    @State private var revision = 0                  // bumped by every action here, so the screen shows it at once
    private var sliceKey: String {
        let edited = openTasks.reduce(0.0) { m, t in max(m, t.updatedAt.timeIntervalSince1970) }
        let done = doneTasks.first?.completedAt?.timeIntervalSince1970 ?? 0
        return "\(revision)|\(MailRevision.shared.tasks)|\(openTasks.count)|\(doneTasks.count)|\(edited)|\(done)|\(Calendar.current.component(.day, from: Date()))"
    }
    private var slice: TasksSlice {
        if let cachedSlice, cachedKey == sliceKey { return cachedSlice }
        return TasksSlice(open: openTasks, done: doneTasks)
    }
    private func rebuildSlice() {
        let key = sliceKey
        guard key != cachedKey else { return }
        cachedSlice = TasksSlice(open: openTasks, done: doneTasks)
        cachedKey = key
    }
    private var sections: [TasksSection] { ScreenDesign.onSections(sectionsRaw, off: [.someday, .lowBattery]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                quickAdd
                content(slice)
                Color.clear.frame(height: 80)
            }
            .padding(.horizontal, DS.Space.m)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if layout == .clearDay { DayStrip(tasks: openTasks, key: sliceKey, act: act) }
        }
        .modifier(DesignPageLook(design: layout.design, page: .tasks, look: look, harbour: layout == .harbour))
        .onAppear { rebuildSlice() }
        .onChange(of: sliceKey) { _, _ in rebuildSlice() }
        .navigationDestination(item: $opened) { t in TaskDetailView(task: t) }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(DS.Font.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule()).padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: Actions

    private var act: TaskDo {
        TaskDo(ctx: ctx, start: { t in if let t { focus(t) } }, open: { opened = $0 }, changed: { revision += 1 })
    }

    private func done(_ t: TaskItem) {
        let rolled = TaskActions.setDone(t, !t.isDone)
        try? ctx.save()
        revision += 1
        Haptics.success()
        if let rolled { say("Repeats — next: \(rolled.formatted(.relative(presentation: .named)))") }
    }
    private func move(_ t: TaskItem, days: Int) {
        let d = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        TaskActions.reschedule(t, to: d)
        t.updatedAt = Date()
        try? ctx.save()
        revision += 1
        Haptics.tap()
        say(days == 0 ? "Moved to today" : days == 1 ? "Moved to tomorrow" : "Moved")
    }
    private func park(_ t: TaskItem) { t.isSomeday = true; t.updatedAt = Date(); try? ctx.save(); revision += 1; Haptics.tap(); say("Parked for someday") }
    private func focus(_ t: TaskItem) { NowTimer.start(t, ctx: ctx); try? ctx.save(); AppRouter.shared.showFocus = true; Haptics.tap() }
    private func say(_ s: String) {
        withAnimation { toast = s }
        Task { try? await Task.sleep(for: .seconds(2.2)); withAnimation { toast = nil } }
    }

    @ViewBuilder private func menu(_ t: TaskItem) -> some View {
        Button { opened = t } label: { Label("Open", systemImage: "arrow.up.right") }
        Button { done(t) } label: { Label(t.isDone ? "Not done" : "Done", systemImage: "checkmark.circle") }
        Button { focus(t) } label: { Label("Focus on it", systemImage: "timer") }
        Button { move(t, days: 0) } label: { Label("Today", systemImage: "sun.max") }
        Button { move(t, days: 1) } label: { Label("Tomorrow", systemImage: "arrow.right") }
        Button { park(t) } label: { Label("Someday", systemImage: "moon.zzz") }
        Button { t.isPinned.toggle(); t.updatedAt = Date(); try? ctx.save(); revision += 1 } label: { Label(t.isPinned ? "Unpin" : "Pin", systemImage: "pin") }
    }

    // MARK: Shared pieces

    private var quickAdd: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").foregroundStyle(DS.Palette.accent)
            TextField("Add a task (try “call Sam tomorrow 3pm”)", text: $newTitle)
                .submitLabel(.done)
                .onSubmit {
                    guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    QuickAdd.create(newTitle, in: ctx, defaultDue: Calendar.current.startOfDay(for: Date()))
                    newTitle = ""
                    revision += 1
                    Haptics.tap()
                }
        }
        .padding(12)
        .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func when(_ t: TaskItem) -> String? {
        guard let d = t.dueDate else { return nil }
        let cal = Calendar.current
        if d < cal.startOfDay(for: Date()) { return d.formatted(.relative(presentation: .named)) }
        if t.hasDueTime { return d.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInToday(d) { return nil }
        return d.formatted(.dateTime.weekday(.abbreviated).day())
    }

    private func stepCount(_ t: TaskItem) -> String {
        let doneSteps = t.microSteps.filter { step in step.done }.count
        return "\(doneSteps)/\(t.microSteps.count)"
    }

    private func row(_ t: TaskItem, big: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { done(t) } label: {
                Image(systemName: t.isDone ? "checkmark.circle.fill" : "circle")
                    .font(big ? .title2 : .body)
                    .foregroundStyle(t.isDone ? DS.Palette.calm : t.priority == .none ? DS.Palette.inkSoft : t.priority.color)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t.isDone ? "Mark not done" : "Mark done")
            Button { opened = t } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(big ? DS.Font.headline : DS.Font.body).foregroundStyle(DS.Palette.ink)
                        .strikethrough(t.isDone).multilineTextAlignment(.leading).lineLimit(big ? 4 : 2)
                    HStack(spacing: 6) {
                        if let w = when(t) { Text(w) }
                        if let m = t.estimatedMinutes { Text("\(m) min") }
                        if t.listName != "Inbox" { Text(t.listName) }
                        if !t.microSteps.isEmpty { Text(stepCount(t)) }
                    }
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .contextMenu { menu(t) }
    }

    private func rows(_ list: [TaskItem], limit: Int = 6, empty: String = "Nothing here.") -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if list.isEmpty { Text(empty).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            ForEach(list.prefix(limit)) { t in row(t) }
            if list.count > limit { Text("+ \(list.count - limit) more").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
        }
    }

    @ViewBuilder private func card(_ s: TasksSection, _ slice: TasksSlice, limit: Int = 6) -> some View {
        let list = slice.items(s)
        DesignCard(title: s.title, icon: s.icon, tint: s.tint, count: s == .next ? nil : list.count) {
            if s == .next, let t = slice.next {
                row(t, big: true)
                HStack(spacing: 8) {
                    Button { focus(t) } label: { Label("Focus", systemImage: "timer") }.buttonStyle(.borderedProminent)
                    Button { move(t, days: 1) } label: { Text("Tomorrow") }.buttonStyle(.bordered)
                }
                .font(DS.Font.caption.weight(.semibold)).tint(DS.Palette.accent)
            } else {
                rows(list, limit: limit, empty: s == .next ? "Nothing waiting. Enjoy it." : "Nothing here.")
            }
        }
    }

    @ViewBuilder private func content(_ slice: TasksSlice) -> some View {
        switch layout {
        case .clearDay, .timeLeft, .plainWords: DesignedTasks(design: layout.design ?? .clearDay, slice: slice, act: act)
        case .original, .widgets: widgetBoard(slice)
        case .frontPage: frontPage(slice)
        case .board: board(slice)
        case .dayLine: dayLine(slice)
        case .matrix: matrix(slice)
        case .oneThing: oneThing(slice)
        case .writtenUp: writtenUp(slice)
        case .fastLane: fastLane(slice)
        case .harbour: harbour(slice)
        case .shelves: shelves(slice)
        }
    }

    // MARK: Widget board

    private func widgetBoard(_ slice: TasksSlice) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            ForEach(sections) { s in card(s, slice) }
        }
    }

    // MARK: Front page

    private func frontPage(_ slice: TasksSlice) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Date().formatted(.dateTime.weekday(.wide).month().day()).uppercased())
                .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).kerning(1.2)
            if let t = slice.next {
                Button { opened = t } label: {
                    Text(t.title).font(.system(.largeTitle, design: .serif, weight: .bold)).foregroundStyle(DS.Palette.ink)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .contextMenu { menu(t) }
                Text("\(slice.todayAll.count) for today · \(slice.doneToday.count) done · \(slice.overdue.count) overdue")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                HStack(spacing: 8) {
                    Button { done(t) } label: { Label("Done", systemImage: "checkmark") }.buttonStyle(.borderedProminent)
                    Button { focus(t) } label: { Label("Focus", systemImage: "timer") }.buttonStyle(.bordered)
                }
                .font(DS.Font.caption.weight(.semibold)).tint(DS.Palette.accent)
            } else {
                Text("A clear day.").font(.system(.largeTitle, design: .serif, weight: .bold)).foregroundStyle(DS.Palette.ink)
            }
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) {
                ForEach(sections.filter { $0 != .next }) { s in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.title).font(.system(.headline, design: .serif)).foregroundStyle(DS.Palette.ink)
                        rows(slice.items(s), limit: 5)
                    }
                }
            }
        }
    }

    // MARK: Board

    private enum Column: String, CaseIterable, Identifiable {
        case todo, doing, done
        var id: String { rawValue }
        var title: String { switch self { case .todo: "To do"; case .doing: "Doing"; case .done: "Done" } }
    }

    private func board(_ slice: TasksSlice) -> some View {
        let pool = TasksSlice.order(slice.todayAll + slice.loose.prefix(20))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Column.allCases) { c in
                    let items: [TaskItem] = c == .done ? slice.doneToday : pool.filter { c == .doing ? $0.stage == "doing" : $0.stage != "doing" }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(c.title) · \(items.count)").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                        ForEach(items.prefix(30)) { t in
                            row(t)
                                .padding(10)
                                .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .draggable(t.id.uuidString)
                        }
                        if items.isEmpty { Text("Drop here").font(.caption).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity, minHeight: 60) }
                    }
                    .padding(10)
                    .frame(width: 280, alignment: .topLeading)
                    .background(DS.Palette.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .dropDestination(for: String.self) { ids, _ in
                        let all = openTasks + doneTasks
                        for id in ids {
                            guard let t = all.first(where: { $0.id.uuidString == id }) else { continue }
                            switch c {
                            case .done: if !t.isDone { _ = TaskActions.setDone(t, true) }
                            case .doing: if t.isDone { _ = TaskActions.setDone(t, false) }; t.stage = "doing"
                            case .todo: if t.isDone { _ = TaskActions.setDone(t, false) }; t.stage = "todo"
                            }
                            t.updatedAt = Date()
                        }
                        try? ctx.save()
                        revision += 1
                        Haptics.tap()
                        return true
                    }
                }
            }
        }
    }

    // MARK: Day line

    private func dayLine(_ slice: TasksSlice) -> some View {
        let cal = Calendar.current
        let timed = slice.todayAll.filter { $0.hasDueTime && ($0.dueDate ?? .distantPast) >= cal.startOfDay(for: Date()) }
        let parts: [(String, String, [TaskItem])] = [
            ("Morning", "sunrise", timed.filter { cal.component(.hour, from: $0.dueDate ?? Date()) < 12 }),
            ("Afternoon", "sun.max", timed.filter { let h = cal.component(.hour, from: $0.dueDate ?? Date()); return h >= 12 && h < 17 }),
            ("Evening", "moon", timed.filter { cal.component(.hour, from: $0.dueDate ?? Date()) >= 17 }),
        ]
        let anytime = slice.todayAll.filter { !timed.contains($0) }
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(parts.map { $0.0 }, id: \.self) { name in
                let part = parts.first(where: { $0.0 == name })
                let items = part?.2 ?? []
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 4) {
                        Image(systemName: part?.1 ?? "clock").foregroundStyle(DS.Palette.accent)
                        Rectangle().fill(DS.Palette.inkSoft.opacity(0.25)).frame(width: 2)
                    }
                    .frame(width: 24)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(name).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                        rows(items, limit: 20, empty: "Free.")
                    }
                }
            }
            DesignCard(title: "Any time today", icon: "tray", count: anytime.count) { rows(anytime, limit: 20, empty: "Nothing without a time.") }
        }
    }

    // MARK: Matrix

    private func matrix(_ slice: TasksSlice) -> some View {
        let cal = Calendar.current
        let soon = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: Date())) ?? Date()
        let pool = slice.todayAll + slice.upcoming + slice.loose
        func urgent(_ t: TaskItem) -> Bool { (t.dueDate ?? .distantFuture) < soon }
        func important(_ t: TaskItem) -> Bool { t.priority.rawValue >= TaskPriority.medium.rawValue || t.isPinned }
        let quads: [(String, String, Color, [TaskItem])] = [
            ("Do now", "flame", .red, pool.filter { urgent($0) && important($0) }),
            ("Plan", "calendar", DS.Palette.accent, pool.filter { !urgent($0) && important($0) }),
            ("Quick", "hare", DS.Palette.warmth, pool.filter { urgent($0) && !important($0) }),
            ("Later", "moon.zzz", DS.Palette.inkSoft, pool.filter { !urgent($0) && !important($0) }),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(quads.map { $0.0 }, id: \.self) { name in
                let q = quads.first(where: { $0.0 == name })
                DesignCard(title: name, icon: q?.1 ?? "circle", tint: q?.2 ?? DS.Palette.accent, count: q?.3.count) {
                    rows(q?.3 ?? [], limit: 8, empty: "Empty.")
                }
            }
        }
    }

    // MARK: Just this one

    private func oneThing(_ slice: TasksSlice) -> some View {
        let queue = (slice.todayAll + slice.loose).filter { !skipped.contains($0.id) }
        return VStack(spacing: 22) {
            Spacer(minLength: 30)
            if let t = queue.first {
                Text("Just this one").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).textCase(.uppercase)
                Button { opened = t } label: {
                    Text(t.title).font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
                if let w = when(t) { Text(w).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft) }
                if let first = t.microSteps.first(where: { !$0.done }) {
                    Label("First step: \(first.text)", systemImage: "shoeprints.fill").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                VStack(spacing: 10) {
                    Button { done(t) } label: { Label("Done", systemImage: "checkmark").frame(maxWidth: 280) }.buttonStyle(.borderedProminent).controlSize(.large)
                    Button { focus(t) } label: { Label("Start a focus timer", systemImage: "timer").frame(maxWidth: 280) }.buttonStyle(.bordered).controlSize(.large)
                    HStack(spacing: 16) {
                        Button("Not now") { skipped.insert(t.id) }
                        Button("Tomorrow") { move(t, days: 1) }
                        Button("Someday") { park(t) }
                    }
                    .font(DS.Font.caption.weight(.semibold))
                }
                .tint(DS.Palette.accent)
                Text("\(queue.count - 1) more after this").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Image(systemName: "checkmark.seal").font(.system(size: 54)).foregroundStyle(DS.Palette.calm)
                Text("Nothing left for now.").font(DS.Font.title)
                if !skipped.isEmpty { Button("Show the ones I skipped") { skipped = [] } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Written up

    private func writtenUp(_ slice: TasksSlice) -> some View {
        let names = slice.todayAll.prefix(4).map { t in t.hasDueTime ? "\(t.title) at \(t.dueDate?.formatted(date: .omitted, time: .shortened) ?? "")" : t.title }
        var para = slice.todayAll.isEmpty ? "Nothing is due today." : "You have \(slice.todayAll.count) thing\(slice.todayAll.count == 1 ? "" : "s") for today"
        if !names.isEmpty { para += ": " + ListFormatter.localizedString(byJoining: Array(names)) + (slice.todayAll.count > 4 ? ", and more." : ".") }
        var second = ""
        if !slice.overdue.isEmpty { second += "\(slice.overdue.count) slipped from earlier days. " }
        if !slice.quickWins.isEmpty { second += "\(slice.quickWins.count) take 15 minutes or less. " }
        if !slice.doneToday.isEmpty { second += "You've already done \(slice.doneToday.count)." }
        return VStack(alignment: .leading, spacing: 16) {
            Text(Date().formatted(.dateTime.weekday(.wide).month().day())).font(.system(.title2, design: .serif, weight: .semibold))
            Text(para).font(.system(.title3, design: .serif)).foregroundStyle(DS.Palette.ink)
            if !second.isEmpty { Text(second).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft) }
            Divider()
            rows(slice.todayAll, limit: 30, empty: "Add one above if something comes up.")
        }
    }

    // MARK: Fast lane

    private func fastLane(_ slice: TasksSlice) -> some View {
        let queue = (slice.overdue + slice.today + slice.loose).filter { !skipped.contains($0.id) }
        return VStack(alignment: .leading, spacing: 16) {
            Text("\(queue.count) to sort").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            if let t = queue.first {
                VStack(alignment: .leading, spacing: 10) {
                    Text(t.title).font(.system(.title2, weight: .semibold)).foregroundStyle(DS.Palette.ink)
                    HStack(spacing: 8) {
                        if let w = when(t) { Text(w) }
                        Text(t.listName)
                        if t.priority != .none { Text(t.priority.label + " priority") }
                    }
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    if !t.notes.isEmpty { Text(t.notes).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).lineLimit(4) }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    lane("Done", "checkmark", "1") { done(t) }
                    lane("Today", "sun.max", "2") { move(t, days: 0); skipped.insert(t.id) }
                    lane("Tomorrow", "arrow.right", "3") { move(t, days: 1) }
                    lane("Someday", "moon.zzz", "4") { park(t) }
                    lane("Open", "arrow.up.right", "o") { opened = t }
                    lane("Skip", "forward", "s") { skipped.insert(t.id) }
                }
                Text("On iPad and Mac: 1 Done · 2 Today · 3 Tomorrow · 4 Someday · O Open · S Skip").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Label("All sorted.", systemImage: "checkmark.seal").font(DS.Font.title).foregroundStyle(DS.Palette.calm)
                if !skipped.isEmpty { Button("Go round again") { skipped = [] } }
            }
        }
    }

    private func lane(_ title: String, _ icon: String, _ key: Character, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered).controlSize(.large).tint(DS.Palette.accent)
            .keyboardShortcut(KeyEquivalent(key), modifiers: [])
    }

    // MARK: Harbour

    private func harbour(_ slice: TasksSlice) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(slice.todayAll.isEmpty ? "Calm water." : "\(slice.todayAll.count) left today")
                .font(.system(.largeTitle, design: .serif, weight: .semibold)).foregroundStyle(.white)
            ForEach(sections.filter { !slice.items($0).isEmpty || $0 == .today }) { s in
                VStack(alignment: .leading, spacing: 10) {
                    Label(s.title, systemImage: s.icon).font(DS.Font.caption.weight(.semibold)).foregroundStyle(Color(red: 0.55, green: 0.75, blue: 0.85))
                    rows(slice.items(s), limit: 8)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    // MARK: Shelves

    private func shelves(_ slice: TasksSlice) -> some View {
        let pool = slice.todayAll + slice.upcoming + slice.loose
        let names = Array(Set(pool.map(\.listName))).sorted { a, b in a == "Inbox" ? true : b == "Inbox" ? false : a < b }
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(names, id: \.self) { name in
                let items = TasksSlice.order(pool.filter { $0.listName == name })
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(name) · \(items.count)").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(items.prefix(25)) { t in
                                row(t)
                                    .padding(12)
                                    .frame(width: 220, height: 92, alignment: .topLeading)
                                    .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    }
                }
            }
            if names.isEmpty { Text("No open tasks.").foregroundStyle(DS.Palette.inkSoft) }
        }
    }
}

struct TasksDesignSettings: View {
    var body: some View {
        ScreenDesignSettings<TasksLayout, TasksSection>(screenName: "Tasks", design: .tasks, original: .original,
                                                        sectionsOff: [.someday, .lowBattery],
                                                        sectionsFooter: "Widget board, Front page and Harbour use these, in this order. The original list is unchanged.")
    }
}
