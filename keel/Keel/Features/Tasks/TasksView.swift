import SwiftUI
import SwiftData

/// TickTick-style tasks, synced two-way with Apple Reminders:
/// smart lists, your lists and #tags, an Eisenhower matrix, repeating tasks, alerts and subtasks.
enum TaskFilter: Hashable {
    case today, next7, upcoming, inbox, all, matrix, completed, someday
    case list(String)
    case tag(String)
    case smart(UUID)

    var title: String {
        switch self {
        case .today: "Today"
        case .next7: "Next 7 Days"
        case .upcoming: "Upcoming"
        case .inbox: "Inbox"
        case .all: "All"
        case .matrix: "Matrix"
        case .completed: "Completed"
        case .someday: "Someday"
        case .list(let l): l
        case .tag(let t): "#\(t)"
        case .smart: "Smart list"
        }
    }

    var icon: String {
        switch self {
        case .today: "sun.max"
        case .next7: "calendar.day.timeline.right"
        case .upcoming: "calendar.badge.clock"
        case .inbox: "tray"
        case .all: "list.bullet"
        case .matrix: "square.grid.2x2"
        case .completed: "checkmark.circle"
        case .someday: "moon.zzz"
        case .list: "list.bullet.rectangle"
        case .tag: "number"
        case .smart: "line.3.horizontal.decrease.circle"
        }
    }
}

