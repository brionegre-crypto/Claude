import SwiftUI
import SwiftData

// MARK: - Calm day
//
// The Chart Table timeline, made quieter: routines show as one card each (not a task per step), meetings are thin grey
// bands, and tasks with no time wait folded under "Anytime". Three ways to see it (Edit Today → Day view, or the
// button beside the heading): Watches (a timeline of cards), Three tides (morning, midday, evening) and Next stop
// (one big card for now, the rest as a route). The classic numbered list is still there as the fourth.

enum CalmStyle: String, CaseIterable, Identifiable {
    case watches, tides, nextStop, voyage, list
    var id: String { rawValue }
    var title: String {
        switch self {
        case .watches: Custom.name("Watches", plain: "Timeline"); case .tides: Custom.name("Three tides", plain: "Three parts of the day"); case .nextStop: "Next stop"; case .voyage: Custom.name("Voyage route", plain: "Route"); case .list: "Classic list"
        }
    }
    var icon: String {
        switch self {
        case .watches: "rectangle.stack"; case .tides: "water.waves"; case .nextStop: "scope"; case .voyage: "sailboat"; case .list: "list.number"
        }
    }
    var blurb: String {
        switch self {
        case .watches: "A timeline: routines as single cards, meetings as quiet bands, loose tasks folded away."
        case .tides: "Morning, midday and evening. The part of the day you're in is open; the rest stay short."
        case .nextStop: "One big card for what's now, then the rest of today as a route."
        case .voyage: "The day as a voyage: now, ports, open water, anchor (the view from before)."
        case .list: "Every item numbered, one per line."
        }
    }
    static func from(_ raw: String) -> CalmStyle { CalmStyle(rawValue: raw) ?? .watches }
}

/// One thing on today's route.
struct CalmStop: Identifiable {
    enum Kind { case routine(Routine), event(HomeDay.Entry), task(TaskItem), job(String, [TaskItem]) }
    let id: String
    let minute: Int?
    let kind: Kind

    var title: String {
        switch kind {
        case .routine(let r): r.name
        case .event(let e): e.title
        case .task(let t): t.title
        case .job(let n, _): n
        }
    }
    var isRoutine: Bool { if case .routine = kind { return true }; return false }
    var isEvent: Bool { if case .event = kind { return true }; return false }
}

/// Today, sorted for the calm views. Built on each redraw from HomeDay (already worked out once a minute).
struct CalmPlan {
    let timed: [CalmStop]               // routines, meetings and timed tasks, in time order
    let untimedRoutines: [Routine]      // routines with no start time
    let loose: [DayJobs.Item]           // tasks with no time ("Anytime")
    let current: Routine?               // the routine you're in (or about to start)
    let nowMinute: Int

    @MainActor init(day: HomeDay, progress: RoutineProgress) {
        let cal = Calendar.current
        func m(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        let now = m(day.now)
        nowMinute = now
        let startOfDay = cal.startOfDay(for: day.now)

        let routines = progress.todays.filter { !progress.activeSteps($0).isEmpty }
        var stops: [CalmStop] = routines.compactMap { r in r.startMinute.map { CalmStop(id: "r:" + r.id.uuidString, minute: $0, kind: .routine(r)) } }
        untimedRoutines = routines.filter { $0.startMinute == nil }
        stops += day.events.map { CalmStop(id: $0.id, minute: $0.time.map(m), kind: .event($0)) }

        let times = Dictionary(day.waypoints.compactMap { e in e.task.map { ($0.id, e.time) } }, uniquingKeysWith: { a, _ in a })
        var loose: [DayJobs.Item] = []
        for item in DayJobs.group(day.waypoints.compactMap(\.task)) {
            switch item {
            case .single(let t):
                // Overdue from an earlier day has no place on today's clock: it waits under Anytime.
                if t.hasDueTime, let d = times[t.id] ?? nil, d >= startOfDay { stops.append(CalmStop(id: item.id, minute: m(d), kind: .task(t))) }
                else { loose.append(item) }
            case .job(let n, let ts):
                if let d = ts.filter(\.hasDueTime).compactMap(\.dueDate).filter({ $0 >= startOfDay }).min() { stops.append(CalmStop(id: item.id, minute: m(d), kind: .job(n, ts))) }
                else { loose.append(item) }
            }
        }
        self.loose = loose
        timed = stops.sorted { ($0.minute ?? 0) < ($1.minute ?? 0) }
        // In it, or starting within 15 minutes, or running a bit over.
        current = routines.first { r in
            guard let s = r.startMinute, !progress.isComplete(r) else { return false }
            return now >= s - 15 && now <= s + max(r.totalMinutes, 15) + 45
        }
    }

    /// Where the "now" line goes: before the first stop still ahead.
    var nowIndex: Int? { timed.firstIndex { ($0.minute ?? 0) > nowMinute } }

    func clock(_ minute: Int?) -> String {
        guard let minute else { return "any" }
        let d = Calendar.current.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: Date()) ?? Date()
        return d.formatted(date: .omitted, time: .shortened)
    }
}

