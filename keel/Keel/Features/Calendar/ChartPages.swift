import SwiftUI
import SwiftData
import EventKit

// MARK: - Clear week

/// A day in blocks with its free time between. Days follow one another as you scroll.
struct ClearDay: View {
    let day: ChartDay
    let showFree: Bool
    let actions: ChartActions
    @Environment(\.designLook) private var look
    @State private var earlier = false

    private enum Row: Identifiable {
        case item(ChartItem), gap(DaySpan)
        var id: String { switch self { case .item(let i): i.id; case .gap(let g): g.id } }
        var start: Int { switch self { case .item(let i): i.start; case .gap(let g): g.start } }
    }

    var body: some View {
        let rows = self.rows
        let gone = day.items.count - day.ahead.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Button { actions.openDay(day.date) } label: { Text(day.name).font(look.font(.title3, .bold)).foregroundStyle(look.ink) }.buttonStyle(.plain)
                Text(day.short).font(look.font(.subheadline)).foregroundStyle(look.soft)
                Spacer()
                if gone > 0 {
                    Button(earlier ? "Hide earlier" : "\(gone) earlier") { withAnimation(DS.spring) { earlier.toggle() } }.font(look.font(.footnote, .semibold)).foregroundStyle(look.soft)
                } else if !day.past, day.free > 0 { Text(DayMath.length(day.free) + " free").font(look.font(.footnote)).foregroundStyle(look.soft) }
            }
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isHeader)
            ChartAllDay(day: day, actions: actions)
            ForEach(rows) { r in
                HStack(alignment: .top, spacing: 8) {
                    let live = isLive(r)
                    Text(live ? "Now" : DayLine.clock(r.start)).font(look.font(.caption, live ? .bold : .medium)).monospacedDigit()
                        .foregroundStyle(live ? look.accent : look.soft).lineLimit(1).minimumScaleFactor(0.7).frame(width: 58, alignment: .trailing).padding(.top, 10)
                    switch r {
                    case .item(let i): block(i, live)
                    case .gap(let g): ClearGap(day: day, gap: g, actions: actions)
                    }
                }
            }
            if !day.anytime.isEmpty {
                Text("Any time").font(look.font(.footnote, .semibold)).foregroundStyle(look.soft).padding(.top, 4).padding(.leading, 66)
                DesignList(tasks: day.anytime, act: actions.act).padding(.leading, 58)
            }
            if rows.isEmpty && day.anytime.isEmpty { QuietLine(day.past ? "Nothing was planned." : "Nothing planned.").padding(.leading, 66) }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: day.date, at: nil) }
    }

    private var rows: [Row] {
        var out: [Row] = (earlier ? day.items : day.ahead).map { Row.item($0) }
        if showFree { out += day.gaps.map { Row.gap($0) } }
        return out.sorted { $0.start < $1.start }
    }
    private func isLive(_ r: Row) -> Bool {
        guard let now = day.now, case .item(let i) = r else { return false }
        return i.start <= now && i.end > now
    }

    private func block(_ i: ChartItem, _ live: Bool) -> some View {
        let strong = live && i.task != nil
        let c = i.colors(look)
        return HStack(alignment: .top, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: i.icon).font(.footnote.weight(.semibold)).foregroundStyle(strong ? look.accent : .white)
                    .frame(width: 32, height: 32).background(strong ? look.onAccent : c.solid, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.title).font(look.font(.body, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    Text([DayMath.length(i.minutes), i.note].compactMap { $0 }.joined(separator: ". ")).font(look.font(.footnote)).lineLimit(1).opacity(0.9)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .modifier(ChartTouch(item: i, actions: actions))
            if strong, let t = i.task {
                Button { actions.act.start(t) } label: {
                    Label("Start", systemImage: "play.fill").font(look.font(.subheadline, .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(minHeight: 40).background(look.onAccent, in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            } else if let t = i.task {
                Button { actions.act.done(t) } label: { Image(systemName: "circle").font(.title3).foregroundStyle(c.solid).frame(width: 40, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Done with \(i.title)")
            }
        }
        .foregroundStyle(strong ? look.onAccent : c.text)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: CGFloat(min(120, DayMath.height(minutes: i.minutes) - 4)), alignment: .topLeading)
        .background(strong ? look.accent : c.pale, in: .rect(cornerRadius: 16))
        .overlay { if live && !strong { RoundedRectangle(cornerRadius: 16).strokeBorder(c.solid, lineWidth: 2) } }
    }
}

private struct ClearGap: View {
    let day: ChartDay
    let gap: DaySpan
    let actions: ChartActions
    @Environment(\.designLook) private var look
    @State private var over = false
    var body: some View {
        Button { actions.fill(FillGap(start: day.date(at: gap.start), end: day.date(at: gap.end))); Haptics.tap() } label: {
            HStack {
                Text(DayMath.length(gap.end - gap.start) + " free").font(look.font(.subheadline)).foregroundStyle(look.soft)
                Spacer()
                Image(systemName: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(look.ink)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44)
            .background(over ? look.pale : .clear, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(over ? look.accent : look.line, style: StrokeStyle(lineWidth: 1.4, dash: [6, 5])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button { actions.new(day.date(at: gap.start)) } label: { Label("New event here", systemImage: "calendar.badge.plus") } }
        .accessibilityHint("Shows tasks that fit")
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: day.date, at: gap.start) } isTargeted: { over = $0 }
    }
}

// MARK: - Time left

struct TimeLeftWeek: View {
    let days: [ChartDay]
    let prefs: ChartPrefs
    let actions: ChartActions
    @Environment(\.designLook) private var look

    var body: some View {
        let shown = prefs.hidePast == true ? days.filter { !$0.past } : days
        let w = ChartMath.window(from: prefs.start, to: prefs.end, spans: shown.flatMap { $0.items.map(\.span) })
        VStack(alignment: .leading, spacing: 12) {
            if days.contains(where: { !$0.past }) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Free this week").font(look.font(.subheadline)).foregroundStyle(look.soft)
                    Text(DayMath.length(days.reduce(0) { $0 + $1.free } / 15 * 15)).font(.system(size: 54, weight: .heavy, design: look.face)).tracking(-2)
                        .foregroundStyle(look.ink).lineLimit(1).minimumScaleFactor(0.5)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 14) { key("Free", look.fill); key("Taken", look.accent) }
            ForEach(shown) { d in TimeLeftRow(day: d, from: w.from, to: w.to, actions: actions) }
        }
    }
    private func key(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 4).fill(c).frame(width: 14, height: 14); Text(t).font(look.font(.footnote)).foregroundStyle(look.soft) }
    }
}

private struct TimeLeftRow: View {
    let day: ChartDay
    let from: Int
    let to: Int
    let actions: ChartActions
    @Environment(\.designLook) private var look
    @State private var over = false

    var body: some View {
        let today = day.now != nil
        Button { withAnimation(DS.spring) { actions.openDay(day.date) }; Haptics.tap() } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(day.name).font(look.font(.body, today ? .bold : .semibold))
                    if let a = day.allDay.first { Text(a.title ?? "").font(look.font(.footnote)).foregroundStyle(look.soft).lineLimit(1) }
                    Spacer()
                    if !day.past { Text(day.free > 0 ? DayMath.length(day.free) : "Full").font(look.font(.title3, .bold)).monospacedDigit() }
                }
                GeometryReader { g in
                    let w = g.size.width, all = CGFloat(to - from)
                    ZStack(alignment: .leading) {
                        look.fill
                        if let n = day.now, n > from { look.pale.frame(width: min(w, CGFloat(n - from) / all * w)) }
                        ForEach(day.ahead) { i in
                            Rectangle().fill(look.accent).overlay { Rectangle().strokeBorder(look.page, lineWidth: 1) }
                                .frame(width: max(4, CGFloat(min(to, i.end) - max(from, i.start)) / all * w)).offset(x: CGFloat(max(from, i.start) - from) / all * w)
                        }
                    }
                }
                .frame(height: today ? 38 : 24).clipShape(.rect(cornerRadius: 9))
                .overlay { if over { RoundedRectangle(cornerRadius: 9).strokeBorder(look.accent, lineWidth: 2) } }
            }
            .foregroundStyle(look.ink).opacity(day.past ? 0.45 : 1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(day.name), \(day.past ? "past" : DayMath.length(day.free) + " free"), \(day.items.count) planned").accessibilityAddTraits(.isButton)
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: day.date, at: nil) } isTargeted: { over = $0 }
    }
}

