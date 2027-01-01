import SwiftUI
import SwiftData
import EventKit

// Six designs for the calendar, next to the original views: Clear week, Time left, Plain words, Month map, Drop it in and
// Day ring. Each opens on the view it's best at, and every one can show a day, a week or a month. ⋯ on the page → Layout,
// or the calendar's own settings.

enum CalendarLayout: String, DesignOption {
    case clearDay, timeLeft, plainWords          // the calendar's part of the three designs for the whole app
    case monthMap, dropIn, dayRing, original
    var id: String { rawValue }
    static let standard = CalendarLayout.clearDay
    static let designed: [CalendarLayout] = allCases.filter { $0 != .original }

    var title: String {
        switch self {
        case .clearDay: "Clear week"; case .timeLeft: "Time left"; case .plainWords: "Plain words"
        case .monthMap: "Month map"; case .dropIn: "Drop it in"; case .dayRing: "Day ring"; case .original: "Original"
        }
    }
    var detail: String {
        switch self {
        case .clearDay: "Each day in blocks, one after the other, with the free time showing."
        case .timeLeft: "How much of each day is still yours, and what fits in it."
        case .plainWords: "Your calendar told to you in sentences."
        case .monthMap: "Fuller days are darker. Tap one to read it."
        case .dropIn: "Tasks with no time wait at the bottom. Drag one into a gap."
        case .dayRing: "The day as a clock face, midnight to midnight."
        case .original: "Glance, Day, Week and Month, as before."
        }
    }
    var icon: String {
        switch self {
        case .clearDay: "calendar.day.timeline.left"; case .timeLeft: "hourglass"; case .plainWords: "text.quote"
        case .monthMap: "square.grid.3x3.fill"; case .dropIn: "hand.draw"; case .dayRing: "clock"; case .original: "calendar"
        }
    }
    var opensOn: ChartSpan {
        switch self { case .timeLeft, .plainWords: .week; case .monthMap: .month; default: .day }
    }
    var key: String { rawValue.lowercased() }

    func look(_ p: ChartPrefs, system: Bool, now: Date) -> DesignLook {
        let hour = Calendar.current.component(.hour, from: now)
        let dark: Bool
        switch p.night ?? "" {
        case "never": dark = false
        case "always": dark = true
        case "evening": dark = system || hour >= 19 || hour < 5
        case "system": dark = system
        default: dark = system || self == .dayRing          // the ring is drawn for the dark
        }
        let c = DesignColor.c
        var l = DesignLook(KeelDesign(rawValue: rawValue) ?? .clearDay, dark: dark)
        switch self {
        case .monthMap:
            l.page = dark ? c(0x14121F) : .white; l.ink = dark ? c(0xF1EFFA) : c(0x1E1A33); l.soft = dark ? c(0xAFA9C9) : c(0x625D7A)
            l.card = dark ? c(0x201D30) : c(0xF5F6F8); l.line = dark ? c(0x3A3553) : c(0xDDD8EE)
            l.accent = dark ? c(0x9C8BF0) : c(0x5B45C9); l.onAccent = dark ? c(0x15102B) : .white
            l.pale = dark ? c(0x2B2645) : c(0xE6E1F8); l.fill = dark ? c(0x4A3F85) : c(0xB7A9EC); l.face = .default
        case .dropIn:
            l.page = dark ? c(0x0D1819) : .white; l.ink = dark ? c(0xE9F3F1) : c(0x10282B); l.soft = dark ? c(0x9DB6B4) : c(0x4B6467)
            l.card = dark ? c(0x182627) : c(0xF5F6F8); l.line = dark ? c(0x2F4344) : c(0xCFDEDC)
            l.accent = dark ? c(0x4FC1BA) : c(0x0F7F7A); l.onAccent = dark ? c(0x06201F) : .white
            l.pale = dark ? c(0x1C3334) : c(0xDCEBE9); l.fill = dark ? c(0x235150) : c(0xA9D5D1); l.face = .default
        case .dayRing:
            l.page = dark ? c(0x17141F) : .white; l.ink = dark ? c(0xF4EFE6) : c(0x201B2E); l.soft = dark ? c(0xB3AEBF) : c(0x635D75)
            l.card = dark ? c(0x28233A) : c(0xF5F6F8); l.line = dark ? c(0x3A3449) : c(0xDDD8E6)
            l.accent = dark ? c(0xFFC24B) : c(0x8A5A00); l.onAccent = dark ? c(0x2B1D00) : .white
            l.pale = dark ? c(0x2B2638) : c(0xE4DFEE); l.fill = dark ? c(0x453C63) : c(0xCFC4EA); l.face = .default
        default: break
        }
        switch p.font ?? "" {
        case "system": l.face = .default; case "rounded": l.face = .rounded; case "serif": l.face = .serif; case "mono": l.face = .monospaced
        default: break
        }
        if let raw = p.color, let col = DesignColor(rawValue: raw) {
            l.page = l.page.mix(with: col.solid, by: dark ? 0.12 : 0.14)
            l.accent = col.solid; l.onAccent = c(0x15120E)
            l.pale = l.page.mix(with: col.solid, by: dark ? 0.22 : 0.24)
            l.fill = l.page.mix(with: col.solid, by: dark ? 0.4 : 0.55)
        }
        return l
    }
}

enum ChartSpan: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var unit: Calendar.Component { switch self { case .day: .day; case .week: .weekOfYear; case .month: .month } }
}

