import SwiftUI
import SwiftData
import PhotosUI
import QuickLook
import UniformTypeIdentifiers

// MARK: - Talking in a team
//
// A channel or a direct message: replies in threads, @mentions, reactions, and cards that are the real thing (tick a
// task here and it's ticked for everyone). Only what changed since the last look is fetched, every few seconds, and
// only while the chat is open.

@MainActor
enum TeamChatAPI {
    struct Page: Decodable { var messages: [TeamMessage]; var last: Int; var rev: Int }

    static func load(_ place: TeamPlace, since rev: Int? = nil, before: Int? = nil, thread: Int = 0) async throws -> Page {
        var q = ["channel": place.channel]
        if thread > 0 { q["thread"] = String(thread) } else if let before { q["before"] = String(before) } else if let rev { q["since"] = String(rev) }
        return try await TeamServer.get(Page.self, "space/\(place.team)/chat", q)
    }
    static func send(_ place: TeamPlace, text: String, item: TeamItem? = nil, thread: Int = 0, mentions: [String] = []) async throws -> TeamMessage {
        var b: [String: Any] = ["channel": place.channel, "text": text, "mentions": mentions]
        if thread > 0 { b["thread"] = thread }
        if let item { b["item"] = TeamServer.object(item) }
        if let t = UserDefaults.standard.string(forKey: MailPush.tokenKey) { b["token"] = t }
        return try JSONDecoder().decode(TeamMessage.self, from: try await TeamServer.post("space/\(place.team)/chat", b))
    }
    static func touch(_ place: TeamPlace, _ id: Int, _ body: [String: Any]) async throws -> TeamMessage {
        try JSONDecoder().decode(TeamMessage.self, from: try await TeamServer.post("space/\(place.team)/chat/\(id)", body))
    }
}

/// @names in what you write.
enum TeamMentions {
    /// The word being typed after an @, when there is one.
    static func typing(_ text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }       // an email address
        let word = String(text[text.index(after: at)...])
        return word.contains("\n") || word.count > 30 || word.hasSuffix(" ") ? nil : word
    }
    static func suggest(_ text: String, _ people: [TeamPerson]) -> [String] {
        guard let w = typing(text) else { return [] }
        return (people.map(\.name) + ["everyone"]).filter { w.isEmpty || $0.lowercased().hasPrefix(w.lowercased()) }
    }
    static func complete(_ text: String, with name: String) -> String {
        guard let at = text.lastIndex(of: "@") else { return text }
        return String(text[..<at]) + "@\(name) "
    }
    /// The people named, by id ("all" for @everyone). A first name is enough when only one person has it.
    static func find(_ text: String, _ people: [TeamPerson]) -> [String] {
        let t = text.lowercased()
        func has(_ name: String) -> Bool {
            guard !name.isEmpty else { return false }
            var from = t.startIndex
            while let r = t.range(of: "@" + name.lowercased(), range: from..<t.endIndex) {
                if r.upperBound == t.endIndex || !(t[r.upperBound].isLetter || t[r.upperBound].isNumber) { return true }
                from = r.upperBound
            }
            return false
        }
        func first(_ p: TeamPerson) -> String { p.name.split(separator: " ").first.map(String.init) ?? p.name }
        var out = has("everyone") ? ["all"] : []
        for p in people {
            let alone = people.filter { first($0).lowercased() == first(p).lowercased() }.count == 1
            if has(p.name) || (alone && has(first(p))) { out.append(p.id) }
        }
        return out
    }
    /// The message with its @names standing out.
    static func lit(_ text: String, _ people: [TeamPerson]) -> AttributedString {
        var a = AttributedString(text)
        var names: Set<String> = ["everyone"]
        for p in people {
            names.insert(p.name)
            if let first = p.name.split(separator: " ").first { names.insert(String(first)) }
        }
        names.remove("")
        for n in names.sorted(by: { $0.count < $1.count }) {
            var from = a.startIndex
            while from < a.endIndex, let r = a[from...].range(of: "@" + n, options: .caseInsensitive) {
                a[r].foregroundColor = DS.Palette.accent
                a[r].font = .body.weight(.semibold)
                from = r.upperBound
            }
        }
        return a
    }
}