struct TasksView: View {
    @Environment(\.modelContext) private var ctx
    // Open tasks, plus your 500 most recently finished ones. (It kept every task you ever finished live, re-read
    // on every save anywhere in the app, even while you were on another tab.) No list-wide animation.
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }, sort: \TaskItem.createdAt, order: .reverse) private var openTasks: [TaskItem]
    @Query(TasksView.recentDone) private var doneTasks: [TaskItem]
    @State private var bearingDay = Calendar.current.startOfDay(for: Date())
    static var recentDone: FetchDescriptor<TaskItem> {
        var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone }, sortBy: [SortDescriptor(\.completedAt, order: .reverse)])
        d.fetchLimit = 500
        return d
    }
    private var tasks: [TaskItem] { memo.get(\.all) { openTasks + doneTasks } }
    @Query(sort: \SmartList.createdAt) private var smartLists: [SmartList]
    @State private var deadlineFor: TaskItem?
    @State private var editingSmart: SmartList?
    @State private var selecting = false
    @State private var planning = false
    @State private var planningWeek = false
    @State private var selectedTasks = Set<UUID>()
    @State private var madeRoutine: Routine?          // just made from picked tasks: open it to tweak
    @State private var confirmForever = false
    @State private var confirmClearDone = false
    @State private var deletingList: String?
    @State private var doneCount = 0
    @State private var newSmart = false
    @AppStorage("tasks.filter") private var filterKey = "today"
    @State private var newTitle = ""
    @State private var search = ""
    @State private var toast: String?
    @AppStorage("tasks.board") private var boardMode = false
    /// "One thing now": Today opens on one big next task, the day split into morning, afternoon and evening,
    /// and everything that can wait folded away. Off = the classic list.
    @AppStorage("tasks.layout.focus") private var focusLayout = true
    @AppStorage(TasksPage.key) private var pageRaw = TasksPage.todayFirst.rawValue
    /// Which of the mix-and-match designs Today uses on this device (Original = the list below, as before).
    @AppStorage(ScreenDesign.tasks.layoutKey) private var designRaw = TasksLayout.standard.rawValue
    /// One team chosen in the chips: only its tasks show.
    @AppStorage(TeamStore.filterKey) private var teamFilter = "all"
    @AppStorage(TeamsShow.tasks) private var showTeams = true
    @State private var addingTeamTask = false
    private var chosenTeam: String? { showTeams && !selecting && search.isEmpty && TeamStore.shared.groups.contains(where: { $0.id == teamFilter && !$0.waitingToJoin }) ? teamFilter : nil }
    private var tasksDesign: TasksLayout { TasksLayout(rawValue: designRaw) ?? .standard }
    @State private var listsHome = true            // Smart lists / the Lists tab: the tiles, not a list
    @State private var onListsTab = false          // Today first: the Lists tab is chosen
    @State private var showOverdue = false
    @State private var routineProgress = RoutineProgress.shared
    @State private var openSections: Set<String> = []
    @AppStorage("tasks.search.thisList") private var searchThisList = false
    @AppStorage(ReminderFailures.key) private var failedRaw = ""
    @State private var retryingReminders = false

    /// Said out loud when tasks aren't reaching Apple Reminders, instead of failing silently.
    @ViewBuilder private var remindersNotice: some View {
        let cal = CalendarService.shared
        let usesReminders = RemindersBridge.isThisDevice && tasks.contains { $0.ekReminderId != nil }
        let failedIds = failedRaw.isEmpty ? Set<UUID>() : ReminderFailures.ids
        let failed = failedIds.isEmpty ? 0 : tasks.filter { failedIds.contains($0.id) }.count
        if usesReminders && !cal.hasReminderAccess {
            Section {
                Label("Keel can't reach Apple Reminders, so changes here aren't syncing there.", systemImage: "exclamationmark.triangle.fill")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.warmth)
                Button("Allow access in Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }.font(DS.Font.caption)
            }
        } else if failed > 0 {
            Section {
                HStack {
                    Label("\(failed) task\(failed == 1 ? "" : "s") didn't reach Reminders", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.warmth)
                    Spacer()
                    Button(retryingReminders ? "Retrying…" : "Retry all") {
                        retryingReminders = true
                        let ids = ReminderFailures.ids
                        for t in tasks where ids.contains(t.id) { try? CalendarService.shared.push(t) }
                        retryingReminders = false
                        Haptics.tap()
                    }
                    .font(DS.Font.caption.weight(.semibold)).buttonStyle(.borderless).disabled(retryingReminders)
                }
                // Which task, and why, so it can actually be fixed.
                let reasons = ReminderFailures.reasons
                ForEach(tasks.filter { failedIds.contains($0.id) }.prefix(5)) { t in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.title).font(DS.Font.body).lineLimit(1)
                        Text(reasons[t.id.uuidString] ?? "Reminders didn't accept it").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        HStack(spacing: 16) {
                            Button("Retry") { try? CalendarService.shared.push(t); Haptics.tap() }
                            Button("Keep in Keel only") { ReminderFailures.keepInKeel(t.id); Haptics.tap() }
                        }
                        .font(.caption.weight(.semibold)).buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("Keel fixes the usual causes by itself (a repeating task with no date, a list it can't write to) and retries each time it syncs.")
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }
    /// Finished tasks matching the search (shown under the open ones).
    private var searchDone: [TaskItem] {
        guard !search.isEmpty, !searchThisList, filter != .completed else { return [] }
        return memo.get(\.searchDone) {
            let terms = TaskSearch.terms(search)
            return tasks.filter { $0.isDone && TaskSearch.matches($0, terms) }
                .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        }
    }
    @State private var sharingList: String?
    @FocusState private var addFocused: Bool
    /// Per-update cache: filtering, grouping and sorting run once per screen update instead of once per use.
    @State private var memo = TasksMemo()
    @State private var inspected: TaskItem?                         // Mac / iPad: the task open beside the list
    @Environment(\.macOpenTab) private var macOpenTab                // Mac Logbook: tasks open in a tab
    @Environment(\.horizontalSizeClass) private var sizeClass

    private let cal = Calendar.current

    private var filter: TaskFilter {
        switch filterKey {
        case "today": .today
        case "next7": .next7
        case "upcoming": .upcoming
        case "inbox": .inbox
        case "all": .all
        case "matrix": .matrix
        case "completed": .completed
        case "someday": .someday
        default:
            filterKey.hasPrefix("list:") ? .list(String(filterKey.dropFirst(5)))
                : filterKey.hasPrefix("tag:") ? .tag(String(filterKey.dropFirst(4)))
                : filterKey.hasPrefix("smart:") ? (UUID(uuidString: String(filterKey.dropFirst(6))).map { .smart($0) } ?? .today) : .today
        }
    }

    private func key(_ f: TaskFilter) -> String {
        switch f {
        case .today: "today"; case .next7: "next7"; case .upcoming: "upcoming"; case .inbox: "inbox"; case .all: "all"
        case .matrix: "matrix"; case .completed: "completed"; case .someday: "someday"
        case .list(let l): "list:\(l)"; case .tag(let t): "tag:\(t)"; case .smart(let id): "smart:\(id.uuidString)"
        }
    }

    private var lists: [String] {
        memo.get(\.lists) { Array(Set(tasks.map(\.listName) + CalendarService.shared.reminderLists.map(\.title))).sorted() }
    }
    private var tags: [String] { memo.get(\.tags) { Array(Set(tasks.flatMap(\.tags))).filter { !TaskMeta.isHidden($0) }.sorted() } }

    private var chosen: [TaskItem] { tasks.filter { selectedTasks.contains($0.id) } }

    /// The list on screen as a printable checklist (with real boxes).
    private func printList() {
        let items = filtered.filter { !$0.isDone }
        var lines: [ChecklistPrint.Line] = []
        for t in items {
            lines.append(ChecklistPrint.Line(text: t.title + (t.hasDueTime ? "  ·  " + (t.dueDate?.formatted(date: .omitted, time: .shortened) ?? "") : "")))
            for st in t.microSteps { lines.append(ChecklistPrint.Line(text: st.text, done: st.done, indent: 1)) }
        }
        ChecklistPrint.present(title: screenTitle, lines: lines)
    }

    private var taskBulkBar: some View {
        HStack(spacing: DS.Space.l) {
            Button {
                // One smooth move: the tasks leave and the bar closes together, with a single haptic.
                let picked = chosen
                withAnimation(.easeOut(duration: 0.28)) {
                    TaskActions.setDoneMany(picked)
                    selectedTasks = []
                    selecting = false
                }
                UndoCenter.shared.notify("Completed: \(picked.count) task\(picked.count == 1 ? "" : "s")")
            } label: { Label("Complete", systemImage: "checkmark.circle") }
            Button {
                let t = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
                chosen.forEach { TaskActions.reschedule($0, to: t) }; finishBulk("Moved to tomorrow")
            } label: { Label("Tomorrow", systemImage: "sunrise") }
            Menu {
                ForEach(TaskPriority.allCases.reversed(), id: \.self) { p in
                    Button(p.label) { chosen.forEach { $0.priority = p; $0.updatedAt = Date(); try? CalendarService.shared.push($0) }; finishBulk("Priority set") }
                }
            } label: { Label("Priority", systemImage: "flag") }
            Menu {
                ForEach(lists, id: \.self) { l in
                    Button(l) { chosen.forEach { $0.listName = l; $0.updatedAt = Date(); try? CalendarService.shared.push($0) }; finishBulk("Moved to \(l)") }
                }
            } label: { Label("Move", systemImage: "folder") }
            Button {
                // Many small tasks become one checklist task: less to look at, nothing lost.
                let picked = chosen
                withAnimation(.easeOut(duration: 0.28)) {
                    TaskActions.combine(picked, ctx: ctx)
                    selectedTasks = []
                    selecting = false
                }
                Haptics.success()
            } label: { Label("Combine", systemImage: "rectangle.stack") }
            .disabled(selectedTasks.count < 2)
            Menu {
                // Back-to-back tasks (your morning) become one routine in one tap, in time order.
                Button("Make a routine from these", systemImage: "list.bullet.rectangle") {
                    let picked = chosen
                    withAnimation(.easeOut(duration: 0.28)) {
                        madeRoutine = RoutineFit.newRoutine(from: picked, ctx: ctx)
                        selectedTasks = []
                        selecting = false
                    }
                }
                let routines = RoutineStore.all.filter { $0.sourceList == nil }
                if !routines.isEmpty {
                    Section("Add to a routine") {
                        ForEach(routines) { r in
                            Button(r.name, systemImage: r.icon) {
                                let picked = chosen
                                let msg = RoutineFit.add(picked, to: r, ctx: ctx)
                                selectedTasks = []
                                withAnimation { selecting = false }
                                if msg.isEmpty { UndoCenter.shared.notify("Those are already in \(r.name)") }
                            }
                        }
                    }
                }
            } label: { Label("Routine", systemImage: "arrow.triangle.2.circlepath") }
            Menu {
                Button("Move to Recently deleted", systemImage: "trash") { chosen.forEach { TaskActions.delete($0, ctx: ctx) }; finishBulk("Deleted") }
                Button("Delete permanently…", systemImage: "trash.slash", role: .destructive) { confirmForever = true }
            } label: { Label("Delete", systemImage: "trash") }
        }
        .labelStyle(.iconOnly).font(.title3)
        .disabled(selectedTasks.isEmpty)
        .padding(.horizontal, DS.Space.l).padding(.vertical, DS.Space.m)
        .glassEffect(.regular, in: Capsule())
        .padding(.bottom, DS.Space.s)
    }

    private func finishBulk(_ what: String) {
        let n = selectedTasks.count
        Haptics.success()
        UndoCenter.shared.notify("\(what): \(n) task\(n == 1 ? "" : "s")")
        selectedTasks = []
        withAnimation { selecting = false }
    }

    /// When the lists must be worked out again: a counter that goes up whenever a task is saved (reading five fields
    /// off every open task on each redraw cost about a tenth of a second with a long list).
    private var memoKey: String {
        "\(openTasks.count)|\(doneTasks.count)|\(doneTasks.first?.completedAt?.timeIntervalSince1970 ?? 0)|\(MailRevision.shared.tasks)|\(filterKey)|\(search)|\(searchThisList)|\(smartLists.count)|\(Custom.taskSort)|\(boardMode)|\(focusLayout)|\(Calendar.current.component(.day, from: Date()))|\(CalendarService.shared.reminderLists.count)"
    }

    private var screenTitle: String {
        if case .smart(let id) = filter { return smartLists.first { $0.id == id }?.name ?? "Smart list" }
        return filter.title
    }

    /// Open tasks that have started (ones with a later start date wait in Upcoming).
    private var open: [TaskItem] { memo.get(\.open) { tasks.filter { !$0.isDone && !$0.isSomeday && !TaskMeta.isDeferred($0) && !TaskMeta.repeatDoneToday($0) } } }

    /// What you finished today in what you're looking at (from here, Today, the Home Screen widget, Watch or Siri),
    /// shown crossed out at the bottom so it doesn't look still open or simply vanish.
    private var doneTodayHere: [TaskItem] {
        let candidates = tasks.filter { TaskMeta.doneToday($0) }
        let matching: [TaskItem]
        switch filter {
        case .today, .next7, .all, .matrix: matching = candidates
        case .inbox: matching = candidates.filter { $0.listName == "Inbox" }
        case .list(let l): matching = candidates.filter { $0.listName == l }
        case .tag(let t): matching = candidates.filter { $0.tags.contains(t) }
        case .smart(let id): matching = smartLists.first { $0.id == id }.map { s in candidates.filter { s.matches($0) } } ?? []
        case .completed, .someday, .upcoming: matching = []
        }
        return matching.sorted { ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
    }

    private var filtered: [TaskItem] { memo.get(\.filtered) { computeFiltered() } }

    private func computeFiltered() -> [TaskItem] {
        let endToday = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let end7 = cal.date(byAdding: .day, value: 7, to: endToday)!
        var base: [TaskItem]
        switch filter {
        case .today: base = open.filter { ($0.dueDate ?? .distantFuture) < endToday }
        case .next7: base = open.filter { ($0.dueDate ?? .distantFuture) < end7 }
        case .inbox: base = open.filter { $0.dueDate == nil && $0.listName == "Inbox" }
        case .all, .matrix: base = open
        case .completed: base = tasks.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        case .someday: base = tasks.filter { !$0.isDone && $0.isSomeday }
        case .upcoming: base = tasks.filter { !$0.isDone && TaskMeta.isDeferred($0) }
            .sorted { (TaskMeta.startDate($0) ?? .distantFuture) < (TaskMeta.startDate($1) ?? .distantFuture) }
        case .list(let l): base = open.filter { $0.listName == l }
        case .tag(let t): base = open.filter { $0.tags.contains(t) }
        case .smart(let id): base = smartLists.first { $0.id == id }.map { s in tasks.filter { s.matches($0) } } ?? []
        }
        if !search.isEmpty {
            // Search covers every task, whatever list you're on, unless you chose "This list".
            // Finished tasks that match are listed separately, under Completed.
            let terms = TaskSearch.terms(search)
            if !searchThisList && filter != .completed {
                base = tasks.filter { !$0.isDone && TaskSearch.matches($0, terms) }
            } else {
                base = base.filter { TaskSearch.matches($0, terms) }
            }
        }
        return base
    }

    var body: some View {
        // Lists and groups are kept until the tasks (or what you're looking at) change: a sync that only saved
        // emails used to make Tasks redo all of it, on every save.
        let _ = memo.resetIfChanged(memoKey)
        NavigationStack {
            VStack(spacing: 0) {
                // The chips scroll with the content as its first row (as Inbox does). Sitting above the list or
                // matrix, under the large title and search field, they were drawn invisible: a blank strip that
                // still took taps, so you could get into Matrix and not see the way back.
                if let team = chosenTeam {
                    ScrollView {
                        topBar
                        TeamTaskList(teamID: team).padding(.horizontal, DS.Space.m)
                        Button("New team task", systemImage: "plus") { addingTeamTask = true }.buttonStyle(.bordered).padding()
                    }
                    .sheet(isPresented: $addingTeamTask) { TeamTaskAdder(teamID: team) }
                } else if filter == .matrix {
                    MatrixView(tasks: filtered.filter { !$0.isWaitingOn }, onRolled: showRolled, header: AnyView(topBar))
                } else if boardMode && filter != .completed {
                    ScrollView {
                        topBar
                        BoardView(tasks: boardTasks, listName: { if case .list(let l) = filter { return l }; return nil }()).containerRelativeFrame(.vertical)   // columns keep their own scrolling
                    }
                } else if showsListsHome {
                    listsHomeView
                } else if tasksDesign != .original && filter == .today && search.isEmpty && !selecting {
                    TasksLayoutHost(layout: tasksDesign, openTasks: openTasks, doneTasks: doneTasks, header: AnyView(topBar))
                } else {
                    list
                }
            }
            .onAppear { settleTabs() }
            .onChange(of: pageRaw) { _, _ in listsHome = true; onListsTab = false; settleTabs() }
            .onChange(of: filterKey) { _, _ in followFilter() }      // chosen from elsewhere (Mac sidebar, a widget, Siri)
            .onChange(of: focusLayout) { _, _ in designRaw = TasksLayout.original.rawValue }   // the classic switches show the original list
            .onChange(of: boardMode) { _, _ in designRaw = TasksLayout.original.rawValue }
            .navigationTitle(showsListsHome ? (page == .todayFirst ? "Lists" : "Tasks") : screenTitle)
            .keelVoiceHost()                       // Keel Voice's listening bar
            .chartInlineTitle()
            .inspector(isPresented: Binding(get: { inspected != nil && macOpenTab == nil && Self.sideBySide && sizeClass == .regular }, set: { if !$0 { inspected = nil } })) {
                if let t = inspected {
                    NavigationStack { TaskDetailView(task: t).id(t.id) }
                        .inspectorColumnWidth(min: 340, ideal: 420, max: 560)
                }
            }
            .onChange(of: inspected?.id) { _, _ in
                if let t = inspected, let open = macOpenTab { open(.task(t.id)); inspected = nil }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search tasks")
            .toolbar {
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { withAnimation { selecting = false; selectedTasks = [] } }.fontWeight(.semibold)
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        let all = Set(filtered.map(\.id))
                        Button(!all.isEmpty && selectedTasks == all ? "Select None" : "Select All") {
                            selectedTasks = selectedTasks == all ? [] : all
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        // Promises, Projects and Sort used to be three more buttons, which squeezed the title to "Tod…".
                        Picker(selection: $pageRaw) {
                            ForEach(TasksPage.allCases) { p in Label(p.title, systemImage: p.icon).tag(p.rawValue) }
                        } label: { Label("Page layout: \(page.title)", systemImage: "rectangle.3.group") }
                        .pickerStyle(.menu)
                        ScreenLayoutPicker<TasksLayout>(raw: $designRaw, current: tasksDesign)
                        Section("Go to") {
                            NavigationLink { LazyView(ProjectsView()) } label: { Label("Projects", systemImage: "folder") }
                            NavigationLink { LazyView(PromisesView()) } label: { Label("Promises", systemImage: "hand.raised.fingers.spread") }
                            NavigationLink { LazyView(ProcessInboxView()) } label: { Label("Sort loose tasks", systemImage: "tray.and.arrow.down") }
                        }
                        Button(selecting ? "Done Selecting" : "Select Tasks", systemImage: "checkmark.circle") {
                            withAnimation { selecting.toggle(); selectedTasks = [] }
                        }
                        Button("Print this list", systemImage: "printer") { printList() }
                        NavigationLink { LazyView(TasksCustomizeView()) } label: { Label("Tasks settings: layout, sections, list…", systemImage: "slider.horizontal.3") }
                        NavigationLink { LazyView(TaskCleanupView()) } label: { Label("Delete from a list…", systemImage: "text.badge.minus") }
                        NavigationLink { LazyView(DeletedTasksView()) } label: { Label("Recently deleted", systemImage: "trash") }
                        Button("Delete completed tasks…", systemImage: "trash.slash") {
                            doneCount = (try? ctx.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone }))) ?? 0
                            confirmClearDone = true
                        }
                        Button(focusLayout ? "Classic Today layout" : "“One thing now” layout", systemImage: focusLayout ? "list.bullet.below.rectangle" : "scope") {
                            withAnimation { focusLayout.toggle() }
                        }
                        Button(boardMode ? "Show as list" : "Show as board", systemImage: boardMode ? "list.bullet" : "rectangle.split.3x1") {
                            withAnimation { boardMode.toggle() }
                        }
                        Section("Schedule") {
                            Button("Plan my day (drag onto hours)", systemImage: "calendar.day.timeline.left") { planning = true }
                            Button("Auto-schedule today", systemImage: "calendar.badge.clock") {
                                let r = AutoScheduler.scheduleToday(tasks: tasks)
                                withAnimation { toast = r.scheduled == 0 ? "Nothing fit today" : "Scheduled \(r.scheduled) on your calendar" }
                                Task { try? await Task.sleep(for: .seconds(2.5)); withAnimation { toast = nil } }
                            }
                            Button("Clear today's time blocks", systemImage: "calendar.badge.minus") { AutoScheduler.clearToday(tasks: tasks) }
                            NavigationLink { LazyView(PlanMyWeekView(embedded: true)) } label: { Label("Plan the week", systemImage: "calendar.day.timeline.left") }
                        }
                        Button("Smart consolidate into routines", systemImage: "rectangle.stack.badge.plus") {
                            let n = RoutineConsolidate.run(tasks: tasks)
                            withAnimation { toast = n == 0 ? "No repeating tasks to group" : "Grouped \(n) tasks into routines on Today" }
                            Task { try? await Task.sleep(for: .seconds(2.5)); withAnimation { toast = nil } }
                        }
                        Section("Get unstuck") {
                            NavigationLink { LazyView(DoneForYouView()) } label: { Label("Break it down for me", systemImage: "list.bullet.indent") }
                            NavigationLink { LazyView(DreadRadarView()) } label: { Label("What am I avoiding?", systemImage: "tortoise.fill") }
                            NavigationLink { LazyView(QuickWinsView()) } label: { Label("Quick wins", systemImage: "bolt.fill") }
                        }
                        Section("Bigger picture") {
                            NavigationLink { LazyView(GoalsView()) } label: { Label("Goals", systemImage: "flag.checkered") }
                            NavigationLink { LazyView(HabitsView()) } label: { Label("Habits", systemImage: "repeat") }
                            NavigationLink { LazyView(RoutinesView()) } label: { Label("Routines", systemImage: "list.bullet.rectangle") }
                            NavigationLink { LazyView(StatsView()) } label: { Label("Statistics", systemImage: "chart.xyaxis.line") }
                            NavigationLink { LazyView(RewardsView()) } label: { Label("Rewards", systemImage: "gift") }
                        }
                        Section("Lists") {
                            if case .list(let name) = filter {
                                NavigationLink { LazyView(TaskTimelineView(title: name, tasks: tasks.filter { $0.listName == name })) } label: { Label("Timeline", systemImage: "chart.bar.xaxis") }
                                NavigationLink { LazyView(TaskDashboardView(title: name, tasks: tasks.filter { $0.listName == name })) } label: { Label("Dashboard", systemImage: "gauge.with.dots.needle.67percent") }
                                NavigationLink { LazyView(BoardColumnsEditor(list: name)) } label: { Label("Board columns", systemImage: "rectangle.split.3x1") }
                                NavigationLink { LazyView(TaskFieldsEditor(list: name)) } label: { Label("Custom fields", systemImage: "list.bullet.rectangle.portrait") }
                                Button("Share “\(name)”…", systemImage: "person.2") { sharingList = name }
                                Button("Save “\(name)” as a template", systemImage: "square.and.arrow.down") {
                                    TemplateSaver.save(listName: name, tasks: tasks.filter { !$0.isDone }, ctx: ctx)
                                    withAnimation { toast = "Saved as a template" }
                                    Task { try? await Task.sleep(for: .seconds(2)); withAnimation { toast = nil } }
                                }
                                if name != "Inbox" {
                                    Button("Delete “\(name)”…", systemImage: "trash", role: .destructive) { deletingList = name }
                                }
                            }
                            NavigationLink { LazyView(TemplatesView()) } label: { Label("Templates", systemImage: "doc.on.doc") }
                            NavigationLink { LazyView(TeamBoardsView()) } label: { Label("Team boards", systemImage: "person.3") }
                            NavigationLink { LazyView(SharedListsView()) } label: { Label("Shared lists", systemImage: "person.2") }
                            NavigationLink { LazyView(ErrandsView()) } label: { Label("Errands by place", systemImage: "car") }
                        }
                        Menu("Set up", systemImage: "gearshape") {
                            NavigationLink { LazyView(TagsManagerView()) } label: { Label("Manage tags", systemImage: "number") }
                            NavigationLink { LazyView(CalendarRolesView()) } label: { Label("Calendars in Tasks & Today", systemImage: "calendar.badge.checkmark") }
                            NavigationLink { LazyView(AutomationsView()) } label: { Label("Automations", systemImage: "bolt.horizontal") }
                            NavigationLink { LazyView(ScreenshotTasksView()) } label: { Label("Tasks from screenshots", systemImage: "camera.viewfinder") }
                            NavigationLink { LazyView(TaskCSVImportView()) } label: { Label("Import a spreadsheet", systemImage: "tablecells") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("tasks.more")
                }
                ToolbarItem(placement: .topBarTrailing) { PageSettingsButton(page: .tasks) }       // always last: the far right
            }
            .refreshable { await SyncEngine.shared.refreshNow() }
            .sheet(item: $madeRoutine) { r in
                RoutineEditor(routine: r) { saved in
                    var all = RoutineStore.all
                    if let i = all.firstIndex(where: { $0.id == saved.id }) { all[i] = saved } else { all.append(saved) }
                    RoutineStore.all = all
                }
            }
            .confirmationDialog("Delete \(selectedTasks.count) task\(selectedTasks.count == 1 ? "" : "s") permanently?", isPresented: $confirmForever, titleVisibility: .visible) {
                Button("Delete permanently", role: .destructive) {
                    let picked = chosen
                    let n = picked.count
                    withAnimation(.easeOut(duration: 0.25)) {
                        TaskActions.deleteForever(picked, ctx: ctx)
                        selectedTasks = []
                        selecting = false
                    }
                    Haptics.success()
                    UndoCenter.shared.notify("Deleted \(n) task\(n == 1 ? "" : "s") permanently")
                }
            } message: { Text("They won't go to Recently deleted and can't be undone. They're also removed from Apple Reminders.") }
            .confirmationDialog(doneCount == 0 ? "No completed tasks" : "Delete all \(doneCount) completed task\(doneCount == 1 ? "" : "s") permanently?", isPresented: $confirmClearDone, titleVisibility: .visible) {
                if doneCount > 0 {
                    Button("Delete \(doneCount) permanently", role: .destructive) {
                        let done = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone }))) ?? []
                        withAnimation(.easeOut(duration: 0.25)) { TaskActions.deleteForever(done, ctx: ctx) }
                        Haptics.success()
                        UndoCenter.shared.notify("Deleted \(done.count) completed task\(done.count == 1 ? "" : "s")")
                    }
                }
            } message: { Text(doneCount == 0 ? "There's nothing to clear." : "Stats and streaks that count finished tasks will no longer include them. This can't be undone.") }
            .confirmationDialog(deletingList.map { name in
                let n = tasks.filter { $0.listName == name }.count
                return "Delete the list “\(name)”\(n > 0 ? " and its \(n) task\(n == 1 ? "" : "s")" : "")?"
            } ?? "", isPresented: Binding(get: { deletingList != nil }, set: { if !$0 { deletingList = nil } }), titleVisibility: .visible) {
                if let name = deletingList {
                    let n = tasks.filter { $0.listName == name }.count
                    Button(n > 0 ? "Delete list and \(n) task\(n == 1 ? "" : "s") permanently" : "Delete list", role: .destructive) {
                        withAnimation(.easeOut(duration: 0.25)) { TaskActions.deleteList(name, keepTasks: false, ctx: ctx) }
                        if filter == .list(name) { filterKey = "today" }
                        Haptics.success()
                        UndoCenter.shared.notify("Deleted “\(name)”\(n > 0 ? " and \(n) task\(n == 1 ? "" : "s")" : "")")
                        deletingList = nil
                    }
                    if n > 0 {
                        Button("Delete list, move tasks to Inbox") {
                            withAnimation(.easeOut(duration: 0.25)) { TaskActions.deleteList(name, keepTasks: true, ctx: ctx) }
                            if filter == .list(name) { filterKey = "today" }
                            Haptics.success()
                            UndoCenter.shared.notify("Deleted “\(name)”. Its tasks are in the Inbox.")
                            deletingList = nil
                        }
                    }
                }
            } message: { Text("Deleted tasks don't go to Recently deleted and can't be undone. The list is also removed from Apple Reminders.") }
            .sheet(isPresented: $planning) { DayPlannerView() }
            .sheet(item: Binding(get: { sharingList.map { ListName(name: $0) } }, set: { sharingList = $0?.name })) { ShareListSheet(listName: $0.name) }
            .sheet(isPresented: $newSmart) { SmartListEditor(list: nil, allLists: lists, allTags: tags) }
            .sheet(item: $deadlineFor) { DeadlineSheet(task: $0) }
            .sheet(item: $editingSmart) { SmartListEditor(list: $0, allLists: lists, allTags: tags) }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast).font(DS.Font.caption).padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.s)
                        .glassEffect(.regular, in: Capsule()).padding(.bottom, DS.Space.l)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.s) {
                ForEach([TaskFilter.today, .next7, .upcoming, .inbox, .all, .matrix, .someday, .completed], id: \.self) { chip($0) }
                ForEach(lists, id: \.self) { l in
                    chip(.list(l))
                        .contextMenu {
                            if l != "Inbox" { Button("Delete “\(l)”…", systemImage: "trash", role: .destructive) { deletingList = l } }
                        }
                }
                ForEach(tags, id: \.self) { chip(.tag($0)) }
                ForEach(smartLists) { s in
                    Button { withAnimation(DS.spring) { filterKey = key(.smart(s.id)) }; Haptics.tap() } label: {
                        Chip(text: s.name, color: filter == .smart(s.id) ? DS.Palette.accent : .gray, icon: s.icon)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editingSmart = s }
                        Button("Delete", systemImage: "trash", role: .destructive) { ctx.delete(s); filterKey = "today" }
                    }
                }
                Button { newSmart = true } label: { Chip(text: "Smart list", color: .gray, icon: "plus") }.buttonStyle(.plain)
            }
            .padding(.horizontal).padding(.vertical, DS.Space.s)
        }
    }

    private func chip(_ f: TaskFilter) -> some View {
        Button { withAnimation(DS.spring) { filterKey = key(f) }; Haptics.tap() } label: {
            Chip(text: f.title, color: filter == f ? DS.Palette.accent : .gray, icon: f.icon)
        }
        .buttonStyle(.plain)
    }

    private var list: some View {
        List(selection: $selectedTasks) {
            topBar
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .selectionDisabled()
            remindersNotice
            if !search.isEmpty && filter != .completed {
                Picker("Search in", selection: $searchThisList) {
                    Text("All tasks").tag(false)
                    Text("This list only").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
            if filter != .completed && !selecting && !usesBottomAdd {
                Section {
                    HStack {
                        Image(systemName: "plus.circle.fill").foregroundStyle(DS.Palette.accent)
                        TextField("Add a task — “Gym every Mon 7am !high #health”", text: $newTitle)
                            .focused($addFocused)
                            .onSubmit(add)
                            .submitLabel(.done)
                        KeelMicButton(text: $newTitle, context: .task, size: 14)      // say it; it arrives as a tidy task
                    }
                } footer: {
                    if addFocused {
                        Text("Dates: “tomorrow 5pm” · Repeat: “every weekday”, “every 2 weeks” · !high · #tag · ~List")
                            .font(.caption2)
                    }
                }
            }

            if filter == .completed {
                ForEach(filtered) { t in row(t) }
            } else if usesTodayFirst {
                todayFirstSections
            } else if usesAgendaToday {
                agendaSections
            } else {
                if !selecting {
                    HorizonHeader(title: PaletteCache.look == .chart && filter == .today ? ChartNames.title("tasks", fallback: screenTitle) : screenTitle,
                                  detail: PaletteCache.look == .chart && filter == .today ? "Route · \(screenTitle) · " + tasksHorizonDetail : tasksHorizonDetail, compact: true)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                    if (PaletteCache.look == .chart || page == .agenda) && filter == .today && search.isEmpty {
                        // The Bearing strip: drag across the week to see what's due each day.
                        BearingStrip(day: $bearingDay) { d in dueCount(on: d) }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    if filter == .today, focusLayout || ThemedLayout.usesNowCard, search.isEmpty, bearingDayIfAhead == nil, let next = nowTask {
                        TasksNowCard(task: next).listRowBackground(Color.clear)     // the one next thing, big, with Start / Done / Later
                    }
                    if filter == .today { TaskGoalsCard(done: doneTasks).listRowBackground(Color.clear) }   // daily & weekly goals, streak
                }
                // Above the waterline: what's pinned, overdue, today and tonight. Below: what can wait, quieter.
                let above: Set<String> = ["Pinned", "Overdue", "Today", "This Evening", "Morning", "Afternoon", "Evening", "Anytime today"]
                let folds = focusLayout && filter == .today && search.isEmpty
                let nowId = folds ? nowTask?.id : nil
                let gs = groups
                if let d = bearingDayIfAhead {
                    let items = tasksDue(on: d)
                    Section {
                        if items.isEmpty {
                            Text("Open water: nothing due that day.").font(.system(.body, design: .serif).italic()).foregroundStyle(DS.Palette.inkSoft)
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, t in row(t).environment(\.waypointNumber, i + 1) }
                    } header: { ThemedSectionHeader(title: d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) }
                } else {
                // Chart Table: what's above the waterline is numbered as waypoints, in order.
                let numbers: [UUID: Int] = PaletteCache.look == .chart && filter == .today
                    ? Dictionary(gs.filter { above.contains($0.title) }.flatMap(\.items).enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { a, _ in a })
                    : [:]
                ForEach(gs, id: \.title) { g in
                    if !above.contains(g.title), gs.first(where: { !above.contains($0.title) })?.title == g.title, gs.contains(where: { above.contains($0.title) }) {
                        Section { Waterline() }.listRowBackground(Color.clear)
                    }
                    let foldable = folds && !above.contains(g.title)
                    let shown = foldable && !openSections.contains(g.title) ? [] : g.items.filter { $0.id != nowId }
                    if !(folds && above.contains(g.title) && shown.isEmpty) {
                        Section { ForEach(shown) { t in row(t).environment(\.waypointNumber, numbers[t.id]).opacity(above.contains(g.title) ? 1 : 0.82) } } header: {
                            if foldable { foldHeader(g.title, count: g.items.count) } else { ThemedSectionHeader(title: g.title + (folds ? " · \(shown.count)" : "")) }
                        }
                    }
                }
                }
                let waiting = filtered.filter(\.isWaitingOn)
                if !waiting.isEmpty {
                    Section {
                        ForEach(waiting) { row($0) }
                    } header: { Text("Waiting on others") } footer: {
                        // Who has what: "With Sam: 2 · With Alex: 1".
                        let who = memo.get(\.waitingWho) {
                            let d = Dictionary(grouping: waiting.compactMap { TaskAssign.who($0, ctx: ctx)?.name }, by: { $0 })
                            return d.map { "With \($0.key): \($0.value.count)" }.sorted().joined(separator: " · ")
                        }
                        if !who.isEmpty { Text(who) }
                    }
                }
            }

            if search.isEmpty, !selecting, bearingDayIfAhead == nil {
                let finished = doneTodayHere
                if !finished.isEmpty {
                    let title = "Done today"
                    let folded = focusLayout && filter == .today && !openSections.contains(title)
                    Section {
                        if !folded { ForEach(finished.prefix(50)) { t in row(t).opacity(0.75) } }
                    } header: {
                        if focusLayout && filter == .today { foldHeader(title, count: finished.count) } else { ThemedSectionHeader(title: "Done today · \(finished.count)") }
                    }
                }
            }

            if !searchDone.isEmpty {
                Section("Completed") {
                    ForEach(searchDone.prefix(100)) { t in row(t).opacity(0.7) }
                }
            }

            if filtered.isEmpty && searchDone.isEmpty {
                ContentUnavailableView(filter == .completed ? "Nothing completed yet" : "Nothing here",
                                       systemImage: filter == .today ? "sun.max" : "checkmark.circle",
                                       description: Text(filter == .today ? "A clear day. Add something, or enjoy it." : "Add a task above."))
                    .listRowBackground(Color.clear)
            }
        }
        .themedListStyle()
        .environment(\.taskSearchTerms, search.isEmpty ? [] : TaskSearch.terms(search))
        .premiumBackground(DS.Palette.warmth)
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .safeAreaInset(edge: .bottom) {
            if selecting { taskBulkBar } else if usesBottomAdd { TasksAddBar(text: $newTitle, focus: $addFocused, onSubmit: add).aboveBinnacle() }
        }
        // Like Apple Mail: while selecting, the tab bar steps aside so these actions are where your thumb is.
        .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
        .onChange(of: selecting) { _, on in AppRouter.shared.selectionMode = on }
        .onDisappear { if selecting { selecting = false; AppRouter.shared.selectionMode = false } }
    }

    /// Board shows the current list's open tasks plus recently done ones.
    private var boardTasks: [TaskItem] {
        let done = tasks.filter(\.isDone)
        switch filter {
        case .list(let l): return filtered + done.filter { $0.listName == l }
        case .tag(let t): return filtered + done.filter { $0.tags.contains(t) }
        default: return filtered + done.filter { $0.completedAt.map { Calendar.current.isDateInToday($0) } ?? false }
        }
    }

    /// iPhone: tap opens the task. Mac and wide iPad: it opens in an inspector beside the list (list + detail side by side).
    @ViewBuilder private func rowLink(_ t: TaskItem) -> some View {
        let label = TaskRow(task: t, showList: { if case .list = filter { return false }; return true }(), onRolled: showRolled)
        if Self.sideBySide && sizeClass == .regular {
            Button { inspected = t } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .listRowBackground(inspected?.id == t.id ? DS.Palette.accent.opacity(0.12) : nil)
        } else {
            NavigationLink { LazyView(TaskDetailView(task: t)) } label: { label }
        }
    }
    static var sideBySide: Bool { ProcessInfo.processInfo.isMacCatalystApp || UIDevice.current.userInterfaceIdiom == .pad }

    private var tasksHorizonDetail: String {
        let end = cal.startOfDay(for: Date()).addingTimeInterval(86_400)
        let due = filtered.filter { ($0.dueDate ?? .distantFuture) < end }.count
        let done = tasks.filter { $0.completedAt.map { cal.isDateInToday($0) } ?? false }.count
        return due == 0 ? (done > 0 ? "\(done) done today · clear sailing" : "Clear sailing · \(HorizonSky.daylightLeft())") : "\(due) to do today\(done > 0 ? " · \(done) done" : "")"
    }

    private var groups: [(title: String, items: [TaskItem])] { memo.get(\.groups) { computeGroups() } }

    /// The one task the "Do this now" card shows: the first thing above the waterline (pinned, overdue, then today in order).
    private var nowTask: TaskItem? {
        let above: Set<String> = ["Pinned", "Overdue", "Today", "This Evening", "Morning", "Afternoon", "Evening", "Anytime today"]
        return groups.filter { above.contains($0.title) }.flatMap(\.items).first { !$0.isDone && !TaskMeta.repeatDoneToday($0) }
            ?? filtered.first { !$0.isDone && !TaskMeta.repeatDoneToday($0) }
    }

    /// A section you can fold: "Tomorrow · 3 ›". Tap to open it; Keel remembers until you leave Tasks.
    private func foldHeader(_ title: String, count: Int) -> some View {
        let open = openSections.contains(title)
        return Button {
            withAnimation(.snappy) { if open { openSections.remove(title) } else { openSections.insert(title) } }
            Haptics.tap()
        } label: {
            HStack(spacing: 6) {
                ThemedSectionHeader(title: "\(title) · \(count)")
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).rotationEffect(.degrees(open ? 90 : 0))
                    .foregroundStyle(DS.Palette.inkSoft)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count) tasks")
        .accessibilityHint(open ? "Folds the section" : "Shows the tasks")
    }

    /// Today, split by time of day (the focus layout): tasks with a time go to morning, afternoon or evening;
    /// the rest are "Anytime today". Tonight's tasks join Evening.
    private func splitByTimeOfDay(_ out: [(title: String, items: [TaskItem])]) -> [(title: String, items: [TaskItem])] {
        guard let i = out.firstIndex(where: { $0.title == "Today" }) else { return out }
        let today = out[i].items + (out.first { $0.title == "This Evening" }?.items ?? [])
        func hour(_ t: TaskItem) -> Int? { t.hasDueTime ? t.dueDate.map { cal.component(.hour, from: $0) } : nil }
        let evening = Set(out.first { $0.title == "This Evening" }?.items.map(\.id) ?? [])
        let parts: [(title: String, items: [TaskItem])] = [
            ("Morning", today.filter { !evening.contains($0.id) && (hour($0) ?? 99) < 12 }),
            ("Afternoon", today.filter { !evening.contains($0.id) && (12..<17).contains(hour($0) ?? -1) }),
            ("Evening", today.filter { evening.contains($0.id) || (hour($0) ?? -1) >= 17 }),
            ("Anytime today", today.filter { !evening.contains($0.id) && hour($0) == nil }),
        ]
        var result = out.filter { $0.title != "This Evening" }
        result.remove(at: result.firstIndex { $0.title == "Today" }!)
        result.insert(contentsOf: parts, at: min(i, result.count))
        return result.filter { !$0.items.isEmpty }
    }

    private func computeGroups() -> [(title: String, items: [TaskItem])] {
        let active = filtered.filter { !$0.isWaitingOn }
        if filter == .upcoming {
            // Grouped by the day each one starts.
            let byDay = Dictionary(grouping: active) { TaskMeta.startDate($0).map { cal.startOfDay(for: $0) } ?? .distantFuture }
            return byDay.keys.sorted().map { d in (title: "Starts " + d.formatted(.dateTime.weekday(.wide).month().day()), items: byDay[d] ?? []) }
        }
        // A list with headings (Things-style): one section per heading, in the order they first appear.
        if case .list = filter, active.contains(where: { TaskMeta.heading($0) != nil }) {
            var order: [String] = []
            for t in active.sorted(by: { $0.createdAt < $1.createdAt }) {
                let h = TaskMeta.heading(t) ?? "Tasks"
                if !order.contains(h) { order.append(h) }
            }
            let byHeading = Dictionary(grouping: active) { TaskMeta.heading($0) ?? "Tasks" }
            let pinnedFirst: ([TaskItem]) -> [TaskItem] = { $0.sorted { ($0.isPinned ? 0 : 1, $0.dueDate ?? .distantFuture) < ($1.isPinned ? 0 : 1, $1.dueDate ?? .distantFuture) } }
            return order.map { (title: $0, items: pinnedFirst(byHeading[$0] ?? [])) }
        }
        let start = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: start)!
        let dayAfter = cal.date(byAdding: .day, value: 2, to: start)!
        let week = cal.date(byAdding: .day, value: 8, to: start)!
        let sortMode = Custom.taskSort                      // Settings → Customize Keel → Tasks
        func sorted(_ a: [TaskItem]) -> [TaskItem] {
            switch sortMode {
            case "priority": return a.sorted { ($0.priority.rawValue, $1.dueDate ?? .distantFuture) > ($1.priority.rawValue, $0.dueDate ?? .distantFuture) }
            case "title": return a.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            case "newest": return a.sorted { $0.createdAt > $1.createdAt }
            case "smart":                                       // what to do first: deadlines, importance, fit, energy
                let energy = EnergyLevel(rawValue: UserDefaults.standard.integer(forKey: "energy")) ?? .medium
                let scores = Dictionary(a.map { ($0.id, ADHDCoach.score($0, energy, 60)) }, uniquingKeysWith: { x, _ in x })
                return a.sorted { (scores[$0.id] ?? 0) > (scores[$1.id] ?? 0) }
            default: return a.sorted { ($0.dueDate ?? .distantFuture, -$0.priority.rawValue) < ($1.dueDate ?? .distantFuture, -$1.priority.rawValue) }
            }
        }
        let buckets: [(String, (TaskItem) -> Bool)] = [
            ("Overdue", { ($0.dueDate ?? .distantFuture) < start }),
            ("Today", { ($0.dueDate.map { $0 >= start && $0 < tomorrow }) == true }),
            ("Tomorrow", { ($0.dueDate.map { $0 >= tomorrow && $0 < dayAfter }) == true }),
            ("Next 7 Days", { ($0.dueDate.map { $0 >= dayAfter && $0 < week }) == true }),
            ("Later", { ($0.dueDate.map { $0 >= week }) == true }),
            ("No Date", { $0.dueDate == nil }),
        ]
        let pinned: [(title: String, items: [TaskItem])] = [("Pinned", sorted(active.filter(\.isPinned)))]
        // Things-style: tonight's tasks get their own section after Today.
        let evening = Custom.taskEveningSection ? active.filter { !$0.isPinned && TaskMeta.isEvening($0) && ($0.dueDate ?? .distantFuture) < tomorrow } : []
        let eveningIds = Set(evening.map(\.id))
        let rest = active.filter { !eveningIds.contains($0.id) }
        var out = pinned + buckets.map { (title, test) in (title, sorted(rest.filter { !$0.isPinned && test($0) })) }
        if let i = out.firstIndex(where: { $0.title == "Today" }) ?? out.firstIndex(where: { $0.title == "Overdue" }) {
            out.insert(("This Evening", sorted(evening)), at: i + 1)
        } else {
            out.insert(("This Evening", sorted(evening)), at: min(2, out.count))
        }
        let kept = out.filter { !$0.items.isEmpty }
        return focusLayout && filter == .today ? splitByTimeOfDay(kept) : kept
    }

    @ViewBuilder
    private func row(_ t: TaskItem) -> some View {
        rowLink(t)
        // One swipe rule across Keel: swipe right = done, swipe left = later (delete is at the end of the left swipe).
        .swipeActions(edge: .leading) {
            Button {
                let finished = t.isDone || TaskMeta.repeatDoneToday(t)
                withAnimation(.easeOut(duration: 0.28)) { _ = TaskActions.setDone(t, !finished) }
            } label: {
                let finished = t.isDone || TaskMeta.repeatDoneToday(t)
                Label(finished ? "Not done" : "Done", systemImage: finished ? "circle" : "checkmark")
            }.tint(DS.Palette.calm)
        }
        .swipeActions(edge: .trailing) {
            Button { move(t, days: 1) } label: { Label("Tomorrow", systemImage: "sunrise") }.tint(DS.Palette.warmth)
            Button { move(t, days: 7) } label: { Label("Next week", systemImage: "calendar") }.tint(DS.Palette.meeting)
            Button(role: .destructive) { withAnimation { TaskActions.delete(t, ctx: ctx) } } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            Button(t.isDone ? "Mark Not Done" : "Done", systemImage: t.isDone ? "circle" : "checkmark.circle") {
                withAnimation(.easeOut(duration: 0.28)) { _ = TaskActions.setDone(t, !t.isDone) }
            }
            #if !targetEnvironment(macCatalyst)
            if t.hasDueTime {
                Button(TaskAlarms.wanted(t) ? "Turn Off Full-Screen Alarm" : "Full-Screen Alarm", systemImage: TaskAlarms.wanted(t) ? "alarm.waves.left.and.right" : "alarm") {
                    t.useAlarm = !TaskAlarms.wanted(t)
                    TaskAlerts.schedule(t)
                    Haptics.tap()
                }
            }
            #endif
            Button("Start now (\(max(1, ADHDCoach.calibratedMinutes(t))) min)", systemImage: "timer") { NowTimer.start(t, ctx: ctx) }
            Menu("Duration: \(TaskDuration.label(ADHDCoach.minutes(t)))", systemImage: "clock") {
                ForEach(TaskDuration.presets, id: \.self) { m in
                    Button { t.estimatedMinutes = m; t.updatedAt = Date(); Haptics.tap() } label: {
                        if ADHDCoach.minutes(t) == m { Label(TaskDuration.label(m), systemImage: "checkmark") } else { Text(TaskDuration.label(m)) }
                    }
                }
            }
            Divider()
            Button("Today", systemImage: "sun.max") { TaskMeta.setEvening(t, false); move(t, days: 0) }
            Button(TaskMeta.isEvening(t) ? "Not This Evening" : "This Evening", systemImage: "moon.stars") {
                withAnimation(DS.spring) { TaskMeta.setEvening(t, !TaskMeta.isEvening(t)) }; Haptics.tap()
            }
            Button(TaskMeta.deadline(t) == nil ? "Set Deadline…" : "Change Deadline…", systemImage: "flag") { deadlineFor = t }
            Button("Tomorrow", systemImage: "sunrise") { move(t, days: 1) }
            Button("Next week", systemImage: "calendar") { move(t, days: 7) }
            Button("No date", systemImage: "calendar.badge.minus") { t.dueDate = nil; t.updatedAt = Date(); try? CalendarService.shared.push(t); TaskAlerts.cancel(t) }
            Menu("Priority") {
                ForEach(TaskPriority.allCases.reversed(), id: \.self) { p in
                    Button(p.label) { t.priority = p; t.updatedAt = Date(); try? CalendarService.shared.push(t) }
                }
            }
            Divider()
            Button(t.isPinned ? "Unpin" : "Pin", systemImage: t.isPinned ? "pin.slash" : "pin") {
                withAnimation(DS.spring) { t.isPinned.toggle() }; Haptics.tap()
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { TaskActions.duplicate(t, ctx: ctx) }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { TaskActions.delete(t, ctx: ctx) }
        }
    }

    /// The day picked on the Bearing strip, if it isn't today (today shows the usual list).
    private var bearingDayIfAhead: Date? { cal.isDateInToday(bearingDay) ? nil : bearingDay }
    private func tasksDue(on d: Date) -> [TaskItem] {
        let start = cal.startOfDay(for: d), end = start.addingTimeInterval(86_400)
        return openTasks.filter { guard let due = $0.dueDate else { return false }; return due >= start && due < end }
            .sorted { ($0.hasDueTime ? $0.dueDate! : .distantFuture) < ($1.hasDueTime ? $1.dueDate! : .distantFuture) }
    }
    private func dueCount(on d: Date) -> Int {
        let start = cal.startOfDay(for: d), end = start.addingTimeInterval(86_400)
        return openTasks.reduce(0) { n, t in (t.dueDate.map { $0 >= start && $0 < end } ?? false) ? n + 1 : n }
    }

    private func move(_ t: TaskItem, days: Int) {
        let day = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date()))!
        withAnimation(DS.spring) { TaskActions.reschedule(t, to: day) }
        Haptics.tap()
    }

    private func add() {
        guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var defaultList: String?
        var defaultDue: Date?
        switch filter {
        case .list(let l): defaultList = l
        case .today: defaultDue = cal.startOfDay(for: Date())
        default: break
        }
        var input = newTitle
        if case .tag(let tag) = filter, !input.contains("#\(tag)") { input += " #\(tag)" }
        QuickAdd.create(input, in: ctx, defaultList: defaultList, defaultDue: defaultDue)
        newTitle = ""
        Haptics.tap()
    }

    private func showRolled(_ next: Date) {
        withAnimation { toast = "Repeats — next: \(next.formatted(.relative(presentation: .named)))" }
        Task { try? await Task.sleep(for: .seconds(2.5)); withAnimation { toast = nil } }
    }
}

