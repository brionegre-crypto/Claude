import SwiftUI
import SwiftData

// MARK: - Shared email (Spark's shared inbox, on Keel's family and team boards)
//
// Share an email with your family or team space: assign it to someone, add a note only they see, set a due date.
// It lands on the board as a task with the email inside, with the board's comments and chat for discussing it.
// The email then shows who has it and whether it's done. Drafts work the same way: "Ask someone to review".

struct SharedEmailRef: Codable, Hashable { var boardId: String; var taskId: String; var title: String }

@MainActor
enum TeamInbox {
    static let mapKey = "teaminbox.shared"

    static var shared: [String: SharedEmailRef] {
        get { UserDefaults.standard.data(forKey: mapKey).flatMap { try? JSONDecoder().decode([String: SharedEmailRef].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: mapKey) }
    }

    /// The email, readable on its own on the board: who, when, your note, then the text.
    static func notes(for e: EmailMessage, note: String) -> String {
        var s = ""
        if !note.trimmingCharacters(in: .whitespaces).isEmpty { s += "Note from \(TeamAPI.me): \(note)\n\n" }
        s += "From: \(e.fromName.isEmpty ? e.from : "\(e.fromName) <\(e.from)>")\n"
        s += "Date: \(e.receivedAt.formatted(date: .abbreviated, time: .shortened))\n"
        if !e.toLine.isEmpty { s += "To: \(e.toLine)\n" }
        s += "Subject: \(e.subject)\n\n"
        let body = e.bodyPlain.isEmpty ? e.snippet : e.bodyPlain
        s += body.count > 3000 ? String(body.prefix(3000)) + "\n…(shortened)" : body
        return s
    }

    /// Adds it to the board and remembers which task it became.
    static func share(_ e: EmailMessage, board: TeamBoardRef, assignee: String, due: Date?, note: String) async throws {
        let title = "📧 " + (e.subject.isEmpty ? "(no subject)" : e.subject)
        let data = try await TeamAPI.change(board, ["op": "add", "title": title, "assignee": assignee, "due": TeamAPI.dueString(due),
                                                     "notes": notes(for: e, note: note)])
        if let t = data.tasks.filter({ $0.title == title }).max(by: { $0.created < $1.created }) {
            // Some servers ignore notes on add: set them explicitly.
            if t.notes.isEmpty { _ = try? await TeamAPI.change(board, ["op": "update", "id": t.id, "notes": notes(for: e, note: note)]) }
            var m = shared; m[e.id] = SharedEmailRef(boardId: board.id, taskId: t.id, title: title); shared = m
        }
    }

    /// A draft for someone to look over before you send it.
    static func askReview(subject: String, to: String, body: String, board: TeamBoardRef, reviewer: String, note: String) async throws {
        var notes = note.isEmpty ? "" : "Note from \(TeamAPI.me): \(note)\n\n"
        notes += "To: \(to)\nSubject: \(subject)\n\n\(body)"
        _ = try await TeamAPI.change(board, ["op": "add", "title": "✍️ Review my draft: " + (subject.isEmpty ? "(no subject)" : subject),
                                              "assignee": reviewer, "due": TeamAPI.dueString(Date()), "notes": notes])
    }
}

/// Email → ⋯ → Share with my team: where, who, a note.
struct ShareEmailSheet: View {
    let email: EmailMessage
    @Environment(\.dismiss) private var dismiss
    @State private var boardId = TeamAPI.boards.first?.id ?? ""
    @State private var members: [String] = []
    @State private var assignee = ""
    @State private var hasDue = false
    @State private var due = Date().addingTimeInterval(86_400)
    @State private var note = ""
    @State private var working = false
    @State private var error: String?

    private var board: TeamBoardRef? { TeamAPI.boards.first { $0.id == boardId } }

