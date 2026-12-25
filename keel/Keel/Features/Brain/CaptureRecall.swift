import SwiftUI
import SwiftData
import Speech
import AVFoundation
import PDFKit
import EventKit
import AppIntents
import UniformTypeIdentifiers

// MARK: - Reader + highlights (read-later)

struct ReaderHighlight: Codable, Identifiable, Hashable { var id = UUID(); var text: String; var at = Date() }

@MainActor
enum ReaderStore {
    private static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reader", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func paragraphs(_ id: UUID) -> [String]? {
        (try? String(contentsOf: dir.appendingPathComponent("\(id).txt"), encoding: .utf8))?.components(separatedBy: "\n\n")
    }
    static func save(_ id: UUID, _ paras: [String]) { try? paras.joined(separator: "\n\n").write(to: dir.appendingPathComponent("\(id).txt"), atomically: true, encoding: .utf8) }
    static func highlights(_ id: UUID) -> [ReaderHighlight] {
        (try? Data(contentsOf: dir.appendingPathComponent("\(id).hl.json"))).flatMap { try? JSONDecoder().decode([ReaderHighlight].self, from: $0) } ?? []
    }
    static func setHighlights(_ id: UUID, _ h: [ReaderHighlight]) { try? JSONEncoder().encode(h).write(to: dir.appendingPathComponent("\(id).hl.json")) }

    /// Fetches the article and keeps just its readable paragraphs.
    static func fetch(_ urlString: String) async -> (title: String, paras: [String])? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url); req.timeoutInterval = 20
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true,             // an error page was saved as the article
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return extract(html)
    }

    nonisolated static func extract(_ html: String) -> (title: String, paras: [String]) {
        var h = html
        for tag in ["script", "style", "nav", "header", "footer", "aside", "form", "noscript", "svg"] {
            h = h.replacingOccurrences(of: "<\(tag)[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        let title = h.range(of: "<title[^>]*>([\\s\\S]*?)</title>", options: [.regularExpression, .caseInsensitive])
            .map { String(h[$0]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) } ?? ""
        let body = h.range(of: "<article[\\s\\S]*?</article>", options: [.regularExpression, .caseInsensitive]).map { String(h[$0]) } ?? h
        var paras: [String] = []
        let ns = body as NSString
        if let re = try? NSRegularExpression(pattern: "<(p|h2|h3|li|blockquote)\\b[^>]*>([\\s\\S]*?)</\\1>", options: .caseInsensitive) {
            for m in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
                let inner = ns.substring(with: m.range(at: 2))
                let text = decode(inner.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.count > 40 || (ns.substring(with: m.range(at: 1)).lowercased().hasPrefix("h") && text.count > 3) { paras.append(text) }
            }
        }
        return (decode(title).trimmingCharacters(in: .whitespacesAndNewlines), paras)
    }

    nonisolated static func decode(_ s: String) -> String {
        var t = s
        for (k, v) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&nbsp;": " ", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…"] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        // Everything else written as a number: &#8217; &#x2019; (most blogs write their quotes that way).
        guard t.contains("&#"), let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-f]{1,6});", options: .caseInsensitive) else { return t }
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
            guard let all = Range(m.range, in: t), let hex = Range(m.range(at: 1), in: t), let digits = Range(m.range(at: 2), in: t),
                  let code = UInt32(t[digits], radix: t[hex].isEmpty ? 10 : 16), let c = Unicode.Scalar(code) else { continue }
            t.replaceSubrange(all, with: String(Character(c)))
        }
        return t
    }

    /// The article's highlights as a page in Notes → Resources → Highlights.
    static func sendToNote(_ link: SavedLink, ctx: ModelContext) -> Note {
        let hl = highlights(link.id)
        let title = "Highlights · \(link.title.isEmpty ? (URL(string: link.url)?.host() ?? "Article") : link.title)"
        let existing = try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == title })).first
        let n = existing ?? Note(title: title, blocks: [])
        if existing == nil {
            n.blocks = [NoteBlock(kind: .bookmark, text: link.title, refId: link.url)] + hl.map { NoteBlock(kind: .quote, text: $0.text) }
        } else {                                                  // only what's new: anything you wrote on the page stays
            let have = Set(n.blocks.map(\.text))
            n.blocks += hl.filter { !have.contains($0.text) }.map { NoteBlock(kind: .quote, text: $0.text) }
        }
        n.icon = "🖍️"
        n.folder = n.folder ?? NotePath.make("Resources", "Highlights")
        n.updatedAt = Date()
        if existing == nil { ctx.insert(n) }
        return n
    }
}

struct ReaderView: View {
    @Bindable var link: SavedLink
    @Environment(\.modelContext) private var ctx
    @State private var paras: [String] = []
    @State private var highlights: [ReaderHighlight] = []
    @State private var loading = true
    @State private var saved: Note?
    @AppStorage("reader.size") private var size = 19.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(link.title).font(.system(size: size + 8, weight: .bold, design: .serif))
                Text(URL(string: link.url)?.host() ?? "").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if !loading && paras.isEmpty {
                    Text("This page can't be shown in reader view.").foregroundStyle(DS.Palette.inkSoft)
                    Link("Open in Safari", destination: URL(string: link.url) ?? URL(string: "https://apple.com")!)
                }
                ForEach(Array(paras.enumerated()), id: \.offset) { _, p in
                    let on = highlights.contains { $0.text == p }
                    Text(p).font(.system(size: size, design: .serif)).lineSpacing(5)
                        .padding(on ? 6 : 0)
                        .background(on ? Color.yellow.opacity(0.35) : .clear, in: .rect(cornerRadius: 4))
                        .textSelection(.enabled)
                        .contextMenu {
                            Button(on ? "Remove highlight" : "Highlight", systemImage: "highlighter") { toggle(p) }
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = p }
                        }
                        .onTapGesture(count: 2) { toggle(p) }
                }
            }
            .padding(.horizontal, 22).padding(.vertical)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Reader").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("Smaller text", systemImage: "textformat.size.smaller") { size = max(14, size - 1) }
                    Button("Larger text", systemImage: "textformat.size.larger") { size = min(30, size + 1) }
                } label: { Image(systemName: "textformat.size") }
                Button { saved = ReaderStore.sendToNote(link, ctx: ctx); Haptics.success() } label: { Image(systemName: "note.text.badge.plus") }
                    .disabled(highlights.isEmpty).accessibilityLabel("Save highlights to Notes")
            }
        }
        .navigationDestination(item: $saved) { NoteEditor(note: $0) }
        .safeAreaInset(edge: .bottom) {
            if !highlights.isEmpty {
                Text("\(highlights.count) highlight\(highlights.count == 1 ? "" : "s") · double-tap a paragraph to highlight").font(.caption)
                    .padding(8).frame(maxWidth: .infinity).background(.bar)
            }
        }
        .task {
            highlights = ReaderStore.highlights(link.id)
            if let cached = ReaderStore.paragraphs(link.id), !cached.isEmpty { paras = cached; loading = false }
            else if let r = await ReaderStore.fetch(link.url) {
                paras = r.paras; ReaderStore.save(link.id, r.paras)
                if link.title.isEmpty && !r.title.isEmpty { link.title = r.title }
            }
            loading = false
            if !link.isRead { link.isRead = true; link.readAt = Date() }
        }
    }

    private func toggle(_ p: String) {
        if let i = highlights.firstIndex(where: { $0.text == p }) { highlights.remove(at: i) } else { highlights.append(ReaderHighlight(text: p)) }
        ReaderStore.setHighlights(link.id, highlights)
        Haptics.tap()
    }
}

