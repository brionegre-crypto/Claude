import SwiftUI

/// Which sections sit in the bottom tab bar, and in what order. Today is always first; up to five in the iPhone system tab bar, six elsewhere.
/// Any tool from Today → ⊞ can be a tab (Habits, Journal, Focus room…). Sections you take out still open
/// from links, widgets and Siri, as a sheet.
@MainActor
enum TabBarConfig {
    static let key = "tabbar.items", revKey = "tabbar.rev"     // rev changes on every save so the tab bar redraws
    static let core = ["today", "inbox", "calendar", "tasks", "notes"]
    /// Five in the system tab bar on iPhone (a sixth hides behind "More"); six in Keel's floating bar, iPad and Mac.
    static var maxTabs: Int { UIDevice.current.userInterfaceIdiom == .phone && !Binnacle.isOn ? 5 : 6 }

    /// Messages joins the tab bar by itself the first time you're in a shared space or get an invite (once:
    /// if you take it out, it stays out). Only when there's room, so no section you chose is pushed out.
    static func addMessagesOnce() {
        let doneKey = "tabbar.messages.added"
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        var v = items
        guard !v.contains("tool:messages") else { UserDefaults.standard.set(true, forKey: doneKey); return }
        guard v.count < maxTabs else { return }          // full: try again later (e.g. after a look change)
        v.insert("tool:messages", at: (v.firstIndex(of: "inbox") ?? 0) + 1)
        items = v
        UserDefaults.standard.set(true, forKey: doneKey)
    }

    static var items: [String] {
        get {
            let saved = UserDefaults.standard.stringArray(forKey: key) ?? core
            var seen = Set<String>()
            var v = saved.filter { valid($0) && seen.insert($0).inserted }      // each section once
            if v.first != "today" { v.removeAll { $0 == "today" }; v.insert("today", at: 0) }
            return Array(v.prefix(maxTabs))
        }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: revKey) + 1, forKey: revKey)
        }
    }

    /// Today stays, and the bar keeps at least two.
    static func canRemove(_ id: String) -> Bool { id != "today" && items.contains(id) && items.count > 2 }
    static func remove(_ id: String) {
        guard canRemove(id) else { return }
        if AppRouter.shared.tab == value(id) { AppRouter.shared.tab = .today }
        let before = items
        items = before.filter { $0 != id }
        UndoCenter.shared.offer("Took \(title(id)) out of the menu bar") { items = before }
        Haptics.tap()
    }

    static func valid(_ id: String) -> Bool {
        core.contains(id) || (id.hasPrefix("tool:") && HubCatalog.tool(String(id.dropFirst(5))) != nil)
    }

    static func value(_ id: String) -> RootView.Tab {
        switch id {
        case "today": .today; case "inbox": .inbox; case "calendar": .calendar; case "tasks": .tasks; case "notes": .notes
        default: .tool(String(id.dropFirst(5)))
        }
    }
    static func id(for tab: RootView.Tab) -> String? {
        switch tab {
        case .today: "today"; case .inbox: "inbox"; case .calendar: "calendar"; case .tasks: "tasks"; case .notes: "notes"
        case .tool(let t): "tool:" + t
        case .settings: nil
        }
    }

    static func title(_ id: String) -> String {
        switch id {
        case "today":
            switch PaletteCache.look { case .helm: "Helm"; case .logbook: "Log"; case .panel: "Bridge"; default: "Today" }
        case "calendar": PaletteCache.look == .chart ? "Chart" : "Calendar"
        case "inbox": "Inbox"; case "tasks": "Tasks"; case "notes": "Notes"
        default: HubCatalog.tool(String(id.dropFirst(5)))?.title ?? "Tool"
        }
    }
    static func icon(_ id: String) -> String {
        switch id {
        case "today":
            switch PaletteCache.look {
            case .chart: "map"; case .helm: "steeringwheel"; case .tide: "water.waves"; case .logbook: "book.closed"
            case .flags: "flag.fill"; case .lighthouse: "light.beacon.max"; case .panel: "gauge.with.needle"; default: "sun.max"
            }
        case "inbox": "tray"; case "calendar": "calendar"; case "tasks": "checklist"; case "notes": "note.text"
        default: HubCatalog.tool(String(id.dropFirst(5)))?.icon ?? "square.grid.2x2"
        }
    }

    /// A tab's screen is built the first time you open it, not at launch, and tabs you haven't opened
    /// don't redraw in the background while mail syncs or tasks change.
    static func content(_ id: String) -> some View {
        BuiltOnFirstVisit(tab: value(id)) { screen(id) }
    }

    @ViewBuilder
    static func screen(_ id: String) -> some View {
        switch id {
        case "today": HomeRoot()
        case "inbox": InboxView()
        case "calendar": CalendarView()
        case "tasks": TasksView()
        case "notes": NotesView()
        default:
            if let t = HubCatalog.tool(String(id.dropFirst(5))) {
                NavigationStack { t.page() }
            }
        }
    }
}

struct HiddenSection: Identifiable { let id: String }

