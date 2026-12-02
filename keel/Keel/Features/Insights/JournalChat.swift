import SwiftUI
import SwiftData
import FoundationModels

// MARK: - Talk it through with the Captain (Day One's Daily Chat, Keel's way)
//
// An evening conversation instead of a blank page: the Captain asks about your day (it already knows what you did,
// your meetings and your mood), follows up on what you say, and turns it into today's journal entry in your words.
// On this iPhone with Apple Intelligence; without it, the Captain still asks good questions and saves your answers.

struct JournalChatView: View {
    /// Pushed inside another navigation stack (from the Compass) rather than shown as a sheet.
    var embedded = false
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CheckIn.day, order: .reverse) private var checkIns: [CheckIn]

    struct Line: Identifiable, Hashable { let id = UUID(); let fromCaptain: Bool; let text: String }
    @State private var lines: [Line] = []
    @State private var draft = ""
    @State private var thinking = false
    @State private var entry: String?
    @State private var saved = false
    @State private var session: LanguageModelSession?
    @FocusState private var typing: Bool

    private var today: CheckIn? { checkIns.first { Calendar.current.isDateInToday($0.day) } }
    private var answers: [String] { lines.filter { !$0.fromCaptain }.map(\.text) }

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    private var content: some View {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(lines) { l in bubble(l).id(l.id) }
                            if thinking { HStack { ProgressView(); Text("The Captain is thinking…").font(.caption).foregroundStyle(DS.Palette.inkSoft) } }
                            if let entry { entryCard(entry) }
                        }
                        .padding()
                    }
                    .onChange(of: lines.count) { _, _ in if let last = lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
                }
                if entry == nil { composer }
            }
            .navigationTitle("Talk it through")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded { ToolbarItem(placement: .cancellationAction) { Button(saved ? "Done" : "Close") { dismiss() } } }
                if entry == nil && !answers.isEmpty {
                    ToolbarItem(placement: .confirmationAction) { Button("Make it my journal") { Task { await writeEntry() } }.disabled(thinking) }
                }
            }
            .task { if lines.isEmpty { await open() } }
    }

    private func bubble(_ l: Line) -> some View {
        HStack {
            if !l.fromCaptain { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 3) {
                if l.fromCaptain { Label("The Captain", systemImage: "steeringwheel").font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.accent) }
                Text(l.text).font(DS.Font.body).foregroundStyle(DS.Palette.ink).textSelection(.enabled)
            }
            .padding(12)
            .background(l.fromCaptain ? DS.Palette.accent.opacity(0.10) : DS.Palette.calm.opacity(0.14), in: .rect(cornerRadius: 16))
            if l.fromCaptain { Spacer(minLength: 40) }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Say what comes to mind…", text: $draft, axis: .vertical)
                .lineLimit(1...5).focused($typing)
                .padding(10).background { PremiumSurface() }
            KeelMicButton(text: $draft, context: .general, separator: " ", size: 22)
            Button { Task { await send() } } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)) }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || thinking)
                .accessibilityLabel("Send")
        }
        .padding(.horizontal).padding(.vertical, 8)
    }

    private func entryCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Today's journal", systemImage: "book.closed.fill").font(DS.Font.headline)
            Text(text).font(DS.Font.body).textSelection(.enabled)
            if saved {
                Label("Saved to today's journal", systemImage: "checkmark.circle.fill").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
            } else {
                HStack {
                    Button("Save") { save(text) }.buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                    Button("Keep talking") { entry = nil }.buttonStyle(.bordered)
                }
                .font(DS.Font.caption.weight(.semibold))
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).background { PremiumSurface(tint: DS.Palette.calm) }
    }

    // MARK: The conversation

    private var dayContext: String {
        var parts = [DailyLog.summary(for: Date(), ctx: ctx)]
        if let c = today, c.mood > 0 { parts.append("Mood today: \(c.mood) of 5.") }
        let events = CalendarService.shared.todaysEvents().filter { !$0.isAllDay }.prefix(6).compactMap(\.title)
        if !events.isEmpty { parts.append("Calendar today: " + events.joined(separator: ", ") + ".") }
        if RestMode.isOn { parts.append("They're in rest mode today (\(RestMode.reason.label.lowercased())).") }
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private var useAI: Bool { if case .available = SystemLanguageModel.default.availability { return true }; return false }

    private func open() async {
        if useAI {
            let s = LanguageModelSession(instructions: Captain.persona + """
             Tonight you're helping the user journal by talking. Ask ONE short, specific, open question at a time \
             (under 20 words), built on what they say and on their day. Use plain everyday words: no metaphors, \
             no poetry, no nautical phrases, no dashes. Mention something real from their day when you can. Be curious \
             and kind; reflect a feeling back now and then. Never give advice unless asked, never list things.
             What you know about their day: \(dayContext)
            """)
            session = s
            thinking = true
            let first = try? await s.respond(to: "Open the conversation with one warm question about their day.").content
            thinking = false
            lines.append(Line(fromCaptain: true, text: (first ?? fallbackOpener).trimmingCharacters(in: .whitespacesAndNewlines)))
        } else {
            lines.append(Line(fromCaptain: true, text: fallbackOpener))
        }
    }

    private var fallbackOpener: String {
        let log = DailyLog.summary(for: Date(), ctx: ctx)
        return log.isEmpty ? "Evening. How did today actually go?" : "Evening. I saw today: \(log.prefix(140)). How did it feel, really?"
    }

    private static let followUps = ["What part of that stayed with you?", "How did that feel in the moment?", "What would you do differently, if anything?",
                                    "What are you glad you did today?", "What can you let go of tonight?", "What's one thing to remember about today?"]

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        lines.append(Line(fromCaptain: false, text: text))
        if answers.count >= 4 {
            lines.append(Line(fromCaptain: true, text: "That's a good picture of today. Want me to make it your journal entry? Tap Make it my journal, or keep going."))
            return
        }
        if let s = session {
            thinking = true
            let reply = try? await s.respond(to: text).content
            thinking = false
            lines.append(Line(fromCaptain: true, text: (reply ?? Self.followUps[answers.count % Self.followUps.count]).trimmingCharacters(in: .whitespacesAndNewlines)))
        } else {
            lines.append(Line(fromCaptain: true, text: Self.followUps[(answers.count - 1) % Self.followUps.count]))
        }
    }

    private func writeEntry() async {
        let said = answers.joined(separator: "\n")
        guard !said.isEmpty else { return }
        if useAI {
            thinking = true
            let s = LanguageModelSession(instructions: "You turn what someone said about their day into their private journal entry. Write in the first person, in their voice and words, 60 to 160 words, plain paragraphs. Use only what they said; add nothing, no advice, no headings.")
            let convo = lines.map { ($0.fromCaptain ? "Question: " : "Me: ") + $0.text }.joined(separator: "\n")
            let out = try? await s.respond(to: convo).content
            thinking = false
            entry = (out ?? said).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            entry = said
        }
    }

    private func save(_ text: String) {
        let c: CheckIn
        if let t = today { c = t } else { c = CheckIn(day: Calendar.current.startOfDay(for: Date()), mood: 3); ctx.insert(c) }
        c.journal = c.journal.isEmpty ? text : c.journal + "\n\n" + text
        if c.prompt.isEmpty { c.prompt = "Talked it through with the Captain" }
        try? ctx.save()
        saved = true
        Haptics.success()
    }
}
