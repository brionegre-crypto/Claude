import Foundation
import SwiftData
import UserNotifications
import CoreLocation

/// Habit stacking that's anchored to your REAL day, not just a clock:
/// "After my standup ends", "After a focus session", "After inbox zero", "When I get to the gym".
@MainActor
enum HabitEngine {

    private static var scheduling: Task<Void, Never>?

    /// Sets every stack's nudge: at its time, after its calendar event, or on arriving at its place. Runs when you
    /// change or tick a habit, as you leave Keel and in background refresh (it used to run only when you opened the
    /// Habits page, so on any other day nothing came).
    static func schedule(ctx: ModelContext) {
        scheduling?.cancel()
        scheduling = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))          // several ticks in a row: set them once
            guard !Task.isCancelled else { return }
            let wanted = requests(ctx: ctx)
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("stack.") && $0 != focusId }
            guard !Task.isCancelled else { return }
            for r in wanted { try? await center.addKeel(r) }
            let stale = Set(old).subtracting(wanted.map { $0.identifier })
            center.removePendingNotificationRequests(withIdentifiers: Array(stale))
        }
    }

    private static func requests(ctx: ModelContext) -> [UNNotificationRequest] {
        if RestMode.isOn { return [] }                               // resting: no habit nudges until you're back
        let stacks = ((try? ctx.fetch(FetchDescriptor<HabitStack>())) ?? []).filter(\.isActive)
        guard !stacks.isEmpty else { return [] }
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>())) ?? []
        let cal = Calendar.current, now = Date()
        let today = cal.startOfDay(for: now)
        let done = Set(((try? ctx.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.day >= today }))) ?? []).map(\.habitId))
        var out: [UNNotificationRequest] = []
        for stack in stacks {
            let chain = habits.filter { $0.stackId == stack.id }.sorted { $0.orderInStack < $1.orderInStack }
            guard !chain.isEmpty else { continue }
            let doneToday = chain.allSatisfy { done.contains($0.id) }
            let c = content(stack, chain)
            let id = "stack.\(stack.id)"
            switch stack.anchor {
            case .time(let h, let m):
                for s in DailyReminder.slots(minute: h * 60 + m, weekdays: Set(stack.weekdays), doneToday: doneToday) {
                    out.append(UNNotificationRequest(identifier: id + s.suffix, content: c,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: s.comps, repeats: s.repeats)))
                }
            case .afterEvent(let keyword):
                guard !keyword.isEmpty else { continue }
                let events = CalendarService.shared.events(from: now, to: now.addingTimeInterval(36 * 3600)).filter { e in
                    !e.isAllDay && e.endDate > now && (e.title ?? "").localizedCaseInsensitiveContains(keyword)
                        && stack.weekdays.contains(cal.component(.weekday, from: e.endDate))
                }
                for e in events.prefix(3) {
                    if doneToday && cal.isDateInToday(e.endDate) { continue }
                    let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: e.endDate)
                    out.append(UNNotificationRequest(identifier: id + ".e\(Int(e.endDate.timeIntervalSince1970))", content: c,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                }
            case .location(let name):
                #if !targetEnvironment(macCatalyst)
                guard !doneToday, LocationReminders.canUseLocation,
                      let place = LocationReminders.places.first(where: { $0.name.lowercased() == name.lowercased() }) else { continue }
                let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                                              radius: max(100, place.radius), identifier: id)
                region.notifyOnEntry = true; region.notifyOnExit = false
                out.append(UNNotificationRequest(identifier: id, content: c, trigger: UNLocationNotificationTrigger(region: region, repeats: true)))
                #else
                continue
                #endif
            case .afterFocusSession, .afterInboxZero, .manual:
                continue                                              // the first two: focusStarted, focusEnded and fire(_:)
            }
        }
        return out
    }

    private static func content(_ stack: HabitStack, _ chain: [Habit]) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = "\(stack.anchor.label): \(chain[0].name)"
        c.body = chain.map { "\($0.name) (\($0.minutes)m)" }.joined(separator: " → ")
        c.categoryIdentifier = "HABIT_STACK"
        c.userInfo = ["deeplink": "com.keel.app://tool/habits"]
        KeelAlerts.urgent(c, relevance: 0.7)
        return c
    }

    /// The first stack waiting on something that happens in Keel, unless it's off, resting or already done today.
    private static func waiting(on anchor: StackAnchor) -> UNMutableNotificationContent? {
        if RestMode.isOn { return nil }
        let ctx = KeelStore.container.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        let weekday = Calendar.current.component(.weekday, from: Date())
        let stacks = (try? ctx.fetch(FetchDescriptor<HabitStack>())) ?? []
        guard let stack = stacks.first(where: { $0.isActive && $0.anchor == anchor && $0.weekdays.contains(weekday) }) else { return nil }
        let chain = ((try? ctx.fetch(FetchDescriptor<Habit>())) ?? []).filter { $0.stackId == stack.id }.sorted { $0.orderInStack < $1.orderInStack }
        let done = Set(((try? ctx.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.day >= today }))) ?? []).map(\.habitId))
        guard !chain.isEmpty, !chain.allSatisfy({ done.contains($0.id) }) else { return nil }
        return content(stack, chain)
    }

    private static let focusId = "stack.focus"

    /// "After a focus session": set for the planned end, so it comes even if Keel is closed by then.
    static func focusStarted(endsAt: Date) {
        guard endsAt > Date(), let c = waiting(on: .afterFocusSession) else { return }
        let t = UNTimeIntervalNotificationTrigger(timeInterval: endsAt.timeIntervalSinceNow + 5, repeats: false)
        UNUserNotificationCenter.current().addKeel(UNNotificationRequest(identifier: focusId, content: c, trigger: t))
    }

    /// Finished ahead of time: now. Given up: not at all. Already past its end: it has been shown.
    static func focusEnded(early: Bool, endsAt: Date?) {
        if let endsAt, Date() > endsAt.addingTimeInterval(5) { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [focusId])
        if !early { fire(.afterFocusSession) }
    }

    /// Something a stack waits for just happened (inbox zero).
    static func fire(_ anchor: StackAnchor) {
        guard let c = waiting(on: anchor) else { return }
        let t = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().addKeel(UNNotificationRequest(identifier: "stack.now", content: c, trigger: t))
    }

    /// Ticked by mistake: takes today's tick back.
    static func undoToday(_ habit: Habit, ctx: ModelContext) {
        let id = habit.id, today = Calendar.current.startOfDay(for: Date())
        let logs = (try? ctx.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.habitId == id && $0.day >= today }))) ?? []
        guard !logs.isEmpty else { return }
        for l in logs { ctx.delete(l) }
        habit.totalCompletions = max(0, habit.totalCompletions - 1)
        habit.currentStreak = max(0, habit.currentStreak - 1)
        try? ctx.save()
        schedule(ctx: ctx)
        WidgetSync.update(ctx)
    }

    /// Removes a stack with its habits and their history.
    static func delete(_ stack: HabitStack, ctx: ModelContext) {
        let sid = stack.id
        for h in ((try? ctx.fetch(FetchDescriptor<Habit>())) ?? []) where h.stackId == sid {
            let id = h.id
            for l in (try? ctx.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.habitId == id }))) ?? [] { ctx.delete(l) }
            ctx.delete(h)
        }
        ctx.delete(stack)
        try? ctx.save()
        schedule(ctx: ctx)
        WidgetSync.update(ctx)
    }

    /// ADHD-friendly streaks: a missed day spends a grace token instead of wiping the streak.
    /// Tokens refill one per 7-day run. Total completions never decrease.
    /// The streak as it stands today: one that lapsed (more missed days than grace days) shows 0, instead of the
    /// old number staying up until you next complete the habit.
    static func liveStreak(_ h: Habit, lastDay: Date?) -> Int {
        guard let lastDay else { return 0 }
        let cal = Calendar.current
        let gap = cal.dateComponents([.day], from: cal.startOfDay(for: lastDay), to: cal.startOfDay(for: Date())).day ?? 0
        // Rest days (rest mode: sick, travelling…) don't count as missed. Nor does today while resting.
        let rested = RestMode.restDaysBetween(lastDay, Date()) + (RestMode.isOn ? 1 : 0)
        return max(0, gap - 1 - rested) <= h.graceTokens ? h.currentStreak : 0
    }

    static func complete(_ habit: Habit, lastCompletedDay: Date?, ctx: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        // Read this habit's own history rather than trusting the caller: ticking it from the watch, a widget and
        // Apple Health on the same day used to add a second log and count it twice.
        let id = habit.id
        let days = ((try? ctx.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.habitId == id }))) ?? []).map { cal.startOfDay(for: $0.day) }
        if days.contains(today) { return }                       // already done today
        let lastDay = days.max() ?? lastCompletedDay.map { cal.startOfDay(for: $0) }
        ctx.insert(HabitLog(habitId: habit.id, day: today))
        schedule(ctx: ctx)                                       // done before its time: no nudge for it today
        habit.totalCompletions += 1

        if let last = lastDay {
            let gap = cal.dateComponents([.day], from: last, to: today).day ?? 0
            if gap <= 0 { return }                               // already counted today
            let missed = max(0, gap - 1 - RestMode.restDaysBetween(last, today))   // rest days are free
            if missed <= habit.graceTokens {
                habit.graceTokens -= missed
                habit.currentStreak += 1
            } else {
                habit.currentStreak = 1                          // gentle reset, no shaming copy
            }
        } else {
            habit.currentStreak = 1
        }
        if habit.currentStreak % 7 == 0 { habit.graceTokens = min(habit.graceTokens + 1, 3) }
        habit.bestStreak = max(habit.bestStreak, habit.currentStreak)
        Haptics.success()
    }
}