/// The calm timeline under the chart, in the style you picked.
struct CalmDayView: View {
    let day: HomeDay
    @Binding var styleRaw: String
    let limit: Int
    @Environment(\.modelContext) private var ctx
    @State private var progress = RoutineProgress.shared
    @AppStorage("home.calm.anytimeOpen") private var anytimeOpen = false
    @State private var showAll = false
    @State private var grouping = false

    var body: some View {
        let plan = CalmPlan(day: day, progress: progress)
        let style = CalmStyle.from(styleRaw)
        let routinesLeft = (plan.timed.compactMap { s -> Routine? in if case .routine(let r) = s.kind { return r }; return nil } + plan.untimedRoutines)
            .filter { !progress.isComplete($0) }.count
        let left = plan.timed.filter { !$0.isEvent && !$0.isRoutine }.count + plan.loose.count + routinesLeft
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ThemedSectionHeader(title: "Your day · \(left) left · \(day.doneToday) done")
                Spacer()
                Menu {
                    Picker(selection: $styleRaw) {
                        ForEach(CalmStyle.allCases) { s in Label(s.title, systemImage: s.icon).tag(s.rawValue) }
                    } label: { EmptyView() }
                } label: {
                    Image(systemName: style.icon).font(.footnote.weight(.semibold)).foregroundStyle(Nautical.chartRed)
                        .frame(width: 32, height: 32).background(Nautical.chartRed.opacity(0.1), in: Circle())
                }
                .accessibilityLabel("Day view: \(style.title)")
                .accessibilityHint("Choose how today is laid out")
            }
            .padding(.top, 10)

            switch style {
            case .tides: CalmTides(plan: plan)
            case .nextStop: CalmNextStop(plan: plan, day: day)
            case .list: classicList
            case .voyage: VoyageView()
            case .watches: CalmWatches(plan: plan)
            }

