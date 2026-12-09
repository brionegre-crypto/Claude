import SwiftUI
import SwiftData

// MARK: - Messages in a shared space
//
// Each shared space has a conversation. Besides text, you can send a task, a note, a checklist or a list; the
// other person taps "Add to my Keel" to get their own copy. Messages load in the background and the chat checks
// for new ones every few seconds only while it's open, so nothing here slows the rest of Keel.

struct ChatItem: Codable, Hashable {
    enum Kind: String, Codable { case task, note, list, checklist }
    var kind: Kind
    var title: String
    var body: String?
    var items: [String]?
    var due: String?
}

struct ChatMessage: Codable, Identifiable, Hashable {
    var id: Int
    var by: String
    var text: String
    var item: ChatItem?
    var at: Double
    var date: Date { Date(timeIntervalSince1970: at / 1000) }
}

@MainActor
enum SpaceChatAPI {
    private struct Page: Codable { var messages: [ChatMessage]; var last: Int }

    private static func url(_ space: String, _ suffix: String = "", after: Int? = nil) -> URL? {
        guard let base = KeelServer.baseURL else { return nil }
        var c = URLComponents(url: base.appendingPathComponent("space/\(space)/chat\(suffix)"), resolvingAgainstBaseURL: false)
        if let after { c?.queryItems = [URLQueryItem(name: "after", value: String(after))] }
        return c?.url
    }

