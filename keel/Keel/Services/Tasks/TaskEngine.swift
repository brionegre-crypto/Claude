import Foundation
import Observation
import SwiftData
import UserNotifications

// MARK: - Completing tasks (repeating tasks roll forward, TickTick-style)

@MainActor
enum TaskActions {
    /// True while a caller has already given the haptic (check circle) or is finishing many at once.
    private static var quiet = false

    /// Runs `body` without setDone's own haptic (the caller gave one already).
    static func quietly(_ body: () -> Void) {
        let was = quiet
        quiet = true
        body()
        quiet = was
    }

    /// Several tasks done in one move: one animation, one haptic, one save, one "what's next".
    static func setDoneMany(_ ts: [TaskItem]) {
        guard !ts.isEmpty else { return }
        Haptics.done()
        let was = quiet
        quiet = true
        batching = true
        for t in ts { setDone(t, true) }
        batching = false
        quiet = was
        if let ctx = ts.first?.modelContext {
            try? ctx.save()
            WidgetSync.update(ctx)
            DayWrap.reschedule(ctx: ctx)
        }
    }
    private static var batching = false
    /// Marks a task done — or, for a repeating task, logs the completion and moves it to its next date.
    /// Returns the next due date when a repeating task rolled forward (for a "Next: …" toast).
    @discardableResult
    static func setDone(_ t: TaskItem, _ done: Bool) -> Date? {
        if !quiet { done ? Haptics.done() : Haptics.tap() }   // feedback first, with the finger still on the glass
        TaskActivity.log(t, done ? "Completed" : "Reopened")
        TeamLinks.changed(t)                                  // shared with a team: they see it too
        if !done { t.tags.removeAll { $0 == TaskMeta.wontDoTag } }
        if done { Automations.taskCompleted(t, ctx: t.modelContext); ArrivalRoutines.taskCompleted(t) }   // arrival tasks stop nudging and unlock
        var rolledTo: Date?
        if done, let rule = t.recurrence {
            let current = t.dueDate ?? Calendar.current.startOfDay(for: Date())
            // "After done": count from today, keeping the original time of day.
            var base = current
            if rule.fromCompletion == true {
                let cal = Calendar.current
                let time = cal.dateComponents([.hour, .minute], from: current)
                base = cal.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: Date()) ?? Date()
            }
            if var next = rule.next(after: base) {
                // Finishing a task that's days overdue moves it to its next upcoming date, not to another
                // date that's already past (a daily task 5 days late used to land 4 days late, still overdue).
                // (Date-only: the earliest is tomorrow, since you've just done today's.)
                let today = Calendar.current.startOfDay(for: Date())
                let floor = t.hasDueTime ? Date() : (Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today)
                var hops = 0
                while next < floor, hops < 400, let later = rule.next(after: next) { next = later; hops += 1 }
                // Monthly and yearly repeats keep their day: the 31st stays the 31st (or the month's last day),
                // instead of drifting to the 28th for good after February.
                if (rule.frequency == .monthly || rule.frequency == .yearly) && rule.fromCompletion != true {
                    let cal = Calendar.current
                    let anchor = TaskMeta.repeatDay(t) ?? cal.component(.day, from: current)
                    TaskMeta.setRepeatDay(t, anchor)
                    let days = cal.range(of: .day, in: .month, for: next)?.count ?? 28
                    var c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: next)
                    c.day = min(anchor, days)
                    if let fixed = cal.date(from: c) { next = fixed }
                }
                t.completionCount += 1
                t.lastCompletedOccurrence = current
                TaskMeta.markDoneToday(t)              // stays crossed out in your lists until tomorrow
                t.dueDate = next
                t.isDone = false
                for i in t.microSteps.indices { t.microSteps[i].done = false }
                rolledTo = next
            } else {                                   // repeat has ended: finish for good
                t.isDone = true
                t.completedAt = Date()
            }
        } else if !done, TaskMeta.repeatDoneToday(t), let previous = t.lastCompletedOccurrence {
            // Un-ticking a repeat done today: back to today's turn.
            t.dueDate = previous
            t.completionCount = max(0, t.completionCount - 1)
            TaskMeta.clearDoneToday(t)
        } else {
            t.isDone = done
            t.completedAt = done ? Date() : nil
            if !done { TaskMeta.clearDoneToday(t) }
        }
        t.updatedAt = Date()
        // Reminders sync writes to EventKit, which is slow: do it just after this frame instead of during the tap.
        Task { @MainActor in try? CalendarService.shared.push(t) }
        TaskAlerts.schedule(t)
        if done, t.isDone, let ctx = t.modelContext { notifyUnblocked(by: t, ctx: ctx) }
        if done, t.isDone, t.scheduledBlockStart != nil {          // finished early: free the time (just after the tap)
            Task { @MainActor in CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: true) }
        }
        if done, t.isDone, !batching {                 // suggest the next thing, just after the row has gone
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                Handoff.shared.taskDone(t, ctx: t.modelContext)
            }
        }
        if !batching, let ctx = t.modelContext {
            try? ctx.save()                 // saved now, so every screen (Today, Tasks, widgets, Reminders) shows it at once
            WidgetSync.update(ctx)
            DayWrap.reschedule(ctx: ctx)    // the evening wrap-up counts this one
        }
        return rolledTo
    }

    /// Finishing a task frees anything waiting on it: clear the link and say so.
    static func notifyUnblocked(by t: TaskItem, ctx: ModelContext) {
        let id = t.id
        let waiting = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.blockedById == id }))) ?? []
        guard !waiting.isEmpty else { return }
        for w in waiting { w.blockedById = nil }
        UndoCenter.shared.notify(waiting.count == 1 ? "Unblocked: \(waiting[0].title)" : "\(waiting.count) tasks unblocked")
    }

    /// True while the task it depends on is still open.
    static func isBlocked(_ t: TaskItem, in all: [TaskItem]) -> Bool {
        guard let b = t.blockedById else { return false }
        return all.contains { $0.id == b && !$0.isDone }
    }

    /// A copy with the same details (not done, not linked to the original reminder).
    static func duplicate(_ t: TaskItem, ctx: ModelContext) {
        let c = TaskItem(title: t.title, dueDate: t.dueDate, priority: t.priority)
        c.notes = t.notes; c.listName = t.listName; c.tags = t.tags; c.estimatedMinutes = t.estimatedMinutes
        c.microSteps = t.microSteps.map { MicroStep(text: $0.text, minutes: $0.minutes) }
        c.recurrence = t.recurrence; c.alertOffsetMinutes = t.alertOffsetMinutes; c.goalId = t.goalId
        c.projectId = t.projectId; c.energy = t.energy
        c.locationName = t.locationName; c.latitude = t.latitude; c.longitude = t.longitude; c.remindOnArrive = t.remindOnArrive
        ctx.insert(c)
        try? CalendarService.shared.push(c)
        TaskAlerts.schedule(c)
        Haptics.success()
        UndoCenter.shared.offer("Duplicated “\(t.title)”") { [ctx] in
            TaskAlerts.cancel(c); CalendarService.shared.removeReminder(for: c); ctx.delete(c)
        }
    }

    /// Several small tasks become one task with steps (e.g. 12 "Coming Home" items become one "Coming Home"
    /// checklist). Steps keep their order by time. Repeating stays repeating, and the steps reset each time.
    /// One Undo brings the separate tasks back.
    @discardableResult
    static func combine(_ ts: [TaskItem], ctx: ModelContext) -> TaskItem? {
        guard ts.count >= 2 else { return nil }
        let ordered = ts.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        let lists = Set(ordered.map(\.listName))
        let list = lists.count == 1 ? ordered[0].listName : (ordered.first { $0.listName != "Inbox" }?.listName ?? ordered[0].listName)
        let title = lists.count == 1 && list != "Inbox" ? list : "\(ordered[0].title) + \(ordered.count - 1) more"
        let combined = TaskItem(title: title, dueDate: ordered.compactMap(\.dueDate).first,
                                priority: ordered.map(\.priority).max { $0.rawValue < $1.rawValue } ?? .none)
        combined.listName = list
        combined.recurrence = ordered.first { $0.recurrence != nil }?.recurrence
        combined.alertOffsetMinutes = ordered.first?.alertOffsetMinutes
        combined.isPinned = ordered.contains { $0.isPinned }
        combined.goalId = ordered.first { $0.goalId != nil }?.goalId
        combined.microSteps = ordered.flatMap { t -> [MicroStep] in
            var steps = [MicroStep(text: t.title, minutes: max(1, ADHDCoach.minutes(t)))]
            steps += t.microSteps.filter { !$0.done }.map { MicroStep(text: "  " + $0.text, minutes: $0.minutes) }
            return steps
        }
        let notes = ordered.filter { !$0.notes.isEmpty }.map { "\($0.title): \($0.notes)" }
        combined.notes = notes.joined(separator: "\n\n")
        combined.tags = Array(Set(ordered.flatMap(\.tags).filter { !$0.hasPrefix("~") }))
        ctx.insert(combined)
        var kept: [DeletedTask] = []
        for t in ordered {
            kept.append(TaskTrash.keep(t))
            TaskAlerts.cancel(t)
            CalendarService.shared.removeReminder(for: t)
            CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false)
            ctx.delete(t)
        }
        TaskAlerts.schedule(combined)
        Task { @MainActor in try? CalendarService.shared.push(combined) }
        try? ctx.save()
        TaskActivity.log(combined, "Combined \(ordered.count) tasks")
        UndoCenter.shared.offer("Combined \(ordered.count) tasks into “\(title)”", seconds: 6) {
            TaskAlerts.cancel(combined)
            CalendarService.shared.removeReminder(for: combined)
            ctx.delete(combined)
            for k in kept { _ = TaskTrash.restore(k, ctx: ctx) }
            try? ctx.save()
        }
        return combined
    }

    /// "Not now" from the Next step: a repeating task moves to its next date without counting as done;
    /// anything else just steps aside from Next step for the rest of today.
    static func skip(_ t: TaskItem) {
        if let rule = t.recurrence, let due = t.dueDate {
            let floor = t.hasDueTime ? Date() : Calendar.current.startOfDay(for: Date())
            var next = rule.next(after: due)
            var hops = 0
            while let n = next, n < floor, hops < 400 { next = rule.next(after: n); hops += 1 }
            if let next {
                t.dueDate = next
                for i in t.microSteps.indices { t.microSteps[i].done = false }
                t.updatedAt = Date()
                TaskActivity.log(t, "Skipped")
                TaskAlerts.schedule(t)
                Task { @MainActor in try? CalendarService.shared.push(t) }
                try? t.modelContext?.save()
            }
        }
        NextSkip.shared.add(t.id)
    }

    static func delete(_ t: TaskItem, ctx: ModelContext) {
        // Kept in Recently deleted for 30 days (Tasks → ⋯), and Undo brings it straight back.
        let kept = TaskTrash.keep(t)
        TaskAlerts.cancel(t)
        CalendarService.shared.removeReminder(for: t)
        CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false)   // no "◆ task" left on your calendar
        ctx.delete(t)
        UndoCenter.shared.offer("Deleted “\(kept.title)”") { TaskTrash.restore(kept, ctx: ctx) }
    }

    /// Deletes for good: no Recently deleted, no Undo. Also removes each task's reminder in Apple Reminders (or the
    /// next sync would bring it back) and its alerts and calendar blocks. Reminders are removed in one commit, so a
    /// few hundred go at once without a pause.
    static func deleteForever(_ tasks: [TaskItem], ctx: ModelContext) {
        guard !tasks.isEmpty else { return }
        CalendarService.shared.removeReminders(ids: tasks.compactMap(\.ekReminderId))
        for t in tasks {
            TaskAlerts.cancel(t)
            if t.scheduledBlockStart != nil { CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false) }
            ctx.delete(t)
        }
        try? ctx.save()
    }

    /// Removes a whole list. With keepTasks its tasks move to the Inbox; otherwise they're deleted permanently (no
    /// Recently deleted, no undo). Its list in Apple Reminders goes too, unless it's your default list.
    static func deleteList(_ name: String, keepTasks: Bool, ctx: ModelContext) {
        let all = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.listName == name }))) ?? []
        if keepTasks {
            // A fresh reminder in the default list for each, so removing the old Reminders list can't take them with it.
            for t in all { t.listName = "Inbox"; t.ekReminderId = nil; t.updatedAt = Date(); try? CalendarService.shared.push(t) }
            try? ctx.save()
        } else {
            deleteForever(all, ctx: ctx)
        }
        CalendarService.shared.removeReminderList(named: name)
    }

    static func reschedule(_ t: TaskItem, to day: Date) {
        let cal = Calendar.current
        if let due = t.dueDate, t.hasDueTime {
            let c = cal.dateComponents([.hour, .minute], from: due)
            t.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: day)
        } else {
            t.dueDate = cal.startOfDay(for: day)
        }
        t.timesRescheduled += 1
        t.updatedAt = Date()
        try? CalendarService.shared.push(t)
        TaskAlerts.schedule(t)
    }
}