            if !plan.untimedRoutines.isEmpty && style != .voyage {
                Text("ANY TIME").font(DS.Font.mono).tracking(0.8).foregroundStyle(DS.Palette.inkSoft).padding(.top, 4)
                ForEach(plan.untimedRoutines) { r in CalmRoutineCard(routine: r, current: false) }
            }
            if !plan.loose.isEmpty && style != .list && style != .voyage { anytime(plan.loose) }
            if plan.timed.isEmpty && plan.loose.isEmpty && plan.untimedRoutines.isEmpty && day.doneTasks.isEmpty {
                Text("Open water: nothing charted for today.").font(.system(.body, design: .serif).italic()).foregroundStyle(DS.Palette.inkSoft).padding(.vertical, 12)
            }
        }
        .transaction { $0.animation = nil }      // ticking regroups the day; cross-fading old and new rows looked broken
    }

    /// The classic numbered list (outside Chart Table, which draws its own).
    private var classicList: some View {
        let points = DayJobs.group(day.waypoints.compactMap(\.task))
        let times = Dictionary(day.waypoints.compactMap { e in e.task.map { ($0.id, e.time) } }, uniquingKeysWith: { a, _ in a })
        let shown = showAll ? points : Array(points.prefix(limit))
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                switch item {
                case .single(let t): WaypointRow(number: i + 1, isNext: i == 0, task: t, time: times[t.id] ?? nil)
                case .job(let name, let ts): JobWaypointRow(number: i + 1, isNext: i == 0, name: name, tasks: ts)
                }
            }
            if points.count > limit {
                Button { withAnimation(DS.spring) { showAll.toggle() } } label: {
                    Text(showAll ? "Show fewer" : "\(points.count - limit) more \(Custom.name("waypoints", plain: "items"))").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Tasks with no time, folded into one line until you want them.
    private func anytime(_ items: [DayJobs.Item]) -> some View {
        let tasks = items.reduce(0) { n, i in if case .job(_, let ts) = i { n + ts.count } else { n + 1 } }
        let shown = showAll ? items : Array(items.prefix(limit))
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(DS.spring) { anytimeOpen.toggle() }; Haptics.tap() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "tray").font(.subheadline)
                    Text("Anytime · \(tasks) \(tasks == 1 ? "task" : "tasks")").font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(anytimeOpen ? 90 : 0))
                }
                .foregroundStyle(DS.Palette.ink)
                .padding(.horizontal, 12).padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(anytimeOpen ? "Folds the tasks away" : "Shows the tasks with no time")
            if anytimeOpen {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                        switch item {
                        case .single(let t): CalmTaskRow(task: t)
                        case .job(let name, let ts): JobWaypointRow(number: i + 1, isNext: false, name: name, tasks: ts)
                        }
                    }
                    if items.count > limit {
                        Button { withAnimation(DS.spring) { showAll.toggle() } } label: {
                            Text(showAll ? "Show fewer" : "\(items.count - limit) more").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                    }
                    // Many loose tasks: the Captain groups them into a few jobs.
                    if items.filter({ if case .single = $0 { return true }; return false }).count > 6 {
                        Button { Task { grouping = true; _ = await DayJobs.captainGroup(day.waypoints.compactMap(\.task), ctx: ctx); grouping = false } } label: {
                            Label(grouping ? "Grouping…" : "Group my day", systemImage: "steeringwheel").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered).tint(Nautical.chartRed).disabled(grouping).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 4)
            }
        }
        .background(DS.Palette.elevated.opacity(0.5), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(DS.Palette.ink.opacity(0.12), lineWidth: 0.7))
    }
}

/// The day view on its own (a Harbor tile, or a Today card), with its own view setting.
struct CalmDaySection: View {
    let day: HomeDay
    @AppStorage(HomeHero.styleKey) private var styleRaw = CalmStyle.watches.rawValue
    @AppStorage(HomeHero.countKey) private var count = 7
    var body: some View {
        CalmDayView(day: day, styleRaw: $styleRaw, limit: count > 0 ? count : Int.max)
    }
}

/// The Today card: works out the day itself. Hidden under Chart Table's own top part, which already shows it.
struct CalmDayModule: View {
    /// Standing in for the Voyage card: stays out of the way when "Your day" is also among the cards.
    var asVoyage = false
    @Environment(\.modelContext) private var ctx
    @AppStorage(HomeModules.key) private var modulesRaw = ""
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @Query(TodayView.recentlyDoneQuery) private var recentlyDone: [TaskItem]
    @AppStorage(HomeHero.showKey) private var showHero = true
    @AppStorage(HomeStyle.key) private var homeStyle = "harbor"
    @State private var day: HomeDay?
    @State private var minute = Date()

    /// Chart Table's own top part already shows the day (only on the nautical Home, in its classic layout).
    private var hidden: Bool {
        guard PaletteCache.look.isNautical else { return false }
        if homeStyle != "harbor" && showHero && ![.helm, .tide, .logbook, .flags, .lighthouse, .panel].contains(PaletteCache.look) { return true }
        return asVoyage && HomeModules.current(modulesRaw).contains(.calmDay)
    }
    private var key: String {
        "\(open.count)|\(open.reduce(0.0) { max($0, $1.updatedAt.timeIntervalSince1970) })|\(recentlyDone.count)|\(Int(minute.timeIntervalSince1970 / 60))"
    }