/// Kindle "My Clippings.txt" → one page of highlights per book.
@MainActor
enum KindleImport {
    static func run(_ url: URL, ctx: ModelContext) -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
        var books: [String: [String]] = [:]
        for entry in text.components(separatedBy: "==========") {
            let lines = entry.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard lines.count >= 3, lines[1].lowercased().contains("highlight") else { continue }
            let book = lines[0].replacingOccurrences(of: "\u{FEFF}", with: "")
            books[book, default: []].append(lines[2...].joined(separator: " "))
        }
        for (book, quotes) in books {
            // The Kindle file holds everything you've ever highlighted, so a second import adds only what's new.
            let had = ((try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == book }))) ?? []).first { $0.icon == "📚" }
            if let had {
                let have = Set(had.blocks.map(\.text))
                let new = quotes.uniqued.filter { !have.contains($0) }
                if !new.isEmpty { had.blocks += new.map { NoteBlock(kind: .quote, text: $0) }; had.updatedAt = Date() }
                continue
            }
            let n = Note(title: book, blocks: [NoteBlock(kind: .text, text: "#book")] + quotes.uniqued.map { NoteBlock(kind: .quote, text: $0) })
            n.icon = "📚"
            n.folder = NotePath.make("Resources", "Books")
            ctx.insert(n)
        }
        try? ctx.save()
        return books.count
    }
}

// MARK: - Capture inbox

/// Everything quick lands here (voice, photos, links, shared text) until you file it.
@MainActor
enum CaptureInbox {
    static let flag = "capture"
    static func add(title: String, blocks: [NoteBlock], ctx: ModelContext) -> Note {
        let n = Note(title: title, blocks: blocks.isEmpty ? [NoteBlock(kind: .text, text: "")] : blocks)
        n.props[flag] = "1"
        n.icon = "📥"
        ctx.insert(n)
        try? ctx.save()
        return n
    }
    static func isPending(_ n: Note) -> Bool { n.props[flag] == "1" }
    static func done(_ n: Note) { n.props[flag] = nil; if n.icon == "📥" { n.icon = nil }; n.updatedAt = Date() }
}

struct CaptureInboxView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @State private var text = ""
    @State private var link = ""
    @State private var filing = false
    @State private var showVoice = false
    @State private var open: Note?
    @State private var message: String?

    private var pending: [Note] { notes.filter(CaptureInbox.isPending) }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Jot anything…", text: $text, axis: .vertical)
                    Button("Add") { _ = CaptureInbox.add(title: String(text.prefix(60)), blocks: [NoteBlock(kind: .text, text: text)], ctx: ctx); text = ""; Haptics.tap() }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                HStack {
                    TextField("Paste a link (articles, YouTube…)", text: $link).keyboardType(.URL).textInputAutocapitalization(.never)
                    Button("Add") { Task { await addLink() } }.disabled(!link.contains("."))
                }
                Button { showVoice = true } label: { Label("Voice note", systemImage: "mic.fill") }
            } header: { Text("Capture") }
            Section {
                if pending.isEmpty { Text("Inbox zero. Everything is filed.").foregroundStyle(DS.Palette.inkSoft) }
                ForEach(pending) { n in
                    Button { open = n } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.title.isEmpty ? "Untitled" : n.title).foregroundStyle(DS.Palette.ink).lineLimit(1)
                            Text(n.plainText.prefix(100)).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                        }
                    }
                    .swipeActions {
                        Button("Filed") { CaptureInbox.done(n) }.tint(DS.Palette.calm)
                        Button("Task") { let t = QuickAdd.create(n.title, in: ctx); t.sourceNoteId = n.id; CaptureInbox.done(n) }.tint(DS.Palette.warmth)
                        Button("Delete", role: .destructive) { NoteTrash.delete(n, ctx: ctx) }
                    }
                }
            } header: { Text("To sort (\(pending.count))") } footer: {
                if !pending.isEmpty { Text("Swipe to file, make a task or delete. Or let Keel file them all into the right folders.") }
            }
            if !pending.isEmpty {
                Section {
                    Button(filing ? "Filing…" : "File everything with AI", systemImage: "questionmark.bubble") { Task { await fileAll() } }.disabled(filing)
                    if let message { Text(message).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
            }
        }
        .navigationTitle("Capture inbox")
        .sheet(isPresented: $showVoice) { VoiceNoteView() }
        .navigationDestination(item: $open) { NoteEditor(note: $0) }
    }

    private func addLink() async {
        let raw = link.trimmingCharacters(in: .whitespaces)
        let urlString = raw.hasPrefix("http") ? raw : "https://" + raw
        link = ""
        if let yt = await MediaCapture.youtube(urlString) { _ = CaptureInbox.add(title: yt.title, blocks: yt.blocks, ctx: ctx); return }
        let l = SavedLink(url: urlString, title: "")
        ctx.insert(l)
        if let r = await ReaderStore.fetch(urlString) {
            l.title = r.title
            ReaderStore.save(l.id, r.paras)
            let summary = await AIRouter.shared.summarize(r.paras.prefix(30).joined(separator: "\n"))
            var blocks = [NoteBlock(kind: .bookmark, text: r.title, refId: urlString)]
            if let summary { blocks.append(NoteBlock(kind: .text, text: summary)) }
            _ = CaptureInbox.add(title: r.title.isEmpty ? urlString : r.title, blocks: blocks, ctx: ctx)
        } else {
            _ = CaptureInbox.add(title: urlString, blocks: [NoteBlock(kind: .bookmark, text: "", refId: urlString)], ctx: ctx)
        }
    }

    private func fileAll() async {
        filing = true; defer { filing = false }
        let all = Array(notes)
        let picks = await NotesOrganizer.propose(for: pending, all: all, allowNew: true) { _, _ in }
        var moved = 0
        for p in picks { if let n = all.first(where: { $0.id == p.id }) { n.folder = p.folder; CaptureInbox.done(n); moved += 1 } }
        message = "Filed \(moved) item\(moved == 1 ? "" : "s")."
        Haptics.success()
    }
}

// MARK: - Voice notes (audio kept)

/// Voice notes on Keel Voice (SpeechAnalyzer, your vocabulary), keeping the recording as well as the words.
@MainActor @Observable
final class VoiceNoteRecorder {
    let voice = KeelVoice()
    private var finalText: String?
    private var writer: AudioFileWriter?
    private(set) var fileURL: URL?
    private var stopping: Task<Void, Never>?

    private var earlier = ""                         // words from before you paused
    private(set) var parts: [URL] = []               // a recording for each time you talked

    var transcript: String { [earlier, finalText ?? voice.liveText].filter { !$0.isEmpty }.joined(separator: " ") }
    var recording: Bool { voice.state == .listening || voice.state == .preparing }
    var error: String? { voice.error }

