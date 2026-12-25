import SwiftUI
import SwiftData
import EventKit

// MARK: - One Share button, everywhere
//
// Notes, tasks, lists, events, meeting notes, routines, meals and workouts all open the same sheet: pick people,
// teams or channels, choose Can view or Can edit, Share. Only that one thing is shared.
// A task stays one task (tick it in either place). Everything else becomes the team's own copy, so your private
// version is never changed by someone else.

@MainActor
struct ShareThing: Identifiable {
    let id = UUID()
    var kind: String                     // the server's kinds: task, note, meeting, list, event, routine, meal, workout, project
    var title: String
    var key: String                      // where it came from here, to remember what's already shared
    var body = ""
    var lines: [String] = []             // a list's items, a task's steps
    var blocks: [NoteBlock] = []
    var due: Date?
    var data = TeamData()
    var task: TaskItem?
    var note: Note?
    /// For sending outside Keel.
    var text: String

    static func task(_ t: TaskItem) -> ShareThing {
        let steps = t.microSteps.map(\.text)
        let when = t.dueDate.map { "\nDue \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return ShareThing(kind: "task", title: t.title, key: "task:\(t.id.uuidString)", body: t.notes, lines: steps, due: t.dueDate, task: t,
                          text: t.title + when + (steps.isEmpty ? "" : "\n" + steps.map { "• \($0)" }.joined(separator: "\n")))
    }
    static func note(_ n: Note) -> ShareThing {
        ShareThing(kind: n.linkedEventId == nil ? "note" : "meeting", title: n.title.isEmpty ? "Untitled" : n.title, key: "note:\(n.id.uuidString)",
                   blocks: n.blocks, note: n, text: NoteExport.markdown(n))
    }
    static func list(_ name: String, _ items: [String]) -> ShareThing {
        ShareThing(kind: "list", title: name, key: "list:\(name)", lines: items, text: name + "\n" + items.map { "• \($0)" }.joined(separator: "\n"))
    }
    static func event(_ e: EKEvent) -> ShareThing {
        let title = e.title ?? "Event"
        let start: Date = e.startDate ?? Date()
        let end: Date = e.endDate ?? start
        let place = (e.location ?? "").isEmpty ? nil : e.location
        let when = e.isAllDay ? start.formatted(date: .complete, time: .omitted) : start.formatted(date: .complete, time: .shortened)
        return ShareThing(kind: "event", title: title, key: "event:\(e.eventIdentifier ?? title)",
                          data: TeamData(start: start.timeIntervalSince1970 * 1000, end: end.timeIntervalSince1970 * 1000, allDay: e.isAllDay, place: place),
                          text: [title, when, place].compactMap { $0 }.joined(separator: "\n"))
    }
    static func routine(_ r: Routine) -> ShareThing {
        var copy = r
        copy.sourceList = nil; copy.skipTitles = nil             // your list's name stays with you
        return ShareThing(kind: "routine", title: r.name, key: "routine:\(r.id.uuidString)", data: TeamData(routine: copy),
                          text: r.name + "\n" + r.steps.map { "• \($0.title) (\($0.minutes) min)" }.joined(separator: "\n"))
    }
    static func meal(_ name: String, _ items: [FoodEntry], text: String) -> ShareThing {
        let meal = SavedMeal(name: name, items: items.map { SavedMeal.Item(name: $0.name, ingredients: $0.name, facts: $0.facts, verdict: $0.verdictRaw) })
        return ShareThing(kind: "meal", title: name, key: "meal:\(name)", data: TeamData(meal: meal), text: text)
    }
    static func workout(_ s: StrengthSession) -> ShareThing {
        ShareThing(kind: "workout", title: s.name, key: "workout:\(s.id.uuidString)", data: TeamTraining.details(s), text: WorkoutSummary.text(s))
    }

    var word: String { kind == "meeting" ? "meeting note" : kind }
    /// Tasks are ticked by everyone; a project is worked on by everyone. The rest can be view-only.
    var canBeViewOnly: Bool { ["note", "meeting", "event", "routine", "meal", "workout"].contains(kind) }
}

