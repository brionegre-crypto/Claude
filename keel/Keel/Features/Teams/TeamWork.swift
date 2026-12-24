import SwiftUI
import UniformTypeIdentifiers

// MARK: - A team's shared work: projects, notes, tasks, lists, calendar, files, routines and meals

struct TeamProjectsView: View {
    let teamID: String
    @State private var projects: [SpaceProjectSummary] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var naming = false
    @State private var name = ""
    @State private var open: SpaceProjectSummary?
    private var team: Team? { TeamStore.shared.team(teamID) }

    var body: some View {
        List {
            ForEach(projects) { p in
                Button { open = p } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(p.name).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                            Spacer()
                            Text("\(p.done) of \(p.todo + p.doing + p.done)").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        ProgressView(value: Double(p.done), total: Double(max(1, p.todo + p.doing + p.done))).tint(DS.Palette.calm)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if loaded && projects.isEmpty { Text("No projects yet. Tap + to start one.").foregroundStyle(DS.Palette.inkSoft) }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .overlay { if !loaded { ProgressView() } }
        .navigationTitle("Projects").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { name = ""; naming = true } label: { Image(systemName: "plus") }.accessibilityLabel("New project") } }
        .alert("New project", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Create", action: create)
            Button("Cancel", role: .cancel) {}
        }
        .navigationDestination(item: $open) { p in
            SharedProjectView(space: team?.ref ?? SpaceRef(id: teamID, name: "Team", url: ""), projectId: p.id, name: p.name, members: (team?.members ?? []).map(\.name))
        }
        .task { await load(); TeamSeen.mark(teamID, "projects") }
        .refreshable { await load() }
    }

    private func load() async {
        do { projects = try await SpaceWork.projects(teamID); error = nil } catch { self.error = error.localizedDescription }
        loaded = true
    }
    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        Task {
            do { _ = try await SpaceWork.create(teamID, name: n); await load(); open = projects.first(where: { $0.name == n }) }
            catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: Tasks

struct TeamTasksView: View {
    let teamID: String
    @State private var adding = false
    var body: some View {
        ScrollView { TeamTaskList(teamID: teamID, everyone: true).padding(DS.Space.m) }
            .premiumBackground(DS.Palette.calm)
            .navigationTitle("Tasks").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("New task") } }
            .sheet(isPresented: $adding) { TeamTaskAdder(teamID: teamID) }
            .refreshable { await TeamStore.shared.refresh() }
            .task { await TeamStore.shared.refresh(); TeamSeen.mark(teamID, "tasks") }
    }
}

struct TeamTaskAdder: View {
    let teamID: String
    var body: some View {
        NavigationStack {
            NewTeamTaskView(people: TeamStore.shared.team(teamID)?.members ?? []) { item in
                let op: [String: Any] = ["op": "add", "title": item.title, "due": item.due ?? "", "who": item.who ?? ""]
                Task {
                    do { try await TeamServer.post("space/\(teamID)/projects/\(TeamStore.tasksID)/ops", ["ops": [op]]); Haptics.success() }
                    catch { UndoCenter.shared.notify("Not added. " + error.localizedDescription) }
                    await TeamStore.shared.refresh()
                }
            }
        }
    }
}

/// One team's tasks, all of them, in three parts: yours, nobody's yet, everyone else's.
struct TeamTaskList: View {
    let teamID: String
    var everyone = false
    @State private var store = TeamStore.shared

    var body: some View {
        let t = store.team(teamID)
        let open = (t?.tasks ?? []).filter { !$0.done }.sorted { ($0.dueDate ?? .distantFuture, $0.title) < ($1.dueDate ?? .distantFuture, $1.title) }
        let done = (t?.tasks ?? []).filter(\.done)
        VStack(alignment: .leading, spacing: 14) {
            if let t {
                part("Yours", open.filter { t.isMine($0) }, t)
                part("Anyone can take", open.filter { $0.who.isEmpty && $0.assignee.isEmpty }, t)
                part("Everyone else", open.filter { !t.isMine($0) && !($0.who.isEmpty && $0.assignee.isEmpty) }, t)
                part("Done today", done, t)
                if open.isEmpty && done.isEmpty {
                    Text("Nothing to do for \(t.name). Tap + to add a task.").foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity).padding(.vertical, 30)
                }
            }
        }
        .frame(maxWidth: 720).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func part(_ title: String, _ tasks: [TeamTodo], _ t: Team) -> some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                ForEach(tasks) { TeamTodoRow(team: t, task: $0, tag: false) }
            }
            .bodyCard()
        }
    }
}

