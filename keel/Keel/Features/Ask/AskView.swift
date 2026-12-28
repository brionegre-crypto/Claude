import SwiftData
import SwiftUI

/// Ask your own things a question, and keep asking. Every answer shows where it came from.
struct AskKeelView: View {
    var initial: String?
    @State private var scope: AskLibrary.Scope
    @Environment(\.modelContext) private var ctx
    @State private var input = ""
    @State private var turns: [Turn] = []
    @State private var working: UUID?
    @State private var job: Task<Void, Never>?
    @State private var saved: Note?
    @FocusState private var focused: Bool

    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        var answer: AskAnswer?
        var by = ""
        var web: AskWeb.Answer?
    }
    /// What's about to be sent to the web, shown and editable first.
    @State private var webDraft = ""
    @State private var webFor: UUID?
    @State private var page: AskPage?

    init(scope: AskLibrary.Scope = .everything, initial: String? = nil) {
        _scope = State(initialValue: scope)
        self.initial = initial
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.l) {
                    if turns.isEmpty { intro }
                    ForEach(turns) { t in turn(t).id(t.id) }
                }
                .padding()
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: turns.count) { if let last = turns.last?.id { withAnimation { proxy.scrollTo(last, anchor: .top) } } }
        }
        .safeAreaInset(edge: .bottom) { bar }
        .background(DS.Palette.canvas)
        .navigationTitle(scope == .mail ? "Ask your inbox" : scope == .notes ? "Ask my notes" : "Ask everything")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $saved) { NoteEditor(note: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Look in", selection: $scope) { ForEach(AskLibrary.Scope.allCases) { Text($0.title).tag($0) } }
                    if !turns.isEmpty { Button("New question", systemImage: "square.and.pencil") { stop(); turns = []; focused = true } }
                } label: { Label("Look in: \(scope.title)", systemImage: "line.3.horizontal.decrease.circle") }
            }
        }
        .alert("Search the web", isPresented: Binding(get: { webFor != nil }, set: { if !$0 { webFor = nil } })) {
            TextField("What to look up", text: $webDraft)
            Button("Search") { if let id = webFor { searchWeb(id, webDraft) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only these words go to \(AskWeb.service). Nothing from your notes, email or calendar is sent. Edit them if they say too much or don't make sense on their own.")
        }
        .sheet(item: $page) { SafariReader(url: $0.url).ignoresSafeArea() }
        .environment(\.openURL, OpenURLAction { u in
            guard ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return .discarded }
            page = AskPage(url: u); return .handled
        })
        .task {
            if let initial, turns.isEmpty { ask(initial) } else if turns.isEmpty { focused = true }
        }
        .onDisappear { if saved == nil, turns.last?.answer == nil { stop() } }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text(scope == .mail ? "Ask your email anything." : scope == .notes ? "Ask your notes and meetings anything." : "Ask about your notes, meetings, email, tasks and calendar.")
                .font(DS.Font.title).foregroundStyle(DS.Palette.ink)
            Text(AIRouter.shared.onDeviceAvailable
                 ? "Keel finds the right lines, writes a short answer on this device, then checks the dates, amounts and names against your own words. Locked pages are never read."
                 : "Keel finds the right lines on this device and shows them word for word. With Apple Intelligence turned on, it writes an answer from them too. Locked pages are never read.")
                .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
            ForEach(ideas, id: \.self) { s in
                Button { ask(s) } label: {
                    Label(s, systemImage: "sparkle.magnifyingglass").frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 10).background(DS.Palette.elevated, in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
            }
        }
    }
    private var ideas: [String] {
        switch scope {
        case .everything: ["What meetings did I have last week?", "What's on my calendar tomorrow?", "What tasks are due this week?"]
        case .notes: ["What meetings did I have last week?", "What did we decide last month?"]
        case .mail: ["Which emails came in yesterday?", "What am I waiting to be paid for?"]
        }
    }

    private var bar: some View {
        HStack(alignment: .bottom, spacing: DS.Space.s) {
            TextField(turns.isEmpty ? "Ask a question…" : "Ask a follow-up…", text: $input, axis: .vertical)
                .lineLimit(1...4).focused($focused).submitLabel(.send).onSubmit { ask(input) }
                .padding(.horizontal, DS.Space.m).padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
            if working != nil {
                Button { stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 34)).foregroundStyle(DS.Palette.accent) }
                    .accessibilityLabel("Stop")
            } else {
                Button { ask(input) } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).foregroundStyle(DS.Palette.accent) }
                    .disabled(input.trimmingCharacters(in: .whitespaces).count < 3).accessibilityLabel("Ask")
            }
        }
        .padding(.horizontal).padding(.bottom, 8)
        .frame(maxWidth: 760)
    }

    @ViewBuilder private func turn(_ t: Turn) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(t.question).font(DS.Font.headline).foregroundStyle(DS.Palette.ink).accessibilityAddTraits(.isHeader)
            if let a = t.answer {
                Text(a.text).font(DS.Font.body).foregroundStyle(DS.Palette.ink).textSelection(.enabled)
                AskStatusLine(answer: a, by: t.by)
                AskSources(answer: a)
                actions(t, a)
                if let w = t.web { AskWebAnswer(web: w) }
            }
            if working == t.id {
                HStack(spacing: 8) { ProgressView(); Text(t.answer == nil ? "Reading your things…" : "Looking further…").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actions(_ t: Turn, _ a: AskAnswer) -> some View {
        FlowLayout(spacing: DS.Space.m) {
            if a.status != .nothing {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = a.text; Haptics.success() }
                Button("Save as a page", systemImage: "doc.badge.plus") { save(t, a) }
            }
            if t.by.isEmpty, !a.sources.isEmpty, let c = AskKeel.connected {
                Button("Ask \(c.name)", systemImage: "sparkles") { again(t, a) }
                    .accessibilityHint("Sends your question and the sources shown here to \(c.name)")
            }
            if AskWeb.allowed {
                Button("Search the web", systemImage: "globe") { webDraft = t.question; webFor = t.id }
                    .accessibilityHint("Shows you the words to send first")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .labelStyle(.titleAndIcon).buttonStyle(.borderless).font(DS.Font.caption).disabled(working != nil)
    }

    private var history: [(q: String, a: String)] { turns.compactMap { t in t.answer.map { (t.question, $0.text) } } }

    private func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3, working == nil else { return }
        let past = history
        let t = Turn(question: q)
        input = ""; turns.append(t); working = t.id
        let scope = scope
        job = Task {
            let a = await AskKeel.answer(q, history: past, scope: scope)
            guard !Task.isCancelled else { return }
            finish(t.id, a, by: "")
        }
    }
    private func again(_ t: Turn, _ a: AskAnswer) {
        guard working == nil, let name = AskKeel.connected?.name else { return }
        let past = turns.prefix { $0.id != t.id }.compactMap { x in x.answer.map { (q: x.question, a: $0.text) } }
        working = t.id
        job = Task {
            let r = await AskKeel.again(t.question, a, history: past)
            guard !Task.isCancelled else { return }
            if let r { finish(t.id, r, by: name) } else { working = nil; UndoCenter.shared.notify("\(name) couldn't answer just now") }
        }
    }
    private func searchWeb(_ id: UUID, _ words: String) {
        let q = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard working == nil, q.count >= 3 else { return }
        working = id
        job = Task {
            let r = await AskWeb.search(q)
            guard !Task.isCancelled else { return }
            working = nil
            if let i = turns.firstIndex(where: { $0.id == id }) { withAnimation(DS.spring) { turns[i].web = r } }
        }
    }
    private func finish(_ id: UUID, _ a: AskAnswer, by: String) {
        working = nil
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(DS.spring) { turns[i].answer = a; turns[i].by = by }
    }
    private func stop() {
        job?.cancel(); job = nil; working = nil
        turns.removeAll { $0.answer == nil }
    }
    private func save(_ t: Turn, _ a: AskAnswer) {
        var blocks = a.text.split(separator: "\n").map { l in
            l.hasPrefix("- ") ? NoteBlock(kind: .bullet, text: String(l.dropFirst(2))) : NoteBlock(kind: .text, text: String(l))
        }
        for i in a.used where a.sources.indices.contains(i - 1) {
            let s = a.sources[i - 1], name = s.title.isEmpty ? "Untitled" : s.title
            let link = [.note, .meeting].contains(s.kind) ? UUID(uuidString: s.itemId).map { "[\(name)](\(RichText.pageURL($0)))" } : nil
            blocks.append(NoteBlock(kind: .bullet, text: "[\(i)] \(link ?? "\(s.kind.label): \(name)")"))
        }
        let n = Note(title: t.question, blocks: blocks)
        ctx.insert(n); saved = n
    }
}

/// How far to trust the answer, in words.
struct AskStatusLine: View {
    let answer: AskAnswer
    var by = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch answer.status {
            case .checked: Label("Matches your sources" + tail, systemImage: "checkmark.seal").foregroundStyle(DS.Palette.inkSoft)
            case .doubts(let d):
                Label("Not in your sources: \(d.prefix(4).joined(separator: ", ")). Check before you rely on it.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            case .quotes: Label("Word for word from your things", systemImage: "quote.opening").foregroundStyle(DS.Palette.inkSoft)
            case .nothing: if !answer.sources.isEmpty { Text("These came closest:").foregroundStyle(DS.Palette.inkSoft) }
            }
            if answer.leftOut > 0 {
                Text(answer.leftOut == 1 ? "Keel left out a line with a figure it couldn't find in them." : "Keel left out \(answer.leftOut) lines with figures it couldn't find in them.")
                    .foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .font(DS.Font.caption)
    }
    private var tail: String { by.isEmpty ? " · on this device" : " · \(by)" }
}

/// The things an answer came from; tap to open. The ones it used come first, the rest are folded away.
struct AskSources: View {
    let answer: AskAnswer
    @State private var more = false

    var body: some View {
        let used = answer.used.isEmpty ? Array(answer.sources.indices.prefix(3)) : answer.used.sorted().map { $0 - 1 }.filter(answer.sources.indices.contains)
        let rest = answer.sources.indices.filter { !used.contains($0) }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(used, id: \.self) { AskSourceRow(number: $0 + 1, passage: answer.sources[$0]) }
            if !rest.isEmpty {
                if more { ForEach(rest, id: \.self) { AskSourceRow(number: $0 + 1, passage: answer.sources[$0]) } }
                Button(more ? "Show fewer" : "\(rest.count) more it looked at") { withAnimation { more.toggle() } }
                    .buttonStyle(.borderless).font(DS.Font.caption)
            }
        }
    }
}

private struct AskSourceRow: View {
    let number: Int
    let passage: AskPassage

    var body: some View {
        if passage.kind == .event || passage.kind == .promise { row } else {
            NavigationLink { LazyView(AskSourceDestination(kind: passage.kind, id: passage.itemId)) } label: { row }.buttonStyle(.plain)
        }
    }
    private var row: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: passage.kind.symbol).foregroundStyle(DS.Palette.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("[\(number)] \(passage.title.isEmpty ? "Untitled" : passage.title)").font(DS.Font.body).foregroundStyle(DS.Palette.ink).lineLimit(1)
                Text(passage.text.replacingOccurrences(of: "\n", with: " ")).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                Text("\(passage.kind.label) · \(passage.date.formatted(date: .abbreviated, time: .omitted))\(passage.who.isEmpty ? "" : " · \(passage.who)")")
                    .font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10).background(DS.Palette.elevated, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// Finds the real thing behind a source when it's opened.
private struct AskSourceDestination: View {
    let kind: AskKind
    let id: String
    @Environment(\.modelContext) private var ctx

    var body: some View {
        switch kind {
        case .note, .meeting:
            if let n = note { NoteOrCanvas(note: n) } else { gone }
        case .mail:
            if let e = email { EmailDetailView(email: e) } else { gone }
        case .task:
            if let t = task { TaskDetailView(task: t) } else { gone }
        case .event, .promise, .web: gone
        }
    }
    private var gone: some View { ContentUnavailableView("This is no longer here", systemImage: "questionmark.folder") }
    private var note: Note? {
        guard let u = UUID(uuidString: id) else { return nil }
        return try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == u })).first
    }
    private var email: EmailMessage? { let i = id; return try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.id == i })).first }
    private var task: TaskItem? {
        guard let u = UUID(uuidString: id) else { return nil }
        return try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == u })).first
    }
}
