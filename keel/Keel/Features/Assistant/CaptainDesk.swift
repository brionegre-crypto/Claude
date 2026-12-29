import EventKit
import Foundation
import SwiftData

/// What the Captain knows without asking a model: what's next, what's late, what's on, and moving, finishing or
/// deleting something you name. Keel reads your real lists and does the action itself, so the answer is instant and
/// what it says it did, it did. Anything it doesn't fully understand goes to Apple Intelligence (nil).
@MainActor
final class CaptainDesk {
    struct Reply {
        var text: String
        var tasks: [UUID] = []                    // shown as rows you can tick or open
        var next: [String] = []                   // what you might say next
        var undo: (() -> Void)?
        var open: Screen?
    }
    enum Screen { case overwhelmed, dump, plan, shutdown }

    private enum Verb { case move(CaptainWhen), done, delete }
    private enum Thing {
        case task(TaskItem), event(EKEvent)
        @MainActor var title: String { switch self { case .task(let t): t.title; case .event(let e): e.title ?? "Untitled" } }
        @MainActor var alive: Bool { switch self { case .task(let t): t.modelContext != nil && !t.isDeleted; case .event: true } }
    }

    private let ctx: ModelContext
    private let now: () -> Date
    private let events: (Date, Date) -> [EKEvent]
    /// Without access an empty calendar isn't a clear one, and the Captain says so.
    private let seesCalendar: () -> Bool
    private let book: (String, Date, Int) throws -> () -> Void
    /// The things last talked about, so "make it 6pm" and "the second one" work.
    private var focus: [Thing] = []
    private var waiting: (verb: Verb, choices: [Thing], sure: Bool)?
    private var bulk: (() -> Reply)?
    private var lastUndo: (() -> Void)?

    init(ctx: ModelContext, now: @escaping () -> Date = { Date() }, events: ((Date, Date) -> [EKEvent])? = nil,
         book: ((String, Date, Int) throws -> () -> Void)? = nil) {
        self.book = book ?? CaptainDesk.addEvent
        seesCalendar = events == nil ? { CalendarService.shared.hasCalendarAccess } : { true }
        self.ctx = ctx
        self.now = now
        self.events = events ?? { CalendarService.shared.events(from: $0, to: $1) }
    }

    func forget() { focus = []; waiting = nil; bulk = nil; lastUndo = nil }
    /// Something the model added or changed is what "it" means next.
    func noticed(_ t: TaskItem) { focus = [.task(t)] }

    // MARK: Understanding

    func reply(_ said: String) -> Reply? {
        var q = CaptainText.plain(said)
        for lead in ["hey captain ", "captain ", "hey keel ", "keel ", "ok ", "okay ", "please ", "can you ", "could you ", "will you ", "would you ", "actually ", "please ", "just "] where q.hasPrefix(lead) {
            q = String(q.dropFirst(lead.count))
        }
        for tail in [" please", " for me", " thanks", " thank you", " right now"] where q.hasSuffix(tail) { q = String(q.dropLast(tail.count)) }
        guard !q.isEmpty else { return nil }
        focus.removeAll { !$0.alive }
        if let w = waiting {
            waiting = nil
            if let r = answer(q, w) { return r }
        }
        if let b = bulk {
            bulk = nil
            if CaptainText.match(Self.yes, q) != nil { return b() }
            if CaptainText.match(Self.no, q) != nil { return Reply(text: "Okay, I left everything as it was.") }
        }
        return undoing(q) ?? question(q) ?? action(q, said)
    }

    private func undoing(_ q: String) -> Reply? {
        guard CaptainText.match("undo|undo (that|it|this|the last one)|(change|put) (it|that) back|no undo( that| it)?", q) != nil else { return nil }
        guard let u = lastUndo else { return Reply(text: "There's nothing of mine to undo.") }
        lastUndo = nil
        u()
        return Reply(text: "Undone. It's back the way it was.")
    }

    private func answer(_ q: String, _ w: (verb: Verb, choices: [Thing], sure: Bool)) -> Reply? {
        if CaptainText.match(Self.no, q) != nil { return Reply(text: "Okay, I left everything as it was.") }
        let choices = w.choices.filter(\.alive)
        if w.sure {
            guard CaptainText.match(Self.yes, q) != nil, let c = choices.first else { return nil }
            return perform(w.verb, c, confirmed: true)
        }
        let order = ["first": 0, "1": 0, "one": 0, "1st": 0, "second": 1, "2": 1, "two": 1, "2nd": 1, "third": 2, "3": 2, "three": 2, "3rd": 2, "fourth": 3, "4": 3, "four": 3, "last": choices.count - 1]
        if let m = CaptainText.match("(?:the )?(\\w+)(?: one)?", q), let i = order[m[1]], choices.indices.contains(i) { return perform(w.verb, choices[i]) }
        let hits = Self.best(q, choices.map { ($0, $0.title) })
        return hits.full.count == 1 ? perform(w.verb, hits.full[0]) : nil
    }

    private static let yes = "yes|yep|yeah|sure|do it|ok|okay|yes (please|do it|delete it|that one|move them)|go ahead|thats (it|the one|right)|delete it|move them"
    private static let no = "no|nope|cancel|never ?mind|stop|none( of them)?|neither|dont"
    private static let mineWords = "(?:my |the |our )?"

