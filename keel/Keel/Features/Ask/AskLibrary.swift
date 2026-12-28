import EventKit
import FoundationModels
import SwiftData
import SwiftUI

/// Your things, cut into passages and kept ready to search. Lives in memory only: nothing new is written to disk, and
/// a page you lock or delete is gone from it at the next question. Locked pages are never read.
actor AskLibrary {
    static let shared = AskLibrary()

    private var cache: [String: (stamp: String, passages: [AskPassage])] = [:]

    enum Scope: String, CaseIterable, Identifiable, Sendable {
        case everything, notes, mail
        var id: String { rawValue }
        var title: String { switch self { case .everything: "Everything"; case .notes: "Notes & meetings"; case .mail: "Email" } }
        var kinds: Set<AskKind> {
            switch self { case .everything: Set(AskKind.allCases).subtracting([.web]); case .notes: [.note, .meeting]; case .mail: [.mail] }
        }
    }

    /// Everything in scope, brought up to date: only what changed since last time is cut again.
    func passages(_ container: ModelContainer, scope: Scope, events: [AskDoc]) -> [AskPassage] {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        var out: [AskPassage] = [], live = Set<String>()
        func take(_ key: String, _ stamp: String, _ make: () -> AskDoc) {
            live.insert(key)
            if let c = cache[key], c.stamp == stamp { out += c.passages; return }
            let p = AskPassage.cut(make())
            cache[key] = (stamp, p); out += p
        }
        let kinds = scope.kinds
        if kinds.contains(.note) { notes(ctx, take) }
        if kinds.contains(.mail) { mail(ctx, take) }
        if kinds.contains(.task) { tasks(ctx, take) }
        if kinds.contains(.event) { for e in events { take(e.key, "\(e.date.timeIntervalSince1970)|\(e.title)|\(e.text)") { e } } }
        for (k, _) in cache where !live.contains(k) {
            if let kind = AskKind(rawValue: String(k.prefix { $0 != ":" })), kinds.contains(kind) { cache[k] = nil }
        }
        return out
    }

    private typealias Take = (String, String, () -> AskDoc) -> Void

    private func notes(_ ctx: ModelContext, _ take: Take) {
        let all = (try? ctx.fetch(FetchDescriptor<Note>())) ?? []
        var ad = FetchDescriptor<NoteAttachment>(predicate: #Predicate { $0.recognizedText != "" })
        ad.propertiesToFetch = [\.noteId, \.recognizedText]                   // the words in scans and PDFs, not the pictures
        let scans = Dictionary(grouping: (try? ctx.fetch(ad)) ?? [], by: \.noteId)
        var fields: [String: String] = [:]
        for n in all where n.isDatabase { for p in n.schema { fields["\(p.id)"] = p.name } }
        for n in all where !n.isLocked && !n.isTemplate {
            let read = scans[n.id] ?? []
            let meeting = n.linkedEventId != nil || n.blocks.contains { $0.kind == .toggle && $0.text == "Transcript" }
            let kind: AskKind = meeting ? .meeting : .note
            take("\(kind.rawValue):\(n.id.uuidString)", "\(n.updatedAt.timeIntervalSince1970)|\(read.reduce(0) { $0 + $1.recognizedText.count })") {
                var t = n.props.compactMap { k, v in v.isEmpty ? nil : fields[k].map { "\($0): \(v)" } }.sorted().joined(separator: "\n")
                t += (t.isEmpty ? "" : "\n") + n.plainText
                for r in read { t += "\n" + r.recognizedText }
                return AskDoc(kind: kind, id: n.id.uuidString, title: n.title, date: meeting ? n.createdAt : n.updatedAt, text: String(t.prefix(250_000)))
            }
        }
    }

    private func mail(_ ctx: ModelContext, _ take: Take) {
        var d = FetchDescriptor<EmailMessage>(sortBy: [SortDescriptor(\.receivedAt, order: .reverse)])
        d.fetchLimit = 1_500
        d.propertiesToFetch = [\.id, \.from, \.fromName, \.subject, \.snippet, \.bodyPlain, \.receivedAt, \.category]
        for e in (try? ctx.fetch(d)) ?? [] {
            take("mail:\(e.id)", "\(e.category?.rawValue ?? "")|\(e.bodyPlain.count)") {
                let body = GmailProvider.stripQuotedReply(e.bodyPlain)
                let bulk = e.category == .promotions || e.category == .newsletters
                return AskDoc(kind: .mail, id: e.id, title: e.subject, date: e.receivedAt, who: "from \(e.fromName.isEmpty ? e.from : e.fromName)",
                              text: String((body.isEmpty ? e.snippet : body).prefix(8_000)), weight: bulk ? 0.6 : 1)
            }
        }
    }

    private func tasks(_ ctx: ModelContext, _ take: Take) {
        let since = Date().addingTimeInterval(-90 * 86_400)
        let all = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone || $0.updatedAt > since }))) ?? []
        for t in all {
            take("task:\(t.id.uuidString)", "\(t.updatedAt.timeIntervalSince1970)|\(t.isDone)|\(t.dueDate?.timeIntervalSince1970 ?? 0)") {
                var s: [String] = [t.isDone ? "Done" + (t.completedAt.map { " " + $0.formatted(date: .long, time: .omitted) } ?? "") : "Not done yet"]
                if let due = t.dueDate { s.append("Due \(due.formatted(date: .complete, time: t.hasDueTime ? .shortened : .omitted))") }
                if let place = t.locationName { s.append("Place: \(place)") }
                s.append("List: \(t.listName)")
                return AskDoc(kind: .task, id: t.id.uuidString, title: t.title, date: t.dueDate ?? t.createdAt, text: s.joined(separator: ". ") + "\n" + t.notes)
            }
        }
        for c in (try? ctx.fetch(FetchDescriptor<Commitment>())) ?? [] where c.status == .open {
            take("promise:\(c.id)", "\(c.dueDate?.timeIntervalSince1970 ?? 0)") {
                AskDoc(kind: .promise, id: c.id, title: c.promise, date: c.sentAt, who: "to \(c.displayName)",
                       text: "You wrote: \(c.quote)" + (c.dueDate.map { "\nDue \($0.formatted(date: .complete, time: .omitted))" } ?? ""))
            }
        }
    }

    private var vectors: [String: [Float]] = [:]

    /// The search itself, off the screen's thread.
    func find(_ question: String, after previous: String?, scope: Scope, container: ModelContainer, events: [AskDoc], near: Set<String>)
        -> (query: AskQuery, hits: [AskHit], loose: Bool) {
        let all = passages(container, scope: scope, events: events)
        if vectors.count > 4_000 { vectors = [:] }
        let r = AskRank.find(question, after: previous, in: all, near: near) { t in
            if let v = self.vectors[t] { return v }
            let v = BrainIndex.embed(t)
            self.vectors[t] = v
            return v
        }
        return r
    }
}