extension TaskPriority {
    var label: String { switch self { case .none: "None"; case .low: "Low"; case .medium: "Medium"; case .high: "High" } }
    var color: Color { switch self { case .none: DS.Palette.inkSoft; case .low: DS.Palette.meeting; case .medium: DS.Palette.warmth; case .high: .red } }
}

struct TaskRow: View {
    @Environment(\.taskSearchTerms) private var searchTerms
    @Environment(\.waypointNumber) private var waypoint
    @State private var ticking = false
    @Bindable var task: TaskItem
    var showList = true
    var onRolled: ((Date) -> Void)? = nil
    /// Done (or, for a repeat, today's turn done): crossed out.
    private var struck: Bool { task.isDone || TaskMeta.repeatDoneToday(task) }

    var body: some View {
        let prefs = TaskRowPrefs.current     // one cached read instead of six settings lookups per row
        let tags = task.tags                 // decoded once per row, not once per badge
        let deadline = tags.first { $0.hasPrefix(TaskMeta.deadlinePrefix) }.flatMap { ISO8601DateFormatter.dateOnly.date(from: String($0.dropFirst(TaskMeta.deadlinePrefix.count))) }
        let steps = task.microSteps
        HStack(spacing: DS.Space.m) {
            // Chart Table and Logbook: a ship's-log time column down the left.
            if ThemedLayout.usesTimeColumn { ThemedTimeColumn(date: task.hasDueTime ? task.dueDate : nil) }
            if let n = waypoint, PaletteCache.look == .chart, !task.isDone {
                // Chart Table: a numbered waypoint; tap the number to tick it off.
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { ticking = true }
                    Haptics.done()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        var next: Date?
                        TaskActions.quietly { withAnimation(.easeOut(duration: 0.28)) { next = TaskActions.setDone(task, true) } }
                        if let next { onRolled?(next) }
                        ticking = false
                    }
                } label: { WaypointBadge(number: n, isNext: n == 1, ticked: ticking).scaleEffect(ticking ? 1.15 : 1) }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark \(task.title) done")
            } else {
            CompletionCheck(isDone: Binding(get: { struck }, set: { done in
                if let next = TaskActions.setDone(task, done) { onRolled?(next) }
            }), linger: true)
            .tint(task.priority.color)
            .overlay(alignment: .topTrailing) {
                // Signal Flags theme: priority flies as a maritime signal flag.
                if PaletteCache.look == .flags && !task.isDone { SignalFlag(kind: task.priority).frame(width: 12, height: 8).offset(x: 6, y: -3) }
            }
            .overlay {
                // TickTick-style: the checkbox ring takes the priority color
                if task.priority != .none && !task.isDone {
                    Circle().strokeBorder(task.priority.color, lineWidth: 2).frame(width: 22, height: 22).allowsHitTesting(false)
                }
            }
            }
            VStack(alignment: .leading, spacing: 3) {
                if searchTerms.isEmpty {
                    Text(task.title).themedRowTitle().strikethrough(struck).foregroundStyle(struck ? DS.Palette.inkSoft : DS.Palette.ink)
                } else {
                    Text(EmailRow.lit(task.title, searchTerms, trim: false)).strikethrough(struck)
                        .foregroundStyle(struck ? DS.Palette.inkSoft : DS.Palette.ink)
                    if let hit = TaskSearch.hiddenMatch(task, searchTerms) {
                        // The word was in the task's notes or steps: show where.
                        Text(EmailRow.lit(hit, searchTerms, trim: true)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                    }
                }
                HStack(spacing: 6) {
                    if let d = task.dueDate {
                        Text(dueText(d)).themedTime().foregroundStyle(isLate(d) && !task.isDone && !prefs.calm ? DS.Palette.warmth : DS.Palette.inkSoft)
                    }
                    if task.isPinned { Image(systemName: "pin.fill").foregroundStyle(DS.Palette.accent) }
                    if TaskMeta.isWontDo(task) { Text("Won't do").foregroundStyle(.orange) }
                    if let s = TaskMeta.startDate(task), s > Date() { Label(s.formatted(.dateTime.month(.abbreviated).day()), systemImage: "arrow.right.to.line") }
                    if !TaskMeta.extraReminders(task).isEmpty { Image(systemName: "bell.badge") }
                    if task.blockedById != nil { Image(systemName: "lock.fill").accessibilityLabel("Blocked by another task") }
                    if TaskTimer.shared.isRunning(task) { Image(systemName: "stopwatch.fill").foregroundStyle(DS.Palette.warmth) }
                    if task.recurrence != nil { Image(systemName: "repeat") }
                    if task.alertOffsetMinutes != nil { Image(systemName: "bell") }
                    if task.locationName != nil { Image(systemName: "location") }
                    if !steps.isEmpty { Text("\(steps.filter(\.done).count)/\(steps.count)") }
                    if task.sourceEmailId != nil { Image(systemName: "envelope") }
                    if showList && prefs.showList && task.listName != "Inbox" { Text(task.listName) }
                    if prefs.showDuration && !task.isDone { Text("~\(ADHDCoach.minutes(task))m") }
                    if let dl = deadline {
                        Text("⚑ \(dl.formatted(.dateTime.month(.abbreviated).day()))").foregroundStyle(dl < Date().addingTimeInterval(2 * 86_400) ? DS.Palette.warmth : DS.Palette.inkSoft)
                    }
                    if tags.contains(TaskMeta.eveningTag) { Image(systemName: "moon.stars").foregroundStyle(.indigo) }
                    if prefs.showTags { ForEach(tags.filter { !TaskMeta.isHidden($0) }.prefix(2), id: \.self) { Text("#\($0)").foregroundStyle(DS.Palette.accent) } }
                }
                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer()
            if prefs.showEnergy { Image(systemName: task.energy.icon).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
        }
    }

    /// Late only once the day is over for date-only tasks (a task due "today" isn't late at 9 AM).
    private func isLate(_ d: Date) -> Bool {
        task.hasDueTime ? d < Date() : d < Calendar.current.startOfDay(for: Date())
    }

    private func dueText(_ d: Date) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(d) ? "Today" : cal.isDateInTomorrow(d) ? "Tomorrow" : cal.isDateInYesterday(d) ? "Yesterday"
            : d.formatted(.dateTime.month(.abbreviated).day())
        return task.hasDueTime ? "\(day) \(d.formatted(date: .omitted, time: .shortened))" : day
    }
}