struct TimeLeftDay: View {
    let day: ChartDay
    let prefs: ChartPrefs
    let waiting: [TaskItem]
    let actions: ChartActions
    @Environment(\.designLook) private var look

    var body: some View {
        let parts = self.parts
        VStack(alignment: .leading, spacing: 8) {
            top
            ChartAllDay(day: day, actions: actions)
            ForEach(parts) { p in
                if let i = p.item { taken(i) }
                if let g = p.gap { FreePiece(day: day, gap: g, fits: fits(g), actions: actions) }
            }
            if !day.anytime.isEmpty {
                Text("Any time").font(look.font(.footnote, .semibold)).foregroundStyle(look.soft).padding(.top, 6)
                DesignList(tasks: day.anytime, act: actions.act)
            }
            if parts.isEmpty && day.anytime.isEmpty { QuietLine("Nothing here.") }
        }
    }

    private struct Part: Identifiable {
        let id: String, start: Int
        var item: ChartItem?
        var gap: DaySpan?
    }
    private var parts: [Part] {
        var out = day.ahead.map { Part(id: $0.id, start: $0.start, item: $0) }
        if prefs.hideFree != true { out += day.gaps.map { Part(id: $0.id, start: $0.start, gap: $0) } }
        return out.sorted { $0.start < $1.start }
    }