struct TeamTodoRow: View {
    let team: Team
    let task: TeamTodo
    var tag = true
    @State private var editing = false

    private var detail: String {
        let who = task.assignee.isEmpty ? nil : team.isMine(task) ? "You" : task.assignee
        let due = task.dueDate.map { d in Calendar.current.isDateInToday(d) ? "today" : d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        return [who, due, task.projectName.isEmpty ? nil : task.projectName].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { TeamStore.shared.setDone(team.id, task, !task.done) } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(task.done ? DS.Palette.calm : DS.Palette.inkSoft)
                    .frame(width: 34, height: 40)
            }
            .accessibilityLabel(task.done ? "Mark \(task.title) not done" : "Mark \(task.title) done")
            Button { editing = true } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(task.title).foregroundStyle(DS.Palette.ink).strikethrough(task.done).multilineTextAlignment(.leading)
                        if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                    }
                    Spacer(minLength: 0)
                    if tag { TeamTag(name: team.name) }
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $editing) { NavigationStack { TeamTaskEditor(team: team, task: task) } }
    }
}

struct TeamTaskEditor: View {
    let team: Team
    let task: TeamTodo
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var who = ""
    @State private var status = "todo"
    @State private var hasDue = false
    @State private var due = Date()
    @State private var ready = false
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        Form {
            Section { TextField("Task", text: $title, axis: .vertical); TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...8) }
            Section {
                Picker("Status", selection: $status) { Text("To do").tag("todo"); Text("Doing").tag("doing"); Text("Done").tag("done") }
                Picker("Who", selection: $who) {
                    Text(task.who.isEmpty && !task.assignee.isEmpty ? task.assignee : "Anyone").tag("")
                    ForEach(team.members) { Text($0.name).tag($0.id) }
                }
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
            }
            Section { Button("Delete task", role: .destructive) { confirming = true } } footer: { Text("Everyone in \(team.name) sees your changes.") }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle(team.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { send(changes()) }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
        }
        .confirmationDialog("Delete this task for everyone?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { send([["op": "delete", "id": task.id]]) }
        }
        .onAppear {
            guard !ready else { return }
            ready = true
            title = task.title; notes = task.notes; who = task.who; status = task.status
            hasDue = task.dueDate != nil; due = task.dueDate ?? Date()
        }
    }

    /// Only what you changed is sent, so someone else's edit of another part stays.
    private func changes() -> [[String: Any]] {
        var out: [[String: Any]] = []
        func set(_ field: String, _ value: String) { out.append(["op": "set", "id": task.id, "field": field, "value": value]) }
        if title != task.title { set("title", title) }
        if notes != task.notes { set("notes", notes) }
        if who != task.who { set("who", who) }
        if status != task.status { set("status", status) }
        let sameDay = task.dueDate.map { Calendar.current.isDate($0, inSameDayAs: due) } ?? false
        if hasDue && !sameDay { set("due", TeamDates.string(due)) }
        if !hasDue && !task.due.isEmpty { set("due", "") }
        return out
    }
    private func send(_ ops: [[String: Any]]) {
        guard !ops.isEmpty else { dismiss(); return }
        Task {
            do {
                try await TeamServer.post("space/\(team.id)/projects/\(task.project)/ops", ["ops": ops])
                Haptics.success(); dismiss()
                await TeamStore.shared.refresh()
            } catch { self.error = "Not saved. " + error.localizedDescription }
        }
    }
}

// MARK: Notes, lists, calendar, files, routines and meals

