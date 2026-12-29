import SwiftUI
import SwiftData
import EventKit

/// Today in Clear day, Time left or Plain words.
struct DesignedToday: View {
    let design: KeelDesign
    let day: HomeDay
    let act: TaskDo
    let cards: AnyView
    var lead: [String] = []
    var splitInto: [String] = []

    private var evening: Bool { Calendar.current.component(.hour, from: day.now) >= 19 }

    var body: some View {
        let line = DayLine(day, without: nil)
        let nowTask = NowPick.task(day, line)
        DesignCanvas(page: .today, design: design, heading: heading, summary: summary(line), lead: lead, splitInto: splitInto,
                     isEmpty: { empty($0, line, nowTask) }) { b in
            block(b, line, nowTask)
        }
    }

    private var heading: String {
        design == .clearDay ? day.now.formatted(.dateTime.weekday(.wide)) : day.now.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    private func summary(_ line: DayLine) -> String {
        guard design == .clearDay else { return day.allDay.joined(separator: ", ") }
        let left = line.items.filter { $0.color != .event }.count + line.anytime.count
        let count = left == 0 && day.doneToday == 0 ? "Nothing planned" : left == 0 ? "\(day.doneToday) done, nothing left" : "\(day.doneToday) done, \(left) to go"
        return ([count] + day.allDay).joined(separator: " · ")
    }

    private func empty(_ b: DesignBlock, _ line: DayLine, _ nowTask: TaskItem?) -> Bool {
        switch b {
        case .now: nowTask == nil
        case .anytime: line.anytime.filter { $0.id != nowTask?.id }.isEmpty
        case .doneToday: day.doneTasks.isEmpty
        case .after: evening ? false : line.items.filter { $0.start > line.now }.count < 2
        case .rest: line.items.isEmpty && line.anytime.isEmpty
        default: false
        }
    }

    @ViewBuilder private func block(_ b: DesignBlock, _ line: DayLine, _ nowTask: TaskItem?) -> some View {
        switch b {
        case .now: if let nowTask { NowCard(task: nowTask, act: act) } else { QuietLine("Nothing to start right now.") }
        case .timeline: DayTimelineBlock(line: DayLine(day, without: nowTask?.id), act: act)
        case .anytime: DesignList(tasks: line.anytime.filter { $0.id != nowTask?.id }, act: act)
        case .countdown: CountdownBlock(line: line)
        case .fits: FitsBlock(line: line, act: act)
        case .after: AfterBlock(day: day, line: line, evening: evening, act: act)
        case .sentence: SentenceBlock(day: day, line: line, task: nowTask, evening: evening, act: act)
        case .rest: RestBlock(line: line, skip: evening ? nil : nowTask?.id, act: act)
        case .care: CareBlock()
        case .doneToday: DoneBlock(tasks: day.doneTasks, act: act)
        case .cards: CardsBlock(cards: cards)
        default: EmptyView()
        }
    }
}

struct QuietLine: View {
    let text: String
    @Environment(\.designLook) private var look
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(look.font(.body)).foregroundStyle(look.soft).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

enum NowPick {
    /// The task for this minute: one whose time is now, else Keel's pick.
    @MainActor static func task(_ day: HomeDay, _ line: DayLine) -> TaskItem? {
        let skipped = NextSkip.shared.ids
        for i in line.items where i.start <= line.now + 5 {
            if case .task(let t) = i.kind, !skipped.contains(t.id) { return t }
        }
        return day.nextTask
    }
}

// MARK: - Clear day

private struct NowCard: View {
    let task: TaskItem
    let act: TaskDo
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Now").font(look.font(.subheadline, .semibold)).opacity(0.85)
                Text(task.title).font(look.font(.title, .bold)).multilineTextAlignment(.leading).lineLimit(4)
                Text(detail).font(look.font(.subheadline)).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(TaskTouch(task: task, act: act))
            HStack(spacing: 8) {
                if !look.noStart { pill("Start", "play.fill", strong: true) { act.start(task) } }
                pill("Later", nil, strong: false) { act.later(task) }
                Spacer(minLength: 0)
                pill("Done", "checkmark", strong: false) { act.done(task) }
            }
            .padding(.top, 8)
        }
        .foregroundStyle(look.onAccent)
        .padding(18)
        .background(look.accent, in: .rect(cornerRadius: 26))
        .contentShape(.rect(cornerRadius: 26))
        .modifier(HoldAnywhere(task: task, act: act))
        .overlay(alignment: .topTrailing) { DateButton(task: task, tint: look.onAccent).padding(.top, 6).padding(.trailing, 12) }
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        let m = DayMath.length(ADHDCoach.minutes(task))
        guard let s = task.microSteps.first(where: { !$0.done }) else { return m }
        return "\(m). First: \(s.text)"
    }
    private func pill(_ t: String, _ icon: String?, strong: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 6) {
                if let icon, !look.noIcon { Image(systemName: icon) }
                Text(t).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(look.font(.headline)).padding(.horizontal, strong ? 20 : 14).frame(minHeight: 46)
            .foregroundStyle(strong ? look.accent : look.onAccent)
            .background(strong ? look.onAccent : look.onAccent.opacity(0.13), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct DayTimelineBlock: View {
    let line: DayLine
    let act: TaskDo
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if line.items.isEmpty && line.gaps.isEmpty { QuietLine("That's the day. Nothing else is planned.") }
            ForEach(line.rows) { r in
                HStack(alignment: .top, spacing: 8) {
                    Text(DayLine.clock(r.start)).font(look.font(.caption, .medium)).monospacedDigit().foregroundStyle(look.soft)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width: 58, alignment: .trailing).padding(.top, 8)
                    switch r {
                    case .item(let i): LineBlock(item: i, live: i.start <= line.now, act: act)
                    case .gap(let g): GapBlock(gap: g, fits: line.anytime, act: act)
                    }
                }
            }
        }
    }
}

