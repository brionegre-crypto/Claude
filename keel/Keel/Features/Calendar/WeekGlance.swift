import SwiftUI
import SwiftData
import EventKit

// MARK: - The week at a glance
//
// The calendar opens on the whole week as seven lanes, one per day from 7 AM to 9 PM: meetings are grey blocks, your
// tasks numbered dots, free time left open, and a day that's too full is flagged. Tap a lane and that day opens right
// there: events quiet, tasks bold, and "open water" you can tap to fill. Drag a task onto another day's lane to move it.
// Under the lanes: "Balance my week" (moves flexible tasks out of overloaded days) and a warning for days with no break.

@MainActor
enum GlanceMath {
    static let startHour = 7, endHour = 21
    static var span: Double { Double((endHour - startHour) * 3600) }

    static func window(_ day: Date) -> (Date, Date) {
        let cal = Calendar.current
        let s = cal.date(bySettingHour: startHour, minute: 0, second: 0, of: day) ?? day
        let e = cal.date(bySettingHour: endHour, minute: 0, second: 0, of: day) ?? day
        return (s, e)
    }

    /// Fraction across the lane for a moment in the day (clamped to the lane).
    static func x(_ d: Date, day: Date) -> Double {
        let (s, _) = window(day)
        return min(1, max(0, d.timeIntervalSince(s) / span))
    }

    static func meetings(_ events: [EKEvent], on day: Date) -> [EKEvent] {
        let (s, e) = window(day)
        return events.filter { !$0.isAllDay && $0.endDate > s && $0.startDate < e && !isTaskBlock($0) }
            .sorted { $0.startDate < $1.startDate }
    }

    static func isTaskBlock(_ e: EKEvent) -> Bool { e.notes?.hasPrefix("keel-task:") ?? false }

    /// When a task sits on the day: its focus block, its time, or nil for "any time that day".
    static func time(_ t: TaskItem) -> Date? { t.scheduledBlockStart ?? t.timelineStart }

    static func tasks(_ tasks: [TaskItem], on day: Date) -> [TaskItem] {
        let cal = Calendar.current
        return tasks.filter { t in
            guard !t.isDone else { return false }
            if let b = t.scheduledBlockStart { return cal.isDate(b, inSameDayAs: day) }
            guard let d = t.dueDate else { return false }
            return cal.isDate(d, inSameDayAs: day)
        }
        .sorted { (time($0) ?? .distantFuture) < (time($1) ?? .distantFuture) }
    }

    /// Hours of meetings inside the lane, overlaps counted once.
    static func busyHours(_ ms: [EKEvent], day: Date) -> Double {
        let (s, e) = window(day)
        var total = 0.0, cursor = s
        for m in ms {
            let a = max(cursor, max(s, m.startDate)), b = min(e, m.endDate)
            if b > a { total += b.timeIntervalSince(a); cursor = b }
        }
        return total / 3600
    }

    /// Free stretches of at least `min` minutes between 8 AM and 8 PM (from now, today).
    static func gaps(_ ms: [EKEvent], tasks: [TaskItem], day: Date, min: Int = 45) -> [(Date, Date)] {
        let cal = Calendar.current
        guard let from = cal.date(bySettingHour: 8, minute: 0, second: 0, of: day),
              let to = cal.date(bySettingHour: 20, minute: 0, second: 0, of: day) else { return [] }
        var blocks: [(Date, Date)] = ms.map { ($0.startDate, $0.endDate) }
        blocks += tasks.compactMap { t in time(t).map { ($0, $0.addingTimeInterval(Double(max(15, ADHDCoach.minutes(t)) * 60))) } }
        blocks.sort { $0.0 < $1.0 }
        var cursor = cal.isDateInToday(day) ? Swift.max(from, Date()) : from
        var out: [(Date, Date)] = []
        for (a, b) in blocks where b > cursor {
            if a.timeIntervalSince(cursor) >= Double(min * 60), a <= to { out.append((cursor, Swift.min(a, to))) }
            cursor = Swift.max(cursor, b)
        }
        if to.timeIntervalSince(cursor) >= Double(min * 60) { out.append((cursor, to)) }
        return out
    }