struct TeamItemsView: View {
    enum Part: String {
        case notes, lists, calendar, files, routines
        var title: String { self == .routines ? "Routines and meals" : rawValue.capitalized }
        var kinds: [String] {
            switch self {
            case .notes: ["note", "meeting"]
            case .lists: ["list", "checklist"]
            case .calendar: ["event"]
            case .files: ["file"]
            case .routines: ["routine", "meal", "workout"]
            }
        }
        var empty: String {
            switch self {
            case .notes: "No shared notes yet. Tap + to start one, or tap Share in any of your notes."
            case .lists: "No shared lists yet. Tap + to start one, or share one of yours from Tasks."
            case .calendar: "No shared events yet. Tap + to add one, or open an event in Calendar and tap Share."
            case .files: "No files yet. Tap + to add one (up to 10 MB each)."
            case .routines: "Nothing here yet. Press and hold a routine or a meal of yours and tap Share."
            }
        }
    }

    let teamID: String
    let part: Part
    @State private var items: [TeamThing] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var naming = false
    @State private var name = ""
    @State private var importing = false
    @State private var event: TeamThing?
    @State private var newEvent = false
    @State private var page: TeamThing?
    @State private var renaming: TeamThing?
    @State private var deleting: TeamThing?
    private var team: Team? { TeamStore.shared.team(teamID) }