private struct LineBlock: View {
    let item: LineItem
    let live: Bool
    let act: TaskDo
    @Environment(\.designLook) private var look

    var body: some View {
        switch item.kind {
        case .task(let t):
            face.modifier(TaskTouch(task: t, act: act)).draggable(t.id.uuidString)
                .overlay(alignment: .topTrailing) { DateButton(task: t, tint: look.kind(item.color).text).padding(.trailing, 6) }
        case .routine(let r): Button { RoutineLaunch.shared.start(r.id); Haptics.tap() } label: { face }.buttonStyle(.plain).modifier(RoutineLongPress(routine: r))
        case .event(let e): Button { AppRouter.shared.tab = .calendar; Haptics.tap() } label: { face }.buttonStyle(.plain).modifier(EventHold(entry: e)).accessibilityHint("Opens your calendar")
        }
    }

    private var face: some View {
        let c = look.kind(item.color)
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(c.solid).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(look.font(.body, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(second).font(look.font(.footnote)).lineLimit(2).opacity(0.9)
            }
            Spacer(minLength: 0)
            if case .task = item.kind { Color.clear.frame(width: 28, height: 1) }
            else if !look.noIcon { Image(systemName: item.icon).font(.body.weight(.semibold)).accessibilityHidden(true) }
        }
        .foregroundStyle(c.text)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: CGFloat(DayMath.height(minutes: item.minutes)), alignment: .topLeading)
        .background(c.pale, in: .rect(cornerRadius: 18))
        .overlay { if live { RoundedRectangle(cornerRadius: 18).strokeBorder(c.solid, lineWidth: 2) } }
        .contentShape(Rectangle())
    }

    private var second: String {
        let m = live ? "On now, \(DayMath.length(item.minutes))" : DayMath.length(item.minutes)
        guard let n = item.note, !n.isEmpty else { return m }
        return "\(m). \(n)"
    }
}

