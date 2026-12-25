import SwiftUI
import SwiftData

// MARK: - Teams: what the app knows about them
//
// One request ("crew/home") brings every team at once: people, channels with unread counts, tasks, events and what
// changed. It's kept on this device so Today, Tasks and Calendar show it straight away, and refreshed quietly.
// Your Keel sign-in is what gets you in; the server checks it on every request (backend/src/chat.ts).

/// The details of something shared. Each kind uses the few it needs.
struct TeamData: Codable, Hashable {
    var status: String?
    var start: Double?, end: Double?, allDay: Bool?, place: String?       // events (milliseconds)
    var url: String?, size: Int?, type: String?                            // lists, files
    var body: String?, items: [String]?
    var workout: StrengthSession?, unit: String?, best: String?
    var routine: Routine?
    var meal: SavedMeal?
}

struct TeamItem: Codable, Hashable {
    var kind: String
    var title: String
    var body: String?
    var items: [String]?
    var due: String?
    var ref: String?
    var project: String?
    var who: String?
    var data: TeamData?
}

struct TeamMessage: Codable, Identifiable, Hashable {
    struct Reaction: Codable, Hashable { var emoji: String; var n: Int; var mine: Bool }
    var id: Int
    var by: String
    var uid: String
    var text: String
    var at: Double
    var item: TeamItem?
    var rev: Int
    var thread: Int
    var edited: Bool
    var gone: Bool
    var replies: Int
    var mentions: [String]
    var reactions: [Reaction]
    var date: Date { Date(timeIntervalSince1970: at / 1000) }
}

struct TeamPerson: Codable, Identifiable, Hashable {
    var id: String; var name: String; var role: String; var pending: Bool; var seen: Double; var channels: [String]
    var hereNow: Bool { Date().timeIntervalSince1970 * 1000 - seen < 120_000 }
}
struct TeamChannel: Codable, Identifiable, Hashable {
    struct Last: Codable, Hashable { var by: String; var uid: String; var text: String; var at: Double }
    enum CodingKeys: String, CodingKey { case id, name, isPrivate = "private", people, unread, mentions, last }
    var id: String; var name: String; var isPrivate: Bool; var people: [String]; var unread: Int; var mentions: Int; var last: Last?
}
struct TeamTodo: Codable, Identifiable, Hashable {
    var id: String; var title: String; var status: String; var assignee: String; var who: String; var due: String; var notes: String
    var updated: Double; var by: String; var project: String; var projectName: String
    var done: Bool { status == "done" }
    var dueDate: Date? { TeamDates.day(due) }
}
struct TeamThing: Codable, Identifiable, Hashable {
    var id: String; var kind: String; var title: String; var data: TeamData; var channel: String?; var perm: String; var by: String; var uid: String; var updated: Double; var canEdit: Bool
    var start: Date? { data.start.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var end: Date? { data.end.map { Date(timeIntervalSince1970: $0 / 1000) } }
}
struct TeamChange: Codable, Identifiable, Hashable { var id: Int; var by: String; var what: String; var title: String; var kind: String; var ref: String; var at: Double }

struct TeamShareChoice: Codable, Hashable { var count = false, workouts = false, health = false }

struct Team: Codable, Identifiable, Hashable {
    struct Mine: Codable, Hashable { var id: String; var role: String; var notify: String; var share: TeamShareChoice }
    struct Rules: Codable, Hashable { var invite: String; var channels: String; var link: String; var goal: Int }
    var id: String
    var kind: String
    var name: String
    var url: String?
    var pending: Bool?                  // you asked to join; an admin hasn't answered yet
    var me: Mine?
    var settings: Rules?
    var people: [TeamPerson]?
    var channels: [TeamChannel]?
    var tasks: [TeamTodo]?
    var events: [TeamThing]?
    var changes: [TeamChange]?
    var locked: Bool?
    var waiting: [String]?

