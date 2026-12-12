import SwiftUI

// MARK: - Crewmates and Messages
//
// A crewmate is someone with their own Keel account. You invite a crewmate to a shared space; they get a notification
// and choose to join. Messages lists the conversation of every space you're in, with invites on top. Nothing of
// yours is visible to anyone: only the spaces they were invited to and joined. Your Keel server keeps the invites
// and your list of spaces (so they reach all your devices); messages stay in each space's own chat.

struct CrewProfile: Codable { var name: String; var code: String; var findable: Bool }
struct CrewPerson: Codable, Identifiable, Hashable { var code: String; var name: String; var id: String { code } }
struct CrewInvite: Codable, Identifiable, Hashable { var id: String; var space: String; var spaceName: String; var from: String; var at: Double }

@MainActor
enum Crew {
    static let activeKey = "crew.active"           // you're in a space or have an invite: Messages has something to show
    static let pendingKey = "crew.pending"          // invites waiting (badge on Messages)

    /// Crewmates need a Keel account: Sign in with Apple on your Keel server.
    static var available: Bool { KeelServer.isConfigured && KeelAccount.shared.isSignedIn }

    private static func get<T: Decodable>(_ path: String, _ type: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await KeelCloud.call(path, auth: true))
    }
    private static func post(_ path: String, _ body: [String: Any], method: String = "POST") async throws -> Data {
        try await KeelCloud.call(path, method: method, body: body, auth: true)
    }

    static func profile() async throws -> CrewProfile {
        try JSONDecoder().decode(CrewProfile.self, from: try await post("crew/me", ["name": SharedLists.myName]))
    }
    static func setFindable(_ on: Bool) async throws -> CrewProfile {
        try JSONDecoder().decode(CrewProfile.self, from: try await post("crew/me", ["findable": on, "name": SharedLists.myName]))
    }
    static func find(_ q: String) async throws -> [CrewPerson] {
        struct R: Decodable { var people: [CrewPerson] }
        return try JSONDecoder().decode(R.self, from: try await post("crew/find", ["q": q])).people
    }
    static func mates() async throws -> [CrewPerson] {
        struct R: Decodable { var mates: [CrewPerson] }
        return try await get("crew/mates", R.self).mates
    }
    static func invites() async throws -> [CrewInvite] {
        struct R: Decodable { var invites: [CrewInvite] }
        let list = try await get("crew/invites", R.self).invites
        UserDefaults.standard.set(list.count, forKey: pendingKey)
        if !list.isEmpty { activate() }
        return list
    }
    static func invite(_ person: CrewPerson, to space: SpaceRef) async throws -> Bool {
        let d = try await post("crew/invite", ["space": space.id, "code": person.code])
        return ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["already"] as? Bool) == true
    }
    /// Join (or turn down) an invite. Joining adds the space here and turns on its message alerts on this device.
    static func respond(_ invite: CrewInvite, accept: Bool) async throws -> SpaceRef? {
        let d = try await post("crew/invites/\(invite.id)", ["accept": accept, "name": SharedLists.myName])
        UserDefaults.standard.set(max(0, UserDefaults.standard.integer(forKey: pendingKey) - 1), forKey: pendingKey)
        guard accept else { return nil }
        let ref = try JSONDecoder().decode(SpaceRef.self, from: d)
        Spaces.all = [ref] + Spaces.all.filter { $0.id != ref.id }
        UserDefaults.standard.set(true, forKey: "crew.registered.\(ref.id)")
        activate()
        await SpaceChatAPI.watch(ref.id)
        return ref
    }

    /// You created or joined a space by link: the server records you in it, so you can invite crewmates to it.
    static func register(_ space: SpaceRef) async {
        activate()
        guard available else { return }
        if (try? await post("crew/spaces", ["id": space.id, "name": SharedLists.myName])) != nil {
            UserDefaults.standard.set(true, forKey: "crew.registered.\(space.id)")
        }
    }
    static func leave(_ space: SpaceRef) async {
        UserDefaults.standard.removeObject(forKey: "crew.registered.\(space.id)")
        guard available else { return }
        _ = try? await KeelCloud.call("crew/spaces/\(space.id)", method: "DELETE", auth: true)
    }

    /// Brings this device up to date: spaces you joined on another device, spaces made before crewmates existed,
    /// invite alerts on this device. Cheap; runs when Messages opens and when Keel comes to the front.
    static func sync() async {
        if !Spaces.all.isEmpty { activate() }
        guard available else { return }
        registerPush()
        struct R: Decodable { var spaces: [SpaceRef] }
        if let server = try? await get("crew/spaces", R.self).spaces {
            let have = Set(Spaces.all.map(\.id))
            let new = server.filter { !have.contains($0.id) }
            if !new.isEmpty {
                Spaces.all = Spaces.all + new
                for s in new { UserDefaults.standard.set(true, forKey: "crew.registered.\(s.id)"); await SpaceChatAPI.watch(s.id) }
            }
        }
        for s in Spaces.all where !UserDefaults.standard.bool(forKey: "crew.registered.\(s.id)") { await register(s) }
        _ = try? await invites()
    }

    private static func registerPush() {
        guard let t = UserDefaults.standard.string(forKey: MailPush.tokenKey),
              UserDefaults.standard.string(forKey: "crew.push.token") != t else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        Task {
            if (try? await post("crew/push", ["token": t, "sandbox": sandbox])) != nil {
                UserDefaults.standard.set(t, forKey: "crew.push.token")
            }
        }
    }

    static func activate() {
        UserDefaults.standard.set(true, forKey: activeKey)
        TabBarConfig.addMessagesOnce()
    }
}

