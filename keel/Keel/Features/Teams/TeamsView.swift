import SwiftUI

// MARK: - The Teams tab
//
// Your teams down the side; the chosen team's channels, shared work and people beside them; direct messages below.

/// A person (circle) or a team (rounded square) by their letters, always the same colour for the same name.
struct TeamBadge: View {
    let name: String
    var square = false
    var size: CGFloat = 38

    static func letters(_ name: String, square: Bool) -> String {
        let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if square { return clean.prefix(1).uppercased() + clean.dropFirst().prefix(1).lowercased() }
        let words = clean.split(separator: " ")
        return words.count > 1 ? (words[0].prefix(1) + words[words.count - 1].prefix(1)).uppercased() : clean.prefix(2).uppercased()
    }
    static func color(_ name: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.29, green: 0.38, blue: 0.66), Color(red: 0.18, green: 0.49, blue: 0.43), Color(red: 0.77, green: 0.40, blue: 0.15),
            Color(red: 0.48, green: 0.34, blue: 0.60), Color(red: 0.20, green: 0.47, blue: 0.62), Color(red: 0.68, green: 0.28, blue: 0.38),
        ]
        return palette[name.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 } % palette.count]
    }

    var body: some View {
        Text(Self.letters(name, square: square))
            .font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.color(name), in: .rect(cornerRadius: square ? size * 0.28 : size / 2))
            .accessibilityHidden(true)
    }
}

struct TeamTag: View {
    let name: String
    var body: some View {
        let c = TeamBadge.color(name)
        Text(name).font(.caption.weight(.semibold)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(c).background(c.opacity(0.14), in: .rect(cornerRadius: 7))
    }
}

struct CountBadge: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)").font(.caption2.bold()).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 2).background(.red, in: Capsule())
                .accessibilityLabel("\(count) new")
        }
    }
}

/// A chat to open: a team's channel or a direct message.
struct TeamPlace: Hashable, Identifiable {
    var team: String
    var channel = "general"
    var id: String { "\(team)/\(channel)" }
}

/// What changed in each part of a team since you last opened it here.
@MainActor
enum TeamSeen {
    static let key = "kitlocal.teams.seen"
    static func at(_ team: String, _ part: String) -> Double { (UserDefaults.standard.dictionary(forKey: key)?["\(team).\(part)"] as? Double) ?? 0 }
    static func mark(_ team: String, _ part: String) {
        var d = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        d["\(team).\(part)"] = Date().timeIntervalSince1970 * 1000
        UserDefaults.standard.set(d, forKey: key)
    }
    static func new(_ t: Team, _ part: String, kinds: [String]) -> Int {
        let since = at(t.id, part)
        return since == 0 ? 0 : Set((t.changes ?? []).filter { $0.at > since && kinds.contains($0.kind) }.map(\.ref)).count
    }
}

struct TeamsHome: View {
    private enum Sheet: Identifiable {
        case add, invite(Team), channel(Team)
        var id: String { switch self { case .add: "add"; case .invite(let t): "invite" + t.id; case .channel(let t): "channel" + t.id } }
    }
    @State private var store = TeamStore.shared
    @State private var invites: [CrewInvite] = []
    @AppStorage("kitlocal.teams.chosen") private var chosen = ""
    @State private var sheet: Sheet?
    @State private var open: TeamPlace?
    @State private var busy: String?
    @State private var error: String?

    private var team: Team? { store.groups.first(where: { $0.id == chosen }) ?? store.groups.first }