    /// Two things that fit, a different two for each piece where there are enough.
    private func fits(_ g: DaySpan) -> [TaskItem] {
        let list = waiting.filter { ADHDCoach.minutes($0) <= g.end - g.start }
        let n = day.gaps.firstIndex(of: g) ?? 0
        let rest = Array(list.dropFirst(n * 2).prefix(2))
        return rest.isEmpty ? Array(list.prefix(2)) : rest
    }

    @ViewBuilder private var top: some View {
        let now = day.now ?? 0
        let on = day.now == nil ? nil : day.items.first(where: { $0.start <= now && $0.end > now })
        let next = day.now == nil ? nil : day.items.first(where: { $0.start > now })
        if let on { big("Left of \(on.title)", on.end - now) }
        else if let next { big("Until \(next.title)", next.start - now) }
        else if !day.past { big("Free", day.free) }
    }
    private func big(_ label: String, _ m: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(look.font(.subheadline)).foregroundStyle(look.soft).lineLimit(1)
            Text(DayMath.length(m)).font(.system(size: 54, weight: .heavy, design: look.face)).tracking(-2).foregroundStyle(look.ink).lineLimit(1).minimumScaleFactor(0.5)
        }
        .accessibilityElement(children: .combine)
    }
    private func taken(_ i: ChartItem) -> some View {
        HStack {
            Text(i.title).font(look.font(.subheadline, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
            Spacer()
            Text(DayLine.clock(i.start)).font(look.font(.subheadline)).monospacedDigit().opacity(0.8)
        }
        .foregroundStyle(look.onAccent).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44)
        .background(look.accent, in: .rect(cornerRadius: 14)).contentShape(Rectangle())
        .modifier(ChartTouch(item: i, actions: actions))
    }
}

private struct FreePiece: View {
    let day: ChartDay
    let gap: DaySpan
    let fits: [TaskItem]
    let actions: ChartActions
    @Environment(\.designLook) private var look
    @State private var over = false

