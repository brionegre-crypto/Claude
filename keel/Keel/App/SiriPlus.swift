import AppIntents
import CoreSpotlight
import SwiftData

// MARK: - Siri (with Apple Intelligence), Spotlight and Shortcuts: routines, checklists, and your things by name
//
// Your open tasks, pages and routines are indexed (on this iPhone) so Siri and Spotlight can find them by what
// they are, not just their exact title ("my bathroom checklist", "the shed job"). Two more actions:
// "Make a checklist in Keel" (the Captain writes the steps and saves them for today) and "Start a routine".

struct RoutineEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Routine"
    static let defaultQuery = RoutineEntityQuery()
    let id: UUID
    let name: String
    let detail: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }
    init(_ r: Routine) {
        id = r.id; name = r.name
        let days = (r.days ?? []).map { Calendar.current.weekdaySymbols[$0 - 1] }.joined(separator: ", ")
        detail = "\(r.steps.count) steps" + (days.isEmpty ? "" : " · \(days)")
    }
}

struct RoutineEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [RoutineEntity] {
        await MainActor.run { RoutineStore.all.filter { identifiers.contains($0.id) }.map(RoutineEntity.init) }
    }
    func entities(matching string: String) async throws -> [RoutineEntity] {
        await MainActor.run { RoutineStore.all.filter { $0.name.localizedCaseInsensitiveContains(string) }.map(RoutineEntity.init) }
    }
    func suggestedEntities() async throws -> [RoutineEntity] {
        await MainActor.run { RoutineStore.all.map(RoutineEntity.init) }
    }
}

struct StartRoutineIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a Routine"
    static let description: IntentDescription = "Starts one of your Keel routines or theme days, step by step."
    static let openAppWhenRun = true
    @Parameter(title: "Routine") var routine: RoutineEntity

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        RoutineLaunch.shared.start(routine.id)
        return .result(dialog: "Starting \(routine.name).")
    }
}

struct MakeChecklistIntent: AppIntent {
    static let title: LocalizedStringResource = "Make a Checklist"
    static let description: IntentDescription = "Tell the Captain a job (\"clean out my shed\") and get a step-by-step checklist, saved as one task for today."
    @Parameter(title: "Job", requestValueDialog: "What do you need to get done?") var job: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let d = await ChecklistAI.make(job)
        let t = ChecklistSave.asTask(d, due: Calendar.current.startOfDay(for: Date()), ctx: KeelStore.container.mainContext)
        let first = d.items.prefix(3).joined(separator: ", then ")
        return .result(dialog: "Saved \(t.title) for today with \(d.items.count) steps. Start with: \(first).")
    }
}

/// Keeps Siri's and Spotlight's index of your tasks, pages and routines current (on this iPhone, at most hourly).
@MainActor
enum SiriIndex {
    static func refresh(ctx: ModelContext) async {
        var tasksD = FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone })
        tasksD.fetchLimit = 500
        let tasks = ((try? ctx.fetch(tasksD)) ?? []).map { TaskEntity(id: $0.id, title: $0.title) }
        var notesD = FetchDescriptor<Note>(predicate: #Predicate { !$0.isTemplate && !$0.isLocked }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        notesD.fetchLimit = 300
        let notes = ((try? ctx.fetch(notesD)) ?? []).map { NoteEntity(id: $0.id, title: $0.title) }
        let routines = RoutineStore.all.map(RoutineEntity.init)
        let index = CSSearchableIndex.default()
        try? await index.indexAppEntities(tasks)
        try? await index.indexAppEntities(notes)
        try? await index.indexAppEntities(routines)
    }
}