    var body: some View {
        if !hidden {
            Group {
                if let day { CalmDaySection(day: day) } else { Color.clear.frame(height: 1) }
            }
            .task(id: key) {
                let cal = Calendar.current
                let done = recentlyDone.filter { $0.completedAt.map { cal.isDateInToday($0) } ?? false }
                    .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
                day = HomeDay(tasks: open, doneToday: done.count, done: Array(done.prefix(5)))
                AutoRoutines.runIfDue(open, ctx: ctx)      // back-to-back repeating tasks fold into a routine (with Undo)
            }
            .task {
                while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); minute = Date() }
            }
        }
    }
}

/// Watches / Three tides / Next stop / Classic list, for both Edit Today screens.
struct CalmStylePicker: View {
    @AppStorage(HomeHero.styleKey) private var styleRaw = CalmStyle.watches.rawValue
    var body: some View {
        Picker(selection: $styleRaw) {
            ForEach(CalmStyle.allCases) { st in Label(st.title, systemImage: st.icon).tag(st.rawValue) }
        } label: { Label("Day view", systemImage: "rectangle.stack") }
    }
}

// MARK: A · Watches

private struct CalmWatches: View {
    let plan: CalmPlan
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(plan.timed.enumerated()), id: \.element.id) { i, s in
                if i == plan.nowIndex && i > 0 { NowLine(clock: plan.clock(plan.nowMinute)) }
                HStack(alignment: .top, spacing: 10) {
                    Text(plan.clock(s.minute)).font(DS.Font.mono).foregroundStyle(s.isEvent ? DS.Palette.inkSoft.opacity(0.7) : DS.Palette.inkSoft)
                        .frame(width: 62, alignment: .trailing).padding(.top, s.isRoutine ? 22 : 10)
                    CalmStopView(stop: s, currentId: plan.current?.id)
                }
                .opacity(s.minute.map { $0 + 30 < plan.nowMinute } == true && !s.isRoutine ? 0.6 : 1)
            }
        }
    }
}

private struct NowLine: View {
    let clock: String
    var body: some View {
        HStack(spacing: 6) {
            Text("NOW").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Nautical.chartRed)
                .frame(width: 62, alignment: .trailing)
            Circle().fill(Nautical.chartRed).frame(width: 6, height: 6)
            Rectangle().fill(Nautical.chartRed.opacity(0.6)).frame(height: 1)
        }
        .accessibilityLabel("Now, \(clock)")
    }
}

// MARK: B · Three tides

private struct CalmTides: View {
    let plan: CalmPlan
    @State private var opened: Set<Int> = []

    private struct Band { let id: Int; let name: String; let icon: String; let when: String; let range: Range<Int> }
    private let bands = [
        Band(id: 0, name: "Morning", icon: "sunrise.fill", when: "until noon", range: 0..<720),
        Band(id: 1, name: "Midday", icon: "sun.max.fill", when: "noon to 5", range: 720..<1020),
        Band(id: 2, name: "Evening", icon: "moon.stars.fill", when: "5 on", range: 1020..<1440 * 2),
    ]

    var body: some View {
        let now = bands.first { $0.range.contains(plan.nowMinute) }?.id ?? 0
        VStack(spacing: 10) {
            ForEach(bands, id: \.id) { b in
                let stops = plan.timed.filter { b.range.contains($0.minute ?? -1) }
                let open = b.id == now || opened.contains(b.id)
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        guard b.id != now else { return }
                        withAnimation(DS.spring) { if opened.contains(b.id) { opened.remove(b.id) } else { opened.insert(b.id) } }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: b.icon).foregroundStyle(b.id == now ? Nautical.chartRed : DS.Palette.inkSoft)
                            Text(b.name).font(.headline).foregroundStyle(DS.Palette.ink)
                            Text(b.when).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                            Spacer()
                            if b.id == now { Text("NOW").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Nautical.chartRed) }
                            else { Text(stops.isEmpty ? "clear" : "\(stops.count)").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(b.name), \(stops.count) things")
                    if open {
                        if stops.isEmpty { Text("Nothing charted.").font(.subheadline.italic()).foregroundStyle(DS.Palette.inkSoft) }
                        ForEach(stops) { s in
                            HStack(alignment: .top, spacing: 8) {
                                Text(plan.clock(s.minute)).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft).frame(width: 58, alignment: .leading)
                                    .padding(.top, s.isRoutine ? 22 : 10)
                                CalmStopView(stop: s, currentId: plan.current?.id)
                            }
                        }
                    } else {
                        ForEach(stops.prefix(2)) { s in CompactStopLine(stop: s, clock: plan.clock(s.minute)) }
                        if stops.count > 2 {
                            Text("+\(stops.count - 2) more").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                        }
                    }
                }
                .padding(12)
                .background(DS.Palette.elevated.opacity(b.id == now ? 0.7 : 0.35), in: .rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(b.id == now ? Nautical.chartRed.opacity(0.45) : DS.Palette.ink.opacity(0.1), lineWidth: b.id == now ? 1 : 0.7))
                .opacity(b.id < now && !open ? 0.65 : 1)
            }
        }
    }
}