    var body: some View {
        let m = gap.end - gap.start
        VStack(alignment: .leading, spacing: 8) {
            Button { actions.fill(FillGap(start: day.date(at: gap.start), end: day.date(at: gap.end))) } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(DayMath.length(m)).font(look.font(.title2, .bold))
                    Spacer()
                    Text("\(DayLine.clock(gap.start)) to \(DayLine.clock(gap.end))").font(look.font(.footnote)).monospacedDigit().opacity(0.8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Shows everything that fits")
            ForEach(fits) { t in
                Button { actions.act.place(t, at: gap.start, on: day.date) } label: {
                    HStack {
                        Text(t.title).font(look.font(.subheadline, .semibold)).lineLimit(1)
                        Spacer()
                        Text(DayMath.length(ADHDCoach.minutes(t))).font(look.font(.footnote)).foregroundStyle(look.soft)
                        Image(systemName: "plus").font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 12).frame(minHeight: 44).background(look.page, in: .rect(cornerRadius: 12)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint("Puts it at \(DayLine.clock(gap.start))")
            }
        }
        .foregroundStyle(look.ink).padding(14)
        .frame(maxWidth: .infinity, minHeight: CGFloat(min(200, 56 + m / 2)), alignment: .top)
        .background(look.fill, in: .rect(cornerRadius: 20))
        .overlay { if over { RoundedRectangle(cornerRadius: 20).strokeBorder(look.accent, lineWidth: 2.5) } }
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: day.date, at: gap.start) } isTargeted: { over = $0 }
    }
}

// MARK: - Plain words

/// A sentence whose underlined parts open what they name.
private struct WordsText: View {
    let parts: [ChartWords.Part]
    let items: [ChartItem]
    let style: Font.TextStyle
    let actions: ChartActions
    @Environment(\.designLook) private var look

    var body: some View {
        Text(text).font(look.font(style)).foregroundStyle(look.ink).tint(look.ink).lineSpacing(2)
            .environment(\.openURL, OpenURLAction { url in
                if let n = Int(url.absoluteString.replacingOccurrences(of: "keelchart:", with: "")), items.indices.contains(n) { actions.open(items[n]) }
                return .handled
            })
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var text: AttributedString {
        var out = AttributedString()
        for p in parts {
            var a = AttributedString(p.text)
            if let n = p.item {
                a.link = URL(string: "keelchart:\(n)")
                a.foregroundColor = look.ink
                a.underlineStyle = Text.LineStyle(pattern: .solid, color: look.accent.opacity(0.6))
            }
            out += a
        }
        return out
    }
}

struct PlainWeek: View {
    let days: [ChartDay]
    let prefs: ChartPrefs
    let actions: ChartActions
    @Environment(\.designLook) private var look

