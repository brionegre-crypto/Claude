import SwiftUI
import SwiftData
import EventKit
import EventKitUI

/// TickTick-style calendar: Day / Week / Month with events from EVERY calendar on the phone
/// and Keel tasks side by side. Tap empty time to add an event, tap an event to see/edit/RSVP,
/// long-press and drag to reschedule.
enum CalendarMode: String, CaseIterable, Identifiable {
    case glance = "Glance", day = "Day", week = "Week", month = "Month"       // Glance: the week as seven lanes (the default)
    var id: String { rawValue }
}

struct EventRef: Identifiable { let id = UUID(); let event: EKEvent }

/// "Share my availability": the free times are worked out when you share, not on every redraw of the Calendar
/// (the menu's contents are built with the screen, so the text used to be recomputed each time).
struct AvailabilityShare: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (_: AvailabilityShare) in await MainActor.run { Availability.text() } }
    }
}
struct EventDraft: Identifiable { let id = UUID(); let event: EKEvent?; let start: Date? }

struct CalendarView: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var tasks: [TaskItem]
    @AppStorage("calendar.mode") private var modeRaw = CalendarMode.glance.rawValue
    @AppStorage("calendar.glance.v1") private var glanceIntroduced = false
    @State private var chartRoom = false
    @AppStorage("calendar.hidden") private var hiddenRaw = ""
    @State private var anchor = Calendar.current.startOfDay(for: Date())
    @State private var dayOpened = Calendar.current.startOfDay(for: Date())
    @AppStorage(Custom.calendarDensityKey) private var density = 1.0      // hour height; pinch to change
    @State private var pinchStart: Double?
    @State private var events: [EKEvent] = []
    @State private var loadedAt: Date?
    @State private var draft: EventDraft?
    @State private var viewing: EventRef?
    @State private var openTask: TaskItem?
    @State private var showCalendars = false
    @State private var newTaskDate: Date?
    @State private var message: String?
    @State private var taskGroup: TaskGroupRef?
    @State private var showQuick = false
    @State private var quickText = ""
    @State private var planning = false
    @State private var planningWeek = false
    @AppStorage("calendar.showTasks") private var showTasks = true
    @AppStorage(ScreenDesign.calendar.layoutKey) private var layoutRaw = CalendarLayout.standard.rawValue
    @AppStorage(ChartPrefs.key) private var prefsRaw = ""
    @AppStorage(ChartPrefs.spansKey) private var spansRaw = ""
    @State private var store = ChartEvents()      // every month you've scrolled to
    @State private var revision = 0
    @State private var jump = 0
    @State private var filling: FillGap?
    @Environment(\.colorScheme) private var scheme

    private let cal = Calendar.current
    private var layout: CalendarLayout { CalendarLayout(rawValue: layoutRaw) ?? .standard }
    private var designed: Bool { layout != .original }
    private var span: ChartSpan { ChartMath.span(spansRaw, layout: layout.key).flatMap(ChartSpan.init(rawValue:)) ?? layout.opensOn }
    private func setSpan(_ s: ChartSpan) {
        withAnimation(DS.spring) { spansRaw = ChartMath.setting(spansRaw, layout: layout.key, to: s.rawValue) }
        Haptics.tap()
    }
    private var mode: CalendarMode { CalendarMode(rawValue: modeRaw) ?? .glance }
    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }

    private var visibleDays: [Date] {
        if designed { return designedDays }
        switch mode {
        case .day: return [anchor]
        case .week, .glance:
            let start = cal.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
            return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        case .month:
            let first = cal.date(from: cal.dateComponents([.year, .month], from: anchor)) ?? anchor
            let start = cal.dateInterval(of: .weekOfYear, for: first)?.start ?? first
            return (0..<42).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        }
    }

    /// What a design needs loaded: the week you're in and, on a day, the days after it; six weeks for a month.
    private var designedDays: [Date] {
        let week = cal.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
        switch span {
        case .week: return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week) }
        case .month:
            let first = cal.date(from: cal.dateComponents([.year, .month], from: anchor)) ?? anchor
            let start = cal.dateInterval(of: .weekOfYear, for: first)?.start ?? first
            return (0..<42).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        case .day:
            let into = cal.dateComponents([.day], from: week, to: anchor).day ?? 0
            return (0..<max(7, into + 5)).compactMap { cal.date(byAdding: .day, value: $0, to: week) }
        }
    }

    private var title: String {
        if designed { return Custom.name("Tide chart", plain: "Calendar") }
        switch mode {
        case .day: return anchor.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .glance:
            return cal.isDate(anchor, equalTo: Date(), toGranularity: .weekOfYear) ? "This week"
                : "Week of " + (cal.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor).formatted(.dateTime.month(.abbreviated).day())
        case .week, .month: return anchor.formatted(.dateTime.month(.wide).year())
        }
    }

    var body: some View {
        NavigationStack {
            page
            .sheet(item: $draft) { d in
                EventEditor(event: d.event, start: d.start) { draft = nil; load() }.ignoresSafeArea()
            }
            .sheet(item: $viewing) { ref in
                EventSheet(event: ref.event) { viewing = nil; load() }
            }
            .sheet(item: $openTask) { t in NavigationStack { TaskDetailView(task: t).macClose() } }
            .sheet(item: $filling, onDismiss: { load() }) { FillOpenWaterSheet(gap: $0) }
            .sheet(isPresented: $showCalendars) { CalendarPicker(hiddenRaw: $hiddenRaw) }
            .sheet(isPresented: $chartRoom) {
                ChartRoomSheet(showTasks: $showTasks,
                               goToday: { withAnimation(DS.spring) { show(Date()) } },
                               chooseCalendars: { showCalendars = true },
                               planDay: { planning = true },
                               planWeek: { planningWeek = true })
            }
            .sheet(isPresented: $planning, onDismiss: { load() }) { DayPlannerView() }
            .sheet(isPresented: $planningWeek, onDismiss: { load() }) { PlanMyWeekView() }
            .sheet(item: $taskGroup) { TaskGroupSheet(tasks: $0.tasks) }
            .alert("Quick event", isPresented: $showQuick) {
                TextField("Lunch with Sam Thu 1pm for 90 min", text: $quickText)
                Button("Add") {
                    if let p = try? QuickEvent.create(quickText) {
                        flash("Added “\(p.title)” · \(p.start.formatted(date: .abbreviated, time: p.allDay ? .omitted : .shortened))")
                        anchor = Calendar.current.startOfDay(for: p.start)
                        Haptics.success()
                    } else {
                        flash("Add a day or time, like “tomorrow 3pm”")
                    }
                    quickText = ""
                    load()
                }
                Button("Cancel", role: .cancel) { quickText = "" }
            } message: { Text("Type it like you'd say it.") }
            .sheet(item: Binding(get: { newTaskDate.map { DateBox(date: $0) } }, set: { newTaskDate = $0?.date })) { box in
                QuickTaskSheet(date: box.date)
            }
            .overlay(alignment: .bottom) {
                if let message {
                    Text(message).font(DS.Font.caption).padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.s)
                        .glassEffect(.regular, in: Capsule()).padding(.bottom, DS.Space.l)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    /// Glance, Day, Week and Month, as they were before the designs.
    @ViewBuilder private var originalPage: some View {
        switch mode {
        case .glance:
            WeekGlanceView(days: visibleDays, events: events, tasks: showTasks ? tasks : [],
                           onTapEvent: { viewing = EventRef(event: $0) },
                           onTapTask: { openTask = $0 },
                           onChanged: { load() })
        case .day, .week:
            TimelineGrid(days: visibleDays, events: events, tasks: showTasks ? tasks : [],
                         onTapSlot: { draft = EventDraft(event: nil, start: $0) },
                         onTapEvent: { viewing = EventRef(event: $0) },
                         onTapTask: { openTask = $0 },
                         onTapTaskGroup: { taskGroup = TaskGroupRef(tasks: $0) },
                         onTapDay: { anchor = $0; modeRaw = CalendarMode.day.rawValue },
                         onMoveEvent: moveEvent, onMoveTask: moveTask,
                         onTapOpenWater: { planning = true })
        case .month:
            ScrollView {
                MonthGrid(days: visibleDays, month: anchor, selected: anchor, events: events, tasks: showTasks ? tasks : []) { day in
                    withAnimation(DS.spring) { anchor = day }
                    Haptics.tap()
                }
                .padding(.horizontal, DS.Space.s)
                DayAgenda(day: anchor, events: events, tasks: tasks,
                          onTapEvent: { viewing = EventRef(event: $0) },
                          onTapTask: { openTask = $0 })
                    .padding()
            }
        }
    }

    private var designedPage: some View {
        ChartHost(layout: layout, prefs: ChartPrefs.decode(prefsRaw), span: span, dates: visibleDays, anchor: anchor, events: events, tasks: showTasks ? tasks : [],
                  setSpan: setSpan, step: step,
                  go: show, store: store, revision: revision, jump: jump,
                  actions: ChartActions(events: { events + store.loaded }, act: taskDo,
                                        openEvent: { viewing = EventRef(event: $0) },
                                        new: { draft = EventDraft(event: nil, start: $0) },
                                        openDay: { d in setSpan(.day); anchor = cal.startOfDay(for: d) },
                                        fill: { filling = $0 },
                                        moveEvent: moveEvent))
    }

    private var taskDo: TaskDo {
        TaskDo(ctx: ctx, start: { t in
            if let t { NowTimer.start(t, ctx: ctx); try? ctx.save() }
            AppRouter.shared.showFocus = true
            Haptics.tap()
        }, open: { openTask = $0 }, changed: { load() })
    }

    private var barScheme: ColorScheme {
        guard let look else { return scheme }
        return look.dark ? .dark : .light
    }
    /// The bar at the top takes the design's color, and its light or dark.
    private var look: DesignLook? { designed ? layout.look(ChartPrefs.decode(prefsRaw), system: scheme == .dark, now: Date()) : nil }

    /// The page itself, its gestures and when it reloads; `body` adds the sheets.
    private var page: some View {
        VStack(spacing: 0) {
            if !designed { header }
            if let first = visibleDays.first, let last = visibleDays.last { TeamCalendarStrip(from: first, to: last.addingTimeInterval(86_400)).environment(\.colorScheme, barScheme) }
            if designed { designedPage } else { originalPage }
        }
        // Like Apple's Calendar: swipe left or right to go to the next or previous day, week or month,
        // and pinch the timeline to make hours taller or shorter. Moving an event never also turns the page.
        .simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { v in
                    guard Date().timeIntervalSince(CalendarSwipe.movingEvent) > 0.6 else { return }
                    let dx = v.translation.width, dy = v.translation.height
                    guard abs(dx) > 90, abs(dx) > abs(dy) * 2.2, abs(v.predictedEndTranslation.width) > 160 else { return }
                    step(dx < 0 ? 1 : -1)
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { v in
                    guard designed ? span != .month : mode != .month else { return }
                    if pinchStart == nil { pinchStart = density }
                    let next = min(1.8, max(0.6, (pinchStart ?? 1) * v.magnification))
                    if abs(next - density) > 0.03 { density = next }      // fewer redraws while pinching
                }
                .onEnded { _ in pinchStart = nil; Haptics.tap() }
        )
        .modifier(ChartBackdrop(look: look))
        .navigationTitle(!designed && PaletteCache.look == .chart && Custom.nauticalNames ? "Tide chart · " + title : title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { tools }
        .task {
            if !CalendarService.shared.hasCalendarAccess { await CalendarService.shared.requestAccess() }
            // Coming back to this tab: changes already arrive through EKEventStoreChanged, so only reload
            // when it's been a while, and after the tab has finished appearing (no hitch on switching).
            if let at = loadedAt, Date().timeIntervalSince(at) < 120, !events.isEmpty { return }
            if loadedAt != nil { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            load()
        }
        .onAppear {
            // The week at a glance becomes the calendar's home view once; your own choice is kept after that.
            if !glanceIntroduced { glanceIntroduced = true; modeRaw = CalendarMode.glance.rawValue }
        }
        .onChange(of: anchor) { loadVisible() }
        .onChange(of: layoutRaw) { load() }
        .onChange(of: spansRaw) { load() }
        .onChange(of: modeRaw) { load() }
        .onChange(of: hiddenRaw) { load() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in load() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in newDay() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in newDay() }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            // Every calendar tool as a tile (the Chart room), instead of a long menu.
            Button { chartRoom = true; Haptics.tap() } label: { Image(systemName: "square.grid.3x3") }
                .accessibilityLabel(Custom.name("Chart room: every calendar tool", plain: "Every calendar tool"))
        }
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker("Layout", selection: $layoutRaw) { ForEach(CalendarLayout.allCases) { l in Label(l.title, systemImage: l.icon).tag(l.rawValue) } }
                    .pickerStyle(.inline)
            } label: { Image(systemName: "rectangle.3.group") }
                .accessibilityLabel("Calendar layout: \(layout.title)")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Quick event…", systemImage: "text.bubble") { showQuick = true }
                Button("New event", systemImage: "calendar.badge.plus") { draft = EventDraft(event: nil, start: defaultNewStart()) }
                Menu("From template", systemImage: "square.on.square") {
                    ForEach(EventTemplate.all) { t in
                        Button("\(t.title) · \(t.minutes) min") {
                            let start = defaultNewStart()
                            draft = EventDraft(event: t.makeEvent(start: start), start: start)
                        }
                    }
                }
                Button("New task", systemImage: "checklist") { newTaskDate = defaultNewStart() }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Add")
        }
        ToolbarItem(placement: .topBarTrailing) { PageSettingsButton(page: .calendar) }       // always last: the far right
    }

    private var header: some View {
        HStack(spacing: DS.Space.s) {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous")
            Text(ChartMath.away(anchor, unit: stepUnit, now: Date())).font(DS.Font.caption).lineLimit(1).minimumScaleFactor(0.7).accessibilityIdentifier("calendar.where")
            Button { step(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next")
            if !cal.isDateInToday(anchor) {
                Button { withAnimation(DS.spring) { anchor = cal.startOfDay(for: Date()) }; Haptics.tap() } label: { Image(systemName: "arrow.uturn.backward") }
                    .accessibilityLabel("Back to today").accessibilityIdentifier("calendar.today")
            }
            Spacer()
            Picker("View", selection: $modeRaw) {
                ForEach(CalendarMode.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).frame(maxWidth: 290)
        }
        .padding(.horizontal).padding(.vertical, DS.Space.s)
    }

    /// What one tap on an arrow moves by.
    private var stepUnit: Calendar.Component {
        if designed { return span.unit }
        switch mode { case .day: return .day; case .week, .glance: return .weekOfYear; case .month: return .month }
    }
    private func step(_ dir: Int) {
        // From the month you've scrolled to, which may not be the one with the day you picked.
        let from = designed && span == .month ? store.shown ?? anchor : anchor
        withAnimation(DS.spring) { show(ChartMath.step(from, by: dir, unit: stepUnit, now: Date())) }
        Haptics.tap()
    }
    private func show(_ day: Date) { anchor = cal.startOfDay(for: day); jump += 1 }

    /// Left open overnight, the calendar was still on yesterday. If you were on today, it moves on with the day.
    private func newDay() {
        let today = cal.startOfDay(for: Date())
        guard today != dayOpened else { return }
        if anchor == dayOpened { anchor = today }
        dayOpened = today
    }

    private func defaultNewStart() -> Date {
        let base = cal.isDateInToday(anchor) ? Date() : (cal.date(bySettingHour: 9, minute: 0, second: 0, of: anchor) ?? anchor)
        let minute = cal.component(.minute, from: base)
        return cal.date(byAdding: .minute, value: (30 - minute % 30) % 30, to: base) ?? base
    }

    /// Something changed: read everything again.
    private func load() {
        CalendarService.shared.invalidateEvents()
        store.forget()
        ChartLinks.forget()
        revision += 1
        loadVisible()
    }

    private func loadVisible() {
        guard let first = visibleDays.first, let last = visibleDays.last,
              let end = cal.date(byAdding: .day, value: 1, to: last) else { return }
        let hiddenIds = hidden
        let fresh = CalendarService.shared.events(from: first, to: end)
            .filter { $0.calendar != nil && !hiddenIds.contains($0.calendar.calendarIdentifier) }
        loadedAt = Date()
        events = fresh
    }

    private func moveEvent(_ e: EKEvent, to start: Date) {
        let old = e.startDate
        do {
            try CalendarService.shared.move(e, to: start)
            Haptics.success()
            if let old, old != start {
                UndoCenter.shared.offer("Moved to \(start.formatted(.dateTime.weekday(.wide).hour().minute()))", undo: { try? CalendarService.shared.move(e, to: old); load() })
            }
        } catch {
            flash("“\(e.calendar?.title ?? "This calendar")” is read-only")
        }
        load()
    }

    private func moveTask(_ t: TaskItem, to start: Date) {
        t.dueDate = start
        t.updatedAt = Date()
        try? CalendarService.shared.push(t)
        Haptics.success()
    }

    private func flash(_ text: String) {
        withAnimation { message = text }
        Task { try? await Task.sleep(for: .seconds(2)); withAnimation { message = nil } }
    }
}

/// The original calendar's background, or a design's own page color with its top bar to match.
private struct ChartBackdrop: ViewModifier {
    let look: DesignLook?
    @ViewBuilder func body(content: Content) -> some View {
        if let look {
            content.background(look.page.ignoresSafeArea())
                .toolbarBackground(look.page, for: .navigationBar)
                .toolbarBackgroundVisibility(.visible, for: .navigationBar)       // solid, or the days show through the title and buttons
                .scrollEdgeEffectStyle(.hard, for: .top)
                .toolbarColorScheme(look.dark ? .dark : .light, for: .navigationBar)
        } else { content.premiumBackground(DS.Palette.meeting) }
    }
}

private struct DateBox: Identifiable { let id = UUID(); let date: Date }

// MARK: - Shared helpers

extension TaskItem {
    /// A task shows as a time block when its due date has a time (not midnight) and it isn't already
    /// time-blocked onto the Keel calendar (that event is drawn instead, so it never appears twice).
    var timelineStart: Date? {
        guard scheduledBlockStart == nil, let due = dueDate else { return nil }
        let c = Calendar.current.dateComponents([.hour, .minute], from: due)
        return (c.hour == 0 && c.minute == 0) ? nil : due
    }
}

extension EKEvent {
    var stableId: String { "\(calendarItemIdentifier)|\(startDate.timeIntervalSince1970)" }
    var color: Color { Color(cgColor: calendar.cgColor) }
}

// MARK: - Day / Week timeline

/// One thing on the timeline: an event, a task, or several tasks due around the same time.
struct TimelineItem: Identifiable {
    enum Kind { case event(EKEvent), task(TaskItem), tasks([TaskItem]) }
    let id: String
    let kind: Kind
    let start: Date
    let end: Date          // visual end (never shorter than a readable card)
    var lane = 0
    var lanes = 1

    var isTask: Bool { if case .event = kind { return false }; return true }
}

enum TimelineLayout {
    /// Builds a day's items so nothing ever draws on top of anything else:
    /// tasks due in the same slot become one pill, crowded clusters fold their tasks into a single
    /// "N tasks" pill, and every overlapping cluster is split into side-by-side lanes.
    static func items(day: Date, events: [EKEvent], tasks: [TaskItem], hourHeight: CGFloat, maxLanes: Int, slotMinutes: Int) -> [TimelineItem] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = dayStart.addingTimeInterval(86_400)
        let minLength = TimeInterval(30 / hourHeight * 3600)          // ~30pt tall at minimum
        func visualEnd(_ s: Date, _ e: Date) -> Date { min(max(e, s.addingTimeInterval(minLength)), dayEnd) }

        var eventItems: [TimelineItem] = events
            .filter { !$0.isAllDay && $0.startDate < dayEnd && $0.endDate > dayStart }
            .map { e in
                let s = max(e.startDate, dayStart)
                return TimelineItem(id: "e|" + e.stableId, kind: .event(e), start: s, end: visualEnd(s, e.endDate))
            }

        let timed = tasks.filter { t in t.timelineStart.map { $0 >= dayStart && $0 < dayEnd } == true }
        let slot = TimeInterval(slotMinutes * 60)
        let bySlot = Dictionary(grouping: timed) { t in
            Date(timeIntervalSinceReferenceDate: floor((t.timelineStart ?? dayStart).timeIntervalSinceReferenceDate / slot) * slot)
        }
        var taskItems: [TimelineItem] = bySlot.map { key, group in
            let sorted = group.sorted { ($0.timelineStart ?? key, -$0.priority.rawValue) < ($1.timelineStart ?? key, -$1.priority.rawValue) }
            let s = sorted.first?.timelineStart ?? key
            if sorted.count == 1, let t = sorted.first {
                let length = TimeInterval((t.estimatedMinutes ?? 0) * 60)
                return TimelineItem(id: "t|\(t.id)", kind: .task(t), start: s, end: visualEnd(s, s.addingTimeInterval(length)))
            }
            return TimelineItem(id: "g|\(key.timeIntervalSince1970)", kind: .tasks(sorted), start: s, end: visualEnd(s, s))
        }

        // Fold tasks in clusters that would need too many lanes into one pill per cluster.
        var all = eventItems + taskItems
        for cluster in clusters(all) where laneCount(cluster) > maxLanes {
            let clusterTasks = cluster.filter(\.isTask)
            guard clusterTasks.count > 1 else { continue }
            let ids = Set(clusterTasks.map(\.id))
            let folded: [TaskItem] = clusterTasks.flatMap { item -> [TaskItem] in
                switch item.kind { case .task(let t): [t]; case .tasks(let ts): ts; case .event: [] }
            }
            let s = clusterTasks.map(\.start).min() ?? dayStart
            taskItems.removeAll { ids.contains($0.id) }
            taskItems.append(TimelineItem(id: "f|\(s.timeIntervalSince1970)", kind: .tasks(folded), start: s, end: visualEnd(s, s)))
        }
        eventItems.sort { $0.start < $1.start }
        all = eventItems + taskItems

        // Assign lanes within each overlap cluster.
        var out: [TimelineItem] = []
        for cluster in clusters(all) {
            var laneEnds: [Date] = []
            var placed: [TimelineItem] = []
            for var item in cluster {
                if let free = laneEnds.firstIndex(where: { $0 <= item.start }) {
                    item.lane = free; laneEnds[free] = item.end
                } else {
                    item.lane = laneEnds.count; laneEnds.append(item.end)
                }
                placed.append(item)
            }
            out += placed.map { var i = $0; i.lanes = max(1, laneEnds.count); return i }
        }
        return out
    }

    /// Groups items that overlap (directly or through each other), sorted by start, longest first.
    static func clusters(_ items: [TimelineItem]) -> [[TimelineItem]] {
        let sorted = items.sorted { $0.start == $1.start ? $0.end > $1.end : $0.start < $1.start }
        var result: [[TimelineItem]] = []
        var current: [TimelineItem] = []
        var currentEnd = Date.distantPast
        for item in sorted {
            if !current.isEmpty && item.start >= currentEnd { result.append(current); current = [] ; currentEnd = .distantPast }
            current.append(item)
            currentEnd = max(currentEnd, item.end)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    static func laneCount(_ cluster: [TimelineItem]) -> Int {
        var laneEnds: [Date] = []
        for item in cluster {
            if let free = laneEnds.firstIndex(where: { $0 <= item.start }) { laneEnds[free] = item.end } else { laneEnds.append(item.end) }
        }
        return laneEnds.count
    }
}

struct TimelineGrid: View {
    let days: [Date]
    let events: [EKEvent]
    let tasks: [TaskItem]
    var onTapSlot: (Date) -> Void
    var onTapEvent: (EKEvent) -> Void
    var onTapTask: (TaskItem) -> Void
    var onTapTaskGroup: ([TaskItem]) -> Void
    var onTapDay: (Date) -> Void
    var onMoveEvent: (EKEvent, Date) -> Void
    var onMoveTask: (TaskItem, Date) -> Void
    /// Tide chart: tapping today's "open water" opens the day planner, where you drag tasks onto free hours.
    var onTapOpenWater: (() -> Void)? = nil

    @State private var allDayExpanded = false
    @State private var scrolledFor: Date?
    private let cal = Calendar.current
    private var isDay: Bool { days.count == 1 }
    @AppStorage(Custom.calendarDensityKey) private var density = 1.0      // live, so a pinch resizes hours as you pinch
    private var hourHeight: CGFloat { (isDay ? 64 : 52) * CGFloat(density > 0 ? density : 1) }      // Customize → Calendar → Hour height
    private let gutter: CGFloat = 46
    /// Per-update cache: each day's timed tasks and laid-out items are worked out once, not per column per pass.
    @State private var memo = RenderMemo()

    /// Open tasks with a time on the timeline, grouped by day (one pass, instead of one per day column).
    private var timedByDay: [Date: [TaskItem]] {
        memo.get("timedByDay") {
            var out: [Date: [TaskItem]] = [:]
            for t in tasks { if let s = t.timelineStart { out[cal.startOfDay(for: s), default: []].append(t) } }
            return out
        }
    }

    var body: some View {
        let _ = memo.reset()
        GeometryReader { geo in
            let colWidth = (geo.size.width - gutter - 4) / CGFloat(max(days.count, 1))
            VStack(spacing: 0) {
                if !isDay { dayHeader(colWidth) }
                allDayRow(colWidth)
                Rectangle().fill(DS.Palette.inkSoft.opacity(0.15)).frame(height: 0.5)
                ScrollViewReader { proxy in
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            hourRows
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { p in
                                    guard p.x > gutter else { return }
                                    let dayIndex = min(days.count - 1, Int((p.x - gutter) / colWidth))
                                    let minutes = Int(p.y / hourHeight * 60) / 30 * 30
                                    if let d = cal.date(byAdding: .minute, value: minutes, to: cal.startOfDay(for: days[dayIndex])) {
                                        onTapSlot(d)
                                    }
                                }
                            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                                dayColumn(day: day, index: i, colWidth: colWidth)
                            }
                            nowLine(colWidth)
                        }
                        .padding(.bottom, 80)        // room above the Focus bar
                    }
                    .contentMargins(.top, 10, for: .scrollContent)   // hour labels sit slightly above their line; don't clip the top one
                    // Jump to "now" once, and when you move to other days: never again on coming back to the tab,
                    // which made the grid visibly snap from where you left it.
                    .onAppear {
                        guard scrolledFor != days.first else { return }
                        scrolledFor = days.first
                        proxy.scrollTo(max(0, cal.component(.hour, from: Date()) - 1), anchor: .top)
                    }
                    .onChange(of: days.first) { _, first in
                        scrolledFor = first
                        proxy.scrollTo(max(0, cal.component(.hour, from: Date()) - 1), anchor: .top)
                    }
                }
            }
        }
    }

    private func dayHeader(_ colWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            // Zero height: a bare Color takes all the height it's offered, which pushed the week grid halfway down.
            Color.clear.frame(width: gutter, height: 0)
            ForEach(days, id: \.self) { day in
                let today = cal.isDateInToday(day)
                Button { onTapDay(day) } label: {
                    VStack(spacing: 3) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                            .scaledFont(size: 10, weight: .semibold, design: .rounded, maxScale: 1.4)
                            .foregroundStyle(today ? DS.Palette.accent : DS.Palette.inkSoft)
                        Text(day.formatted(.dateTime.day()))
                            .scaledFont(size: 16, weight: today ? .bold : .medium, design: .rounded, maxScale: 1.4)
                            .frame(width: 30, height: 30)
                            .background(today ? DS.Palette.accent : .clear, in: Circle())
                            .foregroundStyle(today ? .white : DS.Palette.ink)
                    }
                    .frame(width: colWidth)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, DS.Space.xs)
    }

    /// All-day events (duplicates from overlapping holiday calendars merged) and date-only tasks.
    private func allDayRow(_ colWidth: CGFloat) -> some View {
        let limit = allDayExpanded ? 12 : (isDay ? 2 : 2)
        let perDay: [(events: [EKEvent], tasks: [TaskItem])] = days.map { day in
            var seen = Set<String>()
            let evs = events.filter { $0.isAllDay && overlaps($0, day) }
                .filter { seen.insert(($0.title ?? "").lowercased()).inserted }
            let ts = tasks.filter { t in t.timelineStart == nil && t.scheduledBlockStart == nil && t.dueDate.map { cal.isDate($0, inSameDayAs: day) } == true }
            return (evs, ts)
        }
        let anyOverflow = perDay.contains { $0.events.count + $0.tasks.count > 2 }
        let isEmpty = perDay.allSatisfy { $0.events.isEmpty && $0.tasks.isEmpty }
        return Group {
            if !isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    Text("all-day").scaledFont(size: 10, weight: .medium, maxScale: 1.4).foregroundStyle(DS.Palette.inkSoft)
                        .frame(width: gutter - 6, alignment: .trailing).padding(.trailing, 6).padding(.top, 5)
                    ForEach(Array(perDay.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(entry.events.prefix(limit), id: \.stableId) { e in
                                AllDayChip(title: e.title ?? "Event", color: e.color, isTask: false, compact: !isDay)
                                    .onTapGesture { onTapEvent(e) }
                            }
                            ForEach(entry.tasks.prefix(max(0, limit - min(entry.events.count, limit)))) { t in
                                AllDayChip(title: t.title, color: DS.Palette.accent, isTask: true, compact: !isDay)
                                    .onTapGesture { onTapTask(t) }
                            }
                            let extra = entry.events.count + entry.tasks.count - limit
                            if extra > 0 {
                                Text("+\(extra) more").scaledFont(size: 10, weight: .medium, maxScale: 1.4).foregroundStyle(DS.Palette.accent)
                            }
                        }
                        .frame(width: colWidth - 2, alignment: .topLeading)
                        .padding(.horizontal, 1)
                    }
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .onTapGesture { if anyOverflow { withAnimation(DS.spring) { allDayExpanded.toggle() } } }
            }
        }
    }

    private var hourRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                HStack(alignment: .top, spacing: 0) {
                    Text(hourLabel(h))
                        .scaledFont(size: 10, weight: .medium, design: Nautical.usesMono ? .monospaced : .rounded, maxScale: 1.4)
                        .foregroundStyle(DS.Palette.inkSoft.opacity(0.8))
                        .frame(width: gutter - 8, alignment: .trailing)
                        .padding(.trailing, 8)
                        .offset(y: -7)
                    VStack(spacing: 0) {
                        ThemedHourLine()
                        Spacer()
                    }
                }
                .frame(height: hourHeight)
                .id(h)
            }
        }
    }

    /// "1 PM" … "11 PM", formatted once (per locale) instead of 24 date formats on every redraw of the grid.
    private static var hourLabels: (locale: String, labels: [String])?
    private func hourLabel(_ h: Int) -> String {
        let locale = Locale.current.identifier
        if Self.hourLabels?.locale != locale {
            Self.hourLabels = (locale, (0..<24).map { h in
                guard h > 0, let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) else { return "" }
                return d.formatted(.dateTime.hour())
            })
        }
        return Self.hourLabels?.labels[h] ?? ""
    }

    @ViewBuilder
    private func dayColumn(day: Date, index: Int, colWidth: CGFloat) -> some View {
        let items = TimelineLayout.items(day: day, events: events, tasks: timedByDay[cal.startOfDay(for: day)] ?? [], hourHeight: hourHeight,
                                         maxLanes: isDay ? 3 : 2, slotMinutes: isDay ? 15 : 30)
        let dayStart = cal.startOfDay(for: day)
        let x0 = gutter + CGFloat(index) * colWidth + 2

        // Chart Table: tasks are numbered waypoints in time order; free stretches are labelled "open water".
        let chart = PaletteCache.look == .chart
        let numbers: [String: Int] = chart
            ? Dictionary(items.filter(\.isTask).sorted { $0.start < $1.start }.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { a, _ in a })
            : [:]
        ForEach(items) { item in
            let laneWidth = (colWidth - 4) / CGFloat(item.lanes)
            let y = CGFloat(item.start.timeIntervalSince(dayStart) / 3600) * hourHeight + 1
            let h = max(26, CGFloat(item.end.timeIntervalSince(item.start) / 3600) * hourHeight - 2)
            itemView(item, height: h, colWidth: colWidth)
                .environment(\.waypointNumber, numbers[item.id])
                .frame(width: laneWidth - 2, height: h)
                .offset(x: x0 + CGFloat(item.lane) * laneWidth, y: y)
        }
        if chart && colWidth > 90 {
            ForEach(OpenWater.gaps(items: items, day: day), id: \.start) { gap in
                let y = CGFloat(gap.start.timeIntervalSince(dayStart) / 3600) * hourHeight
                let hrs = gap.duration / 3600
                let canPlan = cal.isDateInToday(day) && onTapOpenWater != nil
                let label = "open water · \(hrs >= 2 ? "\(Int(hrs)) h" : hrs >= 1 ? "1 h" : "\(Int(gap.duration / 60)) min")"
                Button { onTapOpenWater?(); Haptics.tap() } label: {
                    HStack(spacing: 4) {
                        Text(label).font(.system(size: 11, design: .serif).italic())
                        if canPlan { Text("· drop a task here ›").font(.system(size: 10, weight: .medium)).foregroundStyle(Nautical.chartRed.opacity(0.8)) }
                    }
                    .foregroundStyle(DS.Palette.inkSoft.opacity(0.8))
                    .frame(width: colWidth - 8, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canPlan)
                .offset(x: x0 + 6, y: y + min(CGFloat(hrs) * hourHeight / 2 - 7, 18))
                .accessibilityLabel(label)
                .accessibilityHint(canPlan ? "Opens the day planner to drag a task into this time" : "")
            }
        }
    }

    @ViewBuilder
    private func itemView(_ item: TimelineItem, height: CGFloat, colWidth: CGFloat) -> some View {
        switch item.kind {
        case .event(let e):
            DraggableBlock(hourHeight: hourHeight, colWidth: colWidth, onTap: { onTapEvent(e) },
                           onDrop: { dDays, dMin in shift(e.startDate, dDays, dMin).map { onMoveEvent(e, $0) } }) {
                EventCard(title: e.title ?? "Event", start: e.startDate, end: e.endDate, color: e.color,
                          compact: !isDay, height: height)
            }
        case .task(let t):
            DraggableBlock(hourHeight: hourHeight, colWidth: colWidth, onTap: { onTapTask(t) },
                           onDrop: { dDays, dMin in shift(t.timelineStart ?? Date(), dDays, dMin).map { onMoveTask(t, $0) } }) {
                TaskPill(task: t, compact: !isDay)
            }
        case .tasks(let ts):
            TaskGroupPill(tasks: ts, compact: !isDay)
                .onTapGesture { onTapTaskGroup(ts) }
        }
    }

    private func shift(_ date: Date, _ days: Int, _ minutes: Int) -> Date? {
        cal.date(byAdding: .minute, value: minutes, to: date).flatMap { cal.date(byAdding: .day, value: days, to: $0) }
    }

    @ViewBuilder
    private func nowLine(_ colWidth: CGFloat) -> some View {
        if let i = days.firstIndex(where: { cal.isDateInToday($0) }) {
            let y = CGFloat(Date().timeIntervalSince(cal.startOfDay(for: Date())) / 3600) * hourHeight
            HStack(spacing: 0) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                Rectangle().fill(Color.red).frame(height: 1.5)
            }
            .frame(width: colWidth + 6)
            .offset(x: gutter + CGFloat(i) * colWidth - 4, y: y - 4.5)
            .allowsHitTesting(false)
            .shadow(color: .red.opacity(0.4), radius: 3)
        }
    }

    private func overlaps(_ e: EKEvent, _ day: Date) -> Bool {
        let s = cal.startOfDay(for: day)
        return e.startDate < s.addingTimeInterval(86_400) && e.endDate > s
    }
}

