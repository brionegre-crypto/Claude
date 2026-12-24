import SwiftUI
import SwiftData

// MARK: - Working together in a shared space
//
// Projects: tasks with To do / Doing / Done, who has each one and when it's due, worked on by everyone in the space
// at once. Each change is one small step sent to the space (add, set one thing, delete), so two people changing
// different things never undo each other. Pages: everyone edits the same page; only the lines you changed are sent,
// and you see who is here and which line they're typing in.

struct SpaceProjectSummary: Codable, Identifiable, Hashable {
    var id: String; var name: String; var updated: Double; var rev: Int; var todo: Int; var doing: Int; var done: Int
}

struct SpaceProjectTask: Codable, Identifiable, Hashable {
    var id: String; var title: String; var status: String; var assignee: String; var due: String; var notes: String; var pos: Double; var updated: Double; var by: String
}

struct SpaceProject: Codable {
    var id: String; var name: String; var notes: String; var rev: Int; var tasks: [SpaceProjectTask]; var viewers: [String]
}

struct SharedPageState: Codable {
    var title: String; var blocks: [NoteBlock]; var version: Int; var viewers: [String]; var editing: [String: String]?; var canEdit: Bool?
}

@MainActor
enum SpaceWork {
    private static func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        guard let base = KeelServer.baseURL else { return nil }
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { c?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c?.url
    }

    private static func call(_ path: String, _ query: [String: String] = [:], body: Any? = nil) async throws -> Data {
        guard let u = url(path, query) else { throw KeelCloud.Failure.noServer }
        var req = URLRequest(url: u)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        KeelCloud.signIn(&req, path)
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw KeelCloud.Failure.http(code) }
        return data
    }

    private static func decode<T: Decodable>(_ t: T.Type, _ d: Data) async throws -> T {
        try await Task.detached { try JSONDecoder().decode(T.self, from: d) }.value
    }

    // Projects
    static func projects(_ space: String) async throws -> [SpaceProjectSummary] {
        try await decode([SpaceProjectSummary].self, try await call("space/\(space)/projects"))
    }
    static func create(_ space: String, name: String) async throws -> SpaceProject {
        try await decode(SpaceProject.self, try await call("space/\(space)/projects", body: ["by": SharedLists.myName, "name": name]))
    }
    /// The project, or nil when nothing changed since `rev` (cheap to ask every couple of seconds).
    static func project(_ space: String, _ id: String, since rev: Int) async throws -> (SpaceProject?, viewers: [String]) {
        let d = try await call("space/\(space)/projects/\(id)", ["since": String(rev), "by": SharedLists.myName])
        if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["unchanged"] as? Bool == true {
            return (nil, (o["viewers"] as? [String]) ?? [])
        }
        let p = try await decode(SpaceProject.self, d)
        return (p, p.viewers)
    }
    static func ops(_ space: String, _ id: String, _ ops: [[String: Any]]) async throws -> SpaceProject? {
        let d = try await call("space/\(space)/projects/\(id)/ops", body: ["by": SharedLists.myName, "ops": ops])
        if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["deleted"] as? Bool == true { return nil }
        return try await decode(SpaceProject.self, d)
    }

    // Pages
    static func page(_ id: String) async throws -> SharedPageState {
        try await decode(SharedPageState.self, try await call("spage/\(id)"))
    }
    static func here(_ id: String, editing: UUID?) async throws -> SharedPageState {
        var body: [String: Any] = ["by": SharedLists.myName]
        if let editing { body["editing"] = editing.uuidString }
        return try await decode(SharedPageState.self, try await call("spage/\(id)/here", body: body))
    }
    static func pageOps(_ id: String, title: String?, upserts: [NoteBlock], deletes: [UUID], order: [UUID], editing: UUID?) async throws -> SharedPageState {
        var body: [String: Any] = ["by": SharedLists.myName, "order": order.map(\.uuidString), "deletes": deletes.map(\.uuidString),
                                   "upserts": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(upserts))) ?? []]
        if let title { body["title"] = title }
        if let editing { body["editing"] = editing.uuidString }
        return try await decode(SharedPageState.self, try await call("spage/\(id)/ops", body: body))
    }
}

// MARK: Projects