    var body: some View {
        let shown = days.filter { !$0.past || (prefs.hidePast != true && days.allSatisfy(\.past)) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { d in
                VStack(alignment: .leading, spacing: 4) {
                    Button { actions.openDay(d.date) } label: {
                        HStack {
                            Text("\(d.name), \(d.short)").font(look.font(.subheadline)).foregroundStyle(look.soft)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(look.soft)
                        }
                        .frame(minHeight: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityHint("Opens the day")
                    if let now = d.now { WordsText(parts: ChartWords.today(d.things, now: now, clock: { DayLine.clock($0) }), items: d.items, style: .title, actions: actions) }
                    else { WordsText(parts: ChartWords.day(d.things, gaps: d.gaps, clock: { DayLine.clock($0) }), items: d.items, style: .title3, actions: actions) }
                    PlainExtras(day: d)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: d.date, at: nil) }
                if d.id != shown.last?.id { Rectangle().fill(look.line).frame(height: 1) }
            }
        }
    }
}

/// All-day events and tasks for any time, said under the day.
private struct PlainExtras: View {
    let day: ChartDay
    @Environment(\.designLook) private var look
    var body: some View {
        let all = day.allDay.compactMap(\.title)
        let n = day.anytime.count
        if !all.isEmpty || n > 0 {
            Text(((all.isEmpty ? [] : ["All day: " + all.joined(separator: ", ") + "."]) + (n == 0 ? [] : ["\(DayMath.word(n)) \(n == 1 ? "task" : "tasks") for any time."])).joined(separator: " "))
                .font(look.font(.subheadline)).foregroundStyle(look.soft)
        }
    }
}

struct PlainDay: View {
    let day: ChartDay
    let days: [ChartDay]
    let prefs: ChartPrefs
    let actions: ChartActions
    @Environment(\.designLook) private var look
    @State private var left: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let now = day.now { WordsText(parts: ChartWords.today(day.things, now: now, clock: { DayLine.clock($0) }), items: day.items, style: .title, actions: actions) }
            else { Text(ChartWords.heading(count: day.items.count, load: day.load, gaps: day.gaps)).font(look.font(.title)).foregroundStyle(look.ink) }
            ChartAllDay(day: day, actions: actions)
            if let m = suggestion { card(m.0, m.1) }
            VStack(spacing: 0) {
                ForEach(day.items) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(DayLine.clock(i.start)).font(look.font(.subheadline)).monospacedDigit().foregroundStyle(look.soft).lineLimit(1).minimumScaleFactor(0.7).frame(width: 66, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(i.title).font(look.font(.title3)).foregroundStyle(look.ink).multilineTextAlignment(.leading)
                            Text([i.task == nil ? "until \(DayLine.clock(i.end))" : "a task, \(DayMath.length(i.minutes))", i.note].compactMap { $0 }.joined(separator: ". ")).font(look.font(.footnote)).foregroundStyle(look.soft)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9).opacity((day.now ?? 0) >= i.end ? 0.5 : 1).contentShape(Rectangle())
                    .modifier(ChartTouch(item: i, actions: actions))
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
                }
            }
            if !day.anytime.isEmpty {
                Text("For any time").font(look.font(.subheadline)).foregroundStyle(look.soft)
                DesignList(tasks: day.anytime, act: actions.act)
            }
        }
    }

    /// A full day with a task on it, and a lighter day soon.
    private var suggestion: (TaskItem, ChartDay)? {
        guard prefs.hideTips != true, !day.past, day.load >= 0.5, let t = day.anytime.last ?? day.items.last(where: { $0.task != nil && $0.start > (day.now ?? -1) })?.task,
              !left.contains(t.id.uuidString) else { return nil }
        let soon = days.filter { $0.date > day.date }.prefix(4)
        guard let to = soon.min(by: { $0.load < $1.load }), to.load < 0.35 else { return nil }
        return (t, to)
    }
    private func card(_ t: TaskItem, _ to: ChartDay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(day.name) is already full. Move “\(t.title)” to \(to.date.formatted(.dateTime.weekday(.wide)))?").font(look.font(.body)).foregroundStyle(look.ink)
            HStack {
                DesignButton(title: "Move it", strong: true) { _ = actions.drop([t.id.uuidString], on: to.date, at: nil) }
                DesignButton(title: "Leave it") { withAnimation(DS.spring) { _ = left.insert(t.id.uuidString) } }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(look.pale, in: .rect(cornerRadius: 14))
    }
}

// MARK: - Month map

/// Free to full, and how tall the days are. Stays at the top over the months.
struct ChartMonthTop: View {
    let week: [ChartDay]
    @AppStorage("calendar.design.monthopen") private var tall = false
    @Environment(\.designLook) private var look
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text("Free")
                ForEach(0..<5, id: \.self) { n in RoundedRectangle(cornerRadius: 4).fill(ChartMonth.shade(n, look)).frame(width: 18, height: 14) }
                Text("Full")
                Spacer()
                Button { withAnimation(DS.spring) { tall.toggle() }; Haptics.tap() } label: { Label(tall ? "Shorter" : "Taller", systemImage: tall ? "chevron.up" : "chevron.down").frame(minHeight: 36) }
                    .font(look.font(.footnote, .semibold))
            }
            .font(look.font(.footnote))
            HStack(spacing: 5) { ForEach(week) { d in Text(d.date.formatted(.dateTime.weekday(.narrow))).font(look.font(.caption)).frame(maxWidth: .infinity).accessibilityHidden(true) } }
        }
        .foregroundStyle(look.soft)
    }
}

