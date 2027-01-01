#if DEBUG
import Foundation
import SwiftData
import EventKit

/// Debug builds only: launch with `-KeelDemo YES` to fill Keel with made-up data for screenshots and profiling.
/// It signs into nothing: mail accounts are fake and never synced, and iCloud settings sync is skipped.
///
///     xcrun simctl launch booted com.briangreenejr.keel -KeelDemo YES
///
/// The KeelTour scheme (KeelUITests) launches Keel this way and walks every screen.
enum DemoData {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "KeelDemo") }   // launch arguments land in UserDefaults

    /// Before the first screen: settings that keep prompts and onboarding out of the way, plus Body's cache.
    @MainActor static func prepare() {
        guard isOn else { return }
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: "KeelDemoOnboarding"), forKey: "onboarding.done")   // -KeelDemoOnboarding YES: walk the welcome tour
        d.set(Discover.version, forKey: Discover.seenKey)
        d.set(d.bool(forKey: "KeelDemoHarbor") ? "harbor" : "classic", forKey: HomeStyle.key)   // tests written for the classic Today keep it
        // ...and for the layouts from before Clear day, unless a run asks for a design (-KeelDemoDesign clearDay).
        let design = d.string(forKey: "KeelDemoDesign").flatMap(KeelDesign.init(rawValue:))
        d.set(design?.rawValue ?? TodayLayout.original.rawValue, forKey: ScreenDesign.today.layoutKey)
        d.set(design?.rawValue ?? TasksLayout.original.rawValue, forKey: ScreenDesign.tasks.layoutKey)
        d.set(design?.rawValue ?? InboxLayout.split.rawValue, forKey: InboxDesign.layoutKey)
        d.set(design?.rawValue ?? CalendarLayout.original.rawValue, forKey: ScreenDesign.calendar.layoutKey)
        d.set(design?.rawValue ?? FocusFace.original.rawValue, forKey: KeelDesign.focusKey)
        if let space = d.string(forKey: "KeelDemoSpace"), space.count == 32 {   // a family space on a test server (UI test)
            Spaces.all = [SpaceRef(id: space, name: "Family", url: "")]
        }
        d.set(true, forKey: "alarms.asked")
        if d.bool(forKey: "KeelDemoReset") { reset(KeelStore.container.mainContext) }   // -KeelDemoReset YES: each UI test starts fresh
        if d.bool(forKey: "KeelDemoOnboarding") {               // someone new: nothing seen, nothing arranged
            ([Discover.seenKey, HomeModules.key, FocusBarSetting.key, StarterHome.boardKey, StarterHome.pageKey]).forEach { d.removeObject(forKey: $0) }
        }
        if d.bool(forKey: "KeelDemoTeams") { seedTeams() }      // -KeelDemoTeams YES: two made-up teams
        seedBody()
        seedStore(KeelStore.container.mainContext)
        // -KeelDemoSyncStorm YES: what a mail sync does to open screens: an email saved every half second for 30 s.
        if d.bool(forKey: "KeelDemoSyncStorm") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                let ctx = KeelStore.container.mainContext
                for i in 0..<60 {
                    let e = EmailMessage(accountId: "demo", providerMessageId: "storm-\(i)-\(UUID().uuidString.prefix(6))", threadId: "storm-\(i)", from: "news@example.com", fromName: "News",
                                         subject: "Storm \(i)", snippet: "x", bodyPlain: "x", receivedAt: Date(), isRead: false)
                    ctx.insert(e)
                    try? ctx.save()
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    @MainActor private static func seedTeams() {
        let now = Date().timeIntervalSince1970 * 1000
        let people = [TeamPerson(id: "me", name: "Taylor B", role: "owner", pending: false, seen: now, channels: []),
                      TeamPerson(id: "p1", name: "Sam Lee", role: "admin", pending: false, seen: now, channels: []),
                      TeamPerson(id: "p2", name: "Jo Park", role: "member", pending: false, seen: now - 600_000, channels: [])]
        let mine = Team.Mine(id: "me", role: "owner", notify: "all", share: TeamShareChoice())
        let rules = Team.Rules(invite: "admins", channels: "members", link: "ask", goal: 12)
        func channel(_ id: String, _ name: String, _ hidden: Bool, _ unread: Int) -> TeamChannel {
            TeamChannel(id: id, name: name, isPrivate: hidden, people: [], unread: unread, mentions: 0,
                        last: TeamChannel.Last(by: "Sam Lee", uid: "p1", text: "Floor plan is ready to look at", at: now - 300_000))
        }
        let task = TeamTodo(id: "demo-task-1", title: "Confirm the caterer", status: "todo", assignee: "Taylor B", who: "me", due: TeamDates.string(Date()), notes: "",
                            updated: now, by: "Sam Lee", project: TeamStore.tasksID, projectName: "")
        let event = TeamThing(id: "demo-event-1", kind: "event", title: "Site visit", data: TeamData(start: now + 3_600_000, end: now + 7_200_000, place: "12 Mill Road"),
                              channel: nil, perm: "edit", by: "Jo Park", uid: "p2", updated: now, canEdit: true)
        let change = TeamChange(id: 1, by: "Jo Park", what: "finished", title: "Order chairs", kind: "task", ref: "x", at: now - 1_000_000)
        let studio = Team(id: String(repeating: "a", count: 32), kind: "team", name: "Studio", url: "", me: mine, settings: rules, people: people,
                          channels: [channel("general", "general", false, 3), channel("c1", "launch", false, 0), channel("c2", "budget", true, 0)],
                          tasks: [task], events: [event], changes: [change], locked: true, waiting: [])
        let family = Team(id: String(repeating: "b", count: 32), kind: "team", name: "Family", url: "", me: mine, settings: rules, people: Array(people.prefix(2)),
                          channels: [channel("general", "general", false, 0)], tasks: [], events: [], changes: [], locked: true, waiting: [])
        TeamStore.shared.demo([studio, family])
    }

    /// Clears what the demo seeds and what routines remember, so the next seed starts from scratch.
    @MainActor private static func reset(_ ctx: ModelContext) {
        // Today's and Body's layout too, so one test's customizing doesn't change the next test's screen.
        (HomeHero.all + [HomeModules.key, BodyItem.key, BodyPageCard.orderKey, BodyPageCard.hiddenKey, "body.page",
                         "dayload.dismissed", "goals.tab", DayLoad.undoKey, RestMode.untilKey, RestMode.daysKey, DailyHighlight.pickKey, DailyHighlight.reviewKey,
                         FocusTogether.partnerUntilKey, MedSafety.findingsKey, MedSafety.checkedKey]).forEach { UserDefaults.standard.removeObject(forKey: $0) }
        try? ctx.delete(model: TaskItem.self)
        try? ctx.delete(model: Medication.self)
        try? ctx.delete(model: Goal.self)
        try? ctx.delete(model: Note.self)
        try? ctx.delete(model: EmailMessage.self)
        try? ctx.delete(model: MailAccount.self)
        try? ctx.delete(model: FoodEntry.self)
        try? ctx.save()
        let d = UserDefaults.standard
        [Fridge.key, MealHabits.key, FoodSpread.key, MealGap.key].forEach { d.removeObject(forKey: $0) }
        for key in d.dictionaryRepresentation().keys where key.hasPrefix("routinefit.") || key.hasPrefix("routines.") || key == RoutineStore.key {
            d.removeObject(forKey: key)
        }
        RoutineProgress.shared.reload()
    }

    private static let demoAccount = "gmail:alex.demo@example.com"

    @MainActor private static func seedStore(_ ctx: ModelContext) {
        let existing = (try? ctx.fetchCount(FetchDescriptor<TaskItem>())) ?? 0
        guard existing == 0 else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: day, to: today)!)!
        }

        // Tasks: a realistic spread across lists, energy levels and dates.
        let tasks: [(String, Date?, TaskPriority, String, EnergyLevel)] = [
            ("Send the Q4 budget to Priya", at(0, 10, 30), .high, "Work", .high),
            ("Book dentist appointment", today, .medium, "Personal", .low),
            ("Review pull request #482", at(0, 14), .medium, "Work", .high),
            ("Pick up dry cleaning", today, .low, "Errands", .low),
            ("Draft the newsletter intro", at(1, 9), .medium, "Writing", .high),
            ("Call Mom", at(1, 18), .none, "Personal", .low),
            ("Renew passport", at(3, 0), .high, "Personal", .medium),
            ("Plan Saturday hike", at(2, 0), .low, "Personal", .medium),
            ("Update team roadmap slide", at(2, 11), .medium, "Work", .medium),
            ("Water the plants", today, .none, "Home", .low),
            ("Return library books", today, .low, "Errands", .low),
            ("Clean out the car", today, .none, "Home", .medium),
            ("Reply to landlord about lease", at(0, 16), .high, "Home", .medium),
            ("Order printer ink", nil, .none, "Errands", .low),
            ("Read chapter 4 of Deep Work", nil, .low, "Reading", .medium),
            ("Expense last week's train tickets", at(4, 0), .low, "Work", .low),
            ("Prep agenda for Friday 1:1", at(2, 15), .medium, "Work", .medium),
            ("Clean out garage shelf", nil, .none, "Home", .medium),
            ("Schedule car service", at(6, 0), .low, "Errands", .low),
            ("Write thank-you note to Sam", at(1, 0), .none, "Personal", .low),
            ("Back up laptop", at(5, 0), .medium, "Home", .low),
            ("Research standing desks", nil, .low, "Home", .medium),
        ]
        for (i, t) in tasks.enumerated() {
            let item = TaskItem(title: t.0, dueDate: t.1, priority: t.2)
            item.listName = t.3
            item.energy = t.4
            item.estimatedMinutes = [10, 15, 25, 30, 45][i % 5]
            if i == 0 { item.microSteps = [MicroStep(text: "Open the budget sheet", minutes: 2), MicroStep(text: "Check the totals", minutes: 8), MicroStep(text: "Attach and send", minutes: 3)] }
            ctx.insert(item)
        }
        // A Reminders-style list of daily repeats: Routines suggests using it as a routine.
        for (i, title) in ["Take magnesium", "Set tomorrow's alarm", "Journal three lines"].enumerated() {
            let item = TaskItem(title: title, dueDate: at(0, 21, 30 + i * 10))
            item.listName = "Bedtime"
            item.recurrence = Recurrence(frequency: .daily)
            item.estimatedMinutes = [2, 1, 5][i]
            item.energy = .low
            ctx.insert(item)
        }
        // Loose tasks that belong in routines (Routines suggests moving them in).
        for (title, h, m, list) in [("Take vitamins", 7, 30, "Personal"), ("Floss", 21, 50, "Personal"), ("Lay out gym clothes", 21, 0, "Home")] {
            let item = TaskItem(title: title, dueDate: at(0, h, m))
            item.listName = list
            item.recurrence = Recurrence(frequency: .daily)
            item.estimatedMinutes = 3
            ctx.insert(item)
        }
        for t in ["Morning pages", "Inbox zero", "Stretch for 5 minutes"] {
            let done = TaskItem(title: t, dueDate: today)
            done.isDone = true; done.completedAt = Date().addingTimeInterval(-3600); done.stage = "done"
            ctx.insert(done)
        }

        // Medications with pill counts (refill countdowns and the safety check).
        if ((try? ctx.fetchCount(FetchDescriptor<Medication>())) ?? 0) == 0 {
            let a = Medication(name: "Focus med XR", dose: "20 mg", times: [480]); a.pillsLeft = 4; a.refillAt = 5
            let b = Medication(name: "Vitamin D", dose: "2000 IU", times: [480]); b.pillsLeft = 40
            ctx.insert(a); ctx.insert(b)
        }

        // Notes, including a meeting note with to-dos and a page with headings.
        let notes: [(String, [NoteBlock], Bool)] = [
            ("Weekly planning", [NoteBlock(kind: .heading, text: "This week"), NoteBlock(kind: .todo, text: "Finish the Q4 budget", checked: true),
                                 NoteBlock(kind: .todo, text: "Ship onboarding copy"), NoteBlock(kind: .todo, text: "1:1 with Jordan"),
                                 NoteBlock(kind: .heading2, text: "Notes"), NoteBlock(kind: .text, text: "Keep mornings for deep work. **No meetings before 11.**")], true),
            ("Product sync: 24 Nov", [NoteBlock(kind: .text, text: "Attendees: Priya, Jordan, Alex"), NoteBlock(kind: .bullet, text: "Launch moved to 8 Dec"),
                                      NoteBlock(kind: .bullet, text: "Need final icons from design"), NoteBlock(kind: .todo, text: "Alex: update roadmap slide")], false),
            ("Book notes: Deep Work", [NoteBlock(kind: .quote, text: "Clarity about what matters provides clarity about what does not."),
                                       NoteBlock(kind: .text, text: "Schedule every minute of the workday; time-block, then adjust.")], false),
            ("Gift ideas", [NoteBlock(kind: .bullet, text: "Sam: hiking poles"), NoteBlock(kind: .bullet, text: "Mom: framed photo"), NoteBlock(kind: .bullet, text: "Jordan: coffee beans")], false),
            ("Trip to Lisbon", [NoteBlock(kind: .heading, text: "Packing"), NoteBlock(kind: .todo, text: "Passport"), NoteBlock(kind: .todo, text: "Adapter"),
                                NoteBlock(kind: .heading, text: "Places"), NoteBlock(kind: .bullet, text: "Alfama"), NoteBlock(kind: .bullet, text: "LX Factory")], false),
            ("Recipe: lentil soup", [NoteBlock(kind: .numbered, text: "Sweat onion, carrot, celery"), NoteBlock(kind: .numbered, text: "Add lentils and stock"), NoteBlock(kind: .numbered, text: "Simmer 25 min")], false),
        ]
        // A long page (like a 30-day content plan) to keep long-page editing honest in tests and profiling.
        var long: [NoteBlock] = []
        for d in 1...60 {
            long.append(NoteBlock(kind: .heading3, text: "Day \(d) · shot list"))
            long.append(NoteBlock(kind: .bullet, text: "Hook: **the first two seconds** decide everything"))
            long.append(NoteBlock(kind: .bullet, text: "A-roll at the desk, 25 seconds, one idea"))
            long.append(NoteBlock(kind: .bullet, text: "B-roll: notebook · coffee pour · door closing · calendar"))
            long.append(NoteBlock(kind: .todo, text: "Filmed and posted"))
        }
        ctx.insert(Note(title: "Long plan (demo)", blocks: long))
        for (i, n) in notes.enumerated() {
            let note = Note(title: n.0, blocks: n.1)
            note.isPinned = n.2
            note.updatedAt = Date().addingTimeInterval(Double(-i) * 7200)
            note.createdAt = note.updatedAt
            ctx.insert(note)
        }

        // A fake mail account (never synced: sync is off in demo mode) and an inbox's worth of messages.
        let acct = MailAccount(provider: .gmail, address: "alex.demo@example.com", displayName: "Alex (demo)")
        ctx.insert(acct)
        let mail: [(String, String, String, String, TriageCategory, Bool)] = [
            ("Priya Shah", "priya@example.com", "Q4 budget: can you send by Friday?", "Hi Alex, finance needs the Q4 numbers before the board pack goes out…", .important, false),
            ("Jordan Lee", "jordan@example.com", "Roadmap slide tweaks", "Two small changes for the roadmap slide before Thursday's review…", .actionable, false),
            ("Calendar", "calendar@example.com", "Invitation: Design review, Thu 2pm", "You've been invited to Design review on Thursday at 2:00 pm…", .calendar, false),
            ("Parcel Co", "track@example.com", "Your order is out for delivery", "Your package will arrive today between 1 and 5 pm.", .updates, true),
            ("The Morning Brief", "news@example.com", "5 things to know today", "Markets, weather and the story everyone's talking about…", .newsletters, true),
            ("Sam Rivera", "sam@example.com", "Saturday hike?", "Are we still on for Saturday? Thinking the ridge trail, 9am start.", .important, false),
            ("Landlord", "lettings@example.com", "Lease renewal", "Your lease is up for renewal on 1 January. Please confirm by…", .actionable, false),
            ("Shopfront", "deals@example.com", "40% off this weekend only", "Our biggest sale of the year starts now…", .promotions, true),
            ("GitHub", "noreply@example.com", "[keel] PR #482 ready for review", "Jordan requested your review on #482: Faster inbox list…", .updates, false),
            ("Dr. Okafor's office", "clinic@example.com", "Appointment reminder", "This is a reminder to book your 6-month check-up.", .actionable, true),
            ("Weekly Reads", "hello@example.com", "Issue 112: Calm productivity", "This week: why fewer choices make better days…", .newsletters, true),
            ("Mom", "mom@example.com", "Thanksgiving plans", "What time are you arriving on Thursday? I'll make the pie.", .important, false),
        ]
        for (i, m) in mail.enumerated() {
            let e = EmailMessage(accountId: acct.id, providerMessageId: "demo-\(i)", threadId: "demo-t\(i)", from: m.1, fromName: m.0,
                                 subject: m.2, snippet: m.3, bodyPlain: m.3 + "\n\nThanks,\n" + m.0, receivedAt: Date().addingTimeInterval(Double(-i) * 2700), isRead: m.5)
            e.category = m.4
            e.priorityScore = m.4 == .important ? 0.9 : m.4 == .actionable ? 0.7 : 0.3
            e.aiSummary = m.3
            e.triagedAt = Date()
            e.toLine = acct.address
            ctx.insert(e)
        }
        // -KeelDemoOverload YES: more flexible tasks due today than any day can hold, whatever the hour (for the overload card's test).
        if UserDefaults.standard.bool(forKey: "KeelDemoOverload") {
            let end = Calendar.current.startOfDay(for: Date())          // today, no set time: flexible
            for i in 1...16 {
                let t = TaskItem(title: "Flexible task \(i)", dueDate: end)
                t.estimatedMinutes = 60
                t.listName = "Personal"
                ctx.insert(t)
            }
        }
        // -KeelDemoJobs YES: a real family day (lists that fold into jobs, timed and untimed), as on the owner's phone.
        if UserDefaults.standard.bool(forKey: "KeelDemoJobs") {
            let lists: [(String, [String], Int?)] = [
                ("Coming Home", ["Bring in mail and packages", "Shoes and coats put away", "Kids put away shoes, coats, and bags", "Ask each child about their day",
                                 "Kids empty backpacks and hand over papers and notes", "Lunch containers emptied and washed", "Homework done", "Unpack bags, put keys and wallet in one spot"], 16),
                ("My Lineage", ["Pray for each child", "Write one line in the family journal", "Call Dad", "Plan Saturday with the kids", "Read one chapter together"], nil),
                ("Be The Man", ["Morning devotion", "Workout", "Plan tomorrow", "Text my wife something kind", "Read 10 pages", "No phone at dinner"], nil),
                ("Kids Bedtime Routine", ["Bath", "Pajamas", "Brush teeth", "Pick out clothes", "Story", "Prayers", "Water by the bed", "Lights out"], 19),
            ]
            for (list, items, hour) in lists {
                for (i, title) in items.enumerated() {
                    let t = TaskItem(title: title, dueDate: hour.map { at(0, $0, i * 6) } ?? today)
                    t.listName = list
                    t.recurrence = Recurrence(frequency: .daily)
                    t.estimatedMinutes = 5
                    ctx.insert(t)
                }
            }
            for (title, h, m) in [("Set up the kids drawing Instagram", 9, 0), ("Sign-Up for 401k", 9, 0), ("Make sure she's had lunch", 12, 30)] {
                let t = TaskItem(title: title, dueDate: at(0, h, m)); t.listName = "Personal"; ctx.insert(t)
            }
        }
        // -KeelDemoBigNotes YES: 800 more pages of about 20 blocks each, a real-sized Notes library.
        if UserDefaults.standard.bool(forKey: "KeelDemoBigNotes") {
            for i in 0..<800 {
                var blocks: [NoteBlock] = [NoteBlock(kind: .heading, text: "Section \(i)")]
                for j in 0..<19 { blocks.append(NoteBlock(kind: j % 3 == 0 ? .todo : .text, text: "Line \(j) of page \(i): a sentence long enough to be like real writing in a note.")) }
                let n = Note(title: "Page \(i)", blocks: blocks)
                n.folder = ["Personal", "Work", "Church", "Content", nil][i % 5]
                n.updatedAt = Date().addingTimeInterval(Double(-i) * 3600)
                ctx.insert(n)
            }
        }
        // -KeelDemoInboxes YES: three accounts with mail arriving in turn, the last one signed out.
        if UserDefaults.standard.bool(forKey: "KeelDemoInboxes") {
            UserDefaults.standard.set(InboxLayout.allMail.rawValue, forKey: InboxDesign.layoutKey)
            let more = [MailAccount(provider: .icloud, address: "alex.home@example.com", displayName: "Alex"),
                        MailAccount(provider: .yahoo, address: "alex.old@example.com", displayName: "Alex")]
            for (n, a) in more.enumerated() {
                ctx.insert(a)
                for i in 0..<6 {
                    let e = EmailMessage(accountId: a.id, providerMessageId: "more-\(n)-\(i)", threadId: "demo-t\(i)", from: "friend\(n)\(i)@example.com",
                                         fromName: n == 0 ? "Home \(i + 1)" : "Old \(i + 1)", subject: n == 0 ? "To the iCloud address" : "To the Yahoo address", snippet: "Mixed in by time",
                                         bodyPlain: "Hello", receivedAt: Date().addingTimeInterval(Double(-i) * 2700 - Double(n + 1) * 900), isRead: i % 2 == 0)
                    e.toLine = a.address
                    ctx.insert(e)
                }
            }
            SyncEngine.shared.showMailProblem(MailAccountProblem(id: more[1].id, provider: .yahoo, address: more[1].address, kind: .signedOut))
        }
        // -KeelDemoBigInbox YES: 1,500 more emails, to measure Inbox speed with a real-sized mailbox.
        if UserDefaults.standard.bool(forKey: "KeelDemoBigInbox") {
            for i in 0..<1_500 {
                let m = mail[i % mail.count]
                let e = EmailMessage(accountId: acct.id, providerMessageId: "big-\(i)", threadId: "big-t\(i / 3)", from: m.1, fromName: m.0,
                                     subject: m.2 + " #\(i)", snippet: m.3, bodyPlain: m.3, receivedAt: Date().addingTimeInterval(Double(-(i + 20)) * 1800), isRead: i % 4 != 0)
                e.category = m.4
                e.priorityScore = Double(i % 10) / 10
                e.triagedAt = Date()
                e.toLine = acct.address
                ctx.insert(e)
            }
        }
        try? ctx.save()
    }

    /// Two weeks of made-up recovery and sleep, written to Body's cache before Body first loads it.
    private static func seedBody() {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("body-days.json")
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var days: [BodyDay] = []
        for i in stride(from: 20, through: 0, by: -1) {
            let day = cal.date(byAdding: .day, value: -i, to: today)!
            let wave = sin(Double(i) / 2.3)
            var d = BodyDay(day: day)
            d.hrv = 52 + wave * 9; d.rhr = 57 - wave * 3; d.resp = 14.2; d.spo2 = 97; d.temp = 0.1 * wave; d.vo2 = 44
            d.asleep = 410 + wave * 45; d.inBed = d.asleep + 30; d.deep = 70 + wave * 10; d.rem = 95; d.core = d.asleep - 165; d.awake = 20
            d.bedtime = cal.date(byAdding: .minute, value: -60 - Int(wave * 20), to: day); d.wake = cal.date(byAdding: .minute, value: 400, to: day)
            d.trimp = 60 + wave * 30; d.swell = Int(9 + wave * 4)
            d.stress = [0, 0, 1, 1, 0, 2, 1, 0, 0, 1, 0, 0, 0, 0, 0]
            d.tide = Int(68 + wave * 20); d.anchor = Int(80 + wave * 10); d.need = 7.5; d.calibrating = false
            days.append(d)
        }
        if let data = try? JSONEncoder().encode(days) { try? data.write(to: url, options: .atomic) }
    }

    /// Today's and this week's events, in the simulator's local calendar (grant calendar access first with
    /// `xcrun simctl privacy booted grant calendar com.briangreenejr.keel`).
    @MainActor static func seedEvents() async {
        guard isOn else { return }
        let svc = CalendarService.shared
        await svc.requestAccess()
        guard svc.hasCalendarAccess, let calendar = svc.store.defaultCalendarForNewEvents ?? svc.store.calendars(for: .event).first(where: \.allowsContentModifications) else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekEnd = today.addingTimeInterval(8 * 86_400)
        let have = svc.store.events(matching: svc.store.predicateForEvents(withStart: today, end: weekEnd, calendars: [calendar]))
        // -KeelDemoAllDay YES: something all day today, first in the row.
        if UserDefaults.standard.bool(forKey: "KeelDemoAllDay"), !have.contains(where: { $0.title == "Demo all day" && cal.isDateInToday($0.startDate) }) {
            let e = EKEvent(eventStore: svc.store)
            e.calendar = calendar; e.title = "Demo all day"; e.isAllDay = true; e.startDate = today; e.endDate = today
            try? svc.store.save(e, span: .thisEvent, commit: true)
            svc.invalidateEvents()
        }
        guard !have.contains(where: { $0.notes == "keel-demo" }) else { return }
        let plan: [(Int, Int, Int, Int, String, String?)] = [
            (0, 9, 0, 30, "Standup", "Zoom"), (0, 11, 0, 60, "Deep work: budget", nil), (0, 13, 0, 45, "Lunch with Priya", "Café Nero"),
            (0, 15, 30, 30, "Design review", "Room 4"), (0, 19, 0, 90, "Yoga", "Studio B"),
            (1, 9, 0, 30, "Standup", "Zoom"), (1, 14, 0, 60, "Roadmap review", "Room 2"), (1, 17, 0, 60, "Thanksgiving prep", nil),
            (2, 10, 0, 30, "1:1 with Jordan", "Zoom"), (2, 16, 0, 60, "Dentist", "Smile Clinic"),
            (3, 9, 0, 180, "Saturday hike", "Ridge trail"), (5, 9, 0, 30, "Standup", "Zoom"), (6, 12, 0, 60, "Team lunch", "Pizzeria"),
        ]
        for p in plan {
            let e = EKEvent(eventStore: svc.store)
            e.calendar = calendar
            e.title = p.4
            e.location = p.5
            e.notes = "keel-demo"
            e.startDate = cal.date(bySettingHour: p.1, minute: p.2, second: 0, of: cal.date(byAdding: .day, value: p.0, to: today)!)!
            e.endDate = e.startDate.addingTimeInterval(Double(p.3 * 60))
            try? svc.store.save(e, span: .thisEvent, commit: false)
        }
        try? svc.store.commit()
        svc.invalidateEvents()
    }
}
#endif