/// Eisenhower matrix: important = medium/high priority; urgent = due within 2 days (or overdue).
struct MatrixView: View {
    let tasks: [TaskItem]
    var onRolled: (Date) -> Void
    /// Shown above the quadrants, inside the scroll view (the Tasks filter chips).
    var header: AnyView? = nil

    private func urgent(_ t: TaskItem) -> Bool {
        (t.dueDate ?? .distantFuture) < Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: Date()))!
    }
    private func important(_ t: TaskItem) -> Bool { t.priority.rawValue >= TaskPriority.medium.rawValue }

    var body: some View {
        let quadrants: [(String, String, Color, [TaskItem])] = [
            ("Do now", "Urgent & important", .red, tasks.filter { urgent($0) && important($0) }),
            ("Schedule", "Important, not urgent", DS.Palette.accent, tasks.filter { !urgent($0) && important($0) }),
            ("Quick / hand off", "Urgent, less important", DS.Palette.warmth, tasks.filter { urgent($0) && !important($0) }),
            ("Later / drop", "Neither", DS.Palette.inkSoft, tasks.filter { !urgent($0) && !important($0) }),
        ]
        ScrollView {
            if let header { header }
            FlexGrid(columns: 2, spacing: DS.Space.s) {
                ForEach(quadrants, id: \.0) { q in
                    GlassCard(tint: q.2) {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            Text(q.0).font(DS.Font.headline).foregroundStyle(q.2)
                            Text(q.1).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                            if q.3.isEmpty { Text("—").foregroundStyle(DS.Palette.inkSoft) }
                            ForEach(q.3.prefix(8)) { t in
                                NavigationLink { LazyView(TaskDetailView(task: t)) } label: {
                                    HStack(spacing: 6) {
                                        CompletionCheck(isDone: Binding(get: { t.isDone }, set: { done in
                                            if let next = TaskActions.setDone(t, done) { onRolled(next) }
                                        }), linger: true)
                                        .scaleEffect(0.8)
                                        Text(t.title).font(DS.Font.caption).lineLimit(2).foregroundStyle(DS.Palette.ink)
                                        Spacer(minLength: 0)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            if q.3.count > 8 { Text("+\(q.3.count - 8) more").font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                    }
                }
            }
            .padding()
        }
    }
}

struct TaskDetailView: View {
    @Bindable var task: TaskItem
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    /// Other open tasks (for "Blocked by") and list names, loaded once when the task opens: a live query of every task,
    /// re-sorted on each keystroke in the title, made typing here lag with a big task list.
    @State private var others: [TaskItem] = []
    @State private var lists: [String] = []
    @State private var breaking = false
    @State private var newStep = ""
    @State private var showRepeat = false
    @State private var newListName = ""
    @State private var showNewList = false
    @State private var confirmDelete = false
    @Query(filter: #Predicate<Goal> { !$0.isArchived }) private var goals: [Goal]
    @State private var showLocation = false
    @Query(filter: #Predicate<Project> { !$0.isArchived }) private var projects: [Project]

    private let cal = Calendar.current

    private func loadOthers() {
        guard others.isEmpty else { return }
        let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }, sortBy: [SortDescriptor(\.title)]))) ?? []
        let id = task.id
        others = open.filter { $0.id != id && $0.blockedById != id }
        lists = Array(Set(open.map(\.listName) + CalendarService.shared.reminderLists.map(\.title) + ["Inbox", task.listName])).sorted()
    }

    var body: some View {
        detailBody.savePoint { SavePoints.task(task) }
            .task { loadOthers() }
    }

    @ViewBuilder private var detailBody: some View {
        Form {
            Section {
                BufferedTextField("Title", text: $task.title, axis: .vertical).font(DS.Font.headline)
                Picker("Priority", selection: $task.priority) {
                    ForEach(TaskPriority.allCases.reversed(), id: \.self) { p in
                        Label(p.label, systemImage: p == .none ? "flag.slash" : "flag.fill").tint(p.color).tag(p)
                    }
                }
            }

            TaskCompletionSection(task: task)                // done: when, what got done, send a report; else "Mark done with details…"
            TaskTimerSection(task: task)
            Section { ConnectedStrip(key: "task:" + task.id.uuidString) }
            Section("When") {
                Toggle("Due date", isOn: Binding(
                    get: { task.dueDate != nil },
                    set: { on in task.dueDate = on ? cal.startOfDay(for: Date()) : nil }))
                if task.dueDate != nil {
                    DatePicker("Date", selection: Binding(get: { task.dueDate ?? Date() }, set: { setDay($0) }), displayedComponents: .date)
                    Toggle("Time", isOn: Binding(
                        get: { task.hasDueTime },
                        set: { on in
                            let day = cal.startOfDay(for: task.dueDate ?? Date())
                            task.dueDate = on ? cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) : day
                            if on && task.alertOffsetMinutes == nil { task.alertOffsetMinutes = 0 }
                        }))
                    if task.hasDueTime {
                        DatePicker("Time", selection: Binding(get: { task.dueDate ?? Date() }, set: { task.dueDate = $0 }), displayedComponents: .hourAndMinute)
                    }
                    Menu {
                        Button("None") { task.recurrence = nil }
                        Button("Daily") { task.recurrence = Recurrence(frequency: .daily) }
                        Button("Every weekday") { task.recurrence = .weekdaysOnly }
                        Button("Weekly on \(weekdayName)") {
                            task.recurrence = Recurrence(frequency: .weekly, weekdays: [cal.component(.weekday, from: task.dueDate ?? Date())])
                        }
                        Button("Monthly") { task.recurrence = Recurrence(frequency: .monthly) }
                        Button("Yearly") { task.recurrence = Recurrence(frequency: .yearly) }
                        Divider()
                        Button("Custom…") { showRepeat = true }
                    } label: {
                        LabeledContent("Repeat", value: task.recurrence?.label ?? "Never")
                    }
                    Picker("Alert", selection: $task.alertOffsetMinutes) {
                        ForEach(TaskAlerts.offsets, id: \.label) { Text($0.label).tag($0.minutes) }
                    }
                    if task.alertOffsetMinutes != nil && task.hasDueTime {
                        Toggle(isOn: Binding(get: { TaskAlarms.wanted(task) }, set: { task.useAlarm = $0; TaskAlerts.schedule(task) })) {
                            Label("Full-screen alarm", systemImage: "alarm")
                        }
                    }
                    if task.completionCount > 0 {
                        LabeledContent("Completed", value: "\(task.completionCount) times")
                    }
                }
            }

            Section {
                Button { AppleMessages.compose(TextDraft(context: task.title)) } label: { Label("Text someone about this", systemImage: "message") }
                    .foregroundStyle(DS.Palette.ink)
                ShareToTeamMenu(task: task)
            }

            Section {
                Button { showLocation = true } label: {
                    LabeledContent {
                        Text(task.locationName.map { "\(task.remindOnArrive ? "Arriving at" : "Leaving") \($0)" } ?? "None")
                    } label: { Label("Location", systemImage: "location") }
                }
                .foregroundStyle(DS.Palette.ink)
            } footer: {
                if task.locationName != nil { Text("Apple Reminders will alert you at this place, even when Keel is closed.") }
            }

            Section("Organize") {
                Picker("List", selection: $task.listName) {
                    ForEach(lists, id: \.self) { Text($0).tag($0) }
                }
                Picker("Project", selection: $task.projectId) {
                    Text("None").tag(UUID?.none)
                    ForEach(projects) { p in Text("\(p.emoji) \(p.name)").tag(Optional(p.id)) }
                }
                Toggle("Someday", isOn: $task.isSomeday)
                Picker("Goal", selection: $task.goalId) {
                    Text("None").tag(UUID?.none)
                    ForEach(goals) { g in Text("\(g.emoji) \(g.title)").tag(Optional(g.id)) }
                }
                Button("New list…") { showNewList = true }
                let routines = RoutineProgress.shared.routines.filter { RoutineFit.eligible(task, for: $0) }
                if !routines.isEmpty {
                    Menu {
                        ForEach(routines) { r in
                            Button(r.sourceList.map { "\(r.name) (moves to “\($0)”)" } ?? r.name, systemImage: r.icon) {
                                let becomesStep = r.sourceList == nil          // the loose task is cleared, so close this page
                                RoutineFit.add([task], to: r, ctx: ctx)
                                if becomesStep { dismiss() }
                            }
                        }
                    } label: { Label("Add to a routine", systemImage: "list.bullet.rectangle") }
                }
                TextField("Tags (comma separated)", text: Binding(
                    get: { TaskMeta.visibleTags(task).joined(separator: ", ") },
                    set: { task.tags = task.tags.filter(TaskMeta.isHidden) + $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "") }.filter { !$0.isEmpty } }))
                    .textInputAutocapitalization(.never)
            }

            Section("Plan") {
                Picker("Energy needed", selection: $task.energy) { ForEach(EnergyLevel.allCases) { Text($0.label).tag($0) } }
                TaskDurationEditor(task: task)
                Toggle("Waiting on someone else", isOn: $task.isWaitingOn)
                Picker("Blocked By", selection: $task.blockedById) {
                    Text("Nothing").tag(UUID?.none)
                    ForEach(others) { t in
                        Text(t.title).lineLimit(1).tag(Optional(t.id))
                    }
                }
                Button("Block time on my calendar") {
                    if let slot = CalendarService.shared.freeSlots(minMinutes: ADHDCoach.calibratedMinutes(task)).first {
                        try? CalendarService.shared.timeBlock(task, start: slot.start, minutes: ADHDCoach.calibratedMinutes(task))
                        Haptics.success()
                    }
                }
            }

            Section {
                ForEach($task.microSteps) { $step in
                    HStack {
                        CompletionCheck(isDone: $step.done)
                        TextField("Step", text: $step.text)
                        Text("\(step.minutes)m").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                .onDelete { task.microSteps.remove(atOffsets: $0) }
                .onMove { task.microSteps.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    Image(systemName: "plus").foregroundStyle(DS.Palette.accent)
                    TextField("Add a subtask", text: $newStep).onSubmit {
                        guard !newStep.isEmpty else { return }
                        task.microSteps.append(MicroStep(text: newStep, minutes: 5))
                        newStep = ""
                    }
                }
                Button { Task { await breakDown() } } label: {
                    Label(breaking ? "Thinking…" : "Break into tiny steps with AI", systemImage: "list.bullet.indent")
                }.disabled(breaking)
                if !task.microSteps.isEmpty {
                    Button("Print as a checklist", systemImage: "printer") {
                        ChecklistPrint.present(title: task.title, lines: task.microSteps.map { ChecklistPrint.Line(text: $0.text, done: $0.done) })
                    }
                }
            } header: { Text("Subtasks") } footer: { Text("Stuck? The first step is always small enough to start right now.") }

            if task.isDone || task.completionCount > 0 {
                Section {
                    HStack {
                        ForEach(TaskFeeling.allCases) { f in
                            Button { task.feeling = task.feeling == f ? nil : f; Haptics.tap() } label: {
                                VStack(spacing: 2) {
                                    Text(f.emoji).font(.title2)
                                    Text(f.label).font(.caption2).multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(task.feeling == f ? DS.Palette.accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: { Text("How did it feel?") } footer: {
                    Text("Notice what gives you energy (play, power, people) and what drains you. Your weekly review shows the pattern.")
                }
            }
            if let g = goals.first(where: { $0.id == task.goalId }), !g.why.isEmpty {
                Section("Why this matters") { Text("\(g.emoji) \(g.why)").foregroundStyle(DS.Palette.inkSoft) }
            }
            AssignSection(task: task)                       // hand it to someone
            WorkBackSection(task: task)                     // split a big deadline into dated steps
            Section {
                BufferedTextEditor(text: $task.notes).frame(minHeight: 100)
            } header: {
                HStack { Text("Notes"); Spacer(); KeelMicButton(text: $task.notes, context: .note, separator: "\n", size: 13) }
            }
            TaskExtrasSections(task: task)          // start date, more reminders, heading, fields, attachments, comments, won't do
            TaskAttachmentsSection(task: task)

            Section {
                Button("Delete task", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle("Task")
        .keelVoiceHost()
        .userActivity(KeelHandoff.taskType) { a in            // Handoff to your other devices
            a.title = task.title
            a.userInfo = ["id": task.id.uuidString]
            a.isEligibleForHandoff = true
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { TeamShareButton { .task(task) } }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(isPresented: $showLocation) { LocationPicker(task: task) }
        .sheet(isPresented: $showRepeat) { RecurrenceEditor(rule: $task.recurrence, anchor: task.dueDate ?? Date()) }
        .alert("New list", isPresented: $showNewList) {
            TextField("Name", text: $newListName)
            Button("Create") { if !newListName.isEmpty { task.listName = newListName; if !lists.contains(newListName) { lists = (lists + [newListName]).sorted() }; newListName = "" } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { TaskActions.delete(task, ctx: ctx); dismiss() }
        }
        .onDisappear {
            guard !task.isDeleted else { return }
            task.updatedAt = Date()
            try? CalendarService.shared.push(task)
            TaskAlerts.schedule(task)
        }
    }

    private var weekdayName: String {
        (task.dueDate ?? Date()).formatted(.dateTime.weekday(.wide))
    }

    /// Changing the day keeps the time of day.
    private func setDay(_ newDay: Date) {
        guard let old = task.dueDate else { task.dueDate = cal.startOfDay(for: newDay); return }
        let c = cal.dateComponents([.hour, .minute], from: old)
        task.dueDate = cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: newDay)
    }

    private func breakDown() async {
        breaking = true; defer { breaking = false }
        let steps = await AIRouter.shared.breakDown(task.title, minutesAvailable: task.estimatedMinutes)
        withAnimation(DS.spring) { task.microSteps = steps }
    }
}

/// Custom repeat: every N days/weeks/months/years, specific weekdays, optional end date.
struct RecurrenceEditor: View {
    @Binding var rule: Recurrence?
    let anchor: Date
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Recurrence(frequency: .weekly)
    @State private var hasEnd = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Repeat every", selection: $draft.frequency) {
                    ForEach(Recurrence.Frequency.allCases) { Text($0.unit.capitalized).tag($0) }
                }
                Stepper("Every \(draft.interval) \(draft.frequency.unit)\(draft.interval == 1 ? "" : "s")", value: $draft.interval, in: 1...30)
                if draft.frequency == .weekly {
                    Section("On") {
                        let symbols = Calendar.current.weekdaySymbols
                        ForEach(1...7, id: \.self) { d in
                            Toggle(symbols[d - 1], isOn: Binding(
                                get: { draft.weekdays.contains(d) },
                                set: { on in
                                    if on { draft.weekdays.append(d) } else { draft.weekdays.removeAll { $0 == d } }
                                    draft.weekdays.sort()
                                }))
                        }
                    }
                }
                Section {
                    Toggle("Count From When I Finish", isOn: Binding(get: { draft.fromCompletion == true }, set: { draft.fromCompletion = $0 ? true : nil }))
                } footer: { Text("Good for chores: “every 2 weeks” means 2 weeks after you last did it, not on a fixed date.") }
                Section {
                    Toggle("Ends", isOn: $hasEnd)
                    if hasEnd {
                        DatePicker("On", selection: Binding(get: { draft.endDate ?? anchor }, set: { draft.endDate = $0 }), displayedComponents: .date)
                    }
                }
                Section { Text(draft.label).foregroundStyle(DS.Palette.inkSoft) }
            }
            .navigationTitle("Custom repeat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if !hasEnd { draft.endDate = nil }
                        rule = draft
                        dismiss()
                    }
                }
            }
            .onAppear {
                draft = rule ?? Recurrence(frequency: .weekly, weekdays: [Calendar.current.component(.weekday, from: anchor)])
                hasEnd = draft.endDate != nil
            }
        }
    }
}

/// Tiny natural-language date parser using NSDataDetector (on-device, free).
enum NaturalDate {
    static func parse(_ s: String) -> (title: String, date: Date?) {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let m = det.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s) else { return (s, nil) }
        let title = s.replacingCharacters(in: r, with: "").trimmingCharacters(in: .whitespaces)
        return (title.isEmpty ? s : title, m.date)
    }
}

private struct ListName: Identifiable { var name: String; var id: String { name } }


// MARK: - Speed helpers

/// Remembers derived lists (filtered, grouped, sorted) for the length of one screen update.
/// A plain class in @State: writing to it never triggers another update.
final class TasksMemo {
    var all: [TaskItem]?
    var open: [TaskItem]?
    var lists: [String]?
    var tags: [String]?
    var filtered: [TaskItem]?
    var groups: [(title: String, items: [TaskItem])]?
    var searchDone: [TaskItem]?
    var waitingWho: String?
    func reset() { all = nil; open = nil; lists = nil; tags = nil; filtered = nil; groups = nil; searchDone = nil; waitingWho = nil }
    private var key = ""
    func resetIfChanged(_ k: String) {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "KeelNoMemoKeys") { reset(); return }
        #endif
        if k != key { key = k; reset() }
    }
    func get<T>(_ key: ReferenceWritableKeyPath<TasksMemo, T?>, _ make: () -> T) -> T {
        if let v = self[keyPath: key] { return v }
        let v = make(); self[keyPath: key] = v; return v
    }
}

@MainActor
/// Task row settings, read once and refreshed only when a setting changes (not six lookups per row per frame).
struct TaskRowPrefs {
    var calm: Bool, showList: Bool, showDuration: Bool, showTags: Bool, showEnergy: Bool
    nonisolated(unsafe) private static var cached: TaskRowPrefs?
    nonisolated(unsafe) private static var observer: NSObjectProtocol?
    static var current: TaskRowPrefs {
        if let c = cached { return c }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
                TaskRowPrefs.cached = nil
            }
        }
        let c = TaskRowPrefs(calm: UserDefaults.standard.bool(forKey: Prefs.calm), showList: Custom.taskShowList,
                             showDuration: Custom.taskShowDuration, showTags: Custom.taskShowTags, showEnergy: Custom.taskShowEnergy)
        cached = c
        return c
    }
}