/// Shown only when you've moved away from today.
struct BackToToday: View {
    let go: () -> Void
    var body: some View {
        Button { withAnimation(DS.spring) { go() }; Haptics.tap() } label: { Text("Today").font(.subheadline.weight(.semibold)).padding(.horizontal, 4).frame(minHeight: 30) }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small).fixedSize()
            .accessibilityLabel("Back to today").accessibilityIdentifier("calendar.today")
    }
}

/// What you've changed about the calendar's designs. All optional, so what's saved today still opens later.
struct ChartPrefs: Codable, Equatable {
    static let key = "calendar.design.prefs", spansKey = "calendar.design.spans"
    var night: String?              // system, evening, always, never; nil is the layout's own
    var color: String?              // DesignColor
    var font: String?               // system, rounded, serif, mono
    var from: Int?                  // your day, in minutes: free time is counted between these
    var to: Int?
    var plainColors: Bool?          // blue for events instead of each calendar's own color
    var hideFree: Bool?
    var hideAllDay: Bool?
    var hideAnytime: Bool?
    var hideStrip: Bool?
    var hidePast: Bool?
    var hideTray: Bool?
    var hideTips: Bool?
    var hideSummary: Bool?
    var hideSleep: Bool?

    var start: Int { from ?? 8 * 60 }
    var end: Int { max(start + 60, to ?? 21 * 60) }

    static func decode(_ raw: String) -> ChartPrefs {
        guard let d = raw.data(using: .utf8), let p = try? JSONDecoder().decode(ChartPrefs.self, from: d) else { return ChartPrefs() }
        return p
    }
    var encoded: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

// MARK: - A day

struct ChartItem: Identifiable {
    enum Kind { case event(EKEvent), task(TaskItem) }
    let id: String
    let title: String
    let start: Int
    let end: Int
    let kind: Kind
    var note: String?
    var busy = true
    var tint: Color?
    let icon: String

    var minutes: Int { end - start }
    var span: DaySpan { DaySpan(id: id, start: start, end: end) }
    var task: TaskItem? { if case .task(let t) = kind { return t }; return nil }
    /// What it carries when you drag it.
    var dragID: String {
        switch kind { case .event(let e): "event:" + e.stableId; case .task(let t): t.id.uuidString }
    }
    func colors(_ look: DesignLook) -> (pale: Color, text: Color, solid: Color) {
        if task != nil { return look.kind(.task) }
        guard let tint else { return look.kind(.event) }
        return (look.page.mix(with: tint, by: look.dark ? 0.26 : 0.2), look.ink, tint)
    }
}

struct ChartDay: Identifiable {
    let date: Date
    let items: [ChartItem]
    let allDay: [EKEvent]
    let anytime: [TaskItem]
    let gaps: [DaySpan]              // free time still to come, inside your day
    let now: Int?                    // today only
    let past: Bool
    let load: Double                 // 0 to 1, how much of your day is taken
    var id: Date { date }
    var free: Int { gaps.reduce(0) { $0 + $1.end - $1.start } }
    var things: [ChartWords.Thing] { items.map { ChartWords.Thing(title: $0.title, start: $0.start, end: $0.end) } }
    var isEmpty: Bool { items.isEmpty && allDay.isEmpty && anytime.isEmpty }
    /// Still to come today; everything on another day.
    var ahead: [ChartItem] { now.map { n in items.filter { $0.end > n } } ?? items }

    var name: String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        return cal.isDateInTomorrow(date) ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide))
    }
    var short: String { date.formatted(.dateTime.day().month(.abbreviated)) }

    func date(at minute: Int) -> Date { ChartDay.date(date, minute) }
    static func date(_ day: Date, _ minute: Int) -> Date {
        let m = min(1439, max(0, minute))
        return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) ?? day.addingTimeInterval(Double(m * 60))
    }

    @MainActor static func build(_ dates: [Date], events: [EKEvent], tasks: [TaskItem], prefs: ChartPrefs, now: Date) -> [ChartDay] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        // Each task goes to its day once, instead of every day looking through all of them.
        var byDay: [Date: [TaskItem]] = [:]
        for t in tasks where !t.isDone {
            guard let d = t.scheduledBlockStart ?? t.dueDate else { continue }
            byDay[cal.startOfDay(for: d), default: []].append(t)
        }
        var blocks: [String: Date] = [:]
        for t in tasks where !t.isDone { if let b = t.scheduledBlockStart { blocks[t.id.uuidString] = b } }
        return dates.map { day in
            let next = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            var items: [ChartItem] = []
            var allDay: [EKEvent] = []
            for e in events where e.startDate < next && (e.endDate > day || e.startDate == day) {
                if e.isAllDay { allDay.append(e); continue }
                if let n = e.notes, n.hasPrefix("keel-task:"), let b = blocks[String(n.dropFirst(10).prefix(36))], cal.isDate(b, inSameDayAs: e.startDate) { continue }   // shown as the task itself
                let s = e.startDate <= day ? 0 : DayLine.minute(e.startDate)
                let f = e.endDate >= next ? 1440 : DayLine.minute(e.endDate)
                let video = ChartLinks.find(e) != nil
                items.append(ChartItem(id: "e" + e.stableId, title: e.title ?? "Event", start: min(s, 1435), end: max(s + 5, f), kind: .event(e),
                                       note: e.location.flatMap { $0.isEmpty || $0.hasPrefix("http") ? nil : $0.components(separatedBy: "\n").first },
                                       busy: e.availability != .free, tint: prefs.plainColors == true ? nil : e.color,
                                       icon: video ? "video" : ChartMath.icon(e.title ?? "") ?? "calendar"))
            }
            var loose: [TaskItem] = []
            for t in byDay[day] ?? [] {
                guard let at = GlanceMath.time(t), cal.isDate(at, inSameDayAs: day) else { loose.append(t); continue }
                let s = DayLine.minute(at)
                items.append(ChartItem(id: "t" + t.id.uuidString, title: t.title, start: s, end: min(1440, s + max(10, ADHDCoach.minutes(t))), kind: .task(t),
                                       note: t.microSteps.first(where: { !$0.done }).map { "First: \($0.text)" }, icon: ChartMath.icon(t.title) ?? "checkmark.circle"))
            }
            items.sort { $0.start == $1.start ? $0.end > $1.end : $0.start < $1.start }
            let busy = items.filter(\.busy).map(\.span)
            let nowMin = day == today ? DayLine.minute(now) : nil
            let from = nowMin.map { max(prefs.start, $0 + (5 - $0 % 5) % 5) } ?? prefs.start
            let gaps = day < today ? [] : DayMath.gaps(busy, from: from, to: prefs.end)
            return ChartDay(date: day, items: items, allDay: prefs.hideAllDay == true ? [] : allDay, anytime: prefs.hideAnytime == true ? [] : loose, gaps: gaps,
                            now: nowMin, past: day < today, load: Double(ChartMath.busy(busy, from: prefs.start, to: prefs.end)) / Double(prefs.end - prefs.start))
        }
    }
}