/// Tap to open; long-press then drag to move. Snaps to 15 minutes and whole days.
struct DraggableBlock<Content: View>: View {
    let hourHeight: CGFloat
    let colWidth: CGFloat
    var onTap: () -> Void
    var onDrop: (_ days: Int, _ minutes: Int) -> Void
    @ViewBuilder var content: Content

    @GestureState private var drag: CGSize = .zero
    @State private var lifted = false

    var body: some View {
        content
            .scaleEffect(lifted ? 1.03 : 1)
            .shadow(color: .black.opacity(lifted ? 0.25 : 0), radius: 10, y: 6)
            .offset(drag)
            .zIndex(lifted ? 10 : 0)
            .onTapGesture(perform: onTap)
            .gesture(
                LongPressGesture(minimumDuration: 0.3)
                    .onEnded { _ in withAnimation(DS.spring) { lifted = true }; CalendarSwipe.movingEvent = Date(); Haptics.tap() }
                    .sequenced(before: DragGesture())
                    .updating($drag) { value, state, _ in
                        if case .second(true, let d?) = value { state = d.translation }
                    }
                    .onEnded { value in
                        withAnimation(DS.spring) { lifted = false }
                        CalendarSwipe.movingEvent = Date()
                        guard case .second(true, let d?) = value else { return }
                        let minutes = Int((d.translation.height / hourHeight * 60 / 15).rounded()) * 15
                        let days = colWidth > 0 ? Int((d.translation.width / colWidth).rounded()) : 0
                        if minutes != 0 || days != 0 { onDrop(days, minutes) }
                    }
            )
    }
}