/// One month, with the day you picked under it. The months before and after are a scroll away.
struct ChartMonth: View {
    let days: [ChartDay]                  // the month's own
    let nextWeek: [ChartDay]              // next week, if it starts in this month
    let picked: Date?                     // the day whose plan is open under it
    let prefs: ChartPrefs
    let go: (Date) -> Void
    let actions: ChartActions
    @AppStorage("calendar.design.monthopen") private var tall = false
    @Environment(\.designLook) private var look
    @State private var over: Date?
    private let cal = Calendar.current

    var body: some View {
        let first = days.first?.date ?? Date()
        let blanks = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        VStack(alignment: .leading, spacing: 12) {
            Text(first.formatted(cal.isDate(first, equalTo: Date(), toGranularity: .year) ? .dateTime.month(.wide) : .dateTime.month(.wide).year()))
                .font(look.font(.title3, .bold)).foregroundStyle(look.ink).accessibilityAddTraits(.isHeader)
            // Not lazy: a month is small, and knowing its height keeps the scrolling steady.
            Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(0..<((blanks + days.count + 6) / 7), id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { col in
                            let n = row * 7 + col - blanks
                            if days.indices.contains(n) { cell(days[n]) } else { Color.clear.frame(height: tall ? 80 : 46).accessibilityHidden(true) }
                        }
                    }
                }
            }
            if prefs.hideTips != true, let h = heavy { Label(h, systemImage: "scalemass").font(look.font(.subheadline)).foregroundStyle(look.ink).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(look.pale, in: .rect(cornerRadius: 14)) }
            if let picked, let d = days.first(where: { cal.isDate($0.date, inSameDayAs: picked) }) {
                ClearDay(day: d, showFree: prefs.hideFree != true, actions: actions).id(d.date.timeIntervalSince1970)
                    .padding(14).background(look.card, in: .rect(cornerRadius: 22))
            }
        }
    }

    static func shade(_ n: Int, _ look: DesignLook) -> Color { look.page.mix(with: look.accent, by: [0.07, 0.2, 0.4, 0.68, 1][n]) }
    private func shade(_ n: Int) -> Color { Self.shade(n, look) }

    private func cell(_ d: ChartDay) -> some View {
        let n = ChartMath.level(d.load), on = picked.map { cal.isDate(d.date, inSameDayAs: $0) } ?? false, strong = n >= 3
        return Button { withAnimation(DS.spring) { go(d.date) }; Haptics.tap() } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Text(d.date.formatted(.dateTime.day())).font(look.font(.subheadline, on || d.now != nil ? .heavy : .semibold))
                    Spacer(minLength: 0)
                    if d.now != nil { Circle().fill(strong ? look.onAccent : look.accent).frame(width: 6, height: 6) }
                }
                if tall { ForEach(Array((d.allDay.compactMap(\.title) + d.items.map(\.title)).prefix(3).enumerated()), id: \.offset) { _, t in Text(t).font(.system(size: 10, weight: .semibold, design: look.face)).lineLimit(1) } }
                Spacer(minLength: 0)
            }
            .foregroundStyle(strong ? look.onAccent : look.ink)
            .padding(6).frame(maxWidth: .infinity).frame(height: tall ? 80 : 46)
            .background(shade(n), in: .rect(cornerRadius: 12))
            .overlay { if on || over == d.date { RoundedRectangle(cornerRadius: 13).strokeBorder(look.ink, lineWidth: 2.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { actions.openDay(d.date) } label: { Label("Open the day", systemImage: "arrow.up.right") }
            Button { actions.new(d.date(at: 9 * 60)) } label: { Label("New event", systemImage: "calendar.badge.plus") }
        }
        .accessibilityLabel("\(d.date.formatted(.dateTime.weekday(.wide).day().month())), \(d.items.count + d.allDay.count) planned, \(["free", "light", "some", "busy", "full"][n])")
        .accessibilityAddTraits(on ? .isSelected : [])
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: d.date, at: nil) } isTargeted: { t in over = t ? d.date : (over == d.date ? nil : over) }
    }

    /// Next week, when two or more of its days are busy.
    private var heavy: String? {
        let busy = nextWeek.filter { ChartMath.level($0.load) >= 3 }
        guard busy.count >= 2, let a = nextWeek.first?.date, let b = nextWeek.last?.date else { return nil }
        return "Next week (\((a..<b).formatted(.interval.month(.abbreviated).day()))) looks heavy: " + busy.map { $0.date.formatted(.dateTime.weekday(.wide)) }.formatted(.list(type: .and)) + "."
    }
}