    /// The longest run of back-to-back meetings (gaps under 15 minutes), if it's 4 hours or more.
    static func noBreak(_ ms: [EKEvent]) -> (Date, Date, EKEvent)? {
        guard var start = ms.first?.startDate, var end = ms.first?.endDate, var lastEvent = ms.first else { return nil }
        var best: (Date, Date, EKEvent)?
        for m in ms.dropFirst() {
            if m.startDate.timeIntervalSince(end) < 15 * 60 { if m.endDate > end { end = m.endDate; lastEvent = m } }
            else {
                if end.timeIntervalSince(start) >= 4 * 3600, best == nil || end.timeIntervalSince(start) > best!.1.timeIntervalSince(best!.0) { best = (start, end, lastEvent) }
                start = m.startDate; end = m.endDate; lastEvent = m
            }
        }
        if end.timeIntervalSince(start) >= 4 * 3600, best == nil || end.timeIntervalSince(start) > best!.1.timeIntervalSince(best!.0) { best = (start, end, lastEvent) }
        return best
    }

    static func isFull(_ ms: [EKEvent], tasks: [TaskItem], day: Date) -> Bool {
        busyHours(ms, day: day) >= 6 || (gaps(ms, tasks: tasks, day: day, min: 30).isEmpty && !ms.isEmpty)
    }
}

struct WeekGlanceView: View {
    let days: [Date]
    let events: [EKEvent]
    let tasks: [TaskItem]
    var onTapEvent: (EKEvent) -> Void
    var onTapTask: (TaskItem) -> Void
    var onChanged: () -> Void
    @Environment(\.modelContext) private var ctx
    @State private var expanded: Date?
    @State private var dropTarget: Date?
    @State private var filling: FillGap?
    @State private var balancing = false

    private let cal = Calendar.current

