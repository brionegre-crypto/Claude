import SwiftUI
import SwiftData

// Three designs that run through the whole app (Clear day is the default), ten more ways to see Today, and the original.
// Today menu → Layout, or Customise → Today layout & sections. Your Today cards are one of the sections,
// so nothing you set up before is lost in any of them.

enum TodayLayout: String, DesignOption {
    case clearDay, timeLeft, plainWords
    case original, frontPage, dayLine, board, oneThing, widgets, writtenUp, fastLane, harbour, agenda, gauges
    var id: String { rawValue }
    /// What shows until you pick a layout.
    static let standard = TodayLayout.clearDay
    /// Where its order is saved once you arrange it (lowercase, so it reaches your other devices).
    var arrangeKey: String { "home.arrange." + rawValue.lowercased() }
    /// One of the three designs that run through the whole app.
    var design: KeelDesign? { KeelDesign(rawValue: rawValue) }
    var title: String {
        switch self {
        case .clearDay, .timeLeft, .plainWords: design?.title ?? ""
        case .original: "Original"
        case .frontPage: "Front page"
        case .dayLine: "Day line"
        case .board: "Now · Next · Later"
        case .oneThing: "Just this one"
        case .widgets: "Widget board"
        case .writtenUp: "Written up"
        case .fastLane: "Fast lane"
        case .harbour: "Harbour"
        case .agenda: "Agenda"
        case .gauges: "Gauges"
        }
    }
    var detail: String {
        switch self {
        case .clearDay, .timeLeft, .plainWords: design?.detail ?? ""
        case .original: "Your look's own Today, as before."
        case .frontPage: "What's next as the headline, the rest in columns."
        case .dayLine: "Events and tasks on one line through the day."
        case .board: "Three columns: now, next, and later today."
        case .oneThing: "One thing on the screen. Nothing else."
        case .widgets: "The sections you pick, as cards, in your order."
        case .writtenUp: "Your day written as a short paragraph."
        case .fastLane: "Go through today's tasks one at a time."
        case .harbour: "Dark and quiet, for evenings."
        case .agenda: "A plain, printed-style agenda."
        case .gauges: "Tide, Swell and Anchor as big dials, then your day."
        }
    }
    var icon: String {
        switch self {
        case .clearDay, .timeLeft, .plainWords: design?.icon ?? "sun.max"
        case .original: "sun.max"
        case .frontPage: "newspaper"
        case .dayLine: "clock"
        case .board: "rectangle.split.3x1"
        case .oneThing: "scope"
        case .widgets: "square.grid.3x2"
        case .writtenUp: "text.alignleft"
        case .fastLane: "bolt.horizontal"
        case .harbour: "moon.stars"
        case .agenda: "list.bullet.rectangle"
        case .gauges: "gauge.with.dots.needle.50percent"
        }
    }
}

enum TodaySection: String, DesignOption {
    case next, summary, agenda, tasks, events, quickWins, body, done, yourCards
    var id: String { rawValue }
    var title: String {
        switch self {
        case .next: "Next up"
        case .summary: "The day in a line"
        case .agenda: "Agenda"
        case .tasks: "Today's tasks"
        case .events: "Events"
        case .quickWins: "Quick wins"
        case .body: "Tide, Swell, Anchor"
        case .done: "Done today"
        case .yourCards: "Your Today cards"
        }
    }
    var detail: String { title }
    var icon: String {
        switch self {
        case .next: "arrow.right.circle.fill"
        case .summary: "text.quote"
        case .agenda: "list.bullet.rectangle"
        case .tasks: "checklist"
        case .events: "calendar"
        case .quickWins: "hare"
        case .body: "heart.text.square"
        case .done: "checkmark.circle"
        case .yourCards: "square.stack"
        }
    }
}

struct TodayLayoutHost: View {
    let layout: TodayLayout
    let day: HomeDay
    let startFocus: (TaskItem?) -> Void
    var cards: AnyView = AnyView(EmptyView())       // the cards you already chose for Today
    var lead: [String] = []                          // cards that go first until you arrange the page
    var splitInto: [String] = []                     // your Today cards, one by one

    @Environment(\.modelContext) private var ctx
    @AppStorage(ScreenDesign.today.sectionsKey) private var sectionsRaw = ""
    @AppStorage(ScreenDesign.today.lookKey) private var look = "app"
    @State private var opened: TaskItem?
    @State private var skipped: Set<String> = []