// MARK: - Day ring

/// The whole day as a ring, midnight at the bottom, going clockwise.
struct DayRing: View {
    let day: ChartDay
    let width: CGFloat
    let sleep: Bool
    @Environment(\.designLook) private var look

    var body: some View {
        ZStack {
            Circle().stroke(look.pale, lineWidth: width)
            if sleep { ForEach(Array(asleep.enumerated()), id: \.offset) { _, s in arc(s.0, s.1, look.fill) } }
            ForEach(day.items) { i in
                arc(i.start, max(i.end, i.start + 12), day.past || (day.now ?? 0) >= i.end ? look.soft.opacity(0.45) : i.colors(look).solid)
            }
            if let n = day.now { arc(max(0, n - 3), min(1440, n + 3), look.accent, extra: 12) }
        }
        .padding(width / 2 + 6)
        .accessibilityHidden(true)
    }
    private func arc(_ a: Int, _ b: Int, _ c: Color, extra: CGFloat = 0) -> some View {
        Circle().trim(from: CGFloat(a) / 1440, to: CGFloat(b) / 1440).stroke(c, style: StrokeStyle(lineWidth: width + extra, lineCap: .butt)).rotationEffect(.degrees(90))
    }
    /// From your bedtime for as long as you need, across midnight.
    private var asleep: [(Int, Int)] {
        let bed = DayLine.bedtime, up = bed + Int(BodyPrefs.sleepNeed * 60)
        if up <= 1440 { return [(bed, up)] }
        return bed >= 1440 ? [(bed - 1440, up - 1440)] : [(bed, 1440), (0, up - 1440)]
    }
}