/// Each event's video link, looked for once: reading a long invitation on every redraw would slow scrolling.
@MainActor enum ChartLinks {
    private static var known: [String: URL?] = [:]
    static func find(_ e: EKEvent) -> URL? {
        let key = e.stableId
        if let hit = known[key] { return hit }
        let link = MeetingLink.find(e)
        known[key] = .some(link)
        return link
    }
    static func forget() { known.removeAll() }
}

// MARK: - What the page can do

/// Taps, drops and moves, the same on every design.
@MainActor struct ChartActions {
    let events: () -> [EKEvent]
    let act: TaskDo
    let openEvent: (EKEvent) -> Void
    let new: (Date) -> Void
    let openDay: (Date) -> Void
    let fill: (FillGap) -> Void
    let moveEvent: (EKEvent, Date) -> Void

    func open(_ i: ChartItem) {
        switch i.kind { case .event(let e): openEvent(e); case .task(let t): act.open(t) }
        Haptics.tap()
    }

    /// An event or task dropped on a day, at a time or (nil) keeping the one it had.
    func drop(_ ids: [String], on day: Date, at minute: Int?) -> Bool {
        if let id = ids.first, id.hasPrefix("event:") {
            guard let e = events().first(where: { "event:" + $0.stableId == id }) else { return false }
            let to = ChartDay.date(day, minute ?? DayLine.minute(e.startDate))
            if to != e.startDate { moveEvent(e, to) }
            return true
        }
        let cal = Calendar.current
        guard let t = act.find(ids), day >= cal.startOfDay(for: Date()) else { return false }      // a task can't go in the past
        if let minute {
            let now = DayLine.minute(Date())
            act.place(t, at: cal.isDateInToday(day) ? max(minute, min(1435, now + (5 - now % 5) % 5)) : minute, on: day)
        } else if let b = t.scheduledBlockStart {
            act.place(t, at: DayLine.minute(b), on: day)
        } else {
            act.move(t, to: day, said: day.formatted(.dateTime.weekday(.wide)))
        }
        return true
    }
}

// MARK: - The page

struct ChartHost: View {
    let layout: CalendarLayout
    let prefs: ChartPrefs
    let span: ChartSpan
    let dates: [Date]                    // what's loaded
    let anchor: Date
    let events: [EKEvent]
    let tasks: [TaskItem]
    let setSpan: (ChartSpan) -> Void
    let step: (Int) -> Void
    let go: (Date) -> Void
    let store: ChartEvents
    let revision: Int                    // goes up when events change, so the pages draw again
    let jump: Int
    let actions: ChartActions

    @Environment(\.colorScheme) private var scheme
    @State private var now = Date()
    @State private var filling: ChartFill?
    /// The day you picked in each month. Closing one month's plan when you pick in another would pull the page from under you.
    @State private var picks: [Date: Date] = [:]

    private let cal = Calendar.current

