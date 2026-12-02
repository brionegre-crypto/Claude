import SwiftUI
import SwiftData

// MARK: - The Captain on Today
//
// Three cards where the Captain speaks first instead of waiting to be asked:
// • Re-plan: things slipped → re-plan the rest of today around your energy (Motion-style, but it knows your Tide).
// • Next heading: one proactive nudge from your day (free time + a deadline, meds due, low recovery…).
// • Weekly report: Sunday and Monday, what the week held and one thing to change.

/// What slipped today: timed tasks or time blocks whose time has passed, plus anything overdue from before.
enum Replanner {
    static func slipped(_ open: [TaskItem], now: Date = Date()) -> [TaskItem] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        return open.filter { t in
            guard !t.isDone, !t.isWaitingOn else { return false }
            if let b = t.scheduledBlockStart, b < now.addingTimeInterval(-15 * 60), cal.isDate(b, inSameDayAs: now) { return true }
            if let d = t.dueDate, t.hasDueTime, d < now.addingTimeInterval(-15 * 60), d >= start { return true }
            if let d = t.dueDate, d < start { return true }
            return false
        }
    }

    /// How much of the free time today to fill, from your recovery: a low day plans lighter.
    static var energyShare: Double {
        if RestMode.isOn { return 0.4 }                 // resting: a light day, whatever the scores say
        guard let tide = BodyScores.today()?.tide else { return 0.8 }
        return tide < 40 ? 0.5 : tide < 65 ? 0.7 : 0.9
    }

    struct Outcome { var placed: Int; var movedToTomorrow: Int }

    /// Clears today's past plan and lays the open work into the free time left, hardest first while you're fresh;
    /// on a low-recovery day it plans less and moves the rest to tomorrow.
    @MainActor static func replan(_ open: [TaskItem], ctx: ModelContext) -> Outcome {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        for t in slipped(open) {
            t.scheduledBlockStart = nil
            t.dueDate = today                 // a date without a time: free for the scheduler to place
            t.updatedAt = Date()
        }
        AutoScheduler.clearToday(tasks: open)
        let free = CalendarService.shared.freeSlots(minMinutes: 15, from: Date(), until: 19).reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
        let budget = free * energyShare
        // Keep the most important work within today's budget; the rest goes to tomorrow.
        let todays = open.filter { !$0.isDone && !$0.isWaitingOn && ($0.dueDate ?? .distantFuture) < today.addingTimeInterval(86_400) && !$0.hasDueTime }
            .sorted { ($0.priority.rawValue, $0.energy.rawValue) > ($1.priority.rawValue, $1.energy.rawValue) }
        var used = 0.0
        var moved = 0
        let tomorrow = today.addingTimeInterval(86_400)
        for t in todays {
            let m = Double(max(5, ADHDCoach.calibratedMinutes(t)))
            if used + m <= budget { used += m } else { t.dueDate = tomorrow; t.updatedAt = Date(); moved += 1 }
        }
        let r = AutoScheduler.scheduleToday(tasks: open)
        try? ctx.save()
        return Outcome(placed: r.scheduled, movedToTomorrow: moved + r.unscheduled.count)
    }
}

struct CaptainReplanCard: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @State private var result: String?

    var body: some View {
        let slipped = Replanner.slipped(open)
        let hour = Calendar.current.component(.hour, from: Date())
        if let result {
            Label(result, systemImage: "checkmark.circle.fill").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
                .frame(maxWidth: .infinity, alignment: .leading).padding(DS.Space.m).background { PremiumSurface() }
        } else if !slipped.isEmpty && hour >= 7 && hour < 20 {
            VStack(alignment: .leading, spacing: 10) {
                Label("The Captain", systemImage: "steeringwheel").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                Text("\(slipped.count) \(slipped.count == 1 ? "thing" : "things") slipped. That's fine; let's re-plan what's left of today\(Replanner.energyShare < 0.6 ? ", lighter, since your recovery is low" : "").")
                    .font(DS.Font.body).foregroundStyle(DS.Palette.ink)
                Text(slipped.prefix(3).map(\.title).joined(separator: " · ")).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                HStack {
                    Button("Re-plan my day") {
                        let o = Replanner.replan(open, ctx: ctx)
                        result = "Re-planned: \(o.placed) on your calendar" + (o.movedToTomorrow > 0 ? ", \(o.movedToTomorrow) moved to tomorrow." : ".")
                        Haptics.success()
                    }
                    .buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                    Button("All to tomorrow") {
                        let t = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
                        for task in slipped { task.dueDate = t; task.scheduledBlockStart = nil; task.updatedAt = Date() }
                        try? ctx.save()
                        result = "Moved \(slipped.count) to tomorrow. No guilt."
                    }
                    .buttonStyle(.bordered)
                }
                .font(DS.Font.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Space.m)
            .background { PremiumSurface(tint: DS.Palette.accent) }
        }
    }
}

