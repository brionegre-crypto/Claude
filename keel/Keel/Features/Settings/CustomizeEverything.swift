import SwiftUI

// MARK: - Customize everything: one place for how each part of Keel looks and behaves

/// Every customizable choice, read where it's used. Defaults keep Keel exactly as it was.
enum Custom {
    private static var d: UserDefaults { .standard }
    private static func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
    private static func int(_ k: String, _ def: Int) -> Int { let v = d.integer(forKey: k); return d.object(forKey: k) == nil ? def : v }

    // Tasks
    static let taskSortKey = "custom.tasks.sort"                  // due, priority, title, newest
    static var taskSort: String { d.string(forKey: taskSortKey) ?? "due" }
    static let taskShowDurationKey = "custom.tasks.showDuration"
    static var taskShowDuration: Bool { bool(taskShowDurationKey, false) }
    static let taskShowEnergyKey = "custom.tasks.showEnergy"
    static var taskShowEnergy: Bool { bool(taskShowEnergyKey, true) }
    static let taskShowTagsKey = "custom.tasks.showTags"
    static var taskShowTags: Bool { bool(taskShowTagsKey, true) }
    static let taskShowListKey = "custom.tasks.showList"
    static var taskShowList: Bool { bool(taskShowListKey, true) }
    static let taskEveningKey = "custom.tasks.evening"
    static var taskEveningSection: Bool { bool(taskEveningKey, true) }

    // Today
    static let todaySharedKey = "custom.today.shared"
    static var todayShared: Bool { bool(todaySharedKey, true) }
    static let todayRoutineKey = "custom.today.routine"
    static var todayRoutine: Bool { bool(todayRoutineKey, true) }
    static let todayWeatherKey = "custom.today.weather"
    static var todayWeather: Bool { bool(todayWeatherKey, true) }
    static let tomorrowHourKey = "custom.today.tomorrowHour"
    static var tomorrowHour: Int { int(tomorrowHourKey, 18) }

    // Calendar
    static let calendarDensityKey = "custom.calendar.density"     // 0.75 compact, 1 regular, 1.3 roomy
    static var calendarDensity: Double { let v = d.double(forKey: calendarDensityKey); return v > 0 ? v : 1 }
    static let eventMinutesKey = "custom.calendar.eventMinutes"
    static var eventMinutes: Int { int(eventMinutesKey, 60) }
    static let dimPastKey = "custom.calendar.dimPast"
    static var dimPastEvents: Bool { bool(dimPastKey, true) }

    // Focus
    static let shortBreakKey = "custom.focus.shortBreak"
    static var shortBreak: Int { int(shortBreakKey, 5) }
    static let longBreakKey = "custom.focus.longBreak"
    static var longBreak: Int { int(longBreakKey, 15) }
    static let longEveryKey = "custom.focus.longEvery"
    static var longEvery: Int { max(2, int(longEveryKey, 4)) }
    static let focusLevelKey = "custom.focus.level"
    static var focusLevel: Int { int(focusLevelKey, 1) }

    // Body
    static let bodyHiddenKey = "custom.body.hiddenPages"
    static var bodyHidden: Set<String> { Set((d.string(forKey: bodyHiddenKey) ?? "").split(separator: ",").map(String.init)) }
    static let bodyStartKey = "custom.body.startPage"             // "" = where you left off
    nonisolated(unsafe) static var bodyStartApplied = false

    // Notes
    static let notesJumpKey = "custom.notes.jumpBackIn"
    static var notesJumpBackIn: Bool { bool(notesJumpKey, true) }
    static let notesFavoritesKey = "custom.notes.favorites"
    static var notesFavorites: Bool { bool(notesFavoritesKey, true) }
    static let notesRecentKey = "custom.notes.recentCount"
    static var notesRecentCount: Int { int(notesRecentKey, 8) }
    static let notesSpacingKey = "custom.notes.lineSpacing"       // 0 normal, 4 airy, 8 spacious
    static var notesSpacing: Double { d.double(forKey: notesSpacingKey) }