    /// `adding`: carries on after a pause. Tapping the microphone again used to throw away everything said so far.
    func start(vocabulary: [String] = [], adding: Bool = false) async {
        await stopping?.value
        if adding { earlier = transcript } else { earlier = ""; parts = [] }
        finalText = nil
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceNotes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).caf")
        let w = AudioFileWriter(url: url)
        writer = w; fileURL = url
        parts.append(url)
        voice.onBuffer = { buf in w.write(buf) }
        await voice.start(vocabulary: vocabulary)
    }

    func stop() {
        guard voice.isActive else { return }
        stopping = Task {
            let text = await voice.stop()
            finalText = text
            writer?.close()
        }
    }

    /// Cancelled: the recordings go too.
    func discard() {
        stop()
        let files = parts
        Task { await finished(); for f in files { try? FileManager.default.removeItem(at: f) } }
    }

    /// Waits for the last words to settle and the recording file to close.
    func finished() async { await stopping?.value }
}

/// Writes microphone buffers to a file, on the audio thread (the file is made with the first buffer's format).
final class AudioFileWriter: @unchecked Sendable {
    private let url: URL
    private var file: AVAudioFile?
    private let lock = NSLock()
    init(url: URL) { self.url = url }
    func write(_ buf: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        if file == nil { file = try? AVAudioFile(forWriting: url, settings: buf.format.settings) }
        try? file?.write(from: buf)
    }
    func close() { lock.lock(); file = nil; lock.unlock() }
}

/// Where a voice note goes. Asked each time unless you pick one to remember.
enum VoiceNoteDestination: String, CaseIterable, Identifiable {
    case ask, inbox, newPage, todayNote, existingPage, task
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: "Ask me each time"; case .inbox: "Let Keel sort it (capture inbox)"; case .newPage: "A new page in Notes"
        case .todayNote: "Today's note"; case .existingPage: "A page I choose"; case .task: "Tasks (as a task)"
        }
    }
    var icon: String {
        switch self {
        case .ask: "questionmark.circle"; case .inbox: "tray.and.arrow.down"; case .newPage: "doc.badge.plus"
        case .todayNote: "calendar"; case .existingPage: "doc.text"; case .task: "checklist"
        }
    }
    static let key = "voice.note.destination"
}

struct VoiceNoteView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var rec = VoiceNoteRecorder()
    @State private var saving = false
    @State private var findingSpeakers = false
    @AppStorage(VoiceNoteDestination.key) private var remembered = VoiceNoteDestination.ask.rawValue
    @State private var asking = false
    @State private var choosingPage = false
    @State private var pickNext = false
    @State private var remember = false
    @Query(sort: \Note.updatedAt, order: .reverse) private var pages: [Note]

    var body: some View {
        NavigationStack {
            VStack(spacing: DS.Space.l) {
                ScrollView {
                    Text(rec.transcript.isEmpty ? (rec.recording ? "Listening…" : "Tap to start talking.") : rec.transcript)
                        .font(DS.Font.body).foregroundStyle(rec.transcript.isEmpty ? DS.Palette.inkSoft : DS.Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .background { PremiumSurface() }
                if let e = rec.error { Text(e).font(.caption).foregroundStyle(.red) }
                Button {
                    if rec.recording { rec.stop() } else { Task { await rec.start(vocabulary: VoiceVocabulary.words(ctx), adding: true) } }
                } label: {
                    Image(systemName: rec.recording ? "stop.fill" : "mic.fill").font(.system(size: 30)).foregroundStyle(.white)
                        .frame(width: 80, height: 80).background(rec.recording ? Color.red : DS.Palette.accent, in: Circle())
                }
                .accessibilityLabel(rec.recording ? "Stop" : "Record")
                Button {
                    if rec.recording { rec.stop() }
                    let d = VoiceNoteDestination(rawValue: remembered) ?? .ask
                    if d == .ask { asking = true } else if d == .existingPage { choosingPage = true } else { Task { await save(to: d) } }
                } label: {
                    Label(findingSpeakers ? "Finding who spoke…" : saving ? "Tidying up…" : "Save", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).disabled(rec.transcript.isEmpty || saving)
                Menu {
                    Picker("Save voice notes to", selection: $remembered) {
                        ForEach(VoiceNoteDestination.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) }
                    }
                } label: {
                    Label("Saves to: " + (VoiceNoteDestination(rawValue: remembered) ?? .ask).title, systemImage: "folder")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .padding()
            .navigationTitle("Voice note").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { rec.discard(); dismiss() } } }
            .task { await rec.start(vocabulary: VoiceVocabulary.words(ctx)) }
            // The page picker opens once this one has closed: two at once, iOS often showed neither.
            .sheet(isPresented: $asking, onDismiss: { if pickNext { pickNext = false; choosingPage = true } }) { destinationSheet }
            .sheet(isPresented: $choosingPage) { pagePicker }
        }
    }

    /// Where should this go? With "Always save here" to stop asking.
    private var destinationSheet: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(VoiceNoteDestination.allCases.filter { $0 != .ask }) { d in
                        Button {
                            if remember { remembered = d.rawValue }
                            if d == .existingPage { pickNext = true }
                            asking = false
                            if d != .existingPage { Task { await save(to: d) } }
                        } label: { Label(d.title, systemImage: d.icon) }
                    }
                }
                Section { Toggle("Always save here (change it under Save)", isOn: $remember) }
            }
            .navigationTitle("Save this voice note to…").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }

    private var pagePicker: some View {
        NavigationStack {
            List(pages.filter { !$0.isTemplate && !$0.title.isEmpty && !$0.isDatabase }.prefix(60)) { n in
                Button { choosingPage = false; Task { await save(to: .existingPage, page: n) } } label: {
                    Label(n.title, systemImage: "doc.text")
                }
            }
            .navigationTitle("Add to which page?").navigationBarTitleDisplayMode(.inline)
        }
    }

    /// Cleans the words (keeps your meaning), then files them where you chose, keeping the recording.
    private func save(to dest: VoiceNoteDestination, page: Note? = nil) async {
        saving = true; defer { saving = false }
        await rec.finished()
        let raw = VoiceCleanup.tidy(VoiceCleanup.applyCommands(rec.transcript, snippets: VoiceVocabulary.snippets(ctx)))
        var title = String(raw.prefix(50))
        var blocks: [NoteBlock]
        // A conversation (two or more voices): who said what, on this iPhone, as "[0:12] Speaker 1: …" lines
        // that the speaker chips on the page can name. A note in your own voice saves as before.
        var conversation: [MeetingTranscribe.Piece]?
        let files = rec.parts.filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.reduce(0.0, { $0 + MeetingTranscribe.duration(of: $1) }) >= 10 {
            findingSpeakers = true
            conversation = await MeetingTranscribe.onDeviceSpeakers(parts: files, vocabulary: VoiceVocabulary.words(ctx))
            findingSpeakers = false
        }
        if let conversation {
            let lines = MeetingTranscribe.layout(conversation).components(separatedBy: "\n").filter { !$0.isEmpty }
            blocks = lines.map { NoteBlock(kind: .text, text: $0) }
            title = "Conversation: " + String((conversation.first?.text ?? raw).prefix(40))
        } else if let list = SpokenList.detect(raw) {
            title = list.title
            blocks = list.items.map { NoteBlock(kind: list.checklist ? .todo : .bullet, text: $0) }
        } else {
            let clean = await AIRouter.shared.write("Tidy this voice note: fix punctuation, remove filler words and repeats, keep my words and meaning. If I listed several things, put each on its own line starting with '- '. Otherwise keep it as sentences. Reply with only the text.\n\n\(raw)") ?? raw
            title = String(clean.prefix(50))
            blocks = clean.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { line -> NoteBlock in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- ") || t.hasPrefix("• ") { return NoteBlock(kind: .bullet, text: String(t.dropFirst(2))) }
                return NoteBlock(kind: .text, text: t)
            }
        }
        if dest == .task {
            _ = QuickAdd.create(blocks.map(\.text).joined(separator: " "), in: ctx)
            for f in files { try? FileManager.default.removeItem(at: f) }        // a task keeps the words only
            UndoCenter.shared.notify("Added to Tasks")
            Haptics.success(); dismiss(); return
        }
        let target: Note
        switch dest {
        case .newPage: target = Note(title: title, blocks: []); ctx.insert(target)
        case .todayNote: target = DailyNote.today(ctx)
        case .existingPage: guard let page else { return }; target = page
        default: target = CaptureInbox.add(title: title, blocks: [], ctx: ctx)
        }
        // The recording stays on the page, above the words.
        for url in files.reversed() {
            guard let data = try? Data(contentsOf: url) else { continue }
            let a = NoteAttachment(noteId: target.id, data: data, kind: "audio")
            ctx.insert(a)
            var audio = NoteBlock(kind: .code, text: "Voice note"); audio.lang = "keel-audio"; audio.refId = a.id.uuidString
            blocks.insert(audio, at: 0)
            try? FileManager.default.removeItem(at: url)
        }
        let existing = target.blocks.filter { !($0.kind == .text && $0.text.isEmpty) }
        target.blocks = existing + blocks
        target.updatedAt = Date()
        try? ctx.save()
        UndoCenter.shared.notify(dest == .inbox ? "Saved to your capture inbox" : "Saved to “\(target.title.isEmpty ? "Untitled" : target.title)”")
        Haptics.success()
        dismiss()
    }
}