// MARK: - Keel's own task alerts (with Complete / Snooze buttons on the notification)

@MainActor
enum TaskAlerts {
    static let category = "TASK_ALERT"
    static let completeAction = "TASK_COMPLETE"
    static let snoozeAction = "TASK_SNOOZE"
    static let textAction = "TASK_TEXT"

    static let offsets: [(label: String, minutes: Int?)] = [
        ("None", nil), ("At time of task", 0), ("5 minutes before", 5), ("15 minutes before", 15),
        ("30 minutes before", 30), ("1 hour before", 60), ("1 day before", 1_440),
    ]

    static func id(_ t: TaskItem) -> String { "task.\(t.id.uuidString)" }
    private static var lastSignature: Int?

    static func registerCategories() {
        let complete = UNNotificationAction(identifier: completeAction, title: "Complete", options: [])
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Snooze 10 min", options: [])
        let text = UNNotificationAction(identifier: textAction, title: "Reply by text", options: [.foreground])
        let task = UNNotificationCategory(identifier: category, actions: [complete, snooze, text], intentIdentifiers: [])
        let habit = UNNotificationCategory(identifier: "HABIT_STACK", actions: [], intentIdentifiers: [])
        let promise = UNNotificationCategory(identifier: "PROMISE", actions: [], intentIdentifiers: [])
        let med = UNNotificationCategory(identifier: MedEngine.category,
                                         actions: [UNNotificationAction(identifier: MedEngine.takenAction, title: "Taken ✓", options: [])],
                                         intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([task, habit, promise, med, MeetingAutopilot.categoryDefinition, MailNotify.categoryDefinition, Drinks.waterCategoryDefinition])
    }

    static func schedule(_ t: TaskItem) {
        clear(t, place: t.isDone)
        scheduleExtras(t)
        // A timed task with full-screen alarms on rings at its time even if no reminder time was picked
        // (before, those never rang at all).
        let alarmDefault: Int? = (t.hasDueTime && TaskAlarms.wanted(t)) ? 0 : nil
        guard !t.isDone, let due = t.dueDate, let offset = t.alertOffsetMinutes ?? alarmDefault else { return }
        // Date-only tasks alert at 9am on the day (minus the offset).
        let base = t.hasDueTime ? due : (Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due)
        let fire = base.addingTimeInterval(-Double(offset * 60))
        guard fire > Date() else { return }
        if TaskAlarms.wanted(t) && t.hasDueTime {
            // Full-screen alarm instead of a banner; if it can't be set, the notification still goes out.
            // Written out now: the task can be deleted (or the change undone) while iOS sets the alarm, and reading a
            // deleted task stops the app.
            let taskId = t.id, banner = request(t, at: fire, id: id(t))
            Task {
                let rings = await TaskAlarms.schedule(t, at: fire)
                guard t.modelContext != nil, !t.isDeleted else { TaskAlarms.cancel(id: taskId); return }
                if !rings { post(banner) }
            }
        } else {
            add(t, at: fire, id: id(t))
        }
    }

    /// Extra reminders ("1 day before" + "1 hour before"…), as plain notifications.
    private static func scheduleExtras(_ t: TaskItem) {
        for (id, fire) in extraDates(t) where fire > Date() { add(t, at: fire, id: id) }
    }

    /// Each extra reminder's alert id and time (none once the task is done).
    static func extraDates(_ t: TaskItem) -> [(String, Date)] {
        guard !t.isDone, let due = t.dueDate else { return [] }
        let base = t.hasDueTime ? due : (Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due)
        return TaskMeta.extraReminders(t).filter { $0 != t.alertOffsetMinutes }
            .map { (id(t) + "-r\($0)", base.addingTimeInterval(-Double($0 * 60))) }
    }

    /// "Due 3:00 PM", or with the day when the reminder comes on a different one ("Due tomorrow at 3:00 PM").
    static func dueText(_ due: Date, hasTime: Bool, seen: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: seen), to: cal.startOfDay(for: due)).day ?? 0
        let time = due.formatted(date: .omitted, time: .shortened)
        if days == 0 { return hasTime ? "Due \(time)" : "Due today" }
        let day: String
        if days == 1 { day = "tomorrow" }
        else if days > 1 && days < 7 { day = due.formatted(.dateTime.weekday(.wide)) }
        else { day = due.formatted(.dateTime.month().day()) }
        return (days < 0 ? "Was due " : "Due ") + day + (hasTime ? " at \(time)" : "")
    }

    static func snooze(_ t: TaskItem, minutes: Int = 10) {
        add(t, at: Date().addingTimeInterval(Double(minutes * 60)), id: id(t))
    }

    private static func add(_ t: TaskItem, at fire: Date, id: String) {
        post(request(t, at: fire, id: id))
    }

    private static func post(_ r: UNNotificationRequest) { UNUserNotificationCenter.current().addKeel(r) }

    private static func request(_ t: TaskItem, at fire: Date, id: String) -> UNNotificationRequest {
        let c = UNMutableNotificationContent()
        c.title = t.title
        var body = t.dueDate.map { dueText($0, hasTime: t.hasDueTime, seen: fire) } ?? "Reminder"
        if let step = t.microSteps.first(where: { !$0.done }) { body += " · Start with: \(step.text)" }
        c.body = body
        c.sound = .default
        c.categoryIdentifier = category
        c.userInfo = ["taskId": t.id.uuidString]
        KeelAlerts.urgent(c, relevance: t.priority == .high ? 1 : 0.8)
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        return UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
    }

    /// The task is finished or going away: nothing about it goes off again.
    static func cancel(_ t: TaskItem) { clear(t, place: true) }

    private static func clear(_ t: TaskItem, place: Bool) {
        let minutes = Set([0, 5, 15, 30, 60, 120, 1_440, 2_880, 10_080] + TaskMeta.extraReminders(t))
        var ids = [id(t)] + minutes.map { id(t) + "-r\($0)" }
        if place { ids.append("loc.task.\(t.id)") }        // no "you're at the store" for it either
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        TaskAlarms.cancel(t)
    }

    /// When a task's alert goes off (nil: no alert, or it's done).
    static func fireDate(_ t: TaskItem) -> Date? {
        let alarmDefault: Int? = (t.hasDueTime && TaskAlarms.wanted(t)) ? 0 : nil
        guard !t.isDone, let due = t.dueDate, let offset = t.alertOffsetMinutes ?? alarmDefault else { return nil }
        let base = t.hasDueTime ? due : (Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due)
        return base.addingTimeInterval(-Double(offset * 60))
    }

    /// iOS keeps at most 64 pending alerts per app, so schedule the 40 soonest that can still go off.
    /// (Picking by due date counted overdue tasks, whose alerts can't fire, so with many overdue tasks
    /// upcoming alerts never got scheduled.) Also clears alerts for tasks that were finished or deleted
    /// elsewhere (in Reminders, on another device), so you're never reminded about something already done.
    /// `force`: an alert setting changed (alarms, quiet hours…), so rebuild even if no task did.
    static func rescheduleAll(_ tasks: [TaskItem], force: Bool = false) {
        // Nothing about any task's alert changed since last time (and the hour hasn't turned): nothing to do. Rebuilding
        // 40 tasks' alerts on every sync froze the screen for up to 4 seconds (Slow moments, build 272).
        var h = Hasher()
        for t in tasks {
            h.combine(t.id); h.combine(t.title); h.combine(t.dueDate); h.combine(t.alertOffsetMinutes); h.combine(t.isDone)
            h.combine(t.useAlarm); h.combine(TaskMeta.extraReminders(t)); h.combine(t.recurrence != nil)
        }
        h.combine(Int(Date().timeIntervalSince1970 / 3600))
        let signature = h.finalize()
        if !force && signature == lastSignature { return }
        lastSignature = signature
        let now = Date()
        // Every alert each task should have: its main one and its extra reminders. (The extras used to be left out here,
        // so "1 day before" was cleared as leftover the next time this ran.)
        var correct: [String: Date] = [:]
        var soonest: [(task: TaskItem, at: Date, main: Bool)] = []
        for t in tasks {
            let main = fireDate(t)
            if let main { correct[id(t)] = main }
            let extras = extraDates(t)
            for (key, at) in extras { correct[key] = at }
            let mainAhead = main.map { $0 > now } ?? false
            var times = extras.map { $0.1 }.filter { $0 > now }
            if let main, mainAhead { times.append(main) }
            if let next = times.min() { soonest.append((task: t, at: next, main: mainAhead)) }
        }
        soonest.sort { $0.at < $1.at }
        var keep = Set<String>()
        for w in soonest.prefix(40) {
            keep.insert(id(w.task))
            for (key, _) in extraDates(w.task) { keep.insert(key) }
            // Main alert already gone: only the extras, so a snooze that's waiting isn't cleared.
            if w.main { schedule(w.task) } else { scheduleExtras(w.task) }
        }
        Task { @MainActor in
            let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
            let stale = pending.filter { r in
                guard r.identifier.hasPrefix("task."), !keep.contains(r.identifier) else { return false }
                guard let right = correct[r.identifier] else { return true }   // finished, deleted, or alert turned off
                // Still open, beyond the 40 refreshed here: keep it if it's set for the right time (or is a
                // snooze about to go off); drop it if the task was moved, so it can't go off at the old time.
                let next = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                    ?? (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                guard let next else { return false }
                if next < now.addingTimeInterval(3_600) { return false }
                return abs(next.timeIntervalSince(right)) > 90
            }.map(\.identifier)
            if !stale.isEmpty { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: stale) }
        }
    }
}