/// Solid, readable event card: tinted fill, color bar, title, and time when there's room.
struct EventCard: View {
    let title: String
    let start: Date
    let end: Date
    let color: Color
    let compact: Bool
    let height: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                if height < 40 {
                    Text(compact ? title : "\(title)  ·  \(start.formatted(date: .omitted, time: .shortened))")
                        .lineLimit(1)
                } else {
                    Text(title).lineLimit(compact ? 4 : 3)
                    Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                        .scaledFont(size: compact ? 9 : 11, weight: .medium, maxScale: 1.4)
                        .foregroundStyle(DS.Palette.inkSoft)
                        .lineLimit(1)
                }
            }
            .scaledFont(size: compact ? 10.5 : 13, weight: .semibold, maxScale: 1.4)
            .foregroundStyle(DS.Palette.ink)
            .padding(.horizontal, compact ? 4 : 7)
            .padding(.vertical, compact ? 3 : 5)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ThemedEventBackground(color: color))          // inked note, brass plate, signal block… per theme
        .opacity(Custom.dimPastEvents && end < Date() ? 0.55 : 1)          // Customize → Calendar → Fade events that are over
        .accessibilityElement(children: .combine)
    }
}

/// A single timed task: slim pill with a tappable checkbox.
struct TaskPill: View {
    @Bindable var task: TaskItem
    let compact: Bool
    @Environment(\.waypointNumber) private var waypoint

