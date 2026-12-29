import SwiftUI
import SwiftData
import FoundationModels

// MARK: - The day as a few jobs, not a long list
//
// "Get ready for work", "Get the kids to school", "Bathroom day", "Errands": tasks that belong together show as one
// stop with its steps inside. Tasks from the same list on the same day always fold together (3 or more); the Captain
// can group the rest by meaning ("Group my day"), and you can rename or undo a group. Each grouped task is marked
// with an internal tag (~job:Name), so the grouping follows the task everywhere and syncs.

@MainActor
enum DayJobs {
    static let tagPrefix = "~job:"

    enum Item: Identifiable {
        case single(TaskItem)
        case job(name: String, tasks: [TaskItem])
        var id: String {
            switch self { case .single(let t): "t:" + t.id.uuidString; case .job(let n, _): "j:" + n }
        }
    }

    static func job(of t: TaskItem) -> String? {
        t.tags.first { $0.hasPrefix(tagPrefix) }.map { String($0.dropFirst(tagPrefix.count)) }
    }

    /// Folds today's tasks into jobs: Captain-named groups first, then 3+ tasks from the same list. Order follows
    /// the first task of each job in the order given.
    static func group(_ tasks: [TaskItem]) -> [Item] {
        // Tasks from the same list fold together when they have no set time, or when their times sit close together
        // (a bedtime run at 9:30, 9:40, 9:50). Timed tasks hours apart keep their own place in the day.
        var timedKey: [UUID: String] = [:]
        let timed = Dictionary(grouping: tasks.filter { job(of: $0) == nil && $0.hasDueTime }, by: \.listName)
        for (list, ts) in timed {
            var clusters: [[TaskItem]] = []
            for t in ts.sorted(by: { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }) {
                if let last = clusters.last?.last, let a = last.dueDate, let b = t.dueDate, b.timeIntervalSince(a) <= 90 * 60 { clusters[clusters.count - 1].append(t) }
                else { clusters.append([t]) }
            }
            for (i, c) in clusters.enumerated() where c.count >= 3 { for t in c { timedKey[t.id] = i == 0 ? list : "\(list) (\(i + 1))" } }
        }
        var listCounts: [String: Int] = [:]
        for t in tasks where job(of: t) == nil && !t.hasDueTime { listCounts[t.listName, default: 0] += 1 }
        func key(_ t: TaskItem) -> String? {
            if let j = job(of: t) { return j }
            if t.hasDueTime { return timedKey[t.id].flatMap { ["Inbox", "Personal", "Work", ""].contains($0) ? nil : $0 } }
            let l = t.listName
            return (listCounts[l] ?? 0) >= 3 && !["Inbox", "Personal", "Work", ""].contains(l) ? l : nil
        }
        var out: [Item] = []
        var index: [String: Int] = [:]
        for t in tasks {
            guard let k = key(t) else { out.append(.single(t)); continue }
            if let i = index[k], case .job(let n, var ts) = out[i] { ts.append(t); out[i] = .job(name: n, tasks: ts) }
            else { index[k] = out.count; out.append(.job(name: k, tasks: [t])) }
        }
        // A "job" of one isn't a job.
        return out.map { if case .job(_, let ts) = $0, ts.count == 1 { return .single(ts[0]) }; return $0 }
    }

    @Generable
    struct JobsOut {
        @Generable struct Job {
            @Guide(description: "A short, plain name for the job, like 'Get ready for work' or 'Errands'") var name: String
            @Guide(description: "The numbers of the tasks that belong to this job") var tasks: [Int]
        }
        @Guide(description: "Groups of related tasks; leave tasks that don't fit any group out", .maximumCount(6)) var jobs: [Job]
    }

    /// The Captain groups loose tasks into named jobs (on this iPhone). Returns how many tasks were grouped.
    static func captainGroup(_ tasks: [TaskItem], ctx: ModelContext) async -> Int {
        let loose = tasks.filter { job(of: $0) == nil }
        guard loose.count >= 4 else { return 0 }
        var groups: [(String, [TaskItem])] = []
        if case .available = SystemLanguageModel.default.availability {
            let list = loose.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n")
            let s = LanguageModelSession(instructions: "You help someone with ADHD see their day as a few clear jobs. Group tasks that are done together or toward the same thing (getting ready for work, getting the kids to school, a room to clean, errands while out, admin and bills). Only group 2 or more tasks; leave the rest out. Use plain names.")
            if let out = try? await s.respond(to: "Today's tasks:\n\(list)", generating: JobsOut.self).content {
                for j in out.jobs {
                    let ts = j.tasks.compactMap { loose[safe: $0 - 1] }
                    if ts.count >= 2, !j.name.isEmpty { groups.append((j.name, ts)) }
                }
            }
        }
        if groups.isEmpty { groups = keywordGroups(loose) }
        var n = 0
        var seen = Set<UUID>()
        for (name, ts) in groups {
            for t in ts where !seen.contains(t.id) {
                seen.insert(t.id)
                t.tags = t.tags.filter { !$0.hasPrefix(tagPrefix) } + [tagPrefix + String(name.prefix(40))]
                t.updatedAt = Date()
                n += 1
            }
        }
        try? ctx.save()
        return n
    }