/// Habits that tick themselves off from Apple Health: "Walk 8,000 steps", "Work out 20 min", "Meditate 5 min".
@MainActor
enum HealthHabits {
    static let options: [(id: String?, label: String)] = [
        (nil, "Off"),
        ("steps:5000", "5,000 steps"), ("steps:8000", "8,000 steps"), ("steps:10000", "10,000 steps"),
        ("workout:20", "20 min exercise"), ("workout:30", "30 min exercise"), ("workout:45", "45 min exercise"),
        ("mindful:5", "5 mindful minutes"), ("mindful:10", "10 mindful minutes"),
    ]

    static func label(_ goal: String?) -> String? { goal.flatMap { g in options.first { $0.id == g }?.label } }

    /// Checks Health and completes any habit whose goal is met today.
    static func check(ctx: ModelContext) async {
        let habits = ((try? ctx.fetch(FetchDescriptor<Habit>())) ?? []).filter { $0.healthGoal != nil }
        guard !habits.isEmpty, HealthService.shared.isAuthorizedHint else { return }
        let today = Calendar.current.startOfDay(for: Date())
        let logs = (try? ctx.fetch(FetchDescriptor<HabitLog>())) ?? []
        var steps: Int?, exercise: Int?, mindful: Int?
        for h in habits {
            guard let goal = h.healthGoal, !logs.contains(where: { $0.habitId == h.id && $0.day == today }) else { continue }
            let parts = goal.split(separator: ":")
            guard parts.count == 2, let target = Int(parts[1]) else { continue }
            let value: Int
            switch parts[0] {
            case "steps": if steps == nil { steps = await HealthService.shared.todaySteps() }; value = steps!
            case "workout": if exercise == nil { exercise = await HealthService.shared.todayExerciseMinutes() }; value = exercise!
            case "mindful": if mindful == nil { mindful = await HealthService.shared.todayMindfulMinutes() }; value = mindful!
            default: continue
            }
            if value >= target {
                let last = logs.filter { $0.habitId == h.id }.map(\.day).max()
                HabitEngine.complete(h, lastCompletedDay: last, ctx: ctx)
            }
        }
        try? ctx.save()
    }
}