    var body: some View {
        let perDay = days.map { d in (d, GlanceMath.meetings(events, on: d), GlanceMath.tasks(tasks, on: d)) }
        let numbers = Dictionary(perDay.flatMap(\.2).enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        let meetingHours = perDay.reduce(0) { $0 + GlanceMath.busyHours($1.1, day: $1.0) }
        let openHours = perDay.filter { $0.0 >= cal.startOfDay(for: Date()) }
            .reduce(0.0) { sum, d in sum + GlanceMath.gaps(d.1, tasks: d.2, day: d.0, min: 30).reduce(0) { $0 + $1.1.timeIntervalSince($1.0) / 3600 } }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(numbers.count) TASKS · \(Int(meetingHours.rounded())) H MEETINGS · \(Int(openHours.rounded())) H OPEN")
                    .font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                hourScale
                ForEach(perDay, id: \.0) { day, ms, ts in
                    lane(day: day, meetings: ms, tasks: ts, numbers: numbers)
                }
                insights(perDay)
            }
            .padding(.horizontal, DS.Space.m).padding(.bottom, 120)
        }
        .onAppear { if expanded == nil { expanded = days.first { cal.isDateInToday($0) } } }
        .sheet(item: $filling, onDismiss: onChanged) { FillOpenWaterSheet(gap: $0) }
        .sheet(isPresented: $balancing, onDismiss: onChanged) { BalanceWeekSheet(days: days, events: events) }
    }

    private var hourScale: some View {
        HStack {
            Text("7A"); Spacer(); Text("12P"); Spacer(); Text("5P"); Spacer(); Text("9P")
        }
        .font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
        .padding(.leading, 52)
        .accessibilityHidden(true)
    }

    // MARK: A day's lane

    @ViewBuilder
    private func lane(day: Date, meetings: [EKEvent], tasks: [TaskItem], numbers: [UUID: Int]) -> some View {
        let today = cal.isDateInToday(day)
        let open = expanded.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let full = GlanceMath.isFull(meetings, tasks: tasks, day: day)
        let past = day < cal.startOfDay(for: Date())
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(DS.Font.mono)
                    Text(day.formatted(.dateTime.day())).font(.system(.subheadline, design: .serif).weight(.semibold))
                }
                .foregroundStyle(today ? Nautical.chartRed : DS.Palette.ink)
                .frame(width: 44, alignment: .leading)
                laneBar(day: day, meetings: meetings, tasks: tasks, numbers: numbers, full: full, today: today)
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(DS.spring) { expanded = open ? nil : day }; Haptics.tap() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).day().month())): \(meetings.count) meetings, \(tasks.count) tasks\(full ? ", full" : "")")
            .accessibilityHint(open ? "Closes this day" : "Opens this day")
            .accessibilityAddTraits(.isButton)
            if open { dayDetail(day: day, meetings: meetings, tasks: tasks, numbers: numbers).padding(.leading, 52) }
        }
        .padding(open ? 8 : 0)
        .background {
            if open {
                RoundedRectangle(cornerRadius: 12).fill(DS.Palette.elevated)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(today ? Nautical.chartRed : DS.Palette.ink.opacity(0.25), lineWidth: today ? 1.5 : 0.8))
            }
        }
        .opacity(past && !open ? 0.55 : 1)
        .dropDestination(for: String.self) { ids, _ in
            guard let s = ids.first, let id = UUID(uuidString: s), let t = self.tasks.first(where: { $0.id == id }) else { return false }
            move(t, to: day)
            return true
        } isTargeted: { on in withAnimation(.snappy) { dropTarget = on ? day : (dropTarget.map { cal.isDate($0, inSameDayAs: day) } == true ? nil : dropTarget) } }
    }

    private func laneBar(day: Date, meetings: [EKEvent], tasks: [TaskItem], numbers: [UUID: Int], full: Bool, today: Bool) -> some View {
        let targeted = dropTarget.map { cal.isDate($0, inSameDayAs: day) } ?? false
        return GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(targeted ? DS.Palette.calm.opacity(0.15) : DS.Palette.elevated)
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(targeted ? DS.Palette.calm : full ? Nautical.chartRed.opacity(0.55) : DS.Palette.ink.opacity(0.15),
                                  style: StrokeStyle(lineWidth: targeted ? 1.5 : 0.8, dash: targeted ? [5, 3] : []))
                ForEach(Array(meetings.enumerated()), id: \.offset) { _, m in
                    let a = GlanceMath.x(m.startDate, day: day), b = GlanceMath.x(m.endDate, day: day)
                    RoundedRectangle(cornerRadius: 3).fill(DS.Palette.inkSoft.opacity(0.3))
                        .frame(width: max(3, (b - a) * w), height: 14).offset(x: a * w)
                }
                if today {
                    Rectangle().fill(Nautical.chartRed).frame(width: 2).offset(x: GlanceMath.x(Date(), day: day) * w)
                }
                ForEach(tasks.filter { GlanceMath.time($0) != nil }) { t in
                    WaypointBadge(number: numbers[t.id] ?? 0, isNext: today && numbers[t.id] == tasks.compactMap { numbers[$0.id] }.min())
                        .scaleEffect(0.8)
                        .offset(x: GlanceMath.x(GlanceMath.time(t) ?? day, day: day) * w - 10)
                }
                if full {
                    Text("FULL").font(DS.Font.mono).foregroundStyle(Nautical.chartRed).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 6)
                }
                if targeted {
                    Text("DROP TO MOVE HERE").font(DS.Font.mono).foregroundStyle(DS.Palette.calm).padding(.leading, 8)
                }
            }
        }
        .frame(height: 26)
    }

    // MARK: The open day

    private enum Row: Identifiable {
        case meeting(EKEvent), task(TaskItem), gap(Date, Date)
        var id: String {
            switch self {
            case .meeting(let e): "m" + (e.eventIdentifier ?? "") + e.startDate.description
            case .task(let t): "t" + t.id.uuidString
            case .gap(let a, _): "g" + a.description
            }
        }
        var at: Date {
            switch self {
            case .meeting(let e): e.startDate
            case .task(let t): t.scheduledBlockStart ?? t.timelineStart ?? .distantFuture
            case .gap(let a, _): a
            }
        }
    }

    private func dayDetail(day: Date, meetings: [EKEvent], tasks: [TaskItem], numbers: [UUID: Int]) -> some View {
        let rows: [Row] = (meetings.map(Row.meeting) + tasks.filter { GlanceMath.time($0) != nil }.map(Row.task)
                           + GlanceMath.gaps(meetings, tasks: tasks, day: day).map { Row.gap($0.0, $0.1) }).sorted { $0.at < $1.at }
        let anytime = tasks.filter { GlanceMath.time($0) == nil }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(rows) { r in
                switch r {
                case .meeting(let e):
                    Button { onTapEvent(e) } label: {
                        Label("\(Nautical.clock(e.startDate)) \(e.title ?? "Event")", systemImage: "anchor")
                            .font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(DS.Palette.ink.opacity(0.07), in: .rect(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                case .task(let t):
                    taskRow(t, number: numbers[t.id], time: GlanceMath.time(t))
                case .gap(let a, let b):
                    Button { filling = FillGap(start: a, end: b); Haptics.tap() } label: {
                        HStack(spacing: 4) {
                            Text("\(Nautical.clock(a)) open water · \(hours(b.timeIntervalSince(a)))").font(.system(.caption, design: .serif).italic())
                                .foregroundStyle(DS.Palette.inkSoft)
                            Text("· fill it ›").font(.caption2.weight(.medium)).foregroundStyle(Nautical.chartRed)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Suggests tasks that fit this free time")
                }
            }
            if !anytime.isEmpty {
                Text("ANY TIME THIS DAY").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft).padding(.top, 4)
                ForEach(anytime) { t in taskRow(t, number: numbers[t.id], time: nil) }
            }
            if rows.isEmpty && anytime.isEmpty {
                Text("Open water all day.").font(.system(.caption, design: .serif).italic()).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    private func taskRow(_ t: TaskItem, number: Int?, time: Date?) -> some View {
        Button { onTapTask(t) } label: {
            HStack(spacing: 6) {
                if let number { WaypointBadge(number: number, isNext: false).scaleEffect(0.85) }
                Text([time.map { Nautical.clock($0) }, t.title].compactMap { $0 }.joined(separator: " ")).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "line.3.horizontal").font(.caption2).foregroundStyle(DS.Palette.inkSoft).accessibilityHidden(true)
            }
            .foregroundStyle(DS.Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(DS.Palette.canvas, in: .rect(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DS.Palette.ink.opacity(0.45), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .draggable(t.id.uuidString) {
            Label(t.title, systemImage: "checklist").font(.caption.weight(.semibold)).padding(8).background(DS.Palette.elevated, in: .rect(cornerRadius: 8))
        }
        .accessibilityHint("Drag onto another day to move it")
    }

    private func hours(_ s: TimeInterval) -> String {
        s >= 3600 ? (s.truncatingRemainder(dividingBy: 3600) < 900 ? "\(Int(s / 3600)) h" : String(format: "%.1f h", s / 3600)) : "\(Int(s / 60)) min"
    }

    // MARK: Insights under the lanes

    @ViewBuilder
    private func insights(_ perDay: [(Date, [EKEvent], [TaskItem])]) -> some View {
        let upcoming = perDay.filter { $0.0 >= cal.startOfDay(for: Date()) }
        let overloaded = upcoming.filter { GlanceMath.isFull($0.1, tasks: $0.2, day: $0.0) && $0.2.contains { !$0.hasDueTime } }
        VStack(alignment: .leading, spacing: 10) {
            if !overloaded.isEmpty || upcoming.contains(where: { $0.2.count >= 5 }) {
                card(icon: "scalemass", title: "Balance my week",
                     text: "Move flexible tasks out of full days into open water. You'll see the moves before anything changes.") {
                    Button("Show me") { balancing = true }.buttonStyle(.borderedProminent).tint(DS.Palette.ink)
                }
            }
            ForEach(upcoming.compactMap { d in GlanceMath.noBreak(d.1).map { (d.0, $0) } }, id: \.0) { day, run in
                card(icon: "exclamationmark.triangle", title: "\(day.formatted(.dateTime.weekday(.wide))): no break \(Nautical.clock(run.0))–\(Nautical.clock(run.1))",
                     text: "Add a 15-minute buffer after “\(run.2.title ?? "the meeting")”?") {
                    Button("Add buffer") { addBuffer(after: run.2) }.buttonStyle(.borderedProminent).tint(DS.Palette.ink)
                }
            }
        }
        .padding(.top, 8)
    }

    private func card<A: View>(icon: String, title: String, text: String, @ViewBuilder action: () -> A) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
            Text(text).font(.caption).foregroundStyle(DS.Palette.inkSoft)
            action().font(.caption.weight(.semibold))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.Palette.ink.opacity(0.18), lineWidth: 0.8))
    }

    // MARK: Changes

    private func move(_ t: TaskItem, to day: Date) {
        let had = t.scheduledBlockStart != nil
        if had { CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: true); t.scheduledBlockStart = nil }
        TaskActions.reschedule(t, to: day)            // keeps its time of day, if it had one
        t.updatedAt = Date()
        try? CalendarService.shared.push(t)
        try? ctx.save()
        Haptics.success()
        UndoCenter.shared.notify("Moved “\(t.title)” to \(day.formatted(.dateTime.weekday(.wide)))")
        onChanged()
    }

    private func addBuffer(after e: EKEvent) {
        let svc = CalendarService.shared
        let b = EKEvent(eventStore: svc.store)
        guard let calendar = try? svc.keelCalendar() else { return }
        b.calendar = calendar
        b.title = "Breather"
        b.startDate = e.endDate
        b.endDate = e.endDate.addingTimeInterval(15 * 60)
        b.notes = "Added by Keel: a break between back-to-back meetings."
        do {
            try svc.store.save(b, span: .thisEvent)
            svc.invalidateEvents()
            Haptics.success()
            UndoCenter.shared.offer("Added a 15-minute breather") { try? svc.delete(b); onChanged() }
            onChanged()
        } catch {
            UndoCenter.shared.notify("Couldn't add it: \(CalendarService.plainReason(error))")
        }
    }
}

// MARK: - Fill open water

struct FillGap: Identifiable {
    let start: Date, end: Date
    var id: Date { start }
    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

/// Tap a free stretch: tasks that fit it, most urgent first. One tap books each into the gap (as a focus block).
struct FillOpenWaterSheet: View {
    let gap: FillGap
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @State private var booked: [UUID: Date] = [:]

    private var cursor: Date {
        booked.values.max().map { $0 } ?? gap.start
    }

    private var suggestions: [TaskItem] {
        let candidates = open.filter { t in
            !t.isSomeday && t.scheduledBlockStart == nil && GlanceMath.time(t) == nil && !TaskMeta.isDeferred(t)
                && ADHDCoach.minutes(t) <= gap.minutes
        }
        func urgency(_ t: TaskItem) -> Double {
            var u = Double(t.priority.rawValue) * 10
            if let d = t.dueDate { u += max(0, 30 - d.timeIntervalSince(gap.start) / 86_400 * 5) }
            if t.isPinned { u += 8 }
            return u
        }
        return candidates.sorted { urgency($0) > urgency($1) }.prefix(8).map { $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(suggestions) { t in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).lineLimit(2)
                                Text(["~\(ADHDCoach.minutes(t)) min", t.dueDate.map { "due " + $0.formatted(.dateTime.weekday(.abbreviated)) }].compactMap { $0 }.joined(separator: " · ").uppercased())
                                    .font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                            }
                            Spacer()
                            if let at = booked[t.id] {
                                Text(Nautical.clock(at)).font(DS.Font.mono).foregroundStyle(DS.Palette.calm)
                            } else {
                                Button("Add") { book(t) }.buttonStyle(.borderedProminent).tint(DS.Palette.ink)
                                    .disabled(cursor.addingTimeInterval(Double(ADHDCoach.minutes(t) * 60)) > gap.end)
                            }
                        }
                    }
                    if suggestions.isEmpty {
                        Text("No open tasks short enough for this gap. It's yours to rest.").foregroundStyle(DS.Palette.inkSoft)
                    }
                } header: {
                    Text("\(gap.start.formatted(.dateTime.weekday(.wide))) \(Nautical.clock(gap.start))–\(Nautical.clock(gap.end))")
                } footer: {
                    Text("Most urgent first, sized to fit. Each one lands in the gap as a focus block on your Keel calendar.")
                }
            }
            .navigationTitle("Fill \(gap.minutes >= 60 ? "\(gap.minutes / 60) h\(gap.minutes % 60 >= 15 ? " \(gap.minutes % 60) min" : "")" : "\(gap.minutes) min")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func book(_ t: TaskItem) {
        let start = cursor
        let minutes = max(10, ADHDCoach.minutes(t))
        do { try CalendarService.shared.timeBlock(t, start: start, minutes: minutes) }
        catch { t.scheduledBlockStart = start }
        booked[t.id] = start.addingTimeInterval(Double(minutes * 60))
        try? ctx.save()
        Haptics.success()
    }
}

// MARK: - Balance my week

/// Flexible tasks (no set time) move from full days to the lightest days ahead. Shown first; nothing moves until you say.
struct BalanceWeekSheet: View {
    let days: [Date]
    let events: [EKEvent]
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]

    struct Move: Identifiable { let id = UUID(); let task: TaskItem; let from: Date; let to: Date }

    private var plan: [Move] {
        let cal = Calendar.current
        let ahead = days.filter { $0 >= cal.startOfDay(for: Date()) }
        guard ahead.count > 1 else { return [] }
        var load: [Date: Double] = [:]
        var dayTasks: [Date: [TaskItem]] = [:]
        for d in ahead {
            let ms = GlanceMath.meetings(events, on: d), ts = GlanceMath.tasks(open, on: d)
            dayTasks[d] = ts
            load[d] = GlanceMath.busyHours(ms, day: d) + ts.reduce(0) { $0 + Double(ADHDCoach.minutes($1)) / 60 }
        }
        let avg = load.values.reduce(0, +) / Double(load.count)
        var moves: [Move] = []
        for d in ahead.sorted(by: { (load[$0] ?? 0) > (load[$1] ?? 0) }) where (load[d] ?? 0) > avg + 1 {
            let flexible = (dayTasks[d] ?? []).filter { !$0.hasDueTime && $0.scheduledBlockStart == nil && !$0.isPinned }
                .sorted { $0.priority.rawValue < $1.priority.rawValue }
            for t in flexible where (load[d] ?? 0) > avg + 0.5 {
                // Never move past a deadline.
                let deadline = t.tags.first { $0.hasPrefix(TaskMeta.deadlinePrefix) }
                    .flatMap { ISO8601DateFormatter.dateOnly.date(from: String($0.dropFirst(TaskMeta.deadlinePrefix.count))) }
                guard let target = ahead.filter({ $0 > d && (deadline == nil || $0 <= deadline!) }).min(by: { (load[$0] ?? 0) < (load[$1] ?? 0) }),
                      (load[target] ?? 0) + 1 < (load[d] ?? 0) else { continue }
                let h = Double(ADHDCoach.minutes(t)) / 60
                load[d, default: 0] -= h; load[target, default: 0] += h
                moves.append(Move(task: t, from: d, to: target))
            }
        }
        return moves
    }

    var body: some View {
        let moves = plan
        NavigationStack {
            List {
                if moves.isEmpty {
                    Text("Your week is already balanced: no flexible task needs to move.").foregroundStyle(DS.Palette.inkSoft)
                } else {
                    Section {
                        ForEach(moves) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.task.title).lineLimit(2)
                                Text("\(m.from.formatted(.dateTime.weekday(.abbreviated))) → \(m.to.formatted(.dateTime.weekday(.abbreviated)))".uppercased())
                                    .font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                    } footer: { Text("Only tasks without a set time move, never past a deadline. Pinned tasks stay put.") }
                }
            }
            .navigationTitle("Balance my week").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move \(moves.count)") { apply(moves) }.disabled(moves.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func apply(_ moves: [Move]) {
        let before = moves.map { ($0.task, $0.task.dueDate) }
        for m in moves {
            TaskActions.reschedule(m.task, to: m.to)
            m.task.updatedAt = Date()
            try? CalendarService.shared.push(m.task)
        }
        try? ctx.save()
        Haptics.success()
        UndoCenter.shared.offer("Moved \(moves.count) task\(moves.count == 1 ? "" : "s")") { [ctx] in
            for (t, d) in before { t.dueDate = d; try? CalendarService.shared.push(t) }
            try? ctx.save()
        }
        dismiss()
    }
}

// MARK: - Chart room

/// Every calendar tool as a tile, in place of the long options menu.
struct ChartRoomSheet: View {
    @Binding var showTasks: Bool
    var goToday: () -> Void
    var chooseCalendars: () -> Void
    var planDay: () -> Void
    var planWeek: () -> Void
    @AppStorage(ScreenDesign.calendar.layoutKey) private var layoutRaw = CalendarLayout.standard.rawValue
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    group("Layout") {
                        ForEach(CalendarLayout.allCases) { l in
                            Button { layoutRaw = l.rawValue; Haptics.tap(); dismiss() } label: {
                                tile(l.title, l.icon).overlay { if layoutRaw == l.rawValue { RoundedRectangle(cornerRadius: 12).strokeBorder(DS.Palette.accent, lineWidth: 2.5) } }
                            }
                            .buttonStyle(.plain).accessibilityHint(l.detail).accessibilityAddTraits(layoutRaw == l.rawValue ? .isSelected : [])
                        }
                    }
                    group("Plan") {
                        action("Plan my day", "calendar.day.timeline.left") { close(planDay) }
                        action("Plan my week", "calendar.badge.clock") { close(planWeek) }
                        link("Ideal week", "square.grid.3x3.topleft.filled") { IdealWeekView() }
                        link("Change it by saying it", "lightbulb") { CalendarAIView() }
                        link("Routines from repeats", "arrow.triangle.2.circlepath") { RoutineBuilderView() }
                        link("Countdowns", "hourglass") { CountdownsView() }
                        link("Appointments", "stethoscope") { AppointmentsView() }
                        link("Event templates", "square.on.square") { EventTemplatesView() }
                        link("World clock", "globe") { WorldClockView() }
                    }
                    group("Look back") {
                        link("Where my time went", "chart.bar.xaxis") { TimeReportView() }
                        link("Time audit", "clock.badge.questionmark") { TimeAuditView() }
                    }
                    group("Share") {
                        link("Booking link", "link.badge.plus") { BookingLinkView() }
                        ShareLink(item: AvailabilityShare(), preview: SharePreview("My availability")) { tile("Share availability", "calendar.badge.clock") }
                            .buttonStyle(.plain)
                        link("Shared calendars", "person.3") { SharedCalendarsView() }
                    }
                    group("Show") {
                        action("Go to today", "calendar.circle") { close(goToday) }
                        action("Choose calendars", "calendar.badge.checkmark") { close(chooseCalendars) }
                        link("Customize", "slider.horizontal.3") { CalendarCustomizeView() }
                    }
                    Toggle(isOn: $showTasks) { Label("Show tasks on the calendar", systemImage: "checklist") }
                        .padding(12).background(DS.Palette.elevated, in: .rect(cornerRadius: 12))
                }
                .padding()
            }
            .background(DS.Palette.canvas)
            .navigationTitle(Custom.name("Chart room", plain: "Calendar tools")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func close(_ then: @escaping () -> Void) {
        dismiss()
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(350)); then() }      // after this sheet has gone
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ThemedSectionHeader(title: title)
            LazyVGrid(columns: columns, spacing: 10) { content() }
        }
    }

    private func tile(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3).foregroundStyle(DS.Palette.ink)
            Text(title).font(.caption).multilineTextAlignment(.center).foregroundStyle(DS.Palette.ink).lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 78)
        .padding(6)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.Palette.ink.opacity(0.15), lineWidth: 0.8))
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { tile(title, icon) }.buttonStyle(.plain)
    }

    private func link<D: View>(_ title: String, _ icon: String, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { LazyView(dest()) } label: { tile(title, icon) }.buttonStyle(.plain)
    }
}