    private var sections: [TodaySection] { ScreenDesign.onSections(sectionsRaw) }

    var body: some View {
        content
            .navigationDestination(item: $opened) { t in TaskDetailView(task: t) }
    }

    @ViewBuilder private var content: some View {
        switch layout {
        case .clearDay, .timeLeft, .plainWords:
            DesignedToday(design: layout.design ?? .clearDay, day: day, act: act, cards: cards, lead: lead, splitInto: splitInto)
        default: arranged
        }
    }

    /// Every other layout is a list of parts you can rearrange, with any card between them.
    private var arranged: some View {
        ArrangePage(key: layout.arrangeKey, defaults: lead + parts, own: own, splitInto: splitInto,
                    spacing: layout == .harbour || layout == .gauges ? 18 : 14, gridMin: gridMin) { id in part(id) }
    }
    private var gridMin: CGFloat? { switch layout { case .widgets, .original: 300; case .frontPage: 260; case .board: 230; default: nil } }

    /// What the layout starts with: its own parts, the sections you picked, then your Today cards.
    private var parts: [String] {
        let on = sections.map { $0 == .yourCards ? "cards" : $0.rawValue }
        let secs = on.filter { $0 != "cards" }
        let cards = on.contains("cards") ? ["cards"] : []
        switch layout {
        case .frontPage: return ["headline"] + secs.filter { $0 != "next" && $0 != "summary" } + cards
        case .dayLine: return ["clock", "loose"] + cards
        case .board: return ["now", "soon", "later"] + cards
        case .oneThing: return ["one"]
        case .writtenUp: return ["story", "all"] + cards
        case .fastLane: return ["lane"]
        case .harbour: return ["left"] + secs + cards
        case .agenda: return ["printed", "ticked"] + cards
        case .gauges: return ["dials", "line"] + secs.filter { $0 != "body" && $0 != "summary" } + cards
        default: return secs + cards
        }
    }
    private var own: [ArrangePiece] {
        let mine: [ArrangePiece]
        switch layout {
        case .frontPage: mine = [ArrangePiece(id: "headline", title: "Headline", icon: "newspaper", wide: true)]
        case .dayLine: mine = [ArrangePiece(id: "clock", title: "The day line", icon: "clock"), ArrangePiece(id: "loose", title: "Any time today", icon: "tray")]
        case .board: mine = [ArrangePiece(id: "now", title: "Now", icon: "bolt.fill"), ArrangePiece(id: "soon", title: "Next", icon: "arrow.right"), ArrangePiece(id: "later", title: "Later today", icon: "clock")]
        case .oneThing: mine = [ArrangePiece(id: "one", title: "Just this one", icon: "scope")]
        case .writtenUp: mine = [ArrangePiece(id: "story", title: "Your day, written up", icon: "text.alignleft"), ArrangePiece(id: "all", title: "Everything today", icon: "list.bullet")]
        case .fastLane: mine = [ArrangePiece(id: "lane", title: "Fast lane", icon: "bolt.horizontal")]
        case .harbour: mine = [ArrangePiece(id: "left", title: "How many are left", icon: "moon.stars")]
        case .agenda: mine = [ArrangePiece(id: "printed", title: "Printed agenda", icon: "list.bullet.rectangle"), ArrangePiece(id: "ticked", title: "Done, at the end", icon: "checkmark.circle")]
        case .gauges: mine = [ArrangePiece(id: "dials", title: "Dials", icon: "gauge.with.dots.needle.50percent"), ArrangePiece(id: "line", title: "The day in a line", icon: "text.quote")]
        default: mine = []
        }
        let secs = TodaySection.allCases.filter { $0 != .yourCards }.map { ArrangePiece(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        return mine + secs + [ArrangePiece(id: "cards", title: TodaySection.yourCards.title, icon: TodaySection.yourCards.icon, wide: true)]
    }

    @ViewBuilder private func part(_ id: String) -> some View {
        switch id {
        case "headline": frontHeadline
        case "clock": clockLine
        case "loose": looseCard
        case "now", "soon", "later": boardColumn(id)
        case "one": oneThing
        case "story": writtenUp
        case "all": rows(day.entries, limit: 30, empty: "")
        case "lane": fastLane
        default: morePart(id)
        }
    }
    @ViewBuilder private func morePart(_ id: String) -> some View {
        switch id {
        case "left": Text(day.waypoints.isEmpty ? "Calm water." : "\(day.waypoints.count) left today")
                .font(.system(.largeTitle, design: .serif, weight: .semibold)).foregroundStyle(.white)
        case "printed": printedAgenda
        case "ticked": if !day.doneTasks.isEmpty { tickedOff }
        case "dials": dials.padding(.vertical, 8)
        case "line": if !day.logLine.isEmpty { Text(day.logLine).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity) }
        case "cards": cards
        default: if let s = TodaySection(rawValue: id) { section(s) }
        }
    }

    /// A section in the layout's own style.
    @ViewBuilder private func section(_ s: TodaySection) -> some View {
        switch layout {
        case .frontPage:
            VStack(alignment: .leading, spacing: 8) {
                Text(s.title).font(.system(.headline, design: .serif)).foregroundStyle(DS.Palette.ink)
                sectionBody(s)
            }
        case .harbour:
            VStack(alignment: .leading, spacing: 10) {
                Label(s.title, systemImage: s.icon).font(DS.Font.caption.weight(.semibold)).foregroundStyle(Color(red: 0.55, green: 0.75, blue: 0.85))
                sectionBody(s)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        default: card(s)
        }
    }

    // MARK: Data

    private var tasks: [HomeDay.Entry] { day.waypoints }
    private var quickWins: [HomeDay.Entry] { day.waypoints.filter { ($0.task?.estimatedMinutes ?? 99) <= 15 } }
    private func time(_ e: HomeDay.Entry) -> String { e.time?.formatted(date: .omitted, time: .shortened) ?? "Any time" }

    // MARK: Actions

    private var act: TaskDo { TaskDo(ctx: ctx, start: { startFocus($0) }, open: { opened = $0 }) }
    private func done(_ t: TaskItem) {
        _ = TaskActions.setDone(t, true)
        try? ctx.save()
        Haptics.success()
    }
    private func tomorrow(_ t: TaskItem) {
        let d = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        TaskActions.reschedule(t, to: d)
        try? ctx.save()
        Haptics.tap()
    }

    // MARK: Pieces

    private func row(_ e: HomeDay.Entry, big: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let t = e.task {
                Button { done(t) } label: { Image(systemName: "circle").font(big ? .title2 : .body).foregroundStyle(DS.Palette.inkSoft) }
                    .buttonStyle(.plain).accessibilityLabel("Mark done")
            } else {
                Image(systemName: "calendar").font(big ? .title2 : .body).foregroundStyle(DS.Palette.meeting)
            }
            Button { if let t = e.task { opened = t } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(big ? DS.Font.headline : DS.Font.body).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading).lineLimit(big ? 4 : 2)
                    HStack(spacing: 6) {
                        Text(time(e))
                        if let p = e.place, !p.isEmpty { Text(p).lineLimit(1) }
                    }
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let t = e.task { DateButton(task: t).frame(height: 28) }
        }
        .contentShape(Rectangle())
        .modifier(EntryHold(entry: e, act: act))
    }

    private func rows(_ list: [HomeDay.Entry], limit: Int = 6, empty: String = "Nothing here.") -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if list.isEmpty { Text(empty).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            ForEach(list.prefix(limit)) { e in row(e) }
            if list.count > limit { Text("+ \(list.count - limit) more").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
        }
    }

    private func doneRows(limit: Int = 5) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if day.doneTasks.isEmpty { Text("Nothing ticked off yet.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            ForEach(day.doneTasks.prefix(limit)) { t in
                Label(t.title, systemImage: "checkmark.circle.fill").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                    .strikethrough().lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .contextMenu { DoneMenu(task: t, act: act) }
            }
        }
    }

