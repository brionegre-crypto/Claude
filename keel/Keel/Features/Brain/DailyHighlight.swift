import SwiftUI
import SwiftData

// MARK: - One highlight a day, spaced so it sticks (Readwise's daily review, built into Today)
//
// Draws from everything you've highlighted: articles in Read later, the Safari extension, Kindle books and quotes
// in your notes. Each one comes back on a widening schedule (1, 3, 7, 14, 30, 60, 120 days) when you tap "Keep it
// coming", sooner with "Show again soon", and never again with "Done with this one".

@MainActor
enum DailyHighlight {
    struct Pick: Codable, Equatable {
        var id: String
        var text: String
        var source: String
        var linkId: UUID?
        var noteId: UUID?
        var day: String
    }
    struct Review: Codable { var due: Double; var step: Int }

    static let pickKey = "highlight.today", reviewKey = "highlight.reviews", emptyKey = "highlight.emptyDay"
    static let intervals = [1, 3, 7, 14, 30, 60, 120]

    static var reviews: [String: Review] {
        get { UserDefaults.standard.data(forKey: reviewKey).flatMap { try? JSONDecoder().decode([String: Review].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: reviewKey) }
    }

    static var today: Pick? {
        guard let d = UserDefaults.standard.data(forKey: pickKey), let p = try? JSONDecoder().decode(Pick.self, from: d),
              p.day == BodyMath.dayKey(Date()) else { return nil }
        return p
    }

    struct Candidate { var id: String; var text: String; var source: String; var linkId: UUID?; var noteId: UUID? }

    /// Everything you've highlighted, as stable ids.
    static func pool(ctx: ModelContext) -> [Candidate] {
        var out: [Candidate] = []
        for l in (try? ctx.fetch(FetchDescriptor<SavedLink>())) ?? [] {
            for h in ReaderStore.highlights(l.id) where h.text.count >= 20 {
                out.append(Candidate(id: "hl:" + h.id.uuidString, text: h.text, source: l.title.isEmpty ? l.siteName : l.title, linkId: l.id))
            }
        }
        var notes = FetchDescriptor<Note>(predicate: #Predicate { !$0.isTemplate && !$0.isLocked })
        notes.propertiesToFetch = [\.id, \.title, \.blocks]
        for n in (try? ctx.fetch(notes)) ?? [] {
            for b in n.blocks where b.kind == .quote && b.text.count >= 20 {
                out.append(Candidate(id: "q:" + b.id.uuidString, text: b.text, source: n.title.isEmpty ? "Your notes" : n.title, noteId: n.id))
            }
        }
        return out
    }

    /// Today's pick: the most overdue one you've seen before, or a new one, the same all day.
    @discardableResult
    static func choose(ctx: ModelContext) -> Pick? {
        if let t = today { return t }
        // Nothing to show today was already worked out: don't read every note again each time Today appears
        // (with hundreds of notes that took most of a tenth of a second on every visit).
        let day = BodyMath.dayKey(Date())
        if UserDefaults.standard.string(forKey: emptyKey) == day { return nil }
        let all = pool(ctx: ctx)
        guard !all.isEmpty else { UserDefaults.standard.set(day, forKey: emptyKey); return nil }
        let r = reviews
        let now = Date().timeIntervalSince1970
        let due = all.filter { (r[$0.id]?.due ?? 0) <= now }
        let seenDue = due.filter { r[$0.id] != nil }.sorted { (r[$0.id]?.due ?? 0) < (r[$1.id]?.due ?? 0) }
        let fresh = due.filter { r[$0.id] == nil }
        let seed = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        // Alternate: review an old one, then meet a new one.
        var pick: Candidate? = seed % 2 == 0 ? seenDue.first : nil
        if pick == nil, !fresh.isEmpty { pick = fresh[seed % fresh.count] }
        guard let c = pick ?? seenDue.first else { return nil }
        let p = Pick(id: c.id, text: c.text, source: c.source, linkId: c.linkId, noteId: c.noteId, day: BodyMath.dayKey(Date()))
        UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: pickKey)
        return p
    }

    enum Answer { case keep, soon, retire }

    static func answer(_ p: Pick, _ a: Answer) {
        var r = reviews
        let day = 86_400.0
        let now = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        switch a {
        case .keep:
            let step = min((r[p.id]?.step ?? -1) + 1, intervals.count - 1)
            r[p.id] = Review(due: now + Double(intervals[step]) * day, step: step)
        case .soon: r[p.id] = Review(due: now + day, step: 0)
        case .retire: r[p.id] = Review(due: Date.distantFuture.timeIntervalSince1970, step: intervals.count)
        }
        reviews = r
        Haptics.tap()
    }
}

/// Today → "Worth remembering": one highlight, three answers.
struct DailyHighlightCard: View {
    @Environment(\.modelContext) private var ctx
    @State private var pick: DailyHighlight.Pick? = DailyHighlight.today
    @State private var answered = false

    var body: some View {
        VStack(spacing: 0) {
            if let p = pick, !answered {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Worth remembering", systemImage: "quote.opening").font(.caption.weight(.semibold)).foregroundStyle(.purple)
                    Text("“\(p.text.prefix(400))”").font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.ink)
                    NavigationLink { LazyView(HighlightSourceView(pick: p)) } label: {
                        Text("— \(p.source)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    HStack {
                        Button("Keep it coming") { DailyHighlight.answer(p, .keep); withAnimation { answered = true } }
                            .buttonStyle(.borderedProminent).tint(.purple)
                        Button("Again soon") { DailyHighlight.answer(p, .soon); withAnimation { answered = true } }.buttonStyle(.bordered)
                        Spacer()
                        Menu {
                            Button("Done with this one", systemImage: "checkmark") { DailyHighlight.answer(p, .retire); withAnimation { answered = true } }
                        } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                        .accessibilityLabel("More")
                    }
                    .font(DS.Font.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DS.Space.m)
                .background { PremiumSurface(tint: .purple) }
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task { if pick == nil { pick = DailyHighlight.choose(ctx: ctx) } }
    }
}

/// Where a highlight came from: the article in the reader, or the note.
private struct HighlightSourceView: View {
    let pick: DailyHighlight.Pick
    @Environment(\.modelContext) private var ctx
    var body: some View {
        if let id = pick.linkId, let l = (try? ctx.fetch(FetchDescriptor<SavedLink>(predicate: #Predicate { $0.id == id })))?.first {
            ReaderView(link: l)
        } else if let id = pick.noteId, let n = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })))?.first {
            NoteOrCanvas(note: n)
        } else {
            ContentUnavailableView("It's been moved or deleted", systemImage: "questionmark.folder")
        }
    }
}