/// Plays a recording kept on a page.
struct AudioBlockView: View {
    let attachmentId: String?
    @Query private var attachments: [NoteAttachment]
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    var body: some View {
        HStack {
            Button {
                if playing { player?.pause(); playing = false; return }
                if player == nil, let id = attachmentId.flatMap(UUID.init(uuidString:)), let a = attachments.first(where: { $0.id == id }) {
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                    player = try? AVAudioPlayer(data: a.data)
                }
                try? AVAudioSession.sharedInstance().setActive(true)
                playing = player?.play() ?? false
                guard playing, let p = player else { return }
                // At the end the button goes back to Play (it stayed on Pause, so playing again took two taps).
                Task { @MainActor in
                    while playing {
                        try? await Task.sleep(for: .milliseconds(300))
                        if !p.isPlaying { playing = false }
                    }
                }
            } label: { Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.title) }
            .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
            Text("Recording").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            Spacer()
        }
        .padding(8).background(DS.Palette.elevated, in: .rect(cornerRadius: 8))
    }
}

// MARK: - YouTube and podcasts

@MainActor
enum MediaCapture {
    /// A YouTube video → its transcript and the key points as a page.
    static func youtube(_ urlString: String) async -> (title: String, blocks: [NoteBlock])? {
        guard let u = URL(string: urlString), let host = u.host(), host.contains("youtu") else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: u), let html = String(data: data, encoding: .utf8) else { return nil }
        let title = ReaderStore.decode(html.range(of: "<title>([\\s\\S]*?)</title>", options: .regularExpression)
            .map { String(html[$0]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).replacingOccurrences(of: " - YouTube", with: "") } ?? "YouTube video")
        var transcript = ""
        if let r = html.range(of: "\"baseUrl\":\"(https://www.youtube.com/api/timedtext[^\"]+)\"", options: .regularExpression) {
            let raw = String(html[r]).replacingOccurrences(of: "\"baseUrl\":\"", with: "").dropLast()
            let capURL = raw.replacingOccurrences(of: "\\u0026", with: "&")
            if let cu = URL(string: String(capURL)), let (cd, _) = try? await URLSession.shared.data(from: cu), let xml = String(data: cd, encoding: .utf8) {
                transcript = ReaderStore.decode(xml.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            }
        }
        var blocks = [NoteBlock(kind: .bookmark, text: title, refId: urlString)]
        if !transcript.isEmpty {
            if let pts = await AIRouter.shared.write("List the 5 to 8 key points of this video as short bullet lines starting with '- '. Reply with only the list.\n\n\(transcript.prefix(9_000))") {
                blocks.append(NoteBlock(kind: .heading2, text: "Key points"))
                blocks += pts.components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•* ").union(.whitespaces)) }
                    .filter { !$0.isEmpty }.map { NoteBlock(kind: .bullet, text: $0) }
            }
            var t = NoteBlock(kind: .toggle, text: "Transcript"); t.body = transcript; t.collapsed = true
            blocks.append(t)
        } else {
            blocks.append(NoteBlock(kind: .text, text: "This video has no captions Keel can read."))
        }
        return (title, blocks)
    }
}

// MARK: - PDF reader with highlights and margin notes

struct PDFReaderView: View {
    @Bindable var attachment: NoteAttachment
    let note: Note
    @Environment(\.modelContext) private var ctx
    @State private var pdf: PDFView?
    @State private var noteText = ""
    @State private var addingNote = false

    var body: some View {
        PDFKitView(data: attachment.data) { pdf = $0 }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("PDF").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { highlight() } label: { Image(systemName: "highlighter") }.accessibilityLabel("Highlight selection")
                    Button { addingNote = true } label: { Image(systemName: "text.bubble") }.accessibilityLabel("Note on selection")
                }
            }
            .alert("Note on this passage", isPresented: $addingNote) {
                TextField("Your thought", text: $noteText)
                Button("Save") { highlight(comment: noteText); noteText = "" }
                Button("Cancel", role: .cancel) {}
            }
    }

    /// Highlights the selected text in the PDF and copies it (with your note) onto the page, linked by page number.
    private func highlight(comment: String = "") {
        guard let v = pdf, let sel = v.currentSelection, let text = sel.string, !text.isEmpty else {
            UndoCenter.shared.notify("Select some words in the PDF first"); return
        }
        for line in sel.selectionsByLine() {
            guard let page = line.pages.first else { continue }
            let a = PDFAnnotation(bounds: line.bounds(for: page), forType: .highlight, withProperties: nil)
            a.color = UIColor.systemYellow.withAlphaComponent(0.5)
            if !comment.isEmpty { a.contents = comment }
            page.addAnnotation(a)
        }
        let pageNo = (sel.pages.first.flatMap { v.document?.index(for: $0) } ?? 0) + 1
        note.blocks.append(NoteBlock(kind: .quote, text: "\(text.trimmingCharacters(in: .whitespacesAndNewlines)) (p. \(pageNo))"))
        if !comment.isEmpty { note.blocks.append(NoteBlock(kind: .bullet, text: comment)) }
        if let d = v.document?.dataRepresentation() { attachment.data = d }
        note.updatedAt = Date()
        v.clearSelection()
        Haptics.success()
    }
}

struct PDFKitView: UIViewRepresentable {
    let data: Data
    var ready: (PDFView) -> Void
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.document = PDFDocument(data: data)
        DispatchQueue.main.async { ready(v) }
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {}
}