struct SpaceProjectsSection: View {
    let space: SpaceRef
    let members: [String]
    @State private var projects: [SpaceProjectSummary] = []
    @State private var newName = ""
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(projects) { p in
                NavigationLink { LazyView(SharedProjectView(space: space, projectId: p.id, name: p.name, members: members)) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(p.name, systemImage: "folder.fill")
                        Text("\(p.todo) to do · \(p.doing) doing · \(p.done) done").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
            }
            HStack {
                TextField("New project, e.g. Garage cleanout", text: $newName)
                    .accessibilityIdentifier("space.newProject")
                Button("Create") {
                    Task {
                        do { _ = try await SpaceWork.create(space.id, name: newName); newName = ""; await refresh() }
                        catch { self.error = "Couldn't create it. Check your connection." }
                    }
                }
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        } header: { Text("Projects") } footer: { Text("Everyone in the space works on these together, live.") }
        .task { await refresh() }
    }

    private func refresh() async {
        if let p = try? await SpaceWork.projects(space.id) { projects = p }
    }
}

struct SharedProjectView: View {
    let space: SpaceRef
    let projectId: String
    let name: String
    let members: [String]
    @Environment(\.modelContext) private var ctx
    @State private var project: SpaceProject?
    @State private var viewers: [String] = []
    @State private var newTask = ""
    @State private var editing: SpaceProjectTask?
    @State private var error: String?
    @State private var toast: String?

    private let columns: [(key: String, title: String, icon: String)] = [("todo", "To do", "circle"), ("doing", "Doing", "circle.lefthalf.filled"), ("done", "Done", "checkmark.circle.fill")]