    // Nautical names: screens called Correspondence, Voyage plan, Tide chart, Chart room, Galley… Off by default
    // (plain names: Inbox, Tasks, Calendar). Tide, Swell, Anchor and the Captain keep their names either way.
    static let nauticalNamesKey = "custom.nauticalNames"
    static var nauticalNames: Bool { bool(nauticalNamesKey, false) }
    /// The nautical name when you've switched them on, the plain one otherwise.
    static func name(_ nautical: String, plain: String) -> String { nauticalNames ? nautical : plain }

    // Compass
    static let compassHiddenKey = "custom.compass.hiddenGroups"
    static var compassHidden: Set<String> { Set((d.string(forKey: compassHiddenKey) ?? "").split(separator: ",").map(String.init)) }
}

/// Settings → Customize Keel: every area, one tap away.
struct CustomizeHubView: View {
    var body: some View {
        List {
            KeelDesignSection()
            Section {
                link("Today: layout, sections and cards", "sun.max.fill", .orange) { TodayCustomizeView() }
                link("Inbox: layout and widgets", "rectangle.3.group", .blue) { InboxDesignSettings(showMailLinks: true) }
                link("Inbox & mail", "envelope.fill", .blue) { MailSettings() }
                link("Calendar", "calendar", .red) { CalendarCustomizeView() }
                link("Tasks: layout, sections and list", "checklist", .green) { TasksCustomizeView() }
                link("Notes: layout, sections and library", "note.text", .yellow) { NotesCustomizeView() }
                link("Focus", "moon.fill", .indigo) { FocusCustomizeView() }
                link("Body", "water.waves", .teal) { BodyCustomizeView() }
                link("Compass", "square.grid.2x2.fill", .purple) { CompassCustomizeView() }
                link("Quiet hours", "moon.zzz.fill", .indigo) { QuietHoursView() }
            } footer: { Text("How each part of Keel looks and behaves. Nothing here deletes anything; switch things back any time.") }
            Section {
                NauticalNamesToggle()
            } footer: { Text("Off: Inbox, Tasks, Calendar, Food. On: Correspondence, Voyage plan, Tide chart, Galley and the other voyage names. Tide, Swell, Anchor and the Captain keep their names.") }
            Section {
                link("Look & feel (theme, colors, fonts, text size)", "paintbrush.fill", .pink) { AppearanceSettings() }
                link("Menu bar: which pages, in what order", "dock.rectangle", .gray) { TabBarSettings() }
                FocusBarToggle()
                link("Inbox tabs", "rectangle.split.3x1", .blue) { InboxTabsSettings() }
            }
        }
        .navigationTitle("Customize Keel")
        .premiumBackground(.pink)
    }

    private func link<V: View>(_ t: String, _ icon: String, _ c: Color, @ViewBuilder _ dest: @escaping () -> V) -> some View {
        NavigationLink { LazyView(dest().premiumBackground(c)) } label: {
            Label { Text(t) } icon: {
                Image(systemName: icon).foregroundStyle(.white).font(.caption.weight(.semibold))
                    .frame(width: 28, height: 28).background(c.gradient, in: .rect(cornerRadius: 7))
            }
        }
    }
}

struct NauticalNamesToggle: View {
    @AppStorage(Custom.nauticalNamesKey) private var on = false
    var body: some View { Toggle("Nautical names for screens", isOn: $on) }
}