struct PDFBlockView: View {
    let attachmentId: String?
    let note: Note
    @Query private var attachments: [NoteAttachment]
    var body: some View {
        if let id = attachmentId.flatMap(UUID.init(uuidString:)), let a = attachments.first(where: { $0.id == id }) {
            NavigationLink { LazyView(PDFReaderView(attachment: a, note: note)) } label: {
                Label("\(a.recognizedText.split(separator: "\n").first.map(String.init) ?? "PDF") · open to read and highlight", systemImage: "doc.richtext")
                    .lineLimit(2)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Palette.elevated, in: .rect(cornerRadius: 8))
            }
        } else {
            Label("PDF not found", systemImage: "doc.questionmark").foregroundStyle(DS.Palette.inkSoft)
        }
    }
}

@MainActor
enum PDFImport {
    /// Adds a PDF to a page (synced with the page through iCloud).
    static func add(_ url: URL, to note: Note, ctx: ModelContext, name: String? = nil) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let a = NoteAttachment(noteId: note.id, data: data, kind: "pdf")
        a.recognizedText = name ?? url.deletingPathExtension().lastPathComponent
        // Searchable: the PDF's own text.
        if let doc = PDFDocument(data: data) { a.recognizedText += "\n" + String((doc.string ?? "").prefix(50_000)) }
        ctx.insert(a)
        var b = NoteBlock(kind: .code, text: name.map { $0 + ".pdf" } ?? url.lastPathComponent); b.lang = "keel-pdf"; b.refId = a.id.uuidString
        note.blocks.append(b)
        note.updatedAt = Date()
    }
}

// MARK: - Ask everything (notes, mail, tasks, calendar, meetings)

struct AskEverythingView: View {
    var initial: String? = nil
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @Query(InboxView.recentMail) private var mail: [EmailMessage]
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var tasks: [TaskItem]
    @State private var question = ""
    @State private var answer: String?
    @State private var srcNotes: [Note] = []
    @State private var srcMail: [EmailMessage] = []
    @State private var working = false
    @State private var saved: Note?

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Ask anything about your life, work or notes…", text: $question, axis: .vertical).onSubmit { Task { await ask() } }
                    Button { Task { await ask() } } label: { if working { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.title2) } }
                        .disabled(question.count < 3 || working)
                }
            } footer: { Text("Keel looks through your pages, email, tasks, calendar and meeting notes, and answers with sources.") }
            if let answer {
                Section("Answer") {
                    Text(answer).textSelection(.enabled)
                    HStack {
                        Button("Save as a page", systemImage: "doc.badge.plus") {
                            let n = Note(title: question, blocks: [NoteBlock(kind: .text, text: answer)]); ctx.insert(n); saved = n
                        }
                        Spacer()
                        Button("Make a task", systemImage: "checklist") { _ = QuickAdd.create(question, in: ctx); UndoCenter.shared.notify("Added to Tasks") }
                    }
                    .buttonStyle(.borderless).font(DS.Font.caption)
                }
            }
            if !srcNotes.isEmpty {
                Section("Pages") {
                    ForEach(srcNotes) { n in NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label(n.title.isEmpty ? "Untitled" : n.title, systemImage: "doc.text") } }
                }
            }
            if !srcMail.isEmpty {
                Section("Emails") {
                    ForEach(srcMail) { e in NavigationLink { LazyView(EmailDetailView(email: e)) } label: { Label(e.subject, systemImage: "envelope").lineLimit(1) } }
                }
            }
        }
        .navigationTitle("Ask everything")
        .navigationDestination(item: $saved) { NoteEditor(note: $0) }
        .task { if let initial, question.isEmpty { question = initial; await ask() } }
    }

    private func ask() async {
        working = true; defer { working = false }
        let q = question
        BrainIndex.shared.refresh(ctx: ctx)
        let meaning = BrainIndex.shared.search(q, limit: 12, minScore: 0.4)
        let byMeaningNotes = meaning.filter { $0.kind == "note" }.compactMap { h in notes.first { $0.id.uuidString == h.id } }
        srcNotes = Array((byMeaningNotes + NotesAsk.search(q, in: Array(notes), limit: 5)).reduce(into: [Note]()) { if !$0.contains($1) { $0.append($1) } }.prefix(6))
        let byMeaningMail = meaning.filter { $0.kind == "mail" }.compactMap { h in mail.first { $0.id == h.id } }
        srcMail = Array((byMeaningMail + MailAsk.search(q, in: Array(mail), limit: 5)).reduce(into: [EmailMessage]()) { if !$0.contains($1) { $0.append($1) } }.prefix(6))
        let cal = CalendarService.shared.events(from: Date().addingTimeInterval(-14 * 86_400), to: Date().addingTimeInterval(30 * 86_400))
            .filter { e in q.lowercased().split(separator: " ").contains { w in w.count > 3 && (e.title ?? "").lowercased().contains(w) } }.prefix(6)
        let taskHits = tasks.filter { t in q.lowercased().split(separator: " ").contains { w in w.count > 3 && t.title.lowercased().contains(w) } }.prefix(6)
        let askWords = NotesAsk.keywords(q)       // each page sends the passages that mention the question, not only its top
        var ctxText = srcNotes.enumerated().map { "[P\($0.offset + 1)] \($0.element.title): \(NoteSearchIndex.passages($0.element, terms: askWords, budget: 900))" }.joined(separator: "\n\n")
        ctxText += "\n\n" + srcMail.enumerated().map { "[E\($0.offset + 1)] \($0.element.fromName) – \($0.element.subject): \($0.element.bodyPlain.prefix(500))" }.joined(separator: "\n\n")
        if !cal.isEmpty { ctxText += "\n\nCALENDAR: " + cal.map { "\($0.title ?? "") on \($0.startDate.formatted(date: .abbreviated, time: .shortened))" }.joined(separator: "; ") }
        if !taskHits.isEmpty { ctxText += "\n\nOPEN TASKS: " + taskHits.map { $0.title + ($0.dueDate.map { " (due \($0.formatted(date: .abbreviated, time: .omitted)))" } ?? "") }.joined(separator: "; ") }
        let prompt = """
        Answer my question using only what's below from my own pages [P#], emails [E#], calendar and tasks. Be specific and brief, \
        cite sources like [P1] or [E2], and say so if the answer isn't there. Today is \(Date().formatted(date: .complete, time: .omitted)).

        QUESTION: \(q)

        \(ctxText.prefix(11_000))
        """
        answer = await AIRouter.shared.write(prompt) ?? "Keel's AI isn't available right now; the closest sources are below."
    }
}

// MARK: - Resurfacing

@MainActor
enum Resurface {
    /// A few older pages worth seeing again today (same picks all day), plus "on this day".
    static func today(_ notes: [Note]) -> (old: [Note], onThisDay: [Note]) {
        let cal = Calendar.current
        let pool = notes.filter { !$0.isTemplate && !$0.isLocked && !$0.isDatabase && $0.updatedAt < Date().addingTimeInterval(-21 * 86_400) && $0.plainText.count > 80 }
        let seed = cal.ordinality(of: .day, in: .era, for: Date()) ?? 0
        var picks: [Note] = []
        if !pool.isEmpty { for k in 0..<min(3, pool.count) { picks.append(pool[(seed * 7 + k * 13) % pool.count]) } }
        let md = cal.dateComponents([.month, .day], from: Date())
        let otd = notes.filter { n in
            let c = cal.dateComponents([.year, .month, .day], from: n.createdAt)
            return c.month == md.month && c.day == md.day && c.year != cal.component(.year, from: Date()) && !n.isLocked && !n.isTemplate
        }
        return (Array(Set(picks)), otd)
    }