/// A section that isn't in your tab bar, opened from a link, widget or shortcut.
struct HiddenSectionSheet: View {
    let sectionId: String
    @Environment(\.dismiss) private var dismiss
    /// Done has a strip of its own above the page. It used to be an X pinned over the page's top corner, where it sat
    /// on the gear and the page's other buttons.
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Not in your menu bar").font(.footnote).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                Spacer(minLength: 12)
                Button { dismiss() } label: { Text("Done").fontWeight(.semibold).frame(minWidth: 44, minHeight: 32).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
            TabBarConfig.screen(sectionId)
        }
        .overlay(alignment: .bottom) { UndoToast(lift: 24) }          // the main screen's is behind this page
        .background(DS.Palette.canvas)
    }
}

/// Hold a page in the bar for this: change the bar, or take that page out of it.
struct MenuBarMenu: View {
    let id: String
    var body: some View {
        Button("Change the menu bar", systemImage: "dock.rectangle") { AppRouter.shared.showMenuBar = true }
        if TabBarConfig.canRemove(id) {
            Button("Take \(TabBarConfig.title(id)) out of the bar", systemImage: "minus.circle", role: .destructive) { TabBarConfig.remove(id) }
        }
    }
}

/// The menu bar: which pages are in it and in what order, and what sits around it.
struct TabBarSettings: View {
    @State private var items = TabBarConfig.items
    @State private var search = ""
    @AppStorage(Binnacle.key) private var floating = true

    private var full: Bool { items.count >= TabBarConfig.maxTabs }

    private var available: [(id: String, title: String, icon: String)] {
        let core = TabBarConfig.core.map { (id: $0, title: TabBarConfig.title($0), icon: TabBarConfig.icon($0)) }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let tools = HubCatalog.everyTool.filter { q.isEmpty || (HubCatalog.haystack[$0.id] ?? $0.title.lowercased()).contains(q) }
            .map { (id: "tool:" + $0.id, title: $0.title, icon: $0.icon) }
        return (core.filter { q.isEmpty || $0.title.lowercased().contains(q) } + tools).filter { !items.contains($0.id) }
    }

    var body: some View {
        List {
            Section {
                ForEach(items, id: \.self) { id in
                    Label(TabBarConfig.title(id), systemImage: TabBarConfig.icon(id))
                        .deleteDisabled(!TabBarConfig.canRemove(id))
                        .moveDisabled(id == "today")
                }
                .onMove { from, to in
                    items.move(fromOffsets: from, toOffset: to)
                    if items.first != "today" { items.removeAll { $0 == "today" }; items.insert("today", at: 0) }
                    save()
                }
                .onDelete { idx in items.remove(atOffsets: idx); save() }
            } header: { Text("In your menu bar (\(items.count) of \(TabBarConfig.maxTabs))") } footer: {
                Text("Today stays first. Drag to reorder, tap the red button to remove. Anything you remove still opens from Compass, links, widgets and Siri.")
            }
            Section {
                ForEach(available, id: \.id) { a in
                    Button { items.append(a.id); save(); Haptics.tap() } label: {
                        HStack {
                            Label(a.title, systemImage: a.icon).foregroundStyle(DS.Palette.ink)
                            Spacer()
                            Image(systemName: "plus.circle.fill").foregroundStyle(full ? DS.Palette.inkSoft : DS.Palette.accent)
                        }
                    }
                    .disabled(full)
                }
                if available.isEmpty { Text("Nothing by that name").foregroundStyle(DS.Palette.inkSoft) }
            } header: { Text("Add a page or tool") } footer: {
                if full { Text("The bar is full. Take one out above to add another.") }
            }
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section("Around the bar") {
                    if PaletteCache.look.isNautical {
                        Toggle(isOn: $floating) { Label("Floating bar with the Log button", systemImage: "capsule.bottomhalf.filled") }
                    }
                    FocusBarToggle()
                }
            }
            Section { Button("Restore the default menu bar") { items = TabBarConfig.core; save() } }
        }
        .environment(\.editMode, .constant(.active))
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a page or tool to add")
        .onChange(of: floating) { items = TabBarConfig.items }        // the system bar holds one fewer
        .navigationTitle("Menu bar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save() { TabBarConfig.items = items }
}

/// Holds a tab's screen back until the tab is first selected; after that it stays, so switching is instant.
struct BuiltOnFirstVisit<Content: View>: View {
    let tab: RootView.Tab
    @ViewBuilder var content: () -> Content
    @State private var built = false
    private var router = AppRouter.shared

    init(tab: RootView.Tab, @ViewBuilder content: @escaping () -> Content) {
        self.tab = tab
        self.content = content
    }

    var body: some View {
        if built || router.tab == tab {
            content().onAppear { built = true }
        } else {
            Color.clear
        }
    }
}


/// The first tab: the redesigned Home for the nautical themes, the classic Today for the classic looks.
struct HomeRoot: View {
    var body: some View {
        if PaletteCache.look.isNautical { HomeView() } else { TodayView() }
    }
}