/// Where each of your things is already shared, so the sheet can show it and take it back.
@MainActor
enum TeamShares {
    struct Place: Codable, Hashable, Identifiable {
        var team: String; var channel: String; var name: String; var kind: String; var ref: String; var edit: Bool
        var id: String { "\(team)/\(channel)/\(ref)" }
    }
    static let key = "teams.shares"
    static var all: [String: [Place]] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: [Place]].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Takes it out of that team (the team's copy is deleted for everyone in it).
    static func stop(_ key: String, _ p: Place) async throws {
        do {
            if p.kind == "task" {
                try await TeamServer.post("space/\(p.team)/projects/\(TeamStore.tasksID)/ops", ["ops": [["op": "delete", "id": p.ref]]])
            } else if p.kind == "project" {
                try await TeamServer.post("space/\(p.team)/projects/\(p.ref)/ops", ["ops": [["op": "deleteProject"]]])
            } else {
                try await TeamServer.post("space/\(p.team)/items/\(p.ref)", ["delete": true])
            }
        } catch KeelCloud.Failure.http(404) {}                      // someone already removed it
        all[key]?.removeAll { $0.id == p.id }
        if p.kind == "task", key.hasPrefix("task:") { TeamLinks.all[String(key.dropFirst(5))] = nil }
    }
}

/// Somewhere you can send a thing.
struct ShareTarget: Identifiable, Hashable {
    enum Kind: Hashable { case team, channel, person, chat }
    var kind: Kind
    var team: String
    var channel = "general"
    var person = ""
    var name: String
    var detail: String
    var id: String { "\(team)/\(channel)/\(person)" }

    /// Everything you can share with, from your teams.
    static func all(_ teams: [Team]) -> [ShareTarget] {
        var out: [ShareTarget] = []
        let open = teams.filter { !$0.waitingToJoin }
        for t in open where !t.isDM && !t.isGuest {
            let n = t.members.count
            out.append(ShareTarget(kind: .team, team: t.id, name: t.name, detail: "\(n) \(n == 1 ? "person" : "people")"))
        }
        var known = TeamShare.written(open.filter(\.isDM))
        for t in open where t.isDM {
            out.append(ShareTarget(kind: .chat, team: t.id, name: t.name, detail: "Direct message"))
        }
        for t in open where !t.isDM {
            for p in t.members where p.id != t.me?.id && known.insert(p.id).inserted {
                out.append(ShareTarget(kind: .person, team: t.id, person: p.id, name: p.name, detail: "In \(t.name)"))
            }
        }
        for t in open where !t.isDM {
            for c in t.channels ?? [] where t.isGuest || c.id != "general" {
                out.append(ShareTarget(kind: .channel, team: t.id, channel: c.id, name: "#\(c.name)", detail: c.isPrivate ? "Private channel in \(t.name)" : t.name))
            }
        }
        return out
    }
}