    /// Reader highlights to see again.
    struct Pick: Identifiable { let link: SavedLink; let highlight: ReaderHighlight; var id: UUID { highlight.id } }
    static func highlights(_ links: [SavedLink]) -> [Pick] {
        let all = links.flatMap { l in ReaderStore.highlights(l.id).map { Pick(link: l, highlight: $0) } }
        guard !all.isEmpty else { return [] }
        let seed = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return [all[seed % all.count]]
    }
}

// MARK: - Flashcards (spaced repetition)

struct Flashcard: Identifiable { let id: UUID; let note: Note; let question: String; let answer: String }

@MainActor
enum Flashcards {
    /// "Question :: Answer" lines, and toggles (question = toggle, answer = what's inside).
    static func cards(_ notes: [Note]) -> [Flashcard] {
        notes.filter { !$0.isLocked && !$0.isTemplate }.flatMap { n in
            n.blocks.compactMap { b -> Flashcard? in
                if b.kind != .code, b.text.contains("::") {
                    let p = b.text.components(separatedBy: "::")
                    let q = RichText.plain(p[0]).trimmingCharacters(in: .whitespaces), a = RichText.plain(p.dropFirst().joined(separator: "::")).trimmingCharacters(in: .whitespaces)
                    return q.isEmpty || a.isEmpty ? nil : Flashcard(id: b.id, note: n, question: q, answer: a)
                }
                if b.kind == .toggle, let body = b.body, !body.isEmpty, b.text.hasSuffix("?") {
                    return Flashcard(id: b.id, note: n, question: RichText.plain(b.text), answer: body)
                }
                return nil
            }
        }
    }
    /// Stored on the page: "difficulty|stability|lastReview|due". Cards reviewed before FSRS hold
    /// "ease|intervalDays|due" and carry on from the interval they had reached.
    static func state(_ c: Flashcard) -> (memory: FSRS.Memory?, last: Date?, due: Date) { read(c.note.props["fc.\(c.id.uuidString)"]) }

    static func read(_ raw: String?) -> (memory: FSRS.Memory?, last: Date?, due: Date) {
        let p = (raw ?? "").split(separator: "|").compactMap { Double($0) }
        if p.count == 4 { return (FSRS.Memory(difficulty: p[0], stability: p[1]), Date(timeIntervalSince1970: p[2]), Date(timeIntervalSince1970: p[3])) }
        guard p.count == 3 else { return (nil, nil, .distantPast) }
        let due = Date(timeIntervalSince1970: p[2])
        guard p[1] > 0 else { return (nil, nil, due) }
        // Ease ran from 1.3 (hard) to about 2.8 (easy); difficulty runs from 10 (hard) to 1 (easy).
        let difficulty = min(10, max(1, 5 + (2.5 - p[0]) * 4))
        return (FSRS.Memory(difficulty: difficulty, stability: p[1]), due.addingTimeInterval(-p[1] * 86_400), due)
    }
    static func due(_ notes: [Note]) -> [Flashcard] { cards(notes).filter { state($0).due <= Date() } }

    /// What a grade would do: 0 again, 1 hard, 2 good, 3 easy.
    static func outcome(_ c: Flashcard, _ g: Int, now: Date = Date()) -> (memory: FSRS.Memory, due: Date) {
        let s = state(c)
        let days = s.last.map { max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: $0), to: Calendar.current.startOfDay(for: now)).day ?? 0) } ?? 0
        let m = FSRS.next(s.memory, days: Double(days), grade: g + 1)
        let wait = g == 0 ? 10 * 60 : FSRS.interval(stability: m.stability) * 86_400
        return (m, now.addingTimeInterval(wait))
    }

    static func grade(_ c: Flashcard, _ g: Int) {
        let now = Date()
        let o = outcome(c, g, now: now)
        c.note.props["fc.\(c.id.uuidString)"] = "\(o.memory.difficulty)|\(o.memory.stability)|\(now.timeIntervalSince1970)|\(o.due.timeIntervalSince1970)"
    }

    /// "10 min", "3 days", "2 months": shown under each button, so you know when you'll see the card again.
    static func wait(_ c: Flashcard, _ g: Int) -> String {
        let now = Date()
        let seconds = outcome(c, g, now: now).due.timeIntervalSince(now)
        if seconds < 86_400 { return "\(Int((seconds / 60).rounded())) min" }
        let days = Int((seconds / 86_400).rounded())
        if days < 31 { return days == 1 ? "1 day" : "\(days) days" }
        let months = Int((Double(days) / 30.4).rounded())
        if months < 12 { return months == 1 ? "1 month" : "\(months) months" }
        return String(format: "%.1f years", Double(days) / 365)
    }

    /// AI writes question :: answer cards from a page.
    static func generate(for n: Note) async -> Int {
        guard let r = await AIRouter.shared.write("Write 5 to 10 flashcards from these notes, one per line, as: question :: answer. Short, factual, only from the notes. Reply with only the lines.\n\n\(n.plainText.prefix(6_000))") else { return 0 }
        let lines = r.components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•* ").union(.whitespaces)) }.filter { $0.contains("::") }
        guard !lines.isEmpty else { return 0 }
        n.blocks.append(NoteBlock(kind: .heading2, text: "Flashcards"))
        n.blocks += lines.map { NoteBlock(kind: .text, text: $0) }
        n.updatedAt = Date()
        return lines.count
    }
}

struct FlashcardReviewView: View {
    @Query private var notes: [Note]
    @State private var queue: [Flashcard] = []
    @State private var showAnswer = false
    @State private var done = 0