struct RingDay: View {
    let day: ChartDay
    let prefs: ChartPrefs
    let actions: ChartActions
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(spacing: 14) {
            ChartAllDay(day: day, actions: actions)
            GeometryReader { g in
                let s = min(g.size.width, g.size.height), w = s * 0.12
                ZStack {
                    DayRing(day: day, width: w, sleep: prefs.hideSleep != true)
                    middle.frame(width: s * 0.54)
                    ForEach([0, 6, 12, 18], id: \.self) { h in
                        let a = Double(h) / 24 * 2 * .pi
                        Text(DayLine.clock(h * 60)).font(look.font(.caption2)).foregroundStyle(look.soft).lineLimit(1).fixedSize()
                            .offset(x: -sin(a) * (s / 2 - w - 26), y: cos(a) * (s / 2 - w - 18)).accessibilityHidden(true)
                    }
                }
                .frame(width: s, height: s).contentShape(Circle())
                // Tap a color to open it, or the empty ring to add something then.
                .gesture(SpatialTapGesture().onEnded { v in
                    guard let m = ChartMath.minute(onRingX: v.location.x, y: v.location.y, size: s, width: w) else { return }
                    if let i = day.items.first(where: { m >= $0.start - 6 && m <= $0.end + 6 }) { actions.open(i) } else { actions.new(day.date(at: m / 15 * 15)) }
                })
                .frame(maxWidth: .infinity)
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 400)
            .dropDestination(for: String.self) { ids, _ in
                guard let g = day.gaps.first else { return actions.drop(ids, on: day.date, at: nil) }
                return actions.drop(ids, on: day.date, at: g.start)
            }
            VStack(spacing: 0) {
                ForEach(day.ahead) { i in
                    HStack(spacing: 12) {
                        Circle().fill(i.colors(look).solid).frame(width: 12, height: 12)
                        Text(i.title).font(look.font(.body, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer()
                        Text(when(i)).font(look.font(.subheadline)).foregroundStyle(look.soft)
                    }
                    .foregroundStyle(look.ink).frame(minHeight: 46).contentShape(Rectangle())
                    .modifier(ChartTouch(item: i, actions: actions))
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.8) }
                }
            }
            if let t = windDown { Label(t, systemImage: "moon").font(look.font(.subheadline)).foregroundStyle(look.ink).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(look.card, in: .rect(cornerRadius: 16)) }
            if !day.anytime.isEmpty { DesignList(tasks: day.anytime, act: actions.act) }
        }
    }

    private func when(_ i: ChartItem) -> String {
        guard let now = day.now else { return DayLine.clock(i.start) }
        return i.start <= now ? DayMath.length(i.end - now) + " left" : ChartWords.wait(i.start - now)
    }

    @ViewBuilder private var middle: some View {
        let now = day.now ?? 0
        if day.now != nil, let on = day.items.first(where: { $0.start <= now && $0.end > now }) { count("Left of \(on.title)", on.end - now) }
        else if day.now != nil, let next = day.items.first(where: { $0.start > now }) { count("\(next.title) in", next.start - now) }
        else if day.past { Text("\(day.items.count) on this day").font(look.font(.headline)).foregroundStyle(look.ink) }
        else { count("Free", day.free) }
    }
    private func count(_ label: String, _ m: Int) -> some View {
        let b = DayMath.big(m)
        return VStack(spacing: 0) {
            Text(label).font(look.font(.subheadline)).foregroundStyle(look.soft).lineLimit(2).multilineTextAlignment(.center)
            Text(b.number).font(.system(size: 50, weight: .bold, design: look.face)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(b.unit).font(look.font(.subheadline, .semibold))
        }
        .foregroundStyle(look.ink).accessibilityElement(children: .combine)
    }

    private var windDown: String? {
        guard prefs.hideTips != true, !day.past, let last = day.items.map(\.end).max(), last >= 19 * 60 else { return nil }
        let bed = DayLine.bedtime < 12 * 60 ? DayLine.bedtime + 1440 : DayLine.bedtime
        guard bed > last else { return "Your last thing ends after your bedtime." }
        return "The last thing ends at \(DayLine.clock(last)). That leaves \(DayMath.length(bed - last)) to wind down before bed."
    }
}

struct RingWeek: View {
    let days: [ChartDay]
    let prefs: ChartPrefs
    let actions: ChartActions
    @Environment(\.designLook) private var look

    var body: some View {
        let ahead = days.filter { !$0.past }, gone = prefs.hidePast == true ? [] : days.filter(\.past)
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 16) { ForEach(ahead) { d in ring(d, 150, 21) } }
            if !gone.isEmpty { LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 10) { ForEach(gone) { d in ring(d, 68, 9) } } }
        }
    }
    private func ring(_ d: ChartDay, _ size: CGFloat, _ width: CGFloat) -> some View {
        Button { withAnimation(DS.spring) { actions.openDay(d.date) }; Haptics.tap() } label: {
            VStack(spacing: 4) {
                ZStack {
                    DayRing(day: d, width: width, sleep: prefs.hideSleep != true)
                    if !d.past {
                        VStack(spacing: 0) {
                            Text(d.free > 0 ? DayMath.length(d.free) : "Full").font(look.font(.headline, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                            if d.free > 0 { Text("free").font(look.font(.caption)).foregroundStyle(look.soft) }
                        }
                        .frame(width: size * 0.5)
                    }
                }
                .frame(width: size, height: size)
                Text(d.past ? d.date.formatted(.dateTime.weekday(.abbreviated)) : d.name).font(look.font(d.past ? .caption : .subheadline, d.now != nil ? .bold : .medium))
            }
            .foregroundStyle(look.ink).frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(d.name), \(d.items.count) planned, \(d.past ? "past" : DayMath.length(d.free) + " free")").accessibilityAddTraits(.isButton)
        .dropDestination(for: String.self) { ids, _ in actions.drop(ids, on: d.date, at: nil) }
    }
}