    var body: some View {
        NavigationStack {
            Form {
                if TeamAPI.boards.isEmpty {
                    Section {
                        Text("Share and hand off emails with your family or team. Start a space first; everyone in it sees what you share.")
                        NavigationLink { LazyView(TeamBoardsView()) } label: { Label("Set up a family or team space", systemImage: "person.3.fill") }
                    }
                } else {
                    Section {
                        Picker("Share with", selection: $boardId) { ForEach(TeamAPI.boards) { Text($0.name).tag($0.id) } }
                        Picker("Who handles it", selection: $assignee) {
                            Text("No one yet").tag("")
                            ForEach(members, id: \.self) { Text($0).tag($0) }
                        }
                        Toggle("Due date", isOn: $hasDue)
                        if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
                    } footer: { Text("They get an alert, the email lands on the board with its full text, and you can talk it over in the board's comments and chat.") }
                    Section("A note for them") {
                        TextField("e.g. Can you reply to this? I'm out Friday.", text: $note, axis: .vertical).lineLimit(2...5)
                    }
                    if let error { Section { Text(error).foregroundStyle(.red) } }
                }
            }
            .navigationTitle("Share this email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "Sharing…" : "Share") {
                        guard let b = board else { return }
                        Task {
                            working = true
                            do {
                                try await TeamInbox.share(email, board: b, assignee: assignee, due: hasDue ? due : nil, note: note)
                                Haptics.success()
                                UndoCenter.shared.notify(assignee.isEmpty ? "Shared with \(b.name)" : "Handed to \(assignee)")
                                dismiss()
                            } catch { self.error = "Couldn't share: \(error.localizedDescription)" }
                            working = false
                        }
                    }
                    .disabled(board == nil || working)
                }
            }
            .task(id: boardId) {
                guard let b = board, let data = try? await TeamAPI.get(b) else { return }
                members = data.members.filter { $0 != (data.me?.name ?? TeamAPI.me) }.sorted()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// On a shared email: who has it, whether it's done, and the latest comment.
struct SharedEmailBanner: View {
    let email: EmailMessage
    @State private var status: (who: String, state: String, comments: Int, last: String?)?
    @State private var ref: SharedEmailRef?

    var body: some View {
        VStack(spacing: 0) {
            if let ref, let s = status {
                HStack(spacing: 10) {
                    Image(systemName: s.state == "done" ? "checkmark.circle.fill" : "person.2.fill").foregroundStyle(s.state == "done" ? DS.Palette.calm : DS.Palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.state == "done" ? "Done by \(s.who.isEmpty ? "the team" : s.who)"
                             : (s.who.isEmpty ? "Shared with \(TeamAPI.boards.first { $0.id == ref.boardId }?.name ?? "your team")" : "\(s.who) has this\(s.state == "doing" ? ", working on it" : "")"))
                            .font(DS.Font.caption.weight(.semibold))
                        if let last = s.last { Text("“\(last)”").font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(1) }
                        else if s.comments > 0 { Text("\(s.comments) comment\(s.comments == 1 ? "" : "s")").font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                    }
                    Spacer()
                    if let b = TeamAPI.boards.first(where: { $0.id == ref.boardId }) {
                        Button("Open") { AppRouter.shared.openTeamBoard = b }.font(DS.Font.caption.weight(.semibold))
                    }
                }
                .padding(10)
                .background(DS.Palette.accent.opacity(0.08), in: .rect(cornerRadius: 12))
            }
        }
        .task(id: email.id) {
            guard let r = TeamInbox.shared[email.id], let b = TeamAPI.boards.first(where: { $0.id == r.boardId }) else { return }
            ref = r
            if let data = try? await TeamAPI.get(b), let t = data.tasks.first(where: { $0.id == r.taskId }) {
                status = (t.assignee, t.status, t.comments.count, t.comments.last.map { "\($0.by): \($0.text)" })
            } else {
                status = ("", "todo", 0, nil)
            }
        }
    }
}

/// Compose → ⋯ → Ask someone to review.
struct ReviewDraftSheet: View {
    let subject: String
    let to: String
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var boardId = TeamAPI.boards.first?.id ?? ""
    @State private var members: [String] = []
    @State private var reviewer = ""
    @State private var note = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if TeamAPI.boards.isEmpty {
                    Section { Text("Start a family or team space (Today → ⊞ → Team boards) to ask someone to look over a draft.") }
                } else {
                    Section {
                        Picker("Space", selection: $boardId) { ForEach(TeamAPI.boards) { Text($0.name).tag($0.id) } }
                        Picker("Who reviews it", selection: $reviewer) {
                            Text("Anyone").tag("")
                            ForEach(members, id: \.self) { Text($0).tag($0) }
                        }
                        TextField("What should they look at?", text: $note, axis: .vertical).lineLimit(2...4)
                    } footer: { Text("They get the draft on the board, due today, and can comment. Your draft stays here until you send it.") }
                    if let error { Section { Text(error).foregroundStyle(.red) } }
                }
            }
            .navigationTitle("Ask for a review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "Sending…" : "Ask") {
                        guard let b = TeamAPI.boards.first(where: { $0.id == boardId }) else { return }
                        Task {
                            working = true
                            do { try await TeamInbox.askReview(subject: subject, to: to, body: text, board: b, reviewer: reviewer, note: note); Haptics.success(); dismiss() }
                            catch { self.error = "Couldn't send: \(error.localizedDescription)" }
                            working = false
                        }
                    }
                    .disabled(TeamAPI.boards.isEmpty || working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task(id: boardId) {
                guard let b = TeamAPI.boards.first(where: { $0.id == boardId }), let data = try? await TeamAPI.get(b) else { return }
                members = data.members.filter { $0 != (data.me?.name ?? TeamAPI.me) }.sorted()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Shared team mailbox (Spark Teams: one address everyone answers from)
//
// Everyone who answers a shared address (office@, info@, the family inbox) adds it to Keel as usual, then turns on
// "Shared with a team" for that account. Each email then shows who's taking it, who's replying right now, and what's
// done, so two people never answer the same email and nothing falls through. The coordination lives on the team's
// board (one card per email, keyed by the email's Message-ID, which is the same in everyone's copy).

@MainActor @Observable
final class SharedMailbox {
    static let shared = SharedMailbox()
    static let accountsKey = "teaminbox.accounts"

    struct Owner: Equatable { var who: String; var status: String; var taskId: String; var boardId: String; var replying: Bool }

    /// accountId → boardId
    var accounts: [String: String] {
        get { access(keyPath: \.revision); return (UserDefaults.standard.dictionary(forKey: Self.accountsKey) as? [String: String]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.accountsKey); revision += 1 }
    }
    private var revision = 0
    private(set) var owners: [String: Owner] = [:]          // mail key → who has it
    private var lastRefresh: [String: Date] = [:]

    static func key(_ e: EmailMessage) -> String {
        if let m = e.messageIdHeader, !m.isEmpty { return m.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")).lowercased() }
        return (e.from + "|" + e.subject + "|" + String(Int(e.receivedAt.timeIntervalSince1970 / 60))).lowercased()
    }
    static let marker = "Keel-mail: "

    func board(for e: EmailMessage) -> TeamBoardRef? {
        guard let id = accounts[e.accountId] else { return nil }
        return TeamAPI.boards.first { $0.id == id }
    }
    func isShared(_ e: EmailMessage) -> Bool { board(for: e) != nil }
    func owner(_ e: EmailMessage) -> Owner? { isShared(e) ? owners[Self.key(e)] : nil }

    /// Reads the boards behind shared accounts (at most once a minute each, or now with force).
    func refresh(force: Bool = false) async {
        for boardId in Set(accounts.values) {
            guard let b = TeamAPI.boards.first(where: { $0.id == boardId }) else { continue }
            if !force, let t = lastRefresh[boardId], Date().timeIntervalSince(t) < 60 { continue }
            lastRefresh[boardId] = Date()
            guard let data = try? await TeamAPI.get(b) else { continue }
            apply(data, boardId: boardId)
        }
    }

    private func apply(_ data: TeamBoardData, boardId: String) {
        var next = owners.filter { $0.value.boardId != boardId }
        for t in data.tasks {
            guard let line = t.notes.split(separator: "\n").first(where: { $0.hasPrefix(Self.marker) }) else { continue }
            let k = String(line.dropFirst(Self.marker.count)).trimmingCharacters(in: .whitespaces)
            let replying = t.status == "doing" && (t.updated / 1000) > Date().addingTimeInterval(-20 * 60).timeIntervalSince1970
            next[k] = Owner(who: t.assignee, status: t.status, taskId: t.id, boardId: boardId, replying: replying)
        }
        owners = next
    }

    /// "I'll take it": the card is made (or reassigned) to you.
    func claim(_ e: EmailMessage, status: String = "todo") async throws {
        guard let b = board(for: e) else { return }
        let me = TeamAPI.me
        let data: TeamBoardData
        if let o = owner(e) {
            data = try await TeamAPI.change(b, ["op": "update", "id": o.taskId, "assignee": me, "status": status])
        } else {
            let notes = Self.marker + Self.key(e) + "\n" + TeamInbox.notes(for: e, note: "")
            data = try await TeamAPI.change(b, ["op": "add", "title": "📧 " + (e.subject.isEmpty ? "(no subject)" : e.subject), "assignee": me, "due": "", "notes": notes])
            if status != "todo", let t = data.tasks.first(where: { $0.notes.hasPrefix(Self.marker + Self.key(e)) }) {
                apply(try await TeamAPI.change(b, ["op": "update", "id": t.id, "status": status]), boardId: b.id); return
            }
        }
        apply(data, boardId: b.id)
    }

    func setStatus(_ e: EmailMessage, _ status: String) async throws {
        guard let b = board(for: e) else { return }
        guard let o = owner(e) else { try await claim(e, status: status); return }
        apply(try await TeamAPI.change(b, ["op": "update", "id": o.taskId, "status": status]), boardId: b.id)
    }

    func assign(_ e: EmailMessage, to who: String) async throws {
        guard let b = board(for: e) else { return }
        if owner(e) == nil { try await claim(e) }
        guard let o = owner(e) else { return }
        apply(try await TeamAPI.change(b, ["op": "update", "id": o.taskId, "assignee": who]), boardId: b.id)
    }
}

/// Settings → a mail account → Shared with a team.
struct SharedMailboxSetting: View {
    let accountId: String
    @State private var box = SharedMailbox.shared

    var body: some View {
        Section {
            Picker("Shared with", selection: Binding(get: { box.accounts[accountId] ?? "" }, set: { v in
                var a = box.accounts; a[accountId] = v.isEmpty ? nil : v; box.accounts = a
                Task { await box.refresh(force: true) }
            })) {
                Text("Just me").tag("")
                ForEach(TeamAPI.boards) { Text($0.name).tag($0.id) }
            }
            .disabled(TeamAPI.boards.isEmpty)
        } header: { Text("Shared inbox") } footer: {
            Text(TeamAPI.boards.isEmpty
                 ? "Start a team or family space first (Today → ⊞ → Team boards)."
                 : "For an address several people answer (office@, info@, the family inbox). Everyone adds it to Keel and picks the same space here. Each email then shows who's taking it, who's replying right now, and what's done.")
        }
    }
}

/// On an email in a shared inbox: who has it, and one tap to take it, hand it on or mark it done.
struct SharedMailboxBar: View {
    let email: EmailMessage
    @State private var box = SharedMailbox.shared
    @State private var members: [String] = []
    @State private var error: String?

    var body: some View {
        if box.isShared(email) {
            let o = box.owner(email)
            let mine = o?.who == TeamAPI.me
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: o?.status == "done" ? "checkmark.circle.fill" : (o?.replying == true ? "ellipsis.bubble.fill" : "person.2.fill"))
                        .foregroundStyle(o?.status == "done" ? DS.Palette.calm : (o?.replying == true && !mine ? .orange : DS.Palette.accent))
                    Text(line(o, mine: mine)).font(DS.Font.caption.weight(.semibold))
                    Spacer()
                    Menu {
                        if !mine { Button("I'll take it", systemImage: "hand.raised") { run { try await box.claim(email) } } }
                        if o?.status != "done" { Button("Mark done", systemImage: "checkmark") { run { try await box.setStatus(email, "done") } } }
                        else { Button("Reopen", systemImage: "arrow.uturn.backward") { run { try await box.setStatus(email, "todo") } } }
                        Menu("Hand it to…") { ForEach(members, id: \.self) { m in Button(m) { run { try await box.assign(email, to: m) } } } }
                    } label: { Text(mine ? "Mine" : (o == nil ? "Take it" : "Options")).font(DS.Font.caption.weight(.semibold)) }
                }
                if let error { Text(error).font(.caption2).foregroundStyle(.red) }
            }
            .padding(10)
            .background((o?.replying == true && !mine ? Color.orange : DS.Palette.accent).opacity(0.08), in: .rect(cornerRadius: 12))
            .task(id: email.id) {
                await box.refresh()
                if let b = box.board(for: email), let d = try? await TeamAPI.get(b) { members = d.members.sorted() }
            }
        }
    }

    private func line(_ o: SharedMailbox.Owner?, mine: Bool) -> String {
        guard let o else { return "Shared inbox · no one has this yet" }
        if o.status == "done" { return "Done\(o.who.isEmpty ? "" : " by \(mine ? "you" : o.who)")" }
        if o.replying { return mine ? "You're replying" : "\(o.who) is replying right now" }
        return o.who.isEmpty ? "Shared inbox · unassigned" : (mine ? "You're taking this one" : "\(o.who) is taking this one")
    }

    private func run(_ f: @escaping () async throws -> Void) {
        Task { do { try await f(); error = nil; Haptics.success() } catch { self.error = "Couldn't update the team: \(error.localizedDescription)" } }
    }
}
