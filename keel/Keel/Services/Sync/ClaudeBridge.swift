import Foundation
import CryptoKit
import SwiftData
import EventKit
import UIKit
import UserNotifications

/// Keeps the Keel backend's Claude connector (MCP) in step with the phone:
/// uploads a small snapshot after each sync and applies actions Claude queued.
/// This is how Claude (and Claude Duet, once it supports custom connectors) works with Keel.
@MainActor
enum ClaudeBridge {
    private static var base: URL? { KeelServer.baseURL }

    private static func request(_ path: String, method: String, body: Data? = nil) -> URLRequest? {
        guard let base, let token = KeychainStore.read("keel.session") else { return nil }
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        return r
    }

    // MARK: Staying in step with Claude
    //
    // On opening Keel, every five minutes while it's open, and as you leave: do what Claude asked for, then send a
    // fresh copy if anything changed. It used to wait for the whole-library jobs, which could be hours.

    nonisolated static let sentKey = "sync.claude.sent"            // when the last copy went ("sync." stays on this device)
    private static let doneKey = "sync.claude.done"
    private static var lastRefresh = Date.distantPast
    private static var loop: Task<Void, Never>?
    private static var line: Task<Bool, Never>?
    private static var lastDigest = "", lastSent = Date.distantPast
    private static var noteText: [UUID: (at: Date, text: String)] = [:]