    var body: some View {
        HStack(spacing: 5) {
            Button {
                TaskActions.setDone(task, true)
                Haptics.success()
            } label: {
                if let n = waypoint, !compact {
                    WaypointBadge(number: n, isNext: n == 1)          // Chart Table: a numbered waypoint
                } else {
                    Image(systemName: "circle")
                        .scaledFont(size: compact ? 10 : 13, weight: .semibold, maxScale: 1.4)
                        .foregroundStyle(task.priority == .none ? DS.Palette.accent : task.priority.color)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(task.title)")
            Text(task.title)
                .scaledFont(size: compact ? 10.5 : 13, weight: waypoint != nil ? .bold : .medium, maxScale: 1.4)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
            if !compact, task.recurrence != nil {
                Image(systemName: "repeat").scaledFont(size: 10, maxScale: 1.4).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .padding(.horizontal, compact ? 4 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, compact ? 4 : 6)
        .background(waypoint != nil ? DS.Palette.elevated.opacity(0.9) : DS.Palette.accent.opacity(0.14), in: .rect(cornerRadius: 8))
        .overlay { if waypoint != nil { RoundedRectangle(cornerRadius: 8).strokeBorder(DS.Palette.ink.opacity(0.45), lineWidth: 1) } }
    }
}

/// Free stretches of an hour or more between 8 AM and 8 PM: "open water" on the Tide chart.
enum OpenWater {
    struct Gap { let start: Date; let duration: TimeInterval }
    static func gaps(items: [TimelineItem], day: Date) -> [Gap] {
        let cal = Calendar.current
        guard let from = cal.date(bySettingHour: 8, minute: 0, second: 0, of: day),
              let to = cal.date(bySettingHour: 20, minute: 0, second: 0, of: day) else { return [] }
        var cursor = cal.isDateInToday(day) ? max(from, Date()) : from
        var out: [Gap] = []
        for it in items.sorted(by: { $0.start < $1.start }) where it.end > cursor {
            if it.start.timeIntervalSince(cursor) >= 3600 && it.start <= to { out.append(Gap(start: cursor, duration: min(it.start, to).timeIntervalSince(cursor))) }
            cursor = max(cursor, it.end)
        }
        if to.timeIntervalSince(cursor) >= 3600 { out.append(Gap(start: cursor, duration: to.timeIntervalSince(cursor))) }
        return out
    }
}

/// Several tasks due around the same time, folded into one pill. Tap for the checklist.
struct TaskGroupPill: View {
    let tasks: [TaskItem]
    let compact: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checklist")
                .scaledFont(size: compact ? 10 : 12, weight: .semibold, maxScale: 1.4)
                .foregroundStyle(DS.Palette.accent)
            Text(compact ? "\(tasks.count) tasks" : (tasks.first?.title ?? "Tasks"))
                .scaledFont(size: compact ? 10.5 : 13, weight: .medium, maxScale: 1.4)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
            if !compact {
                Text("+\(tasks.count - 1)")
                    .scaledFont(size: 11, weight: .bold, design: .rounded, maxScale: 1.4)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(DS.Palette.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, compact ? 4 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, compact ? 4 : 6)
        .background(DS.Palette.accent.opacity(0.14), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.Palette.accent.opacity(0.35), lineWidth: 1))
        .accessibilityLabel("\(tasks.count) tasks")
    }
}

struct AllDayChip: View {
    let title: String
    let color: Color
    let isTask: Bool
    let compact: Bool
    var body: some View {
        HStack(spacing: 4) {
            if isTask { Image(systemName: "circle").scaledFont(size: compact ? 8 : 10, weight: .semibold, maxScale: 1.4).foregroundStyle(color) }
            Text(title).lineLimit(1)
        }
        .scaledFont(size: compact ? 10 : 12, weight: .semibold, maxScale: 1.4)
        .foregroundStyle(DS.Palette.ink)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.22), in: .rect(cornerRadius: 6))
    }
}

/// The checklist behind a "+N" task pill.
struct TaskGroupSheet: View {
    let tasks: [TaskItem]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(tasks) { t in
                    NavigationLink { LazyView(TaskDetailView(task: t)) } label: { TaskRow(task: t) }
                }
            }
            .navigationTitle(tasks.first?.timelineStart?.formatted(date: .omitted, time: .shortened) ?? "Tasks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct TaskGroupRef: Identifiable { let id = UUID(); let tasks: [TaskItem] }

// MARK: - Month

struct MonthGrid: View {
    let days: [Date]
    let month: Date
    let selected: Date
    let events: [EKEvent]
    let tasks: [TaskItem]
    var onSelect: (Date) -> Void
    private let cal = Calendar.current

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        VStack(spacing: DS.Space.xs) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { d in
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(days, id: \.self) { day in
                    let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
                    let isSelected = cal.isDate(day, inSameDayAs: selected)
                    let today = cal.isDateInToday(day)
                    let dayEvents = events.filter { $0.startDate < cal.startOfDay(for: day).addingTimeInterval(86_400) && $0.endDate > cal.startOfDay(for: day) }
                    let dayTasks = tasks.filter { $0.dueDate.map { cal.isDate($0, inSameDayAs: day) } == true }
                    Button { onSelect(day) } label: {
                        VStack(spacing: 3) {
                            Text(day.formatted(.dateTime.day()))
                                .font(.system(.subheadline, design: .rounded, weight: today || isSelected ? .bold : .regular))
                                .frame(width: 30, height: 30)
                                .background(isSelected ? DS.Palette.accent : (today ? DS.Palette.accent.opacity(0.15) : .clear), in: Circle())
                                .foregroundStyle(isSelected ? .white : (inMonth ? DS.Palette.ink : DS.Palette.inkSoft.opacity(0.5)))
                            HStack(spacing: 2) {
                                ForEach(Array(dayEvents.prefix(3).enumerated()), id: \.offset) { _, e in
                                    Circle().fill(e.color).frame(width: 5, height: 5)
                                }
                                if !dayTasks.isEmpty { Circle().strokeBorder(DS.Palette.accent, lineWidth: 1).frame(width: 5, height: 5) }
                            }
                            .frame(height: 6)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.formatted(date: .complete, time: .omitted)), \(dayEvents.count) events, \(dayTasks.count) tasks")
                }
            }
        }
    }
}

/// The selected day's events and tasks, listed under the month grid.
struct DayAgenda: View {
    let day: Date
    let events: [EKEvent]
    let tasks: [TaskItem]
    var onTapEvent: (EKEvent) -> Void
    var onTapTask: (TaskItem) -> Void
    private let cal = Calendar.current