struct TeamChatView: View {
    let team: String
    var channel = "general"
    var thread = 0                                      // one message and its replies

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var store = TeamStore.shared
    @State private var messages: [TeamMessage] = []
    @State private var rev = 0
    @State private var loaded = false
    @State private var hasOlder = false
    @State private var newest = 0
    @State private var draft = ""
    @State private var editing: TeamMessage?
    @State private var sending = false
    @State private var error: String?
    @State private var offline = false                  // the error showing is about loading, not about something you sent
    @State private var openThread: Int?
    @State private var searching = false
    @State private var search = ""
    @State private var picking: Picking?
    @State private var importing = false
    @State private var showPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var settings = false
    @FocusState private var typing: Bool

    private enum Picking: String, Identifiable { case newTask, task, note; var id: String { rawValue } }
    private var place: TeamPlace { TeamPlace(team: team, channel: channel) }
    private var home: Team? { store.team(team) }
    private var here: TeamChannel? { home?.channels?.first(where: { $0.id == channel }) }
    private var title: String {
        if thread > 0 { return "Thread" }
        guard let home else { return "Chat" }
        return home.isDM ? home.name : (here?.isPrivate == true ? "" : "#") + (here?.name ?? "general")
    }
    private var shown: [TeamMessage] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard searching, !q.isEmpty else { return messages }
        return messages.filter { $0.text.localizedCaseInsensitiveContains(q) || $0.by.localizedCaseInsensitiveContains(q) || ($0.item?.title ?? "").localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        page
            .sheet(item: $picking) { p in
                switch p {
                case .newTask: NavigationStack { NewTeamTaskView(people: home?.members ?? []) { item in Task { await send(item: item) } } }
                case .task: TaskPickerSheet { t in share(.task(t)) }
                case .note: PagePickerSheet(title: "Share a note", exclude: nil) { n in share(.note(n)) }
                }
            }
            .sheet(isPresented: $settings) {
                if let home, let here { NavigationStack { ChannelEditor(team: home, channel: here) { dismiss() } } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { r in
                guard case .success(let url) = r else { return }
                Task { await upload(url) }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
            .onChange(of: photo) { _, p in
                guard let p else { return }
                photo = nil
                Task {
                    guard let d = try? await p.loadTransferable(type: Data.self) else { error = "Couldn't read that photo."; return }
                    // JPEG at a sensible size: quick to send, quick to open.
                    let small = UIImage(data: d).flatMap { $0.preparingThumbnail(of: Self.fit($0.size, 2048))?.jpegData(compressionQuality: 0.85) } ?? d
                    await upload(small, name: "Photo \(Date().formatted(.dateTime.month().day().hour().minute())).jpg", type: "image/jpeg")
                }
            }
            .navigationDestination(item: $openThread) { id in TeamChatView(team: team, channel: channel, thread: id) }
    }

    static func fit(_ s: CGSize, _ most: CGFloat) -> CGSize {
        let f = min(1, most / max(s.width, s.height, 1))
        return CGSize(width: max(1, s.width * f), height: max(1, s.height * f))
    }

    private var page: some View {
        VStack(spacing: 0) {
            if searching {
                TextField("Search this chat", text: $search).textFieldStyle(.roundedBorder).autocorrectionDisabled().padding(.horizontal, DS.Space.m).padding(.vertical, 8)
            }
            scroll
            if let error { Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal) }
            composer
        }
        .background(DS.Palette.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if thread == 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { withAnimation(DS.spring) { searching.toggle() }; search = "" } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Search this chat")
                }
                if let home, !home.isDM, home.mayAddChannels, here != nil {
                    ToolbarItem(placement: .topBarTrailing) { Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Channel settings") }
                }
            }
        }
        .task {
            await refresh()
            loaded = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled { break }
                await refresh()
            }
        }
    }