// MARK: - Task search

/// Task matching that ignores case, accents and curly vs straight quotes, and looks in the title, notes,
/// tags, list name and every step. Every word must be somewhere in the task; "quoted words" must be together.
enum TaskSearch {
    static func terms(_ raw: String) -> [String] {
        let q = NoteQuery.parse(raw, match: .all)
        return (q.phrases + q.terms + q.tags.map { String($0.dropFirst()) } + q.titleTerms).filter { !$0.isEmpty }
    }
    /// A task's searchable text, prepared once per edit (not for every task on every letter you type).
    nonisolated(unsafe) private static var cache: [UUID: (stamp: Int, text: String)] = [:]
    static func text(_ t: TaskItem) -> String {
        let parts = [t.title, t.notes, t.listName] + t.tags + t.microSteps.map(\.text)
        var h = Hasher()
        h.combine(parts)                       // keyed on the text itself, so any edit is picked up
        let stamp = h.finalize()
        if let c = cache[t.id], c.stamp == stamp { return c.text }
        let s = NoteText.fold(parts.joined(separator: " \u{1F} "))
        if cache.count > 8_000 { cache.removeAll(keepingCapacity: true) }
        cache[t.id] = (stamp, s)
        return s
    }
    static func matches(_ t: TaskItem, _ terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        let hay = text(t)
        return terms.allSatisfy { hay.contains($0) }
    }
    /// A match that isn't in the title (in the notes or a step), to show under the title.
    static func hiddenMatch(_ t: TaskItem, _ terms: [String]) -> String? {
        let inTitle = { (s: String) in terms.contains { s.range(of: $0, options: NoteText.compare) != nil } }
        if terms.allSatisfy({ t.title.range(of: $0, options: NoteText.compare) != nil }) { return nil }
        if inTitle(t.notes) { return t.notes }
        if let step = t.microSteps.first(where: { inTitle($0.text) }) { return "Step: " + step.text }
        return nil
    }
}