/// How Keel's reminders reach you. Tasks and reminders are Time Sensitive by default: they pop up right away,
/// stay on the Lock Screen for an hour, and break through Focus modes that allow Time Sensitive alerts.
enum KeelAlerts {
    static let timeSensitiveKey = "alerts.timeSensitive"
    static var timeSensitiveOn: Bool { UserDefaults.standard.object(forKey: timeSensitiveKey) as? Bool ?? true }

    /// Marks a reminder as Time Sensitive (or a normal alert if you turned that off), with sound and a high ranking
    /// so it leads the notification summary instead of being bundled away.
    static func urgent(_ c: UNMutableNotificationContent, relevance: Double = 1) {
        c.interruptionLevel = timeSensitiveOn ? .timeSensitive : .active
        c.relevanceScore = relevance
        if c.sound == nil { c.sound = .default }
    }
}

/// Shows alerts while Keel is open and handles the Complete / Snooze buttons.
/// Uses the completion-handler forms on purpose: when you tap a notification, iPhone updates Keel's snapshot as the
/// handler completes, which must happen on the main thread. The async forms could finish on a background thread
/// and crash (the crash on tapping a notification).
@MainActor
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        nonisolated(unsafe) let r = response
        nonisolated(unsafe) let done = completionHandler
        // A tap on the notification itself: open its screen first, before anything else runs, so it appears at
        // once (iPhone calls this on the main thread). Its buttons (Done, Snooze, Reply…) are handled below.
        if r.actionIdentifier == UNNotificationDefaultActionIdentifier {
            nonisolated(unsafe) let info = r.notification.request.content.userInfo
            let opened: Bool = Thread.isMainThread ? MainActor.assumeIsolated { NotificationRoute.open(info) } : false
            if opened { done(); return }
        }
        Task { @MainActor in
            await NotificationHandler.shared.handle(r)
            done()                                          // on the main thread
        }
    }

    private func presentOptions(_ notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func handle(_ response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        if action == UNNotificationDefaultActionIdentifier, info["meetingEventId"] == nil, NotificationRoute.open(info) { return }
        if let emailId = info["emailId"] as? String, action != UNNotificationDefaultActionIdentifier {
            let text = (response as? UNTextInputNotificationResponse)?.userText
            if await MailNotify.handle(action: action, emailId: emailId, replyText: text) { return }
        }
        if info["water"] as? Bool == true {
            if action == Drinks.waterLogAction {
                // Finishes (Health save, re-planned reminders) before telling iOS we're done.
                let ml = await MainActor.run { Drinks.waterSizes.first?.ml ?? 250 }
                await Drinks.addWaterNow(ml: ml)
            } else {
                await MainActor.run { AppRouter.shared.openTool = ToolRoute(id: "drinks") }
            }
            return
        }
        if let link = info["deeplink"] as? String, let url = URL(string: link) {
            await MainActor.run { _ = AppRouter.shared.handle(url) }
            return
        }
        if info["meetingEventId"] != nil {
            let joinURL = info["joinURL"] as? String, eventId = info["meetingEventId"] as? String
            await MainActor.run {
                var copy: [AnyHashable: Any] = ["meetingEventId": eventId ?? ""]
                if let joinURL { copy["joinURL"] = joinURL }
                MeetingAutopilot.handle(action: action, info: copy)
            }
            return
        }
        if let medString = info["medId"] as? String, let medId = UUID(uuidString: medString), let slot = info["slot"] as? Int {
            guard action == MedEngine.takenAction else { return }
            let delivered = response.notification.date
            await MainActor.run {
                let ctx = KeelStore.container.mainContext
                if let m = try? ctx.fetch(FetchDescriptor<Medication>(predicate: #Predicate { $0.id == medId })).first {
                    MedEngine.take(m, slot: slot, when: delivered, ctx: ctx)
                }
            }
            return
        }
        guard let idString = response.notification.request.content.userInfo["taskId"] as? String,
              let id = UUID(uuidString: idString) else { return }
        await MainActor.run {
            let ctx = KeelStore.container.mainContext
            guard let task = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first else { return }
            switch action {
            case TaskAlerts.completeAction: TaskActions.setDone(task, true)
            case TaskAlerts.snoozeAction: TaskAlerts.snooze(task)
            case TaskAlerts.textAction:
                // Text whoever the task is about (a person whose name is in it), or start a blank text about it.
                let people = (try? ctx.fetch(FetchDescriptor<Person>())) ?? []
                let lower = task.title.lowercased()
                if let p = people.first(where: { p in
                    let first = p.name.split(separator: " ").first.map { String($0).lowercased() } ?? ""
                    return first.count > 2 && lower.contains(first)
                }) {
                    AppleMessages.compose(person: p, context: task.title)
                } else {
                    AppleMessages.compose(TextDraft(body: "", context: task.title))
                }
            default: break
            }
            try? ctx.save()
        }
    }
}

// MARK: - Quick add: "Gym every Monday 7am !high #health ~Personal"

struct QuickAddResult {
    var title: String
    var dueDate: Date?
    var recurrence: Recurrence?
    var priority: TaskPriority = .none
    var tags: [String] = []
    var list: String?
}

enum QuickAdd {
    /// True when a parsed date carries a time of day (not just the day).
    static func hasTime(_ d: Date) -> Bool {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return !(c.hour == 0 && c.minute == 0)
    }

    static let weekdayNames: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7,
    ]

    static func parse(_ raw: String) -> QuickAddResult {
        // "Remind me to…", "Don't forget to…": the task is what comes after.
        var input = raw
        for lead in ["remind me to ", "remind me ", "don't forget to ", "dont forget to ", "i need to ", "need to "] where input.lowercased().hasPrefix(lead) {
            input = String(input.dropFirst(lead.count)); break
        }
        // "every 2 weeks after done": the next one counts from when you finish it.
        var afterDone = false
        if let r = input.range(of: #"\s+after (done|completion|completing|i finish|finishing)\b"#, options: [.regularExpression, .caseInsensitive]) {
            afterDone = true; input.removeSubrange(r)
        }
        // "every other week / Tuesday" → every 2.
        input = input.replacingOccurrences(of: #"\bevery other (day|week|month|year)\b"#, with: "every 2 $1", options: [.regularExpression, .caseInsensitive])
        var everyOtherWeek = false
        if input.range(of: #"\bevery other (sun|mon|tue|wed|thu|fri|sat)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            input = input.replacingOccurrences(of: "every other", with: "every", options: .caseInsensitive)
            everyOtherWeek = true
        }
        var words = input.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var r = QuickAddResult(title: input)

        // #tags, ~list, !priority
        r.tags = words.filter { $0.hasPrefix("#") && $0.count > 1 }.map { String($0.dropFirst()) }
        if let l = words.first(where: { $0.hasPrefix("~") && $0.count > 1 }) { r.list = String(l.dropFirst()) }
        if let p = words.first(where: { $0.hasPrefix("!") })?.lowercased() {
            r.priority = ["!high", "!h", "!!!", "!3"].contains(p) ? .high
                : ["!medium", "!med", "!m", "!!", "!2"].contains(p) ? .medium
                : ["!low", "!l", "!", "!1"].contains(p) ? .low : .none
        }
        words.removeAll { $0.hasPrefix("#") || $0.hasPrefix("~") || $0.hasPrefix("!") }
        var text = words.joined(separator: " ")

        // Repeat phrases (matched case-insensitively on `text` itself, so ranges stay valid for removal)
        let opts: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let simple: [(String, Recurrence)] = [
            (#"\bevery weekday\b"#, .weekdaysOnly),
            (#"\b(every day|daily)\b"#, Recurrence(frequency: .daily)),
            (#"\b(every week|weekly)\b"#, Recurrence(frequency: .weekly)),
            (#"\b(every month|monthly)\b"#, Recurrence(frequency: .monthly)),
            (#"\b(every year|yearly|annually)\b"#, Recurrence(frequency: .yearly)),
        ]
        for (pattern, rule) in simple {
            if let range = text.range(of: pattern, options: opts) {
                r.recurrence = rule
                text.removeSubrange(range)
                break
            }
        }
        if r.recurrence == nil, let range = text.range(of: #"\bevery (\d+) (day|week|month|year)s?\b"#, options: opts) {
            let parts = text[range].lowercased().split(separator: " ")
            let n = Int(parts[1]) ?? 1
            let freq: Recurrence.Frequency = parts[2].hasPrefix("day") ? .daily : parts[2].hasPrefix("week") ? .weekly : parts[2].hasPrefix("month") ? .monthly : .yearly
            r.recurrence = Recurrence(frequency: freq, interval: n)
            text.removeSubrange(range)
        }
        if r.recurrence == nil,
           let range = text.range(of: #"\bevery ((sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*( and |, ?| )?)+"#, options: opts) {
            let days = text[range].lowercased().replacingOccurrences(of: "every", with: "")
                .replacingOccurrences(of: "and", with: " ")
                .split(whereSeparator: { " ,".contains($0) }).compactMap { weekdayNames[String($0)] }
            if !days.isEmpty {
                r.recurrence = Recurrence(frequency: .weekly, interval: everyOtherWeek ? 2 : 1, weekdays: Array(Set(days)).sorted())
                text.removeSubrange(range)
            }
        }

        // Dates and times ("tomorrow 5pm", "Friday", "Dec 3 at 9")
        let parsed = NaturalDate.parse(text.trimmingCharacters(in: .whitespaces))
        r.title = parsed.title.trimmingCharacters(in: .whitespaces)
        // "Call Dana at 5pm": the time takes its "at" with it.
        if parsed.date != nil, let r2 = r.title.range(of: #"\s+(at|on|by|due)$"#, options: opts) { r.title.removeSubrange(r2) }
        if r.title.isEmpty { r.title = input }
        r.dueDate = parsed.date

        // A repeating task with no date starts at its first occurrence (today if today matches).
        if let rule = r.recurrence {
            let cal = Calendar.current
            let timeSource = r.dueDate
            var start = cal.startOfDay(for: r.dueDate ?? Date())
            if let t = timeSource {
                let c = cal.dateComponents([.hour, .minute], from: t)
                start = cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: start) ?? start
            }
            if !rule.weekdays.isEmpty && !rule.weekdays.contains(cal.component(.weekday, from: start)) {
                start = rule.next(after: start) ?? start
            }
            r.dueDate = start
        }
        if afterDone, r.recurrence != nil { r.recurrence?.fromCompletion = true }
        return r
    }

    /// Creates the task, mirrors it to Apple Reminders and schedules its alert.
    @MainActor @discardableResult
    static func create(_ input: String, in ctx: ModelContext, defaultList: String? = nil, defaultDue: Date? = nil) -> TaskItem {
        // Several lines: the first is the task, the lines under it its checklist ("- socks", "• charger", "[ ] passport").
        let lines = input.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let steps = lines.dropFirst().map { line -> String in
            var l = line
            for p in ["[ ]", "[x]", "- [ ]", "☐", "•", "-", "*"] where l.hasPrefix(p) { l = String(l.dropFirst(p.count)); break }
            if let dot = l.firstIndex(of: "."), l[..<dot].allSatisfy(\.isNumber), !l[..<dot].isEmpty { l = String(l[l.index(after: dot)...]) }
            return l.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        let r = parse(lines.first ?? input)
        let t = TaskItem(title: r.title, dueDate: r.dueDate ?? defaultDue, priority: r.priority)
        if !steps.isEmpty { t.microSteps = steps.map { MicroStep(text: $0, minutes: 5) } }
        t.recurrence = r.recurrence
        t.tags = r.tags
        if let list = r.list ?? defaultList ?? UserDefaults.standard.string(forKey: Prefs.defaultList) { t.listName = list }
        LocationPhrase.apply(to: t, ctx: ctx)              // "…when I leave work", "…when I get home"
        if t.hasDueTime {
            let alert = UserDefaults.standard.integer(forKey: Prefs.defaultAlert)   // unset = 0 = at time
            t.alertOffsetMinutes = alert < 0 ? nil : alert
        }
        ctx.insert(t)
        try? CalendarService.shared.push(t)
        TaskAlerts.schedule(t)
        TaskAutofill.fill(t, explicitList: r.list != nil || defaultList != nil)   // AI fills the rest, in the background
        return t
    }
}

/// Notion-style AI autofill for tasks: a new task gets a time estimate, an energy level and (when you didn't say)
/// the best of your existing lists, filled in quietly a moment after you add it. Uses Apple Intelligence on this
/// device when it can. Never overwrites anything you set. Settings → Customize Keel → Tasks → "AI fills in new tasks".
@MainActor
enum TaskAutofill {
    static let key = "tasks.aiAutofill"
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func fill(_ t: TaskItem, explicitList: Bool) {
        guard on, t.estimatedMinutes == nil, t.title.count >= 3 else { return }
        let lists = Array(Set(((try? t.modelContext?.fetch(FetchDescriptor<TaskItem>())) ?? []).map(\.listName))).sorted()
        let title = t.title
        Task { @MainActor in
            let prompt = """
            For this to-do, reply with exactly three lines and nothing else:
            MINUTES: <realistic minutes to do it, a number>
            ENERGY: <low, medium or high: the focus it needs>
            LIST: <the best fit from these lists, or none: \(lists.joined(separator: ", "))>
            To-do: \(title)
            """
            guard let out = await AIRouter.shared.write(prompt), !t.isDeleted, t.estimatedMinutes == nil else { return }
            for line in out.split(separator: "\n") {
                let p = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                guard p.count == 2 else { continue }
                switch p[0] {
                case "minutes": if let m = Int(p[1].filter(\.isNumber)), m > 0 { t.estimatedMinutes = min(m, 480) }
                case "energy": t.energy = p[1].hasPrefix("low") ? .low : p[1].hasPrefix("high") ? .high : .medium
                case "list":
                    if !explicitList, t.listName == "Inbox", let match = lists.first(where: { $0.lowercased() == p[1] }), match != "Inbox" { t.listName = match }
                default: break
                }
            }
            t.updatedAt = Date()
            try? t.modelContext?.save()
        }
    }
}

// MARK: - Duplicate cleanup

/// Merges exact duplicates of open tasks: same title and same due time (or, without a date, the same reminder).
/// Keeps the copy linked to Apple Reminders (then the oldest) and removes the extra copy from Reminders too,
/// so it can't come back on the next sync.
@MainActor
enum TaskDedupe {
    static func key(_ t: TaskItem) -> String {
        let title = t.title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Same title, same time and the same list: two "Pay rent" tasks in different lists are both kept.
        if let d = t.dueDate { return title + "|" + String(Int(d.timeIntervalSince1970 / 60)) + "|" + t.listName.lowercased() }
        return title + "|nodate|" + (t.ekReminderId ?? t.id.uuidString)
    }

    @discardableResult
    static func run(ctx: ModelContext) -> Int {
        let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        guard open.count > 1 else { return 0 }
        let ordered = open.sorted { a, b in
            if (a.ekReminderId != nil) != (b.ekReminderId != nil) { return a.ekReminderId != nil }
            return a.createdAt < b.createdAt
        }
        var keep: [String: TaskItem] = [:]
        var removed = 0
        for t in ordered {
            let k = key(t)
            guard let kept = keep[k] else { keep[k] = t; continue }
            if kept.notes.isEmpty { kept.notes = t.notes }
            if kept.microSteps.isEmpty { kept.microSteps = t.microSteps }
            if kept.estimatedMinutes == nil { kept.estimatedMinutes = t.estimatedMinutes }
            if let id = t.ekReminderId, id != kept.ekReminderId { CalendarService.shared.removeReminder(id: id) }
            TaskAlerts.cancel(t)
            _ = TaskTrash.keep(t)           // in Recently deleted for 30 days, in case it wasn't really a copy
            ctx.delete(t)
            removed += 1
        }
        if removed > 0 { try? ctx.save() }
        return removed
    }
}

// MARK: - Travelling across time zones

/// Tasks with a date but no time are kept as midnight of that day. Flying west, midnight Tuesday at home is
/// Monday evening where you land, so Tuesday's tasks showed as due Monday. When this device's time zone changes,
/// date-only tasks are moved to midnight of the same calendar day in the new zone. Only open tasks set exactly
/// at midnight in the previous zone are touched, so nothing else moves and running it twice changes nothing.
@MainActor
enum TaskTimeZone {
    private static let key = "tasks.timeZone"

    static func adjustIfMoved(ctx: ModelContext) {
        NSTimeZone.resetSystemTimeZone()               // read the zone the phone is in now, not a cached one
        let now = TimeZone.current
        let stored = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set(now.identifier, forKey: key)
        guard let stored, stored != now.identifier, let old = TimeZone(identifier: stored),
              old.secondsFromGMT() != now.secondsFromGMT() else { return }
        var oldCal = Calendar.current; oldCal.timeZone = old
        let newCal = Calendar.current
        // (Not filtered by "has a time": that's judged by midnight in the *current* zone, so after a flight every
        // date-only task looked timed, like "Mon 9:00 PM". Midnight in the previous zone is what marks them.)
        let tasks = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        var moved = 0
        for t in tasks {
            guard let due = t.dueDate, oldCal.startOfDay(for: due) == due else { continue }
            let day = oldCal.dateComponents([.year, .month, .day], from: due)
            guard let fixed = newCal.date(from: day), fixed != due else { continue }
            t.dueDate = fixed
            moved += 1
        }
        if moved > 0 {
            try? ctx.save()
            TaskAlerts.rescheduleAll(tasks)          // their 9 AM alerts follow them
        }
    }
}

/// Tasks you skipped on the Next step today. Cleared each new day.
@MainActor @Observable
final class NextSkip {
    static let shared = NextSkip()
    private(set) var revision = 0
    private var key: String { "next.skip." + ISO8601DateFormatter.dateOnly.string(from: Date()) }
    /// Today works itself out again (an event moved, your energy changed).
    func touch() { revision += 1 }
    var ids: Set<UUID> { Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:))) }
    func add(_ id: UUID) {
        var s = UserDefaults.standard.stringArray(forKey: key) ?? []
        if !s.contains(id.uuidString) { s.append(id.uuidString) }
        UserDefaults.standard.set(s, forKey: key)
        revision += 1
    }
}
