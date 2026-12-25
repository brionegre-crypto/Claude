import Foundation
import EventKit
import SwiftData
import CoreLocation
import UIKit

/// TickTick-style sync: EventKit sees EVERY calendar the user has on the device —
/// iCloud, Google, Outlook/Exchange, Yahoo, subscribed (.ics) — plus all Apple Reminders lists.
/// Two-way: Keel tasks ⇄ Apple Reminders, Keel time-blocks → a "Keel" calendar.
@MainActor
final class CalendarService {
    static let shared = CalendarService()
    let store = EKEventStore()
    // Read from iOS straight away (they used to start as "no" until the first sync asked, so Today, the calendar and
    // widgets opened empty for a moment).
    private(set) var hasCalendarAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var hasReminderAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess

    func requestAccess() async {
        hasCalendarAccess = (try? await store.requestFullAccessToEvents()) ?? false
        hasReminderAccess = (try? await store.requestFullAccessToReminders()) ?? false
        invalidateEvents()          // what we can see may have just changed
    }

    // MARK: Calendars

    var allCalendars: [EKCalendar] { store.calendars(for: .event) }

    /// Calendars and reminder lists you turned off (Settings → Calendars, or setup). Their events and reminders
    /// stay out of Keel everywhere: Today, planning, free time, Tasks. Nothing is changed in the calendar itself.
    static let hiddenKey = "calendar.hidden"
    static let hiddenListsKey = "reminders.hidden"
    static func ids(_ key: String) -> Set<String> {
        Set((UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").map(String.init))
    }
    static func setOn(_ on: Bool, id: String, key: String) {
        var h = ids(key)
        if on { h.remove(id) } else { h.insert(id) }
        UserDefaults.standard.set(h.sorted().joined(separator: ","), forKey: key)
        shared.invalidateEvents()
    }
    /// Probably someone else's: subscribed, or one you can't edit (shared with you read-only).
    static func looksShared(_ c: EKCalendar) -> Bool { c.type == .subscription || !c.allowsContentModifications }

    /// Calendars grouped by account (iCloud / Gmail / Exchange …) for the settings screen.
    var calendarsBySource: [(source: String, calendars: [EKCalendar])] {
        Dictionary(grouping: allCalendars, by: { $0.source.title })
            .map { ($0.key, $0.value.sorted { $0.title < $1.title }) }
            .sorted { $0.source < $1.source }
    }

    func events(from start: Date, to end: Date, calendars: [EKCalendar]? = nil) -> [EKEvent] {
        guard hasCalendarAccess else { return [] }
        // Screens ask for the same day many times while they redraw; reading EventKit each time made scrolling
        // and taps stutter. Cache briefly, and drop the cache whenever any calendar changes.
        // Keyed to the minute: screens asking for "from now" used a new key every redraw and never hit the cache.
        let hiddenRaw = UserDefaults.standard.string(forKey: Self.hiddenKey) ?? ""
        let key = calendars == nil ? "\(Int(start.timeIntervalSince1970 / 60))|\(Int(end.timeIntervalSince1970 / 60))|\(hiddenRaw)" : nil
        if let key, let hit = cache[key], Date().timeIntervalSince(hit.at) < 20 { return hit.events }
        var calendars = calendars
        if calendars == nil, !hiddenRaw.isEmpty {
            let off = Self.ids(Self.hiddenKey)
            let on = allCalendars.filter { !off.contains($0.calendarIdentifier) }
            if on.isEmpty { return [] }
            calendars = on
        }
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        let result = Self.mergeDuplicates(store.events(matching: pred)).sorted { $0.startDate < $1.startDate }
        if let key {
            if cache.count > 60 { cache.removeAll() }
            cache[key] = (Date(), result)
        }
        return result
    }

    private var cache: [String: (at: Date, events: [EKEvent])] = [:]
    private var changeObserver: NSObjectProtocol?

    /// Forget cached events (any calendar changed, here or in another app).
    func invalidateEvents() { cache.removeAll(); reminderListCache = nil }

    init() {
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { CalendarService.shared.invalidateEvents() }
        }
    }

    /// The same event often lives in two calendars (an invite accepted in both Google and iCloud, a shared
    /// calendar plus your own copy). Show it once: same title, start and end. Keeps the copy you can edit.
    static func mergeDuplicates(_ events: [EKEvent]) -> [EKEvent] {
        var best: [String: EKEvent] = [:]
        var order: [String] = []
        for e in events {
            let title = (e.title ?? "").lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let key = "\(title)|\(Int(e.startDate.timeIntervalSince1970))|\(Int(e.endDate.timeIntervalSince1970))|\(e.isAllDay)"
            if let current = best[key] {
                let better = ((e.calendar?.allowsContentModifications ?? false) && !(current.calendar?.allowsContentModifications ?? false))
                    || (e.calendar?.type != .subscription && current.calendar?.type == .subscription)
                if better { best[key] = e }
            } else {
                best[key] = e
                order.append(key)
            }
        }
        return order.compactMap { best[$0] }
    }

    func todaysEvents() -> [EKEvent] {
        let start = Calendar.current.startOfDay(for: Date())
        return events(from: start, to: Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
    }

    /// Free gaps between events today, for AI planning and "what can I do in 25 min?"
    func freeSlots(minMinutes: Int = 15, from: Date = Date(), until endHour: Int = 18) -> [DateInterval] {
        let end = Calendar.current.date(bySettingHour: endHour, minute: 0, second: 0, of: from) ?? from
        guard end > from else { return [] }
        var cursor = from
        var gaps: [DateInterval] = []
        for e in events(from: from, to: end) where !e.isAllDay && CalendarRoles.busy(e) {      // shared calendars block time too
            if e.startDate.timeIntervalSince(cursor) >= Double(minMinutes * 60) {
                gaps.append(DateInterval(start: cursor, end: e.startDate))
            }
            cursor = max(cursor, e.endDate)
        }
        if end.timeIntervalSince(cursor) >= Double(minMinutes * 60) { gaps.append(DateInterval(start: cursor, end: end)) }
        return gaps
    }

    /// A dedicated "Keel" calendar for focus blocks so they show up in every calendar app (and Claude Duet).
    func keelCalendar() throws -> EKCalendar {
        if let c = allCalendars.first(where: { $0.title == "Keel" }) { return c }
        let cal = EKCalendar(for: .event, eventStore: store)
        cal.title = "Keel"
        cal.cgColor = UIColor.systemIndigo.cgColor
        cal.source = store.defaultCalendarForNewEvents?.source ?? store.sources.first { $0.sourceType == .local }
        try store.saveCalendar(cal, commit: true)
        return cal
    }

    func timeBlock(_ task: TaskItem, start: Date, minutes: Int) throws {
        let home = try keelCalendar()
        removeTimeBlocks(for: task, upcomingOnly: true)          // moved to a new time: the old block goes
        let e = EKEvent(eventStore: store)
        e.calendar = home
        e.title = "◆ \(task.title)"
        e.startDate = start
        e.endDate = start.addingTimeInterval(Double(minutes * 60))
        e.notes = "keel-task:\(task.id.uuidString)"
        try store.save(e, span: .thisEvent); invalidateEvents()
        task.scheduledBlockStart = start
    }

    /// Removes a task's focus blocks from the Keel calendar: all of them (task deleted) or just the ones that
    /// haven't started yet (task finished early), so your calendar doesn't keep showing time for it.
    func removeTimeBlocks(for task: TaskItem, upcomingOnly: Bool) {
        guard task.scheduledBlockStart != nil, hasCalendarAccess,
              let keel = allCalendars.first(where: { $0.title == "Keel" }) else { return }
        let now = Date()
        let from = upcomingOnly ? now : now.addingTimeInterval(-86_400)
        let tag = "keel-task:\(task.id.uuidString)"
        let events = store.events(matching: store.predicateForEvents(withStart: from, end: now.addingTimeInterval(90 * 86_400), calendars: [keel]))
        var removed = false
        for e in events where (e.notes ?? "").contains(tag) && (!upcomingOnly || e.startDate > now) {
            try? store.remove(e, span: .thisEvent, commit: false); removed = true
        }
        if removed { try? store.commit(); invalidateEvents() }
        if !upcomingOnly || (task.scheduledBlockStart ?? .distantPast) > now { task.scheduledBlockStart = nil }
    }

    // MARK: Editing events (calendar tab)

    /// Drag-to-reschedule: keeps the event's length, moves only this occurrence of a repeating event.
    func move(_ event: EKEvent, to start: Date) throws {
        guard event.calendar?.allowsContentModifications == true else { throw CalendarError.readOnly }
        let length = event.endDate.timeIntervalSince(event.startDate)
        event.startDate = start
        event.endDate = start.addingTimeInterval(length)
        try store.save(event, span: .thisEvent); invalidateEvents()
    }

    func delete(_ event: EKEvent) throws {
        guard event.calendar?.allowsContentModifications == true else { throw CalendarError.readOnly }
        try store.remove(event, span: .thisEvent); invalidateEvents()
    }

    enum CalendarError: Error { case readOnly }

    // MARK: Reminders (two-way)

    /// Asked on every Tasks redraw (list chips); each call went to the calendar daemon. Kept until a calendar changes.
    var reminderLists: [EKCalendar] {
        if let r = reminderListCache { return r }
        let r = store.calendars(for: .reminder)
        reminderListCache = r
        return r
    }
    private var reminderListCache: [EKCalendar]?

    func fetchReminders() async -> [EKReminder] {
        guard hasReminderAccess else { return [] }
        let off = Self.ids(Self.hiddenListsKey)
        let lists = off.isEmpty ? nil : reminderLists.filter { !off.contains($0.calendarIdentifier) }
        if let lists, lists.isEmpty { return [] }
        let pred = store.predicateForReminders(in: lists)
        return await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { cont.resume(returning: $0 ?? []) }
        }
    }

    /// Two-way sync with Apple Reminders. Whichever side changed last wins; a reminder deleted in the
    /// Reminders app is removed from Keel; tasks made in Keel are created in Reminders.
    func syncReminders(tasks: [TaskItem], insert: (TaskItem) -> Void, delete: (TaskItem) -> Void) async {
        guard hasReminderAccess, RemindersBridge.isThisDevice, !KeelRuntime.isDemo else { return }   // demo data stays out of Reminders
        // Retry anything that didn't make it last time.
        let failed = ReminderFailures.ids
        if !failed.isEmpty {
            for t in tasks where failed.contains(t.id) { try? push(t) }
            ReminderFailures.keepOnly(Set(tasks.map(\.id)))
        }
        let reminders = await fetchReminders()
        let byId = Dictionary(tasks.compactMap { t in t.ekReminderId.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        // A Keel task that lost its link (e.g. a sync was interrupted) is matched by title and time instead of copied again.
        func key(_ title: String, _ due: Date?) -> String {
            title.lowercased().trimmingCharacters(in: .whitespaces) + "|" + (due.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "-")
        }
        var unlinked: [String: TaskItem] = [:]
        for t in tasks where t.ekReminderId == nil && !t.isDone { unlinked[key(t.title, t.dueDate)] = t }

        for r in reminders {
            guard !seen.contains(r.calendarItemIdentifier) else { continue }
            seen.insert(r.calendarItemIdentifier)
            if let t = byId[r.calendarItemIdentifier] {
                let rModified = r.lastModifiedDate ?? .distantPast
                if rModified.timeIntervalSince(t.updatedAt) > 1 {          // changed in Reminders → update Keel
                    t.title = r.title ?? t.title
                    t.isDone = r.isCompleted
                    t.completedAt = r.completionDate
                    t.dueDate = Self.date(from: r.dueDateComponents)
                    t.listName = Self.listAfterPull(keel: t.listName, reminders: r.calendar?.title, lists: reminderLists.map(\.title),
                                                    defaultList: store.defaultCalendarForNewReminders()?.title)
                    t.notes = r.notes ?? t.notes
                    t.priority = Self.priority(fromEK: r.priority)
                    t.recurrence = r.recurrenceRules?.first.flatMap(Recurrence.init(ek:))
                    t.updatedAt = rModified
                } else if t.updatedAt.timeIntervalSince(rModified) > 1 {   // changed in Keel → update Reminders
                    try? push(t)
                }
            } else if !r.isCompleted, let t = unlinked.removeValue(forKey: key(r.title ?? "Untitled", Self.date(from: r.dueDateComponents))) {
                t.ekReminderId = r.calendarItemIdentifier
                t.updatedAt = r.lastModifiedDate ?? Date()
            } else if !r.isCompleted {
                let t = TaskItem(title: r.title ?? "Untitled", dueDate: Self.date(from: r.dueDateComponents),
                                 priority: Self.priority(fromEK: r.priority))
                t.recurrence = r.recurrenceRules?.first.flatMap(Recurrence.init(ek:))
                t.ekReminderId = r.calendarItemIdentifier
                t.listName = r.calendar?.title ?? t.listName
                t.notes = r.notes ?? ""
                t.updatedAt = r.lastModifiedDate ?? Date()
                insert(t)
            }
        }
        // Deleted in Reminders → delete in Keel (double-checked so a failed fetch can never wipe tasks).
        let offLists = Self.ids(Self.hiddenListsKey)
        for t in tasks {
            guard let id = t.ekReminderId, !seen.contains(id) else { continue }
            if let item = store.calendarItem(withIdentifier: id) {
                // In a list you turned off: the reminder stays in Reminders, Keel just stops showing it.
                if let cal = item.calendar, offLists.contains(cal.calendarIdentifier) { delete(t) }
                continue
            }
            delete(t)
        }
        // Keel-only tasks → create reminders
        for t in tasks where t.ekReminderId == nil && !t.isDone { try? push(t) }
    }

    /// The same two-way sync, with the matching against every task done off the main thread (TaskStore).
    /// Here: only EventKit (reading reminders, the deleted-for-real check, writing the few that changed in Keel).
    /// Returns whether any of Keel's tasks changed.
    func syncReminders(worker: TaskStore, ctx: ModelContext) async -> Bool {
        guard hasReminderAccess, RemindersBridge.isThisDevice, !KeelRuntime.isDemo else { return false }   // demo data stays out of Reminders
        // Retry anything that didn't make it last time.
        let failed = Array(ReminderFailures.ids)
        if !failed.isEmpty {
            let retry = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { failed.contains($0.id) }))) ?? []
            for t in retry { try? push(t) }
        }
        let reminders = await fetchReminders()
        let snaps = reminders.map { r in
            ReminderSnap(id: r.calendarItemIdentifier, title: r.title, isCompleted: r.isCompleted, completionDate: r.completionDate,
                         due: Self.date(from: r.dueDateComponents), modified: r.lastModifiedDate, calendarTitle: r.calendar?.title,
                         notes: r.notes, priority: Self.priority(fromEK: r.priority),
                         recurrence: r.recurrenceRules?.first.flatMap(Recurrence.init(ek:)))
        }
        let lists = reminderLists.map(\.title)
        let defaultList = store.defaultCalendarForNewReminders()?.title
        let out = await worker.applyReminders(snaps, lists: lists, defaultList: defaultList)
        if !failed.isEmpty { ReminderFailures.keepOnly(out.allIds) }
        // Once: tasks Keel put in your default Reminders list (often shared with family) move to Keel's own list.
        let movedKey = "reminders.movedPrivate.v1"
        if !UserDefaults.standard.bool(forKey: movedKey), let def = store.defaultCalendarForNewReminders() {
            let inDefault = Set(reminders.filter { $0.calendar?.calendarIdentifier == def.calendarIdentifier }.map(\.calendarItemIdentifier))
            if !inDefault.isEmpty {
                let linked = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.ekReminderId != nil }))) ?? []
                for t in linked where t.listName != def.title && inDefault.contains(t.ekReminderId ?? "") { try? push(t) }
            }
            UserDefaults.standard.set(true, forKey: movedKey)
        }
        // Deleted in Reminders → delete in Keel (double-checked so a failed fetch can never wipe tasks).
        let offLists = Self.ids(Self.hiddenListsKey)
        let gone = out.missing.filter { m in
            guard let item = store.calendarItem(withIdentifier: m.key) else { return true }
            return item.calendar.map { offLists.contains($0.calendarIdentifier) } ?? false      // list turned off: Keel's copy only
        }.map(\.value)
        if !gone.isEmpty { await worker.delete(gone) }
        // Changed in Keel, or Keel-only → Reminders. Usually none or a handful.
        if !out.toPush.isEmpty {
            let ids = out.toPush
            let send = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
            for t in send { try? push(t) }
        }
        return out.changed || !gone.isEmpty
    }

    /// The list a task should be in after reading its reminder. A Keel list that doesn't exist in Reminders is kept:
    /// such a task's reminder sits in your default list, and copying that name back moved it out of its Keel list
    /// (and out of any routine that list feeds). Moving a reminder into a real list in Reminders still moves the task.
    nonisolated static func listAfterPull(keel: String, reminders: String?, lists: [String], defaultList: String?) -> String {
        guard let reminders, reminders != keel else { return keel }
        if (reminders == defaultList || reminders == privateListName) && !lists.contains(keel) { return keel }
        return reminders
    }

    /// Sends a task to Apple Reminders. Only the device that runs the Reminders sync does this (normally your
    /// iPhone): a reminder's id differs from device to device, so iPad or Mac writing too made duplicates.
    /// Other devices' changes reach Reminders on that device's next sync. A failure is remembered and retried,
    /// and Tasks says so, instead of the task silently never reaching Reminders.
    func push(_ t: TaskItem) throws {
        guard hasReminderAccess, RemindersBridge.isThisDevice, !KeelRuntime.isDemo,
              !ReminderFailures.keptLocal.contains(t.id.uuidString) else { return }
        do {
            try pushNow(t)
            ReminderFailures.clear(t.id)
        } catch {
            ReminderFailures.add(t.id, reason: Self.plainReason(error))
            throw error
        }
    }

    /// Lists a Keel task may be written to: not the ones you turned off (a task there would vanish from Keel).
    private var usableLists: [EKCalendar] {
        let off = Self.ids(Self.hiddenListsKey)
        return off.isEmpty ? reminderLists : reminderLists.filter { !off.contains($0.calendarIdentifier) }
    }

    /// Keel's own Reminders list, only yours. Tasks whose Keel list has no Reminders list of the same name go
    /// here, never into your default Reminders list: that one is often shared with family, and everyone on a
    /// shared list gets your tasks and their alerts. Only a list you pick by name (~Family) is shared on purpose.
    nonisolated static let privateListName = "Keel"
    private func privateList() -> EKCalendar? {
        if let c = reminderLists.first(where: { $0.title == Self.privateListName && $0.allowsContentModifications }) { return c }
        let cal = EKCalendar(for: .reminder, eventStore: store)
        cal.title = Self.privateListName
        cal.cgColor = UIColor.systemIndigo.cgColor
        guard let source = store.defaultCalendarForNewReminders()?.source
                ?? store.sources.first(where: { $0.sourceType == .calDAV || $0.sourceType == .local }) else { return nil }
        cal.source = source
        do { try store.saveCalendar(cal, commit: true) } catch { return nil }
        reminderListCache = nil
        return cal
    }

    private func pushNow(_ t: TaskItem) throws {
        let r: EKReminder
        if let id = t.ekReminderId, let existing = store.calendarItem(withIdentifier: id) as? EKReminder {
            r = existing
        } else {
            r = EKReminder(eventStore: store)
            r.calendar = usableLists.first { $0.title == t.listName } ?? privateList() ?? store.defaultCalendarForNewReminders()
        }
        if let list = usableLists.first(where: { $0.title == t.listName }), list != r.calendar { r.calendar = list }
        // Sitting in your default Reminders list only because its Keel list has no Reminders list (how Keel used to
        // do it): move it to Keel's private list, so people that default list is shared with stop seeing it.
        else if let def = store.defaultCalendarForNewReminders(), r.calendar?.calendarIdentifier == def.calendarIdentifier,
                def.title != t.listName, let mine = privateList() { r.calendar = mine }
        // A list Reminders won't let Keel write to (shared read-only, a work account, or deleted): use Keel's own
        // list (or your default, or any list that accepts changes) instead of failing every time.
        if r.calendar == nil || r.calendar?.allowsContentModifications == false {
            r.calendar = privateList()
                ?? [store.defaultCalendarForNewReminders()].compactMap { $0 }.first(where: \.allowsContentModifications)
                ?? reminderLists.first(where: \.allowsContentModifications)
        }
        r.title = t.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : t.title
        r.notes = t.notes
        r.isCompleted = t.isDone
        r.priority = [0, 9, 5, 1][t.priority.rawValue]
        // Date-only tasks stay date-only in Reminders (no "12:00 AM").
        let fields: Set<Calendar.Component> = t.hasDueTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        r.dueDateComponents = t.dueDate.map { Calendar.current.dateComponents(fields, from: $0) }
        r.recurrenceRules = t.recurrence.map { [$0.ekRule] }
        // Reminders won't save a repeating reminder without a date: repeating tasks with no date start today.
        if r.recurrenceRules?.isEmpty == false, r.dueDateComponents == nil {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        }
        // Location reminder → a Reminders location alarm (fires even when Keel is closed).
        r.alarms?.filter { $0.structuredLocation != nil }.forEach { r.removeAlarm($0) }
        if let name = t.locationName, let lat = t.latitude, let lon = t.longitude {
            let place = EKStructuredLocation(title: name)
            place.geoLocation = CLLocation(latitude: lat, longitude: lon)
            place.radius = 150
            let alarm = EKAlarm()
            alarm.structuredLocation = place
            alarm.proximity = t.remindOnArrive ? .enter : .leave
            r.addAlarm(alarm)
        }
        try store.save(r, commit: true)
        t.ekReminderId = r.calendarItemIdentifier
        t.updatedAt = r.lastModifiedDate ?? Date()     // both sides now agree, so the next sync leaves it alone
    }

    /// Removes one reminder by its id (used to clear an exact duplicate).
    func removeReminder(id: String) {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        try? store.remove(r, commit: true)
    }

    /// What went wrong, in words a person can act on.
    static func plainReason(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == EKErrorDomain, let code = EKError.Code(rawValue: ns.code) {
            switch code {
            case .calendarReadOnly, .calendarDoesNotAllowReminders: return "Its Reminders list doesn't accept changes"
            case .calendarIsImmutable: return "Its Reminders list can't be changed"
            case .noStartDate, .noEndDate, .datesInverted: return "Its date isn't valid for Reminders"
            case .recurringReminderRequiresDueDate: return "It repeats but has no date"
            case .structuredLocationsNotSupported: return "Its list doesn't support location reminders"
            case .objectBelongsToDifferentStore: return "Reminders needs a fresh sync"
            default: break
            }
        }
        return ns.localizedDescription
    }

    /// Removes many reminders with one save to Reminders.
    func removeReminders(ids: [String]) {
        guard !ids.isEmpty else { return }
        var removed = false
        for id in ids {
            guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { continue }
            if (try? store.remove(r, commit: false)) != nil { removed = true }
        }
        if removed { try? store.commit() }
    }

    /// Deletes a whole list from Apple Reminders (with whatever is left in it). Not the default list, and only lists
    /// Reminders lets you change. True if it was removed.
    @discardableResult
    func removeReminderList(named name: String) -> Bool {
        guard let cal = reminderLists.first(where: { $0.title == name }), cal.allowsContentModifications,
              cal.calendarIdentifier != store.defaultCalendarForNewReminders()?.calendarIdentifier else { return false }
        do {
            try store.removeCalendar(cal, commit: true)
            reminderListCache = nil
            return true
        } catch { return false }
    }

    func removeReminder(for t: TaskItem) {
        guard let id = t.ekReminderId, let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        try? store.remove(r, commit: true)
    }

    /// DateComponents.date is nil unless a calendar is attached, which EventKit doesn't guarantee.
    static func date(from comps: DateComponents?) -> Date? {
        guard let comps else { return nil }
        return Calendar.current.date(from: comps)
    }

    private static func priority(fromEK p: Int) -> TaskPriority {
        switch p { case 1...4: .high; case 5: .medium; case 6...9: .low; default: .none }
    }
}