private struct TaskSearchTermsKey: EnvironmentKey { static let defaultValue: [String] = [] }
extension EnvironmentValues {
    /// The words being searched for in Tasks, so rows can highlight them (empty when not searching).
    var taskSearchTerms: [String] {
        get { self[TaskSearchTermsKey.self] }
        set { self[TaskSearchTermsKey.self] = newValue }
    }
}


/// One tap: repeating tasks with a time are grouped by part of the day into routines (Morning, Afternoon,
/// Evening), so Today shows one routine stop instead of each task. The tasks themselves stay as they are.
@MainActor
enum RoutineConsolidate {
    static func run(tasks: [TaskItem]) -> Int {
        let cal = Calendar.current
        let picks = tasks.filter { !$0.isDone && $0.recurrence != nil && $0.hasDueTime && $0.dueDate != nil }
        let parts: [(String, String, ClosedRange<Int>)] = [("Morning", "sunrise.fill", 0...11), ("Afternoon", "sun.max.fill", 12...16), ("Evening", "moon.stars.fill", 17...23)]
        var all = RoutineStore.all
        var count = 0
        for (name, icon, hours) in parts {
            func minute(_ t: TaskItem) -> Int {
                let d = t.dueDate ?? Date()
                return cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d)
            }
            let inPart = picks.filter { hours.contains(minute($0) / 60) }
            let group = inPart.sorted { minute($0) < minute($1) }
            guard group.count >= 2, let firstTask = group.first else { continue }
            let start = minute(firstTask)
            let steps = group.map { Routine.Step(title: $0.title, minutes: max(1, ADHDCoach.minutes($0))) }
            let title = "\(name) tasks"
            if let i = all.firstIndex(where: { $0.name == title }) {
                let have = Set(all[i].steps.map { NoteText.fold($0.title) })
                all[i].steps += steps.filter { !have.contains(NoteText.fold($0.title)) }
                all[i].startAt = start
            } else {
                all.append(Routine(name: title, icon: icon, steps: steps, startAt: start))
            }
            count += group.count
        }
        if count > 0 { RoutineStore.all = all; Haptics.success() }
        return count
    }
}