    var isDM: Bool { kind == "dm" }
    var waitingToJoin: Bool { pending == true }
    var isAdmin: Bool { !isDM && (me?.role == "owner" || me?.role == "admin") }
    var isGuest: Bool { me?.role == "guest" }
    var unread: Int { (channels ?? []).reduce(0) { $0 + $1.unread } }
    /// What deserves a red badge: everything, or only mentions when that's what you asked for.
    var badge: Int { me?.notify == "none" ? 0 : me?.notify == "mentions" ? (channels ?? []).reduce(0) { $0 + $1.mentions } : unread }
    var members: [TeamPerson] { (people ?? []).filter { !$0.pending } }
    var mayInvite: Bool { isAdmin || (me?.role == "member" && settings?.invite == "members") }
    var mayAddChannels: Bool { !isDM && !isGuest && (isAdmin || settings?.channels == "members") }
    var ref: SpaceRef { SpaceRef(id: id, name: name, url: url ?? "") }
    func isMine(_ t: TeamTodo) -> Bool { !t.who.isEmpty && t.who == me?.id }
}

/// A task with the team it's from.
struct TeamLine: Identifiable { var team: Team; var task: TeamTodo; var id: String { team.id + task.id } }
/// An event with the team it's from.
struct TeamOccasion: Identifiable { var team: Team; var event: TeamThing; var id: String { team.id + event.id } }

enum TeamDates {
    /// The day as the server keeps it, in your own time zone.
    static func string(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }
    static func day(_ s: String) -> Date? {
        guard s.count >= 10 else { return nil }
        if s.count > 10, let d = ISO8601DateFormatter().date(from: s) { return d }
        let p = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}

// MARK: Talking to the server

struct TeamFailure: LocalizedError { let why: String; var errorDescription: String? { why } }

@MainActor
enum TeamServer {
    static func raw(_ path: String, _ query: [String: String] = [:], method: String = "GET", body: Data? = nil, type: String = "application/json") async throws -> Data {
        guard let base = KeelServer.baseURL, let code = KeelServer.accessCode, !code.isEmpty else { throw KeelCloud.Failure.noServer }
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "v", value: "2")] + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = c?.url else { throw KeelCloud.Failure.noServer }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = body.map { $0.count > 100_000 } == true ? 90 : 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        if let body { req.httpBody = body; req.setValue(type, forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Why: Decodable { var error: String }
            if let w = try? JSONDecoder().decode(Why.self, from: data), w.error.first?.isUppercase == true { throw TeamFailure(why: w.error) }
            throw KeelCloud.Failure.http(status)
        }
        return data
    }
    static func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [String: String] = [:]) async throws -> T {
        let d = try await raw(path, query)
        return try await Task.detached { try JSONDecoder().decode(T.self, from: d) }.value
    }
    @discardableResult
    static func post(_ path: String, _ body: [String: Any], method: String = "POST") async throws -> Data {
        try await raw(path, method: method, body: try JSONSerialization.data(withJSONObject: body))
    }
    static func object<T: Encodable>(_ v: T) -> Any { (try? JSONEncoder().encode(v)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [String: Any]() }
}

// MARK: Everything about your teams, in one place

@MainActor @Observable
final class TeamStore {
    static let shared = TeamStore()
    static let filterKey = "teams.filter"       // Today, Tasks and Calendar: "all", "mine" or one team's id
    static let tasksID = "0000000000000000"     // each team's own task list

    private(set) var teams: [Team] = []
    private(set) var lastError: String?
    private(set) var loaded = false
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    /// Changes made here, and ones still on their way to the server. An answer that set out before them is out of date.
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var sending = 0

    var groups: [Team] { teams.filter { !$0.isDM } }
    var chats: [Team] { teams.filter { $0.isDM }.sorted { ($0.channels?.first?.last?.at ?? 0) > ($1.channels?.first?.last?.at ?? 0) } }
    /// Teams you can put something in.
    var open: [Team] { teams.filter { !$0.waitingToJoin } }
    var badge: Int { teams.reduce(0) { $0 + $1.badge } }
    func team(_ id: String) -> Team? { teams.first(where: { $0.id == id }) }

    private static var file: URL { URL.applicationSupportDirectory.appendingPathComponent("teams.json") }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let t = try? JSONDecoder().decode([Team].self, from: d) { teams = t }
    }

    /// Signed out, or a different account: nothing of the last one stays.
    func clear() {
        let gone = Set(teams.map(\.id))
        if !gone.isEmpty { Spaces.all = Spaces.all.filter { !gone.contains($0.id) } }
        teams = []; loaded = false
        try? FileManager.default.removeItem(at: Self.file)
    }

    func refresh() async {
        if let refreshing { await refreshing.value; return }
        let t = Task { await self.load() }
        refreshing = t
        await t.value
        refreshing = nil
    }

    private struct Home: Decodable { var teams: [Lossy]; var missed: [String] }
    /// One team this version can't read never hides the others.
    private struct Lossy: Decodable { var team: Team?; init(from d: Decoder) throws { team = try? Team(from: d) } }