/// Free time: a dashed block. Drop a task on it, or tap + for the ones that fit.
private struct GapBlock: View {
    let gap: DaySpan
    let fits: [TaskItem]
    let act: TaskDo
    @Environment(\.designLook) private var look
    @State private var over = false

    var body: some View {
        let room = gap.end - gap.start
        HStack {
            Text(DayLine.gapText(gap)).font(look.font(.subheadline)).foregroundStyle(look.soft)
            Spacer()
            Menu { GapMenu(gap: gap, fits: fits, act: act) } label: {
                Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(look.ink).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Put something at \(DayLine.clock(gap.start))")
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(maxWidth: .infinity, minHeight: CGFloat(min(88, DayMath.height(minutes: room / 2))))
        .background(over ? look.pale : .clear, in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(over ? look.accent : look.line, style: StrokeStyle(lineWidth: 1.4, dash: [6, 5])))
        .contentShape(Rectangle())
        .contextMenu { GapMenu(gap: gap, fits: fits, act: act) } preview: {
            Text(DayLine.gapText(gap)).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                .padding(18).frame(width: 320, alignment: .leading).background(DS.Palette.elevated)
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let t = act.find(ids) else { return false }
            act.place(t, at: gap.start)
            return true
        } isTargeted: { over = $0 }
    }
}

// MARK: - Time left

/// The whole card answers a hold, unless you gave holding a job of its own.
private struct HoldAnywhere: ViewModifier {
    let task: TaskItem
    let act: TaskDo
    @Environment(\.designLook) private var look
    func body(content: Content) -> some View { if look.hold == "menu" { content.modifier(TaskHold(task: task, act: act)) } else { content } }
}
/// The sentence is about the meeting you're in, or the task to do.
private struct SentenceHold: ViewModifier {
    let line: DayLine
    let task: TaskItem?
    let act: TaskDo
    func body(content: Content) -> some View {
        if let c = line.current { content.modifier(LineHold(item: c, act: act)) } else if let task { content.modifier(TaskHold(task: task, act: act)) } else { content }
    }
}

/// "40 minutes until Team sync", on a page that empties as the time goes.
struct CountdownBlock: View {
    let line: DayLine
    @Environment(\.designLook) private var look
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 96

    private var target: (minutes: Int, words: String) {
        if let c = line.current { return (max(0, c.start + c.minutes - line.now), "left in \(c.title)") }
        if let n = line.next { return (n.start - line.now, "until \(n.title)") }
        return line.bed > line.now ? (line.bed - line.now, "until bed") : (0, "Time for bed")
    }

    var body: some View {
        let t = target
        let big = DayMath.big(t.minutes)
        VStack(alignment: .leading, spacing: 0) {
            if t.minutes > 0 {
                Text(big.number).font(.system(size: min(size, 150), weight: .bold, design: look.face)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(look.still ? .identity : .numericText(countsDown: true))
                Text("\(big.unit) \(t.words)").font(look.font(.title2, .semibold)).lineLimit(2)
            } else {
                Text(t.words).font(look.font(.largeTitle, .bold))
            }
        }
        .foregroundStyle(look.ink)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .bottomLeading)
        .background {
            GeometryReader { g in
                ZStack(alignment: .bottom) {
                    look.pale
                    look.fill.frame(height: g.size.height * CGFloat(DayMath.fill(left: Double(t.minutes), whole: 120)))
                }
            }
        }
        .clipShape(.rect(cornerRadius: 28))
        .animation(look.still ? nil : .easeInOut(duration: 0.8), value: t.minutes)
        .modifier(LineHold(item: line.current ?? line.next, act: nil))
        .accessibilityElement(children: .combine)
    }
}

private struct FitsBlock: View {
    let line: DayLine
    let act: TaskDo
    @Environment(\.designLook) private var look

    private var room: Int { max(0, (line.next?.start ?? line.bed) - line.now) }

    var body: some View {
        let list = line.anytime.filter { ADHDCoach.calibratedMinutes($0) <= room }
        VStack(alignment: .leading, spacing: 10) {
            if line.current != nil { QuietLine("You're in \(line.current?.title ?? "something"). This can wait until it's over.") }
            if list.isEmpty {
                QuietLine(line.anytime.isEmpty ? "Nothing waiting. The time is yours." : "Nothing open fits in \(DayMath.length(room)). A breather, then.")
            } else {
                DesignList(tasks: list, act: act, limit: 4, bars: true)
                if !look.noStart, let first = list.first { DesignButton(title: "Start the first", icon: "play.fill", strong: true) { act.start(first) } }
            }
        }
    }
}

private struct AfterBlock: View {
    let day: HomeDay
    let line: DayLine
    let evening: Bool
    let act: TaskDo
    @Environment(\.designLook) private var look

    var body: some View {
        let later = Array(line.items.filter { $0.start > line.now }.dropFirst())
        VStack(alignment: .leading, spacing: 4) {
            ForEach(later.prefix(look.count ?? 6)) { i in LineText(item: i, act: act) }
            if evening { TomorrowLines() }
            if later.isEmpty && !evening { QuietLine("Nothing after that.") }
        }
    }
}

/// One thing on today's line as a single row: time, a mark for what it is, title.
private struct LineText: View {
    let item: LineItem
    let act: TaskDo
    @Environment(\.designLook) private var look

    var body: some View {
        HStack(spacing: 10) {
            if case .task(let t) = item.kind {
                DoneCircle(task: t, act: act)
                words.modifier(TaskTouch(task: t, act: act))
            } else {
                RoundedRectangle(cornerRadius: 2).fill(look.kind(item.color).solid).frame(width: 4, height: 30).padding(.horizontal, 16)
                if case .routine(let r) = item.kind {
                    Button { RoutineLaunch.shared.start(r.id) } label: { words }.buttonStyle(.plain).modifier(RoutineLongPress(routine: r))
                } else { words.modifier(LineHold(item: item, act: act)) }
            }
        }
        .frame(minHeight: 46)
    }
    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.title).font(look.font(.body)).foregroundStyle(look.ink).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            Text(DayLine.clock(item.start)).font(look.font(.footnote)).monospacedDigit().foregroundStyle(look.soft)
        }
        .contentShape(Rectangle())
    }
}