    private func question(_ q: String) -> Reply? {
        func m(_ p: String) -> [String]? { CaptainText.match(p, q) }
        if m("(what should i|what do i|what can i) (do|work on|tackle|start with|focus on)( next| now| first| today)?|whats next( for me| today)?|what (now|next)|whats (the|my) (one|most important|top) (thing|task)( today| now| right now| to do)?|pick (one|something|one thing|a task)( for me| to do)?|where (do|should) i start") != nil { return nextUp() }
        if m("(whats|what is|anything|is anything|am i|show( me)?|list)( my| whats)? ?(overdue|late|behind)( tasks| on anything)?|what(s| am i| did i)? (overdue|late|behind on|missed?)|overdue( tasks)?|(any|my|what|which) overdue tasks( do i have)?|what tasks are (overdue|late)|(is there |have i forgotten |did i forget )?anything( ive| i have)?( forgotten| missed)?( about)?|what (have i|did i) (forgotten|forget|missed|miss)") != nil { return overdue() }
        if m("(whats|what is|what do i have|when is|whens)( my| the)? first( thing| meeting| event| appointment)? tomorrow( morning)?|what time (do i|does my day) start tomorrow") != nil { return first(tomorrow: true, meeting: q.contains("meeting")) }
        if m("(whats|what is|when is|whens)( my| the)? (first|next) (meeting|event|appointment|thing on my calendar)( today)?") != nil { return first(tomorrow: false, meeting: true) }
        if let r = m("(?:whats|what is|what do i have|do i have anything|anything|what have i got|show me|whats happening|how does)(?: on| due| planned| scheduled| going on| up)?(?: my)?(?: calendar| schedule| agenda| day| plate)?(?: look| look like)?(?: for| on)? ?(today|tonight|tomorrow|this weekend|(?:on |next |this )?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))(?: look| look like| looking like)?") {
            return day(CaptainWhen(r[1] == "tonight" ? "today" : r[1], now: now())?.day)
        }
        if let d = dayAsked(q) { return day(d) }
        if m("whats (left|still left|remaining)( for| to do| on my list)?( today| tonight| for today)?|what do i (still )?have left( to do)?( today)?|whats left before .+") != nil { return left() }
        if let r = m("(?:any |some |give me |what are |show me )?(?:some )?(?:quick wins|quick tasks|easy wins|something quick|small tasks)(?: (?:for|in|under) (\\d{1,3}) ?(?:min|mins|minutes?))?")
            ?? m("(?:i have|ive got|i got)(?: a| an)?(?: free| spare)? (hour|half hour|half an hour|few minutes)(?: free| to spare)?(?: .+)?").map({ [$0[0], $0[1] == "hour" ? "60" : $0[1] == "few minutes" ? "10" : "30"] })
            ?? m("(?:i have|ive got|what can i do (?:in|with)|i only have) (\\d{1,3}) ?(?:min|mins|minutes?)(?: free| to spare| what should i do| what can i do)?") { return quick(Int(r[1]) ?? 15) }
        if m("how did (today|my day|the day|i) go|how did i do( today)?|what did i (get done|do|finish|complete)( today)?|how was my day|hows (my day|today) (going|looking)|how am i doing( today)?") != nil { return wentWell() }
        if m("(plan|sort out|organi[sz]e|lay out|map out)( out)? (my |the |rest of my |the rest of my )?(day|today|afternoon|morning|evening)( out)?|help me plan( my day| today)?|make (me )?a plan( for today)?") != nil { return plan(tomorrow: false) }
        if m("(plan|sort out|organi[sz]e|lay out)( my)? (tomorrow|day tomorrow)|help me plan tomorrow|(set|pick)( my)?( tomorrows)? top (3|three)( for)?( tomorrow)?") != nil { return plan(tomorrow: true) }
        if m("(did|have) i (take|taken|had|have)( my| the)? (meds?|medication|medicine|medications|pills?|tablets?)( today| yet| this morning)?|(are )?(my )?meds taken") != nil {
            return Reply(text: MedEngine.statusSentence(ctx: ctx))
        }
        if m("(whos|who is|who are|is anyone|is anybody) waiting (on|for) me|who (do i|should i) (need to |have to )?(reply|get back|respond|write back) to|who needs (me|a reply|an answer)|what do i owe( people| anyone)?") != nil { return owed() }
        if m("im (so |really |totally |feeling )?(overwhelmed|stuck|stressed|frozen|swamped|panicking|drowning)( right now| today)?|i feel (so |really )?(overwhelmed|stuck|frozen|stressed)|(this is|its) too much|i (cant|cannot) (start|get started|focus)|i dont know where to start") != nil { return overwhelmed() }
        if m("help me (wind down|relax|get ready for bed|switch off)|wind down|im done for (the day|today)|time to wind down") != nil { return windDown() }
        if m("brain dump( whats on my mind)?|talk out my tasks|i need to (brain dump|get this out of my head)|clear my head") != nil {
            return Reply(text: "Say or type everything on your mind. I'll sort it into tasks, dates and notes, and you check them before anything is saved.", open: .dump)
        }
        if let r = m("what(?:s| does| did| do| is| has)? " + Self.mineWords + "(.+?) (?:want|need|say|said|ask|asking|asked|write|emailed|email)(?: from| of| for)?(?: me)?(?: for)?") { return wrote(r[1]) }
        if let r = m("when(?: is|s| do i (?:have|need) to| should i| am i (?:supposed|meant) to| did i (?:say|plan) (?:id|to))(?: do)? " + Self.mineWords + "(.+?)(?: due| happening| by)?") { return when(r[1]) }
        if let r = m("(?:what|which|show me|show|list|whats)(?: are)?(?: all)?(?: my| the)?(?: open)? ?(?:tasks|to dos|todos|things to do|to do list)?(?: do i have| have i got| are there| are)? ?(?:left )?(?:on|in|for|under|about) (?:my |the )?(.+?)(?: list)?") { return list(r[1]) }
        if let r = m("(?:should i|do i|would you) (?:do|start with|tackle|work on|begin with) (.+?) or (.+?)(?: first| now| next)?")
            ?? m("(?:what(?:s| is) more (?:important|urgent)|which (?:is|one is|comes|one) (?:more important|more urgent|first)) (.+?) or (.+?)") {
            let two = [r[1], r[2]].compactMap { w -> TaskItem? in
                let h = Self.best(w, openThings(events: false).map { ($0, $0.title) }).full
                if h.count == 1, case .task(let t) = h[0] { return t }
                return nil
            }
            guard two.count == 2, two[0].id != two[1].id else { return nil }
            let t = rank(two)[0]
            focus = [.task(t)]
            return Reply(text: "“\(t.title)” first. \(why(t))", tasks: [t.id], next: ["Start a 25 minute focus"])
        }
        if focus.count > 1, m("(which|what)( one| task)?( of (them|those|these))?( is| should i do| do i do| would you do| comes| matters)( the)? ?(most important|first|most urgent|biggest|priority|most)|which one( first)?|(whats|what is) the (most important|most urgent)( one)?") != nil {
            let tasks = focus.compactMap { if case .task(let t) = $0 { t } else { nil } }
            guard let t = rank(tasks).first else { return nil }
            focus = [.task(t)]
            return Reply(text: "“\(t.title)”. \(why(t))", tasks: [t.id], next: ["Start a 25 minute focus", "I finished it", "Move it to tomorrow"])
        }
        return nil
    }

    /// "What've I got on tomorrow", "what's the plan for Thursday": every word but the day is about having plans.
    private func dayAsked(_ q: String) -> Date? {
        var w = q.split(separator: " ").map(String.init)
        guard ["what", "whats", "whatve", "hows", "how", "anything", "am", "is", "do", "show", "tell"].contains(w[0]) else { return nil }
        for n in [3, 2, 1] where w.count > n {
            guard let when = CaptainWhen(w.suffix(n).joined(separator: " ").replacingOccurrences(of: "tonight", with: "today"), now: now()), when.minute == nil, let d = when.day else { continue }
            w.removeLast(n)
            let plans: Set<String> = ["what", "whats", "whatve", "hows", "how", "anything", "am", "is", "are", "do", "does", "show", "tell", "me", "i", "ive", "have", "got", "on", "for", "my", "the", "plan", "plans", "planned", "calendar", "schedule", "agenda",
                                      "day", "happening", "going", "there", "look", "looking", "like", "free", "busy", "to", "scheduled", "up", "coming", "about", "this", "next"]
            return w.allSatisfy(plans.contains) ? d : nil
        }
        return nil
    }