    private var scroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if hasOlder && thread == 0 && !searching {
                        Button("Earlier messages") { Task { await older() } }.font(.subheadline).frame(maxWidth: .infinity)
                    }
                    if loaded && messages.isEmpty {
                        ContentUnavailableView("No messages yet", systemImage: "bubble.left.and.bubble.right", description: Text("Say hi, or share a task or a note with +."))
                            .padding(.top, 60)
                    }
                    ForEach(shown) { m in message(m).id(m.id) }
                }
                .padding(.horizontal, DS.Space.m).padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: newest) { _, id in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) } }
        }
    }

    // MARK: One message

    private func message(_ m: TeamMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            TeamBadge(name: m.by, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(m.by).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                    Text(Self.when(m.date) + (m.edited ? ", edited" : "")).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                if m.gone {
                    Text("Message deleted").font(.subheadline).italic().foregroundStyle(DS.Palette.inkSoft)
                } else {
                    if !m.text.isEmpty { Text(TeamMentions.lit(m.text, home?.people ?? [])).foregroundStyle(DS.Palette.ink).textSelection(.enabled) }
                    if let item = m.item { TeamCard(team: team, item: item, from: m.by, canTick: true) { Task { await refresh() } } }
                    if !m.reactions.isEmpty || (m.replies > 0 && thread == 0) { under(m) }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .contextMenu { if !m.gone { actions(m) } }
    }

    static func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func under(_ m: TeamMessage) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(m.reactions, id: \.emoji) { r in
                Button { react(m, r.emoji) } label: {
                    Text("\(r.emoji) \(r.n)").font(.subheadline)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(r.mine ? DS.Palette.accent.opacity(0.14) : DS.Palette.elevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(r.mine ? DS.Palette.accent.opacity(0.5) : DS.Palette.inkSoft.opacity(0.25)))
                }
                .accessibilityLabel("\(r.emoji), \(r.n)")
            }
            if m.replies > 0 && thread == 0 {
                Button { openThread = m.id } label: {
                    Label("\(m.replies) \(m.replies == 1 ? "reply" : "replies")", systemImage: "bubble.left").font(.subheadline)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(DS.Palette.inkSoft.opacity(0.3)))
                }
            }
        }
        .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
    }

    @ViewBuilder private func actions(_ m: TeamMessage) -> some View {
        ControlGroup {
            ForEach(["👍", "❤️", "😂", "🎉", "👀"], id: \.self) { e in Button(e) { react(m, e) } }
        }
        if thread == 0 { Button("Reply in thread", systemImage: "bubble.left") { openThread = m.id } }
        if !m.text.isEmpty {
            Button("Copy text", systemImage: "doc.on.doc") { UIPasteboard.general.string = m.text }
            Button("Make this my task", systemImage: "checkmark.circle") {
                ctx.insert(TaskItem(title: String(m.text.prefix(200)))); try? ctx.save()
                UndoCenter.shared.notify("Added to your tasks"); Haptics.success()
            }
        }
        if m.uid == home?.me?.id, !m.text.isEmpty {
            Button("Edit", systemImage: "pencil") { editing = m; draft = m.text; typing = true }
        }
        if m.uid == home?.me?.id || home?.isAdmin == true {
            Button("Delete", systemImage: "trash", role: .destructive) { act(m, ["delete": true]) }
        }
    }

    // MARK: Writing

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            let names = TeamMentions.suggest(draft, home?.isDM == true ? [] : (home?.members ?? []).filter { $0.id != home?.me?.id })
            if home?.isDM == false && !names.isEmpty && typing {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(names, id: \.self) { n in Button("@\(n)") { draft = TeamMentions.complete(draft, with: n) }.buttonStyle(.bordered).controlSize(.small) } }
                }
            }
            if editing != nil {
                HStack {
                    Text("Editing your message").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    Spacer()
                    Button("Cancel") { editing = nil; draft = "" }.font(.caption)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button("New task", systemImage: "checkmark.circle") { picking = .newTask }
                    Button("One of my tasks", systemImage: "checklist") { picking = .task }
                    Button("One of my notes", systemImage: "doc.text") { picking = .note }
                    Button("Photo", systemImage: "photo") { showPhotos = true }
                    Button("File", systemImage: "folder") { importing = true }
                } label: { Image(systemName: "plus.circle").font(.title2).foregroundStyle(DS.Palette.ink) }
                .accessibilityLabel("Share something")
                TextField(thread > 0 ? "Reply" : "Message \(title)", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($typing)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(DS.Palette.elevated, in: .rect(cornerRadius: 20))
                    .accessibilityIdentifier("chat.field")
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KeelMicButton(text: $draft, size: 20).frame(minHeight: 36)
                } else {
                    Button { Task { await send() } } label: { Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(DS.Palette.accent) }
                        .disabled(sending).accessibilityLabel("Send").accessibilityIdentifier("chat.send")
                }
            }
        }
        .padding(.horizontal, DS.Space.m).padding(.vertical, 8)
        .background(.bar)
    }

    private func send(item: TeamItem? = nil) async {
        let text = item == nil ? draft.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard item != nil || !text.isEmpty else { return }
        sending = true; defer { sending = false }
        let was = item == nil ? editing : nil
        if item == nil { draft = "" }
        do {
            if let e = was {
                editing = nil
                merge([try await TeamChatAPI.touch(place, e.id, ["text": text])])
            } else {
                merge([try await TeamChatAPI.send(place, text: text, item: item, thread: thread, mentions: TeamMentions.find(text, home?.people ?? []))])
            }
            Haptics.tap(); error = nil
        } catch {
            if item == nil { draft = draft.isEmpty ? text : text + "\n" + draft; editing = was }
            offline = false
            self.error = "Not sent. " + error.localizedDescription
        }
    }

    /// One of your own things, straight into this chat.
    private func share(_ thing: ShareThing) {
        let dm = home?.isDM == true
        let target = ShareTarget(kind: dm ? .chat : channel == "general" ? .team : .channel, team: team, channel: channel, name: title, detail: "")
        Task {
            do { try await TeamShare.send(thing, to: target, edit: true); await refresh(); Haptics.success() }
            catch { self.error = "Not shared. " + error.localizedDescription }
        }
    }

    private var fileChannel: String? { home?.isDM == false && channel != "general" ? channel : nil }
    private func upload(_ url: URL) async {
        sending = true
        do { post(try await TeamFiles.send(url, team: team, channel: fileChannel)) }
        catch { sending = false; self.error = "Not sent. " + error.localizedDescription }
    }
    private func upload(_ data: Data, name: String, type: String) async {
        sending = true
        do { post(try await TeamFiles.send(data, name: name, type: type, team: team, channel: fileChannel)) }
        catch { sending = false; self.error = "Not sent. " + error.localizedDescription }
    }
    private func post(_ made: TeamThing) {
        Task { await send(item: TeamItem(kind: "file", title: made.title, ref: made.id, data: made.data)) }
    }

    // MARK: Keeping up

    private func react(_ m: TeamMessage, _ emoji: String) { Haptics.tap(); act(m, ["react": emoji]) }
    private func act(_ m: TeamMessage, _ body: [String: Any]) {
        Task {
            do { merge([try await TeamChatAPI.touch(place, m.id, body)]); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }

    private func merge(_ fresh: [TeamMessage]) {
        guard !fresh.isEmpty else { return }
        let now = TeamChatView.merged(messages, fresh)
        if now != messages { messages = now }
        if let last = messages.last?.id, last > newest { newest = last }
    }
    /// New and changed messages put in place. A deleted one goes, unless people replied to it.
    static func merged(_ have: [TeamMessage], _ fresh: [TeamMessage]) -> [TeamMessage] {
        var by = Dictionary(have.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for m in fresh { by[m.id] = m.gone && m.replies == 0 ? nil : m }
        return by.values.sorted { $0.id < $1.id }
    }

    private func refresh() async {
        do {
            let p = try await TeamChatAPI.load(place, since: rev > 0 ? rev : nil, thread: thread)
            if rev == 0 { hasOlder = p.messages.count >= 60 }
            if thread == 0 { rev = max(rev, p.rev, 1) }
            let changed = p.messages.filter { m in !messages.contains(m) }
            if !changed.isEmpty { merge(changed) }
            if p.last > 0 { store.read(team, channel, last: p.last) }
            if offline { error = nil; offline = false }          // "Not sent" stays until you've seen it
        } catch {
            if messages.isEmpty { self.error = error.localizedDescription; offline = true }
        }
    }
    private func older() async {
        guard let first = messages.first?.id, let p = try? await TeamChatAPI.load(place, before: first) else { return }
        hasOlder = p.messages.count >= 60
        messages = TeamChatView.merged(messages, p.messages)
    }
}

// MARK: - A shared thing, live, in a chat or a list

struct TeamCard: View {
    let team: String
    let item: TeamItem
    var from = ""
    var canTick = true
    var changed: () -> Void = {}
    @Environment(\.modelContext) private var ctx
    @State private var ticked: Bool?
    @State private var busy = false
    @State private var file: URL?

    private var done: Bool { ticked ?? (item.data?.status == "done") }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if item.kind == "task", item.ref != nil {
                Button(action: tick) { Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(done ? DS.Palette.calm : DS.Palette.inkSoft) }
                    .buttonStyle(.plain).disabled(!canTick).accessibilityLabel(done ? "Mark \(item.title) not done" : "Mark \(item.title) done")
            } else {
                Image(systemName: Self.icon(item.kind)).font(.title3).foregroundStyle(DS.Palette.accent).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(DS.Font.headline).foregroundStyle(DS.Palette.ink).strikethrough(done)
                if let d = Self.detail(item) { Text(d).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(3) }
                if let steps = item.items, !steps.isEmpty {
                    ForEach(Array(steps.prefix(5).enumerated()), id: \.offset) { _, s in Label(s, systemImage: "circle").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                    if steps.count > 5 { Text("\(steps.count - 5) more").font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                }
            }
            Spacer(minLength: 0)
            opener
        }
        .padding(12)
        .frame(maxWidth: 460, alignment: .leading)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DS.Palette.inkSoft.opacity(0.2)))
        .quickLookPreview($file)
        .onChange(of: item) { ticked = nil }
    }

    @ViewBuilder private var opener: some View {
        if busy { ProgressView() } else {
            switch item.kind {
            case "note", "meeting":
                if let ref = item.ref { open { SharedPageView(pageId: ref, title: item.title) } }
            case "list":
                if let ref = item.ref { open { SharedListView(ref: SharedListRef(id: ref, title: item.title, url: item.data?.url ?? "")) } }
            case "project":
                if let ref = item.ref ?? item.project, let t = TeamStore.shared.team(team) {
                    open { SharedProjectView(space: t.ref, projectId: ref, name: item.title, members: t.members.map(\.name)) }
                }
            case "file": Button("Open", action: openFile).buttonStyle(.bordered).controlSize(.small)
            case "task" where item.ref != nil: EmptyView()
            default: adopt
            }
        }
    }

    private func open<V: View>(@ViewBuilder _ view: @escaping () -> V) -> some View {
        NavigationLink { LazyView(view()) } label: { Text("Open") }
            .buttonStyle(.bordered).controlSize(.small)
            .contextMenu { adopt }
    }
    private var adopt: some View {
        Button(TeamAdopt.label(item.kind)) {
            busy = true
            Task {
                let said = await TeamAdopt.add(item, from: from, ctx: ctx)
                busy = false
                UndoCenter.shared.notify(said); Haptics.success()
            }
        }
        .buttonStyle(.bordered).controlSize(.small)
    }

    private func tick() {
        guard let ref = item.ref else { return }
        let to = !done
        ticked = to; Haptics.done()
        Task {
            do {
                try await TeamStore.set(team, project: item.project ?? TeamStore.tasksID, task: ref, "status", to ? "done" : "todo")
                changed()
                await TeamStore.shared.refresh()
            } catch { ticked = nil; UndoCenter.shared.notify("Not saved. " + error.localizedDescription) }
        }
    }

    private func openFile() {
        guard let ref = item.ref else { return }
        busy = true
        Task {
            do { file = try await TeamFiles.fetch(team, ref, name: item.title) } catch { UndoCenter.shared.notify("Couldn't open it. " + error.localizedDescription) }
            busy = false
        }
    }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "task": "checkmark.circle"; case "note": "doc.text"; case "meeting": "person.2.wave.2"; case "list", "checklist": "checklist"
        case "event": "calendar"; case "workout": "dumbbell"; case "routine": "list.bullet.rectangle"; case "meal": "fork.knife"
        case "project": "rectangle.split.3x1"; default: "paperclip"
        }
    }

    static func detail(_ i: TeamItem) -> String? {
        switch i.kind {
        case "task":
            let due = i.due.flatMap(TeamDates.day).map { "due " + $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
            let parts = [i.who, due].compactMap { $0 }
            return parts.isEmpty ? (i.body?.isEmpty == false ? i.body : nil) : parts.joined(separator: ", ")
        case "note": return "Note"
        case "meeting": return "Meeting note"
        case "project": return "Project"
        case "list": return "List"
        case "event":
            guard let s = i.data?.start else { return nil }
            let d = Date(timeIntervalSince1970: s / 1000)
            let when = i.data?.allDay == true ? d.formatted(.dateTime.weekday().month().day()) : d.formatted(.dateTime.weekday().month().day().hour().minute())
            return [when, i.data?.place].compactMap { $0 }.joined(separator: ", ")
        case "workout":
            guard let w = i.data?.workout else { return "Workout" }
            return ["\(w.minutes) min", i.data?.best].compactMap { $0 }.joined(separator: ", ")
        case "routine": return i.data?.routine.map { "\($0.steps.count) steps, \($0.totalMinutes) min" } ?? "Routine"
        case "meal": return i.data?.meal.map { "\($0.kcal) kcal" } ?? "Meal"
        case "file": return i.data?.size.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "File"
        default: return i.body
        }
    }
}