struct TodayCustomizeView: View {
    @AppStorage(ScreenDesign.today.layoutKey) private var designRaw = TodayLayout.standard.rawValue
    @AppStorage(Custom.todaySharedKey) private var shared = true
    @AppStorage(Custom.todayRoutineKey) private var routine = true
    @AppStorage(Custom.todayWeatherKey) private var weather = true
    @AppStorage("custom.today.favoritePages") private var favoritePages = true
    @AppStorage(CalendarClashes.onKey) private var clashes = true
    @AppStorage("custom.today.progress") private var progress = true
    @AppStorage("custom.today.voyage") private var voyage = true
    @AppStorage("custom.today.openWater") private var openWater = true
    @AppStorage("custom.today.nextPeople") private var nextPeople = true
    @AppStorage("custom.today.waterline") private var waterline = true
    @AppStorage("custom.today.pinnedMail") private var pinnedMail = true
    @AppStorage(DailyAffirmation.toggleKey) private var affirmation = true
    @AppStorage("today.tomorrowPreview") private var tomorrow = true
    @AppStorage(Custom.tomorrowHourKey) private var tomorrowHour = 18
    @AppStorage(Prefs.calm) private var calm = false
    @AppStorage(DayWrap.onKey) private var wrap = true
    @AppStorage(DayWrap.minuteKey) private var wrapMinute = 18 * 60
    @AppStorage(HomeHero.showKey) private var showHero = true
    @AppStorage(HomeHero.cardsFirstKey) private var cardsFirst = false
    @AppStorage(ChartCourseHeader.courseKey) private var courseLine = true
    @Environment(\.modelContext) private var ctx

    var body: some View {
        Form {
            KeelDesignSection()
            if let d = TodayLayout(rawValue: designRaw)?.design { EditPageRow(page: .today, design: d) }
            ScreenDesignControls<TodayLayout, TodaySection>(design: .today, original: .original, standard: .standard,
                sectionsFooter: "Clear day, Time left and Plain words have their own blocks (Edit page). Every other layout uses these. “Your Today cards” are the cards below (Cards and their order), so they come along to any layout. A layout you've changed with Edit page keeps its own order until you tap Reset there.")
            Section {
                NavigationLink { LazyView(TodayEditor()) } label: { Label("Cards and their order", systemImage: "rectangle.stack") }
                Toggle("Calm mode (fewer cards, softer colors)", isOn: $calm)
                if PaletteCache.look.isNautical {
                    Toggle("Your look's header at the top", isOn: $showHero)
                    if showHero { Toggle("Cards above the header", isOn: $cardsFirst) }
                }
                Toggle("Course line on page headers", isOn: $courseLine)
            } header: { Text("Cards") }
            Section("At the top") {
                Toggle("Weather line", isOn: $weather)
                Toggle("Daily affirmation", isOn: $affirmation)
                Toggle("Things shared to Keel", isOn: $shared)
                Toggle("Routine coming up", isOn: $routine)
                Toggle("Favorite pages", isOn: $favoritePages)
                Toggle("Calendar clashes this week", isOn: $clashes)
                Toggle("Pinned emails", isOn: $pinnedMail)
                Toggle("Today's progress ring", isOn: $progress)
            }
            Section {
                Toggle("Your day: timeline (routines, meetings, tasks)", isOn: $voyage)
                if voyage { CalmStylePicker() }
                if voyage { Toggle("Show free time (open water)", isOn: $openWater) }
                Toggle("Who you're meeting next", isOn: $nextPeople)
                Toggle("“Can wait” divider", isOn: $waterline)
            } header: { Text("Your day") } footer: { Text("Which calendars show here, block time or are ignored: Tasks → menu → Set up → Calendars in Tasks & Today.") }
            Section {
                Toggle("Tomorrow at a glance", isOn: $tomorrow)
                if tomorrow {
                    Picker("Show it from", selection: $tomorrowHour) {
                        ForEach([16, 17, 18, 19, 20, 21], id: \.self) { h in
                            Text(Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!.formatted(date: .omitted, time: .shortened)).tag(h)
                        }
                    }
                }
                Toggle("End-of-day wrap-up", isOn: $wrap)
                if wrap {
                    DatePicker("Wrap-up at", selection: Binding(get: {
                        Calendar.current.date(bySettingHour: wrapMinute / 60, minute: wrapMinute % 60, second: 0, of: Date()) ?? Date()
                    }, set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d); wrapMinute = (c.hour ?? 18) * 60 + (c.minute ?? 0)
                    }), displayedComponents: .hourAndMinute)
                }
            } header: { Text("Evenings") } footer: { Text("The wrap-up is a quiet note: what you finished today and the first thing tomorrow.") }
            .onChange(of: wrap) { DayWrap.reschedule(ctx: ctx) }
            .onChange(of: wrapMinute) { DayWrap.reschedule(ctx: ctx) }
            Section { NavigationLink { LazyView(DailyAffirmationsEditor()) } label: { Label("My affirmations", systemImage: "quote.bubble") } }
        }
        .navigationTitle(PageSettingsKind.today.title)
    }
}