    private func action(_ q: String, _ said: String) -> Reply? {
        func m(_ p: String) -> [String]? { CaptainText.match(p, q) }
        if let r = m("(?:start|begin|set|do)(?: a| an)?(?: (\\d{1,3}) ?(?:min|minute|minutes))? ?(?:focus|focus session|focus timer|deep work)(?: session| timer)?(?: (?:for|of) (\\d{1,3}) ?(?:min|minutes?))?") {
            let n = min(180, max(5, Int(r[1]) ?? Int(r[2]) ?? 25))
            var task: TaskItem?
            if focus.count == 1, case .task(let t) = focus[0], !t.isDone { task = t }
            ctx.insert(ShutdownManager.shared.start(minutes: n, level: .soft, task: task))
            return Reply(text: "Focus is on for \(n) minutes\(task.map { ", on “\($0.title)”" } ?? ""). The inbox is hidden and Keel's alerts are held.")
        }
        if m("i (just )?(took|have taken|had) my (meds?|medication|medicine|pills?|tablets?)( today| this morning)?|(log|mark) my (meds?|medication|medicine|pills?)( as)?( taken)?|ive taken my (meds?|medication|medicine|pills?)") != nil {
            return Reply(text: MedsLogger.logNext(name: "", ctx: ctx))
        }
        if let r = m("(?:move|push|reschedule|shift|bump|postpone) (?:everything|all of it|all my tasks|all tasks|the rest|whats left|everything else|all the rest)(?: left)?(?: from today| today| due today| for today)? (?:to|until|till) (.+)"), let w = CaptainWhen(r[1], now: now()), w.day != nil {
            return moveAll(w)
        }
        // Moving. The last "to", "until" or "for" whose other side is a date splits the two.
        if let r = m("(?:move|push|reschedule|change|shift|bump|make|set|put|postpone|delay|do)(?: back| off| out)? (.+)") {
            let words = r[1].split(separator: " ").map(String.init)
            // The longest date wins: "at 7 tonight" is a time and a day, not something "at 7" moved to "tonight".
            for i in 1..<max(1, words.count) {
                let link = ["to", "until", "till", "for", "on", "by"].contains(words[i])
                guard let when = CaptainWhen(words[(link ? i + 1 : i)...].joined(separator: " "), now: now()) else { continue }
                return act(.move(when), on: words[..<i].joined(separator: " "), strict: ["make", "set", "put", "do"].contains { q.hasPrefix($0 + " ") })
            }
        }
        if let r = m("(?:i |ive |i have |im )?(?:just |already )?(?:finished|completed|done with|finished with)(?: with)? (.+)") ?? m("(?:mark|check|tick|cross) (?:off )?(.+?)(?: as)? (?:done|complete|completed|finished|off)")
            ?? m("(?:complete|finish|check off|tick off|cross off) (.+)") ?? m("(.+) is (?:done|finished)") { return act(.done, on: r[1], strict: false) }
        if let r = m("(?:i |ive |i have )(?:just |already )?(?:did|done|picked up|sent|called|paid|booked|returned|watered|cleaned|bought) (.+)") {
            // "I called Mom": only when it's plainly one of your tasks.
            let hits = Self.best(q.replacingOccurrences(of: "^(i|ive|i have)( just| already)? ", with: "", options: .regularExpression), openThings(events: false).map { ($0, $0.title) })
            let loose = Self.best(r[1], openThings(events: false).map { ($0, $0.title) })
            if let one = hits.full.count == 1 ? hits.full.first : loose.full.count == 1 ? loose.full.first : nil { return perform(.done, one) }
            return nil
        }
        if let r = m("(?:delete|remove|get rid of|drop|cancel|scrap) (.+)") { return act(.delete, on: r[1], strict: false) }
        return event(said) ?? add(q, said)
    }

    /// Puts it on your default calendar and gives back the way to take it off again.
    private static func addEvent(_ title: String, _ start: Date, _ minutes: Int) throws -> () -> Void {
        let store = CalendarService.shared.store, e = EKEvent(eventStore: store)
        e.title = title; e.startDate = start; e.endDate = start.addingTimeInterval(Double(minutes) * 60)
        e.calendar = store.defaultCalendarForNewEvents
        try store.save(e, span: .thisEvent)
        CalendarService.shared.invalidateEvents()
        return { try? CalendarService.shared.delete(e); NextSkip.shared.touch() }
    }