/// Tomorrow's first few events.
private struct TomorrowLines: View {
    @Environment(\.designLook) private var look
    @State private var lines: [Line] = []
    struct Line: Identifiable { let id: String; let title: String; let time: String; let event: EKEvent }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tomorrow").font(look.font(.subheadline, .semibold)).foregroundStyle(look.soft).padding(.top, 6)
            if lines.isEmpty { QuietLine("Nothing on the calendar.") }
            ForEach(lines) { l in
                HStack {
                    Text(l.title).font(look.font(.body)).foregroundStyle(look.ink).lineLimit(1)
                    Spacer()
                    Text(l.time).font(look.font(.footnote)).monospacedDigit().foregroundStyle(look.soft)
                }
                .frame(minHeight: 36).contentShape(Rectangle())
                .modifier(CalendarEventHold(event: l.event))
            }
        }
        .task {
            guard CalendarService.shared.hasCalendarAccess else { return }
            let from = TaskDo.tomorrowDate
            let to = Calendar.current.date(byAdding: .day, value: 1, to: from) ?? from
            let events = CalendarService.shared.events(from: from, to: to).filter { !$0.isAllDay && CalendarRoles.shows($0) }
                .sorted { $0.startDate < $1.startDate }
            lines = events.prefix(3).map { e in
                Line(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "Event", time: e.startDate.formatted(date: .omitted, time: .shortened), event: e)
            }
        }
    }
}

// MARK: - Plain words