    private func load() async {
        // Not signed in, or the iPhone hasn't been unlocked since it restarted, so the sign-in can't be read yet. Signing
        // out clears your teams itself.
        guard Crew.available else { return }
        do {
            var home: Home?
            for _ in 0..<4 {
                let before = edits
                let answer = try await TeamServer.get(Home.self, "crew/home")
                if edits == before && sending == 0 { home = answer; break }
                try? await Task.sleep(for: .milliseconds(600))          // you changed something meanwhile: ask again
            }
            guard let home else { return }
            let got = home.teams.compactMap(\.team)
            let keep = teams.filter { t in home.missed.contains(t.id) && !got.contains(where: { $0.id == t.id }) }
            set(got + keep)
            loaded = true; lastError = nil
            // The older list of spaces follows, for the screens and alerts that still use it.
            let mine = Set(groups.map(\.id))
            let waiting = Spaces.all.filter { !mine.contains($0.id) && !UserDefaults.standard.bool(forKey: "crew.registered.\($0.id)") }
            let next = groups.map(\.ref) + waiting
            if next != Spaces.all { Spaces.all = next }
            if !teams.isEmpty { Crew.activate(); HomeModules.addTeamsOnce() }
            TeamLinks.reconcile()
            await TeamTraining.postHealthIfDue()
        } catch { lastError = error.localizedDescription }
    }

    private func set(_ t: [Team]) {
        guard t != teams else { return }
        teams = t
        let copy = t, url = Self.file
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(copy) { try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } }
    }

    /// Made-up teams for demo mode and tests (nothing is sent anywhere).
    func demo(_ t: [Team]) { teams = t; loaded = true }

    /// Puts a team the server just sent back in place.
    func take(_ data: Data) {
        guard var t = try? JSONDecoder().decode(Team.self, from: data), !t.id.isEmpty else { return }
        t.url = t.url ?? team(t.id)?.url
        edits += 1
        set(teams.map { $0.id == t.id ? t : $0 })
    }

    /// You read a channel: its count goes at once, here and on your other devices.
    func read(_ team: String, _ channel: String, last: Int) {
        var all = teams
        guard let i = all.firstIndex(where: { $0.id == team }), let c = all[i].channels?.firstIndex(where: { $0.id == channel }) else { return }
        guard all[i].channels?[c].unread != 0 || all[i].channels?[c].mentions != 0 else { return }
        all[i].channels?[c].unread = 0; all[i].channels?[c].mentions = 0
        edits += 1
        set(all)
        sending += 1
        Task {
            _ = try? await TeamServer.post("space/\(team)/read", ["channel": channel, "last": last])
            sending -= 1; edits += 1
        }
    }

    /// Ticks a team task everywhere: shown now, sent after, put back if it couldn't be.
    func setDone(_ team: String, _ task: TeamTodo, _ done: Bool) {
        change(team, task.id) { $0.status = done ? "done" : "todo"; $0.updated = Date().timeIntervalSince1970 * 1000 }
        Haptics.tap()
        Task {
            if await send(team, task, done) { TeamLinks.reconcile() }              // your own copy of it follows
            else { change(team, task.id) { $0.status = task.status }; UndoCenter.shared.notify("Not saved. Check your connection.") }
        }
    }
    /// Tells the team, then shows it here. False when it didn't get there.
    func send(_ team: String, _ task: TeamTodo, _ done: Bool) async -> Bool {
        sending += 1
        defer { sending -= 1; edits += 1 }
        do { try await TeamStore.set(team, project: task.project, task: task.id, "status", done ? "done" : "todo") } catch { return false }
        change(team, task.id) { $0.status = done ? "done" : "todo" }
        return true
    }
    static func set(_ team: String, project: String, task: String, _ field: String, _ value: String) async throws {
        try await TeamServer.post("space/\(team)/projects/\(project)/ops", ["ops": [["op": "set", "id": task, "field": field, "value": value]]])
    }
    private func change(_ team: String, _ task: String, _ edit: (inout TeamTodo) -> Void) {
        var all = teams
        guard let i = all.firstIndex(where: { $0.id == team }), let t = all[i].tasks?.firstIndex(where: { $0.id == task }), var it = all[i].tasks?[t] else { return }
        edit(&it); all[i].tasks?[t] = it
        edits += 1
        set(all)
    }

    // MARK: What Today, Tasks and Calendar show

    /// Open team tasks for you: yours, and ones nobody has taken, soonest first.
    static func forYou(_ t: Team) -> [TeamTodo] {
        (t.tasks ?? []).filter { !$0.done && (t.isMine($0) || $0.who.isEmpty) }.sorted {
            let a = $0.dueDate ?? .distantFuture, b = $1.dueDate ?? .distantFuture
            return a == b ? $0.title < $1.title : a < b
        }
    }
    func shown(_ filter: String) -> [Team] {
        switch filter {
        case "mine": []
        case "all": open
        default: open.filter { $0.id == filter }
        }
    }
    func events(_ filter: String, from: Date, to: Date) -> [TeamOccasion] {
        var out: [TeamOccasion] = []
        for t in shown(filter) {
            for e in t.events ?? [] {
                guard let start = e.start, start < to, (e.end ?? start) >= from else { continue }
                out.append(TeamOccasion(team: t, event: e))
            }
        }
        return out.sorted { ($0.event.start ?? .distantFuture) < ($1.event.start ?? .distantFuture) }
    }
    /// Team tasks for you that aren't already on your own list, soonest first.
    func waiting(_ filter: String) -> [TeamLine] {
        let mine = TeamLinks.refs
        var out: [TeamLine] = []
        for t in shown(filter) {
            for task in Self.forYou(t) where !mine.contains(task.id) { out.append(TeamLine(team: t, task: task)) }
        }
        return out.sorted { ($0.task.dueDate ?? .distantFuture) < ($1.task.dueDate ?? .distantFuture) }
    }
}