    /// "Book lunch with Sam on Friday at noon", "add a meeting with Priya tomorrow at 3 for 30 minutes". Needs a day and a time.
    private func event(_ said: String) -> Reply? {
        let opts: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let trimmed = said.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        guard !trimmed.contains("\n"), let lead = trimmed.range(of: #"^((please|captain|can you|could you|will you),?\s+)*(book|schedule|set up|create|make|add|put)\s+(an? |in )?(new )?"#, options: opts) else { return nil }
        let verb = CaptainText.plain(String(trimmed[lead]))
        var rest = String(trimmed[lead.upperBound...])
        var minutes = 60
        if let r = rest.range(of: #"\s+for (\d{1,3}) ?(minutes?|mins?|hours?|hrs?)\b"#, options: opts) {
            let t = CaptainText.plain(String(rest[r])), n = Int(t.filter(\.isNumber)) ?? 60
            minutes = t.contains("h") ? n * 60 : n
            rest.removeSubrange(r)
        }
        var onCalendar = false
        if let r = rest.range(of: #"\s+(to|on|in) (my |the )?calendar\b"#, options: opts) { onCalendar = true; rest.removeSubrange(r) }
        let social = CaptainText.plain(rest).split(separator: " ").contains { ["meeting", "appointment", "event", "lunch", "dinner", "breakfast", "coffee", "drinks"].contains($0) }
        guard onCalendar || social || verb.contains("book") || verb.contains("schedule"), (5...720).contains(minutes) else { return nil }
        let words = rest.split(separator: " ").map(String.init)
        guard words.count > 1 else { return nil }
        for i in 1..<words.count {
            guard let w = CaptainWhen(words[i...].joined(separator: " "), now: now()), w.day != nil, w.minute != nil else { continue }
            let title = words[..<i].joined(separator: " "), name = title.prefix(1).uppercased() + title.dropFirst(), start = w.date(from: nil, timed: true, now: now()).date
            guard start > now() else { return Reply(text: "\(CaptainWhen.say(start, timed: true, now: now()).capitalized) has already passed, so I haven't added “\(name)”.") }
            do {
                let undo = try book(name, start, minutes)
                lastUndo = undo
                let clash = events(start, start.addingTimeInterval(Double(minutes) * 60)).first { !$0.isAllDay && $0.title != name }
                return Reply(text: "“\(name)” is on your calendar \(CaptainWhen.say(start, timed: true, now: now())), for \(minutes) minutes." + (clash.map { " It overlaps “\($0.title ?? "another event")” at \(clock($0.startDate))." } ?? ""), undo: undo)
            } catch { return Reply(text: "I couldn't add “\(name)” to your calendar. Check that Keel is allowed to use it, in your device settings under Privacy → Calendars.") }
        }
        return nil
    }

    /// "Add milk to errands", "remind me to call Dana at 5pm and buy milk".
    private func add(_ q: String, _ said: String) -> Reply? {
        guard let lead = CaptainText.match("(add(?: a)?(?: new)? task(?: to)?|add|remind me to|remind me that i need to|dont let me forget to|dont forget to|dont forget|new task|i need to remember to) (.+)", q) else { return nil }
        // Things with their own home go to the model, which has tools for them.
        let other = ["calendar", "event", "meeting", "appointment", "note", "notes", "goal", "habit", "routine", "checklist", "medication", "water", "meal", "breakfast", "calories", "countdown", "steps", "subscription"]
        let words = lead[2].split(separator: " ").map(String.init)
        if !lead[1].hasPrefix("remind"), !lead[1].contains("forget"), !lead[1].contains("task"), words.contains(where: other.contains) { return nil }
        if words.count > 24 || said.contains("\n") || ["it", "that", "this", "these", "those", "them"].contains(words[0]) { return nil }
        // The original words, so names keep their capitals.
        guard let r = said.range(of: #"(add( a)?( new)? task( to)?:?|add|remind me to|remind me that i need to|don['’]?t let me forget to|don['’]?t forget( to)?|new task:?|i need to remember to)\s+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var rest = String(said[r.upperBound...]).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "“”\".!")))
        rest = rest.replacingOccurrences(of: #",?\s+(please|for me|thanks|thank you)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        // "to my errands list"
        let lists = Set(open().map(\.listName) + ["Inbox"])
        var list: String?
        if let t = rest.range(of: #"\s+(to|on|in)\s+(my |the )?([\p{L}\d ]+?)( list)?$"#, options: [.regularExpression, .caseInsensitive]) {
            let name = CaptainText.plain(String(rest[t])).replacingOccurrences(of: "^(to|on|in) (my |the )?| list$", with: "", options: .regularExpression)
            if let l = lists.first(where: { CaptainText.plain($0) == name }) { list = l; rest.removeSubrange(t) }
            else if CaptainText.match("(to|on|in) (my |the )?(to do|todo|task|tasks)?( list)?", CaptainText.plain(String(rest[t]))) != nil { rest.removeSubrange(t) }
        }
        let made = Self.split(rest).map { QuickAdd.create($0.prefix(1).uppercased() + $0.dropFirst(), in: ctx, defaultList: list) }
        guard !made.isEmpty else { return nil }
        try? ctx.save()
        focus = made.map { .task($0) }
        let ids = made.map(\.id)
        let undo = { [ctx] in
            for id in ids {
                guard let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first else { continue }
                TaskAlerts.cancel(t); CalendarService.shared.removeReminder(for: t); ctx.delete(t)
            }
            try? ctx.save()
        }
        lastUndo = undo
        let lines = made.map { t in "“\(t.title)”" + (t.dueDate.map { ", " + CaptainWhen.say($0, timed: t.hasDueTime, now: now()) } ?? "") + (t.recurrence.map { ", " + $0.label.lowercased() } ?? "") + (list.map { ", in \($0)" } ?? "") }
        return Reply(text: made.count == 1 ? "Added \(lines[0])." : "Added:\n" + lines.map { "• \($0)" }.joined(separator: "\n"), tasks: ids,
                     next: made.count == 1 && made[0].dueDate == nil ? ["Make it tomorrow"] : [], undo: undo)
    }

    /// Two jobs in one breath. "Buy milk and eggs" stays one: the second half has to start with something to do.
    static func split(_ s: String) -> [String] {
        let verbs = "(?:remind me to |to )?(?=(?:buy|call|email|text|pay|send|book|get|pick|take|write|clean|wash|order|check|make|finish|schedule|renew|return|water|go|ask|message|ring|cancel|print|fix|drop|submit|review|read|update|reply|prepare|walk|feed|cook|pack|mail|post)\\b)"
        guard let re = try? NSRegularExpression(pattern: ",?\\s+(?:and then|and also|and|then)\\s+" + verbs, options: .caseInsensitive) else { return [s] }
        var out: [String] = [], from = s.startIndex
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            out.append(String(s[from..<r.lowerBound])); from = r.upperBound
        }
        out.append(String(s[from...]))
        let clean = out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // "Go and get…", "call and ask…" is one job.
        return clean.contains { $0.split(separator: " ").count < 2 } ? [s] : clean
    }

    // MARK: Finding what you mean

    private func open() -> [TaskItem] { ((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []) }
    private func openThings(events withEvents: Bool) -> [Thing] {
        open().map { .task($0) } + (withEvents ? events(now().addingTimeInterval(-3600), now().addingTimeInterval(21 * 86_400)).filter { !$0.isAllDay }.map { .event($0) } : [])
    }

    private static let filler: Set<String> = ["task", "tasks", "todo", "thing", "one", "item", "reminder", "list", "my", "the", "a", "an", "to", "of", "for", "with", "off", "about", "event"]
    private static func words(_ s: String) -> [String] { CaptainText.plain(s).split(separator: " ").map(String.init).filter { !filler.contains($0) }.map(AskText.stem) }

    /// The things whose title has every word said, and failing that, the ones with at least half.
    private static func best(_ said: String, _ all: [(Thing, String)]) -> (full: [Thing], some: [Thing]) {
        let w = words(said)
        guard !w.isEmpty else { return ([], []) }
        let exact = all.filter { CaptainText.plain($0.1) == CaptainText.plain(said) }.map(\.0)
        if !exact.isEmpty { return (exact, []) }
        var full: [Thing] = [], some: [(Thing, Double)] = []
        for (t, title) in all {
            let have = Set(words(title))
            let n = w.filter { x in have.contains(x) || x.count > 4 && have.contains { $0.hasPrefix(x) || $0.count > 4 && x.hasPrefix($0) } }.count
            if n == w.count { full.append(t) } else if n > 0, Double(n) / Double(w.count) >= 0.5 { some.append((t, Double(n))) }
        }
        return (full, some.sorted { $0.1 > $1.1 }.prefix(4).map(\.0))
    }

    private func act(_ verb: Verb, on said: String, strict: Bool) -> Reply? {
        let plain = said.trimmingCharacters(in: .whitespaces)
        if ["it", "that", "this", "that one", "this one", "that task", "the task"].contains(plain) {
            guard let f = focus.first else { return Reply(text: "Which task do you mean?") }
            return focus.count == 1 ? perform(verb, f) : choose(verb, focus)
        }
        if ["everything", "all", "them", "all of them", "all tasks", "all my tasks", "both"].contains(plain) { return nil }
        // An appointment or meeting is on the calendar; a "task" never is.
        let calendar = ["meeting", "appointment", "event", "call with", "lunch", "dinner"].contains { plain.contains($0) }
        let taskOnly = plain.hasSuffix(" task") || plain.hasPrefix("task ")
        var isDone = false
        if case .done = verb { isDone = true }
        // What was just talked about comes first ("actually make the call 6pm").
        let recent = Self.best(plain, focus.map { ($0, $0.title) })
        if recent.full.count == 1 { return perform(verb, recent.full[0]) }
        let hits = Self.best(plain, openThings(events: !isDone && !taskOnly).map { ($0, $0.title) })
        var full = hits.full
        if calendar, full.contains(where: { if case .event = $0 { true } else { false } }) { full = full.filter { if case .event = $0 { true } else { false } } }
        // A repeating event's many dates are one thing: the next one.
        full = firstOfEach(full)
        if full.count == 1 { return perform(verb, full[0]) }
        if full.count > 1 { return choose(verb, full) }
        let near = firstOfEach(hits.some)
        if strict && near.isEmpty { return nil }
        if near.isEmpty { return Reply(text: "I can't find an open task\(isDone ? "" : " or event") called “\(plain)”, so I haven't changed anything.", next: ["What's left for today?"]) }
        if near.count == 1 {
            waiting = (verb, near, true)
            return Reply(text: "Do you mean “\(near[0].title)”?", next: ["Yes", "No"])
        }
        return choose(verb, near)
    }

    private func firstOfEach(_ t: [Thing]) -> [Thing] {
        var seen = Set<String>()
        return t.filter { if case .event(let e) = $0 { seen.insert(e.title ?? "").inserted } else { true } }
    }

    private func choose(_ verb: Verb, _ all: [Thing]) -> Reply {
        let c = Array(all.prefix(4))
        waiting = (verb, c, false)
        return Reply(text: "Which one?\n" + c.enumerated().map { "\($0 + 1). \($1.title)\(whenText($1))" }.joined(separator: "\n"),
                     next: ["The first one", "The second one", "Never mind"])
    }
    private func whenText(_ t: Thing) -> String {
        switch t {
        case .task(let t): t.dueDate.map { ", " + CaptainWhen.say($0, timed: t.hasDueTime, now: now()) } ?? ""
        case .event(let e): ", " + CaptainWhen.say(e.startDate, timed: true, now: now()) + " (calendar)"
        }
    }

    // MARK: Doing it

    private func perform(_ verb: Verb, _ thing: Thing, confirmed: Bool = false) -> Reply {
        focus = [thing]
        switch thing {
        case .event(let e): return perform(verb, e, confirmed: confirmed)
        case .task(let t):
            switch verb {
            case .move(let when):
                let before = (t.dueDate, t.alertOffsetMinutes, t.isSomeday, t.scheduledBlockStart != nil)
                let to = when.date(from: t.dueDate, timed: t.hasDueTime, now: now())
                t.isSomeday = false
                t.dueDate = to.date
                if to.timed, before.1 == nil {
                    let alert = UserDefaults.standard.integer(forKey: Prefs.defaultAlert)
                    t.alertOffsetMinutes = alert < 0 ? nil : alert
                }
                if before.3 { CalendarService.shared.removeTimeBlocks(for: t, upcomingOnly: false); t.scheduledBlockStart = nil }
                saved(t)
                let undo = task(t) { t in t.dueDate = before.0; t.alertOffsetMinutes = before.1; t.isSomeday = before.2 }
                return Reply(text: "Moved “\(t.title)” to \(CaptainWhen.say(to.date, timed: to.timed, now: now())).", tasks: [t.id], undo: undo)
            case .done:
                let before = t.dueDate
                let next = TaskActions.setDone(t, true)
                try? ctx.save()
                // A repeating one has already moved on to its next date, so there's nothing to simply untick.
                let undo = next == nil ? task(t) { t in TaskActions.setDone(t, false); t.dueDate = before } : nil
                lastUndo = undo
                return Reply(text: "Done: “\(t.title)”." + (next.map { " It repeats, next on \(CaptainWhen.say($0, timed: t.hasDueTime, now: now()))." } ?? ""),
                             next: ["What should I do next?"], undo: undo)
            case .delete:
                if t.recurrence != nil, !confirmed {
                    waiting = (verb, [thing], true)
                    return Reply(text: "“\(t.title)” repeats. Delete it and every repeat?", next: ["Yes", "No"])
                }
                let title = t.title
                focus = []
                TaskActions.delete(t, ctx: ctx)
                try? ctx.save()
                let kept = TaskTrash.all.last?.id
                let undo = { [ctx] in
                    // Looked up again: the Undo at the bottom of the screen may have brought it back already.
                    if let d = TaskTrash.all.first(where: { $0.id == kept }) { TaskTrash.restore(d, ctx: ctx) }
                }
                lastUndo = undo
                return Reply(text: "Deleted “\(title)”. It stays in Recently deleted for 30 days.", undo: undo)
            }
        }
    }

    private func perform(_ verb: Verb, _ e: EKEvent, confirmed: Bool) -> Reply {
        let name = e.title ?? "Untitled"
        switch verb {
        case .done: return Reply(text: "“\(name)” is on your calendar, so there's nothing to tick off.")
        case .move(let when):
            guard EventDo.canMove(e) else { return Reply(text: "“\(name)” has guests or belongs to a calendar I can't change, so I haven't moved it. Open it in Calendar to move it.") }
            let old = e.startDate ?? now(), to = when.date(from: old, timed: true, now: now()).date
            do {
                try CalendarService.shared.move(e, to: to)
                let undo = { try? CalendarService.shared.move(e, to: old); NextSkip.shared.touch() }
                NextSkip.shared.touch()
                lastUndo = { undo() }
                return Reply(text: "Moved “\(name)” on your calendar to \(CaptainWhen.say(to, timed: true, now: now())).", undo: { undo() })
            } catch { return Reply(text: "I couldn't move “\(name)”. \(error.localizedDescription)") }
        case .delete:
            guard EventDo.canMove(e) else { return Reply(text: "“\(name)” has guests or belongs to a calendar I can't change, so I haven't touched it. Open it in Calendar.") }
            guard confirmed else {
                waiting = (verb, [.event(e)], true)
                return Reply(text: "Delete “\(name)” (\(CaptainWhen.say(e.startDate, timed: !e.isAllDay, now: now()))) from your calendar? That can't be undone.", next: ["Yes", "No"])
            }
            do {
                try CalendarService.shared.delete(e)
                NextSkip.shared.touch()
                focus = []; lastUndo = nil
                return Reply(text: "Deleted “\(name)” from your calendar.")
            } catch { return Reply(text: "I couldn't delete “\(name)”. \(error.localizedDescription)") }
        }
    }

    /// "Push everything to tomorrow": says how many first, then moves today's and older, leaving repeats and times alone.
    private func moveAll(_ when: CaptainWhen) -> Reply {
        let t = due(.distantPast, at(1)).filter { $0.recurrence == nil }
        guard !t.isEmpty else { return Reply(text: "Nothing is left for today, so there's nothing to move.") }
        let ids = t.map(\.id), day = CaptainWhen.say(when.day!, timed: false, now: now())
        bulk = { [weak self] in
            guard let self else { return Reply(text: "") }
            let old = open().filter { ids.contains($0.id) }.map { ($0, $0.dueDate) }
            for (t, d) in old { t.dueDate = when.date(from: d, timed: t.hasDueTime, now: now()).date; saved(t) }
            let undo = { [weak self] in for (t, d) in old where t.modelContext != nil && !t.isDeleted { t.dueDate = d; self?.saved(t) } }
            lastUndo = undo
            return Reply(text: "Moved \(old.count) task\(old.count == 1 ? "" : "s") to \(day).", undo: undo)
        }
        return Reply(text: "Move \(t.count) task\(t.count == 1 ? "" : "s") to \(day)? Repeating ones stay where they are.\n" + t.prefix(6).map(line).joined(separator: "\n") + (t.count > 6 ? "\n…and \(t.count - 6) more." : ""), next: ["Yes", "No"])
    }

    private func saved(_ t: TaskItem) {
        t.updatedAt = Date()
        try? ctx.save()
        try? CalendarService.shared.push(t)
        TaskAlerts.schedule(t)
        NextSkip.shared.touch()
    }
    /// An undo that finds the task again, in case it's gone by then.
    private func task(_ t: TaskItem, _ back: @escaping (TaskItem) -> Void) -> () -> Void {
        let id = t.id
        let undo = { [weak self, ctx] in
            guard let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first else { return }
            back(t)
            self?.saved(t)
        }
        lastUndo = undo
        return undo
    }

    // MARK: Answers from your real lists

    private var today: Date { Calendar.current.startOfDay(for: now()) }
    private var blind: String { seesCalendar() ? "" : "\nI can't see your calendar: allow it in your device settings, under Privacy → Calendars." }
    private func at(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: today) ?? today }
    private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    private func energy() -> EnergyLevel { EnergyLevel(rawValue: UserDefaults.standard.integer(forKey: "energy")) ?? .medium }
    private func ready() -> [TaskItem] {
        let all = open(), ids = Set(all.map(\.id))
        return all.filter { !$0.isSomeday && !$0.isWaitingOn && !($0.blockedById.map(ids.contains) ?? false) }
    }
    private func freeMinutes() -> Int {
        let next = events(now(), at(1)).filter { !$0.isAllDay && $0.startDate > now() }.map(\.startDate!).min()
        return next.map { max(0, Int($0.timeIntervalSince(now()) / 60)) } ?? 120
    }
    private func rank(_ t: [TaskItem]) -> [TaskItem] {
        let free = freeMinutes()
        // A daily evening task isn't what to do at noon.
        let later = now().addingTimeInterval(3 * 3600)
        let scored = t.map { t -> (TaskItem, Double) in
            var s = ADHDCoach.score(t, energy(), free)
            if t.recurrence != nil, t.hasDueTime, let d = t.dueDate, d > later { s -= 8 }
            return (t, s)
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.title < $1.0.title }.map(\.0)
    }
    private func why(_ t: TaskItem) -> String {
        var w: [String] = []
        if let d = t.dueDate {
            if d < today { w.append("it was due \(CaptainWhen.say(d, timed: false, now: now()))") }
            else if t.hasDueTime, d < now() { w.append("it was due at \(clock(d))") }
            else if d < at(1) { w.append(t.hasDueTime ? "it's due at \(clock(d))" : "it's due today") }
            else { w.append("it's due \(CaptainWhen.say(d, timed: t.hasDueTime, now: now()))") }
        }
        if t.priority == .high { w.append("you marked it high priority") } else if t.isPinned { w.append("you pinned it") }
        let first = t.microSteps.first { !$0.done }.map { " Start with: \($0.text)." } ?? ""
        let est = t.estimatedMinutes.map { " About \($0) minutes." } ?? ""
        let s = w.joined(separator: " and ")
        return (s.isEmpty ? "Nothing else is pressing." : s.prefix(1).uppercased() + s.dropFirst() + ".") + est + first
    }
    private func line(_ t: TaskItem) -> String { "• \(t.title)" + (t.hasDueTime ? ", \(clock(t.dueDate!))" : "") }
    private func rows(_ t: [TaskItem]) -> [UUID] { focus = t.map { .task($0) }; return t.prefix(8).map(\.id) }

    private func nextUp() -> Reply {
        // A meeting about to start beats any task.
        let soon = events(now(), now().addingTimeInterval(15 * 60)).first { !$0.isAllDay && $0.startDate > now() }
        guard let t = rank(ready()).first else {
            return Reply(text: soon.map { "“\($0.title ?? "An event")” at \(clock($0.startDate)). Nothing else is waiting." } ?? "Nothing is waiting on you. Clear water ahead.")
        }
        focus = [.task(t)]
        let head = soon.map { "“\($0.title ?? "An event")” starts at \(clock($0.startDate)). After that: " } ?? ""
        return Reply(text: head + "“\(t.title)”. \(why(t))", tasks: [t.id], next: ["Start a 25 minute focus", "I finished it", "Move it to tomorrow"])
    }

    private func overdue() -> Reply {
        let late = open().filter { t in !t.isSomeday && (t.dueDate.map { $0 < today || t.hasDueTime && $0 < now() } ?? false) }.sorted { $0.dueDate! < $1.dueDate! }
        guard !late.isEmpty else { return Reply(text: "Nothing is overdue. Steady as she goes.", next: ["What should I do next?"]) }
        return Reply(text: "\(late.count == 1 ? "One thing is" : "\(late.count) things are") past due:\n" + late.prefix(8).map {
            "• \($0.title), \($0.dueDate! < today ? "due " + CaptainWhen.say($0.dueDate!, timed: false, now: now()) : "due at " + clock($0.dueDate!))"
        }.joined(separator: "\n") + (late.count > 8 ? "\n…and \(late.count - 8) more." : ""), tasks: rows(late), next: ["Which one first?"])
    }

    private func first(tomorrow: Bool, meeting: Bool) -> Reply {
        let from = tomorrow ? at(1) : now(), to = tomorrow ? at(2) : at(8)
        let e = events(from, to).filter { !$0.isAllDay && $0.startDate >= from }.min { $0.startDate < $1.startDate }
        var s = e.map { "“\($0.title ?? "Untitled")”, \(CaptainWhen.say($0.startDate, timed: true, now: now()))\(EventDo.place($0).map { ", \($0)" } ?? "")." }
            ?? (!seesCalendar() ? String(blind.dropFirst()) : tomorrow ? "Nothing is on your calendar tomorrow." : "Nothing is coming up on your calendar this week.")
        var ids: [UUID] = []
        if tomorrow, !meeting, let t = open().filter({ $0.hasDueTime && $0.dueDate! >= at(1) && $0.dueDate! < at(2) && $0.recurrence == nil }).min(by: { $0.dueDate! < $1.dueDate! }) {
            s += " First task: “\(t.title)” at \(clock(t.dueDate!))."
            ids = rows([t])
        }
        return Reply(text: s, tasks: ids, next: tomorrow ? ["Plan tomorrow"] : [])
    }

    private func due(_ from: Date, _ to: Date) -> [TaskItem] {
        open().filter { t in !t.isSomeday && (t.dueDate.map { $0 >= from && $0 < to } ?? false) }.sorted { a, b in
            a.hasDueTime != b.hasDueTime ? a.hasDueTime : a.dueDate! != b.dueDate! ? a.dueDate! < b.dueDate! : a.title < b.title
        }
    }

    private func day(_ d: Date?) -> Reply? {
        guard let d, let end = Calendar.current.date(byAdding: .day, value: 1, to: d) else { return nil }
        let e = events(d, end), t = due(d, end), name = CaptainWhen.say(d, timed: false, now: now())
        guard !e.isEmpty || !t.isEmpty else { return Reply(text: "Nothing is planned for \(name)." + blind) }
        var s = name.prefix(1).uppercased() + name.dropFirst() + ":"
        if !e.isEmpty { s += "\n" + e.prefix(10).map { "• \($0.isAllDay ? "All day" : clock($0.startDate)) \($0.title ?? "Untitled")" }.joined(separator: "\n") }
        if !t.isEmpty { s += "\n\(t.count) task\(t.count == 1 ? "" : "s") due:\n" + t.prefix(8).map(line).joined(separator: "\n") + (t.count > 8 ? "\n…and \(t.count - 8) more." : "") }
        return Reply(text: s + blind, tasks: rows(t))
    }

    private func left() -> Reply {
        let t = due(.distantPast, at(1)), e = events(now(), at(1)).filter { !$0.isAllDay && $0.startDate > now() }
        guard !t.isEmpty || !e.isEmpty else { return Reply(text: "Nothing is left for today. You're in port." + blind, next: ["What's first tomorrow?"]) }
        var parts: [String] = []
        if !e.isEmpty { parts.append("Still to come:\n" + e.prefix(6).map { "• \(clock($0.startDate)) \($0.title ?? "Untitled")" }.joined(separator: "\n")) }
        if !t.isEmpty { parts.append("\(t.count) task\(t.count == 1 ? "" : "s"):\n" + t.prefix(8).map(line).joined(separator: "\n") + (t.count > 8 ? "\n…and \(t.count - 8) more." : "")) }
        return Reply(text: parts.joined(separator: "\n"), tasks: rows(t), next: ["What should I do next?"])
    }

    private func quick(_ minutes: Int) -> Reply {
        let t = rank(ready().filter { ($0.estimatedMinutes ?? 99) <= minutes && !($0.recurrence != nil && $0.hasDueTime && $0.dueDate! > now().addingTimeInterval(3600)) })
        guard !t.isEmpty else { return Reply(text: "No open task has an estimate of \(minutes) minutes or less.", next: ["What should I do next?"]) }
        return Reply(text: "These fit in \(minutes) minutes each:\n" + t.prefix(4).map { "• \($0.title), \($0.estimatedMinutes!) min" }.joined(separator: "\n"),
                     tasks: rows(Array(t.prefix(4))), next: ["Which one first?"])
    }

    private func wentWell() -> Reply {
        let from = today
        let done = ((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isDone }))) ?? []).filter { ($0.completedAt ?? .distantPast) >= from }
        let left = due(.distantPast, at(1))
        var s = done.isEmpty ? "Nothing is ticked off yet today." : "You finished \(done.count) thing\(done.count == 1 ? "" : "s"): " + done.prefix(5).map(\.title).joined(separator: ", ") + (done.count > 5 ? " and more." : ".")
        s += left.isEmpty ? " Nothing is left for today." : " \(left.count) still open for today."
        return Reply(text: s, tasks: rows(Array(rank(left).prefix(3))), next: left.isEmpty ? ["What's first tomorrow?"] : ["What's left for today?", "Plan tomorrow"])
    }