private struct SentenceBlock: View {
    let day: HomeDay
    let line: DayLine
    let task: TaskItem?
    let evening: Bool
    let act: TaskDo
    @Environment(\.designLook) private var look
    @State private var choosing = false

    private var left: [TaskItem] { day.waypoints.compactMap(\.task) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(words).font(look.font(.largeTitle, .semibold)).foregroundStyle(look.ink).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .modifier(SentenceHold(line: line, task: evening ? nil : task, act: act))
            if evening { night } else if let task { morning(task) }
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $choosing) { MoveSheet(tasks: left, act: act) }
    }

    private var words: String {
        if evening {
            let did = day.doneToday == 0 ? "Today is nearly over." : "You did \(DayMath.word(day.doneToday).lowercased()) \(day.doneToday == 1 ? "thing" : "things")."
            if left.isEmpty { return "\(did) Nothing is left over." }
            return "\(did) \(DayMath.word(left.count)) can wait for tomorrow."
        }
        if let c = line.current { return "You're in \(c.title) until \(DayLine.clock(c.start + c.minutes))." }
        guard let task else { return day.doneToday > 0 ? "That's everything for today." : "Nothing needs you right now." }
        guard let n = line.next, n.start - line.now <= 240, n.title != task.title else { return DayMath.sentence(task.title) }
        return DayMath.sentence(task.title, tail: "before \(n.title) at \(DayLine.clock(n.start))")
    }

    private func morning(_ t: TaskItem) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { choices(t) }
            VStack(alignment: .leading, spacing: 8) { choices(t) }
        }
    }
    @ViewBuilder private func choices(_ t: TaskItem) -> some View {
        if !look.noStart { DesignButton(title: "Start", strong: true) { act.start(t) } }
        DesignButton(title: "Done") { act.done(t) }
        DesignButton(title: "Something else") { act.later(t) }
    }
    @ViewBuilder private var night: some View {
        if !left.isEmpty {
            HStack(spacing: 8) {
                DesignButton(title: left.count == 1 ? "Move it" : left.count == 2 ? "Move both" : "Move them all", strong: true) { act.allTomorrow(left) }
                DesignButton(title: "Choose") { choosing = true }
            }
        }
    }
}

/// Pick which of today's leftovers go to tomorrow.
private struct MoveSheet: View {
    let tasks: [TaskItem]
    let act: TaskDo
    @State private var picked: Set<UUID> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(tasks) { t in
                Button { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } } label: {
                    HStack {
                        Image(systemName: picked.contains(t.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(DS.Palette.accent)
                        Text(t.title).foregroundStyle(DS.Palette.ink)
                    }
                }
                .accessibilityAddTraits(picked.contains(t.id) ? .isSelected : [])
            }
            .navigationTitle("What can wait?").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tomorrow") { act.allTomorrow(tasks.filter { picked.contains($0.id) }); dismiss() }.disabled(picked.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct RestBlock: View {
    let line: DayLine
    let skip: UUID?
    let act: TaskDo
    @Environment(\.designLook) private var look

    var body: some View {
        let timed = line.items.filter { i in
            if case .task(let t) = i.kind { return t.id != skip }
            return true
        }
        let loose = line.anytime.filter { $0.id != skip }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(timed) { i in LineText(item: i, act: act) }
            if !loose.isEmpty { DesignList(tasks: loose, act: act, carded: false) }
            if timed.isEmpty && loose.isEmpty { QuietLine("Nothing else today.") }
        }
    }
}

// MARK: - Shared

