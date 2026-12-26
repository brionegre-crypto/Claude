import SwiftUI
import SwiftData

// The Home board's own blocks.

// MARK: - Now

/// The running timer, the meeting you're in, or the one task to start.
struct BoardNow: View {
    let day: HomeDay?
    let act: TaskDo
    let height: CGFloat
    let ink: Color
    @State private var focus = ShutdownManager.shared
    @Query private var timed: [TaskItem]

    init(day: HomeDay?, act: TaskDo, height: CGFloat, ink: Color) {
        self.day = day
        self.act = act
        self.height = height
        self.ink = ink
        let id = ShutdownManager.shared.active?.taskId ?? UUID()
        _timed = Query(filter: #Predicate<TaskItem> { $0.id == id })
    }

    private var roomy: Bool { height > 170 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let s = focus.active { running(s) } else if let day { idle(day) }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 22).padding(.vertical, roomy ? 20 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func words(_ small: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if height > 110 { Text(small).font(.callout) }
            Text(title).font(.system(size: roomy ? 36 : 24, weight: .bold)).lineLimit(roomy ? 2 : 1).minimumScaleFactor(0.5)
            if height > 140, !detail.isEmpty { Text(detail).font(.body).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func running(_ s: FocusSession) -> some View {
        let task = timed.first(where: { $0.id == s.taskId })
        let locked = focus.level == .locked
        return VStack(alignment: .leading, spacing: 4) {
            Button { AppRouter.shared.showFocus = true } label: {
                words(focus.pausedAt == nil ? "Now" : "Paused", task?.title ?? "Focus", next(task))
            }
            .buttonStyle(.plain).help("Open the timer")
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                TimelineView(.periodic(from: Date(), by: 10)) { t in
                    big(Int((focus.secondsLeft(at: t.date) / 60).rounded(.up)), "min left")
                }
                Spacer(minLength: 0)
                if !locked {
                    pill(focus.pausedAt == nil ? "Pause" : "Carry on", focus.pausedAt == nil ? "pause.fill" : "play.fill") {
                        if focus.pausedAt == nil { focus.pause() } else { focus.resume(task: task?.title) }
                    }
                    pill("Done", "checkmark") { finish(s, task) }
                }
            }
        }
    }

    @ViewBuilder private func idle(_ day: HomeDay) -> some View {
        let line = DayLine(day)
        if let c = line.current {
            Button { AppRouter.shared.tab = .calendar } label: { words("Now, until \(DayLine.clock(c.start + c.minutes))", c.title, c.note ?? "") }.buttonStyle(.plain)
            Spacer(minLength: 0)
            big(max(0, c.start + c.minutes - DayLine.minute(Date())), "min left")
        } else if let t = NowPick.task(day, line) {
            Button { act.open(t) } label: { words("Next up", t.title, next(t)) }.buttonStyle(.plain)
                .contextMenu { TaskMenu(task: t, act: act) }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                big(ADHDCoach.minutes(t), "min")
                Spacer(minLength: 0)
                pill("Later", nil) { act.later(t) }
                pill("Done", "checkmark") { act.done(t) }
                pill("Start", "play.fill") { act.start(t) }
            }
        } else if let n = line.next {
            words("Free until \(DayLine.clock(n.start))", "Nothing to start", "Then \(n.title)")
        } else {
            words("Now", "Nothing left today", "")
        }
    }

    private func next(_ t: TaskItem?) -> String {
        t?.microSteps.first(where: { !$0.done }).map { "Next step: \($0.text)" } ?? ""
    }
    private func big(_ n: Int, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n)").font(.system(size: roomy ? 50 : 30, weight: .bold)).monospacedDigit().contentTransition(.numericText())
            Text(unit).font(.callout)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
    }
    private func pill(_ title: String, _ icon: String?, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.callout.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(minHeight: 36)
            .background(ink.opacity(0.18), in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func finish(_ s: FocusSession, _ t: TaskItem?) {
        if let t { ADHDCoach.recordActual(t, minutes: Int((focus.pausedAt ?? Date()).timeIntervalSince(s.startedAt) / 60)) }
        focus.end(early: false)
        if let t { act.done(t) } else { try? act.ctx.save(); Haptics.milestone() }
    }
}

// MARK: - Your day

/// Today to scale: events, timed tasks and routines, what's free, and now. Drop a task anywhere to give it a time.
struct BoardDay: View {
    let day: HomeDay?
    let act: TaskDo
    let height: CGFloat
    @State private var past: [LineItem] = []
    @State private var over = false

    private let left: CGFloat = 52

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let day {
                let line = DayLine(day)
                let free = line.gaps.reduce(0) { $0 + $1.end - $1.start }
                BoardHead(title: "Your day", detail: free > 0 ? "\(DayMath.length(free)) free" : "") { AppRouter.shared.tab = .calendar }
                if !day.allDay.isEmpty {
                    Text(day.allDay.joined(separator: ", ")).font(.footnote).foregroundStyle(DS.Palette.inkSoft).lineLimit(1).padding(.horizontal, 16).padding(.bottom, 4)
                }
                chart(line)
                    .onChange(of: day.now, initial: true) { loadPast(day.now) }
            } else { BoardHead(title: "Your day") }
        }
    }

    /// Events already over today, kept faint so the morning doesn't vanish.
    private func loadPast(_ now: Date) {
        let today = Calendar.current.startOfDay(for: now)
        past = CalendarService.shared.todaysEvents().filter { !$0.isAllDay && $0.endDate <= now && $0.startDate >= today && CalendarRoles.shows($0) }.map { e in
            let start = DayLine.minute(e.startDate)
            let entry = HomeDay.Entry(id: "p:" + (e.eventIdentifier ?? UUID().uuidString), time: e.startDate, title: e.title ?? "Event", task: nil, place: nil)
            return LineItem(id: entry.id, title: entry.title, start: start, minutes: max(5, Int(e.endDate.timeIntervalSince(e.startDate) / 60)), kind: .event(entry))
        }
    }

    private func chart(_ line: DayLine) -> some View {
        let items = past + line.items
        let spans = items.map { DaySpan(id: $0.id, start: $0.start, end: $0.start + max(20, $0.minutes)) }
        let hours = BoardMath.hours(spans, now: line.now, bed: line.bed)
        let count = hours.upperBound - hours.lowerBound
        let per = max(50, (height - 70) / CGFloat(max(1, count)))
        let lanes = BoardMath.lanes(spans)
        return ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(hours), id: \.self) { h in hourLine(h).frame(height: h == hours.upperBound ? 15 : per, alignment: .top).id(h) }
                }
                .padding(.top, 1).padding(.trailing, 6)
                .overlay { GeometryReader { g in
                    let wide = max(40, g.size.width - left - 14)
                    ZStack(alignment: .topLeading) {
                        ForEach(line.gaps.filter { $0.end - $0.start >= 25 }, id: \.id) { gapBox in
                            gapView(gapBox, line).frame(width: wide, height: tall(gapBox.end - gapBox.start, per)).offset(x: left, y: y(gapBox.start, hours, per) + 1)
                        }
                        ForEach(items) { i in
                            let lane = lanes[i.id] ?? BoardMath.Lane(lane: 0, of: 1)
                            let w = wide / CGFloat(max(1, lane.of))
                            block(i, now: line.now, room: tall(i.minutes, per))
                                .frame(width: max(20, w - 2), height: tall(i.minutes, per))
                                .offset(x: left + w * CGFloat(lane.lane), y: y(i.start, hours, per) + 1)
                        }
                        nowLine.frame(width: wide + 8).offset(x: left - 5, y: y(line.now, hours, per) - 5)
                    }
                } }
                .background(over ? DS.Palette.accent.opacity(0.07) : .clear)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { ids, spot in
                    guard let t = act.find(ids) else { return false }
                    act.place(t, at: BoardMath.minute(at: Double(spot.y), top: 8, perHour: Double(per), from: hours.lowerBound))
                    return true
                } isTargeted: { over = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { reader.scrollTo(max(hours.lowerBound, line.now / 60 - 1), anchor: .top) }
        }
    }

    private func y(_ minute: Int, _ hours: ClosedRange<Int>, _ per: CGFloat) -> CGFloat { 8 + CGFloat(minute - hours.lowerBound * 60) / 60 * per }
    private func tall(_ minutes: Int, _ per: CGFloat) -> CGFloat { max(20, CGFloat(minutes) / 60 * per - 3) }

    private func hourLine(_ h: Int) -> some View {
        HStack(spacing: 6) {
            Text(Self.hour(h)).font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(1).minimumScaleFactor(0.7).frame(width: left - 10, alignment: .trailing)
            Rectangle().fill(DS.Palette.ink.opacity(0.08)).frame(height: 1)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
    private static func hour(_ h: Int) -> String {
        let d = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(h % 24) * 3600)
        return d.formatted(.dateTime.hour())
    }
    private var nowLine: some View {
        HStack(spacing: 0) {
            Circle().fill(DS.Palette.ink).frame(width: 10, height: 10)
            Rectangle().fill(DS.Palette.ink).frame(height: 2)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func gapView(_ g: DaySpan, _ line: DayLine) -> some View {
        let room = g.end - g.start
        let fits = line.anytime.filter { ADHDCoach.minutes($0) <= room }.prefix(8)
        return Menu {
            if fits.isEmpty { Text("No open task fits here") }
            ForEach(Array(fits)) { t in Button("\(t.title), \(DayMath.length(ADHDCoach.minutes(t)))") { act.place(t, at: g.start) } }
            Button("New…", systemImage: "plus") { AppRouter.shared.showCapture = true }
        } label: {
            Text(DayLine.gapText(g)).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DS.Palette.ink.opacity(0.18), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Free at \(DayLine.clock(g.start)). Put something here")
    }

    @ViewBuilder private func block(_ i: LineItem, now: Int, room: CGFloat) -> some View {
        let face = label(i, over: i.start + i.minutes <= now, room: room)
        switch i.kind {
        case .task(let t): Button { act.open(t) } label: { face }.buttonStyle(.plain).contextMenu { TaskMenu(task: t, act: act) }.draggable(t.id.uuidString)
        case .routine(let r): Button { RoutineLaunch.shared.start(r.id) } label: { face }.buttonStyle(.plain)
        case .event: Button { AppRouter.shared.tab = .calendar } label: { face }.buttonStyle(.plain)
        }
    }
    private func label(_ i: LineItem, over: Bool, room: CGFloat) -> some View {
        let c = BoardInk.day(i.color)
        return VStack(alignment: .leading, spacing: 1) {
            Text(i.title).font(.callout.weight(.semibold)).lineLimit(room > 76 ? 2 : 1)
            if room > 40, let n = i.note, !n.isEmpty { Text(n).font(.caption).lineLimit(1) }
        }
        .foregroundStyle(over ? DS.Palette.inkSoft : BoardInk.on(c))
        .padding(.horizontal, 10).padding(.vertical, room > 30 ? 5 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: room > 30 ? .topLeading : .leading)
        .background(over ? AnyShapeStyle(DS.Palette.ink.opacity(0.08)) : AnyShapeStyle(BoardInk.strong(c)), in: .rect(cornerRadius: 9))
        .contentShape(Rectangle())
        .help("\(i.title), \(DayLine.clock(i.start)), \(DayMath.length(i.minutes))")
        .accessibilityLabel("\(i.title), \(DayLine.clock(i.start)), \(DayMath.length(i.minutes))")
    }
}

// MARK: - Tasks

/// Your top 3, then today's tasks, then what you've finished. Drag one onto your day.
struct BoardTasks: View {
    let day: HomeDay?
    let act: TaskDo
    @State private var top3 = KitTop3Day(day: Kit.dayKey(), items: [], done: [])
    @State private var picking = false
    @State private var new = ""

    var body: some View {
        let list = day?.waypoints.compactMap(\.task) ?? []
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Tasks", detail: list.isEmpty ? "" : "\(list.count) today") { AppRouter.shared.tab = .tasks }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    topRows
                    ForEach(list) { t in row(t) }
                    if list.isEmpty { BoardQuiet("Nothing due today.") }
                    ForEach(day?.doneTasks ?? []) { t in doneRow(t) }
                }
                .padding(.horizontal, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(DS.Palette.inkSoft)
                TextField("Add a task for today", text: $new).textFieldStyle(.plain).onSubmit(add)
            }
            .font(.callout).padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onAppear(perform: loadTop3)
        .onChange(of: day?.now) { loadTop3() }
        .sheet(isPresented: $picking, onDismiss: loadTop3) { NavigationStack { KitTop3View() } }
    }

    @ViewBuilder private var topRows: some View {
        let picked = top3.items.enumerated().filter { !$0.element.isEmpty }
        HStack {
            Text("Top 3").font(.footnote.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            Spacer()
            Button(picked.isEmpty ? "Pick them" : "Change") { picking = true }.font(.footnote).buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
        }
        .padding(.vertical, 4)
        ForEach(picked, id: \.offset) { i, text in
            let done = top3.done[safe: i] == true
            Button { toggle(i) } label: {
                HStack(spacing: 10) {
                    box(done)
                    Text(text).font(.body.weight(.semibold)).strikethrough(done).foregroundStyle(done ? DS.Palette.inkSoft : DS.Palette.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(done ? "Done" : "Not done")
        }
        Text("Today").font(.footnote.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).padding(.top, 10).padding(.bottom, 2)
    }

    private func box(_ done: Bool) -> some View {
        Image(systemName: done ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(done ? DS.Palette.calm : DS.Palette.inkSoft)
    }

    private func row(_ t: TaskItem) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { act.done(t) } label: { box(false) }.buttonStyle(.plain).accessibilityLabel("Mark \(t.title) done")
                Button { act.open(t) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).font(.body).foregroundStyle(DS.Palette.ink).lineLimit(1)
                        Text(under(t)).font(.caption).foregroundStyle(late(t) ? Nautical.chartRed : DS.Palette.inkSoft).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 6)
            Rectangle().fill(DS.Palette.ink.opacity(0.07)).frame(height: 1)
        }
        .contextMenu { TaskMenu(task: t, act: act) }
        .draggable(t.id.uuidString)
    }
    private func late(_ t: TaskItem) -> Bool { t.dueDate.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false }
    private func under(_ t: TaskItem) -> String {
        let m = DayMath.length(ADHDCoach.minutes(t))
        if late(t), let d = t.dueDate { return "From \(d.formatted(.dateTime.weekday(.wide).month().day())), \(m)" }
        if t.hasDueTime, let d = t.dueDate { return "\(d.formatted(date: .omitted, time: .shortened)), \(m)" }
        return t.listName == "Inbox" ? m : "\(t.listName), \(m)"
    }
    private func doneRow(_ t: TaskItem) -> some View {
        Button { act.undone(t) } label: {
            HStack(spacing: 10) {
                box(true)
                Text(t.title).strikethrough().foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(t.title), done. Press to undo")
    }

    private func add() {
        let title = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let t = QuickAdd.create(title, in: act.ctx)
        if t.dueDate == nil { t.dueDate = Calendar.current.startOfDay(for: Date()); t.updatedAt = Date() }
        try? act.ctx.save()
        new = ""
        Haptics.capture()
    }
    private func loadTop3() {
        top3 = Kit.load(KitTop3.key, as: KitTop3Day.self).first { $0.day == Kit.dayKey() } ?? KitTop3Day(day: Kit.dayKey(), items: [], done: [])
    }
    private func toggle(_ i: Int) {
        while top3.done.count <= i { top3.done.append(false) }
        top3.done[i].toggle()
        var all = Kit.load(KitTop3.key, as: KitTop3Day.self).filter { $0.day != top3.day }
        all.append(top3)
        Kit.save(all, KitTop3.key)
        Haptics.tap()
    }
}

// MARK: - Needs a reply

struct BoardReplies: View {
    @Environment(\.macOpenTab) private var openTab
    @Query private var emails: [EmailMessage]
    @Query private var accounts: [MailAccount]
    @State private var list: [EmailMessage] = []

    init() {
        let since = Date().addingTimeInterval(-8 * 86_400)
        _emails = Query(filter: #Predicate<EmailMessage> { !$0.isArchived && $0.receivedAt > since }, sort: \EmailMessage.receivedAt, order: .reverse)
    }

    private var key: String { "\(MailRevision.shared.value)|\(emails.count)|\(emails.first?.id ?? "")|\(accounts.count)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Needs a reply", detail: list.isEmpty ? "" : "\(list.count)") { AppRouter.shared.tab = .inbox }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if list.isEmpty { BoardQuiet("Nobody is waiting on you.") }
                    ForEach(list.prefix(40)) { e in row(e) }
                }
                .padding(.horizontal, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .task(id: key) { find() }
    }

    private func find() {
        let mine = Set(accounts.map { $0.address.lowercased() })
        list = emails.filter { MailNoise.needsYou($0, myAddresses: mine) }.sorted { ($0.priorityScore, $0.receivedAt) > ($1.priorityScore, $1.receivedAt) }
    }

    private func row(_ e: EmailMessage) -> some View {
        Button { openTab?(.email(e.id)) } label: {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    Text(initials(e)).font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                        .frame(width: 34, height: 34).background(InboxMail.color(e.from).opacity(0.22), in: Circle()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(InboxMail.name(e)).font(.callout.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(when(e.receivedAt)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Text(e.subject.isEmpty ? "(No subject)" : e.subject).font(.callout).lineLimit(1)
                    }
                }
                .foregroundStyle(DS.Palette.ink).padding(.vertical, 9)
                Rectangle().fill(DS.Palette.ink.opacity(0.07)).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open", systemImage: "envelope.open") { openTab?(.email(e.id)) }
            Button("Done", systemImage: "checkmark") { done(e) }
            Button(e.isPinned ? "Unpin" : "Pin", systemImage: "pin") { e.isPinned.toggle() }
        }
    }
    private func initials(_ e: EmailMessage) -> String {
        InboxMail.name(e).split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
    private func when(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        return Calendar.current.isDateInYesterday(d) ? "Yesterday" : d.formatted(.dateTime.weekday(.abbreviated))
    }
    private func done(_ e: EmailMessage) {
        let read = e.isRead
        withAnimation(DS.spring) { e.isArchived = true; e.isRead = true; list.removeAll { $0.id == e.id } }
        Haptics.success()
        let id = e.providerMessageId
        guard let a = accounts.first(where: { $0.id == e.accountId }) else { return }
        let p = MailProviderFactory.make(for: a)
        UndoCenter.shared.offer("Done", undo: { withAnimation { e.isArchived = false; e.isRead = read }; find() },
                                commit: { Task { try? await p.archive(id); try? await p.markRead(id, read: true) } })
    }
}

// MARK: - Body and water

struct BoardBody: View {
    let tall: Bool
    @State private var engine = BodyEngine.shared
    @AppStorage(BodyNow.sharedKey) private var arrived = Data()       // redraws when your iPhone's numbers come in
    @State private var width: CGFloat = 300

    var body: some View {
        let _ = (arrived, engine.days.count)
        let s = BodyScores.today() ?? BodyScores.fromYourIPhone()
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Body", detail: s?.tide.map { word($0) } ?? "", open: open)
            if let s {
                let ring = min(92, max(48, (width - 70) / 3))
                HStack(spacing: 0) {
                    ScoreRing(title: "Tide", value: s.tide, max: 100, color: BodyStyle.tide, size: ring).frame(maxWidth: .infinity)
                    ScoreRing(title: "Swell", value: s.swell, max: 100, color: BodyStyle.swell, size: ring).frame(maxWidth: .infinity)
                    ScoreRing(title: "Anchor", value: s.anchor, max: 100, color: BodyStyle.anchor, size: ring).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 8).frame(maxHeight: .infinity)
                if tall {
                    VStack(spacing: 0) {
                        if let m = s.asleepMinutes, m > 0 { fact("Slept", DayMath.length(m)) }
                        if let v = BodyNow.current()?.more.vitals.first { fact(v.name, v.value) }
                        if let b = s.bedtime { fact("Bed by", b.formatted(date: .omitted, time: .shortened)) }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            } else {
                BoardQuiet("Your scores show here once Keel has opened on your iPhone today.").padding(.horizontal, 16)
                Button("Open Body", action: open).buttonStyle(.bordered).padding(.horizontal, 16)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    private func open() { AppRouter.shared.tab = TabBarConfig.value("tool:body") }
    private func word(_ t: Int) -> String { t >= 67 ? "Ready for a big day" : t >= 34 ? "Steady" : "Take it easy" }
    private func fact(_ name: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(DS.Palette.ink.opacity(0.07)).frame(height: 1)
            HStack { Text(name); Spacer(); Text(value).fontWeight(.semibold).monospacedDigit() }.font(.callout).foregroundStyle(DS.Palette.ink).padding(.vertical, 6)
        }
    }
}

struct BoardWater: View {
    let tall: Bool
    @State private var tick = 0
    @State private var opened = false

    var body: some View {
        let _ = tick
        let total = Drinks.waterToday, goal = max(1, Drinks.goal), sizes = Drinks.waterSizes
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Water", detail: "of \(Drinks.format(goal))") { opened = true }
            VStack(alignment: .leading, spacing: 7) {
                Text(Drinks.format(total)).font(.system(size: tall ? 30 : 22, weight: .bold)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(DS.Palette.ink)
                ProgressView(value: min(1, Double(total) / Double(goal))).tint(BoardInk.strong(.blue))
                if tall {
                    HStack(spacing: 8) {
                        if let s = sizes.first { Button("+ \(s.label)") { Drinks.addWater(ml: s.ml) }.buttonStyle(.borderedProminent) }
                        Menu("More") {
                            ForEach(1..<max(1, sizes.count), id: \.self) { i in Button(sizes[i].label) { Drinks.addWater(ml: sizes[i].ml) } }
                            ForEach(Drinks.presets.filter { $0.kind != "water" }, id: \.kind) { p in Button(p.label, systemImage: p.icon) { Drinks.add(p) } }
                            if !Drinks.today.isEmpty { Button("Undo the last one", systemImage: "arrow.uturn.backward") { Drinks.undoLast() } }
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.callout.weight(.semibold)).tint(BoardInk.strong(.blue)).lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .onReceive(NotificationCenter.default.publisher(for: WaterHealth.changed)) { _ in withAnimation(.snappy) { tick += 1 } }
        .navigationDestination(isPresented: $opened) { WaterView() }
    }
}

// MARK: - Notes

struct BoardJot: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.macOpenTab) private var openTab
    @State private var text = ""
    @State private var lines: [String] = []
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Jot something") { openTab?(.note(DailyNote.today(ctx).id)) }
            VStack(alignment: .leading, spacing: 6) {
                TextField("Return adds it to today's note", text: $text).textFieldStyle(.plain).font(.body).focused($typing).onSubmit(add)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                            Text(l).font(.callout).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
        }
        .foregroundStyle(DS.Palette.ink)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .task(id: MailRevision.shared.notes) { load() }
    }

    private func add() {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        let n = DailyNote.today(ctx)
        n.blocks.append(NoteBlock(kind: .text, text: line))
        n.updatedAt = Date()
        try? ctx.save()
        text = ""
        typing = true
        load()
        Haptics.tap()
    }
    /// The lines you've written today, newest first.
    private func load() {
        let t = DailyNote.title()
        guard let n = try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == t })).first else { lines = []; return }
        lines = n.blocks.filter { $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(12).reversed().map { RichText.plain($0.text) }
    }
}

struct BoardMeetings: View {
    @Environment(\.macOpenTab) private var openTab
    @Query private var notes: [Note]

    init() {
        let start = Calendar.current.startOfDay(for: Date())
        _notes = Query(filter: #Predicate<Note> { $0.folder == "Meetings" && $0.updatedAt >= start }, sort: \Note.updatedAt, order: .reverse)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Today's meetings", detail: notes.isEmpty ? "" : "\(notes.count)")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if notes.isEmpty { BoardQuiet("Meetings you record today show here.") }
                    ForEach(notes) { n in
                        Button { openTab?(.note(n.id)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(n.title.isEmpty ? "Meeting" : n.title).font(.callout.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                                if let s = n.aiSummary, !s.isEmpty { Text(s).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(3).multilineTextAlignment(.leading) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct BoardPages: View {
    @Environment(\.macOpenTab) private var openTab
    @Query private var notes: [Note]

    init() {
        var d = FetchDescriptor<Note>(predicate: #Predicate { !$0.isTemplate }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        d.fetchLimit = 12
        _notes = Query(d)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BoardHead(title: "Recent pages") { AppRouter.shared.tab = .notes }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if notes.isEmpty { BoardQuiet("No pages yet.") }
                    ForEach(notes) { n in MacPageRow(note: n, open: { openTab?(.note($0.id)) }, depth: 0, tree: false).padding(.vertical, 6) }
                }
                .padding(.horizontal, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