    var body: some View {
        let look = layout.look(prefs, system: scheme == .dark, now: now)
        Group {
            if endless { endlessPage(look) } else {
                let days = loadedDays
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header(anchor, days, look)
                        page(days)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 110)
                    .frame(maxWidth: span == .day || layout == .plainWords ? 820 : 1200)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if layout == .dropIn, span != .month, prefs.hideTray != true {
                ChartTray(tasks: ChartFill.waiting(tasks), week: span == .week, actions: actions) { filling = fill(loadedDays) }
            }
        }
        .background(look.page.ignoresSafeArea())
        .environment(\.designLook, look)
        .environment(\.colorScheme, look.dark ? .dark : .light)
        .tint(look.accent)
        .sheet(item: $filling) { ChartFillSheet(fill: $0, act: actions.act) }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60 - Double(Int(Date().timeIntervalSince1970) % 60)))
                now = Date()
            }
        }
        .onAppear { now = Date() }
        .onChange(of: anchor, initial: true) { picks[ChartMath.start(of: .month, at: anchor)] = anchor }
    }

    private func fill(_ days: [ChartDay]) -> ChartFill {
        ChartFill(days: (span == .week ? week(days, anchor) : [picked(days, anchor)]).filter { !$0.past }, tasks: ChartFill.waiting(tasks), perDay: span == .week ? 2 : 12)
    }

    private var loadedDays: [ChartDay] { ChartDay.build(dates, events: events, tasks: tasks, prefs: prefs, now: now) }

    /// Pages that carry on into the next day, week or month as you scroll. The others are one whole picture of a day or week.
    private var endless: Bool {
        switch layout {
        case .timeLeft, .plainWords, .dayRing: span == .month
        case .dropIn: span != .day
        default: true
        }
    }

    private func endlessPage(_ look: DesignLook) -> some View {
        let source = ChartSource(store: store, tasks: ChartSource.byDay(tasks), prefs: prefs, now: now)
        return ChartEndless(unit: span.unit, anchor: anchor, jump: jump, store: store, settle: { d in
            // The day or week you scrolled to is the one you're on. In a month, the day you picked stays picked.
            if span != .month, !cal.isDate(d, equalTo: anchor, toGranularity: span.unit) { go(d) }
        }, top: { d in
            let week = source.days(of: .weekOfYear, at: d)
            VStack(alignment: .leading, spacing: 8) {
                header(d, week, look)
                if span == .month { ChartMonthTop(week: week) }
                if span == .day, prefs.hideStrip != true { ChartStrip(days: week, anchor: d, go: go, actions: actions) }
            }
        }, part: { d in
            switch span {
            case .day: ClearDay(day: source.days([d])[0], showFree: prefs.hideFree != true, actions: actions)
            case .week:
                VStack(alignment: .leading, spacing: 14) {
                    Text(ChartHost.weekTitle(d)).font(look.font(.title3, .bold)).foregroundStyle(look.ink).accessibilityAddTraits(.isHeader)
                    weekPage(source.days(of: .weekOfYear, at: d))
                }
            case .month:
                let next = cal.dateInterval(of: .weekOfYear, for: now)?.end ?? now
                ChartMonth(days: source.days(of: .month, at: d), nextWeek: cal.isDate(next, equalTo: d, toGranularity: .month) ? source.days(of: .weekOfYear, at: next) : [],
                           picked: cal.isDate(anchor, equalTo: d, toGranularity: .month) ? anchor : picks[d], prefs: prefs, go: go, actions: actions)
            }
        })
        .id(span)                        // each view starts on the day you're on
    }

    private func picked(_ days: [ChartDay], _ at: Date) -> ChartDay {
        days.first(where: { cal.isDate($0.date, inSameDayAs: at) }) ?? days.first
            ?? ChartDay(date: at, items: [], allDay: [], anytime: [], gaps: [], now: nil, past: false, load: 0)
    }
    private func week(_ days: [ChartDay], _ at: Date) -> [ChartDay] {
        let start = cal.dateInterval(of: .weekOfYear, for: at)?.start ?? at
        return Array(days.filter { $0.date >= start }.prefix(7))
    }

    @ViewBuilder private func page(_ days: [ChartDay]) -> some View {
        switch span {
        case .day: dayPage(days, picked(days, anchor))
        case .week: weekPage(week(days, anchor))
        case .month: EmptyView()          // always an endless page
        }
    }

    @ViewBuilder private func dayPage(_ days: [ChartDay], _ d: ChartDay) -> some View {
        switch layout {
        case .timeLeft: TimeLeftDay(day: d, prefs: prefs, waiting: ChartFill.waiting(tasks), actions: actions)
        case .plainWords: PlainDay(day: d, days: days, prefs: prefs, actions: actions)
        case .dropIn:
            ChartAllDay(day: d, actions: actions)
            ChartColumns(days: [d], prefs: prefs, actions: actions)
        case .dayRing: RingDay(day: d, prefs: prefs, actions: actions)
        default: EmptyView()              // an endless page
        }
    }

    @ViewBuilder private func weekPage(_ w: [ChartDay]) -> some View {
        switch layout {
        case .timeLeft: TimeLeftWeek(days: w, prefs: prefs, actions: actions)
        case .plainWords: PlainWeek(days: w, prefs: prefs, actions: actions)
        case .dayRing: RingWeek(days: w, prefs: prefs, actions: actions)
        default:
            if prefs.hideStrip != true || layout == .dropIn { ChartStrip(days: w, anchor: anchor, go: actions.openDay, actions: actions, inset: ChartColumns.gutter) }
            ChartColumns(days: w, prefs: prefs, actions: actions)
        }
    }

    // MARK: The top

    private func header(_ at: Date, _ days: [ChartDay], _ look: DesignLook) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title(at)).font(look.font(.largeTitle, .bold)).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if !cal.isDateInToday(anchor) || !cal.isDate(at, equalTo: now, toGranularity: span.unit) { BackToToday { go(cal.startOfDay(for: Date())) }.tint(look.accent) }
                }
                if prefs.hideSummary != true, let s = summary(at, days) { Text(s).font(look.font(.subheadline)).foregroundStyle(look.soft) }
            }
            HStack(spacing: 2) {
                arrow("chevron.left", "Previous") { step(-1) }
                Text(ChartMath.away(at, unit: span.unit, now: now)).font(look.font(.subheadline, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: 94)          // the same width for every word, so the arrows don't move under your finger
                    .contentTransition(.opacity).accessibilityIdentifier("calendar.where")
                arrow("chevron.right", "Next") { step(1) }
                Spacer(minLength: 8)
                Picker("View", selection: Binding(get: { span }, set: { setSpan($0) })) { ForEach(ChartSpan.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).frame(maxWidth: 230)
            }
        }
        .foregroundStyle(look.ink)
        .padding(.top, 4)
    }
    private func arrow(_ icon: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).fontWeight(.semibold).frame(width: 40, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func title(_ at: Date) -> String {
        switch span {
        case .day: return at.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        case .month: return at.formatted(cal.isDate(at, equalTo: now, toGranularity: .year) ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
        case .week:
            return ChartHost.weekTitle(at)
        }
    }

    private static func weekTitle(_ d: Date) -> String {
        "Week of " + ChartMath.start(of: .weekOfYear, at: d).formatted(.dateTime.day().month(.abbreviated))
    }

    private func summary(_ at: Date, _ days: [ChartDay]) -> String? {
        switch span {
        case .month: return nil            // the key under it says it
        case .day:
            if layout == .plainWords || layout == .timeLeft { return nil }          // both open with it
            let d = picked(days, at)
            if d.past { return d.items.isEmpty ? "Nothing was planned" : "\(d.items.count) on this day" }
            return d.free > 0 ? "\(DayMath.length(d.free)) free before \(DayLine.clock(prefs.end))" : "No free time left"
        case .week:
            if layout == .timeLeft || layout == .plainWords { return nil }
            guard let best = week(days, at).filter({ !$0.past }).max(by: { $0.free < $1.free }), best.free > 0 else { return nil }
            return "\(best.name) has the most room"
        }
    }
}

// MARK: - Shared pieces

/// The seven days, with how full each one is. Drop something on one to move it there.
struct ChartStrip: View {
    let days: [ChartDay]
    let anchor: Date
    let go: (Date) -> Void
    let actions: ChartActions
    var inset: CGFloat = 0
    @Environment(\.designLook) private var look
    @State private var over: Date?

    var body: some View {
        HStack(spacing: 4) { ForEach(days) { d in cell(d) } }.padding(.leading, inset)
    }
    private func cell(_ d: ChartDay) -> some View {
        let on = Calendar.current.isDate(d.date, inSameDayAs: anchor)
        return Button { withAnimation(DS.spring) { go(d.date) }; Haptics.tap() } label: {
            VStack(spacing: 3) {
                Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(look.font(.caption)).foregroundStyle(on ? look.page.opacity(0.8) : look.soft)
                Text(d.date.formatted(.dateTime.day())).font(look.font(.headline, .bold)).foregroundStyle(on ? look.page : look.ink)
                Capsule().fill((on ? look.page : look.ink).opacity(0.16)).frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(d.load >= 0.6 ? DesignColor.orange.solid : on ? look.page : look.soft).frame(width: d.load > 0 ? max(4, g.size.width * min(1, d.load)) : 0)
                        }
                    }
                    .padding(.horizontal, 7)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.vertical, 8).frame(maxWidth: .infinity)
            .background(on ? look.ink : over == d.date ? look.fill : .clear, in: .rect(cornerRadius: 14))
            .opacity(d.past && !on ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(d.date.formatted(.dateTime.weekday(.wide).day().month())), \(Int((d.load * 100).rounded())) percent full")
        .accessibilityAddTraits(on ? .isSelected : [])
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: d.date, at: nil) } isTargeted: { on in over = on ? d.date : (over == d.date ? nil : over) }
    }
}