/// One thing the Captain thinks you should know right now.
struct CaptainNudgeCard: View {
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @State private var dismissedKey = UserDefaults.standard.string(forKey: "captain.nudge.dismissed") ?? ""

    private struct Nudge { let key: String; let text: String; let icon: String; let action: String?; let go: () -> Void }

    private var nudge: Nudge? {
        let cal = Calendar.current
        let now = Date()
        let hour = cal.component(.hour, from: now)
        let dueTomorrow = open.filter { $0.dueDate.map { cal.isDateInTomorrow($0) } ?? false && $0.priority.rawValue >= 2 }
        let free = CalendarService.shared.freeSlots(minMinutes: 30, from: now, until: 19).first
        if let t = dueTomorrow.first, let slot = free, hour < 18 {
            let mins = Int(slot.end.timeIntervalSince(slot.start) / 60)
            return Nudge(key: "free-\(t.id)", text: "You have \(min(mins, 120)) free minutes at \(slot.start.formatted(date: .omitted, time: .shortened)), and “\(t.title)” is due tomorrow. Want to use them?",
                         icon: "clock.badge.checkmark", action: "Focus on it", go: { NowTimer.start(t, ctx: KeelStore.container.mainContext); AppRouter.shared.showFocus = true })
        }
        if let tide = BodyScores.today()?.tide, tide < 35, hour < 14 {
            return Nudge(key: "lowtide-\(cal.startOfDay(for: now))", text: "Your recovery is low today (Tide \(tide)). Keep the plan short: one important thing, then easy wins.",
                         icon: "water.waves", action: nil, go: {})
        }
        if (10..<16).contains(hour) {
            return Nudge(key: "inbox-\(cal.startOfDay(for: now))", text: "Clear 5 quick email replies, one at a time. About 10 minutes, and they're off your mind.",
                         icon: "tray.full", action: "Start", go: { AppRouter.shared.showQuickReplies = true })
        }
        if hour >= 21 {
            return Nudge(key: "shutdown-\(cal.startOfDay(for: now))", text: "Late watch. A 3-minute shutdown makes tomorrow easier: what's done, what's first tomorrow, lights out.",
                         icon: "moon.stars", action: nil, go: {})
        }
        return nil
    }

    var body: some View {
        if let n = nudge, n.key != dismissedKey {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: n.icon).font(.title3).foregroundStyle(DS.Palette.accent)
                VStack(alignment: .leading, spacing: 8) {
                    Text(n.text).font(DS.Font.body).foregroundStyle(DS.Palette.ink)
                    HStack {
                        if let a = n.action { Button(a) { n.go() }.buttonStyle(.borderedProminent).tint(DS.Palette.accent) }
                        Button("Not now") { dismissedKey = n.key; UserDefaults.standard.set(n.key, forKey: "captain.nudge.dismissed") }.buttonStyle(.bordered)
                    }
                    .font(DS.Font.caption.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Space.m)
            .background { PremiumSurface(tint: DS.Palette.accent) }
        }
    }
}

/// Sunday and Monday: the Captain's look back at the week.
struct CaptainWeeklyReportCard: View {
    @Query(TodayView.recentlyDoneQuery) private var done: [TaskItem]
    @State private var engine = BodyEngine.shared

    var body: some View {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: Date())          // 1 = Sunday, 2 = Monday
        if weekday == 1 || weekday == 2 {
            let weekAgo = Date().addingTimeInterval(-7 * 86_400)
            let finished = done.filter { ($0.completedAt ?? .distantPast) > weekAgo }
            let days = engine.days.filter { $0.day > weekAgo }
            let sleep = days.filter(\.hasSleep).map { $0.asleep / 60 }
            let avgSleep = sleep.isEmpty ? nil : sleep.reduce(0, +) / Double(sleep.count)
            let tides = days.compactMap(\.tide)
            let avgTide = tides.isEmpty ? nil : tides.reduce(0, +) / tides.count
            let busiest = Dictionary(grouping: finished) { cal.component(.weekday, from: $0.completedAt ?? Date()) }.max { $0.value.count < $1.value.count }
            VStack(alignment: .leading, spacing: 8) {
                Label("The Captain's weekly report", systemImage: "steeringwheel").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                Text("\(finished.count) tasks done this week" + (busiest.map { " · best day \(cal.weekdaySymbols[$0.key - 1])" } ?? "")).font(DS.Font.body)
                if let s = avgSleep { Text(String(format: "Sleep averaged %.1f hours", s) + (avgTide.map { " · Tide averaged \($0)" } ?? "")).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                Text(advice(finished: finished.count, sleep: avgSleep)).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Space.m)
            .background { PremiumSurface() }
        }
    }

    private func advice(finished: Int, sleep: Double?) -> String {
        if let s = sleep, s < 6.5 { return "One change for this week: protect your bedtime. Everything else gets easier with sleep." }
        if finished < 5 { return "One change for this week: plan just one important thing each morning, and start it first." }
        return "Steady as she goes. Keep the same rhythm, and pick one thing to finish by Wednesday."
    }
}