    /// Your events, with your most pressing tasks fitted into the gaps between them.
    private func plan(tomorrow: Bool) -> Reply {
        let cal = Calendar.current
        if !tomorrow, cal.component(.hour, from: now()) >= 20 {
            var r = plan(tomorrow: true)
            r.text = "Today is nearly done, so here's tomorrow.\n" + r.text
            return r
        }
        let start = tomorrow ? cal.date(bySettingHour: 9, minute: 0, second: 0, of: at(1)) ?? at(1) : now()
        let stop = cal.date(bySettingHour: 20, minute: 0, second: 0, of: start) ?? start, dayEnd = tomorrow ? at(2) : at(1)
        let evs = events(tomorrow ? at(1) : now(), dayEnd).filter { !$0.isAllDay && $0.endDate > start }.sorted { $0.startDate < $1.startDate }
        // Yours for that day: what's due by then, then what's coming soonest.
        let leftovers = !tomorrow || cal.component(.hour, from: now()) >= 18
        let pool = ready().filter { t in t.recurrence == nil && (leftovers || (t.dueDate ?? .distantFuture) >= at(1) || t.dueDate! < today) && (t.dueDate.map { $0 < cal.date(byAdding: .day, value: 2, to: dayEnd)! } ?? (t.priority != .none)) }
        let fixed = pool.filter { $0.hasDueTime && $0.dueDate! >= start && $0.dueDate! < dayEnd }
        let loose = Array(rank(pool.filter { t in !fixed.contains { $0.id == t.id } }).sorted { ($0.dueDate ?? .distantFuture) < dayEnd && ($1.dueDate ?? .distantFuture) >= dayEnd }.prefix(max(1, 5 - fixed.count)))
        var items: [(Date, String)] = evs.map { ($0.startDate, $0.title ?? "Untitled") } + fixed.map { ($0.dueDate!, "\($0.title) (task)") }
        var busy = evs.map { ($0.startDate!, $0.endDate!) } + fixed.map { ($0.dueDate!, $0.dueDate!.addingTimeInterval(Double(ADHDCoach.minutes($0)) * 60)) }
        var placed: [TaskItem] = []
        for t in loose {
            let need = Double(max(10, ADHDCoach.minutes(t))) * 60
            var c = Date(timeIntervalSinceReferenceDate: (start.timeIntervalSinceReferenceDate / 900).rounded(.up) * 900)
            for b in busy.sorted(by: { $0.0 < $1.0 }) where b.1 > c { if b.0.timeIntervalSince(c) >= need { break }; c = Date(timeIntervalSinceReferenceDate: ((b.1.timeIntervalSinceReferenceDate + 600) / 300).rounded(.up) * 300) }
            guard c.addingTimeInterval(need) <= stop else { continue }
            items.append((c, "\(t.title) (\(ADHDCoach.minutes(t)) min)")); busy.append((c, c.addingTimeInterval(need))); placed.append(t)
        }
        guard !items.isEmpty else { return Reply(text: tomorrow ? seesCalendar() ? "Tomorrow is clear: no events, and nothing due." : "No tasks are due tomorrow." + blind : "There's no room left today and nothing that must happen. Rest.", next: tomorrow ? [] : ["Plan tomorrow"]) }
        items.sort { $0.0 < $1.0 }
        let lead = rank(placed + fixed).first
        let over = pool.filter { t in (t.dueDate.map { $0 < dayEnd } ?? false) && !(placed + fixed).contains { $0.id == t.id } }.count
        var s = (tomorrow ? "A plan for tomorrow:\n" : "A plan for the rest of today:\n") + items.map { "• \(clock($0.0)) \($0.1)" }.joined(separator: "\n")
        if let lead { s += "\nIf you only do one: “\(lead.title)”." }
        s += blind
        if over > 0 { s += "\n\(over) more due by then \(over == 1 ? "doesn't" : "don't") fit. Consider moving \(over == 1 ? "it" : "them")." }
        return Reply(text: s, tasks: rows(placed + fixed), next: tomorrow ? [] : ["What should I do next?", "Start a 25 minute focus"], open: tomorrow ? nil : .plan)
    }