    var body: some View {
        content
            .navigationTitle(part.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if part != .routines {
                    ToolbarItem(placement: .topBarTrailing) { Button(action: add) { Image(systemName: "plus") }.accessibilityLabel("Add to \(part.title)") }
                }
            }
            .task { await load(); TeamSeen.mark(teamID, part.rawValue) }
            .refreshable { await load() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { r in
                guard case .success(let url) = r else { return }
                run { _ = try await TeamFiles.send(url, team: teamID) }
            }
            .sheet(isPresented: $newEvent) { NavigationStack { TeamEventEditor(teamID: teamID, event: nil) { await load() } } }
            .sheet(item: $event) { e in NavigationStack { TeamEventEditor(teamID: teamID, event: e) { await load() } } }
            .navigationDestination(item: $page) { p in SharedPageView(pageId: p.id, title: p.title) }
            .confirmationDialog("Delete “\(deleting?.title ?? "")” for everyone?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                if let d = deleting { Button("Delete", role: .destructive) { run { try await TeamServer.post("space/\(teamID)/items/\(d.id)", ["delete": true]) } } }
            }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if part == .calendar {
                    let now = Date()
                    let coming = items.filter { ($0.end ?? $0.start ?? now) >= now }.sorted { ($0.start ?? now) < ($1.start ?? now) }
                    let past = items.filter { ($0.end ?? $0.start ?? now) < now }.sorted { ($0.start ?? now) > ($1.start ?? now) }
                    ForEach(coming) { row($0) }
                    if !past.isEmpty { Text("Earlier").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).padding(.top, 8) }
                    ForEach(past) { row($0) }
                } else {
                    ForEach(items) { row($0) }
                }
                if loaded && items.isEmpty { Text(part.empty).foregroundStyle(DS.Palette.inkSoft).padding(.vertical, 30) }
                if !loaded { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .premiumBackground(DS.Palette.accent)
        .alert(renaming == nil ? (part == .lists ? "New list" : "New note") : "Rename", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save", action: named)
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func row(_ i: TeamThing) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TeamCard(team: teamID, item: TeamItem(kind: i.kind, title: i.title, body: i.data.body, items: i.data.items, ref: i.id, data: i.data), from: i.by)
            HStack(spacing: 4) {
                Text("From \(i.by), " + Date(timeIntervalSince1970: i.updated / 1000).formatted(.relative(presentation: .named)) + (i.canEdit || i.kind == "file" ? "" : ", view only"))
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                if let c = i.channel, let ch = team?.channels?.first(where: { $0.id == c }) { Text("in #\(ch.name)").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
            }
        }
        .contextMenu {
            if i.canEdit {
                if i.kind == "event" { Button("Edit", systemImage: "pencil") { event = i } }
                else if i.kind != "note" && i.kind != "meeting" && i.kind != "file" { Button("Rename", systemImage: "pencil") { renaming = i; name = i.title; naming = true } }
            }
            if i.canEdit || i.uid == team?.me?.id || team?.isAdmin == true {
                Button("Delete for everyone", systemImage: "trash", role: .destructive) { deleting = i }
            }
        }
    }

    private func add() {
        name = ""; renaming = nil
        switch part {
        case .files: importing = true
        case .calendar: newEvent = true
        default: naming = true
        }
    }

    private func named() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if let r = renaming {
            renaming = nil
            run { try await TeamServer.post("space/\(teamID)/items/\(r.id)", ["title": n]) }
        } else if part == .lists {
            run {
                let l = try await SharedLists.create(title: n, items: [], team: teamID)
                try await TeamServer.post("space/\(teamID)/list", ["id": l.id, "title": l.title, "url": l.url])
            }
        } else {
            let blocks = [NoteBlock(kind: .text, text: "")]
            run {
                struct Made: Decodable { var id: String }
                let d = try await TeamServer.post("space/\(teamID)/page", ["title": n, "blocks": TeamServer.object(blocks), "perm": "edit"])
                let id = try JSONDecoder().decode(Made.self, from: d).id
                await load()
                page = items.first(where: { $0.id == id })
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        error = nil
        Task {
            do { try await work(); Haptics.success(); await load() } catch { self.error = error.localizedDescription }
        }
    }

    private struct Lossy: Decodable { var it: TeamThing?; init(from d: Decoder) throws { it = try? TeamThing(from: d) } }
    private func load() async {
        do {
            let kinds = part.kinds
            items = try await TeamServer.get([Lossy].self, "space/\(teamID)/items").compactMap(\.it).filter { kinds.contains($0.kind) }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }
}

struct TeamEventEditor: View {
    let teamID: String
    let event: TeamThing?
    var done: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var place = ""
    @State private var allDay = false
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(3600)
    @State private var ready = false
    @State private var error: String?

    var body: some View {
        Form {
            Section { TextField("Title", text: $title); TextField("Place", text: $place) }
            Section {
                Toggle("All day", isOn: $allDay)
                DatePicker("Starts", selection: $start, displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                DatePicker("Ends", selection: $end, in: start..., displayedComponents: allDay ? .date : [.date, .hourAndMinute])
            } footer: { Text("The team sees it in Keel. Each person can add it to their own calendar.") }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle(event == nil ? "New event" : "Edit event").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
        }
        .onChange(of: start) { was, now in if ready { end = max(now, end.addingTimeInterval(now.timeIntervalSince(was))) } }
        .onAppear {
            guard !ready else { return }
            if let e = event {
                title = e.title; place = e.data.place ?? ""; allDay = e.data.allDay ?? false
                start = e.start ?? start; end = e.end ?? start.addingTimeInterval(3600)
            } else {
                let next = Calendar.current.dateInterval(of: .hour, for: Date())?.end ?? Date()
                start = next; end = next.addingTimeInterval(3600)
            }
            DispatchQueue.main.async { ready = true }
        }
    }

    private func save() {
        let cal = Calendar.current
        let from = allDay ? cal.startOfDay(for: start) : start
        let to = allDay ? (cal.date(bySettingHour: 23, minute: 59, second: 0, of: end) ?? end) : end
        let data = TeamData(start: from.timeIntervalSince1970 * 1000, end: to.timeIntervalSince1970 * 1000, allDay: allDay, place: place.isEmpty ? nil : place)
        var body: [String: Any] = ["title": title, "data": TeamServer.object(data)]
        var path = "space/\(teamID)/items"
        if let event { path += "/\(event.id)" } else { body["kind"] = "event"; body["perm"] = "edit" }
        Task {
            do {
                try await TeamServer.post(path, body)
                Haptics.success(); dismiss()
                await done(); await TeamStore.shared.refresh()
            } catch { self.error = "Not saved. " + error.localizedDescription }
        }
    }
}