private struct DailyAffirmationsEditor: View { var body: some View { KitAffirmationsView() } }

struct TasksCustomizeView: View {
    @AppStorage(ScreenDesign.tasks.layoutKey) private var designRaw = TasksLayout.standard.rawValue
    @AppStorage("design.strip.show") private var strip = true
    @AppStorage(Custom.taskSortKey) private var sort = "due"
    @AppStorage(Custom.taskShowDurationKey) private var duration = false
    @AppStorage(Custom.taskShowEnergyKey) private var energy = true
    @AppStorage(Custom.taskShowTagsKey) private var tags = true
    @AppStorage(Custom.taskShowListKey) private var list = true
    @AppStorage(Custom.taskEveningKey) private var evening = true
    @AppStorage(MorningRollover.onKey) private var rollover = false
    @AppStorage("tasks.layout.focus") private var focusLayout = true
    @AppStorage("tasks.board") private var boardMode = false
    @AppStorage(TasksPage.key) private var pageRaw = TasksPage.todayFirst.rawValue

    var body: some View {
        Form {
            KeelDesignSection()
            if let d = TasksLayout(rawValue: designRaw)?.design { EditPageRow(page: .tasks, design: d) }
            if designRaw == TasksLayout.clearDay.rawValue {
                Section { Toggle("Your day at the bottom of Tasks", isOn: $strip) }
            }
            ScreenDesignControls<TasksLayout, TasksSection>(design: .tasks, original: .original, standard: .standard, sectionsOff: [.someday, .lowBattery],
                sectionsFooter: "Widget board, Front page and Harbour use these, in this order. The original list is set up below.")
            Section {
                Picker("Page", selection: $pageRaw) {
                    ForEach(TasksPage.allCases) { p in Label(p.title, systemImage: p.icon).tag(p.rawValue) }
                }
                Toggle("“One thing now” on Today", isOn: $focusLayout)
                Toggle("Show lists as a board", isOn: $boardMode)
            } header: { Text("Original list") } footer: { Text("These apply when the layout above is Original list.") }
            Section {
                Picker("Sort within each day", selection: $sort) {
                    Text("Smart (what to do first)").tag("smart")
                    Text("Due time, then priority").tag("due"); Text("Priority first").tag("priority")
                    Text("A to Z").tag("title"); Text("Newest first").tag("newest")
                }
                Toggle("“This Evening” section", isOn: $evening)
                AIAutofillToggle()
                Toggle("Move overdue tasks to today each morning", isOn: $rollover)
            } header: { Text("Order") } footer: { Text("Roll-over keeps each task's time of day; repeating tasks keep their own schedule; Undo puts them back.") }
            Section {
                Toggle("Time estimate (~5 min)", isOn: $duration)
                Toggle("Energy icon", isOn: $energy)
                Toggle("Tags", isOn: $tags)
                Toggle("List name", isOn: $list)
            } header: { Text("On each task") }
            Section {
                NavigationLink { LazyView(TaskSettings()) } label: { Label("Default list, alerts and alarms", systemImage: "bell") }
                NavigationLink { LazyView(TaskDurationSettings()) } label: { Label("Default task length", systemImage: "clock") }
                NavigationLink { LazyView(SwipeSettingsView()) } label: { Label("Swipe actions", systemImage: "hand.draw") }
                NavigationLink { LazyView(TaskCleanupView()) } label: { Label("Delete from a list…", systemImage: "text.badge.minus") }
                NavigationLink { LazyView(DeletedTasksView()) } label: { Label("Recently deleted", systemImage: "trash") }
            }
        }
        .navigationTitle(PageSettingsKind.tasks.title)
    }
}