/// Water, medicine and Tide. Tap water to add a glass; tap medicine to mark a dose taken.
private struct CareBlock: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.designLook) private var look
    @Query(filter: #Predicate<Medication> { $0.isActive }) private var meds: [Medication]
    @State private var water = 0
    @State private var due: [Dose] = []
    struct Dose: Identifiable { let med: Medication; let slot: Int; var id: String { "\(med.id)-\(slot)" } }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chips }
            VStack(alignment: .leading, spacing: 8) { chips }
        }
        .onAppear { load() }
        .onChange(of: meds.count) { _, _ in load() }
    }

    @ViewBuilder private var chips: some View {
        Button { Drinks.addWater(ml: Drinks.usesOunces ? 237 : 250); water = Drinks.waterToday } label: {
            chip("drop", "\(Drinks.format(water)) of \(Drinks.format(Drinks.goal))", .event)
        }
        .buttonStyle(.plain).accessibilityLabel("Water, \(Drinks.format(water)) of \(Drinks.format(Drinks.goal)). Adds a glass.")
        .contextMenu { WaterMenu { water = Drinks.waterToday } }
        if !meds.isEmpty {
            Menu {
                ForEach(due) { d in
                    Button("\(d.med.name), \(MedEngine.timeLabel(d.slot)): taken") { MedEngine.take(d.med, slot: d.slot, ctx: ctx); load() }
                }
                Button { AppRouter.shared.openTool = ToolRoute(id: "meds") } label: { Label("All medicine", systemImage: "pills") }
            } label: {
                chip("pills", due.isEmpty ? "Meds done" : "Meds, \(due.count) to take", .rest)
            }
            .buttonStyle(.plain)
        }
        if let tide = BodyEngine.shared.today?.tide {
            NavigationLink { LazyView(BodyView()) } label: { chip("water.waves", "Tide \(tide)", .personal) }.buttonStyle(.plain)
                .contextMenu { EnergyMenu() }
        }
    }

    private func chip(_ icon: String, _ text: String, _ k: DayKind) -> some View {
        let c = look.kind(k)
        return HStack(spacing: 6) {
            if !look.noIcon { Image(systemName: icon) }
            Text(text).lineLimit(1)
        }
        .font(look.font(.footnote, .semibold)).foregroundStyle(c.text)
        .padding(.horizontal, 13).frame(minHeight: 44).background(c.pale, in: Capsule())
    }

    /// Doses due by now (or within the hour) that aren't ticked off.
    private func load() {
        water = Drinks.waterToday
        let doses = RecentData.doses(ctx, since: Calendar.current.startOfDay(for: Date()))
        let now = DayLine.minute(Date())
        due = meds.filter { !$0.asNeeded }.flatMap { m in
            m.times.sorted().filter { $0 <= now + 60 && MedEngine.taken(m, slot: $0, doses: doses) == nil }.map { Dose(med: m, slot: $0) }
        }
    }
}

struct DoneBlock: View {
    let tasks: [TaskItem]
    let act: TaskDo
    @Environment(\.designLook) private var look
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tasks.isEmpty { QuietLine("Nothing yet.") }
            ForEach(tasks.prefix(look.count ?? 5)) { t in
                HStack(spacing: 6) {
                    Button { act.undone(t) } label: {
                        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(look.kind(.personal).solid).frame(width: 36, height: 44)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Mark \(t.title) not done")
                    Text(t.title).font(look.font(.body)).strikethrough().foregroundStyle(look.soft).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .contentShape(Rectangle())
                .contextMenu { DoneMenu(task: t, act: act) }
            }
        }
    }
}

/// The cards you chose for Today before. Folded, and only built once you open them.
private struct CardsBlock: View {
    let cards: AnyView
    @AppStorage("design.cards.open") private var open = false
    @Environment(\.designLook) private var look
    @Environment(\.blockMenu) private var menu
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { withAnimation(DS.spring) { open.toggle() } } label: {
                HStack {
                    Text("Your cards").font(look.font(.body, .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0))
                }
                .foregroundStyle(look.ink).padding(.horizontal, 14).frame(minHeight: 48)
                .background(look.card, in: .rect(cornerRadius: 16)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(open ? "Folds them away" : "Shows them")
            .modifier(HeadingHold(menu: menu))
            if open { cards }
        }
    }
}
