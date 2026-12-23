import SwiftUI
import SwiftData

/// [[Wiki links]] between notes: links out from this note, and other notes that link here.
struct NoteLinksSection: View {
    let note: Note
    @Environment(\.modelContext) private var ctx
    /// Every page, read once when this page opens. It was a live query: each autosave while typing re-read the
    /// whole library and re-checked it for links (a pause every few words on a big second brain).
    @State private var notes: [Note] = []

    static func linkTitles(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"\[\[([^\[\]]+)\]\]"#) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespaces) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    @State private var backlinks: [Note] = []
    @State private var mentions: [Note] = []
    @State private var outgoing: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !mentions.isEmpty { UnlinkedMentions(note: note, hits: mentions) }
            if !outgoing.isEmpty || !backlinks.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Divider().padding(.vertical, DS.Space.s)
                    if !outgoing.isEmpty {
                        Text("LINKS").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        ForEach(outgoing, id: \.self) { title in
                            if let target = Note.named(title, in: notes) {
                                NavigationLink { LazyView(NoteEditor(note: target)) } label: { Label(target.title, systemImage: "arrow.up.right.square") }
                            } else {
                                Button {
                                    let made = Note(title: title)
                                    ctx.insert(made)
                                    notes.append(made)
                                    Haptics.tap()
                                } label: { Label("Create “\(title)”", systemImage: "plus.square.dashed") }
                            }
                        }
                    }
                    if !backlinks.isEmpty {
                        Text("LINKED FROM").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).padding(.top, DS.Space.s)
                        ForEach(backlinks) { b in
                            NavigationLink { LazyView(NoteEditor(note: b)) } label: { Label(b.title, systemImage: "arrow.down.left.square") }
                        }
                    }
                }
                .font(DS.Font.body)
            }
        }
        // Worked out after the page appears, from the background index, and again only when pages change:
        // typing in this page no longer re-reads the whole library on every redraw.
        .task(id: "\(note.id)|\(note.props[Note.aliasKey] ?? "")") {
            notes = (try? ctx.fetch(FetchDescriptor<Note>())) ?? []
            await refresh()
        }
        // While you type, links out of this page follow a moment behind, without touching the rest of the library.
        .task(id: "\(note.id)|\(Int(note.updatedAt.timeIntervalSince1970))") {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let now = Self.linkTitles(in: note.plainText)
            if now != outgoing { outgoing = now }
        }
    }

    private func refresh() async {
        let snap = await LinkIndex.snapshot(for: notes)
        let url = RichText.pageURL(note.id)
        let id = note.id
        let names = note.names
        // Searching every page's text runs in the background too.
        let (back, ment) = await Task.detached(priority: .userInitiated) { Self.find(id: id, names: names, url: url, in: snap) }.value
        let byId = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        backlinks = back.compactMap { byId[$0] }.sorted { $0.updatedAt > $1.updatedAt }
        mentions = Array(ment.compactMap { byId[$0] }.sorted { $0.updatedAt > $1.updatedAt }.prefix(10))
        outgoing = Self.linkTitles(in: snap.raw[id] ?? note.plainText)
    }

    nonisolated static func find(id: UUID, names: [String], url: String, in snap: LinkIndex.Snapshot) -> (back: [UUID], ment: [UUID]) {
        let idString = id.uuidString
        let low = names.map { $0.lowercased() }
        let wikis = low.map { "[[\($0)]]" }, plain = low.filter { $0.count >= 3 }
        var back: [UUID] = [], ment: [UUID] = []
        for (other, text) in snap.lower where other != id && !snap.skip.contains(other) {
            let raw = snap.raw[other] ?? ""
            let linked = raw.contains(url) || wikis.contains(where: { text.contains($0) }) || (snap.embeds[other]?.contains(idString) ?? false)
            if linked { back.append(other) }
            else if plain.contains(where: { text.contains($0) }) { ment.append(other) }
        }
        return (back, ment)
    }
}

@MainActor
enum DailyNote {
    static func title(for date: Date = Date()) -> String { date.formatted(date: .complete, time: .omitted) }

    /// Opens today's note, creating it from the daily template the first time.
    static func today(_ ctx: ModelContext) -> Note {
        let t = title()
        if let existing = ((try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == t }))) ?? []).first { return existing }
        let events = CalendarService.shared.todaysEvents().filter { !$0.isAllDay }
            .map { NoteBlock(kind: .bullet, text: "\($0.startDate.formatted(date: .omitted, time: .shortened)) \($0.title ?? "")") }
        var blocks: [NoteBlock] = []
        if !events.isEmpty { blocks += [NoteBlock(kind: .heading, text: "Today")] + events }
        // Tasks due today, and what's still open from yesterday's page.
        let endToday = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
        let due = ((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [])
            .filter { ($0.dueDate ?? .distantFuture) < endToday }.prefix(10)
        if !due.isEmpty { blocks += [NoteBlock(kind: .heading, text: "Due today")] + due.map { NoteBlock(kind: .bullet, text: $0.title) } }
        let y = title(for: Date().addingTimeInterval(-86_400))
        if let yesterday = ((try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == y }))) ?? []).first {
            let open = yesterday.blocks.filter { $0.kind == .todo && !$0.checked && !$0.text.isEmpty }
            if !open.isEmpty { blocks += [NoteBlock(kind: .heading, text: "From yesterday")] + open.map { NoteBlock(kind: .todo, text: $0.text) } }
        }
        blocks += [
            NoteBlock(kind: .heading, text: "Notes"), NoteBlock(kind: .bullet, text: ""),
            NoteBlock(kind: .heading, text: "Wins"), NoteBlock(kind: .bullet, text: ""),
        ]
        let note = Note(title: t, blocks: blocks)
        ctx.insert(note)
        return note
    }
}