    /// Keel came on screen.
    static func opened(ctx: ModelContext) {
        guard !KeelRuntime.isDemo else { return }
        loop?.cancel()
        loop = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))              // what you can see comes first
            while !Task.isCancelled {
                await refresh(ctx: ctx)
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    /// You're leaving, maybe for the Claude app: send now, in the time iPhone gives an app as it leaves.
    static func left(ctx: ModelContext) {
        guard !KeelRuntime.isDemo else { return }
        loop?.cancel(); loop = nil
        noteText = [:]                                          // off screen: read every page again
        final class Token: @unchecked Sendable { var id: UIBackgroundTaskIdentifier = .invalid }
        let token = Token()
        token.id = UIApplication.shared.beginBackgroundTask(withName: "keel.claude") {
            UIApplication.shared.endBackgroundTask(token.id); token.id = .invalid
        }
        Task { @MainActor in
            await uploadSnapshot(ctx: ctx)
            if token.id != .invalid { UIApplication.shared.endBackgroundTask(token.id); token.id = .invalid }
        }
    }

    /// At most once a minute, however many places ask.
    static func refresh(ctx: ModelContext) async {
        guard Date().timeIntervalSince(lastRefresh) > 60 else { return }
        lastRefresh = Date()
        await applyQueuedActions(ctx: ctx)
        await uploadSnapshot(ctx: ctx)
    }

    /// Sends a copy of your day, one at a time and in order, so an older copy never lands on top of a newer one.
    /// Skipped when nothing changed in the last hour, unless `force`. Returns whether Claude's copy is up to date.
    @discardableResult
    static func uploadSnapshot(ctx: ModelContext, force: Bool = false) async -> Bool {
        let before = line
        let mine = Task { @MainActor in
            _ = await before?.value
            return await send(ctx: ctx, force: force)
        }
        line = mine
        return await mine.value
    }

    private struct Copy: @unchecked Sendable { let value: [String: Any] }

    /// Lets the screen draw between the parts while you're using Keel.
    private static func pause() async {
        if UIApplication.shared.applicationState == .active { try? await Task.sleep(for: .milliseconds(40)) } else { await Task.yield() }
    }

    /// A page's text is worked out again only when the page changed.
    private static func text(of n: Note) -> String {
        if let had = noteText[n.id], had.at == n.updatedAt { return had.text }
        let t = String(n.plainText.prefix(2_500))
        noteText[n.id] = (at: n.updatedAt, text: t)
        return t
    }

    private static func send(ctx: ModelContext, force: Bool) async -> Bool {
        guard !AIRouter.shared.privateMode, KeychainStore.read("keel.session") != nil else { return false }   // private mode: nothing leaves the phone
        await pause()
        let pages = await noteCopies(ctx)
        await pause()
        let emails = recentEmails(ctx: ctx)
        await pause()
        let contacts = people(ctx: ctx)
        let calendar = upcomingEvents()
        await pause()
        let tasks = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        let promises = ((try? ctx.fetch(FetchDescriptor<Commitment>())) ?? []).filter { $0.status == .open }
        let energy = EnergyLevel(rawValue: UserDefaults.standard.integer(forKey: "energy")) ?? .medium
        let snapshot: [String: Any] = [
            "today": [
                "nextThing": ADHDCoach.nextThing(tasks: tasks, energy: energy)?.title ?? "",
                "events": CalendarService.shared.todaysEvents().map { "\($0.startDate.formatted(date: .omitted, time: .shortened)) \($0.title ?? "")" },
            ] as [String: Any],
            "tasks": tasks.prefix(200).map { t in [
                "title": t.title, "list": t.listName, "due": t.dueDate?.ISO8601Format() ?? "",
                "energy": t.energy.label, "steps": t.microSteps.map(\.text),
            ] as [String: Any] },
            "promises": promises.prefix(100).map { [
                "promise": $0.promise, "to": $0.displayName, "quote": $0.quote,
                "due": $0.dueDate?.ISO8601Format() ?? "", "overdue": $0.isOverdue,
            ] as [String: Any] },
            "notes": pages,
            "calendar": calendar,
            "emails": emails,
            "body": bodySummary(),
            "meds": medsToday(ctx: ctx),
            "people": contacts,
            "top3": top3(),
            "routines": routines(),
            // Tells the server this Keel knows these, and whether you allow them.
            "can": ["delete_tasks": mayDeleteTasks, "add_routine": mayAddRoutines, "delete_routines": mayDeleteRoutines],
        ]
        // Packing a few megabytes happens off the screen's thread.
        let copy = Copy(value: snapshot)
        let packed = await Task.detached(priority: .utility) { () -> (Data, String)? in
            guard let d = try? JSONSerialization.data(withJSONObject: copy.value, options: [.sortedKeys]) else { return nil }
            return (d, digest(d))
        }.value
        guard let packed, !AIRouter.shared.privateMode else { return false }
        if !force, packed.1 == lastDigest, Date().timeIntervalSince(lastSent) < 3600 { return true }
        guard let req = request("snapshot", method: "POST", body: packed.0),
              let (_, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }        // tried again next time
        lastDigest = packed.1
        lastSent = Date()
        UserDefaults.standard.set(lastSent.timeIntervalSince1970, forKey: sentKey)
        return true
    }

    nonisolated static func digest(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    private static func noteCopies(_ ctx: ModelContext) async -> [[String: Any]] {
        var d = FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        d.fetchLimit = 1_000
        let all = (try? ctx.fetch(d)) ?? []
        var out: [[String: Any]] = [], keep = Set<UUID>(), fresh = 0
        for n in all where out.count < 800 {
            if n.isDeleted || n.modelContext == nil { continue }        // deleted during a pause
            if n.isLocked || n.isTemplate { continue }
            if noteText[n.id]?.at != n.updatedAt { fresh += 1 }
            out.append(["title": n.title, "folder": n.folder ?? "", "text": text(of: n)])
            keep.insert(n.id)
            if fresh >= 25 { fresh = 0; await pause() }                 // a big library never holds up the screen
        }
        noteText = noteText.filter { keep.contains($0.key) }
        return out
    }

    /// The server's queue can be read twice within a minute. Each request from Claude is done once.
    nonisolated static func unseen(_ actions: [[String: Any]], done: [String]) -> (todo: [[String: Any]], done: [String]) {
        var seen = done, todo: [[String: Any]] = []
        for a in actions {
            guard a["at"] != nil, let d = try? JSONSerialization.data(withJSONObject: a, options: [.sortedKeys]) else { todo.append(a); continue }
            let id = digest(d)
            if !seen.contains(id) { seen.append(id); todo.append(a) }
        }
        return (todo: todo, done: Array(seen.suffix(300)))
    }

    // MARK: What Claude may change (Settings → Use Keel in Claude)

    nonisolated static let deleteKey = "claude.may.deleteTasks", routineKey = "claude.may.addRoutines", deleteRoutineKey = "claude.may.deleteRoutines"
    static var mayDeleteTasks: Bool { UserDefaults.standard.object(forKey: deleteKey) as? Bool ?? true }
    static var mayAddRoutines: Bool { UserDefaults.standard.object(forKey: routineKey) as? Bool ?? true }

    static var mayDeleteRoutines: Bool { UserDefaults.standard.object(forKey: deleteRoutineKey) as? Bool ?? true }

    private static func routines() -> [[String: Any]] {
        let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        return RoutineStore.all.prefix(60).map { r in [
            "id": r.id.uuidString, "name": r.name,
            "start": r.startMinute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) } ?? "",
            "days": (r.days ?? []).filter { (1...7).contains($0) }.map { names[$0 - 1] },
            "steps": r.steps.map { ["title": $0.title, "minutes": $0.minutes] as [String: Any] },
        ] as [String: Any] }
    }

    /// Exactly this title in exactly this list. Never a near match: a delete has to be the one you agreed to.
    static func isMatch(title: String, list: String, asked: [(title: String, list: String)]) -> Bool {
        asked.contains { $0.title == title && $0.list == list }
    }

    /// Into Recently deleted (30 days), with one Undo and one alert for the lot.
    private static func deleteTasks(_ args: [String: Any], ctx: ModelContext) {
        guard mayDeleteTasks else { return }
        let asked: [(title: String, list: String)] = (args["tasks"] as? [[String: Any]] ?? []).compactMap { d in
            guard let t = d["title"] as? String, let l = d["list"] as? String, !t.isEmpty else { return nil }
            return (title: t, list: l)
        }
        let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        let gone = open.filter { isMatch(title: $0.title, list: $0.listName, asked: asked) }
        guard !gone.isEmpty else { return }
        let kept = gone.map { TaskTrash.keep($0) }
        TaskActions.deleteForever(gone, ctx: ctx)           // out of Tasks, Reminders and the calendar; the copies stay in Recently deleted
        let n = kept.count == 1 ? "1 task" : "\(kept.count) tasks"
        UndoCenter.shared.offer("Claude deleted \(n)", seconds: 8, undo: { for k in kept { TaskTrash.restore(k, ctx: ctx) } })
        notify("Claude deleted \(n)", "They're in Tasks → ⋯ → Recently deleted for 30 days.", link: "com.keel.app://tasks")
    }

    /// The routines you agreed to, by id. They wait in Routines → Recently deleted for 30 days; linked lists keep their tasks.
    private static func deleteRoutines(_ args: [String: Any]) {
        guard mayDeleteRoutines else { return }
        let ids = Set((args["routines"] as? [[String: Any]] ?? []).compactMap { d in (d["id"] as? String).flatMap { UUID(uuidString: $0) } })
        let before = RoutineStore.all
        let gone = before.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        RoutineStore.all = before.filter { !ids.contains($0.id) }
        let n = gone.count == 1 ? "“\(gone[0].name)”" : "\(gone.count) routines"
        UndoCenter.shared.offer("Claude deleted \(n)", seconds: 8, undo: { for r in gone { RoutineTrash.restore(r) } }, commit: {
            for r in gone where !RoutineStore.all.contains(where: { $0.name == r.name }) { RoutineCalendar.removeBlock(named: r.name) }
        })
        notify("Claude deleted \(n)", "You can put routines back for 30 days: Routines → Recently deleted.", link: "com.keel.app://today")
    }

    private static func addRoutine(_ args: [String: Any]) {
        guard mayAddRoutines, let name = args["name"] as? String, !name.isEmpty else { return }
        let steps = (args["steps"] as? [[String: Any]] ?? []).compactMap { d -> Routine.Step? in
            guard let t = d["title"] as? String, !t.isEmpty else { return nil }
            return Routine.Step(title: t, minutes: min(120, max(1, d["minutes"] as? Int ?? 5)))
        }
        guard !steps.isEmpty, !RoutineStore.all.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        let draft = ChecklistDraft(title: name, items: steps.map { $0.title }, minutes: steps.map { $0.minutes })
        let days = (args["days"] as? [Int])?.filter { (1...7).contains($0) }
        let start = (args["start"] as? Int).flatMap { (0..<1440).contains($0) ? $0 : nil }
        let r = ChecklistSave.asRoutine(draft, days: days?.isEmpty == false ? days : nil, theme: false, start: start)
        notify("Claude added a routine", "\(r.name), \(steps.count) \(steps.count == 1 ? "step" : "steps").", link: "com.keel.app://today")
    }

    // MARK: Extra context for the connector (read-only copies; nothing here can change your data)

    private static func upcomingEvents() -> [[String: Any]] {
        let now = Date()
        return CalendarService.shared.events(from: Calendar.current.startOfDay(for: now), to: now.addingTimeInterval(7 * 86_400)).prefix(150).map { e in [
            "title": e.title ?? "", "start": e.startDate.ISO8601Format(), "end": e.endDate.ISO8601Format(), "allDay": e.isAllDay,
            "location": e.location ?? "", "calendar": e.calendar?.title ?? "",
            "with": (e.attendees ?? []).filter { !$0.isCurrentUser }.map { $0.name ?? $0.url.absoluteString.replacingOccurrences(of: "mailto:", with: "") },
        ] as [String: Any] }
    }

    private static func recentEmails(ctx: ModelContext) -> [[String: Any]] {
        var d = FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isArchived }, sortBy: [SortDescriptor(\.receivedAt, order: .reverse)])
        d.fetchLimit = 150
        return ((try? ctx.fetch(d)) ?? []).map { m in [
            "id": m.id, "from": m.fromName.isEmpty ? m.from : "\(m.fromName) <\(m.from)>", "subject": m.subject,
            "summary": m.aiSummary ?? String(m.snippet.prefix(300)), "received": m.receivedAt.ISO8601Format(),
            "unread": !m.isRead, "category": m.category.map { "\($0)" } ?? "", "priority": (m.priorityScore * 100).rounded() / 100,
        ] as [String: Any] }
    }

    private static func bodySummary() -> [String: Any] {
        guard let b = BodyScores.today() else { return [:] }
        return ["recovery_tide": b.tide.map { $0 as Any } ?? NSNull(), "effort_swell": b.swell, "sleep_anchor": b.anchor.map { $0 as Any } ?? NSNull(),
                "advice": BodyEngine.advice(b.tide)]
    }

    private static func medsToday(ctx: ModelContext) -> [[String: Any]] {
        let meds = ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive)
        let doses = RecentData.doses(ctx)                 // today's; the whole log isn't needed
        return meds.map { m in [
            "name": m.name, "dose": m.dose,
            "times": m.times.sorted().map { slot in [
                "time": MedEngine.timeLabel(slot),
                "taken": MedEngine.taken(m, slot: slot, doses: doses).map { $0.takenAt.formatted(date: .omitted, time: .shortened) } ?? "not yet",
            ] },
            "pillsLeft": m.pillsLeft.map { $0 as Any } ?? NSNull(),
        ] as [String: Any] }
    }

    private static func people(ctx: ModelContext) -> [[String: Any]] {
        ((try? ctx.fetch(FetchDescriptor<Person>())) ?? []).prefix(300).map { p in [
            "name": p.name, "email": p.email, "hasPhone": !p.phone.isEmpty,
            "lastInTouch": p.lastContact?.ISO8601Format() ?? "", "dueToReachOut": p.isDue,
        ] as [String: Any] }
    }

    private static func top3() -> [String: Any] {
        guard let t = Kit.load(KitTop3.key, as: KitTop3Day.self).first(where: { $0.day == Kit.dayKey() }) else { return [:] }
        return ["items": t.items, "done": t.done]
    }

    static func applyQueuedActions(ctx: ModelContext) async {
        guard let req = request("actions", method: "GET"),
              let (data, _) = try? await URLSession.shared.data(for: req),
              let all = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !all.isEmpty else { return }
        let fresh = unseen(all, done: UserDefaults.standard.stringArray(forKey: doneKey) ?? [])
        UserDefaults.standard.set(fresh.done, forKey: doneKey)
        let actions = fresh.todo
        for a in actions {
            let args = a["args"] as? [String: Any] ?? [:]
            switch a["type"] as? String {
            case "add_task":
                // The server's queue can be read twice within a minute; never add the same task twice.
                let title = args["title"] as? String ?? "From Claude"
                let existing = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone && $0.title == title }))) ?? []
                guard existing.isEmpty else { continue }
                let t = TaskItem(title: args["title"] as? String ?? "From Claude",
                                 dueDate: (args["due"] as? String).flatMap { LocalDay.moment($0) })
                t.listName = args["list"] as? String ?? "Inbox"
                ctx.insert(t)
                try? CalendarService.shared.push(t)
            case "complete_task":
                let q = (args["title"] as? String ?? "").lowercased()
                let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
                if let t = open.first(where: { $0.title.lowercased() == q }) ?? open.first(where: { $0.title.lowercased().contains(q) && !q.isEmpty }) {
                    TaskActions.setDone(t, true)
                }
            case "delete_tasks": deleteTasks(args, ctx: ctx)
            case "add_routine": addRoutine(args)
            case "delete_routines": deleteRoutines(args)
            case "create_note":
                let title = args["title"] as? String ?? "From Claude"
                let text = args["text"] as? String ?? ""
                let existing = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.title == title }))) ?? []
                guard !existing.contains(where: { $0.plainText == text }) else { continue }
                ctx.insert(Note(title: title, blocks: SmartPaste.blocks(from: text)))
            case "append_to_note":
                let title = (args["title"] as? String ?? "").lowercased()
                let text = args["text"] as? String ?? ""
                let all = ((try? ctx.fetch(FetchDescriptor<Note>())) ?? []).filter { !$0.isLocked && !$0.isTemplate }
                if let n = all.first(where: { $0.title.lowercased() == title }) ?? all.first(where: { $0.title.lowercased().contains(title) && !title.isEmpty }),
                   !n.plainText.hasSuffix(text) {
                    n.blocks += SmartPaste.blocks(from: text); n.updatedAt = Date()
                }
            case "draft_email":
                // Never sent automatically: it waits as a draft you open, check and send.
                var drafts = UserDefaults.standard.array(forKey: "claude.drafts") as? [[String: String]] ?? []
                drafts.append(["to": args["to"] as? String ?? "", "subject": args["subject"] as? String ?? "", "body": args["body"] as? String ?? ""])
                UserDefaults.standard.set(Array(drafts.suffix(20)), forKey: "claude.drafts")
                notify("Claude drafted an email", "To \(args["to"] as? String ?? "someone"): \(args["subject"] as? String ?? ""). Open Keel to check and send it.")
            case "draft_text":
                var texts = UserDefaults.standard.array(forKey: "claude.texts") as? [[String: String]] ?? []
                texts.append(["to": args["to"] as? String ?? "", "body": args["message"] as? String ?? ""])
                UserDefaults.standard.set(Array(texts.suffix(20)), forKey: "claude.texts")
                notify("Claude drafted a text", "To \(args["to"] as? String ?? "someone"). Open Keel to check and send it.")
            case "add_event":
                guard let title = args["title"] as? String,
                      let start = (args["start"] as? String).flatMap({ LocalDay.moment($0) }) else { continue }
                let minutes = args["minutes"] as? Int ?? 60
                let store = CalendarService.shared.store
                let dupes = CalendarService.shared.events(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(60)).filter { $0.title == title }
                guard dupes.isEmpty, CalendarService.shared.hasCalendarAccess else { continue }
                let e = EKEvent(eventStore: store)
                e.title = title; e.startDate = start; e.endDate = start.addingTimeInterval(Double(minutes * 60))
                e.calendar = store.defaultCalendarForNewEvents
                try? store.save(e, span: .thisEvent); CalendarService.shared.invalidateEvents()
            case "log_medication":
                let q = (args["name"] as? String ?? "").lowercased()
                let meds = ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive)
                if let m = meds.first(where: { $0.name.lowercased() == q }) ?? meds.first(where: { $0.name.lowercased().contains(q) && !q.isEmpty }) {
                    let doses = (try? ctx.fetch(FetchDescriptor<MedDose>())) ?? []
                    let open = MedLog.openSlots(m, on: Date(), doses: doses)
                    MedLog.log(m, slot: MedLog.bestSlot(open, at: Date()), at: Date(), ctx: ctx)
                }
            case "add_to_top3":
                let thing = args["text"] as? String ?? ""
                var all = Kit.load(KitTop3.key, as: KitTop3Day.self)
                var today = all.first { $0.day == Kit.dayKey() } ?? KitTop3Day(day: Kit.dayKey(), items: ["", "", ""], done: [false, false, false])
                if !thing.isEmpty, !today.items.contains(thing), let i = today.items.firstIndex(where: { $0.isEmpty }) {
                    today.items[i] = thing
                    all.removeAll { $0.day == today.day }; all.append(today)
                    Kit.save(Array(all.suffix(120)), KitTop3.key)
                }
            case "log_drink":
                if let p = Drinks.presets.first(where: { $0.kind == (args["kind"] as? String ?? "water") }) { Drinks.add(p) }
            case "save_idea":
                let idea = args["text"] as? String ?? ""
                let ideas = Kit.load(KitIdeaVaultView.key, as: KitIdea.self)
                if !idea.isEmpty, !ideas.contains(where: { $0.text == idea }) { Kit.save([KitIdea(text: idea)] + ideas, KitIdeaVaultView.key) }
            case "start_focus":
                // Never start blocking apps silently — ask the user with a notification instead.
                UserDefaults.standard.set(args["minutes"] as? Int ?? 25, forKey: "claude.suggestedFocus")
            default: break
            }
        }
        // Claude sees the result straight away.
        if !actions.isEmpty { try? ctx.save(); await uploadSnapshot(ctx: ctx) }
    }

    private static func notify(_ title: String, _ body: String, link: String = "com.keel.app://claude-drafts") {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        c.userInfo = ["deeplink": link]
        UNUserNotificationCenter.current().addKeel(UNNotificationRequest(identifier: "claude.draft.\(UUID().uuidString)", content: c, trigger: nil))
    }

    /// Opens the next draft Claude left (email first, then texts). Called when Keel comes to the front.
    static func openPendingDrafts() {
        let d = UserDefaults.standard
        if var drafts = d.array(forKey: "claude.drafts") as? [[String: String]], !drafts.isEmpty {
            let x = drafts.removeFirst(); d.set(drafts, forKey: "claude.drafts")
            MailRouter.shared.pending = ComposeDraft(to: x["to"] ?? "", subject: x["subject"] ?? "", body: x["body"] ?? "")
            return
        }
        if var texts = d.array(forKey: "claude.texts") as? [[String: String]], !texts.isEmpty {
            let x = texts.removeFirst(); d.set(texts, forKey: "claude.texts")
            let to = x["to"] ?? ""
            let people = (try? KeelStore.container.mainContext.fetch(FetchDescriptor<Person>())) ?? []
            if let p = people.first(where: { $0.name.caseInsensitiveCompare(to) == .orderedSame || $0.email.caseInsensitiveCompare(to) == .orderedSame }) {
                AppleMessages.compose(person: p, body: x["body"] ?? "")
            } else {
                AppleMessages.compose(TextDraft(recipients: to.isEmpty ? [] : [to], body: x["body"] ?? ""))
            }
        }
    }
}