    var body: some View {
        HStack(spacing: 0) {
            rail
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(invites) { inviteCard($0) }
                    if let team { header(team); parts(team) } else { empty }
                    if !store.chats.isEmpty || team != nil { directMessages }
                    if let e = error ?? (store.loaded ? nil : store.lastError) { Text(e).font(.caption).foregroundStyle(.red) }
                }
                .padding(DS.Space.m)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await refresh() }
        }
        .premiumBackground(DS.Palette.accent)
        .navigationTitle("Teams")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { LazyView(CrewSettingsView()) } label: { Image(systemName: "person.crop.circle") }.accessibilityLabel("Your crew code and options")
            }
        }
        .navigationDestination(item: $open) { p in TeamChatView(team: p.team, channel: p.channel) }
        .sheet(item: $sheet) { s in
            NavigationStack {
                switch s {
                case .add: AddTeamView { id in chosen = id; Task { await refresh() } }
                case .invite(let t): InviteCrewView(space: t.ref)
                case .channel(let t): ChannelEditor(team: t, channel: nil)
                }
            }
        }
        .task {
            await refresh()
            while !Task.isCancelled {                       // unread counts stay fresh while this is on screen
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { break }
                await store.refresh()
            }
        }
    }

    // MARK: The teams down the side

    private var rail: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                ForEach(store.groups) { t in
                    Button { withAnimation(DS.spring) { chosen = t.id }; Haptics.tap() } label: {
                        TeamBadge(name: t.name, square: true, size: 46)
                            .padding(4)
                            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(DS.Palette.ink, lineWidth: t.id == team?.id ? 2 : 0) }
                            .overlay(alignment: .topTrailing) { CountBadge(count: t.id == team?.id ? 0 : t.badge).offset(x: 4, y: -2) }
                            .opacity(t.waitingToJoin ? 0.5 : 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.name)
                    .accessibilityAddTraits(t.id == team?.id ? .isSelected : [])
                }
                Button { sheet = .add } label: {
                    Image(systemName: "plus").font(.headline).foregroundStyle(DS.Palette.ink)
                        .frame(width: 46, height: 46).background(DS.Palette.elevated, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Start or join a team").accessibilityIdentifier("teams.add")
            }
            .padding(.vertical, 14)
        }
        .frame(width: 68)
        .background(DS.Palette.ink.opacity(0.06))
    }

    // MARK: The chosen team

    private func header(_ t: Team) -> some View {
        HStack(spacing: 18) {
            Text(t.name).font(DS.Font.title).foregroundStyle(DS.Palette.ink).lineLimit(2)
            Spacer()
            if !t.waitingToJoin {
                if t.mayInvite {
                    Button { sheet = .invite(t) } label: { Image(systemName: "person.badge.plus") }.accessibilityLabel("Invite people").accessibilityIdentifier("teams.invite")
                }
                NavigationLink { LazyView(TeamPeopleView(teamID: t.id)) } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("People and settings").accessibilityIdentifier("teams.people")
            }
        }
        .font(.title3).foregroundStyle(DS.Palette.ink).buttonStyle(.plain)
    }

    @ViewBuilder private func parts(_ t: Team) -> some View {
        if t.waitingToJoin {
            card("Waiting to join") {
                Text("An admin of \(t.name) needs to let you in. You'll get an alert when they do.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                Button("Take back my request", role: .destructive) { Task { await Crew.leave(t.ref); await refresh() } }.font(.subheadline)
            }
        } else {
            let asking = t.isAdmin ? (t.people ?? []).filter(\.pending) : []
            if !asking.isEmpty {
                card("Asking to join") { ForEach(asking) { p in askingRow(p, t) } }
            }
            card("Channels", add: t.mayAddChannels ? { sheet = .channel(t) } : nil) {
                ForEach(t.channels ?? []) { c in
                    NavigationLink { LazyView(TeamChatView(team: t.id, channel: c.id)) } label: {
                        row(c.name, icon: c.isPrivate ? "lock" : "number", count: c.unread)
                    }
                    .accessibilityIdentifier("channel.\(c.name)")
                }
            }
            if !t.isGuest { sharedWork(t) }
        }
    }

    private func sharedWork(_ t: Team) -> some View {
        card("Shared work") {
            NavigationLink { LazyView(TeamProjectsView(teamID: t.id)) } label: { row("Projects", icon: "rectangle.split.3x1", count: TeamSeen.new(t, "projects", kinds: ["project"])) }
            NavigationLink { LazyView(TeamItemsView(teamID: t.id, part: .notes)) } label: { row("Notes", icon: "doc.text", count: TeamSeen.new(t, "notes", kinds: ["note", "meeting"])) }
            NavigationLink { LazyView(TeamTasksView(teamID: t.id)) } label: { row("Tasks", icon: "checkmark.circle", count: TeamSeen.new(t, "tasks", kinds: ["task"])) }
            NavigationLink { LazyView(TeamItemsView(teamID: t.id, part: .lists)) } label: { row("Lists", icon: "checklist", count: TeamSeen.new(t, "lists", kinds: ["list", "checklist"])) }
            NavigationLink { LazyView(TeamItemsView(teamID: t.id, part: .calendar)) } label: { row("Calendar", icon: "calendar", count: TeamSeen.new(t, "calendar", kinds: ["event"])) }
            NavigationLink { LazyView(TeamItemsView(teamID: t.id, part: .files)) } label: { row("Files", icon: "folder", count: TeamSeen.new(t, "files", kinds: ["file"])) }
            NavigationLink { LazyView(TeamItemsView(teamID: t.id, part: .routines)) } label: { row("Routines and meals", icon: "fork.knife", count: TeamSeen.new(t, "routines", kinds: ["routine", "meal"])) }
            NavigationLink { LazyView(TeamTrainView(teamID: t.id)) } label: { row("Training", icon: "dumbbell", count: 0) }
        }
    }

    // MARK: Direct messages

    private var directMessages: some View {
        // By person, not by name: two people called the same thing hid one of them.
        let known = TeamShare.written(store.chats)
        let others = (team?.members ?? []).filter { $0.id != team?.me?.id && !known.contains($0.id) }
        return card("Direct messages") {
            ForEach(store.chats) { d in
                NavigationLink { LazyView(TeamChatView(team: d.id, channel: "general")) } label: { person(d.name, detail: d.channels?.first?.last?.text, count: d.unread) }
            }
            ForEach(others) { p in
                Button { message(p) } label: { person(p.name, detail: busy == p.id ? "Opening…" : nil, count: 0) }
            }
            if store.chats.isEmpty && others.isEmpty {
                Text("Invite someone to write to them here.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    private func person(_ name: String, detail: String?, count: Int) -> some View {
        HStack(spacing: 12) {
            TeamBadge(name: name, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(count > 0 ? .semibold : .regular).foregroundStyle(DS.Palette.ink)
                if let detail, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1) }
            }
            Spacer()
            CountBadge(count: count)
        }
        .frame(minHeight: 40).contentShape(Rectangle())
    }

    private func message(_ p: TeamPerson) {
        guard let team, busy == nil else { return }
        busy = p.id
        Task {
            do {
                let id = try await TeamShare.directMessage(team: team.id, person: p.id)
                await store.refresh()
                open = TeamPlace(team: id)
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }

    // MARK: Pieces

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Work and plan with other people").font(DS.Font.title).foregroundStyle(DS.Palette.ink)
            Text("A team has channels to talk in, and projects, notes, tasks and a calendar you share. Everything else in Keel stays private.")
                .foregroundStyle(DS.Palette.inkSoft)
            Button("Start or join a team") { sheet = .add }.buttonStyle(.borderedProminent)
        }
        .bodyCard()
    }

    private func card<C: View>(_ title: String, add: (() -> Void)? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                Spacer()
                if let add { Button(action: add) { Image(systemName: "plus") }.accessibilityLabel("Add to \(title)") }
            }
            content()
        }
        .buttonStyle(.plain)
        .bodyCard()
    }

    private func row(_ title: String, icon: String, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(DS.Palette.inkSoft).frame(width: 24)
            Text(title).fontWeight(count > 0 ? .semibold : .regular).foregroundStyle(DS.Palette.ink)
            Spacer()
            CountBadge(count: count)
        }
        .frame(minHeight: 40).contentShape(Rectangle())
    }

    private func askingRow(_ p: TeamPerson, _ t: Team) -> some View {
        HStack(spacing: 12) {
            TeamBadge(name: p.name, size: 34)
            Text(p.name).foregroundStyle(DS.Palette.ink)
            Spacer()
            Button("Let in") { answer(p, t, ["approve": true]) }.buttonStyle(.borderedProminent).controlSize(.small)
            Button("No") { answer(p, t, ["remove": true]) }.buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func answer(_ p: TeamPerson, _ t: Team, _ body: [String: Any]) {
        Task {
            do { store.take(try await TeamServer.post("space/\(t.id)/people/\(p.id)", body)); Haptics.success() }
            catch { self.error = error.localizedDescription }
        }
    }

    private func inviteCard(_ inv: CrewInvite) -> some View {
        HStack(spacing: 12) {
            TeamBadge(name: inv.spaceName, square: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(inv.spaceName).font(.body.weight(.semibold))
                Text("\(inv.from) invited you").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer()
            if busy == inv.id { ProgressView() } else {
                Button("Join") { respond(inv, true) }.buttonStyle(.borderedProminent).controlSize(.small)
                Button("No") { respond(inv, false) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
        .bodyCard()
    }

    private func respond(_ inv: CrewInvite, _ accept: Bool) {
        busy = inv.id
        Task {
            do {
                if let ref = try await Crew.respond(inv, accept: accept) { chosen = ref.id }
                invites.removeAll { $0.id == inv.id }
                await store.refresh()
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }

    private func refresh() async {
        error = nil
        await Crew.sync()
        if Crew.available { invites = (try? await Crew.invites()) ?? invites }
    }
}

// MARK: - Start or join

struct AddTeamView: View {
    var done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Team name, like Family or Studio", text: $name).accessibilityIdentifier("teams.name")
                Button("Create team") { run { try await Spaces.create(name.trimmingCharacters(in: .whitespaces)).id } }
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: { Text("Start a team") } footer: { Text("Only people you invite can get in.") }
            Section {
                TextField("Paste an invite link", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Join") {
                    run {
                        guard let ref = Spaces.ref(link) else { throw TeamFailure(why: "That doesn't look like a Keel team link.") }
                        return try await Crew.join(ref.id)
                    }
                }
                .disabled(busy || link.isEmpty)
            } header: { Text("Join a team") } footer: { Text("Some teams ask an admin before letting you in.") }
            if busy { ProgressView() }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle("Add a team").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    }

    private func run(_ work: @escaping () async throws -> String) {
        busy = true; error = nil
        Task {
            do { let id = try await work(); Haptics.success(); done(id); dismiss() } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - People, who can do what, alerts

struct TeamPeopleView: View {
    let teamID: String
    @Environment(\.dismiss) private var dismiss
    @State private var store = TeamStore.shared
    @State private var inviting = false
    @State private var removing: TeamPerson?
    @State private var guesting: TeamPerson?
    @State private var leaving = false
    @State private var renaming = false
    @State private var name = ""
    @State private var error: String?
    @State private var picked: [String: String] = [:]     // what you chose, shown while it's being saved

    var body: some View {
        List {
            if let t = store.team(teamID) {
                Section { ForEach(t.people ?? []) { p in personRow(p, t) } }
                rules(t)
                alerts(t)
                if t.locked == false { oldLink(t) }
                Section {
                    if t.isAdmin { Button("Rename team") { name = t.name; renaming = true } }
                    Button("Leave team", role: .destructive) { leaving = true }
                }
            } else { ProgressView() }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.team(teamID)?.mayInvite == true {
                ToolbarItem(placement: .topBarTrailing) { Button("Invite") { inviting = true } }
            }
        }
        .task { await store.refresh() }
        .sheet(isPresented: $inviting) { if let t = store.team(teamID) { NavigationStack { InviteCrewView(space: t.ref) } } }
        .sheet(item: $guesting) { p in
            NavigationStack { GuestChannels(team: teamID, person: p) { picked in set("people/\(p.id)", ["role": "guest", "channels": picked]) } }
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            if let p = removing { Button("Remove", role: .destructive) { set("people/\(p.id)", ["remove": true]) } }
        } message: { Text("Their access ends straight away. What they shared stays with the team.") }
        .confirmationDialog("Leave this team?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave", role: .destructive, action: leave)
        } message: {
            Text((store.team(teamID)?.members.count ?? 2) < 2 ? "You're the only one here, so the team and everything in it is deleted." : "You'll need a new invite to come back.")
        }
        .alert("Rename team", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { set("settings", ["name": name]) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func personRow(_ p: TeamPerson, _ t: Team) -> some View {
        HStack(spacing: 12) {
            TeamBadge(name: p.name)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name)
                Text(detail(p, t)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer()
            if p.pending {
                Button("Let in") { set("people/\(p.id)", ["approve": true]) }.buttonStyle(.borderedProminent).controlSize(.small)
                Button("No") { set("people/\(p.id)", ["remove": true]) }.buttonStyle(.bordered).controlSize(.small)
            } else if t.isAdmin && (p.role != "owner" || t.me?.role == "owner") {
                Menu(Self.role(p.role)) {
                    if t.me?.role == "owner" { Button("Owner") { set("people/\(p.id)", ["role": "owner"]) } }
                    Button("Admin") { set("people/\(p.id)", ["role": "admin"]) }
                    Button("Member") { set("people/\(p.id)", ["role": "member"]) }
                    Button("Guest, only some channels…") { guesting = p }
                    if p.id != t.me?.id { Button("Remove from team", role: .destructive) { removing = p } }
                }
                .font(.subheadline)
            } else {
                Text(Self.role(p.role)).font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    static func role(_ r: String) -> String { switch r { case "owner": "Owner"; case "admin": "Admin"; case "guest": "Guest"; default: "Member" } }

    private func detail(_ p: TeamPerson, _ t: Team) -> String {
        if p.pending { return "Asking to join" }
        if p.id == t.me?.id { return "You" }
        if p.role == "guest" {
            let names = (t.channels ?? []).filter { p.channels.contains($0.id) }.map { "#\($0.name)" }
            return names.isEmpty ? "No channels yet" : "Only " + names.formatted()
        }
        if p.hereNow { return "Here now" }
        if p.seen == 0 { return "Hasn't opened it yet" }
        return "Active " + Date(timeIntervalSince1970: p.seen / 1000).formatted(.relative(presentation: .named))
    }

    @ViewBuilder private func rules(_ t: Team) -> some View {
        if let s = t.settings, !t.isGuest {
            Section("Who can do what") {
                Picker("Invite people", selection: pick(s.invite, "invite")) { Text("Admins").tag("admins"); Text("Members").tag("members") }
                Picker("Create channels", selection: pick(s.channels, "channels")) { Text("Admins").tag("admins"); Text("Members").tag("members") }
                Picker("Join by link", selection: pick(s.link, "link")) { Text("Off").tag("off"); Text("Ask an admin first").tag("ask"); Text("Anyone with the link").tag("open") }
            }
            .disabled(!t.isAdmin)
        }
    }
    private func pick(_ now: String, _ key: String) -> Binding<String> { Binding(get: { picked[key] ?? now }, set: { picked[key] = $0; set("settings", [key: $0]) }) }

    private func alerts(_ t: Team) -> some View {
        Section {
            Picker("Notify me about", selection: Binding(get: { picked["notify"] ?? t.me?.notify ?? "all" }, set: { picked["notify"] = $0; set("me", ["notify": $0]) })) {
                Text("Everything").tag("all"); Text("Mentions and my tasks").tag("mentions"); Text("Nothing").tag("none")
            }
        } header: { Text("Alerts from this team") }
    }

    /// A space from before teams: its link still works until everyone has updated.
    private func oldLink(_ t: Team) -> some View {
        Section {
            Button("Close the old link now") { set("settings", ["lock": true]) }.disabled(!t.isAdmin)
        } header: { Text("Old invite link") } footer: {
            let names = t.waiting ?? []
            Text("This team began as a shared space, so its old link still opens it. That stops by itself once everyone has updated Keel"
                 + (names.isEmpty ? "." : ". Still waiting for \(names.formatted()). If you close it now, they need to update to get back in."))
        }
    }

    private func set(_ path: String, _ body: [String: Any]) {
        error = nil
        Task {
            do { store.take(try await TeamServer.post("space/\(teamID)/\(path)", body)); Haptics.success() }
            catch { self.error = error.localizedDescription }
            for k in body.keys { picked[k] = nil }
        }
    }
    private func leave() {
        guard let t = store.team(teamID) else { return }
        Task { await Crew.leave(t.ref); await store.refresh(); dismiss() }
    }
}

private struct GuestChannels: View {
    let team: String
    let person: TeamPerson
    var save: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []
    var body: some View {
        List {
            Section {
                ForEach(TeamStore.shared.team(team)?.channels ?? []) { c in
                    Toggle(c.isPrivate ? c.name : "#\(c.name)", isOn: Binding(get: { picked.contains(c.id) }, set: { if $0 { picked.insert(c.id) } else { picked.remove(c.id) } }))
                }
            } footer: { Text("\(person.name) will only see these channels and what's shared in them.") }
        }
        .navigationTitle("Guest").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save(Array(picked)); dismiss() }.disabled(picked.isEmpty) }
        }
        .onAppear { picked = Set(person.channels) }
    }
}

// MARK: - Channels

struct ChannelEditor: View {
    let team: Team
    let channel: TeamChannel?
    var deleted: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isPrivate = false
    @State private var people: Set<String> = []
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section { TextField("Channel name", text: $name).accessibilityIdentifier("channel.name") }
            if channel == nil {
                Section { Toggle("Private", isOn: $isPrivate) } footer: { Text(isPrivate ? "Only the people you pick can see it." : "Everyone in \(team.name) can see it.") }
            }
            if isPrivate {
                Section("People") {
                    ForEach(team.members.filter { $0.id != team.me?.id }) { p in
                        Toggle(p.name, isOn: Binding(get: { people.contains(p.id) }, set: { if $0 { people.insert(p.id) } else { people.remove(p.id) } }))
                    }
                }
            }
            if let channel, channel.id != "general" {
                Section { Button("Delete channel", role: .destructive) { confirming = true } }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle(channel == nil ? "New channel" : "Channel").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(["name": name, "private": isPrivate, "people": Array(people)]) }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog("Delete #\(channel?.name ?? "")?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { save(["delete": true]) }
        } message: { Text("Its messages, and the files and other things shared only there, are deleted for everyone.") }
        .onAppear {
            guard let channel else { return }
            name = channel.name; isPrivate = channel.isPrivate; people = Set(channel.people)
        }
    }

    private func save(_ body: [String: Any]) {
        busy = true; error = nil
        Task {
            do {
                TeamStore.shared.take(try await TeamServer.post("space/\(team.id)/channels" + (channel.map { "/\($0.id)" } ?? ""), body))
                Haptics.success(); dismiss()
                if body["delete"] != nil { deleted() }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// What a team alert opens: its channel, the team itself, or (for a space you only joined by link) the older chat.
struct ChatFromAlert: View {
    let target: String                      // "id", "id/channel" or "team:id"
    @State private var store = TeamStore.shared
    @State private var tried = false

    static func parse(_ s: String) -> (id: String, channel: String?, isTeam: Bool) {
        if s.hasPrefix("team:") { return (String(s.dropFirst(5)), nil, true) }
        let p = s.split(separator: "/", maxSplits: 1).map(String.init)
        return (p.first ?? s, p.count > 1 ? p[1] : nil, false)
    }

    var body: some View {
        let t = Self.parse(target)
        Group {
            if store.team(t.id) != nil {
                if t.isTeam { TeamsHome() } else { TeamChatView(team: t.id, channel: t.channel ?? "general") }
            } else if t.isTeam || (Crew.available && !tried) {
                TeamsHome()
            } else {
                SpaceChatView(space: Spaces.all.first(where: { $0.id == t.id }) ?? SpaceRef(id: t.id, name: "Shared space", url: ""))
            }
        }
        .task {
            if t.isTeam, store.team(t.id) != nil { UserDefaults.standard.set(t.id, forKey: "kitlocal.teams.chosen") }
            await store.refresh(); tried = true
        }
    }
}