struct CalendarCustomizeView: View {
    @AppStorage(Custom.calendarDensityKey) private var density = 1.0
    @AppStorage(Custom.eventMinutesKey) private var eventMinutes = 60
    @AppStorage(Custom.dimPastKey) private var dimPast = true
    @AppStorage(MeetingBuffers.key) private var buffer = 0
    @AppStorage("calendar.mode") private var modeRaw = CalendarMode.glance.rawValue
    @AppStorage("calendar.showTasks") private var showTasks = true

    @AppStorage(ScreenDesign.calendar.layoutKey) private var layoutRaw = CalendarLayout.standard.rawValue

    var body: some View {
        Form {
            ChartDesignSettings()
            Section {
                if layoutRaw == CalendarLayout.original.rawValue {
                    Picker("Opens on", selection: $modeRaw) {
                        ForEach(CalendarMode.allCases) { m in Text(m.rawValue).tag(m.rawValue) }
                    }
                }
                Toggle("Show tasks on the calendar", isOn: $showTasks)
            } header: { Text("View") }
            Section {
                Picker("Hour height", selection: $density) {
                    Text("Compact").tag(0.75); Text("Regular").tag(1.0); Text("Roomy").tag(1.3)
                }
                Toggle("Fade events that are over", isOn: $dimPast)
            } header: { Text("Look") }
            Section {
                Picker("New events last", selection: $eventMinutes) {
                    Text("15 min").tag(15); Text("30 min").tag(30); Text("45 min").tag(45); Text("1 hour").tag(60); Text("90 min").tag(90); Text("2 hours").tag(120)
                }
            } header: { Text("New events") } footer: { Text("Used when you add an event without saying how long (“lunch with Sam Friday 1pm”).") }
            Section {
                Picker("Buffer after meetings", selection: $buffer) {
                    Text("Off").tag(0); Text("5 min").tag(5); Text("10 min").tag(10); Text("15 min").tag(15); Text("30 min").tag(30)
                }
                .onChange(of: buffer) { MeetingBuffers.refresh(force: true) }
            } footer: { Text("Keel adds a “Buffer” block after each meeting (on your Keel calendar, next 7 days) when that time is free, so nothing gets booked right on top. Your booking link respects it.") }
            Section { NavigationLink { LazyView(CalendarSettings()) } label: { Label("Calendars, alerts and meeting autopilot", systemImage: "calendar.badge.clock") } }
        }
        .navigationTitle(PageSettingsKind.calendar.title)
    }
}

struct FocusCustomizeView: View {
    @AppStorage(Custom.shortBreakKey) private var shortBreak = 5
    @AppStorage(Custom.longBreakKey) private var longBreak = 15
    @AppStorage(Custom.longEveryKey) private var longEvery = 4
    @AppStorage(Custom.focusLevelKey) private var level = 1
    @AppStorage("focus.sound") private var sound = "off"
    @AppStorage(FocusReflections.askKey) private var reflect = true