// MARK: - Messages tab

struct MessagesView: View {
    @State private var spaces = Spaces.all
    @State private var invites: [CrewInvite] = []
    @State private var previews: [String: (text: String, unread: Int, at: Date)] = [:]
    @State private var busy: String?
    @State private var error: String?
    @State private var open: SpaceRef?

    private var sorted: [SpaceRef] {
        spaces.sorted { (previews[$0.id]?.at ?? .distantPast) > (previews[$1.id]?.at ?? .distantPast) }
    }

    var body: some View {
        List {
            if !invites.isEmpty {
                Section("Invites") {
                    ForEach(invites) { inv in inviteRow(inv) }
                }
            }
            if spaces.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right").font(.largeTitle).foregroundStyle(DS.Palette.inkSoft)
                        Text("Messages work inside shared spaces").font(.headline)
                        Text("Make a space for your family or team, or join one you're invited to. Then talk here.")
                            .font(.subheadline).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
                        NavigationLink { SpacesView() } label: { Text("Start a shared space") }
                            .buttonStyle(.borderedProminent).padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                }
            } else {
                Section("Your spaces") {
                    ForEach(sorted) { s in
                        NavigationLink { LazyView(SpaceChatView(space: s)) } label: { spaceRow(s) }
                    }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .navigationTitle("Messages")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { CrewSettingsView() } label: { Image(systemName: "person.2.circle") }
                    .accessibilityLabel("Your crew")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SpacesView() } label: { Image(systemName: "person.3") }
                    .accessibilityLabel("Shared spaces")
            }
        }
        .task { await refresh() }
        .refreshable { await refresh() }
        .navigationDestination(item: $open) { s in SpaceChatView(space: s) }
    }

    private func inviteRow(_ inv: CrewInvite) -> some View {
        HStack(spacing: 12) {
            Avatar(name: inv.spaceName)
            VStack(alignment: .leading, spacing: 2) {
                Text(inv.spaceName).font(.body.weight(.semibold))
                Text("From \(inv.from)").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer()
            if busy == inv.id { ProgressView() } else {
                Button("Join") { answer(inv, true) }.buttonStyle(.borderedProminent).controlSize(.small)
                Button("No") { answer(inv, false) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    private func spaceRow(_ s: SpaceRef) -> some View {
        let p = previews[s.id]
        return HStack(spacing: 12) {
            Avatar(name: s.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.body.weight(.semibold))
                Text(p?.text ?? "No messages yet").font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
            }
            Spacer()
            if let n = p?.unread, n > 0 {
                Text("\(n)").font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(.red, in: Capsule())
            }
        }
    }

    private func answer(_ inv: CrewInvite, _ accept: Bool) {
        busy = inv.id
        Task {
            do {
                let ref = try await Crew.respond(inv, accept: accept)
                invites.removeAll { $0.id == inv.id }
                spaces = Spaces.all
                if let ref { open = ref }
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }

    private func refresh() async {
        error = nil
        await Crew.sync()
        spaces = Spaces.all
        if Crew.available { invites = (try? await Crew.invites()) ?? invites }
        let me = SharedLists.myName
        for s in spaces {
            guard let page = try? await SpaceChatAPI.load(s.id, after: 0) else { continue }
            let seen = SpaceChatAPI.seen(s.id)
            let unread = page.messages.filter { $0.id > seen && $0.by != me }.count
            if let m = page.messages.last {
                let what = m.item.map { "\($0.kind.rawValue.capitalized): \($0.title)" } ?? m.text
                previews[s.id] = ("\(m.by == me ? "You" : m.by): \(what)", unread, m.date)
            } else {
                previews[s.id] = ("No messages yet", 0, .distantPast)
            }
        }
    }
}

private struct Avatar: View {
    let name: String
    var body: some View {
        let palette: [Color] = [.indigo, .orange, .teal, .purple, .blue, .pink, .green]
        let i = abs(name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % palette.count
        Text(String(name.prefix(1)).uppercased())
            .font(.headline).foregroundStyle(.white)
            .frame(width: 38, height: 38).background(palette[i].gradient, in: Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - Invite crewmates to a space

struct InviteCrewView: View {
    let space: SpaceRef
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CrewPerson] = []
    @State private var mates: [CrewPerson] = []
    @State private var sent: Set<String> = []
    @State private var note: String?
    @State private var searching = false

    var body: some View {
        List {
            if Crew.available {
                Section {
                    TextField("Name, email or crew code", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { search() }
                        .accessibilityIdentifier("crew.search")
                } footer: { Text("Crewmates are people already on Keel. Ask for their crew code, or find them by name if they turned that on.") }
                if searching { ProgressView() }
                if !results.isEmpty { Section("Found") { ForEach(results) { personRow($0) } } }
                if !mates.isEmpty { Section("Your crewmates") { ForEach(mates) { personRow($0) } } }
            } else {
                Section { Text("Sign in with Apple in Settings → Account to invite crewmates by name. You can still send a link.").foregroundStyle(DS.Palette.inkSoft) }
            }
            Section {
                if let u = URL(string: space.url) {
                    ShareLink(item: u, subject: Text(space.name), message: Text("Join \(space.name) on Keel")) {
                        Label("Send an invite link", systemImage: "link")
                    }
                }
            } header: { Text("Not on Keel yet") } footer: { Text("Messages, email or AirDrop. Anyone with the link can join this space.") }
            if let note { Text(note).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
        }
        .navigationTitle("Invite to \(space.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task {
            await Crew.register(space)
            mates = (try? await Crew.mates()) ?? []
        }
        .onChange(of: query) { _, q in if q.isEmpty { results = [] } }
    }

    private func personRow(_ p: CrewPerson) -> some View {
        HStack(spacing: 12) {
            Avatar(name: p.name)
            Text(p.name)
            Spacer()
            if sent.contains(p.code) {
                Text("Sent").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Button("Invite") { invite(p) }.buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        searching = true
        Task {
            do {
                results = try await Crew.find(q)
                note = results.isEmpty ? "Nobody found. They may need to share their crew code with you." : nil
            } catch { note = error.localizedDescription }
            searching = false
        }
    }

    private func invite(_ p: CrewPerson) {
        Task {
            do {
                let already = try await Crew.invite(p, to: space)
                sent.insert(p.code)
                note = already ? "\(p.name) is already in \(space.name)." : "Invited \(p.name). They'll get a notification."
            } catch KeelCloud.Failure.http(let c) where c == 404 {
                note = "No crewmate has that code."
            } catch { note = error.localizedDescription }
        }
    }
}

// MARK: - Your crew settings

struct CrewSettingsView: View {
    @State private var profile: CrewProfile?
    @State private var error: String?

    var body: some View {
        Form {
            if !Crew.available {
                Section { Text("Sign in with Apple in Settings → Account to get a crew code and receive invites.").foregroundStyle(DS.Palette.inkSoft) }
            } else if let p = profile {
                Section {
                    HStack {
                        Text("KEEL-\(p.code)").font(.title3.monospaced().weight(.semibold)).textSelection(.enabled)
                        Spacer()
                        ShareLink(item: "My Keel crew code is KEEL-\(p.code). Add me in Keel → Messages.") { Image(systemName: "square.and.arrow.up") }
                    }
                } header: { Text("Your crew code") } footer: { Text("Share it so others can invite you to their spaces.") }
                Section {
                    Toggle("Let crewmates find me by name", isOn: Binding(get: { p.findable }, set: { on in
                        Task { if let p = try? await Crew.setFindable(on) { profile = p } }
                    }))
                } footer: { Text("Off: only people you give your code to can invite you. Either way, nobody sees your tasks, notes or anything else of yours. Only spaces you join are shared.") }
            } else if let error { Text(error).foregroundStyle(.red) } else { ProgressView() }
        }
        .navigationTitle("Your crew")
        .task {
            guard Crew.available else { return }
            do { profile = try await Crew.profile() } catch { self.error = error.localizedDescription }
        }
    }
}