    var body: some View {
        List {
            let others = viewers.filter { $0 != SharedLists.myName }
            if !others.isEmpty {
                Label("Here now: \(others.joined(separator: ", "))", systemImage: "person.2.wave.2.fill")
                    .font(.caption).foregroundStyle(DS.Palette.accent)
            }
            Section {
                HStack {
                    TextField("Add a task", text: $newTask).onSubmit(add).accessibilityIdentifier("project.newTask")
                    Button("Add", action: add).disabled(newTask.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let p = project {
                ForEach(columns, id: \.key) { col in
                    let items = p.tasks.filter { $0.status == col.key }
                    Section {
                        if items.isEmpty { Text("Nothing here").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                        ForEach(items) { t in row(t, icon: col.icon) }
                    } header: { Text("\(col.title) · \(items.count)") }
                }
            } else if let error {
                Text(error).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(project?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(DS.Font.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 8)
            }
        }
        .sheet(item: $editing) { t in ProjectTaskEditor(task: t, members: members) { ops in Task { await send(ops) } } }
        .task {
            await pull(force: true)
            // Everyone's changes every 2 seconds while you're here; stops when you leave.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { break }
                await pull(force: false)
            }
        }
    }

    private func row(_ t: SpaceProjectTask, icon: String) -> some View {
        HStack(spacing: 12) {
            Button { Task { await send([["op": "set", "id": t.id, "field": "status", "value": next(t.status)]]) } } label: {
                Image(systemName: icon).font(.title3).foregroundStyle(t.status == "done" ? DS.Palette.calm : t.status == "doing" ? DS.Palette.warmth : DS.Palette.inkSoft)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Move \(t.title) to \(next(t.status) == "doing" ? "Doing" : next(t.status) == "done" ? "Done" : "To do")")
            Button { editing = t } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).foregroundStyle(DS.Palette.ink).strikethrough(t.status == "done")
                    let meta = [t.assignee.isEmpty ? nil : t.assignee, dueText(t.due)].compactMap { $0 }
                    if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .swipeActions {
            Button("Delete", role: .destructive) { Task { await send([["op": "delete", "id": t.id]]) } }
            Button("Mine") { Task { await send([["op": "set", "id": t.id, "field": "assignee", "value": SharedLists.myName]]) } }.tint(DS.Palette.accent)
        }
        .contextMenu {
            Button("Add to my tasks", systemImage: "plus") {
                _ = SpaceChatAPI.add(ChatItem(kind: .task, title: t.title, body: t.notes.isEmpty ? nil : t.notes, due: t.due.isEmpty ? nil : t.due), from: "", ctx: ctx)
                show("Added to your tasks")
            }
        }
    }

    private func next(_ s: String) -> String { s == "todo" ? "doing" : s == "doing" ? "done" : "todo" }

    private func dueText(_ s: String) -> String? {
        guard !s.isEmpty, let d = ISO8601DateFormatter().date(from: s) ?? DateFormatter.yyyyMMdd.date(from: String(s.prefix(10))) else { return nil }
        return "Due \(d.formatted(date: .abbreviated, time: .omitted))"
    }

    private func add() {
        let t = newTask.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        newTask = ""
        // Shown at once; the space confirms a moment later.
        let id = UUID().uuidString
        project?.tasks.append(SpaceProjectTask(id: id, title: t, status: "todo", assignee: "", due: "", notes: "", pos: 1e9, updated: 0, by: SharedLists.myName))
        Task { await send([["op": "add", "id": id, "title": t]]) }
    }

    private func send(_ ops: [[String: Any]]) async {
        // Apply locally first so taps feel instant.
        for op in ops where op["op"] as? String == "set" {
            if let id = op["id"] as? String, let field = op["field"] as? String, let v = op["value"] as? String,
               let i = project?.tasks.firstIndex(where: { $0.id == id }) {
                switch field {
                case "status": project?.tasks[i].status = v
                case "assignee": project?.tasks[i].assignee = v
                case "title": project?.tasks[i].title = v
                case "due": project?.tasks[i].due = v
                case "notes": project?.tasks[i].notes = v
                default: break
                }
            }
        }
        for op in ops where op["op"] as? String == "delete" { if let id = op["id"] as? String { project?.tasks.removeAll { $0.id == id } } }
        Haptics.tap()
        do {
            if let p = try await SpaceWork.ops(space.id, projectId, ops) { project = p; viewers = p.viewers }
            error = nil
        } catch {
            show("Not saved. Check your connection.")
            await pull(force: true)
        }
    }

    private func pull(force: Bool) async {
        do {
            let (p, v) = try await SpaceWork.project(space.id, projectId, since: force ? 0 : (project?.rev ?? 0))
            viewers = v
            if let p { project = p }
        } catch {
            if project == nil { self.error = "Couldn't open this project right now." }
        }
    }

    private func show(_ s: String) {
        withAnimation { toast = s }
        Task { try? await Task.sleep(for: .seconds(2)); withAnimation { toast = nil } }
    }
}

private extension DateFormatter {
    static let yyyyMMdd: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
}

/// One project task: title, who has it, when it's due, notes. Each change is sent on its own.
struct ProjectTaskEditor: View {
    let task: SpaceProjectTask
    let members: [String]
    var send: ([[String: Any]]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var assignee = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Task", text: $title)
                Picker("Who", selection: $assignee) {
                    Text("Anyone").tag("")
                    ForEach(Array(Set(members + [SharedLists.myName] + (task.assignee.isEmpty ? [] : [task.assignee]))).sorted(), id: \.self) { Text($0).tag($0) }
                }
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...8)
            }
            .navigationTitle("Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() } }
            }
            .onAppear {
                title = task.title; assignee = task.assignee; notes = task.notes
                if let d = ISO8601DateFormatter().date(from: task.due) { hasDue = true; due = d }
            }
        }
    }

    /// Only what changed, one field at a time, so someone else's edit to another field stays.
    private func save() {
        var ops: [[String: Any]] = []
        let t = title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty, t != task.title { ops.append(["op": "set", "id": task.id, "field": "title", "value": t]) }
        if assignee != task.assignee { ops.append(["op": "set", "id": task.id, "field": "assignee", "value": assignee]) }
        let dueString = hasDue ? due.ISO8601Format() : ""
        if dueString.prefix(10) != task.due.prefix(10) { ops.append(["op": "set", "id": task.id, "field": "due", "value": dueString]) }
        if notes != task.notes { ops.append(["op": "set", "id": task.id, "field": "notes", "value": notes]) }
        if !ops.isEmpty { send(ops) }
    }
}

// MARK: Pages edited together

/// A shared page several people edit at once. Only the lines you changed are sent (a moment after you stop typing),
/// everyone's changes arrive every 1.5 seconds, and the line someone else is typing in shows their name.
struct SharedPageView: View {
    let pageId: String
    let title: String
    @State private var blocks: [NoteBlock] = []
    @State private var pageTitle = ""
    @State private var loadedTitle = ""
    /// The page as the space last sent it, to tell which lines you changed.
    @State private var synced: [UUID: NoteBlock] = [:]
    @State private var syncedOrder: [UUID] = []
    @State private var viewers: [String] = []
    @State private var others: [UUID: String] = [:]          // line → who's typing in it
    @State private var canEdit = true
    @State private var error: String?
    @State private var pushTask: Task<Void, Never>?
    @FocusState private var focused: UUID?

    var body: some View {
        List {
            let here = viewers.filter { $0 != SharedLists.myName }
            if !here.isEmpty {
                Label("Here now: \(here.joined(separator: ", "))", systemImage: "person.2.wave.2.fill").font(.caption).foregroundStyle(DS.Palette.accent)
            }
            if !canEdit { Label("View only", systemImage: "eye").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
            TextField("Title", text: $pageTitle).font(DS.Font.title).disabled(!canEdit).onChange(of: pageTitle) { schedulePush() }
            ForEach($blocks) { $b in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        if b.kind == .todo {
                            Button { b.checked.toggle(); schedulePush(now: true) } label: { Image(systemName: b.checked ? "checkmark.square.fill" : "square") }
                                .buttonStyle(.plain).accessibilityLabel(b.checked ? "Done" : "Not done")
                        }
                        if b.kind == .bullet { Text("•") }
                        TextField("Write…", text: $b.text, axis: .vertical)
                            .font(b.kind == .heading || b.kind == .heading2 ? DS.Font.headline : DS.Font.body)
                            .focused($focused, equals: b.id)
                            .onChange(of: b.text) { schedulePush() }
                    }
                    if let who = others[b.id] {
                        Label("\(who) is typing", systemImage: "pencil").font(.caption2).foregroundStyle(DS.Palette.warmth)
                    }
                }
                .disabled(!canEdit)
            }
            .onDelete { idx in if canEdit { blocks.remove(atOffsets: idx); schedulePush(now: true) } }
            if canEdit { HStack {
                Button("Text") { addLine(.text) }
                Button("To-do") { addLine(.todo) }
                Button("Bullet") { addLine(.bullet) }
                Button("Heading") { addLine(.heading2) }
            }
            .buttonStyle(.bordered).font(.caption) }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle(pageTitle.isEmpty ? title : pageTitle).navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                if Task.isCancelled { break }
                if pushTask == nil { await pull() }
            }
        }
        .onChange(of: focused) { schedulePush(now: true) }          // tell the others which line you're in
        .onDisappear { Task { await push() } }
    }