    /// Messages after `after` (the newest 100 when 0). Runs off the main thread except for the hand-back.
    static func load(_ space: String, after: Int) async throws -> (messages: [ChatMessage], last: Int) {
        guard let u = url(space, after: after) else { throw KeelCloud.Failure.noServer }
        var req = URLRequest(url: u)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw KeelCloud.Failure.http((resp as? HTTPURLResponse)?.statusCode ?? 0) }
        let page = try await Task.detached { try JSONDecoder().decode(Page.self, from: data) }.value
        return (page.messages, page.last)
    }

    static func send(_ space: String, text: String, item: ChatItem? = nil) async throws -> ChatMessage {
        guard let u = url(space) else { throw KeelCloud.Failure.noServer }
        var body: [String: Any] = ["by": SharedLists.myName, "text": text]
        if let item, let d = try? JSONEncoder().encode(item), let o = try? JSONSerialization.jsonObject(with: d) { body["item"] = o }
        if let t = UserDefaults.standard.string(forKey: MailPush.tokenKey) { body["token"] = t }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw KeelCloud.Failure.http((resp as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(ChatMessage.self, from: data)
    }

    /// Notifications for this space on this device (once per space).
    static func watch(_ space: String) async {
        guard let t = UserDefaults.standard.string(forKey: MailPush.tokenKey), let u = url(space, "/watch") else { return }
        let key = "chat.watch.\(space)"
        guard UserDefaults.standard.string(forKey: key) != t else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["token": t, "sandbox": sandbox, "by": SharedLists.myName])
        if let (_, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 {
            UserDefaults.standard.set(t, forKey: key)
        }
    }

    // What you've already seen, per space (for "2 new" on Today).
    static func seen(_ space: String) -> Int { UserDefaults.standard.integer(forKey: "chat.seen.\(space)") }
    static func markSeen(_ space: String, _ id: Int) {
        if id > seen(space) { UserDefaults.standard.set(id, forKey: "chat.seen.\(space)") }
    }

    /// A task, note or checklist as something to send.
    static func item(for t: TaskItem) -> ChatItem {
        ChatItem(kind: .task, title: t.title, body: t.notes.isEmpty ? nil : t.notes,
                 items: t.microSteps.isEmpty ? nil : t.microSteps.map(\.text), due: t.dueDate?.ISO8601Format())
    }
    static func item(for n: Note) -> ChatItem {
        ChatItem(kind: .note, title: n.title.isEmpty ? "Untitled" : n.title, body: String(n.plainText.prefix(20_000)))
    }

    /// "Add to my Keel": your own copy of what someone sent.
    static func add(_ item: ChatItem, from: String, ctx: ModelContext) -> String {
        switch item.kind {
        case .task:
            let t = TaskItem(title: item.title)
            if let b = item.body { t.notes = b }
            if let due = item.due, let d = ISO8601DateFormatter().date(from: due) { t.dueDate = d }
            for s in item.items ?? [] { t.microSteps.append(MicroStep(text: s, minutes: 5)) }
            ctx.insert(t)
            try? ctx.save()
            return "Added to your tasks"
        case .checklist, .list:
            let list = item.title
            for s in item.items ?? [] { let t = TaskItem(title: s); t.listName = list; ctx.insert(t) }
            if (item.items ?? []).isEmpty { ctx.insert(TaskItem(title: item.title)) }
            try? ctx.save()
            return "Added to your list “\(list)”"
        case .note:
            let n = Note(title: item.title, blocks: (item.body ?? "").components(separatedBy: "\n").map { NoteBlock(kind: .text, text: $0) })
            ctx.insert(n)
            try? ctx.save()
            return "Added to your notes"
        }
    }
}

struct SpaceChatView: View {
    let space: SpaceRef
    @Environment(\.modelContext) private var ctx
    @State private var messages: [ChatMessage] = []
    @State private var last = 0
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @State private var loaded = false
    @State private var added: Set<Int> = []
    @State private var toast: String?
    @State private var pickTask = false
    @State private var pickNote = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if loaded && messages.isEmpty {
                            ContentUnavailableView("No messages yet", systemImage: "bubble.left.and.bubble.right",
                                                   description: Text("Say hi, or send a task or a note with +."))
                                .padding(.top, 60)
                        }
                        ForEach(messages) { m in bubble(m).id(m.id) }
                    }
                    .padding(.horizontal, DS.Space.m).padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .onChange(of: last) { _, _ in
                    if let id = messages.last?.id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) } }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal) }
            composer
        }
        .background(DS.Palette.canvas)
        .navigationTitle(space.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(DS.Font.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task {
            await refresh()
            loaded = true
            await SpaceChatAPI.watch(space.id)
            // New messages every 3 seconds while this screen is open; stops when you leave.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled { break }
                await refresh()
            }
        }
        .sheet(isPresented: $pickTask) { TaskPickerSheet { t in Task { await send(item: SpaceChatAPI.item(for: t)) } } }
        .sheet(isPresented: $pickNote) {
            PagePickerSheet(title: "Send a note", exclude: nil) { n in Task { await send(item: SpaceChatAPI.item(for: n)) } }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button("A task", systemImage: "checkmark.circle") { pickTask = true }
                Button("A note", systemImage: "doc.text") { pickNote = true }
            } label: {
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(DS.Palette.accent)
            }
            .accessibilityLabel("Send a task or a note")
            TextField("Message", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($typing)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(DS.Palette.elevated, in: .rect(cornerRadius: 20))
                .accessibilityIdentifier("chat.field")
            Button { Task { await send() } } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? DS.Palette.inkSoft : DS.Palette.accent)
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("chat.send")
        }
        .padding(.horizontal, DS.Space.m).padding(.vertical, 8)
        .background(.bar)
    }

    private func mine(_ m: ChatMessage) -> Bool { m.by == SharedLists.myName }

    @ViewBuilder private func bubble(_ m: ChatMessage) -> some View {
        let me = mine(m)
        VStack(alignment: me ? .trailing : .leading, spacing: 3) {
            if !me { Text(m.by).font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft) }
            if !m.text.isEmpty {
                Text(m.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundStyle(me ? Color.white : DS.Palette.ink)
                    .background(me ? DS.Palette.accent : DS.Palette.elevated, in: .rect(cornerRadius: 16))
                    .textSelection(.enabled)
            }
            if let item = m.item { card(item, m) }
            Text(m.date.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: me ? .trailing : .leading)
        .padding(me ? .leading : .trailing, 48)
    }

    private func card(_ item: ChatItem, _ m: ChatMessage) -> some View {
        let icon = switch item.kind { case .task: "checkmark.circle"; case .note: "doc.text"; case .list, .checklist: "checklist" }
        return VStack(alignment: .leading, spacing: 6) {
            Label(item.title, systemImage: icon).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
            if let due = item.due, let d = ISO8601DateFormatter().date(from: due) {
                Text("Due \(d.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            if let steps = item.items, !steps.isEmpty {
                ForEach(steps.prefix(5), id: \.self) { s in Label(s, systemImage: "circle").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                if steps.count > 5 { Text("+\(steps.count - 5) more").font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
            } else if let b = item.body, !b.isEmpty {
                Text(b).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(4)
            }
            if !mine(m) {
                Button {
                    let said = SpaceChatAPI.add(item, from: m.by, ctx: ctx)
                    added.insert(m.id)
                    Haptics.success()
                    withAnimation { toast = said }
                    Task { try? await Task.sleep(for: .seconds(2)); withAnimation { toast = nil } }
                } label: {
                    Label(added.contains(m.id) ? "Added" : "Add to my Keel", systemImage: added.contains(m.id) ? "checkmark" : "plus")
                        .font(DS.Font.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).controlSize(.small).tint(DS.Palette.accent)
                .disabled(added.contains(m.id))
            }
        }
        .padding(12)
        .frame(maxWidth: 280, alignment: .leading)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(DS.Palette.inkSoft.opacity(0.2)))
    }

    private func refresh() async {
        do {
            let page = try await SpaceChatAPI.load(space.id, after: last)
            if !page.messages.isEmpty {
                let known = Set(messages.map(\.id))
                messages += page.messages.filter { !known.contains($0.id) }
            }
            if page.last != last { last = page.last }
            SpaceChatAPI.markSeen(space.id, last)
            error = nil
        } catch {
            if !loaded { self.error = "Couldn't load messages. Check your connection." }
        }
    }

    private func send(item: ChatItem? = nil) async {
        let text = item == nil ? draft.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard item != nil || !text.isEmpty else { return }
        sending = true; defer { sending = false }
        if item == nil { draft = "" }
        do {
            let m = try await SpaceChatAPI.send(space.id, text: text, item: item)
            if !messages.contains(where: { $0.id == m.id }) { messages.append(m) }
            last = max(last, m.id)
            SpaceChatAPI.markSeen(space.id, last)
            Haptics.tap()
            error = nil
        } catch {
            if item == nil { draft = text }
            self.error = "Not sent. Check your connection and try again."
        }
    }
}

/// Pick one of your open tasks to send.
struct TaskPickerSheet: View {
    var onPick: (TaskItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }, sort: \TaskItem.updatedAt, order: .reverse) private var tasks: [TaskItem]
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List(tasks.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }.prefix(200)) { t in
                Button { onPick(t); dismiss() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).foregroundStyle(DS.Palette.ink)
                        Text(t.listName).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
            }
            .searchable(text: $search)
            .navigationTitle("Send a task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// "Send to space" for a task or note: pick which space.
struct SendToSpaceMenu: View {
    let item: () -> ChatItem
    @State private var sent: String?
    var body: some View {
        let spaces = Spaces.all
        Menu {
            if spaces.isEmpty {
                Text("Make a shared space first: Compass → Shared spaces")
            }
            ForEach(spaces) { s in
                Button(s.name, systemImage: "person.3") {
                    Task {
                        if (try? await SpaceChatAPI.send(s.id, text: "", item: item())) != nil { Haptics.success() }
                    }
                }
            }
        } label: { Label("Send to space", systemImage: "paperplane") }
    }
}
