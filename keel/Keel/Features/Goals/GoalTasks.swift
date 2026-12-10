import SwiftUI
import SwiftData
import FoundationModels

// MARK: - Goals make tasks
//
// A weekly, monthly or yearly goal can turn into tasks: type the steps (or let Apple Intelligence suggest them) and each
// becomes a task linked to the goal, with due dates spread evenly from today to the goal's due date. The goal shows
// "2 of 4 tasks" and its due date; the tasks show the goal's "why" when motivation dips.

@MainActor
enum GoalTaskMaker {
    @Generable
    struct Steps {
        @Guide(description: "Three to six small, concrete tasks that finish the goal, each starting with a verb, in the order to do them") var steps: [String]
    }

    static func suggest(_ title: String, why: String, horizon: GoalHorizon?) async -> [String] {
        guard case .available = SystemLanguageModel.default.availability, !title.isEmpty else { return [] }
        let span = horizon.map { $0 == .week ? "this week" : $0 == .month ? "this month" : "this year" } ?? "soon"
        let s = LanguageModelSession(instructions: "You help someone with ADHD turn a goal into a few small, concrete tasks they can finish \(span). Keep each task short and doable in one sitting.")
        let prompt = "Goal: \(title)" + (why.isEmpty ? "" : "\nWhy it matters: \(why)")
        return ((try? await s.respond(to: prompt, generating: Steps.self).content.steps) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Creates one task per step, linked to the goal, due dates spread from today to the goal's due date.
    @discardableResult
    static func make(_ steps: [String], for goal: Goal, ctx: ModelContext) -> [TaskItem] {
        let clean = steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !clean.isEmpty else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let due = cal.startOfDay(for: max(goal.targetDate ?? today, today))
        let days = max(0, cal.dateComponents([.day], from: today, to: due).day ?? 0)
        let made: [TaskItem] = clean.enumerated().map { i, step in
            let t = QuickAdd.create(step, in: ctx)
            t.goalId = goal.id
            if t.dueDate == nil {
                // Even spacing: the last step lands on the goal's due date.
                let offset = clean.count == 1 ? days : Int((Double(days) * Double(i + 1) / Double(clean.count)).rounded())
                t.dueDate = cal.date(byAdding: .day, value: offset, to: today)
                t.hasDueTime = false
            }
            t.updatedAt = Date()
            return t
        }
        try? ctx.save()
        made.forEach { TaskAlerts.schedule($0) }
        return made
    }

    static func linked(_ goal: Goal, in tasks: [TaskItem]) -> [TaskItem] { tasks.filter { $0.goalId == goal.id } }
}

/// The steps editor used when creating a goal and from "Make tasks…" on an existing one.
struct GoalStepsEditor: View {
    @Binding var steps: String
    let title: String
    var why: String = ""
    var horizon: GoalHorizon?
    @State private var thinking = false

    var body: some View {
        TextField("One step per line, e.g.\nBook the gym intro\nBuy running shoes", text: $steps, axis: .vertical)
            .lineLimit(3...10)
        if case .available = SystemLanguageModel.default.availability {
            Button {
                Task {
                    thinking = true
                    let s = await GoalTaskMaker.suggest(title, why: why, horizon: horizon)
                    if !s.isEmpty { steps = s.joined(separator: "\n") }
                    thinking = false
                }
            } label: {
                if thinking { HStack { ProgressView(); Text("Thinking…") } }
                else { Label("Suggest steps with Apple Intelligence", systemImage: "sparkles") }
            }
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
        }
    }
}

/// "Make tasks…" on an existing goal.
struct GoalTasksSheet: View {
    @Bindable var goal: Goal
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var steps = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Due", selection: Binding(get: { goal.targetDate ?? Date() }, set: { goal.targetDate = $0 }), displayedComponents: .date)
                } footer: { Text("Each task gets a due date, spread evenly from today to this date.") }
                Section("Steps") { GoalStepsEditor(steps: $steps, title: goal.title, why: goal.why, horizon: goal.horizon.flatMap { GoalHorizon(rawValue: $0) }) }
            }
            .navigationTitle("Tasks for this goal").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    let n = steps.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                    Button("Make \(n) task\(n == 1 ? "" : "s")") {
                        let made = GoalTaskMaker.make(steps.split(whereSeparator: \.isNewline).map(String.init), for: goal, ctx: ctx)
                        Haptics.success()
                        UndoCenter.shared.notify("Made \(made.count) task\(made.count == 1 ? "" : "s") for “\(goal.title)”")
                        dismiss()
                    }
                    .disabled(n == 0)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