    private func dial(_ label: String, _ value: Int?, _ color: Color, size: CGFloat = 92) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(color.opacity(0.18), lineWidth: 9)
                Circle().trim(from: 0, to: CGFloat(min(max(value ?? 0, 0), 100)) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(value.map { "\($0)" } ?? "–").font(.system(size: size * 0.28, weight: .semibold, design: .rounded)).foregroundStyle(DS.Palette.ink)
            }
            .frame(width: size, height: size)
            Text(label).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    private var dials: some View {
        HStack(spacing: 18) {
            dial("Tide", day.tide, DS.Palette.calm)
            dial("Swell", day.swell, DS.Palette.warmth)
            dial("Anchor", day.anchor, DS.Palette.accent)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func sectionBody(_ s: TodaySection) -> some View {
        switch s {
        case .next:
            if let n = day.next {
                row(n, big: true)
                if let t = n.task {
                    HStack(spacing: 8) {
                        Button { startFocus(t) } label: { Label("Focus", systemImage: "timer") }.buttonStyle(.borderedProminent)
                        Button { done(t) } label: { Text("Done") }.buttonStyle(.bordered)
                    }
                    .font(DS.Font.caption.weight(.semibold)).tint(DS.Palette.accent)
                }
            } else {
                Text("Nothing waiting. Enjoy it.").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
            }
        case .summary: Text(day.logLine.isEmpty ? "A clear day." : day.logLine).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.ink)
        case .agenda: rows(day.entries, limit: 10, empty: "Nothing planned.")
        case .tasks: rows(tasks, limit: 8, empty: "No tasks for today.")
        case .events: rows(day.events, limit: 8, empty: "No more events today.")
        case .quickWins: rows(quickWins, limit: 6, empty: "Nothing quick right now.")
        case .body: dials
        case .done: doneRows()
        case .yourCards: cards
        }
    }

    @ViewBuilder private func card(_ s: TodaySection) -> some View {
        if s == .yourCards {
            cards                                        // they're cards already
        } else {
            let count: Int? = s == .tasks ? tasks.count : (s == .events ? day.events.count : nil)
            DesignCard(title: s.title, icon: s.icon, count: count) { sectionBody(s) }
        }
    }

    // MARK: Layouts

    private var frontHeadline: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(day.now.formatted(.dateTime.weekday(.wide).month().day()).uppercased())
                .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).kerning(1.2)
            if let n = day.next {
                Button { if let t = n.task { opened = t } } label: {
                    Text(n.title).font(.system(.largeTitle, design: .serif, weight: .bold)).foregroundStyle(DS.Palette.ink)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .modifier(EntryHold(entry: n, act: act))
                Text(n.time.map { "At " + $0.formatted(date: .omitted, time: .shortened) } ?? "Whenever you're ready")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Text("A clear day.").font(.system(.largeTitle, design: .serif, weight: .bold))
            }
            if !day.logLine.isEmpty { Text(day.logLine).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft) }
            Divider()
        }
    }

    private var looseCard: some View {
        let loose = day.entries.filter { $0.time == nil }
        return DesignCard(title: "Any time today", icon: "tray", count: loose.count) { rows(loose, limit: 20, empty: "Nothing without a time.") }
    }

    private var clockLine: some View {
        let timed = day.entries.filter { $0.time != nil }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(day.now.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.red)
                Rectangle().fill(.red).frame(height: 2)
            }
            .padding(.bottom, 12)
            ForEach(timed) { e in
                HStack(alignment: .top, spacing: 12) {
                    Text(e.time?.formatted(date: .omitted, time: .shortened) ?? "").font(.caption.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
                        .frame(width: 64, alignment: .trailing)
                    VStack(spacing: 0) {
                        Circle().fill(e.task == nil ? DS.Palette.meeting : DS.Palette.accent).frame(width: 10, height: 10)
                        Rectangle().fill(DS.Palette.inkSoft.opacity(0.25)).frame(width: 2).frame(minHeight: 34)
                    }
                    row(e).padding(.bottom, 12)
                }
            }
            if timed.isEmpty { Text("Nothing on the clock today.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).padding(.bottom, 12) }
        }
    }

    private func boardColumn(_ id: String) -> some View {
        let soon = day.now.addingTimeInterval(3 * 3600)
        let rest = day.entries.filter { $0.id != day.next?.id }
        let list: [HomeDay.Entry] = id == "now" ? (day.next.map { [$0] } ?? []) : rest.filter { (($0.time ?? .distantFuture) < soon) == (id == "soon") }
        let p = own.first(where: { $0.id == id })
        return DesignCard(title: p?.title ?? "", icon: p?.icon ?? "clock", count: list.count) { rows(list, limit: 12, empty: "Clear.") }
    }

    private var oneThing: some View {
        let queue = day.waypoints.filter { !skipped.contains($0.id) }
        return VStack(spacing: 20) {
            Spacer(minLength: 30)
            if let e = queue.first, let t = e.task {
                Text("Just this one").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).textCase(.uppercase)
                Button { opened = t } label: {
                    Text(e.title).font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
                .modifier(TaskHold(task: t, act: act))
                Text(time(e)).foregroundStyle(DS.Palette.inkSoft)
                VStack(spacing: 10) {
                    Button { done(t) } label: { Label("Done", systemImage: "checkmark").frame(maxWidth: 280) }.buttonStyle(.borderedProminent).controlSize(.large)
                    Button { startFocus(t) } label: { Label("Start a focus timer", systemImage: "timer").frame(maxWidth: 280) }.buttonStyle(.bordered).controlSize(.large)
                    HStack(spacing: 16) {
                        Button("Not now") { skipped.insert(e.id) }
                        Button("Tomorrow") { tomorrow(t) }
                    }
                    .font(DS.Font.caption.weight(.semibold))
                }
                .tint(DS.Palette.accent)
                if let ev = day.events.first { Label("Then: \(ev.title) at \(time(ev))", systemImage: "calendar").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            } else {
                Image(systemName: "checkmark.seal").font(.system(size: 54)).foregroundStyle(DS.Palette.calm)
                Text("Nothing left for now.").font(DS.Font.title)
                if !skipped.isEmpty { Button("Show the ones I skipped") { skipped = [] } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var writtenUp: some View {
        let first = day.entries.prefix(3).map { e in e.time == nil ? e.title : "\(e.title) at \(time(e))" }
        let joined = ListFormatter.localizedString(byJoining: Array(first))
        let lead = day.entries.isEmpty ? "Nothing is planned for the rest of today." : "Coming up: \(joined)\(day.entries.count > 3 ? ", and \(day.entries.count - 3) more" : "")."
        let doneLine = day.doneToday == 0 ? "" : "You've done \(day.doneToday) already."
        let second = [day.logLine, doneLine].filter { !$0.isEmpty }.joined(separator: " ")
        return VStack(alignment: .leading, spacing: 16) {
            Text(day.now.formatted(.dateTime.weekday(.wide).month().day())).font(.system(.title2, design: .serif, weight: .semibold))
            Text(lead).font(.system(.title3, design: .serif)).foregroundStyle(DS.Palette.ink)
            if !second.isEmpty {
                Text(second).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft)
            }
            Divider()
        }
    }

    private var fastLane: some View {
        let queue = day.waypoints.filter { !skipped.contains($0.id) }
        return VStack(alignment: .leading, spacing: 16) {
            Text("\(queue.count) for today").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            if let e = queue.first, let t = e.task {
                VStack(alignment: .leading, spacing: 8) {
                    Text(e.title).font(.system(.title2, weight: .semibold))
                    Text(time(e)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .modifier(TaskHold(task: t, act: act))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    lane("Done", "checkmark", "1") { done(t) }
                    lane("Focus", "timer", "2") { startFocus(t) }
                    lane("Tomorrow", "arrow.right", "3") { tomorrow(t) }
                    lane("Skip", "forward", "4") { skipped.insert(e.id) }
                }
            } else {
                Label("Today's sorted.", systemImage: "checkmark.seal").font(DS.Font.title).foregroundStyle(DS.Palette.calm)
                if !skipped.isEmpty { Button("Go round again") { skipped = [] } }
            }
        }
    }

    private func lane(_ title: String, _ icon: String, _ key: Character, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered).controlSize(.large).tint(DS.Palette.accent)
            .keyboardShortcut(KeyEquivalent(key), modifiers: [])
    }

    private var printedAgenda: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(day.now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.system(.title2, design: .serif, weight: .bold)).padding(.bottom, 12)
            ForEach(day.entries) { e in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(e.time?.formatted(date: .omitted, time: .shortened) ?? "—").font(.system(.body, design: .monospaced)).foregroundStyle(DS.Palette.inkSoft)
                        .frame(width: 84, alignment: .leading)
                    row(e)
                }
                .padding(.vertical, 8)
                Divider()
            }
            if day.entries.isEmpty { Text("Nothing planned.").foregroundStyle(DS.Palette.inkSoft) }
        }
    }

    private var tickedOff: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Done").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            doneRows(limit: 10)
        }
    }
}

struct TodayDesignSettings: View {
    var body: some View {
        ScreenDesignSettings<TodayLayout, TodaySection>(screenName: "Today", design: .today, original: .original,
                                                        sectionsFooter: "Every new layout uses these. “Your Today cards” are the cards you already chose under Edit Today, so they come along to any layout. A layout you've changed with Edit page keeps its own order until you tap Reset there.")
    }
}