    /// Without Apple Intelligence: obvious groups by words.
    static func keywordGroups(_ tasks: [TaskItem]) -> [(String, [TaskItem])] {
        let rules: [(String, [String])] = [
            ("Get ready for the day", ["shower", "dress", "brush", "teeth", "breakfast", "meds", "medication", "vitamin", "shave", "makeup"]),
            ("Kids to school", ["kids", "school", "lunch", "backpack", "homework", "drop off", "pick up the"]),
            ("Errands", ["pick up", "drop off", "buy", "store", "pharmacy", "post office", "bank", "return", "groceries"]),
            ("Around the house", ["clean", "wash", "laundry", "dishes", "trash", "vacuum", "mop", "tidy", "sweep", "towels"]),
            ("Calls and messages", ["call", "text", "email", "reply", "message", "schedule", "book"]),
            ("Money and admin", ["pay", "bill", "invoice", "renew", "tax", "budget", "insurance"]),
        ]
        var used = Set<UUID>()
        var out: [(String, [TaskItem])] = []
        for (name, words) in rules {
            let ts = tasks.filter { t in !used.contains(t.id) && words.contains { t.title.lowercased().contains($0) } }
            if ts.count >= 2 { out.append((name, ts)); ts.forEach { used.insert($0.id) } }
        }
        return out
    }

    static func ungroup(_ tasks: [TaskItem], ctx: ModelContext) {
        for t in tasks { t.tags = t.tags.filter { !$0.hasPrefix(tagPrefix) }; t.updatedAt = Date() }
        try? ctx.save()
    }

    static func rename(_ tasks: [TaskItem], to name: String, ctx: ModelContext) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        for t in tasks { t.tags = t.tags.filter { !$0.hasPrefix(tagPrefix) } + [tagPrefix + String(n.prefix(40))]; t.updatedAt = Date() }
        try? ctx.save()
    }
}

/// One job on Today: its name, how far along it is, and its steps to tick (tap to open).
struct JobWaypointRow: View {
    let number: Int
    let isNext: Bool
    let name: String
    let tasks: [TaskItem]
    @Environment(\.modelContext) private var ctx
    @State private var open = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(isNext ? Nautical.chartRed : DS.Palette.ink)
                        Text("\(number)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(DS.Palette.canvas)
                    }
                    .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.body.weight(.medium)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                        Text("\(tasks.count) steps · ~\(tasks.reduce(0) { $0 + ADHDCoach.minutes($1) }) min").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 11)
            .accessibilityLabel("\(name), \(tasks.count) steps. \(open ? "Collapse" : "Expand")")
            if open {
                ForEach(tasks) { t in
                    HStack(spacing: 12) {
                        Button { _ = TaskActions.setDone(t, true); try? ctx.save(); Haptics.tap() } label: {
                            Image(systemName: "circle").font(.title3).foregroundStyle(DS.Palette.inkSoft)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Mark \(t.title) done")
                        NavigationLink { LazyView(TaskDetailView(task: t)) } label: { Text(t.title).foregroundStyle(DS.Palette.ink).lineLimit(2) }.buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.leading, 36).padding(.vertical, 6).contentShape(Rectangle())
                    .modifier(TaskHold(task: t))
                }
            }
        }
        .overlay(alignment: .bottom) { DashLine().stroke(DS.Palette.inkSoft.opacity(0.45), style: StrokeStyle(lineWidth: 0.7, dash: [3, 3])).frame(height: 1) }
        .contextMenu {
            Button("Start the first step", systemImage: "play.fill") { if let t = tasks.first { TaskDo.app(ctx).start(t) } }
            Button("Tick all \(tasks.count)", systemImage: "checkmark.circle") {
                let all = tasks
                TaskActions.setDoneMany(all)
                UndoCenter.shared.offer("\(name) done", undo: { for t in all { _ = TaskActions.setDone(t, false) }; try? ctx.save() })
            }
            Button("Move all to tomorrow", systemImage: "sunrise") { TaskDo.app(ctx).allTomorrow(tasks) }
            Divider()
            Button("Rename", systemImage: "pencil") { newName = name; renaming = true }
            Button("Print as a checklist", systemImage: "printer") { ChecklistPrint.present(title: name, items: tasks.map(\.title)) }
            Button("Split it up again", systemImage: "rectangle.split.3x1") { DayJobs.ungroup(tasks, ctx: ctx) }
        }
        .alert("Rename job", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { DayJobs.rename(tasks, to: newName, ctx: ctx) }
            Button("Cancel", role: .cancel) {}
        }
    }
}