    private func owed() -> Reply {
        let mail = RecentData.unread(ctx).filter { ($0.category == .important || $0.category == .actionable) && !MailNoise.isAutomated($0) }.sorted { $0.receivedAt > $1.receivedAt }
        let promises = ((try? ctx.fetch(FetchDescriptor<Commitment>())) ?? []).filter { $0.status == .open }.sorted { $0.effectiveDue < $1.effectiveDue }
        guard !mail.isEmpty || !promises.isEmpty else { return Reply(text: "Nobody, as far as your email and promises show.") }
        var parts: [String] = []
        if !mail.isEmpty { parts.append("Unread and looks like it needs you:\n" + mail.prefix(6).map { "• \($0.fromName.isEmpty ? $0.from : $0.fromName): \($0.subject)" }.joined(separator: "\n")) }
        if !promises.isEmpty { parts.append("You promised:\n" + promises.prefix(5).map { "• \($0.promise) (to \($0.displayName))" }.joined(separator: "\n")) }
        return Reply(text: parts.joined(separator: "\n"))
    }

    private func overwhelmed() -> Reply {
        let t = rank(ready().filter { ($0.dueDate.map { $0 < at(1) } ?? false) && ADHDCoach.minutes($0) <= 15 }).first ?? rank(ready()).first
        guard let t else { return Reply(text: "That's a hard feeling, and nothing here needs you right now. Take a few slow breaths.", open: .overwhelmed) }
        focus = [.task(t)]
        let step = t.microSteps.first { !$0.done }?.text
        return Reply(text: "Okay. Everything else can wait. Just one small thing: \(step.map { "\($0), for “\(t.title)”" } ?? "“\(t.title)”, about \(ADHDCoach.minutes(t)) minutes"). Or take a minute to breathe first.",
                     tasks: [t.id], next: ["Start a 10 minute focus", "Move it to tomorrow"], open: .overwhelmed)
    }