    private func addLine(_ kind: BlockKind) {
        let b = NoteBlock(kind: kind, text: "")
        blocks.append(b)
        focused = b.id
        schedulePush(now: true)
    }

    private func load() async {
        do { apply(try await SpaceWork.page(pageId), keepMine: false) }
        catch { self.error = "Couldn't open this page right now." }
    }

    /// Lines you changed since the last sync stay yours; everything else takes the space's version.
    private func apply(_ s: SharedPageState, keepMine: Bool) {
        let mine = keepMine ? Dictionary(uniqueKeysWithValues: blocks.filter { synced[$0.id] != $0 }.map { ($0.id, $0) }) : [:]
        var merged = s.blocks.map { mine[$0.id] ?? $0 }
        // Lines you added that the space hasn't seen yet stay where they are.
        for (i, b) in blocks.enumerated() where keepMine && !s.blocks.contains(where: { $0.id == b.id }) && synced[b.id] == nil {
            merged.insert(b, at: min(i, merged.count))
        }
        if merged != blocks { blocks = merged }
        synced = Dictionary(uniqueKeysWithValues: s.blocks.map { ($0.id, $0) })
        syncedOrder = s.blocks.map(\.id)
        if !keepMine || pageTitle == loadedTitle { pageTitle = s.title }
        loadedTitle = s.title
        viewers = s.viewers
        canEdit = s.canEdit ?? true
        others = Dictionary((s.editing ?? [:]).compactMap { k, v in UUID(uuidString: k).flatMap { v == SharedLists.myName ? nil : ($0, v) } }, uniquingKeysWith: { a, _ in a })
        SpaceChanges.markSeen(pageId, version: s.version)
        error = nil
    }

    private func schedulePush(now: Bool = false) {
        pushTask?.cancel()
        pushTask = Task {
            if !now { try? await Task.sleep(for: .milliseconds(700)) }
            guard !Task.isCancelled else { return }
            await push()
            pushTask = nil
        }
    }

    private func push() async {
        guard canEdit else { return }
        let upserts = blocks.filter { synced[$0.id] != $0 }
        let ids = Set(blocks.map(\.id))
        let deletes = syncedOrder.filter { !ids.contains($0) }
        let order = blocks.map(\.id)
        let titleChanged = pageTitle != loadedTitle && !pageTitle.trimmingCharacters(in: .whitespaces).isEmpty
        do {
            let s: SharedPageState
            if upserts.isEmpty && deletes.isEmpty && order == syncedOrder && !titleChanged {
                s = try await SpaceWork.here(pageId, editing: focused)
            } else {
                s = try await SpaceWork.pageOps(pageId, title: titleChanged ? pageTitle : nil, upserts: upserts, deletes: deletes, order: order, editing: focused)
            }
            apply(s, keepMine: true)
        } catch {
            self.error = "Not saved yet. Keel will try again."
        }
    }

    private func pull() async {
        guard let s = try? await SpaceWork.here(pageId, editing: focused) else { return }
        apply(s, keepMine: true)
    }
}