// MARK: - Page layouts (Today first, Smart lists, Agenda; Classic is the list above)

extension TasksView {
    fileprivate var page: TasksPage { TasksPage.from(pageRaw) }

    /// Today first: Today in Now / Next / Later, with the add bar at the bottom.
    fileprivate var usesTodayFirst: Bool {
        page == .todayFirst && filter == .today && search.isEmpty && !selecting && bearingDayIfAhead == nil
    }
    fileprivate var usesAgendaToday: Bool {
        page == .agenda && filter == .today && search.isEmpty && !selecting && bearingDayIfAhead == nil
    }
    fileprivate var usesBottomAdd: Bool { page == .todayFirst && filter != .completed }
    fileprivate var showsListsHome: Bool {
        (page == .smartLists && listsHome) || (page == .todayFirst && onListsTab && listsHome)
    }

    /// Opening on a list you left open last time: Today first shows it under the Lists tab.
    fileprivate func settleTabs() {
        guard page == .todayFirst else { return }
        if filter != .today && filter != .upcoming { onListsTab = true; listsHome = false }
    }

    fileprivate func followFilter() {
        switch page {
        case .todayFirst:
            if filter == .today || filter == .upcoming { onListsTab = false }
            else { onListsTab = true; listsHome = false }
        case .smartLists: listsHome = false
        default: break
        }
    }

    fileprivate func openFilter(_ f: TaskFilter) {
        withAnimation(DS.spring) { filterKey = key(f); listsHome = false }
        Haptics.tap()
    }

    // MARK: Top of the page

