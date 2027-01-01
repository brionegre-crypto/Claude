import SwiftUI
import EventKit

// The calendar scrolls up to earlier and down to later: day after day, week after week or month after month. The title,
// arrows and Day / Week / Month stay at the top and follow along.

/// Each month's events, read from the calendar the first time it scrolls into view and kept until something changes.
@MainActor final class ChartEvents {
    private var months: [Date: [EKEvent]] = [:]
    /// The day, week or month at the top of the page right now.
    var shown: Date?

    func forget() { months.removeAll() }
    var loaded: [EKEvent] { months.values.flatMap { $0 } }

    func on(_ dates: [Date]) -> [EKEvent] {
        let cal = Calendar.current
        guard let first = dates.first, let last = dates.last, let end = cal.date(byAdding: .day, value: 1, to: last),
              var m = cal.dateInterval(of: .month, for: first)?.start else { return [] }
        var out: [EKEvent] = [], seen: Set<String> = []
        while m < end {
            guard let next = cal.date(byAdding: .month, value: 1, to: m) else { break }
            if months[m] == nil { months[m] = CalendarService.shared.events(from: m, to: next).filter { $0.calendar != nil } }
            // Something running across the end of a month is in both.
            for e in months[m] ?? [] where e.startDate < end && e.endDate >= first && seen.insert(e.stableId).inserted { out.append(e) }
            m = next
        }
        return out
    }
}

/// What a page needs to draw any day.
@MainActor struct ChartSource {
    let store: ChartEvents
    let tasks: [Date: [TaskItem]]
    let prefs: ChartPrefs
    let now: Date

    static func byDay(_ tasks: [TaskItem]) -> [Date: [TaskItem]] {
        let cal = Calendar.current
        var out: [Date: [TaskItem]] = [:]
        for t in tasks where !t.isDone { if let d = t.scheduledBlockStart ?? t.dueDate { out[cal.startOfDay(for: d), default: []].append(t) } }
        return out
    }
    func days(_ dates: [Date]) -> [ChartDay] {
        ChartDay.build(dates, events: store.on(dates), tasks: dates.flatMap { tasks[$0] ?? [] }, prefs: prefs, now: now)
    }
    /// Every day of the week or month this date is in, or just the day.
    func days(of unit: Calendar.Component, at date: Date) -> [ChartDay] { days(ChartMath.dates(of: unit, at: date)) }
}

struct ChartEndless<Top: View, Part: View>: View {
    let unit: Calendar.Component
    let anchor: Date
    let jump: Int                         // goes up each time something asks for `anchor`, even if it's the date already picked
    let store: ChartEvents
    let settle: (Date) -> Void            // scrolling stopped here
    @ViewBuilder let top: (Date) -> Top
    @ViewBuilder let part: (Date) -> Part

    @State private var at: Date?
    @State private var all: [Date]

    init(unit: Calendar.Component, anchor: Date, jump: Int, store: ChartEvents, settle: @escaping (Date) -> Void,
         @ViewBuilder top: @escaping (Date) -> Top, @ViewBuilder part: @escaping (Date) -> Part) {
        self.unit = unit; self.anchor = anchor; self.jump = jump; self.store = store; self.settle = settle; self.top = top; self.part = part
        let start = ChartMath.start(of: unit, at: anchor)
        _at = State(initialValue: start)
        _all = State(initialValue: ChartMath.pages(around: start, unit: unit))
    }

    var body: some View {
        VStack(spacing: 0) {
            top(at ?? anchor).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.bottom, 8)
                .frame(maxWidth: unit == .day ? 820 : 1200).frame(maxWidth: .infinity)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: unit == .day ? 16 : 26) { ForEach(all, id: \.self) { d in part(d) } }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16).padding(.bottom, 110)
                    .frame(maxWidth: unit == .day ? 820 : 1200).frame(maxWidth: .infinity)
            }
            .scrollPosition(id: $at, anchor: .top)
            .onScrollPhaseChange { _, phase in if phase == .idle, let at { settle(at) } }
            .accessibilityIdentifier("calendar.scroll")
        }
        .onAppear { store.shown = at }
        .onChange(of: at) { store.shown = at }
        .onChange(of: anchor) { show() }
        .onChange(of: jump) { show() }
    }

    private func show() {
        let to = ChartMath.start(of: unit, at: anchor)
        guard to != at else { return }
        if !all.contains(to) { all = ChartMath.pages(around: to, unit: unit); at = to; return }
        // Close by, it slides there. Far away, sliding would draw everything on the way.
        let near = abs((all.firstIndex(of: to) ?? 0) - (at.flatMap { all.firstIndex(of: $0) } ?? 0)) <= 3
        if near { withAnimation(DS.spring) { at = to } } else { at = to }
    }
}
