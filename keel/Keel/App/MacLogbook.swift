import SwiftUI
import SwiftData
import EventKit

// MARK: - Keel for Mac: the Logbook's tabs, pages and Today page
//
// Open items (a page, an email, a task) become tabs across the top of the window, like a browser. The first tab is
// always the section you picked in the sidebar. Opening something replaces the "preview" tab (shown in italics) until
// you keep it (double-click the tab), so tabs don't pile up. Tabs are remembered between launches.

enum MacTabKind: Codable, Hashable {
    case note(UUID)
    case email(String)
    case task(UUID)
}

struct MacTab: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: MacTabKind
    var preview = true
}

@MainActor @Observable
final class MacTabs {
    static let shared = MacTabs()
    private static let key = "mac.tabs"

    var tabs: [MacTab] = []
    /// The open tab; nil is the section tab.
    var selected: UUID?
    private var closed: [MacTab] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let t = try? JSONDecoder().decode([MacTab].self, from: d) {
            tabs = t
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(tabs) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    var current: MacTab? { selected.flatMap { id in tabs.first { $0.id == id } } }

    /// Opens an item in a tab: the one it's already in, else the preview tab, else a new tab after this one.
    func open(_ kind: MacTabKind, keep: Bool = false) {
        if let i = tabs.firstIndex(where: { $0.kind == kind }) {
            if keep { tabs[i].preview = false }
            selected = tabs[i].id
            save()
            return
        }
        let tab = MacTab(kind: kind, preview: !keep)
        if let i = tabs.firstIndex(where: \.preview) {
            tabs[i] = tab
        } else if let cur = selected, let i = tabs.firstIndex(where: { $0.id == cur }) {
            tabs.insert(tab, at: i + 1)
        } else {
            tabs.append(tab)
        }
        selected = tab.id
        save()
    }

    func keep(_ id: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[i].preview = false
        save()
    }

    func close(_ id: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        closed.append(tabs.remove(at: i))
        if selected == id { selected = i > 0 ? tabs[i - 1].id : tabs.first?.id }
        save()
    }

    func closeSelected() { if let s = selected { close(s) } }

    func closeOthers(_ id: UUID) {
        closed += tabs.filter { $0.id != id }
        tabs.removeAll { $0.id != id }
        selected = id
        save()
    }

    func reopen() {
        guard let t = closed.popLast() else { return }
        open(t.kind, keep: !t.preview)
    }

    /// ⌃Tab / ⌃⇧Tab: the next or previous tab, the section tab included.
    func step(_ by: Int) {
        let ids: [UUID?] = [nil] + tabs.map(\.id)
        let i = ids.firstIndex(of: selected) ?? 0
        selected = ids[(i + by + ids.count) % ids.count]
    }

    func move(from: IndexSet, to: Int) {
        tabs.move(fromOffsets: from, toOffset: to)
        save()
    }
}

/// Set by the Mac Logbook: screens open items in a tab instead of beside or over the list.
private struct MacOpenTabKey: EnvironmentKey { static let defaultValue: ((MacTabKind) -> Void)? = nil }
extension EnvironmentValues {
    var macOpenTab: ((MacTabKind) -> Void)? {
        get { self[MacOpenTabKey.self] }
        set { self[MacOpenTabKey.self] = newValue }
    }
}

// MARK: Tab strip

struct MacTabStrip: View {
    let sectionTitle: String
    let sectionIcon: String
    @Bindable var tabs: MacTabs

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                MacTabChip(title: sectionTitle, icon: .symbol(sectionIcon), on: tabs.selected == nil, preview: false,
                           select: { tabs.selected = nil }, close: nil)
                ForEach(tabs.tabs) { t in
                    MacItemTabChip(tab: t, on: tabs.selected == t.id, tabs: tabs)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(DS.Palette.canvas)
    }
}

enum MacTabIcon { case symbol(String), emoji(String) }

struct MacTabChip: View {
    let title: String
    let icon: MacTabIcon
    let on: Bool
    let preview: Bool
    let select: () -> Void
    let close: (() -> Void)?
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            switch icon {
            case .symbol(let s): Image(systemName: s).font(.caption).foregroundStyle(on ? DS.Palette.ink : DS.Palette.inkSoft)
            case .emoji(let e): Text(e).font(.caption)
            }
            Text(title.isEmpty ? "Untitled" : title)
                .font(.callout)
                .italic(preview)
                .lineLimit(1)
                .foregroundStyle(on ? DS.Palette.ink : DS.Palette.inkSoft)
                .frame(maxWidth: 190, alignment: .leading)
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DS.Palette.inkSoft)
                        .frame(width: 16, height: 16)
                        .background(hover ? DS.Palette.ink.opacity(0.08) : .clear, in: .rect(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .opacity(on || hover ? 1 : 0)
                .help("Close tab (⌥⌘W)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, close == nil ? 10 : 4)
        .padding(.vertical, 5)
        .background(on ? DS.Palette.elevated : (hover ? DS.Palette.ink.opacity(0.05) : .clear), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? DS.Palette.ink.opacity(0.14) : .clear, lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// An item's tab: its title and icon are read from the page, email or task it shows.
struct MacItemTabChip: View {
    let tab: MacTab
    let on: Bool
    let tabs: MacTabs
    @Environment(\.modelContext) private var ctx
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let (title, icon) = label
        MacTabChip(title: title, icon: icon, on: on, preview: tab.preview,
                   select: { tabs.selected = tab.id }, close: { tabs.close(tab.id) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { tabs.keep(tab.id) })
            .contextMenu {
                if tab.preview { Button("Keep Open", systemImage: "pin") { tabs.keep(tab.id) } }
                switch tab.kind {
                case .note(let id): Button("Open in New Window", systemImage: "macwindow.badge.plus") { openWindow(id: "note", value: id) }
                case .email(let id): Button("Open in New Window", systemImage: "macwindow.badge.plus") { openWindow(id: "mail", value: id) }
                case .task: EmptyView()
                }
                Divider()
                Button("Close Tab", systemImage: "xmark") { tabs.close(tab.id) }
                Button("Close Other Tabs") { tabs.closeOthers(tab.id) }
            }
    }

    private var label: (String, MacTabIcon) {
        switch tab.kind {
        case .note(let id):
            let n = try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first
            guard let n else { return ("Page not found", .symbol("doc.questionmark")) }
            if let e = n.icon, !e.isEmpty { return (n.title, .emoji(e)) }
            return (n.title, .symbol(n.isDatabase ? "tablecells" : "doc.text"))
        case .email(let id):
            let e = try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.id == id })).first
            guard let e else { return ("Email not found", .symbol("envelope.badge.shield.half.filled")) }
            return (e.subject.isEmpty ? e.fromName : e.subject, .symbol("envelope"))
        case .task(let id):
            let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
            guard let t else { return ("Task not found", .symbol("questionmark.circle")) }
            return (t.title, .symbol(t.isDone ? "checkmark.circle.fill" : "circle"))
        }
    }
}

// MARK: What a tab shows

struct MacItemView: View {
    let kind: MacTabKind

    var body: some View {
        switch kind {
        case .note(let id): MacNoteTab(id: id)
        case .email(let id):
            EmailWindow(id: id)
                // Archiving or deleting the email closes its tab.
                .environment(\.advanceAfterArchive) { _ in MacTabs.shared.closeSelected(); return true }
        case .task(let id): MacTaskTab(id: id)
        }
    }
}

private struct MacNoteTab: View {
    @Query private var notes: [Note]
    init(id: UUID) { _notes = Query(filter: #Predicate<Note> { $0.id == id }) }

    var body: some View {
        NavigationStack {
            if let n = notes.first {
                NoteOrCanvas(note: n)
            } else {
                ContentUnavailableView("Page not found", systemImage: "doc.questionmark", description: Text("It may have been deleted."))
            }
        }
    }
}

private struct MacTaskTab: View {
    @Query private var tasks: [TaskItem]
    init(id: UUID) { _tasks = Query(filter: #Predicate<TaskItem> { $0.id == id }) }

    var body: some View {
        NavigationStack {
            if let t = tasks.first {
                TaskDetailView(task: t)
            } else {
                ContentUnavailableView("Task not found", systemImage: "questionmark.circle", description: Text("It may have been deleted."))
            }
        }
    }
}

// MARK: Pages in the sidebar

/// Your pages as a tree, newest first, plus favorites (pinned pages). Its own view, so editing a page only redraws
/// this list, not the whole window.
struct MacPagesSection: View {
    let open: (Note) -> Void
    @Query private var top: [Note]
    @Query(filter: #Predicate<Note> { $0.isPinned && !$0.isTemplate }, sort: \Note.sortIndex) private var pinned: [Note]

    init(open: @escaping (Note) -> Void) {
        self.open = open
        var d = FetchDescriptor<Note>(predicate: #Predicate { $0.parentId == nil && !$0.isTemplate },
                                      sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        d.fetchLimit = 25
        _top = Query(d)
    }

    var body: some View {
        if !pinned.isEmpty {
            Section("Favorites") {
                ForEach(pinned) { n in MacPageRow(note: n, open: open, depth: 0, tree: false) }
            }
        }
        Section("Pages") {
            ForEach(top) { n in MacPageRow(note: n, open: open, depth: 0, tree: true) }
            Button { AppRouter.shared.tab = .notes; MacTabs.shared.selected = nil } label: {
                Label("All pages", systemImage: "ellipsis").font(.callout).foregroundStyle(DS.Palette.inkSoft)
            }
            .buttonStyle(.plain)
        }
    }
}

struct MacPageRow: View {
    let note: Note
    let open: (Note) -> Void
    let depth: Int
    let tree: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if tree && !note.isDatabase && depth < 4 {
                    Button { withAnimation(.snappy(duration: 0.18)) { expanded.toggle() } } label: {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundStyle(DS.Palette.inkSoft)
                            .frame(width: 14, height: 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "Collapse" : "Expand")
                } else {
                    Spacer().frame(width: 14)
                }
                Button { open(note) } label: {
                    HStack(spacing: 6) {
                        if let e = note.icon, !e.isEmpty { Text(e).font(.caption) }
                        else { Image(systemName: note.isDatabase ? "tablecells" : "doc.text").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                        Text(note.title.isEmpty ? "Untitled" : note.title).font(.callout).lineLimit(1).foregroundStyle(DS.Palette.ink)
                        if note.isLocked { Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(DS.Palette.inkSoft) }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, CGFloat(depth) * 12)
            if expanded { MacPageChildren(parent: note.id, open: open, depth: depth + 1) }
        }
    }
}

/// A page's sub-pages, fetched only while it's expanded.
private struct MacPageChildren: View {
    let open: (Note) -> Void
    let depth: Int
    @Query private var kids: [Note]

    init(parent: UUID, open: @escaping (Note) -> Void, depth: Int) {
        self.open = open
        self.depth = depth
        let p: UUID? = parent
        _kids = Query(filter: #Predicate<Note> { $0.parentId == p && !$0.isTemplate }, sort: \Note.sortIndex)
    }

    var body: some View {
        if kids.isEmpty {
            Text("No pages inside").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                .padding(.leading, CGFloat(depth) * 12 + 20).padding(.vertical, 2)
        } else {
            ForEach(kids) { k in MacPageRow(note: k, open: open, depth: depth, tree: true) }
        }
    }
}

// MARK: Today page

/// Today as one page: the plan (Top 3 and what's due), today's meeting notes, a line to jot into today's note,
/// and the day's timeline beside it. "Full Today" (top right) shows the complete Today screen.
struct MacTodayPage: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.macOpenTab) private var openTab
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }, sort: \TaskItem.dueDate) private var open: [TaskItem]
    @Query(filter: #Predicate<Note> { $0.folder == "Meetings" }, sort: \Note.updatedAt, order: .reverse) private var meetingNotes: [Note]
    @State private var top3 = KitTop3Day(day: Kit.dayKey(), items: [], done: [])
    @State private var events: [EKEvent] = []
    @State private var jot = ""
    @State private var jotted: [String] = []
    @State private var pickingTop3 = false
    @AppStorage("mac.today.timeline") private var showTimeline = true
    @FocusState private var jotting: Bool

    private static let arrangeKey = "mac.today.arrange"
    private static let parts = [ArrangePiece(id: "title", title: "Date and title", icon: "calendar"), ArrangePiece(id: "plan", title: "The plan", icon: "3.circle"),
                                ArrangePiece(id: "meetings", title: "Today's meetings", icon: "waveform"), ArrangePiece(id: "notes", title: "Today's note", icon: "note.text")]

    private var endOfToday: Date { Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400) }
    private var dueToday: [TaskItem] { open.filter { ($0.dueDate ?? .distantFuture) < endOfToday } }
    private var todaysMeetings: [Note] {
        let start = Calendar.current.startOfDay(for: Date())
        return meetingNotes.filter { $0.createdAt >= start || $0.updatedAt >= start }.prefix(4).map { $0 }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Every part can move or go, with any Today card, number or tool between them (Edit page).
                    ArrangePage(key: Self.arrangeKey, defaults: Self.parts.map(\.id), own: Self.parts, spacing: 22) { id in
                        switch id {
                        case "title": pageTitle
                        case "plan": plan
                        case "meetings": if !todaysMeetings.isEmpty { meetings }
                        default: notes
                        }
                    }
                    HStack(spacing: 10) {
                        ArrangeButton(key: Self.arrangeKey)
                        Toggle("Timeline", isOn: $showTimeline).toggleStyle(.button)
                    }
                    .buttonStyle(.bordered).font(.caption).tint(DS.Palette.accent)
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 28)
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showTimeline {
                Divider()
                timeline.frame(width: 330)
            }
        }
        .background(DS.Palette.canvas)
        .onAppear { loadTop3(); loadEvents(); loadJotted() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in loadEvents() }
        .sheet(isPresented: $pickingTop3, onDismiss: loadTop3) { NavigationStack { KitTop3View().macClose() } }
    }

    private var pageTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()).uppercased())
                .font(.caption.monospaced()).tracking(1.2).foregroundStyle(DS.Palette.inkSoft)
            Text("Today").font(.system(size: 34, weight: .semibold, design: .serif)).foregroundStyle(DS.Palette.ink)
        }
    }

