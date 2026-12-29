import SwiftUI
import SwiftData

// MARK: - Keel for Mac: the Logbook
//
// On a Mac, Keel is laid out like a Mac app, not a big phone. A real sidebar: your sections, then favorites and your
// pages as a tree, your task lists, this month's goals and settings, each with counts. Open items (a page, an email,
// a task) become tabs across the top, like a browser, so reading and writing never happen in a panel on top of
// something else. The Captain opens as a column on the right (⌘J) beside whatever tab you're on. Today is one page:
// the plan, today's meetings, a line to jot into today's note, and the timeline ("Full Today" shows the whole Today
// screen). The toolbar holds the Log field (⌘L) and Search (⌘F); ⌘K is the command bar. ⌘1–6 switch sections,
// ⌃Tab / ⌃⇧Tab move between tabs, ⌥⌘W closes a tab and ⇧⌘T reopens it. iPhone and iPad are unchanged.
// The Home board (MacBoard.swift) is the other layout: a dock along the top and Today as large blocks. The sidebar slides
// in there too. Pick either in the ⋯ menu or Settings → Customize Keel → Layout, which can also turn both off.

@MainActor
enum MacDesk {
    static let key = "mac.desk"
    static let body = "tool:body"             // in the Mac's bar even when it isn't in your menu bar
    static var isOn: Bool {
        ProcessInfo.processInfo.isMacCatalystApp && (UserDefaults.standard.object(forKey: key) as? Bool ?? true)
    }
}