/// Scrolling sideways in here doesn't also turn the calendar to the next day.
struct NoPageTurn: ViewModifier {
    func body(content: Content) -> some View {
        // Watches the scrolling instead of adding a drag of its own: the drag took every touch that started here, so the
        // page wouldn't scroll up or down from an all-day event.
        content.onScrollPhaseChange { _, _ in CalendarSwipe.movingEvent = Date() }
    }
}

struct ChartAllDay: View {
    let day: ChartDay
    let actions: ChartActions
    @Environment(\.designLook) private var look
    var body: some View {
        if !day.allDay.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(day.allDay.enumerated()), id: \.offset) { _, e in
                        Button { actions.openEvent(e) } label: {
                            Text(e.title ?? "All day").font(look.font(.footnote, .semibold)).lineLimit(1)
                                .padding(.horizontal, 12).frame(minHeight: 34)
                                .background(look.page.mix(with: e.color, by: look.dark ? 0.3 : 0.24), in: Capsule()).foregroundStyle(look.ink)
                        }
                        .buttonStyle(.plain).accessibilityHint("All day")
                    }
                }
            }
            .modifier(NoPageTurn())
        }
    }
}

/// Tapping, holding and dragging one thing, on every design.
struct ChartTouch: ViewModifier {
    let item: ChartItem
    let actions: ChartActions
    func body(content: Content) -> some View {
        Button { actions.open(item) } label: { content }
            .buttonStyle(.plain)
            .contextMenu { menu }
            .draggable(item.dragID) { Label(item.title, systemImage: item.icon).font(.subheadline.weight(.semibold)).padding(12).background(.regularMaterial, in: Capsule()) }
            .accessibilityLabel("\(item.title), \(DayLine.clock(item.start)), \(DayMath.length(item.minutes))")
    }
    @ViewBuilder private var menu: some View {
        switch item.kind {
        case .task(let t): TaskMenu(task: t, act: actions.act)
        case .event(let e):
            Button { actions.openEvent(e) } label: { Label("Open", systemImage: "arrow.up.right") }
            if let link = ChartLinks.find(e) { Link(destination: link) { Label("Join", systemImage: "video") } }
            if e.calendar?.allowsContentModifications == true {
                Button { later(e, 30 * 60) } label: { Label("30 minutes later", systemImage: "arrow.down") }
                Button { nextDay(e) } label: { Label("Next day, same time", systemImage: "arrow.right") }
            }
        }
    }
    private func later(_ e: EKEvent, _ s: TimeInterval) { actions.moveEvent(e, e.startDate.addingTimeInterval(s)) }
    private func nextDay(_ e: EKEvent) { if let d = Calendar.current.date(byAdding: .day, value: 1, to: e.startDate) { actions.moveEvent(e, d) } }
}