    var body: some View {
        let start = cal.startOfDay(for: day)
        let dayEvents = events.filter { $0.startDate < start.addingTimeInterval(86_400) && $0.endDate > start }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
        let dayTasks = tasks.filter { $0.dueDate.map { cal.isDate($0, inSameDayAs: day) } == true }
        VStack(alignment: .leading, spacing: DS.Space.s) {
            SectionHeader(title: day.formatted(.dateTime.weekday(.wide).month().day()))
            if dayEvents.isEmpty && dayTasks.isEmpty {
                Text("Nothing scheduled. Tap + to add.").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
            }
            ForEach(dayEvents, id: \.stableId) { e in
                Button { onTapEvent(e) } label: {
                    HStack(spacing: DS.Space.m) {
                        RoundedRectangle(cornerRadius: 2).fill(e.color).frame(width: 4, height: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title ?? "Event").font(DS.Font.headline)
                            Text(e.isAllDay ? "All day" : "\(e.startDate.formatted(date: .omitted, time: .shortened)) – \(e.endDate.formatted(date: .omitted, time: .shortened))")
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Text(e.calendar?.title ?? "").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                .buttonStyle(.plain)
            }
            ForEach(dayTasks) { t in
                HStack {
                    TaskRow(task: t)
                    Button { onTapTask(t) } label: { Image(systemName: "chevron.right").foregroundStyle(DS.Palette.inkSoft) }.accessibilityLabel("Open task")
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Apple's event editor / viewer (full editing, alerts, repeat, invitees, RSVP)

struct EventEditor: UIViewControllerRepresentable {
    let event: EKEvent?
    let start: Date?
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = CalendarService.shared.store
        let vc = EKEventEditViewController()
        vc.eventStore = store
        if let event {
            vc.event = event
        } else {
            let e = EKEvent(eventStore: store)
            e.startDate = start ?? Date()
            e.endDate = e.startDate.addingTimeInterval(3600)
            e.calendar = store.defaultCalendarForNewEvents
            vc.event = e
        }
        vc.editViewDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onDone()
        }
    }
}

/// The event as Apple shows it, with Share for your people and teams underneath.
struct EventSheet: View {
    let event: EKEvent
    var onDone: () -> Void
    var body: some View {
        EventDetail(event: event, onDone: onDone)
            .ignoresSafeArea()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TeamShareButton(title: "Share this event") { .event(event) }
                    .buttonStyle(.bordered).frame(maxWidth: .infinity).padding(.vertical, 8).background(.bar)
            }
    }
}

struct EventDetail: UIViewControllerRepresentable {
    let event: EKEvent
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = EKEventViewController()
        vc.event = event
        vc.allowsEditing = true
        vc.allowsCalendarPreview = true
        vc.delegate = context.coordinator
        return UINavigationController(rootViewController: vc)
    }

    func updateUIViewController(_ nav: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, EKEventViewDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func eventViewController(_ controller: EKEventViewController, didCompleteWith action: EKEventViewAction) {
            onDone()
        }
    }
}

// MARK: - Calendar visibility

struct CalendarPicker: View {
    @Binding var hiddenRaw: String
    @Environment(\.dismiss) private var dismiss

    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(CalendarService.shared.calendarsBySource, id: \.source) { group in
                    Section(group.source) {
                        ForEach(group.calendars, id: \.calendarIdentifier) { c in
                            Toggle(isOn: Binding(
                                get: { !hidden.contains(c.calendarIdentifier) },
                                set: { show in
                                    var h = hidden
                                    if show { h.remove(c.calendarIdentifier) } else { h.insert(c.calendarIdentifier) }
                                    hiddenRaw = h.sorted().joined(separator: ",")
                                })) {
                                Label(c.title, systemImage: "circle.fill").foregroundStyle(Color(cgColor: c.cgColor))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Calendars")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// Add a task at a specific date/time from the calendar.
struct QuickTaskSheet: View {
    let date: Date
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var due = Date()
    @State private var hasTime = true

    var body: some View {
        NavigationStack {
            Form {
                TextField("Task", text: $title)
                Toggle("At a specific time", isOn: $hasTime)
                DatePicker("When", selection: $due, displayedComponents: hasTime ? [.date, .hourAndMinute] : [.date])
            }
            .navigationTitle("New task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let when = hasTime ? due : Calendar.current.startOfDay(for: due)
                        let t = TaskItem(title: title, dueDate: when)
                        if hasTime { t.alertOffsetMinutes = 0 }
                        ctx.insert(t)
                        try? CalendarService.shared.push(t)
                        TaskAlerts.schedule(t)
                        Haptics.success()
                        dismiss()
                    }
                    .disabled(title.isEmpty)
                }
            }
            .onAppear { due = date }
        }
        .presentationDetents([.medium])
    }
}


/// When an event was last picked up or dropped, so a swipe to change days isn't mistaken for moving it.
@MainActor
enum CalendarSwipe {
    static var movingEvent = Date.distantPast
}