enum TeamFiles {
    /// Downloads a team's file to a temporary folder, under its own name, to look at or save.
    @MainActor static func fetch(_ team: String, _ id: String, name: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("team-files/\(id)", isDirectory: true)
        let url = folder.appendingPathComponent(safe(name))
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let data = try await TeamServer.raw("space/\(team)/file/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }
    /// Puts a file in the team (`channel` nil: everyone in it can open it).
    @MainActor static func send(_ url: URL, team: String, channel: String? = nil) async throws -> TeamThing {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = await Task.detached(operation: { try? Data(contentsOf: url) }).value else { throw TeamFailure(why: "Couldn't read that file.") }
        return try await send(data, name: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", team: team, channel: channel)
    }
    @MainActor static func send(_ data: Data, name: String, type: String, team: String, channel: String? = nil) async throws -> TeamThing {
        guard data.count <= 10 * 1024 * 1024 else { throw TeamFailure(why: "Files can be up to 10 MB.") }
        var q = ["name": name, "type": type]
        if let channel { q["channel"] = channel }
        return try JSONDecoder().decode(TeamThing.self, from: try await TeamServer.raw("space/\(team)/file", q, method: "POST", body: data, type: type))
    }
    /// Someone else chose this name, so it may never point outside the folder.
    static func safe(_ name: String) -> String {
        let s = name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "-")
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return t.isEmpty ? "File" : String(t.suffix(120))
    }
}

/// A new task for the team: what, who, when.
struct NewTeamTaskView: View {
    let people: [TeamPerson]
    var add: (TeamItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var who = ""
    @State private var hasDue = false
    @State private var due = Date()
    @FocusState private var typing: Bool

    var body: some View {
        Form {
            TextField("What needs doing?", text: $title).focused($typing).accessibilityIdentifier("teamtask.title")
            Picker("Who", selection: $who) {
                Text("Anyone").tag("")
                ForEach(people) { Text($0.name).tag($0.id) }
            }
            Toggle("Due date", isOn: $hasDue)
            if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
        }
        .navigationTitle("New task").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    var item = TeamItem(kind: "task", title: title.trimmingCharacters(in: .whitespaces))
                    item.due = hasDue ? TeamDates.string(due) : nil
                    item.who = who.isEmpty ? nil : who
                    add(item); dismiss()
                }
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { typing = true }
    }
}
