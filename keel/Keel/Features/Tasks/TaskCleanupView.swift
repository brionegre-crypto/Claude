import SwiftUI
import SwiftData

/// Tasks → ⋯ → Delete from a list: paste titles, check what Keel found, and move them all to Recently deleted.
struct TaskCleanupView: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }, sort: \TaskItem.title) private var tasks: [TaskItem]
    @State private var text = ""
    @State private var matches: [TaskItem] = []
    @State private var unsure: Set<UUID> = []
    @State private var missing: [String] = []
    @State private var chosen: Set<UUID> = []
    @State private var looked = false
    @FocusState private var typing: Bool

    private var groups: [String] { Array(Set(matches.map { $0.listName })).sorted() }

    var body: some View {
        List {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 140, maxHeight: 220)
                    .focused($typing)
                    .accessibilityLabel("Tasks to delete, one per line")
                PasteButton(payloadType: String.self) { got in
                    let joined = got.joined(separator: "\n")
                    Task { @MainActor in text = joined; look() }
                }
                Button { look() } label: { Label("Find these tasks", systemImage: "magnifyingglass") }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: { Text("Paste your list") } footer: {
                Text("One task per line, with its full title. “Everything in Household” finds a whole list. “Household:” on its own line means the tasks under it are in that list.")
            }
            if looked {
                if matches.isEmpty {
                    Section { Text("None of these match an open task.").foregroundStyle(DS.Palette.inkSoft) }
                }
                ForEach(groups, id: \.self) { list in
                    Section(list) {
                        ForEach(matches.filter { $0.listName == list }) { t in row(t) }
                    }
                }
                if !missing.isEmpty {
                    Section {
                        ForEach(Array(missing.enumerated()), id: \.offset) { item in
                            Text(item.element).foregroundStyle(DS.Palette.inkSoft)
                        }
                    } header: { Text("Not found (\(missing.count))") } footer: {
                        Text("No open task has exactly this title. Nothing happens to these.")
                    }
                }
            }
        }
        .navigationTitle("Delete from a list")
        .safeAreaInset(edge: .bottom) {
            if !chosen.isEmpty {
                Button(role: .destructive) { deleteChosen() } label: {
                    Text("Move \(chosen.count) to Recently deleted").font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .padding(.horizontal, DS.Space.l).padding(.bottom, DS.Space.s)
            }
        }
    }

    private func row(_ t: TaskItem) -> some View {
        let on = chosen.contains(t.id)
        return Button {
            if on { chosen.remove(t.id) } else { chosen.insert(t.id) }
        } label: {
            HStack(spacing: DS.Space.m) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.red : DS.Palette.inkSoft)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).foregroundStyle(DS.Palette.ink)
                    if unsure.contains(t.id) {
                        Text("Same title in more than one list: tick the one you mean").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func look() {
        typing = false
        let now = tasks
        let found = CleanupText.find(text, in: now.map { CleanupText.Open(title: $0.title, list: $0.listName) })
        let sure = found.sure.map { now[$0] }
        let check = found.check.map { now[$0] }
        matches = sure + check
        unsure = Set(check.map { $0.id })
        chosen = Set(sure.map { $0.id })
        missing = found.missing
        looked = true
    }

    private func deleteChosen() {
        let ids = chosen
        let going = tasks.filter { ids.contains($0.id) }
        // Off this screen before they're deleted: a row must never read a task that's gone.
        matches = []; chosen = []; unsure = []; missing = []; looked = false; text = ""
        guard !going.isEmpty else { return }
        let kept = TaskTrash.move(going, ctx: ctx)
        Haptics.success()
        let c = ctx
        UndoCenter.shared.offer("Deleted \(kept.count) task\(kept.count == 1 ? "" : "s")", seconds: 8, undo: {
            for k in kept { TaskTrash.restore(k, ctx: c) }
        })
    }
}