// MARK: - Recurrence ⇄ EventKit

extension Recurrence {
    var ekRule: EKRecurrenceRule {
        let freq: EKRecurrenceFrequency = switch frequency { case .daily: .daily; case .weekly: .weekly; case .monthly: .monthly; case .yearly: .yearly }
        let days = weekdays.compactMap { EKWeekday(rawValue: $0) }.map { EKRecurrenceDayOfWeek($0) }
        return EKRecurrenceRule(recurrenceWith: freq, interval: max(interval, 1),
                                daysOfTheWeek: days.isEmpty ? nil : days, daysOfTheMonth: nil, monthsOfTheYear: nil,
                                weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil,
                                end: endDate.map { EKRecurrenceEnd(end: $0) })
    }

    init?(ek rule: EKRecurrenceRule) {
        let f: Frequency
        switch rule.frequency {
        case .daily: f = .daily
        case .weekly: f = .weekly
        case .monthly: f = .monthly
        case .yearly: f = .yearly
        @unknown default: return nil
        }
        self.init(frequency: f, interval: rule.interval,
                  weekdays: (rule.daysOfTheWeek ?? []).map { $0.dayOfTheWeek.rawValue },
                  endDate: rule.recurrenceEnd?.endDate)
    }
}


/// With iCloud sync, tasks already reach every device. Apple Reminders syncs through iCloud on its own too,
/// so only one device links the two (your iPhone by default); otherwise each device would copy them again.
@MainActor
/// Tasks that couldn't be saved to Apple Reminders yet (retried on every sync; Tasks shows a note while any remain).
enum ReminderFailures {
    static let key = "reminders.failed"
    static var ids: Set<UUID> {
        Set((UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }
    private static func store(_ s: Set<UUID>) {
        UserDefaults.standard.set(s.map(\.uuidString).sorted().joined(separator: ","), forKey: key)
    }
    static func add(_ id: UUID, reason: String? = nil) {
        var s = ids; if s.insert(id).inserted { store(s) }
        if let reason { var r = reasons; r[id.uuidString] = reason; UserDefaults.standard.set(r, forKey: reasonsKey) }
    }
    static func clear(_ id: UUID) {
        var s = ids; if s.remove(id) != nil { store(s) }
        var r = reasons; if r.removeValue(forKey: id.uuidString) != nil { UserDefaults.standard.set(r, forKey: reasonsKey) }
    }
    /// Why each task didn't reach Reminders (shown next to it so you can fix it).
    static let reasonsKey = "reminders.failed.reasons"
    static var reasons: [String: String] { UserDefaults.standard.dictionary(forKey: reasonsKey) as? [String: String] ?? [:] }
    /// Keep the task in Keel only: stop retrying and stop warning.
    static func keepInKeel(_ id: UUID) { clear(id); var k = keptLocal; k.insert(id.uuidString); UserDefaults.standard.set(Array(k), forKey: "reminders.keptLocal") }
    static var keptLocal: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "reminders.keptLocal") ?? []) }
    static func keepOnly(_ alive: Set<UUID>) { let s = ids.intersection(alive); if s != ids { store(s) } }
}

enum RemindersBridge {
    static let key = "reminders.bridge"
    static var isThisDevice: Bool {
        get {
            if let v = UserDefaults.standard.object(forKey: key) as? Bool { return v }
            return UIDevice.current.userInterfaceIdiom == .phone
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
