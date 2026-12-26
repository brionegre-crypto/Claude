import SwiftUI

// One way to settings on every page: the gear at the far right of the top bar. Tap it for that page's own settings
// (its layout, look, sections and switches); hold it (on a Mac, click it) for the same short menu everywhere: this page's
// settings, the menu bar, help, and all of Keel's settings. The sheet has the same links along the bottom on every page.

enum PageSettingsKind: String, Identifiable {
    case today, inbox, calendar, tasks, notes, body, compass, food, water, focus, captain
    var id: String { rawValue }
    var name: String {
        switch self {
        case .today: "Today"
        case .inbox: Custom.name("Correspondence", plain: "Inbox")
        case .calendar: Custom.name("Tide chart", plain: "Calendar")
        case .tasks: Custom.name("Voyage plan", plain: "Tasks")
        case .notes: "Notes"
        case .body: "Body"
        case .compass: "Compass"
        case .food: Custom.name("Galley", plain: "Food")
        case .water: "Water"
        case .focus: "Focus"
        case .captain: "Captain"
        }
    }
    var title: String { name + " settings" }

    var help: HelpArea {
        switch self {
        case .today, .compass: .today
        case .inbox: .inbox
        case .calendar: .calendar
        case .tasks: .tasks
        case .notes: .notes
        case .body, .food, .water: .health
        case .focus: .focus
        case .captain: .ai
        }
    }

    /// The tools that have settings of their own. Every other tool's gear opens the short menu.
    static func tool(_ id: String) -> PageSettingsKind? {
        switch id {
        case "food", "describeMeal", "foodIdeas", "mealplan": .food
        case "drinks": .water
        case "focusRoom", "forecast", "focusHistory", "visualTimer": .focus
        case "ask", "talk", "coach", "askAll": .captain
        case "body": .body
        default: nil
        }
    }
}

/// The sheet: the page's own settings, with the same links along the bottom on every page.
struct PageSettingsSheet: View {
    let page: PageSettingsKind
    let openAll: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .safeAreaInset(edge: .bottom, spacing: 0) { links }
        }
    }

    private var links: some View {
        HStack(spacing: 8) {
            NavigationLink { TabBarSettings() } label: { link("Menu bar", "dock.rectangle") }
            NavigationLink { HelpCenterView(area: page.help) } label: { link("Help", "questionmark.circle") }
            Button { openAll() } label: { link("All settings", "gearshape") }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }

    private func link(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(DS.Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(DS.Palette.ink.opacity(0.07), in: .rect(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .today: TodayCustomizeView()
        case .inbox: InboxDesignSettings(showMailLinks: true)
        case .calendar: CalendarCustomizeView()
        case .tasks: TasksCustomizeView()
        case .notes: NotesCustomizeView()
        case .body: BodyCustomizeView()
        case .compass: CompassCustomizeView()
        case .food: NutritionSettingsView()
        case .water: WaterSettingsForm()
        case .focus: FocusSettings()
        case .captain: CaptainSettings()
        }
    }
}

/// The gear. The same button, in the same place, with the same menu on every page.
struct PageSettingsButton: View {
    /// nil on a tool with nothing of its own to set: the gear then opens the menu straight away.
    let page: PageSettingsKind?
    /// Runs when the page's settings close, for pages that show numbers the settings change.
    var closed: () -> Void = {}
    @State private var account = KeelAccount.shared
    @State private var open = false
    @State private var openAllAfter = false
    @State private var showHelp = false
    @State private var showTour = false

    /// A Mac has no "press and hold", so a click opens the menu there.
    private var menuFirst: Bool { page == nil || ProcessInfo.processInfo.isMacCatalystApp }

    var body: some View {
        Group {
            if menuFirst {
                Menu { choices } label: { gear }
            } else {
                Menu { choices } label: { gear } primaryAction: { open = true }
            }
        }
        .accessibilityLabel(page?.title ?? "Settings")
        .accessibilityHint(menuFirst ? "" : "Hold for the menu bar, help and all Keel settings")
        .sheet(isPresented: $open, onDismiss: {
            closed()
            // "All settings" in the sheet: open them once this sheet has gone, not on top of it.
            if openAllAfter { openAllAfter = false; AppRouter.shared.showSettings = true }
        }) {
            if let page { PageSettingsSheet(page: page) { openAllAfter = true; open = false } }
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                HelpCenterView(area: page?.help)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showHelp = false } } }
            }
        }
        .fullScreenCover(isPresented: $showTour) { WelcomeTour() }
    }

    private var gear: some View {
        Image(systemName: "gearshape")
            .overlay(alignment: .topTrailing) {
                if !account.isSignedIn { Circle().fill(.red).frame(width: 7, height: 7).offset(x: 3, y: -2) }   // sign-in reminder
            }
    }

    @ViewBuilder private var choices: some View {
        if let page {
            Button { open = true } label: { Label(page.title, systemImage: "slider.horizontal.3") }
        }
        Button { AppRouter.shared.showMenuBar = true } label: { Label("Change the menu bar", systemImage: "dock.rectangle") }
        Button { showHelp = true } label: { Label("Help with this page", systemImage: "questionmark.circle") }
        Button { showTour = true } label: { Label("Take the tour", systemImage: "map") }
        Divider()
        Button { AppRouter.shared.showSettings = true } label: { Label("All Keel settings", systemImage: "gearshape") }
    }
}

extension HubTool {
    /// The tool as a page: with the gear, unless the screen already brings its own.
    @MainActor func page() -> AnyView {
        if id == "body" || id == "drinks" { return dest() }
        let kind = PageSettingsKind.tool(id)
        return AnyView(dest().toolbar { ToolbarItem(placement: .topBarTrailing) { PageSettingsButton(page: kind) } })
    }
}