/// One place that answers questions about your things: the Ask screens, Siri and the Captain all come here.
@MainActor
enum AskKeel {
    /// Apple Intelligence on this device, one fresh session per question so nothing carries over.
    static var onDevice: AskEngine.Model? {
        guard AIRouter.shared.onDeviceAvailable else { return nil }
        return { rules, prompt in try? await LanguageModelSession(instructions: rules).respond(to: prompt).content }
    }
    /// The AI you connected, for when you ask for it. Never in Private mode.
    static var connected: (name: String, model: AskEngine.Model)? {
        guard AIRouter.shared.cloudEnabled else { return nil }
        let name = DirectAI.isConfigured ? (DirectAI.provider == .openrouter ? "OpenRouter" : DirectAI.provider.name) : "Claude"
        return (name, { rules, prompt in try? await AIRouter.shared.cloud.answer(rules + "\n\n" + prompt) })
    }

    static func hits(_ question: String, after previous: String? = nil, scope: AskLibrary.Scope) async -> (query: AskQuery, hits: [AskHit], loose: Bool) {
        let container = KeelStore.container
        BrainIndex.shared.refresh(ctx: container.mainContext)
        let near = Set(BrainIndex.shared.search(question, limit: 10, minScore: 0.45).flatMap { h in
            h.kind == "note" ? ["note:\(h.id)", "meeting:\(h.id)"] : ["\(h.kind):\(h.id)"]
        })
        let events = scope == .everything ? calendar() : []
        return await AskLibrary.shared.find(question, after: previous, scope: scope, container: container, events: events, near: near)
    }

    static func answer(_ question: String, history: [(q: String, a: String)] = [], scope: AskLibrary.Scope) async -> AskAnswer {
        let (q, hits, loose) = await hits(question, after: history.last?.q, scope: scope)
        if q.isList { return AskEngine.list(hits.map(\.passage)) }
        // Loose matches need a model to judge them; without one, only strong matches are worth quoting.
        if loose, onDevice == nil { return AskAnswer(text: AskEngine.notFound, status: .nothing, sources: hits.map(\.passage)) }
        return await AskEngine.answer(question, from: hits.map(\.passage), history: q.isFollowUp ? history : [], model: onDevice)
    }

    /// The same sources, read by the AI you connected instead, and checked the same way.
    static func again(_ question: String, _ a: AskAnswer, history: [(q: String, a: String)]) async -> AskAnswer? {
        guard let c = connected else { return nil }
        let r = await AskEngine.answer(question, from: a.sources, history: history, budget: 40_000, model: c.model)
        return r.status == .quotes ? nil : r
    }

    private static func calendar() -> [AskDoc] {
        CalendarService.shared.events(from: Date().addingTimeInterval(-90 * 86_400), to: Date().addingTimeInterval(120 * 86_400)).prefix(1_500).map { e in
            let start = e.startDate ?? Date()
            var t = e.isAllDay ? "\(start.formatted(date: .complete, time: .omitted)), all day"
                : "\(start.formatted(date: .complete, time: .shortened)) to \((e.endDate ?? start).formatted(date: .omitted, time: .shortened))"
            if let l = e.location, !l.isEmpty { t += " at \(l)" }
            let who = (e.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name).prefix(8).joined(separator: ", ")
            if let n = e.notes, !n.isEmpty { t += "\n" + n.prefix(2_000) }
            // Repeats share an identifier, so the start time is part of it.
            return AskDoc(kind: .event, id: "\(e.eventIdentifier ?? "")@\(Int(start.timeIntervalSince1970))", title: e.title ?? "", date: start,
                          who: who.isEmpty ? "" : "with \(who)", text: t)
        }
    }
}
