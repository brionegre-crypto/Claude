import Foundation
import SwiftData

/// An Apple Reminders item as plain values, read from EventKit on the main thread so the matching against every
/// Keel task can run off it.
struct ReminderSnap {
    let id: String
    let title: String?
    let isCompleted: Bool
    let completionDate: Date?
    let due: Date?
    let modified: Date?
    let calendarTitle: String?
    let notes: String?
    let priority: TaskPriority
    let recurrence: Recurrence?
}

/// Task database work done off the main thread, with its own context on the shared store (like MailStore).
/// The Reminders sync used to walk every task on the screen's thread each time anything changed in Reminders:
/// the "Reminders" and "Task alerts" freezes in Slow moments (build 277). Now the matching and writing happen
/// here, saved once, and open screens update in one go.
@ModelActor
actor TaskStore {
    struct ReminderOutcome {
        var allIds: Set<UUID> = []
        /// Linked tasks whose reminder wasn't in the fetch: reminder id → task id. Removed only after EventKit
        /// confirms the reminder is really gone (a failed fetch must never wipe tasks).
        var missing: [String: UUID] = [:]
        /// Tasks to send to Reminders: changed in Keel since, or not in Reminders yet.
        var toPush: [UUID] = []
        /// Something in Keel's tasks actually changed.
        var changed = false
    }

    /// Two-way Reminders matching. Whichever side changed last wins; new reminders become tasks; a task that lost
    /// its link is matched by title and time instead of copied again. Same rules as before, just off the main thread.
    func applyReminders(_ reminders: [ReminderSnap], lists: [String], defaultList: String?) -> ReminderOutcome {
        var out = ReminderOutcome()
        let tasks = (try? modelContext.fetch(FetchDescriptor<TaskItem>())) ?? []
        out.allIds = Set(tasks.map(\.id))
        let byId = Dictionary(tasks.compactMap { t in t.ekReminderId.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
        func key(_ title: String, _ due: Date?) -> String {
            title.lowercased().trimmingCharacters(in: .whitespaces) + "|" + (due.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "-")
        }
        var unlinked: [String: TaskItem] = [:]
        for t in tasks where t.ekReminderId == nil && !t.isDone { unlinked[key(t.title, t.dueDate)] = t }

        var seen = Set<String>()
        var push: [UUID] = []
        var changed = false
        for r in reminders {
            guard seen.insert(r.id).inserted else { continue }
            if let t = byId[r.id] {
                let rModified = r.modified ?? .distantPast
                if rModified.timeIntervalSince(t.updatedAt) > 1 {          // changed in Reminders → update Keel
                    t.title = r.title ?? t.title
                    t.isDone = r.isCompleted
                    t.completedAt = r.completionDate
                    t.dueDate = r.due
                    t.listName = CalendarService.listAfterPull(keel: t.listName, reminders: r.calendarTitle, lists: lists, defaultList: defaultList)
                    t.notes = r.notes ?? t.notes
                    t.priority = r.priority
                    t.recurrence = r.recurrence
                    t.updatedAt = rModified
                    changed = true
                } else if t.updatedAt.timeIntervalSince(rModified) > 1 {   // changed in Keel → update Reminders
                    push.append(t.id)
                }
            } else if !r.isCompleted, let t = unlinked.removeValue(forKey: key(r.title ?? "Untitled", r.due)) {
                t.ekReminderId = r.id
                t.updatedAt = r.modified ?? Date()
                changed = true
            } else if !r.isCompleted {
                let t = TaskItem(title: r.title ?? "Untitled", dueDate: r.due, priority: r.priority)
                t.recurrence = r.recurrence
                t.ekReminderId = r.id
                t.listName = r.calendarTitle ?? t.listName
                t.notes = r.notes ?? ""
                t.updatedAt = r.modified ?? Date()
                modelContext.insert(t)
                changed = true
            }
        }
        for t in tasks {
            if let id = t.ekReminderId {
                if !seen.contains(id) { out.missing[id] = t.id }
            } else if !t.isDone {
                push.append(t.id)                                        // Keel-only task → create its reminder
            }
        }
        out.toPush = push
        out.changed = changed
        if changed { try? modelContext.save() }
        return out
    }

    /// Removes tasks whose reminder was deleted in the Reminders app.
    func delete(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let gone = (try? modelContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        for t in gone { modelContext.delete(t) }
        try? modelContext.save()
    }
}
