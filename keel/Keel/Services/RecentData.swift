import Foundation
import SwiftData

/// Reads only the days a job needs, straight from the database. Widgets, the watch and medicine checks used to load
/// everything ever logged and then keep today's.
enum RecentData {
    private static var today: Date { Calendar.current.startOfDay(for: Date()) }

    static func doses(_ ctx: ModelContext, since: Date? = nil) -> [MedDose] {
        let from = since ?? today
        return (try? ctx.fetch(FetchDescriptor<MedDose>(predicate: #Predicate { $0.day >= from }))) ?? []
    }

    static func habitLogs(_ ctx: ModelContext, since: Date? = nil) -> [HabitLog] {
        let from = since ?? today
        return (try? ctx.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.day >= from }))) ?? []
    }

    static func focus(_ ctx: ModelContext, since: Date? = nil) -> [FocusSession] {
        let from = since ?? today
        return (try? ctx.fetch(FetchDescriptor<FocusSession>(predicate: #Predicate { $0.startedAt >= from }))) ?? []
    }

    static func checkIns(_ ctx: ModelContext, since: Date? = nil) -> [CheckIn] {
        let from = since ?? today
        return (try? ctx.fetch(FetchDescriptor<CheckIn>(predicate: #Predicate { $0.day >= from }))) ?? []
    }

    /// Finished today, plus repeating tasks ticked today (those stay open for their next time).
    static func tasksDoneToday(_ ctx: ModelContext, open: [TaskItem]) -> Int {
        let cal = Calendar.current
        var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone }, sortBy: [SortDescriptor(\TaskItem.completedAt, order: .reverse)])
        d.fetchLimit = 300
        let finished = (try? ctx.fetch(d)) ?? []
        func today(_ date: Date?) -> Bool { date.map { cal.isDateInToday($0) } ?? false }
        return (finished + open).filter { today($0.completedAt) || today($0.lastCompletedOccurrence) }.count
    }

    /// Unread mail still in the inbox, most important first, without loading the whole mailbox.
    static func unread(_ ctx: ModelContext, limit: Int = 300) -> [EmailMessage] {
        var d = FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isRead && !$0.isArchived },
                                              sortBy: [SortDescriptor(\EmailMessage.priorityScore, order: .reverse)])
        d.fetchLimit = limit
        return (try? ctx.fetch(d)) ?? []
    }

    static func mail(_ ctx: ModelContext, days: Double) -> [EmailMessage] {
        let since = Date().addingTimeInterval(-days * 86_400)
        return (try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.receivedAt > since },
                                                             sortBy: [SortDescriptor(\EmailMessage.receivedAt, order: .reverse)]))) ?? []
    }
}