/// Days side by side, drawn to scale. One day is wide; seven are narrow. Tap empty time to add, drag to move.
struct ChartColumns: View {
    static let gutter: CGFloat = 42
    let days: [ChartDay]
    let prefs: ChartPrefs
    let actions: ChartActions
    @AppStorage(Custom.calendarDensityKey) private var density = 1.0
    @Environment(\.designLook) private var look

    var body: some View {
        let w = ChartMath.window(from: prefs.start, to: prefs.end, spans: days.flatMap { $0.items.map(\.span) })
        let height = CGFloat(w.to - w.from) / 60 * 46 * density
        HStack(alignment: .top, spacing: days.count == 1 ? 6 : 3) {
            ZStack(alignment: .topTrailing) {
                Color.clear
                ForEach(Array(stride(from: w.from + 60, to: w.to, by: 120)), id: \.self) { m in
                    Text(DayLine.clock(m)).font(look.font(.caption2)).monospacedDigit().foregroundStyle(look.soft).lineLimit(1).minimumScaleFactor(0.6)
                        .offset(y: CGFloat(m - w.from) / CGFloat(w.to - w.from) * height - 7)
                }
            }
            .frame(width: Self.gutter - 6, height: height).accessibilityHidden(true)
            ForEach(days) { d in ChartColumn(day: d, from: w.from, to: w.to, height: height, wide: days.count == 1, showFree: prefs.hideFree != true, actions: actions) }
        }
    }
}

private struct ChartColumn: View {
    let day: ChartDay
    let from: Int
    let to: Int
    let height: CGFloat
    let wide: Bool
    let showFree: Bool
    let actions: ChartActions
    @Environment(\.designLook) private var look
    @State private var over = false

    private func y(_ m: Int) -> CGFloat { CGFloat(m - from) / CGFloat(to - from) * height }