// MARK: Your own task, shared

/// A task of yours that you shared stays one task: finish it in either place and the other follows.
@MainActor
enum TeamLinks {
    struct Link: Codable, Hashable { var team: String; var project: String; var ref: String; var done: Bool }
    static let key = "teams.links"
    static var all: [String: Link] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Link].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    enum Move: Equatable { case none, finishHere, reopenHere, tellTeam(Bool) }
    /// Whichever side moved since they last agreed wins.
    static func move(agreed: Bool, here: Bool, there: Bool) -> Move {
        if here == there { return .none }
        return there != agreed ? (there ? .finishHere : .reopenHere) : .tellTeam(here)
    }

    static func reconcile() {
        var links = all
        guard !links.isEmpty else { return }
        let ctx = KeelStore.container.mainContext
        var missing: [(UUID, Link)] = []
        for (id, link) in all {
            guard let uuid = UUID(uuidString: id), let team = TeamStore.shared.team(link.team) else { continue }     // not loaded on this device yet
            var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == uuid }); d.fetchLimit = 1
            guard let found = try? ctx.fetch(d) else { continue }
            guard let mine = found.first else { gone.insert(link.ref); continue }
            gone.remove(link.ref)
            guard let theirs = team.tasks?.first(where: { $0.id == link.ref }) else {
                if !link.done && !mine.isDone { missing.append((uuid, link)) }
                continue
            }
            switch move(agreed: link.done, here: mine.isDone, there: theirs.done) {
            case .none: links[id]?.done = theirs.done
            case .finishHere: TaskActions.setDone(mine, true); links[id]?.done = true
            case .reopenHere: TaskActions.setDone(mine, false); links[id]?.done = false
            case .tellTeam(let done): tell(id, link, theirs, done)
            }
        }
        if links != all { all = links }
        if !missing.isEmpty, Throttle.due("teams.settle", every: 3600) { let m = missing; Task { await settle(m) } }
    }
    /// Agreed only once the team has it, so a tick made offline is sent again later and never undone.
    private static func tell(_ id: String, _ link: Link, _ task: TeamTodo, _ done: Bool) {
        guard telling.insert(id).inserted else { return }
        Task {
            let sent = await TeamStore.shared.send(link.team, task, done)
            telling.remove(id)
            guard sent else { return }
            all[id]?.done = done
            await TeamStore.shared.refresh()
        }
    }
    /// Finished by someone more than a day ago (so it's no longer in the short list): ask its project.
    private static func settle(_ missing: [(UUID, Link)]) async {
        for (id, link) in missing.prefix(20) {
            guard let p = try? await SpaceWork.project(link.team, link.project, since: 0).0,
                  p.tasks.contains(where: { $0.id == link.ref && $0.status == "done" }) else { continue }
            var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id }); d.fetchLimit = 1
            guard let mine = try? KeelStore.container.mainContext.fetch(d).first, !mine.isDone else { continue }
            all[id.uuidString]?.done = true
            TaskActions.setDone(mine, true)
        }
    }
    /// You ticked a task of yours: if it's shared, the team sees it.
    static func changed(_ t: TaskItem) {
        guard UserDefaults.standard.data(forKey: key) != nil, all[t.id.uuidString] != nil else { return }
        Task { reconcile() }
    }
    /// Team tasks that are already on your own list, so they don't show twice.
    static var refs: Set<String> { Set(all.values.map(\.ref)).subtracting(gone) }
    /// Shared tasks whose own copy isn't on this device (you deleted it): the team's shows instead.
    private static var gone: Set<String> = []
    private static var telling: Set<String> = []
}