@MainActor
enum TeamShare {
    /// Opens the Share sheet on top of whatever is showing (it works from menus, sheets and full-screen views alike).
    static func present(_ thing: ShareThing) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))              // let a closing menu finish first
            guard var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return }
            while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
            let host = UIHostingController(rootView: AnyView(EmptyView()))
            host.rootView = AnyView(
                NavigationStack { TeamShareSheet(thing: thing) { [weak host] in host?.dismiss(animated: true) } }
                    .modelContainer(KeelStore.container)
                    .tint(DS.Palette.accent)
            )
            host.sheetPresentationController?.detents = [.medium(), .large()]
            host.sheetPresentationController?.prefersGrabberVisible = true
            top.present(host, animated: true)
        }
    }

    /// The people you already have a direct message with.
    nonisolated static func written(_ chats: [Team]) -> Set<String> {
        Set(chats.flatMap { c in c.members.filter { $0.id != c.me?.id }.map(\.id) })
    }

    /// The direct message with this person (made the first time you write to them).
    static func directMessage(team: String, person: String) async throws -> String {
        let d = try await TeamServer.post("crew/dm", ["space": team, "member": person, "name": SharedLists.myName])
        struct Made: Decodable { var id: String }
        return try JSONDecoder().decode(Made.self, from: d).id
    }

    static func send(_ thing: ShareThing, to target: ShareTarget, edit: Bool, note: String = "", asProject: Bool = false, publicLink: SharedListRef? = nil) async throws {
        let team = target.kind == .person ? try await directMessage(team: target.team, person: target.person) : target.team
        // Nil means the whole team; a channel's things stay in that channel.
        let place: String? = target.kind == .channel ? target.channel : nil
        var made = TeamItem(kind: thing.kind, title: String(thing.title.prefix(200)))
        let perm = edit || !thing.canBeViewOnly ? "edit" : "view"

        func add(_ path: String, _ body: [String: Any]) async throws -> String {
            var b = body
            b["perm"] = perm
            if let place { b["channel"] = place }
            struct Made: Decodable { var id: String }
            return try JSONDecoder().decode(Made.self, from: try await TeamServer.post("space/\(team)/\(path)", b)).id
        }
        switch thing.kind {
        case "task":
            made.body = thing.body.isEmpty ? nil : String(thing.body.prefix(8000))
            made.items = thing.lines.isEmpty ? nil : thing.lines
            made.due = thing.due.map { $0.ISO8601Format() }
        case "note", "meeting":
            made.ref = try await add("page", ["title": made.title, "blocks": TeamServer.object(thing.blocks), "kind": thing.kind])
        case "list" where asProject:
            let tasks: [[String: Any]] = thing.lines.prefix(300).map { ["title": $0] }
            made.kind = "project"
            made.ref = try await add("projects", ["name": made.title, "tasks": tasks])
        case "list":
            let ref: SharedListRef
            if let publicLink { ref = publicLink } else { ref = try await SharedLists.create(title: made.title, items: thing.lines, team: team) }
            var b: [String: Any] = ["id": ref.id, "title": ref.title, "url": ref.url]
            if let place { b["channel"] = place }
            try await TeamServer.post("space/\(team)/list", b)
            made.ref = ref.id
            made.data = TeamData(url: ref.url)
        default:
            made.data = thing.data
            made.ref = try await add("items", ["kind": thing.kind, "title": made.title, "data": TeamServer.object(thing.data)])
        }
        var message: [String: Any] = ["channel": target.channel, "text": note, "item": TeamServer.object(made)]
        if let t = UserDefaults.standard.string(forKey: MailPush.tokenKey) { message["token"] = t }
        let sent = try JSONDecoder().decode(TeamMessage.self, from: try await TeamServer.post("space/\(team)/chat", message))

        guard let ref = sent.item?.ref ?? made.ref else { return }
        let place2 = TeamShares.Place(team: team, channel: target.channel, name: target.name, kind: made.kind, ref: ref, edit: perm == "edit")
        TeamShares.all[thing.key, default: []].append(place2)
        // One task, not two: ticking it in either place ticks the other. (A repeating one moves on by itself, so it's sent as it is.)
        if let t = thing.task, t.recurrence == nil {
            TeamLinks.all[t.id.uuidString] = TeamLinks.Link(team: team, project: TeamStore.tasksID, ref: ref, done: t.isDone)
        }
    }
}

/// A Share row for menus and toolbars.
struct TeamShareButton: View {
    var title = "Share"
    let thing: () -> ShareThing
    var body: some View {
        Button(title, systemImage: "person.crop.circle.badge.plus") { TeamShare.present(thing()) }
    }
}

struct TeamShareSheet: View {
    let thing: ShareThing
    var close: () -> Void
    @State private var search = ""
    @State private var chosen: [ShareTarget: Bool] = [:]            // target → can edit
    @State private var shared: [TeamShares.Place] = []
    @State private var note = ""
    @State private var asProject = false
    @State private var link: URL?
    @State private var listLink: SharedListRef?
    @State private var linking = false
    @State private var busy = false
    @State private var error: String?
    @State private var store = TeamStore.shared