    fileprivate var topBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            pageBar
            if !selecting && search.isEmpty { TeamTasksStrip() }
        }
    }
    @ViewBuilder fileprivate var pageBar: some View {
        switch page {
        case .classic:
            filterBar
        case .todayFirst:
            VStack(alignment: .leading, spacing: 4) {
                Picker("Show", selection: Binding(
                    get: { onListsTab ? 2 : filter == .upcoming ? 1 : 0 },
                    set: { v in
                        withAnimation(DS.spring) {
                            switch v {
                            case 1: onListsTab = false; filterKey = "upcoming"
                            case 2: onListsTab = true; listsHome = true
                            default: onListsTab = false; filterKey = "today"
                            }
                        }
                        Haptics.tap()
                    })) {
                    Text("Today").tag(0)
                    Text("Upcoming").tag(1)
                    Text("Lists").tag(2)
                }
                .pickerStyle(.segmented)
                if onListsTab && !listsHome { backRow("Lists") { listsHome = true } }
            }
            .padding(.horizontal).padding(.vertical, 6)
        case .smartLists:
            if !listsHome { backRow("Lists") { listsHome = true }.padding(.horizontal).padding(.vertical, 6) } else { Color.clear.frame(height: 1) }
        case .agenda:
            if filter != .today { backRow("Agenda") { filterKey = "today" }.padding(.horizontal).padding(.vertical, 6) } else { Color.clear.frame(height: 1) }
        }
    }

    fileprivate func backRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(DS.spring) { action() }; Haptics.tap() } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
            }
            .foregroundStyle(DS.Palette.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to \(title)")
    }

    // MARK: Today first

    /// Today split for Today first: overdue (in the banner), now, next, later.
    fileprivate var todayParts: (overdue: [TaskItem], now: [TaskItem], next: [TaskItem], later: [TaskItem]) {
        let start = cal.startOfDay(for: Date())
        let end = start.addingTimeInterval(86_400)
        let now = Date()
        let live = filtered.filter { !$0.isDone && !$0.isWaitingOn && !TaskMeta.repeatDoneToday($0) }
        let overdue = live.filter { ($0.dueDate ?? .distantFuture) < start }
        let overdueIds = Set(overdue.map(\.id))
        let today = live.filter { !overdueIds.contains($0.id) }
        let timed = today.filter { $0.hasDueTime && ($0.dueDate ?? .distantFuture) < end }.sorted { ($0.dueDate ?? now) < ($1.dueDate ?? now) }
        let timedIds = Set(timed.map(\.id))
        let untimed = today.filter { !timedIds.contains($0.id) }
            .sorted { ($0.isPinned ? 1 : 0, $0.priority.rawValue) > ($1.isPinned ? 1 : 0, $1.priority.rawValue) }
        // Now: what's due in the next hour and a half (or already past its time today), else the most important one.
        var nowItems = timed.filter { ($0.dueDate ?? .distantFuture) <= now.addingTimeInterval(90 * 60) }
        if nowItems.isEmpty, let first = untimed.first { nowItems = [first] }
        let used = Set(nowItems.map(\.id))
        let rest = timed.filter { !used.contains($0.id) } + untimed.filter { !used.contains($0.id) }
        return (overdue, nowItems, Array(rest.prefix(3)), Array(rest.dropFirst(3)))
    }

    /// Today's routines: the one you're in goes in Now, ones still to come in Next, the rest in Later.
    fileprivate var routineParts: (now: [Routine], next: [Routine], later: [Routine]) {
        let p = routineProgress
        let c = cal.dateComponents([.hour, .minute], from: Date())
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        var now: [Routine] = [], next: [Routine] = [], later: [Routine] = []
        for r in p.todays where !p.activeSteps(r).isEmpty {
            if p.isComplete(r) { later.append(r); continue }
            guard let s = r.startMinute else { later.append(r); continue }
            if m >= s - 15 && m <= s + max(r.totalMinutes, 15) + 45 { now.append(r) }
            else if s > m { next.append(r) } else { later.append(r) }
        }
        return (now, next.sorted { ($0.startMinute ?? 0) < ($1.startMinute ?? 0) }, later)
    }

    @ViewBuilder fileprivate var todayFirstSections: some View {
        let p = todayParts
        let r = routineParts
        if !p.overdue.isEmpty { overdueSection(p.overdue) }
        if !p.now.isEmpty || !r.now.isEmpty {
            Section {
                ForEach(r.now) { TaskRoutineRow(routine: $0).selectionDisabled() }
                ForEach(p.now) { row($0) }
            } header: { ThemedSectionHeader(title: "Now") }
        }
        if !p.next.isEmpty || !r.next.isEmpty {
            Section {
                ForEach(r.next) { TaskRoutineRow(routine: $0).selectionDisabled() }
                ForEach(p.next) { row($0) }
            } header: { ThemedSectionHeader(title: "Next") }
        }
        let laterCount = p.later.count + r.later.count
        if laterCount > 0 {
            Section {
                if openSections.contains("Later today") {
                    ForEach(p.later) { row($0).opacity(0.85) }
                    ForEach(r.later) { TaskRoutineRow(routine: $0).selectionDisabled() }
                }
            } header: { foldHeader("Later today", count: laterCount) }
        }
        TaskGoalsCard(done: doneTasks).listRowBackground(Color.clear)     // daily & weekly goals, streak
        waitingSection
    }

    /// "3 overdue from earlier · Move to today" (Undo puts them back), tap the count to see them.
    fileprivate func overdueSection(_ overdue: [TaskItem]) -> some View {
        Section {
            HStack(spacing: 10) {
                Button { withAnimation(.snappy) { showOverdue.toggle() }; Haptics.tap() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                        Text("\(overdue.count) overdue from earlier")
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).rotationEffect(.degrees(showOverdue ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(showOverdue ? "Hides them" : "Shows them")
                Spacer(minLength: 4)
                Button("Move to today") {
                    let before = overdue.map { (task: $0, due: $0.dueDate) }
                    let today = cal.startOfDay(for: Date())
                    withAnimation(DS.spring) { for t in overdue { TaskActions.reschedule(t, to: today) } }
                    try? ctx.save()
                    Haptics.success()
                    UndoCenter.shared.offer("Moved \(overdue.count) to today") {
                        for b in before where b.task.modelContext != nil {
                            b.task.dueDate = b.due; b.task.updatedAt = Date(); try? CalendarService.shared.push(b.task)
                        }
                        try? ctx.save()
                    }
                }
                .buttonStyle(.borderless)
                .fontWeight(.semibold)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.red)
            .listRowBackground(Color.red.opacity(0.08))
            .selectionDisabled()
            if showOverdue { ForEach(overdue) { row($0) } }
        }
    }

    @ViewBuilder fileprivate var waitingSection: some View {
        let waiting = filtered.filter(\.isWaitingOn)
        if !waiting.isEmpty {
            Section { ForEach(waiting) { row($0) } } header: { Text("Waiting on others") }
        }
    }

    // MARK: Agenda

    @ViewBuilder fileprivate var agendaSections: some View {
        BearingStrip(day: $bearingDay) { d in dueCount(on: d) }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()
        let p = todayParts
        if !p.overdue.isEmpty { overdueSection(p.overdue) }
        let start = cal.startOfDay(for: Date())
        let dayTasks = p.now + p.next + p.later
        let timed = dayTasks.filter { $0.hasDueTime && ($0.dueDate ?? .distantPast) >= start }
        let timedIds = Set(timed.map(\.id))
        let untimed = dayTasks.filter { !timedIds.contains($0.id) }
        let routines = routineProgress.todays.filter { !routineProgress.activeSteps($0).isEmpty }
        // One list by the clock: routines at their start, tasks at their time.
        let items = agendaItems(routines: routines, timed: timed)
        Section {
            if items.isEmpty {
                Text("Nothing at a set time today.").font(.subheadline.italic()).foregroundStyle(DS.Palette.inkSoft)
            }
            ForEach(items, id: \.id) { it in
                if let r = it.routine { TaskRoutineRow(routine: r).selectionDisabled() } else if let t = it.task { row(t) }
            }
        } header: { ThemedSectionHeader(title: "By the clock") }
        let loose = untimed.count + routines.filter { $0.startMinute == nil }.count
        if loose > 0 {
            Section {
                if openSections.contains("No time") {
                    ForEach(routines.filter { $0.startMinute == nil }) { TaskRoutineRow(routine: $0).selectionDisabled() }
                    ForEach(untimed) { row($0) }
                }
            } header: { foldHeader("No time", count: loose) }
        }
        Section {
            filterBar
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .selectionDisabled()
        } header: { ThemedSectionHeader(title: "Lists") }
        TaskGoalsCard(done: doneTasks).listRowBackground(Color.clear)
        waitingSection
    }

    fileprivate typealias AgendaItem = (id: String, minute: Int, routine: Routine?, task: TaskItem?)

    fileprivate func agendaItems(routines: [Routine], timed: [TaskItem]) -> [AgendaItem] {
        var out: [AgendaItem] = []
        for r in routines { if let m = r.startMinute { out.append((id: "r" + r.id.uuidString, minute: m, routine: r, task: nil)) } }
        for t in timed {
            let c = cal.dateComponents([.hour, .minute], from: t.dueDate ?? Date())
            out.append((id: "t" + t.id.uuidString, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0), routine: nil, task: t))
        }
        return out.sorted { $0.minute < $1.minute }
    }

    // MARK: Smart lists (also Today first's Lists tab)

    fileprivate var listsHomeView: some View {
        let start = cal.startOfDay(for: Date())
        let end = start.addingTimeInterval(86_400)
        let live = open
        let doneToday = tasks.filter { $0.completedAt.map { cal.isDateInToday($0) } ?? false }.count
        return List {
            if page == .todayFirst {
                topBar
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    TasksTile(title: "Today", icon: "sun.max.fill", color: DS.Palette.meeting,
                              count: live.filter { ($0.dueDate ?? .distantFuture) < end }.count) { openFilter(.today) }
                    TasksTile(title: "Upcoming", icon: "calendar", color: .red,
                              count: live.filter { ($0.dueDate ?? .distantPast) >= end }.count) { openFilter(.upcoming) }
                    TasksTile(title: "Inbox", icon: "tray.fill", color: DS.Palette.ink,
                              count: live.filter { $0.listName == "Inbox" }.count) { openFilter(.inbox) }
                    TasksTile(title: "All", icon: "list.bullet", color: .gray, count: live.count) { openFilter(.all) }
                    TasksTile(title: "Done today", icon: "checkmark", color: DS.Palette.calm, count: doneToday) { openFilter(.completed) }
                    TasksTile(title: "Someday", icon: "moon.zzz.fill", color: DS.Palette.warmth,
                              count: tasks.filter { !$0.isDone && $0.isSomeday }.count) { openFilter(.someday) }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            Section {
                homeRow("Next 7 Days", icon: "calendar.day.timeline.right", count: nil) { openFilter(.next7) }
                homeRow("Matrix", icon: "square.grid.2x2", count: nil) { openFilter(.matrix) }
            }
            Section {
                ForEach(lists, id: \.self) { l in
                    homeRow(l, icon: "list.bullet.circle.fill", count: live.filter { $0.listName == l }.count) { openFilter(.list(l)) }
                        .contextMenu {
                            if l != "Inbox" { Button("Delete “\(l)”…", systemImage: "trash", role: .destructive) { deletingList = l } }
                        }
                }
            } header: { Text("My lists") }
            if !tags.isEmpty {
                Section("Tags") {
                    ForEach(tags, id: \.self) { t in homeRow("#" + t, icon: "number", count: live.filter { $0.tags.contains(t) }.count) { openFilter(.tag(t)) } }
                }
            }
            Section("Smart lists") {
                ForEach(smartLists) { sl in
                    homeRow(sl.name, icon: sl.icon, count: nil) { openFilter(.smart(sl.id)) }
                        .contextMenu {
                            Button("Edit", systemImage: "pencil") { editingSmart = sl }
                            Button("Delete", systemImage: "trash", role: .destructive) { ctx.delete(sl) }
                        }
                }
                Button { newSmart = true } label: { Label("New smart list", systemImage: "plus") }
            }
            Section("Routines") {
                ForEach(routineProgress.todays.filter { !routineProgress.activeSteps($0).isEmpty }) { TaskRoutineRow(routine: $0) }
                NavigationLink { LazyView(RoutinesView()) } label: { Label("All routines", systemImage: "list.bullet.rectangle") }
            }
        }
        .themedListStyle()
        .premiumBackground(DS.Palette.warmth)
        .safeAreaInset(edge: .bottom) { TasksAddBar(text: $newTitle, focus: $addFocused, onSubmit: addFromHome).aboveBinnacle() }
    }

    fileprivate func homeRow(_ title: String, icon: String, count: Int?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(DS.Palette.accent).frame(width: 24)
                Text(title).foregroundStyle(DS.Palette.ink)
                Spacer()
                if let count { Text("\(count)").foregroundStyle(DS.Palette.inkSoft).monospacedDigit() }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft.opacity(0.6))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Added from the Lists home: no list or date assumed beyond what you typed.
    fileprivate func addFromHome() {
        guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        QuickAdd.create(newTitle, in: ctx)
        newTitle = ""
        Haptics.tap()
    }
}