    var body: some View {
        let lanes = ChartMath.lanes(day.items.map(\.span))
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(over ? look.pale : wide ? .clear : look.ink.opacity(day.now != nil ? 0.07 : 0.03))
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in actions.new(day.date(at: ChartMath.minute(atY: v.location.y, height: height, from: from, to: to))) })
                if wide { hourLines }
                if wide && showFree { ForEach(day.gaps, id: \.id) { gap in free(gap) } }
                ForEach(day.items) { i in
                    let l = lanes[i.id] ?? ChartMath.Lane(lane: 0, of: 1)
                    let w = (g.size.width - 2) / CGFloat(l.of)
                    block(i, width: w - 2).offset(x: 1 + CGFloat(l.lane) * w, y: y(i.start))
                }
                if let now = day.now, now >= from, now <= to {
                    Rectangle().fill(DesignColor.red.solid).frame(height: 2.5).offset(y: y(now) - 1).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .frame(height: height).frame(maxWidth: .infinity)
        .opacity(day.past ? 0.55 : 1)
        .dropDestination(for: String.self) { ids, at in actions.drop(ids, on: day.date, at: ChartMath.minute(atY: at.y, height: height, from: from, to: to)) } isTargeted: { over = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).day().month()))
    }

    private var hourLines: some View {
        ForEach(Array(stride(from: from, to: to, by: 60)), id: \.self) { m in
            Rectangle().fill(look.line.opacity(0.6)).frame(height: 0.7).offset(y: y(m)).allowsHitTesting(false)
        }
    }
    private func free(_ g: DaySpan) -> some View {
        let h = y(g.end) - y(g.start) - 6
        return Button { actions.fill(FillGap(start: day.date(at: g.start), end: day.date(at: g.end))); Haptics.tap() } label: {
            HStack {
                Text("\(DayMath.length(g.end - g.start)) free").font(look.font(.footnote)).foregroundStyle(look.soft)
                Spacer()
                Image(systemName: "plus").font(.footnote.weight(.semibold)).foregroundStyle(look.soft)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: max(18, min(h, 34)))
            .background(look.page.opacity(0.9), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(look.line, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        }
        .buttonStyle(.plain).offset(y: y(g.start) + 3)
        .accessibilityHint("Shows tasks that fit")
    }

    private func block(_ i: ChartItem, width: CGFloat) -> some View {
        let c = i.colors(look)
        let h = max(wide ? 24 : 15, y(i.end) - y(i.start) - 2)
        return Group {
            if wide || width > 78 {
                HStack(alignment: .top, spacing: 6) {
                    Text(i.title).font(look.font(.subheadline, .semibold)).lineLimit(h > 44 ? 2 : 1)
                    Spacer(minLength: 0)
                    if wide { Text(DayLine.clock(i.start)).font(look.font(.caption)).monospacedDigit().lineLimit(1).fixedSize() }
                }
                .padding(.horizontal, 10).padding(.vertical, h < 32 ? 2 : 7)
                .frame(width: max(8, width), height: h, alignment: h < 32 ? .leading : .topLeading)
                .foregroundStyle(c.text).background(c.pale, in: .rect(cornerRadius: 10))
                .overlay(alignment: .leading) { Rectangle().fill(c.solid).frame(width: 3.5) }
            } else {
                ZStack(alignment: .center) {
                    c.solid
                    if h > 20 { Image(systemName: i.icon).font(.caption.weight(.semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 1) }
                }
                .frame(width: max(8, width), height: h)
            }
        }
        .clipShape(.rect(cornerRadius: wide ? 10 : 7))
        .contentShape(Rectangle())
        .modifier(ChartTouch(item: i, actions: actions))
    }
}

// MARK: - Fill the gaps

/// Tasks with no time yet, and the free time they could go in.
struct ChartFill: Identifiable {
    let id = UUID()
    let days: [ChartDay]
    let tasks: [TaskItem]
    let perDay: Int

    /// Open tasks without a time, most urgent first.
    @MainActor static func waiting(_ tasks: [TaskItem]) -> [TaskItem] {
        let now = Date()
        func urgency(_ t: TaskItem) -> Double {
            var u = Double(t.priority.rawValue) * 10
            if let d = t.dueDate { u += max(0, 30 - d.timeIntervalSince(now) / 86_400 * 5) }
            return t.isPinned ? u + 8 : u
        }
        let list = tasks.filter { !$0.isDone && !$0.isSomeday && $0.scheduledBlockStart == nil && GlanceMath.time($0) == nil && !TaskMeta.isDeferred($0) }
        return list.map { ($0, urgency($0)) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    struct Step: Identifiable {
        let task: TaskItem, day: ChartDay, start: Int
        var id: UUID { task.id }
    }
    @MainActor var plan: [Step] {
        let list = Array(tasks.prefix(20))
        let placed = ChartMath.fill(list.map { max(10, ADHDCoach.minutes($0)) }, into: days.map(\.gaps), perDay: perDay)
        return placed.map { Step(task: list[$0.task], day: days[$0.day], start: $0.start) }
    }
}

/// What would go where. Nothing moves until you say so.
struct ChartFillSheet: View {
    let fill: ChartFill
    let act: TaskDo
    @State private var off: Set<UUID> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let plan = fill.plan
        NavigationStack {
            List {
                Section {
                    ForEach(plan) { p in
                        Toggle(isOn: Binding(get: { !off.contains(p.task.id) }, set: { on in if on { off.remove(p.task.id) } else { off.insert(p.task.id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.task.title).lineLimit(2)
                                Text("\(p.day.name) at \(DayLine.clock(p.start)), \(DayMath.length(max(10, ADHDCoach.minutes(p.task))))").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if plan.isEmpty { Text(fill.tasks.isEmpty ? "Every task has a time already." : "None of your tasks fit in the free time here.").foregroundStyle(.secondary) }
                } footer: { if !plan.isEmpty { Text("Most urgent first, with ten minutes between them. Each goes on your Keel calendar.") } }
            }
            .navigationTitle(fill.perDay > 2 ? "Fill my day" : "Spread them out").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    let n = plan.filter { !off.contains($0.task.id) }.count
                    Button("Add \(n)") {
                        act.placeAll(plan.filter { !off.contains($0.task.id) }.map { (task: $0.task, minute: $0.start, day: $0.day.date) })
                        dismiss()
                    }
                    .disabled(n == 0)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Drop it in: tasks with no time, waiting to be dragged up.
struct ChartTray: View {
    let tasks: [TaskItem]
    let week: Bool
    let actions: ChartActions
    let fill: () -> Void
    @AppStorage("calendar.design.tray") private var open = true
    @State private var over = false
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { withAnimation(DS.spring) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("No time yet").font(look.font(.headline))
                        Text("\(tasks.count)").font(look.font(.subheadline)).foregroundStyle(look.soft)
                        Image(systemName: open ? "chevron.down" : "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(look.soft)
                    }
                    .frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint(open ? "Hides them" : "Shows them")
                Spacer()
                if !tasks.isEmpty { Button(week ? "Spread them out" : "Fill it for me", action: fill).font(look.font(.subheadline, .semibold)).frame(minHeight: 40) }
            }
            if open {
                if tasks.isEmpty { Text("Every task has a time.").font(look.font(.subheadline)).foregroundStyle(look.soft) }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: [GridItem(.fixed(54), spacing: 8), GridItem(.fixed(54))], spacing: 8) { ForEach(tasks.prefix(40)) { t in chip(t) } }
                }
                .modifier(NoPageTurn())
                .frame(height: tasks.isEmpty ? 0 : 116)
            }
        }
        .foregroundStyle(look.ink)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(over ? look.fill : look.pale, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
        // Dragged back down: it loses its time and waits here again.
        .dropDestination(for: String.self) { ids, _ in
            guard let t = actions.act.find(ids), GlanceMath.time(t) != nil else { return false }
            actions.act.unplace(t)
            return true
        } isTargeted: { over = $0 }
    }
    private func chip(_ t: TaskItem) -> some View {
        Button { actions.act.open(t) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(look.font(.subheadline, .semibold)).lineLimit(1)
                Text(DayMath.length(ADHDCoach.minutes(t))).font(look.font(.caption)).foregroundStyle(look.soft)
            }
            .padding(.horizontal, 12).frame(width: 172, height: 54, alignment: .leading)
            .background(look.card, in: .rect(cornerRadius: 14)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { TaskMenu(task: t, act: actions.act) }
        .draggable(t.id.uuidString)
        .accessibilityHint("Drag it onto a free time")
    }
}

// MARK: - Settings

/// The calendar's layout, look, hours and parts, at the top of its settings.
struct ChartDesignSettings: View {
    @AppStorage(ScreenDesign.calendar.layoutKey) private var layoutRaw = CalendarLayout.standard.rawValue
    @AppStorage(ChartPrefs.key) private var raw = ""
    @AppStorage(ChartPrefs.spansKey) private var spansRaw = ""

    private var layout: CalendarLayout { CalendarLayout(rawValue: layoutRaw) ?? .standard }
    private var prefs: ChartPrefs { ChartPrefs.decode(raw) }
    private func edit(_ change: (inout ChartPrefs) -> Void) { var p = prefs; change(&p); raw = p == ChartPrefs() ? "" : p.encoded }

    var body: some View {
        Section {
            ForEach(CalendarLayout.allCases) { l in
                Button { layoutRaw = l.rawValue; Haptics.tap() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: l.icon).frame(width: 26).foregroundStyle(DS.Palette.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.title).foregroundStyle(DS.Palette.ink)
                            Text(l.detail).font(.footnote).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        if l == layout { Image(systemName: "checkmark").foregroundStyle(DS.Palette.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(l == layout ? .isSelected : [])
            }
        } header: { Text("Layout") } footer: { Text("iPhone, iPad and Mac each keep their own.") }
        if layout != .original { look; hours; parts }
    }

    private var look: some View {
        Section("Look") {
            Picker("Shows", selection: Binding(get: { ChartMath.span(spansRaw, layout: layout.key) ?? layout.opensOn.rawValue },
                                               set: { spansRaw = ChartMath.setting(spansRaw, layout: layout.key, to: $0) })) {
                ForEach(ChartSpan.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Picker("Light or dark", selection: Binding(get: { prefs.night ?? "" }, set: { v in edit { $0.night = v.isEmpty ? nil : v } })) {
                Text("The layout’s own").tag(""); Text("Like my device").tag("system"); Text("Dark in the evening").tag("evening"); Text("Always light").tag("never"); Text("Always dark").tag("always")
            }
            Picker("Color", selection: Binding(get: { prefs.color ?? "" }, set: { v in edit { $0.color = v.isEmpty ? nil : v } })) {
                Text("The layout’s own").tag("")
                ForEach(DesignColor.allCases) { Text($0.name).tag($0.rawValue) }
            }
            Picker("Font", selection: Binding(get: { prefs.font ?? "" }, set: { v in edit { $0.font = v.isEmpty ? nil : v } })) {
                Text("The layout’s own").tag(""); Text("Standard").tag("system"); Text("Rounded").tag("rounded"); Text("Serif").tag("serif"); Text("Monospaced").tag("mono")
            }
            Toggle("Use each calendar’s color", isOn: Binding(get: { prefs.plainColors != true }, set: { v in edit { $0.plainColors = v ? nil : true } }))
        }
    }

    private var hours: some View {
        Section {
            Picker("My day starts", selection: Binding(get: { prefs.start }, set: { v in edit { $0.from = v == 480 ? nil : v } })) {
                ForEach(Array(stride(from: 0, through: 14 * 60, by: 30)), id: \.self) { Text(DayLine.clock($0)).tag($0) }
            }
            Picker("My day ends", selection: Binding(get: { prefs.end }, set: { v in edit { $0.to = v == 1260 ? nil : v } })) {
                ForEach(Array(stride(from: prefs.start + 60, through: 1440, by: 30)), id: \.self) { Text($0 == 1440 ? "Midnight" : DayLine.clock($0)).tag($0) }
            }
        } header: { Text("Hours") } footer: { Text("Free time is counted between these. Anything earlier or later still shows.") }
    }

    private var parts: some View {
        Section {
            part("Free time", \.hideFree)
            part("Line about the day", \.hideSummary)
            part("All-day events", \.hideAllDay)
            part("Tasks with no time", \.hideAnytime)
            part("Suggestions", \.hideTips)
            switch layout {
            case .clearDay: part("The week across the top", \.hideStrip)
            case .timeLeft: part("Days that have passed", \.hidePast)
            case .dropIn: part("Tray of tasks", \.hideTray)
            case .dayRing: part("Sleep on the ring", \.hideSleep); part("Days that have passed", \.hidePast)
            default: EmptyView()
            }
            if !raw.isEmpty { Button("Reset the calendar’s look") { raw = "" } }
        } header: { Text("Show") }
    }
    private func part(_ title: String, _ key: WritableKeyPath<ChartPrefs, Bool?>) -> some View {
        Toggle(title, isOn: Binding(get: { prefs[keyPath: key] != true }, set: { v in edit { $0[keyPath: key] = v ? nil : true } }))
    }
}