struct MacDeskShell: View {
    @Bindable var router: AppRouter
    let items: [String]
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var openTasks: [TaskItem]
    @Query(filter: #Predicate<Goal> { !$0.isArchived && $0.horizon != nil }) private var goals: [Goal]
    @AppStorage("tasks.filter") private var taskFilter = "today"
    @State private var built: Set<String> = []
    @State private var lastTwo: [String] = []
    @State private var unread = 0
    @State private var logText = ""
    @State private var logNote: String?
    @State private var goalOpen: Goal?
    @State private var deletingList: String?
    @State private var tabs = MacTabs.shared
    @AppStorage("mac.captain") private var captainOpen = false
    @AppStorage("mac.today.full") private var fullToday = false
    @AppStorage(MacLayout.key) private var layoutRaw = MacLayout.board.rawValue
    @AppStorage("mac.board.side") private var sideOpen = false
    @AppStorage("mac.logbook.side") private var logSideOpen = true
    @State private var editor = BoardEditor.shared
    @FocusState private var logFocused: Bool

    /// Your tab bar's sections, plus Body if it isn't already one of them.
    private var sections: [String] {
        var s = items
        if !s.contains(MacDesk.body), TabBarConfig.valid(MacDesk.body) { s.append(MacDesk.body) }
        return s
    }

    private var current: String {
        sections.first { TabBarConfig.value($0) == router.tab } ?? sections.first ?? "today"
    }

    private var layout: MacLayout { MacLayout(rawValue: layoutRaw) ?? .board }

    var body: some View {
        let sel = current
        Group {
            if layout == .board { board(sel) } else { logbook(sel) }
        }
        .onAppear { built.insert(sel); lastTwo = [sel]; countUnread() }
        // Only the section you're on and the one before stay alive, so hidden sections don't redraw on every change.
        .onChange(of: router.tab) { _, _ in
            tabs.selected = nil                     // a section you switch to (sidebar, dock, ⌘1–6, a link) comes to the front
            lastTwo = Array(([current] + lastTwo.filter { $0 != current }).prefix(2))
            built = Set(lastTwo)
        }
        .task {
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); countUnread() }   // the Inbox count, once a minute
        }
        .sheet(item: $goalOpen) { g in NavigationStack { GoalDetailView(goal: g).macClose() } }
        .background { shortcuts }
    }

    /// Your sections, whatever tab you opened, and the Captain beside them. The same in both layouts.
    private func workspace(_ sel: String) -> some View {
        HStack(spacing: 0) {
            ZStack {
                ForEach(sections, id: \.self) { id in
                    if built.contains(id) || id == sel {
                        let shown = id == sel && tabs.selected == nil
                        sectionScreen(id)
                            .opacity(shown ? 1 : 0)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                }
                if let tab = tabs.current {
                    MacItemView(kind: tab.kind).id(tab.id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if captainOpen {
                Divider()
                captainColumn
                    .frame(width: 340)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        // Inbox, Tasks, Notes and Today open what you pick in a tab.
        .environment(\.macOpenTab) { kind in tabs.open(kind) }
    }

    private var layoutPicker: some View {
        Picker("Layout", selection: $layoutRaw) {
            ForEach(MacLayout.allCases) { l in Label(l.title, systemImage: l.icon).tag(l.rawValue) }
        }
    }

    // MARK: The Home board's frame

    private func board(_ sel: String) -> some View {
        VStack(spacing: 0) {
            boardBar(sel)
            if !tabs.tabs.isEmpty { MacTabStrip(sectionTitle: TabBarConfig.title(sel), sectionIcon: TabBarConfig.icon(sel), tabs: tabs) }
            Divider()
            HStack(spacing: 0) {
                if sideOpen {
                    sidebar(selected: sel).frame(width: 236).transition(.move(edge: .leading))
                    Divider()
                }
                workspace(sel)
            }
        }
        .background(DS.Palette.canvas)
    }

    private func boardBar(_ sel: String) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                barButton("Lists and pages", "sidebar.left", on: sideOpen) { withAnimation(.smooth(duration: 0.25)) { sideOpen.toggle() } }
                logField(150)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            dock(sel)
            HStack(spacing: 4) {
                if sel == "today" && tabs.selected == nil && !fullToday {
                    Button { editor.toggle() } label: {
                        Text(editor.on ? "Done" : "Edit board").font(.callout.weight(.semibold)).lineLimit(1).fixedSize()
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(DS.Palette.ink.opacity(0.07), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
                }
                barButton("Search (⌘F)", "magnifyingglass") { router.showSearch = true }
                barButton("Captain (⌘J)", "bubble.left.and.text.bubble.right", on: captainOpen) { withAnimation(.smooth(duration: 0.25)) { captainOpen.toggle() } }
                boardMenu
                // The other pages have this gear in their own top bar; the Home board has none.
                if sel == "today" && tabs.selected == nil && !fullToday {
                    PageSettingsButton(page: .today).font(.body.weight(.medium)).frame(width: 36, height: 34)
                        .buttonStyle(.plain).foregroundStyle(DS.Palette.ink).help("Today settings")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var boardMenu: some View {
        Menu {
            Button("Edit board", systemImage: "square.grid.2x2") {
                fullToday = false
                router.tab = .today
                tabs.selected = nil
                if !editor.on { editor.toggle() }
            }
            Toggle("Full Today screen", systemImage: "sun.max", isOn: $fullToday)
            Toggle("Lists and pages", systemImage: "sidebar.left", isOn: $sideOpen)
            layoutPicker.pickerStyle(.menu)
            Divider()
            Button("Change the menu bar", systemImage: "dock.rectangle") { router.showMenuBar = true }
            Button("All Keel settings", systemImage: "gearshape") { router.showSettings = true }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.medium)).frame(width: 36, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
        .help("Board, layout and settings").accessibilityLabel("Board, layout and settings")
    }

    private func barButton(_ title: String, _ icon: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.body.weight(.medium)).frame(width: 36, height: 34)
                .background(on ? DS.Palette.ink.opacity(0.1) : .clear, in: .rect(cornerRadius: 9)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
        .help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Your pages, along the top. The number is unread mail, and tasks due today.
    private func dock(_ sel: String) -> some View {
        HStack(spacing: 2) {
            ForEach(sections, id: \.self) { id in
                let on = id == sel && tabs.selected == nil
                let count = dockCount(id)
                Button {
                    router.tab = TabBarConfig.value(id)
                    tabs.selected = nil
                } label: {
                    Image(systemName: TabBarConfig.icon(id)).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(on ? DS.Palette.canvas : DS.Palette.ink)
                        .frame(width: 44, height: 36)
                        .background(on ? DS.Palette.ink : .clear, in: .rect(cornerRadius: 11))
                        .overlay(alignment: .topTrailing) {
                            if count > 0 {
                                Text(count > 99 ? "99+" : "\(count)").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                                    .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).background(BoardInk.strong(.orange), in: Capsule()).offset(x: 2, y: -2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { MenuBarMenu(id: id) }
                .help(TabBarConfig.title(id))
                .accessibilityLabel(TabBarConfig.title(id)).accessibilityValue(count > 0 ? "\(count)" : "")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(DS.Palette.ink.opacity(0.08), lineWidth: 0.8))
        .fixedSize()
    }
    private func dockCount(_ id: String) -> Int {
        if id == "inbox" { return unread }
        guard id == "tasks" else { return 0 }
        let end = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
        return openTasks.filter { ($0.dueDate ?? .distantFuture) < end }.count
    }

    // MARK: The Logbook's frame

    /// Its own bar, like the Home board's. As a NavigationSplitView the window had one shared top row, so a page's
    /// buttons and the Captain's X landed on top of each other there, and pushed out Search and the Log field.
    private func logbook(_ sel: String) -> some View {
        HStack(spacing: 0) {
            if logSideOpen {
                sidebar(selected: sel).frame(width: 236).transition(.move(edge: .leading))
                Divider()
            }
            VStack(spacing: 0) {
                logbookBar(sel)
                MacTabStrip(sectionTitle: TabBarConfig.title(sel), sectionIcon: TabBarConfig.icon(sel), tabs: tabs)
                Divider()
                workspace(sel)
            }
        }
        .background(DS.Palette.canvas)
    }

    private func logbookBar(_ sel: String) -> some View {
        HStack(spacing: 6) {
            barButton("Sidebar", "sidebar.left", on: logSideOpen) { withAnimation(.smooth(duration: 0.25)) { logSideOpen.toggle() } }
            logField(120)
            Spacer(minLength: 6)
            if sel == "today" && tabs.selected == nil {
                Picker("Today", selection: $fullToday) {
                    Text("Today page").tag(false)
                    Text("Full Today").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Today as one page, or the full Today screen")
            }
            Menu { layoutPicker.pickerStyle(.inline) } label: {
                Image(systemName: "square.grid.2x2").font(.body.weight(.medium)).frame(width: 36, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
            .help("Switch to the Home board").accessibilityLabel("Layout")
            barButton("Search (⌘F)", "magnifyingglass") { router.showSearch = true }
            barButton("Captain (⌘J)", "bubble.left.and.text.bubble.right", on: captainOpen) { withAnimation(.smooth(duration: 0.25)) { captainOpen.toggle() } }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// ⌘6 for Body (⌘1–5 are in the View menu), ⌘L for the Log field.
    private var shortcuts: some View {
        Group {
            if sections.contains("tool:body") {
                Button("") { router.tab = TabBarConfig.value("tool:body") }.keyboardShortcut("6")
            }
            Button("") { logFocused = true }.keyboardShortcut("l")
            Button("") { withAnimation(.smooth(duration: 0.25)) { captainOpen.toggle() } }.keyboardShortcut("j")
            // Tabs: next / previous (the section tab included), close, reopen the last closed.
            Button("") { tabs.step(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("") { tabs.step(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
            Button("") { tabs.closeSelected() }.keyboardShortcut("w", modifiers: [.command, .option])
            Button("") { tabs.reopen() }.keyboardShortcut("t", modifiers: [.command, .shift])
        }
        .hidden()
    }

    // MARK: Sidebar

    private func sidebar(selected: String) -> some View {
        let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
        let dueToday = openTasks.filter { ($0.dueDate ?? .distantFuture) < today }.count
        let lists = Dictionary(grouping: openTasks, by: \.listName).map { ($0.key, $0.value.count) }.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        let month = PeriodGoals.goals(goals, .month)
        return List {
            Section {
                ForEach(sections, id: \.self) { id in
                    let count: Int? = switch id { case "today": dueToday; case "inbox": unread; case "tasks": openTasks.count; default: nil }
                    sidebarRow(TabBarConfig.title(id), icon: TabBarConfig.icon(id), count: count, on: id == selected && tabs.selected == nil) {
                        router.tab = TabBarConfig.value(id)
                        tabs.selected = nil
                    }
                    .contextMenu { MenuBarMenu(id: id) }
                }
            }
            MacPagesSection { tabs.open(.note($0.id)) }.listRowSeparator(.hidden).listRowBackground(Color.clear)
            if !lists.isEmpty {
                Section("Lists") {
                    ForEach(lists, id: \.0) { name, n in
                        sidebarRow(name, icon: "list.bullet", count: n, on: selected == "tasks" && taskFilter == "list:" + name && tabs.selected == nil) {
                            taskFilter = "list:" + name
                            router.tab = .tasks
                            tabs.selected = nil
                        }
                        .contextMenu {
                            if name != "Inbox" { Button("Delete “\(name)”…", systemImage: "trash", role: .destructive) { deletingList = name } }
                        }
                    }
                }
                .confirmationDialog("Delete the list “\(deletingList ?? "")”?", isPresented: Binding(get: { deletingList != nil }, set: { if !$0 { deletingList = nil } }), titleVisibility: .visible) {
                    if let name = deletingList {
                        Button("Delete list and its tasks permanently", role: .destructive) {
                            TaskActions.deleteList(name, keepTasks: false, ctx: ctx)
                            if taskFilter == "list:" + name { taskFilter = "today" }
                            UndoCenter.shared.notify("Deleted “\(name)”"); deletingList = nil
                        }
                        Button("Delete list, move tasks to Inbox") {
                            TaskActions.deleteList(name, keepTasks: true, ctx: ctx)
                            if taskFilter == "list:" + name { taskFilter = "today" }
                            UndoCenter.shared.notify("Deleted “\(name)”. Its tasks are in the Inbox."); deletingList = nil
                        }
                    }
                } message: { Text("Deleted tasks don't go to Recently deleted and can't be undone. The list is also removed from Apple Reminders.") }
            }
            if !month.isEmpty {
                Section("Goals · \(GoalHorizon.month.label())") {
                    ForEach(month) { g in
                        sidebarRow(g.title, icon: PeriodGoals.isDone(g) ? "checkmark.circle.fill" : "target", count: nil, on: false,
                                   detail: g.target != nil ? PeriodGoals.progressText(g) : nil) { goalOpen = g }
                    }
                }
            }
            Section {
                sidebarRow("Settings", icon: "gearshape", count: nil, on: false) { router.showSettings = true }
            }
        }
        .listStyle(.plain)                       // the sidebar style turns into rounded cards outside a split view, cut off at this width
        .scrollContentBackground(.hidden)
        .background(DS.Palette.elevated)
    }

    private func sidebarRow(_ title: String, icon: String, count: Int?, on: Bool, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(on ? DS.Palette.canvas : DS.Palette.ink)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                if let detail { Text(detail).font(.caption2).foregroundStyle(on ? DS.Palette.canvas.opacity(0.8) : DS.Palette.inkSoft).lineLimit(1) }
                if let count, count > 0 {
                    Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(on ? DS.Palette.canvas.opacity(0.85) : DS.Palette.inkSoft)
                }
            }
            .font(.callout)
            .foregroundStyle(on ? DS.Palette.canvas : DS.Palette.ink)
            .padding(.vertical, 3).padding(.horizontal, 6)
            .background(on ? DS.Palette.ink : Color.clear, in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden).listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// A section's screen; Today is the Home board or the Today page, unless you chose Full Today.
    @ViewBuilder private func sectionScreen(_ id: String) -> some View {
        if id == "today" && !fullToday {
            if layout == .board { MacHomeBoard() } else { MacTodayPage() }
        } else {
            TabBarConfig.screen(id)
        }
    }

    // MARK: Captain

    private var captainColumn: some View {
        NavigationStack {
            AssistantView()
                .navigationBarTitleDisplayMode(.inline)          // beside its X, not in a second row under it
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { withAnimation(.smooth(duration: 0.25)) { captainOpen = false } } label: { Label("Hide", systemImage: "xmark") }
                            .help("Hide the Captain (⌘J)")
                    }
                }
        }
        .background(DS.Palette.canvas)
    }

    // MARK: Log field

    private func logField(_ least: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Nautical.chartRed)
            TextField("Log: “call the dentist fri 9am”, “lunch with Sam Thu 1pm”, “idea: …”  (⌘L)", text: $logText)
                .textFieldStyle(.plain)
                .focused($logFocused)
                .onSubmit(log)
            if let logNote { Text(logNote).font(.caption).foregroundStyle(DS.Palette.calm).lineLimit(1).transition(.opacity) }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(minWidth: least, idealWidth: 440, maxWidth: 560)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.Palette.ink.opacity(0.15), lineWidth: 0.8))
    }

    /// The same understanding as the Log button on iPhone: a task (dates and repeats), an event, a reminder or a note.
    private func log() {
        let t = logText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var said = ""
        switch CaptureClassifier.guess(t) {
        case .event:
            if let p = try? QuickEvent.create(t) { said = "Added \(p.title)" } else { said = "Added task “\(QuickAdd.create(t, in: ctx).title)”" }
        case .note:
            let body = t.hasPrefix("note:") || t.hasPrefix("idea:") ? String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces) : t
            _ = CaptureInbox.add(title: String(body.prefix(60)), blocks: SmartPaste.blocks(from: body), ctx: ctx)
            said = "Captured"
        case .reminder:
            let task = QuickAdd.create(t, in: ctx)
            if task.dueDate == nil { task.dueDate = Date().addingTimeInterval(3600) }
            said = "Reminder set"
        case .meal:
            let food = t
            Task { @MainActor in
                if let est = await MealEstimator.estimate(food) {
                    let verdict = DietChecker.check(name: est.name, ingredientsText: est.ingredients, facts: est.facts).verdict
                    _ = NutritionLog.logMeal(name: est.name, ingredients: est.ingredients, facts: est.facts, verdict: verdict, meal: FoodEntry.mealNow(), ctx: ctx)
                    try? ctx.save()
                }
            }
            said = "Logging meal…"
        case .task:
            said = "Added “\(QuickAdd.create(t, in: ctx).title)”"
        }
        try? ctx.save()
        Haptics.capture()
        logText = ""
        withAnimation { logNote = said }
        Task { @MainActor in try? await Task.sleep(for: .seconds(2.5)); withAnimation { logNote = nil } }
    }

    private func countUnread() {
        let d = FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isRead && !$0.isArchived })
        unread = (try? ctx.fetchCount(d)) ?? 0
    }
}
