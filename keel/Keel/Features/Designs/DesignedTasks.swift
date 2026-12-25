import SwiftUI
import SwiftData

/// Tasks in Clear day, Time left or Plain words.
struct DesignedTasks: View {
    let design: KeelDesign
    let slice: TasksSlice
    let act: TaskDo

    /// Everything you could do now: today's first, then the ones with no day.
    private var pool: [TaskItem] { slice.today + slice.loose }
    private func quick(_ t: TaskItem) -> Bool { ADHDCoach.minutes(t) <= 10 }
    private var three: [TaskItem] {
        let today = Array(slice.today.prefix(3))
        return today.isEmpty ? Array(slice.loose.prefix(3)) : today
    }
    private var whenTime: [TaskItem] {
        let top = Set(three.map(\.id))
        return pool.filter { !top.contains($0.id) }
    }

    var body: some View {
        DesignCanvas(page: .tasks, design: design, heading: heading, summary: summary, isEmpty: { empty($0) }) { b in block(b) }
    }

    private var heading: String {
        switch design {
        case .clearDay: "Tasks"
        case .timeLeft: "Tasks"
        case .plainWords: Date().formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
    }
    private var summary: String {
        guard design != .plainWords else { return "" }
        if pool.isEmpty && slice.overdue.isEmpty { return "Nothing waiting." }
        return design == .clearDay ? "Drag one onto your day" : "\(slice.today.count) for today, \(slice.doneToday.count) done"
    }

    private func empty(_ b: DesignBlock) -> Bool {
        switch b {
        case .quick: pool.allSatisfy { !quick($0) }
        case .sitDown: pool.allSatisfy { quick($0) }
        case .earlier: slice.overdue.isEmpty
        case .whenTime: whenTime.isEmpty
        case .upcoming: slice.upcoming.isEmpty
        case .waiting: slice.waiting.isEmpty
        case .someday: slice.someday.isEmpty
        case .finished: slice.doneToday.isEmpty
        default: false
        }
    }

    @ViewBuilder private func block(_ b: DesignBlock) -> some View {
        switch b {
        case .quick: DesignList(tasks: pool.filter { quick($0) }, act: act)
        case .sitDown: DesignList(tasks: pool.filter { !quick($0) }, act: act)
        case .earlier: EarlierBlock(tasks: slice.overdue, act: act, asks: design == .plainWords)
        case .haveTime: HaveTimeBlock(tasks: pool, act: act)
        case .three: ThreeBlock(tasks: three, more: whenTime.count + slice.overdue.count, act: act)
        case .whenTime: DesignList(tasks: whenTime, act: act, limit: 5)
        case .upcoming: DesignList(tasks: slice.upcoming, act: act, limit: 5)
        case .waiting: DesignList(tasks: slice.waiting, act: act, limit: 4)
        case .someday: DesignList(tasks: slice.someday, act: act, limit: 4)
        case .finished: DoneBlock(tasks: slice.doneToday, act: act)
        default: EmptyView()
        }
    }
}

/// Left from earlier days. No count of how late, no red: three easy answers each.
private struct EarlierBlock: View {
    let tasks: [TaskItem]
    let act: TaskDo
    let asks: Bool
    @Environment(\.designLook) private var look
    @State private var all = false