    var body: some View {
        VStack(spacing: DS.Space.l) {
            if let c = queue.first {
                Text("\(queue.count) to review").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                VStack(spacing: DS.Space.m) {
                    Text(c.question).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    if showAnswer {
                        Divider()
                        Text(c.answer).font(.title3).multilineTextAlignment(.center).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                .padding(DS.Space.l).frame(maxWidth: .infinity, minHeight: 240)
                .background(DS.Palette.elevated, in: .rect(cornerRadius: 20))
                Text("from \(c.note.title)").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                if showAnswer {
                    HStack {
                        ForEach(Array(["Again", "Hard", "Good", "Easy"].enumerated()), id: \.offset) { i, label in
                            Button { Flashcards.grade(c, i); next() } label: {
                                VStack(spacing: 1) {
                                    Text(label)
                                    Text(Flashcards.wait(c, i)).font(.caption2).opacity(0.75).lineLimit(1).minimumScaleFactor(0.7)
                                }
                            }
                                .buttonStyle(.bordered).tint([Color.red, .orange, DS.Palette.calm, .blue][i]).frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    Button("Show answer") { withAnimation(DS.spring) { showAnswer = true } }.buttonStyle(.borderedProminent)
                }
            } else {
                ContentUnavailableView("All caught up", systemImage: "rectangle.on.rectangle.angled",
                                       description: Text(done > 0 ? "You reviewed \(done) card\(done == 1 ? "" : "s"). Come back tomorrow." : "Write “question :: answer” on any line, or a toggle ending in “?”, and it becomes a card. Or open a page → the lightbulb → Make flashcards."))
            }
        }
        .padding()
        .navigationTitle("Flashcards")
        .onAppear { queue = Flashcards.due(Array(notes)).shuffled() }
    }

    private func next() {
        showAnswer = false
        done += 1
        if !queue.isEmpty { queue.removeFirst() }
        Haptics.tap()
    }
}

// MARK: - People pages

struct PersonPageView: View {
    let person: Person
    @Query(InboxView.recentMail) private var mail: [EmailMessage]
    @Query private var notes: [Note]
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var tasks: [TaskItem]
    @Query private var promises: [Commitment]

    private var email: String { person.email.lowercased() }
    private var first: String { String(person.name.split(separator: " ").first ?? "").lowercased() }

    var body: some View {
        let theirMail = email.isEmpty ? [] : Array(mail.filter { $0.from.lowercased() == email || $0.toLine.lowercased().contains(email) }.prefix(8))
        let pages = notes.filter { n in !n.isLocked && !n.isTemplate && (n.plainText.localizedCaseInsensitiveContains(person.name) || n.title.localizedCaseInsensitiveContains(person.name)) }.prefix(8)
        let theirTasks = tasks.filter { first.count > 2 && $0.title.lowercased().contains(first) }.prefix(6)
        let owed = promises.filter { (!email.isEmpty && $0.recipient.lowercased() == email) && $0.status == .open }.prefix(5)
        let meetings = CalendarService.shared.events(from: Date().addingTimeInterval(-30 * 86_400), to: Date().addingTimeInterval(30 * 86_400))
            .filter { e in (e.attendees ?? []).contains { ($0.url.absoluteString.lowercased().contains(email) && !email.isEmpty) || ($0.name ?? "").localizedCaseInsensitiveContains(person.name) } }
        List {
            PersonContactSection(person: person)
            Section {
                if !person.email.isEmpty { LabeledContent("Email", value: person.email) }
                if !person.phone.isEmpty { LabeledContent("Phone", value: person.phone) }
                LabeledContent("Last in touch", value: person.lastContact.map { $0.formatted(.relative(presentation: .named)) } ?? "Not logged")
                if !person.notes.isEmpty { Text(person.notes).font(DS.Font.caption) }
            }
            if !owed.isEmpty { Section("You promised") { ForEach(Array(owed)) { Text($0.promise) } } }
            if !meetings.isEmpty {
                Section("Meetings") {
                    ForEach(meetings.prefix(8), id: \.calendarItemIdentifier) { e in
                        LabeledContent(e.title ?? "Meeting", value: e.startDate.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            if !theirMail.isEmpty {
                Section("Email") { ForEach(theirMail) { e in NavigationLink { LazyView(EmailDetailView(email: e)) } label: { Text(e.subject).lineLimit(1) } } }
            }
            if !pages.isEmpty {
                Section("Pages that mention them") { ForEach(Array(pages)) { n in NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label(n.title.isEmpty ? "Untitled" : n.title, systemImage: "doc.text") } } }
            }
            if !theirTasks.isEmpty { Section("Tasks") { ForEach(Array(theirTasks)) { Label($0.title, systemImage: "checklist") } } }
        }
        .navigationTitle(person.name)
    }
}

// MARK: - Second-brain home (the brain map stays exactly as it is, as the centerpiece)

struct BrainHomeView: View {
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @Query private var links: [SavedLink]
    @Environment(\.modelContext) private var ctx
    @State private var fullMap = false

    var body: some View {
        let surf = Resurface.today(Array(notes))
        let inbox = notes.filter(CaptureInbox.isPending).count
        let due = Flashcards.due(Array(notes)).count
        let projects = notes.filter { ($0.folder ?? "").hasPrefix("Projects") && !$0.isTemplate }.prefix(6)
        let todays = CalendarService.shared.todaysEvents().filter { !$0.isAllDay }
        List {
            Section {
                BrainMapView()
                    .frame(height: 380)
                    .clipShape(.rect(cornerRadius: 20))
                    .listRowInsets(EdgeInsets())
                Button("Open the brain map full screen", systemImage: "arrow.up.left.and.arrow.down.right") { fullMap = true }.font(DS.Font.caption)
            }
            Section {
                NavigationLink { LazyView(CaptureInboxView()) } label: { LabeledContent { Text("\(inbox)") } label: { Label("Capture inbox", systemImage: "tray.and.arrow.down.fill") } }
                NavigationLink { LazyView(FlashcardReviewView()) } label: { LabeledContent { Text("\(due)") } label: { Label("Flashcards due", systemImage: "rectangle.on.rectangle.angled") } }
                NavigationLink { LazyView(AskEverythingView()) } label: { Label("Ask everything", systemImage: "text.magnifyingglass") }
            }
            if !surf.old.isEmpty || !surf.onThisDay.isEmpty {
                Section("Worth another look") {
                    ForEach(surf.onThisDay) { n in NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label("On this day: \(n.title)", systemImage: "calendar.badge.clock") } }
                    ForEach(surf.old) { n in NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label(n.title.isEmpty ? "Untitled" : n.title, systemImage: "arrow.counterclockwise") } }
                    ForEach(Resurface.highlights(links)) { p in
                        NavigationLink { LazyView(ReaderView(link: p.link)) } label: { Text("“\(p.highlight.text.prefix(160))”").font(DS.Font.caption).italic() }
                    }
                }
            }
            if !todays.isEmpty {
                Section("For today's meetings") {
                    ForEach(todays.prefix(4), id: \.calendarItemIdentifier) { e in
                        let rel = BrainIndex.shared.search(e.title ?? "", kinds: ["note"], limit: 2, minScore: 0.5)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.title ?? "Meeting").font(DS.Font.headline)
                            ForEach(rel) { h in
                                if let n = notes.first(where: { $0.id.uuidString == h.id }) {
                                    NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label(n.title, systemImage: "doc.text").font(DS.Font.caption) }
                                }
                            }
                        }
                    }
                }
            }
            if !projects.isEmpty {
                Section("Projects") { ForEach(Array(projects)) { n in NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label(n.title.isEmpty ? "Untitled" : n.title, systemImage: "folder") } } }
            }
            Section("Recent") {
                ForEach(notes.filter { !$0.isTemplate }.prefix(6)) { n in NavigationLink { LazyView(NoteOrCanvas(note: n)) } label: { Label(n.title.isEmpty ? "Untitled" : n.title, systemImage: "clock") } }
            }
        }
        .navigationTitle("Second brain")
        .fullScreenCover(isPresented: $fullMap) {
            NavigationStack { BrainMapView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { fullMap = false } } } }
        }
        .task { BrainIndex.shared.refresh(ctx: ctx) }
    }
}

struct KindleImportView: View {
    @Environment(\.modelContext) private var ctx
    @State private var picking = false
    @State private var message: String?
    var body: some View {
        Form {
            Section {
                Button("Choose My Clippings.txt", systemImage: "doc.badge.plus") { picking = true }
                if let message { Text(message).foregroundStyle(DS.Palette.inkSoft) }
            } footer: { Text("Plug in your Kindle, copy “documents/My Clippings.txt” to Files, then choose it here. Each book becomes a page of highlights tagged #book in Resources → Books.") }
        }
        .navigationTitle("Kindle highlights")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.plainText, .text]) { r in
            if case .success(let url) = r { let n = KindleImport.run(url, ctx: ctx); message = n == 0 ? "No highlights found in that file." : "Added \(n) book\(n == 1 ? "" : "s")." }
        }
    }
}

// MARK: - Siri & Shortcuts for the second brain