    private var targets: [ShareTarget] {
        let all = ShareTarget.all(store.teams)
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.detail.localizedCaseInsensitiveContains(q) }
    }
    private var linkable: Bool { thing.kind == "note" || thing.kind == "meeting" || thing.kind == "list" }

    var body: some View {
        List {
            if Crew.available || !store.teams.isEmpty { teamParts } else { signedOut }
            if linkable && KeelServer.isConfigured { linkPart }
            Section {
                ShareLink(item: thing.text) { Label("Send another way", systemImage: "square.and.arrow.up") }
            } footer: { Text("Messages, email, AirDrop or any other app, as text.") }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle("Share “\(thing.title)”")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) }
            ToolbarItem(placement: .confirmationAction) {
                if busy { ProgressView() } else {
                    Button("Share", action: send).fontWeight(.semibold).disabled(chosen.isEmpty).accessibilityIdentifier("share.send")
                }
            }
        }
        .task {
            loadShared()
            if let n = thing.note { link = NotePublisher.url(n) }
            await store.refresh()
            loadShared()
        }
    }

    @ViewBuilder private var teamParts: some View {
        if !shared.isEmpty {
            Section("Shared with") {
                ForEach(shared) { p in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            Text(p.edit ? "Can edit" : "Can view").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Button("Stop") { stop(p) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        Section {
            TextField("Add a person, team or channel", text: $search).autocorrectionDisabled().accessibilityIdentifier("share.search")
            if targets.isEmpty {
                Text(store.open.isEmpty ? "You're not in a team yet. Make one in the Teams tab, or invite someone there." : "Nobody by that name.")
                    .font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            }
            ForEach(targets) { t in targetRow(t) }
        } footer: {
            Text("Only this \(thing.word) is shared. The rest of your Keel stays private." + (thing.kind == "task" ? "" : " They get their own copy to work on; yours doesn't change."))
        }
        if thing.kind == "list" {
            Section {
                Toggle("Share as a project", isOn: $asProject)
            } footer: { Text("A project has To do, Doing and Done, with who has each task and when it's due.") }
        }
        if !chosen.isEmpty {
            Section { TextField("Add a message (optional)", text: $note, axis: .vertical).lineLimit(1...4) }
        }
    }

    private func targetRow(_ t: ShareTarget) -> some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(DS.spring) { if chosen[t] == nil { chosen[t] = true } else { chosen[t] = nil } }
                Haptics.tap()
            } label: {
                HStack(spacing: 12) {
                    TeamBadge(name: t.name, square: t.kind == .team || t.kind == .channel, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.name).foregroundStyle(DS.Palette.ink)
                        Text(t.detail).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    if chosen[t] == nil { Image(systemName: "circle").foregroundStyle(DS.Palette.inkSoft) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen[t] == nil ? [] : .isSelected)
            if let edit = chosen[t] {
                if thing.canBeViewOnly {
                    Menu(edit ? "Can edit" : "Can view") {
                        Button("Can edit") { chosen[t] = true }
                        Button("Can view") { chosen[t] = false }
                    }
                    .font(.subheadline).buttonStyle(.bordered).controlSize(.small)
                }
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Palette.accent)
            }
        }
    }

    private var linkPart: some View {
        Section {
            Toggle(isOn: Binding(get: { link != nil }, set: { on in setLink(on) })) {
                Label("Anyone with the link", systemImage: "link")
            }
            .disabled(linking || (thing.kind == "list" && link != nil))
            if let link { ShareLink(item: link) { Label("Send the link", systemImage: "square.and.arrow.up") } }
        } footer: {
            Text(link == nil ? "Off. Turn it on to share with someone who doesn't use Keel."
                 : thing.kind == "list" ? "Anyone with the link can tick and add items, in any web browser. Manage it in Tasks → Shared lists." : "Anyone with the link can read this in a web browser.")
        }
    }

    @ViewBuilder private var signedOut: some View {
        Section {
            Text("Sign in with Apple in Settings → Account to share with people and teams in Keel.").foregroundStyle(DS.Palette.inkSoft)
        }
        // Spaces you joined by link still work without signing in.
        if !Spaces.all.isEmpty, thing.kind == "task" || thing.kind == "note" {
            Section("Send to a space") {
                ForEach(Spaces.all) { s in
                    Button(s.name, systemImage: "paperplane") {
                        busy = true
                        Task {
                            let item = thing.task.map { SpaceChatAPI.item(for: $0) } ?? thing.note.map { SpaceChatAPI.item(for: $0) }
                            do { _ = try await SpaceChatAPI.send(s.id, text: "", item: item); Haptics.success(); close() }
                            catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    }
                }
            }
        }
    }

    /// Only teams you're in now (another account's never show).
    private func loadShared() { shared = (TeamShares.all[thing.key] ?? []).filter { store.team($0.team) != nil } }

    private func setLink(_ on: Bool) {
        linking = true; error = nil
        Task {
            do {
                if thing.kind == "list" {
                    let l = try await SharedLists.create(title: thing.title, items: thing.lines)
                    listLink = l; link = URL(string: l.url)
                } else if let n = thing.note {
                    if on { link = try await NotePublisher.publish(n) } else { try await NotePublisher.unpublish(n); link = nil }
                }
            } catch { self.error = error.localizedDescription }
            linking = false
        }
    }

    private func stop(_ p: TeamShares.Place) {
        Task {
            do {
                try await TeamShares.stop(thing.key, p)
                shared.removeAll { $0.id == p.id }
                Haptics.success()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func send() {
        busy = true; error = nil
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let picked = chosen
        Task {
            var sentTo: [String] = []
            for (t, edit) in picked {
                do {
                    try await TeamShare.send(thing, to: t, edit: edit, note: words, asProject: asProject && thing.kind == "list", publicLink: listLink)
                    sentTo.append(t.name)
                    chosen[t] = nil                             // if another fails, trying again won't send this one twice
                } catch { self.error = "Not shared with \(t.name): \(error.localizedDescription)" }
            }
            loadShared()
            busy = false
            guard !sentTo.isEmpty else { return }
            Task { await store.refresh() }
            if chosen.isEmpty {
                Haptics.success()
                UndoCenter.shared.notify("Shared with \(sentTo.sorted().formatted())")
                close()
            }
        }
    }
}

// MARK: - Taking something a team shared into your own Keel

@MainActor
enum TeamAdopt {
    /// "Leg day", or "Leg day 2" when you already have one: nothing of yours is ever replaced.
    nonisolated static func free(_ name: String, taken: [String]) -> String {
        guard taken.contains(name) else { return name }
        var n = 2
        while taken.contains("\(name) \(n)") { n += 1 }
        return "\(name) \(n)"
    }

    static func label(_ kind: String) -> String {
        switch kind {
        case "event": "Add to my calendar"
        case "workout": "Copy workout"
        case "routine": "Add to my routines"
        case "meal": "Save this meal"
        case "task": "Add to my tasks"
        default: "Add to my Keel"
        }
    }

    static func add(_ item: TeamItem, from: String, ctx: ModelContext) async -> String {
        switch item.kind {
        case "event":
            guard let s = item.data?.start else { return "This event has no time" }
            if !CalendarService.shared.hasCalendarAccess { await CalendarService.shared.requestAccess() }
            let store = CalendarService.shared.store
            let e = EKEvent(eventStore: store)
            e.title = item.title
            e.calendar = store.defaultCalendarForNewEvents
            e.isAllDay = item.data?.allDay ?? false
            e.startDate = Date(timeIntervalSince1970: s / 1000)
            e.endDate = Date(timeIntervalSince1970: (item.data?.end ?? s + 3_600_000) / 1000)
            e.location = item.data?.place
            do { try store.save(e, span: .thisEvent) } catch { return "Couldn't add it. Check calendar access in Settings." }
            CalendarService.shared.invalidateEvents()
            return "Added to your calendar"
        case "routine":
            guard var r = item.data?.routine else { return "This routine is empty" }
            r.id = UUID(); r.alarm = nil; r.popUp = nil                          // no surprise alarms from someone else's routine
            RoutineStore.all += [r]
            return "Added to your routines"
        case "meal":
            guard let m = item.data?.meal else { return "This meal is empty" }
            SavedMeals.all += [SavedMeal(name: free(m.name, taken: SavedMeals.all.map(\.name)), items: m.items)]
            return "Saved to your meals"
        case "workout":
            guard let s = item.data?.workout else { return "This workout is empty" }
            return TeamTraining.copy(s)
        case "note", "meeting":
            guard let ref = item.ref, let page = try? await SpaceWork.page(ref) else { return "Couldn't get this note right now" }
            let n = Note(title: page.title, blocks: page.blocks)
            ctx.insert(n); try? ctx.save()
            return "Added to your notes"
        case "list":
            guard let ref = item.ref, let l = try? await SharedLists.load(ref) else { return "Couldn't get this list right now" }
            return SpaceChatAPI.add(ChatItem(kind: .list, title: item.title, items: l.items.filter { !$0.done }.map(\.text)), from: from, ctx: ctx)
        case "task":
            return SpaceChatAPI.add(ChatItem(kind: .task, title: item.title, body: item.body, items: item.items, due: item.due), from: from, ctx: ctx)
        default:
            return SpaceChatAPI.add(ChatItem(kind: .checklist, title: item.title, body: item.body, items: item.items), from: from, ctx: ctx)
        }
    }
}