/// A stop in one quiet line (a closed tide, the Next stop route).
private struct CompactStopLine: View {
    let stop: CalmStop
    let clock: String
    var body: some View {
        HStack(spacing: 8) {
            StopMark(stop: stop)
            Text(clock).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft).frame(width: 58, alignment: .leading)
            Text(stop.title).font(.subheadline).foregroundStyle(stop.isEvent ? DS.Palette.inkSoft : DS.Palette.ink).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// ■ routine, ● task, ○ meeting.
private struct StopMark: View {
    let stop: CalmStop
    var body: some View {
        Group {
            switch stop.kind {
            case .routine: RoundedRectangle(cornerRadius: 2).fill(Nautical.chartRed)
            case .event: Circle().strokeBorder(DS.Palette.inkSoft, lineWidth: 1.2)
            default: Circle().fill(DS.Palette.ink)
            }
        }
        .frame(width: 9, height: 9)
    }
}

// MARK: C · Next stop

private struct CalmNextStop: View {
    let plan: CalmPlan
    let day: HomeDay
    @Environment(\.modelContext) private var ctx
    @State private var progress = RoutineProgress.shared

    var body: some View {
        // What's now: the routine you're in, else the next timed task, else the Captain's pick.
        let nowTask = nowTaskPick()
        let rest = plan.timed.filter { s in
            guard (s.minute ?? 0) >= plan.nowMinute - 15 || (s.isRoutine && !isDone(s)) else { return false }
            if case .routine(let r) = s.kind, r.id == plan.current?.id { return false }
            if case .task(let t) = s.kind, t.id == nowTask?.id { return false }
            return true
        }
        VStack(alignment: .leading, spacing: 12) {
            nowCard(task: nowTask)
            if !rest.isEmpty {
                Text("THE REST OF TODAY").font(DS.Font.mono).tracking(0.8).foregroundStyle(DS.Palette.inkSoft).padding(.top, 4)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rest.enumerated()), id: \.element.id) { i, s in
                        HStack(alignment: .top, spacing: 0) {
                            VStack(spacing: 0) {
                                StopMark(stop: s).padding(.top, 6)
                                if i < rest.count - 1 { Rectangle().fill(DS.Palette.inkSoft.opacity(0.3)).frame(width: 1).frame(maxHeight: .infinity) }
                            }
                            .frame(width: 14)
                            routeRow(s).padding(.leading, 8).padding(.bottom, 12)
                        }
                    }
                }
            }
        }
    }

    private func nowTaskPick() -> TaskItem? {
        guard plan.current == nil else { return nil }
        for s in plan.timed {
            if case .task(let t) = s.kind, (s.minute ?? 0) >= plan.nowMinute - 15 { return t }
        }
        return day.nextTask
    }

    private func isDone(_ s: CalmStop) -> Bool { if case .routine(let r) = s.kind { return progress.isComplete(r) }; return false }

    @ViewBuilder private func routeRow(_ s: CalmStop) -> some View {
        let line = HStack(spacing: 8) {
            Text(plan.clock(s.minute)).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft).frame(width: 62, alignment: .leading)
            Text(s.title).font(.subheadline).foregroundStyle(s.isEvent ? DS.Palette.inkSoft : DS.Palette.ink).strikethrough(isDone(s)).lineLimit(1)
            if case .routine(let r) = s.kind {
                Text("\(progress.doneCount(r))/\(progress.activeSteps(r).count)").font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        switch s.kind {
        case .routine(let r): Button { RoutineLaunch.shared.start(r.id); Haptics.tap() } label: { line }.buttonStyle(.plain)
        case .task(let t): NavigationLink { LazyView(TaskDetailView(task: t)) } label: { line }.buttonStyle(.plain)
        case .job(let n, let ts): NavigationLink { LazyView(DayJobDetail(name: n, tasks: ts)) } label: { line }.buttonStyle(.plain)
        case .event: line
        }
    }

    @ViewBuilder private func nowCard(task: TaskItem?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let r = plan.current, let step = progress.remaining(r).first {
                let active = progress.activeSteps(r)
                Text("NOW · \(r.name.uppercased())").font(DS.Font.mono).tracking(0.8).foregroundStyle(Nautical.chartRed)
                Text(step.title).font(.system(.title2, design: .serif, weight: .semibold)).foregroundStyle(DS.Palette.ink).lineLimit(2)
                Text("\(r.isChecklist ? "Item" : "Step") \(progress.doneCount(r) + 1) of \(active.count) · \(step.minutes) min").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                ProgressView(value: Double(progress.doneCount(r)), total: Double(max(active.count, 1))).tint(Nautical.chartRed)
                HStack(spacing: 10) {
                    Button { progress.setDone(step, in: r, true, ctx: ctx); Haptics.tap() } label: { Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(Nautical.chartRed)
                    Button { RoutineLaunch.shared.start(r.id); Haptics.tap() } label: { Text("Open list").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).tint(DS.Palette.ink)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 2)
            } else if let t = task {
                Text("NOW").font(DS.Font.mono).tracking(0.8).foregroundStyle(Nautical.chartRed)
                NavigationLink { LazyView(TaskDetailView(task: t)) } label: {
                    Text(t.title).font(.system(.title2, design: .serif, weight: .semibold)).foregroundStyle(DS.Palette.ink).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                Text((t.hasDueTime ? t.dueDate.map { $0.formatted(date: .omitted, time: .shortened) + " · " } ?? "" : "") + "~\(ADHDCoach.minutes(t)) min")
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                HStack(spacing: 10) {
                    Button { _ = TaskActions.setDone(t, true); try? ctx.save(); Haptics.success() } label: { Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(Nautical.chartRed)
                    Button { NowTimer.start(t, ctx: ctx); try? ctx.save(); AppRouter.shared.showFocus = true; Haptics.tap() } label: { Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).tint(DS.Palette.ink)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 2)
            } else {
                Text("NOW").font(DS.Font.mono).tracking(0.8).foregroundStyle(Nautical.chartRed)
                Text("Open water. Nothing is due right now.").font(.system(.title3, design: .serif).italic()).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.elevated.opacity(0.75), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Nautical.chartRed.opacity(0.7), lineWidth: 1.4))
    }
}

/// A job's tasks on their own page (from the Next stop route).
private struct DayJobDetail: View {
    let name: String
    let tasks: [TaskItem]
    var body: some View {
        List { ForEach(tasks) { t in CalmTaskRow(task: t) } }
            .navigationTitle(name)
    }
}

// MARK: Pieces

private struct CalmStopView: View {
    let stop: CalmStop
    let currentId: UUID?
    var body: some View {
        switch stop.kind {
        case .routine(let r): CalmRoutineCard(routine: r, current: r.id == currentId)
        case .event(let e): CalmEventBand(entry: e)
        case .task(let t): CalmTaskRow(task: t)
        case .job(let n, let ts): JobWaypointRow(number: 1, isNext: false, name: n, tasks: ts)
        }
    }
}

/// A routine as one card: tap to run it; the one you're in shows what's left, to tick off right here.
struct CalmRoutineCard: View {
    let routine: Routine
    let current: Bool
    @Environment(\.modelContext) private var ctx
    @State private var progress = RoutineProgress.shared
    @State private var editing: Routine?

    var body: some View {
        let r = routine
        let active = progress.activeSteps(r)
        let left = progress.remaining(r)
        let done = progress.doneCount(r)
        let complete = progress.isComplete(r)
        let noun = r.isChecklist ? "items" : "steps"
        VStack(alignment: .leading, spacing: 10) {
            Button { RoutineLaunch.shared.start(r.id); Haptics.tap() } label: {
                HStack(spacing: 12) {
                    Image(systemName: complete ? "checkmark" : r.icon).font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(current ? DS.Palette.canvas : complete ? DS.Palette.calm : Nautical.chartRed)
                        .frame(width: 38, height: 38)
                        .background(current ? Nautical.chartRed : (complete ? DS.Palette.calm : Nautical.chartRed).opacity(0.12), in: .rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.body.weight(.semibold)).foregroundStyle(complete ? DS.Palette.inkSoft : DS.Palette.ink).strikethrough(complete).lineLimit(1)
                        Text(complete ? "Done for today" : "\(left.count) \(noun) left · \(progress.minutesLeft(r)) min").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer(minLength: 4)
                    Text("\(done)/\(active.count)").font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(complete ? DS.Palette.calm : DS.Palette.inkSoft)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((complete ? DS.Palette.calm : DS.Palette.ink).opacity(0.1), in: Capsule())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(r.name), \(done) of \(active.count) done")
            .accessibilityHint("Opens the routine")
            if !complete && !active.isEmpty {
                ProgressView(value: Double(done), total: Double(active.count)).tint(current ? Nautical.chartRed : DS.Palette.calm)
            }
            if current && !complete {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(left.prefix(3), id: \.id) { st in
                        Button { withAnimation(DS.spring) { progress.setDone(st, in: r, true, ctx: ctx) }; Haptics.tap() } label: {
                            HStack(spacing: 10) {
                                Circle().strokeBorder(DS.Palette.ink.opacity(0.5), lineWidth: 1.5).frame(width: 20, height: 20)
                                Text(st.title).font(.subheadline).foregroundStyle(DS.Palette.ink).lineLimit(1)
                                Spacer()
                                Text("\(st.minutes)m").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Tick off \(st.title)")
                    }
                    if left.count > 3 {
                        Text("+\(left.count - 3) more").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).padding(.top, 2)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.elevated.opacity(complete ? 0.35 : 0.65), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(current ? Nautical.chartRed.opacity(0.6) : DS.Palette.ink.opacity(0.12), lineWidth: current ? 1.2 : 0.7))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
        .contextMenu {
            Button { RoutineLaunch.shared.start(r.id) } label: { Label("Start", systemImage: "play.fill") }
            if complete {
                Button { progress.reset(r) } label: { Label("Untick all", systemImage: "arrow.uturn.backward") }
            } else {
                Button {
                    let before = progress.remaining(r)
                    progress.completeAll(r, ctx: ctx)
                    UndoCenter.shared.offer("\(r.name) done") { for st in before { progress.setDone(st, in: r, false, ctx: nil) } }
                } label: { Label("Tick all", systemImage: "checkmark.circle") }
            }
            Button { editing = r } label: { Label("Edit routine…", systemImage: "pencil") }
        }
        .sheet(item: $editing) { e in RoutineEditor(routine: e) { progress.replace($0) } }
    }
}

/// A meeting: a thin grey band, so it marks the time without shouting.
private struct CalmEventBand: View {
    let entry: HomeDay.Entry
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").font(.caption)
            Text(entry.title).lineLimit(1)
            Spacer(minLength: 4)
            if let p = entry.place, !p.isEmpty { Text(p).font(.caption).lineLimit(1) }
        }
        .font(.subheadline)
        .foregroundStyle(DS.Palette.inkSoft)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(DS.Palette.ink.opacity(0.06), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// A single task: tap the ring to tick it, the row to open it, hold for focus / later.
struct CalmTaskRow: View {
    let task: TaskItem
    @Environment(\.modelContext) private var ctx
    @State private var ticked = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: tick) {
                ZStack {
                    Circle().strokeBorder(DS.Palette.ink.opacity(0.5), lineWidth: 1.5)
                    if ticked {
                        Circle().fill(Nautical.chartRed)
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DS.Palette.canvas)
                    }
                }
                .frame(width: 22, height: 22)
                .scaleEffect(ticked ? 1.15 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark \(task.title) done")
            NavigationLink { LazyView(TaskDetailView(task: task)) } label: {
                HStack {
                    Text(task.title).foregroundStyle(DS.Palette.ink).lineLimit(1).strikethrough(ticked)
                    Spacer()
                    Text("~\(ADHDCoach.minutes(task))m").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 9)
        .contextMenu {
            Button { NowTimer.start(task, ctx: ctx); try? ctx.save(); AppRouter.shared.showFocus = true } label: { Label("Start focus", systemImage: "play.fill") }
            Button(action: tick) { Label("Done", systemImage: "checkmark.circle") }
            Button {
                TaskActions.reschedule(task, to: Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()); try? ctx.save()
            } label: { Label("Later (tomorrow)", systemImage: "arrow.uturn.right") }
        }
    }

    private func tick() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { ticked = true }
        Haptics.tap()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            _ = TaskActions.setDone(task, true); try? ctx.save()
        }
    }
}

// MARK: - Automatic routines

/// Back-to-back repeating tasks fold into a routine on their own: 3 or more due today, in the same part of the day,
/// each starting within about 20 minutes of the last one ending. One-off tasks and deadlines never fold. Every fold
/// shows Undo; a set you've folded once (or undone) is never folded again. Off in Routines → Fold routines for me.
@MainActor
enum AutoRoutines {
    nonisolated static let key = "routines.autoFold"
    private static let seenKey = "routines.autoFold.seen"

    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Runs from Home at most every half hour.
    static func runIfDue(_ open: [TaskItem], ctx: ModelContext) {
        guard enabled, Throttle.due("routines.autofold", every: 1800) else { return }
        _ = run(open, ctx: ctx)
    }

    /// The groups that would fold now (tested on their own).
    static func groups(_ open: [TaskItem], now: Date = Date()) -> [[TaskItem]] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? now
        let lists = RoutineLists.linkedNames
        func minute(_ t: TaskItem) -> Int { t.dueDate.map { cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) } ?? 0 }
        func part(_ m: Int) -> Int { m < 720 ? 0 : m < 1020 ? 1 : 2 }
        let candidates = open.filter { t in
            !t.isDone && !t.isSomeday && t.hasDueTime && [.daily, .weekly].contains(t.recurrence?.frequency) && !lists.contains(t.listName)
                && (t.dueDate.map { $0 >= start && $0 < end } ?? false)
        }
        .sorted { minute($0) < minute($1) }

        var out: [[TaskItem]] = []
        var run: [TaskItem] = []
        func close() { if run.count >= 3 { out.append(run) }; run = [] }
        for t in candidates {
            if let last = run.last {
                let gap = minute(t) - (minute(last) + ADHDCoach.minutes(last))
                if gap > 20 || minute(t) - minute(last) > 90 || part(minute(t)) != part(minute(last)) { close() }
            }
            run.append(t)
        }
        close()
        let seen = Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? [])
        return out.filter { !seen.contains(fingerprint($0)) }
    }

    /// Folds what it finds. Returns the routines it made.
    @discardableResult
    static func run(_ open: [TaskItem], ctx: ModelContext) -> [Routine] {
        var made: [Routine] = []
        for g in groups(open) {
            remember(g)
            if let r = RoutineFit.newRoutine(from: g, ctx: ctx, auto: true) { made.append(r) }
        }
        return made
    }

    private static func fingerprint(_ ts: [TaskItem]) -> String { ts.map { NoteText.fold($0.title) }.sorted().joined(separator: "|") }
    private static func remember(_ ts: [TaskItem]) {
        var seen = UserDefaults.standard.stringArray(forKey: seenKey) ?? []
        seen.append(fingerprint(ts))
        UserDefaults.standard.set(Array(seen.suffix(100)), forKey: seenKey)
    }
}