struct VoiceNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Record a Voice Note"
    static let description: IntentDescription = "Talk, and Keel turns it into a tidy note (or a task), keeping the recording."
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { AppRouter.shared.showVoice = true; return .result() }
}

struct AddToCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Capture Inbox"
    @Parameter(title: "Text", requestValueDialog: "What should I capture?") var text: String
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = CaptureInbox.add(title: String(text.prefix(60)), blocks: [NoteBlock(kind: .text, text: text)], ctx: KeelStore.container.mainContext)
        return .result(dialog: "Captured.")
    }
}

struct SaveToReadingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Save to Keel Reading List"
    @Parameter(title: "Link") var url: URL
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let ctx = KeelStore.container.mainContext
        let l = SavedLink(url: url.absoluteString, title: "")
        ctx.insert(l)
        if let r = await ReaderStore.fetch(url.absoluteString) { l.title = r.title; ReaderStore.save(l.id, r.paras) }
        try? ctx.save()
        return .result(dialog: "Saved to your reading list.")
    }
}

struct AskBrainIntent: AppIntent {
    static let title: LocalizedStringResource = "Search My Second Brain"
    static let description: IntentDescription = "Ask what you wrote about something; Keel answers from your pages."
    @Parameter(title: "Question", requestValueDialog: "What do you want to find?") var question: String
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let notes = (try? KeelStore.container.mainContext.fetch(FetchDescriptor<Note>())) ?? []
        let src = NotesAsk.search(question, in: notes, limit: 5)
        let a = await NotesAsk.answer(question, sources: src)
        return .result(dialog: "\(a.replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression))")
    }
}

/// Highlights saved with the Safari extension join their article in the reading list.
@MainActor
enum SafariHighlights {
    private struct Item: Codable { var url: String; var title: String; var text: String; var date: Date }
    static func importQueued(ctx: ModelContext) {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.groupId) else { return }
        let file = dir.appendingPathComponent("safari-highlights.json")
        guard let data = try? Data(contentsOf: file), let items = try? JSONDecoder().decode([Item].self, from: data), !items.isEmpty else { return }
        try? FileManager.default.removeItem(at: file)
        let links = (try? ctx.fetch(FetchDescriptor<SavedLink>())) ?? []
        for it in items {
            let link = links.first { $0.url == it.url } ?? { let l = SavedLink(url: it.url, title: it.title); ctx.insert(l); return l }()
            var h = ReaderStore.highlights(link.id)
            if !h.contains(where: { $0.text == it.text }) { h.append(ReaderHighlight(text: it.text, at: it.date)); ReaderStore.setHighlights(link.id, h) }
        }
        try? ctx.save()
    }
}


// MARK: - Spoken lists

/// Tells a spoken list from running sentences: "shopping list: milk, eggs and bread", "I need to call mom,
/// pay rent and book the dentist", or "first… second… finally…". Returns the items, or nil for ordinary speech.
enum SpokenList {
    struct List: Equatable { var title: String; var items: [String]; var checklist: Bool }

    private static let intros: [(phrase: String, title: String, checklist: Bool)] = [
        ("shopping list", "Shopping list", true), ("grocery list", "Grocery list", true), ("groceries", "Groceries", true),
        ("packing list", "Packing list", true), ("to do list", "To-do", true), ("to-do list", "To-do", true), ("todo list", "To-do", true),
        ("to do", "To-do", true), ("to-do", "To-do", true), ("things to do", "To-do", true), ("things i need to", "To-do", true),
        ("i need to", "To-do", true), ("remember to", "To remember", true), ("i have to", "To-do", true), ("pick up", "To pick up", true),
        ("i need", "To get", true), ("buy", "To buy", true), ("list of", "List", false), ("ideas", "Ideas", false), ("my list", "List", false),
    ]
    private static let enumerators = #"\b(first(ly)?|second(ly)?|third(ly)?|fourth(ly)?|fifth|number (one|two|three|four|five|six|\d+)|next|after that|and then|then|finally|lastly)\b[,:]?"#

    static func detect(_ raw: String) -> List? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 3 else { return nil }
        let low = text.lowercased()
        var body = text
        var title = "List"
        var checklist = false
        var hasIntro = false
        // An intro near the start: "Grocery list: …", "I need to …".
        for i in intros {
            if let r = low.range(of: i.phrase), low.distance(from: low.startIndex, to: r.lowerBound) <= 20 {
                let after = low.distance(from: low.startIndex, to: r.upperBound)
                body = String(text.dropFirst(after))
                title = i.title; checklist = i.checklist; hasIntro = true
                break
            }
        }
        body = body.trimmingCharacters(in: CharacterSet(charactersIn: " :,.-").union(.whitespaces))
        for lead in ["is ", "are ", "includes ", "include "] where body.lowercased().hasPrefix(lead) { body = String(body.dropFirst(lead.count)) }
        // "Ideas for the party: balloons, cake…": the words before the colon name the list.
        if let colon = body.firstIndex(of: ":"), body.distance(from: body.startIndex, to: colon) <= 40 {
            let head = body[..<colon].trimmingCharacters(in: .whitespaces)
            if !head.isEmpty { title = hasIntro ? title + " " + head : head.prefix(1).uppercased() + head.dropFirst() }
            body = String(body[body.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            hasIntro = true
        }

        // 1. Counted out loud: first… second… then… finally…
        let enumRegex = try? NSRegularExpression(pattern: enumerators, options: [.caseInsensitive])
        let ns = body as NSString
        let marks = enumRegex?.matches(in: body, range: NSRange(location: 0, length: ns.length)) ?? []
        if marks.count >= 2 {
            var pieces: [String] = []
            var cursor = 0
            for m in marks {
                if m.range.location > cursor { pieces.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))) }
                cursor = m.range.location + m.range.length
            }
            pieces.append(ns.substring(from: cursor))
            let items = clean(pieces)
            if items.count >= 2 { return List(title: hasIntro ? title : "List", items: items, checklist: hasIntro ? checklist : true) }
        }

        // 2. Separated by commas, semicolons or "and": short pieces read as a list.
        var parts = body.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
        parts = parts.flatMap { p -> [String] in
            p.components(separatedBy: " and ").flatMap { $0.components(separatedBy: " plus ") }
        }
        let items = clean(parts)
        guard items.count >= (hasIntro ? 2 : 3) else { return nil }
        let words = items.map { $0.split(separator: " ").count }
        let short = words.allSatisfy { $0 <= 7 } && Double(words.reduce(0, +)) / Double(words.count) <= 5
        // Running sentences have full stops between longer thoughts; lists don't.
        let sentences = body.split(separator: ".").filter { $0.split(separator: " ").count > 6 }.count
        guard short, sentences <= 1 || hasIntro else { return nil }
        return List(title: title, items: items, checklist: checklist)
    }

    private static func clean(_ pieces: [String]) -> [String] {
        pieces.map { p -> String in
            var t = p.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-").union(.whitespacesAndNewlines))
            for tail in [" and", " then", " also"] where t.lowercased().hasSuffix(tail) { t = String(t.dropLast(tail.count)) }
            for lead in ["and ", "also ", "then ", "some ", "a ", "an ", "to "] where t.lowercased().hasPrefix(lead) && t.count > lead.count + 2 {
                t = String(t.dropFirst(lead.count))
            }
            return t.prefix(1).uppercased() + t.dropFirst()
        }
        .filter { !$0.isEmpty && $0.count < 120 }
    }
}