    private func windDown() -> Reply {
        let evening = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: now()) ?? now()
        let tonight = due(today, at(1)).filter { $0.hasDueTime && $0.dueDate! >= evening }
        let first = events(at(1), at(2)).filter { !$0.isAllDay }.min { $0.startDate < $1.startDate }
        var s = tonight.isEmpty ? "Nothing is set for tonight." : "Tonight:\n" + tonight.prefix(6).map(line).joined(separator: "\n")
        s += "\n" + (first.map { "Tomorrow starts with “\($0.title ?? "an event")” at \(clock($0.startDate))." } ?? (seesCalendar() ? "Tomorrow's calendar is clear." : "")) + " The rest can wait until morning."
        return Reply(text: s, tasks: rows(tonight), next: ["Plan tomorrow"], open: .shutdown)
    }

    /// "What does the landlord want?": their latest email, in its own words.
    private func wrote(_ who: String) -> Reply? {
        let w = Self.words(who)
        guard !w.isEmpty, w.count <= 3 else { return nil }
        var recent = FetchDescriptor<EmailMessage>(sortBy: [SortDescriptor(\.receivedAt, order: .reverse)])
        recent.fetchLimit = 400
        guard let e = ((try? ctx.fetch(recent)) ?? []).first(where: { Set(w).isSubset(of: Self.words($0.fromName)) }) else { return nil }
        let body = (e.aiSummary ?? e.snippet).trimmingCharacters(in: .whitespacesAndNewlines)
        return Reply(text: "\(e.fromName)'s latest email (\(CaptainWhen.say(e.receivedAt, timed: true, now: now()))), “\(e.subject)”: \(body.prefix(400))")
    }

    private func when(_ what: String) -> Reply? {
        let hits = Self.best(what, openThings(events: true).map { ($0, $0.title) })
        let full = firstOfEach(hits.full)
        guard !full.isEmpty, full.count <= 4 else { return nil }
        focus = full
        return Reply(text: full.map { t in
            switch t {
            case .task(let t): t.dueDate.map { "“\(t.title)” is \($0 < today || t.hasDueTime && $0 < now() ? "overdue: it was due" : "due") \(CaptainWhen.say($0, timed: t.hasDueTime, now: now()))." } ?? "“\(t.title)” has no date."
            case .event(let e): "“\(e.title ?? "Untitled")” is \(CaptainWhen.say(e.startDate, timed: true, now: now())), on your calendar."
            }
        }.joined(separator: "\n"), tasks: full.compactMap { if case .task(let t) = $0 { t.id } else { nil } })
    }

    /// "What tasks do I have for work?": the list with that name, all of it.
    private func list(_ name: String) -> Reply? {
        let all = open()
        guard let l = Set(all.map(\.listName)).first(where: { CaptainText.plain($0) == name }) else { return nil }
        let t = all.filter { $0.listName == l }.sorted { ($0.dueDate ?? .distantFuture, $0.title) < ($1.dueDate ?? .distantFuture, $1.title) }
        return Reply(text: "\(t.count) open in \(l):\n" + t.prefix(10).map { "• \($0.title)\($0.dueDate.map { d in ", " + CaptainWhen.say(d, timed: false, now: now()) } ?? "")" }.joined(separator: "\n")
                     + (t.count > 10 ? "\n…and \(t.count - 10) more." : ""), tasks: rows(t), next: t.count > 1 ? ["Which one is the most important?"] : [])
    }
}