    // MARK: Plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("The plan")
            let picked = top3.items.enumerated().filter { !$0.element.isEmpty }
            if picked.isEmpty {
                Button { pickingTop3 = true } label: {
                    Label("Pick the 3 that would make today a win", systemImage: "3.circle")
                        .font(.callout).foregroundStyle(DS.Palette.ink)
                }
                .buttonStyle(.plain)
            } else {
                ForEach(picked, id: \.offset) { i, text in
                    let done = top3.done[safe: i] == true
                    Button { toggleTop3(i) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? DS.Palette.calm : DS.Palette.ink)
                            Text(text).font(.body.weight(.semibold)).strikethrough(done).foregroundStyle(done ? DS.Palette.inkSoft : DS.Palette.ink)
                            Text("Top 3").font(.caption2.monospaced()).foregroundStyle(DS.Palette.inkSoft)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DS.Palette.ink.opacity(0.2)))
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button("Change Top 3") { pickingTop3 = true }.font(.caption).buttonStyle(.plain).foregroundStyle(DS.Palette.inkSoft)
            }
            if !dueToday.isEmpty {
                ForEach(dueToday.prefix(12)) { t in
                    HStack(spacing: 10) {
                        Button {
                            TaskActions.setDone(t, true)
                            try? ctx.save()
                            Haptics.success()
                        } label: { Image(systemName: "square").foregroundStyle(DS.Palette.ink) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mark “\(t.title)” done")
                        Button { openTab?(.task(t.id)) } label: {
                            HStack(spacing: 6) {
                                Text(t.title).foregroundStyle(DS.Palette.ink).lineLimit(1)
                                if t.listName != "Inbox" {
                                    Text(t.listName).font(.caption2.monospaced()).foregroundStyle(DS.Palette.inkSoft)
                                }
                                if let d = t.dueDate, d < Calendar.current.startOfDay(for: Date()) {
                                    Text("overdue").font(.caption2.monospaced()).foregroundStyle(Nautical.chartRed)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                if dueToday.count > 12 {
                    Button("\(dueToday.count - 12) more in Tasks") { AppRouter.shared.tab = .tasks }
                        .font(.caption).buttonStyle(.plain).foregroundStyle(DS.Palette.inkSoft)
                }
            } else if picked.isEmpty {
                Text("Nothing due today.").font(.callout).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    // MARK: Meetings

    private var meetings: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Meetings")
            ForEach(todaysMeetings) { n in
                Button { openTab?(.note(n.id)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(n.icon ?? "🎙️") \(n.title.isEmpty ? "Meeting" : n.title)").font(.callout.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                        if let s = n.aiSummary, !s.isEmpty {
                            Text(s).font(.callout).foregroundStyle(DS.Palette.inkSoft).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Text("Open →").font(.caption).foregroundStyle(Nautical.chartRed)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Palette.elevated, in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.Palette.ink.opacity(0.15)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Notes (today's note)

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                label("Notes")
                Spacer()
                Button("Open today's note") { openTab?(.note(DailyNote.today(ctx).id)) }
                    .font(.caption).buttonStyle(.plain).foregroundStyle(DS.Palette.inkSoft)
            }
            ForEach(Array(jotted.enumerated()), id: \.offset) { _, line in
                Text(line).font(.body).foregroundStyle(DS.Palette.ink).textSelection(.enabled)
            }
            TextField("Jot a line… Return adds it to today's note", text: $jot, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($jotting)
                .onSubmit(addJot)
                .padding(.vertical, 6)
        }
    }

    private func addJot() {
        let line = jot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        let n = DailyNote.today(ctx)
        n.blocks.append(NoteBlock(kind: .text, text: line))
        n.updatedAt = Date()
        try? ctx.save()
        jot = ""
        jotting = true
        loadJotted()
        Haptics.tap()
    }

    /// The last few lines of today's note you wrote (not its headings or the day's events).
    private func loadJotted() {
        let t = DailyNote.title()
        guard let n = try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == t })).first else { jotted = []; return }
        jotted = n.blocks.filter { $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .suffix(8).map { RichText.plain($0.text) }
    }

    // MARK: Timeline

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("Timeline").padding(.horizontal, 14).padding(.top, 28)
            TimelineGrid(days: [Calendar.current.startOfDay(for: Date())], events: events, tasks: open,
                         onTapSlot: { _ in AppRouter.shared.tab = .calendar; MacTabs.shared.selected = nil },
                         onTapEvent: { _ in AppRouter.shared.tab = .calendar; MacTabs.shared.selected = nil },
                         onTapTask: { openTab?(.task($0.id)) },
                         onTapTaskGroup: { if let t = $0.first { openTab?(.task(t.id)) } },
                         onTapDay: { _ in AppRouter.shared.tab = .calendar; MacTabs.shared.selected = nil },
                         onMoveEvent: { e, start in
                             do { try CalendarService.shared.move(e, to: start); Haptics.success() }
                             catch { UndoCenter.shared.notify("“\(e.calendar?.title ?? "This calendar")” is read-only") }
                             loadEvents()
                         },
                         onMoveTask: { t, start in
                             t.dueDate = start
                             t.updatedAt = Date()
                             try? CalendarService.shared.push(t)
                             Haptics.success()
                         })
        }
    }

    private func label(_ s: String) -> some View {
        Text(s.uppercased()).font(.caption.monospaced()).tracking(1.4).foregroundStyle(DS.Palette.inkSoft)
    }

    private func loadTop3() {
        top3 = Kit.load(KitTop3.key, as: KitTop3Day.self).first { $0.day == Kit.dayKey() } ?? KitTop3Day(day: Kit.dayKey(), items: [], done: [])
    }

    private func toggleTop3(_ i: Int) {
        while top3.done.count <= i { top3.done.append(false) }
        top3.done[i].toggle()
        var all = Kit.load(KitTop3.key, as: KitTop3Day.self).filter { $0.day != top3.day }
        all.append(top3)
        Kit.save(all, KitTop3.key)
        Haptics.tap()
    }

    private func loadEvents() {
        events = CalendarService.shared.todaysEvents()
    }
}