    var body: some View {
        let n = look.count ?? 3
        VStack(alignment: .leading, spacing: 10) {
            if asks && !tasks.isEmpty { Text("Still want to do \(tasks.count == 1 ? "this" : "these")?").font(look.font(.title3, .semibold)).foregroundStyle(look.ink) }
            ForEach(all ? tasks : Array(tasks.prefix(n))) { t in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        DoneCircle(task: t, act: act)
                        Text(t.title).font(look.font(.body, .medium)).foregroundStyle(look.ink).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .modifier(TaskTouch(task: t, act: act))
                    }
                    HStack(spacing: 8) {
                        answer("Today", strong: true) { act.today(t) }
                        answer("Weekend", strong: false) { act.weekend(t) }
                        answer("Let it go", strong: false) { act.letGo(t) }
                    }
                    .padding(.leading, 38)
                }
                .padding(10)
                .background(look.card, in: .rect(cornerRadius: 18))
                .draggable(t.id.uuidString)
            }
            if tasks.count > n {
                HStack {
                    Button(all ? "Show fewer" : "Show \(tasks.count - n) more") { withAnimation(DS.spring) { all.toggle() } }
                    Spacer()
                    Button("Move all to tomorrow") { act.allTomorrow(tasks) }
                }
                .font(look.font(.footnote, .semibold)).foregroundStyle(look.soft).buttonStyle(.plain).frame(minHeight: 44)
            }
        }
    }

    private func answer(_ t: String, strong: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(look.font(.footnote, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(strong ? look.onAccent : look.ink)
                .padding(.horizontal, 12).frame(minHeight: 38)
                .background(strong ? look.accent : look.ink.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// "I have 40 min": what fits, longest bars longest, and what doesn't.
private struct HaveTimeBlock: View {
    let tasks: [TaskItem]
    let act: TaskDo
    @AppStorage("design.havetime") private var minutes = 40
    @Environment(\.designLook) private var look
    @State private var splitting: UUID?

    private var limit: Int { minutes == 0 ? Int.max : minutes }

    var body: some View {
        let fits = tasks.filter { ADHDCoach.calibratedMinutes($0) <= limit }
        let long = tasks.filter { ADHDCoach.calibratedMinutes($0) > limit }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(minutes == 0 ? "I have all the time I need" : "I have \(minutes) min").font(look.font(.largeTitle, .bold)).foregroundStyle(look.ink)
                    .contentTransition(look.still ? .identity : .numericText())
                HStack(spacing: 6) { ForEach([5, 15, 40, 60, 0], id: \.self) { m in chip(m) } }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.fill, in: .rect(cornerRadius: 26))
            if fits.isEmpty { QuietLine(tasks.isEmpty ? "Nothing waiting. The time is yours." : "Nothing is that short. Split one below, or take a breather.") }
            DesignList(tasks: fits, act: act, limit: 8, bars: true)
            row(fits)
            if !long.isEmpty {
                Text("Too long for now").font(look.font(.subheadline, .semibold)).foregroundStyle(look.soft)
                ForEach(long.prefix(4)) { t in longRow(t) }
            }
        }
    }

    private func chip(_ m: Int) -> some View {
        Button { withAnimation(look.still ? nil : DS.spring) { minutes = m }; Haptics.tap() } label: {
            Text(m == 0 ? "Any" : "\(m)").font(look.font(.subheadline, .semibold)).monospacedDigit()
                .foregroundStyle(minutes == m ? look.onAccent : look.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(minutes == m ? look.accent : look.ink.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m == 0 ? "Any length" : "\(m) minutes")
        .accessibilityAddTraits(minutes == m ? .isSelected : [])
    }

    @ViewBuilder private func row(_ fits: [TaskItem]) -> some View {
        let n = DayMath.inARow(fits.map { ADHDCoach.calibratedMinutes($0) }, within: limit)
        if let first = fits.first, !look.noStart {
            VStack(alignment: .leading, spacing: 6) {
                DesignButton(title: n > 1 ? "Start with the first" : "Start it", icon: "play.fill", strong: true) { act.start(first) }
                if n > 1 && minutes > 0 {
                    Text("You can do the first \(DayMath.word(n).lowercased()) in a row.").font(look.font(.footnote)).foregroundStyle(look.soft)
                }
            }
        }
    }

    private func longRow(_ t: TaskItem) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(look.font(.body)).foregroundStyle(look.ink).lineLimit(2)
                Text(t.microSteps.isEmpty ? DayMath.length(ADHDCoach.minutes(t)) : "\(DayMath.length(ADHDCoach.minutes(t))), in \(t.microSteps.count) steps")
                    .font(look.font(.footnote)).foregroundStyle(look.soft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(TaskTouch(task: t, act: act))
            if t.microSteps.isEmpty {
                DesignButton(title: splitting == t.id ? "Splitting…" : "Split it") { Task { await split(t) } }.disabled(splitting != nil)
            } else {
                DesignButton(title: "First step") { act.start(t) }
            }
        }
        .frame(minHeight: 48)
    }

    private func split(_ t: TaskItem) async {
        splitting = t.id
        let steps = await AIRouter.shared.breakDown(t.title, minutesAvailable: ADHDCoach.minutes(t))
        splitting = nil
        guard !steps.isEmpty else { UndoCenter.shared.notify("Couldn't split it just now"); return }
        t.microSteps = steps
        t.updatedAt = Date()
        try? act.ctx.save()
        act.changed()
        UndoCenter.shared.offer("Split into \(steps.count) steps", undo: { t.microSteps = []; t.updatedAt = Date(); try? act.ctx.save(); act.changed() })
    }
}

/// "Three things matter today. The rest can wait."
private struct ThreeBlock: View {
    let tasks: [TaskItem]
    let more: Int
    let act: TaskDo
    @Environment(\.designLook) private var look

    private var words: String {
        if tasks.isEmpty { return more == 0 ? "Nothing needs doing." : "Nothing is set for today." }
        let start = tasks.count == 1 ? "One thing matters today." : "\(DayMath.word(tasks.count)) things matter today."
        return more > 0 ? "\(start) The rest can wait." : start
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(words).font(look.font(.largeTitle, .semibold)).foregroundStyle(look.ink).multilineTextAlignment(.leading)
            DesignList(tasks: tasks, act: act, limit: 3)
        }
    }
}

// MARK: - The day strip (Clear day)

/// Your free time today, pinned under the list. Drag a task onto a piece of it.
struct DayStrip: View {
    let tasks: [TaskItem]
    let key: String
    let act: TaskDo
    @AppStorage("design.strip.show") private var show = true
    @Environment(\.colorScheme) private var scheme
    @State private var line: DayLine?
    @State private var over: String?

    var body: some View {
        let look = DesignLook(.clearDay, dark: scheme == .dark)
        VStack(spacing: 0) {                     // a stack, not a Group: an empty Group never loads the day
            if show, let line, !line.rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Today").font(look.font(.footnote, .semibold)).foregroundStyle(look.soft)
                        Spacer()
                        Button { withAnimation(DS.spring) { show = false } } label: { Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).frame(width: 44, height: 26) }
                            .buttonStyle(.plain).foregroundStyle(look.soft).accessibilityLabel("Hide your day")
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) { ForEach(line.rows) { r in piece(r, look) } }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(look.card)
                .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.7) }
            } else if !show {
                Button { withAnimation(DS.spring) { show = true } } label: {
                    Label("Show your day", systemImage: "chevron.up").font(look.font(.footnote, .semibold)).foregroundStyle(look.soft)
                        .frame(maxWidth: .infinity, minHeight: 36).background(look.card)
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: key) { line = DayLine(HomeDay(tasks: tasks, doneToday: 0)) }
    }

    @ViewBuilder private func piece(_ r: DayLine.Row, _ look: DesignLook) -> some View {
        switch r {
        case .item(let i):
            let c = look.kind(i.color)
            label(DayLine.clock(i.start), i.title, look).foregroundStyle(c.text)
                .background(c.pale, in: .rect(cornerRadius: 12))
        case .gap(let g):
            label(DayLine.clock(g.start), DayMath.length(g.end - g.start) + " free", look).foregroundStyle(look.ink)
                .background(over == g.id ? look.pale : .clear, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(over == g.id ? look.accent : look.line, style: StrokeStyle(lineWidth: 1.4, dash: [5, 4])))
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { ids, _ in
                    guard let t = act.find(ids) else { return false }
                    act.place(t, at: g.start)
                    return true
                } isTargeted: { on in over = on ? g.id : nil }
        }
    }
    private func label(_ time: String, _ title: String, _ look: DesignLook) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(time).font(look.font(.caption2)).monospacedDigit().opacity(0.85)
            Text(title).font(look.font(.footnote, .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 11).frame(minWidth: 74, maxWidth: 150, minHeight: 48, alignment: .leading)
    }
}
