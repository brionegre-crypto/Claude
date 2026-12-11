import SwiftUI
import SwiftData

// MARK: - Keel for Mac: the desk
//
// On a Mac, Keel is laid out like a Mac app, not a big phone: a real sidebar (your sections, then your task lists,
// this month's goals and settings, each with counts), the section in the middle, and what you pick opening beside it
// (Tasks, Inbox and Notes open items in a panel on the right). A toolbar holds the Log field (type anything: a task,
// an event, a note; ⌘L) and Search (⌘F). ⌘1–6 switch sections. Each section is built the first time you open it and
// kept ready. iPhone and iPad are unchanged. Settings → Customize Keel → Layout → "Mac desk layout" turns it off.

@MainActor
enum MacDesk {
    static let key = "mac.desk"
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
    @FocusState private var logFocused: Bool

    /// Your tab bar's sections, plus Body if it isn't already one of them.
    private var sections: [String] {
        var s = items
        if !s.contains("tool:body"), TabBarConfig.valid("tool:body") { s.append("tool:body") }
        return s
    }

    private var current: String {
        sections.first { TabBarConfig.value($0) == router.tab } ?? sections.first ?? "today"
    }

    var body: some View {
        let sel = current
        NavigationSplitView {
            sidebar(selected: sel)
                .navigationSplitViewColumnWidth(min: 200, ideal: 236, max: 320)
        } detail: {
            ZStack {
                ForEach(sections, id: \.self) { id in
                    if built.contains(id) || id == sel {
                        TabBarConfig.screen(id)
                            .opacity(id == sel ? 1 : 0)
                            .allowsHitTesting(id == sel)
                            .accessibilityHidden(id != sel)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) { logField }
            ToolbarItem(placement: .primaryAction) {
                Button { router.showSearch = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .help("Search everything (⌘F)")
            }
        }
        .onAppear { built.insert(sel); lastTwo = [sel]; countUnread() }
        // Only the section you're on and the one before stay alive, so hidden sections don't redraw on every change.
        .onChange(of: router.tab) { _, _ in
            lastTwo = Array(([current] + lastTwo.filter { $0 != current }).prefix(2))
            built = Set(lastTwo)
        }
        .task {
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); countUnread() }   // the Inbox count, once a minute
        }
        .sheet(item: $goalOpen) { g in NavigationStack { GoalDetailView(goal: g) } }
        .background {
            // ⌘6 for Body (⌘1–5 are in the View menu), ⌘L for the Log field.
            Group {
                if sections.contains("tool:body") {
                    Button("") { router.tab = TabBarConfig.value("tool:body") }.keyboardShortcut("6")
                }
                Button("") { logFocused = true }.keyboardShortcut("l")
            }
            .hidden()
        }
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
                    sidebarRow(TabBarConfig.title(id), icon: TabBarConfig.icon(id), count: count, on: id == selected) {
                        router.tab = TabBarConfig.value(id)
                    }
                }
            }
            if !lists.isEmpty {
                Section("Lists") {
                    ForEach(lists, id: \.0) { name, n in
                        sidebarRow(name, icon: "list.bullet", count: n, on: selected == "tasks" && taskFilter == "list:" + name) {
                            taskFilter = "list:" + name
                            router.tab = .tasks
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
        .listStyle(.sidebar)
        .navigationTitle("Keel")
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
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Log field

    private var logField: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Nautical.chartRed)
            TextField("Log: “call the dentist fri 9am”, “lunch with Sam Thu 1pm”, “idea: …”  (⌘L)", text: $logText)
                .textFieldStyle(.plain)
                .focused($logFocused)
                .onSubmit(log)
            if let logNote { Text(logNote).font(.caption).foregroundStyle(DS.Palette.calm).lineLimit(1).transition(.opacity) }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(minWidth: 320, idealWidth: 520, maxWidth: 640)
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