    var body: some View {
        Form {
            FocusFaceSection()
            Section {
                Picker("Starts as", selection: $level) {
                    ForEach(ShutdownManager.Level.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker("Focus sound", selection: $sound) { ForEach(FocusSound.Kind.allCases) { Text($0.label).tag($0.rawValue) } }
                BoostStrengthPicker(sound: sound)
                Toggle("Ask “how did it go?” afterwards", isOn: $reflect)
            } header: { Text("Every session") } footer: { Text("Your answers show in Focus history, with when your sessions tend to go best.") }
            Section {
                Stepper("Short break: \(shortBreak) min", value: $shortBreak, in: 1...30)
                Stepper("Long break: \(longBreak) min", value: $longBreak, in: 5...60, step: 5)
                Stepper("Long break every \(longEvery) rounds", value: $longEvery, in: 2...8)
            } header: { Text("Focus rounds") }
            Section {
                FocusMusicPicker()
            } header: { Text("Music") }
            Section { NavigationLink { LazyView(FocusSettings()) } label: { Label("Length, breaks reminders and forecast", systemImage: "timer") } }
        }
        .navigationTitle("Focus")
    }
}

struct BodyCustomizeView: View {
    @AppStorage(Custom.bodyHiddenKey) private var hiddenRaw = ""
    @AppStorage(Custom.bodyStartKey) private var start = ""
    @AppStorage(MealStudio.shownKey) private var mealPlanning = true

    var body: some View {
        Form {
            Section {
                NavigationLink { LazyView(BodyPageCardsEditor()) } label: { Label("Cards on the home page", systemImage: "rectangle.stack") }
            } footer: { Text("Add, remove and reorder anything. On the page itself, Edit page does the same.") }
            Section {
                ForEach(BodyPage.allCases) { p in
                    Toggle(isOn: Binding(get: { !hiddenSet.contains(p.rawValue) }, set: { on in
                        var s = hiddenSet
                        if on { s.remove(p.rawValue) } else if s.count < BodyPage.allCases.count - 1 { s.insert(p.rawValue) }
                        hiddenRaw = s.sorted().joined(separator: ",")
                    })) { Label(p.rawValue, systemImage: p.icon) }
                }
            } header: { Text("Pages") } footer: { Text("Hide pages you don't use. One always stays.") }
            Section {
                Picker("Open on", selection: $start) {
                    Text("Where I left off").tag("")
                    ForEach(BodyPage.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
            }
            Section("Food page") {
                Toggle(isOn: $mealPlanning) { Label("Meal planning", systemImage: "calendar") }
            }
            Section("Your setup") {
                NavigationLink { LazyView(EquipmentView()) } label: { Label("Equipment and gyms", systemImage: "dumbbell") }
                NavigationLink { LazyView(NutritionSettingsView()) } label: { Label("Food goals & Apple Health", systemImage: "fork.knife") }
                NavigationLink { LazyView(BodyScoreSettingsView()) } label: { Label("Sleep, heart rate, alarms and water", systemImage: "gearshape") }
            }
        }
        .navigationTitle(PageSettingsKind.body.title)
    }

    private var hiddenSet: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
}

struct NotesCustomizeView: View {
    @AppStorage("notes.layout") private var layout = "Houses"
    @AppStorage(Custom.notesJumpKey) private var jump = true
    @AppStorage(Custom.notesFavoritesKey) private var favorites = true
    @AppStorage(Custom.notesRecentKey) private var recent = 8
    @AppStorage(Custom.notesSpacingKey) private var spacing = 0.0
    @AppStorage(NoteSearchPrefs.matchKey) private var searchMatch = NoteSearchPrefs.Match.all.rawValue
    @AppStorage(NoteSearchPrefs.scopeKey) private var searchScope = NoteSearchPrefs.Scope.everything.rawValue
    @AppStorage(NoteSearchPrefs.sortKey) private var searchSort = NoteSearchPrefs.Sort.best.rawValue
    @AppStorage(NoteSearchPrefs.wholeWordsKey) private var wholeWords = false
    @AppStorage(NoteSearchPrefs.templatesKey) private var searchTemplates = false
    @AppStorage(NoteSearchPrefs.snippetsKey) private var searchPreviews = true
    @AppStorage(NoteSearchPrefs.recentsOnKey) private var searchRecents = true

    var body: some View {
        Form {
            ScreenDesignControls<NotesLayout, NotesSection>(design: .notes, original: .original, sectionsOff: [.databases, .untitled],
                sectionsFooter: "Widget board, Front page and Harbour use these, in this order. The original library is set up below.")
            Section {
                Picker("Library", selection: $layout) { Text("Houses").tag("Houses"); Text("Folder cards").tag("Cards"); Text("Page tree").tag("Page tree") }
                Toggle("Jump back in", isOn: $jump)
                if jump { Stepper("Recent pages: \(recent)", value: $recent, in: 3...16) }
                Toggle("Favorites", isOn: $favorites)
            } header: { Text("Original library") } footer: { Text("These apply when the layout above is Original.") }
            Section {
                Picker("Line spacing", selection: $spacing) { Text("Normal").tag(0.0); Text("Airy").tag(4.0); Text("Spacious").tag(8.0) }
            } header: { Text("Pages") } footer: { Text("Page width and the bars while reading are in each page's ⋯ menu.") }
            Section {
                Picker("Match", selection: $searchMatch) { ForEach(NoteSearchPrefs.Match.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Picker("Look in", selection: $searchScope) { ForEach(NoteSearchPrefs.Scope.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Picker("Sort results", selection: $searchSort) { ForEach(NoteSearchPrefs.Sort.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Toggle("Whole words only", isOn: $wholeWords)
                Toggle("Include templates", isOn: $searchTemplates)
                Toggle("Show matching lines", isOn: $searchPreviews)
                Toggle("Remember recent searches", isOn: $searchRecents)
                    .onChange(of: searchRecents) { _, on in if !on { NoteSearchPrefs.recents = [] } }
            } header: { Text("Search") } footer: {
                Text((NoteSearchPrefs.Match(rawValue: searchMatch) ?? .all).help + " Shortcuts: \"exact phrase\", -word, title:, in:Folder, #tag, is:todo, is:pinned, edited:week.")
            }
        }
        .navigationTitle(PageSettingsKind.notes.title)
    }
}

struct CompassCustomizeView: View {
    @AppStorage(Custom.compassHiddenKey) private var hiddenRaw = ""
    var body: some View {
        Form {
            Section {
                ForEach(HubCatalog.groups) { g in
                    Toggle(isOn: Binding(get: { !hidden.contains(g.id) }, set: { on in
                        var s = hidden
                        if on { s.remove(g.id) } else { s.insert(g.id) }
                        hiddenRaw = s.sorted().joined(separator: ",")
                    })) { Label(g.title, systemImage: g.icon) }
                }
            } header: { Text("Groups") } footer: { Text("Hidden groups' tools still come up when you search Compass.") }
            Section {
                ForEach(HubCatalog.groups) { g in
                    NavigationLink { LazyView(CompassGroupPage(group: g, stats: [:])) } label: { Label(g.title, systemImage: g.icon) }
                }
            } header: { Text("Their pages") } footer: { Text("Each group has its own page (tap its name in Compass). Edit page there moves, adds and removes anything on it.") }
        }
        .navigationTitle(PageSettingsKind.compass.title)
    }
    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
}

extension BodyPage {
    /// The pages you haven't hidden (Customize → Body), in their usual order.
    static var visible: [BodyPage] {
        let hidden = Custom.bodyHidden
        let v = allCases.filter { !hidden.contains($0.rawValue) }
        return v.isEmpty ? Array(allCases) : v
    }
}

struct QuietHoursView: View {
    @AppStorage(QuietHours.onKey) private var on = false
    @AppStorage(QuietHours.startKey) private var start = 22 * 60
    @AppStorage(QuietHours.endKey) private var end = 7 * 60
    @AppStorage(QuietHours.holdKey) private var hold = false

    var body: some View {
        Form {
            Section {
                Toggle("Quiet hours", isOn: $on)
                if on {
                    DatePicker("From", selection: minutes($start), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: minutes($end), displayedComponents: .hourAndMinute)
                    Picker("Keel's alerts", selection: $hold) {
                        Text("Arrive silently").tag(false); Text("Wait until morning").tag(true)
                    }
                }
            } footer: { Text("Overnight, Keel's alerts either land silently in Notification Center or wait until quiet hours end. Medication reminders, alarms and time-sensitive alerts always come through. Applies to alerts scheduled from now on.") }
        }
        .navigationTitle("Quiet hours")
    }

    private func minutes(_ b: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: b.wrappedValue / 60, minute: b.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { d in let c = Calendar.current.dateComponents([.hour, .minute], from: d); b.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
}


struct FocusBarToggle: View {
    @AppStorage(FocusBarSetting.key) private var on = !ProcessInfo.processInfo.isMacCatalystApp
    var body: some View { Toggle(isOn: $on) { Label("Focus bar above the tabs", systemImage: "moon.zzz") } }
}


struct AIAutofillToggle: View {
    @AppStorage(TaskAutofill.key) private var on = true
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI fills in new tasks")
                Text("Time estimate, energy and the best list, a moment after you add a task. Never changes what you set.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
