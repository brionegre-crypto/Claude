import Foundation
import UIKit
import EventKit
import SwiftData
import BackgroundTasks
import Observation

/// Orchestrates auto-sync: all mail accounts → AI triage → tasks; Reminders ⇄ tasks; calendars.
/// Triggers: app launch, pull-to-refresh, BGAppRefresh (~15-60 min, iOS decides),
/// and silent push from the backend when Gmail Pub/Sub or Graph webhooks report new mail.
@MainActor @Observable
final class SyncEngine {
    static let shared = SyncEngine()
    static let refreshId = "com.keel.sync.refresh"

    private(set) var isSyncing = false
    /// The sync job running right now (shown in Slow moments, so a freeze names its cause).
    @ObservationIgnored nonisolated(unsafe) static var step = ""
    /// New mail whose scan (deliveries, receipts, trips) waits for the next whole-library pass.
    static var pendingScan: [String] {
        get { UserDefaults.standard.stringArray(forKey: "sync.pendingScan") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(500)), forKey: "sync.pendingScan") }
    }
    /// New mail whose follow-through (your automations, "email to Keel", drafts) was cut short when time ran out.
    static var pendingArrivals: [String] {
        get { UserDefaults.standard.stringArray(forKey: "sync.pendingArrivals") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(500)), forKey: "sync.pendingArrivals") }
    }
    /// New mail you haven't been alerted about because time ran out first.
    static var pendingAlerts: [String] {
        get { UserDefaults.standard.stringArray(forKey: "sync.pendingAlerts") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(100)), forKey: "sync.pendingAlerts") }
    }
    private(set) var lastError: String?
    /// Accounts whose mail isn't coming in, by account id (shown at the top of the Inbox).
    private(set) var mailProblems: [String: MailAccountProblem] = [:]
    func clearMailProblem(_ id: String) { mailProblems[id] = nil }
    #if DEBUG
    func showMailProblem(_ p: MailAccountProblem) { mailProblems[p.id] = p }      // demo mode
    #endif
    private var container: ModelContainer?

    private var storeObserver: NSObjectProtocol?
    private var worker: MailStore?

    /// One background mail worker per container, made the first time sync runs.
    private func mailStore(_ container: ModelContainer) -> MailStore {
        if let worker { return worker }
        let w = MailStore(modelContainer: container)
        worker = w
        return w
    }
    private var pendingReminderSync: Task<Void, Never>?
    private var taskWorker: TaskStore?

    /// One background task worker per container (Reminders matching runs there, not on the screen's thread).
    private func taskStore(_ container: ModelContainer) -> TaskStore {
        if let taskWorker { return taskWorker }
        let w = TaskStore(modelContainer: container)
        taskWorker = w
        return w
    }

    func configure(container: ModelContainer) {
        self.container = container
        // Live sync: when Reminders (or Calendar) changes while Keel is open, pull it in within ~2 seconds.
        guard storeObserver == nil else { return }
        storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in SyncEngine.shared.scheduleReminderSync() }
        }
    }

    func scheduleReminderSync() {
        // Keel's own writes to Reminders also post this notification. Ignoring the echo of a sync that just ran
        // stops the sync → write → notification → sync loop that made Keel crawl.
        guard !reminderSyncRunning else { return }
        // Just synced: don't drop this change (a task checked off in Reminders right after a sync stayed open in
        // Keel until the next one). Pick it up once the quiet window ends instead. A sync with nothing new writes
        // nothing, so this can't loop.
        let since = Date().timeIntervalSince(lastReminderSync)
        // A change in Reminders (or on another device through it) shows in about a second, the way Apple's apps feel.
        let wait = since > 10 ? 0.8 : max(0.8, 11 - since)
        pendingReminderSync?.cancel()
        pendingReminderSync = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await syncRemindersOnly(ifChanged: true)
        }
    }

    // MARK: Opening Keel

    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var lastOpening = Date.distantPast

    /// Everything you can see, brought up to date in one go as Keel opens: Reminders and every mail account at the
    /// same time. Launch and coming back both call this; a second call joins the one that's running, and one that just
    /// finished isn't repeated. After it, Keel only syncs when something new actually arrives or you ask.
    func openingPass() async {
        if let opening { await opening.value; return }
        guard container != nil, !KeelRuntime.isDemo, Date().timeIntervalSince(lastOpening) > 30 else { return }
        lastOpening = Date()
        leaving = false
        let job = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))       // the first frame draws
            let started = Date()
            let reminders = Task { @MainActor in await self.syncRemindersOnly() }
            await self.syncMail()
            await reminders.value
            guard UIApplication.shared.applicationState == .active else { return }      // left halfway: not a fair time
            LagWatch.recordOpening(ms: Int(Date().timeIntervalSince(started) * 1000))
        }
        opening = job
        await job.value
        opening = nil
    }

    /// `ifChanged`: Reminders or Calendar said something changed. That's often a calendar, or Keel's own writes
    /// coming back, so unless a task really changed the work on the screen's thread is skipped.
    func syncRemindersOnly(ifChanged: Bool = false) async {
        guard let container else { return }
        let ctx = container.mainContext
        let time = BackgroundTime("keel.reminders") { try? ctx.save() }
        defer { time.end() }
        await breathe("Reminders")
        guard !time.isOver else { return }
        let changed = await runReminderSync(ctx, time: time)
        if ifChanged && !changed { return }
        await breathe("Task alerts")
        guard !time.isOver else { return }
        TaskAlerts.rescheduleAll((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [])
        try? ctx.save()
    }

    private var reminderSyncRunning = false
    private var lastReminderSync = Date.distantPast

    /// Only one Reminders sync at a time. Two at once each saw the same new reminder and both added it:
    /// that's where duplicate tasks came from.
    @discardableResult
    private func runReminderSync(_ ctx: ModelContext, time: BackgroundTime? = nil) async -> Bool {
        guard !reminderSyncRunning else { return false }
        reminderSyncRunning = true
        defer { reminderSyncRunning = false; lastReminderSync = Date() }
        guard let container else { return false }
        let changed = await CalendarService.shared.syncReminders(worker: taskStore(container), ctx: ctx)
        if time?.isOver == true { return changed }
        if ctx.hasChanges { try? ctx.save() }            // links made by sending tasks to Reminders
        guard changed || Throttle.due("dedupe", every: 600) else { return false }      // nothing new: nothing to merge
        try? await Task.sleep(for: .milliseconds(50))    // let the screen take in the background save first
        if time?.isOver == true { return changed }
        TaskDedupe.run(ctx: ctx)
        if ctx.hasChanges { try? ctx.save() }
        return changed
    }

    /// Asked to sync while a sync is already running (say, new mail arrived mid-sync): run once more after,
    /// instead of dropping the request, so that mail isn't left waiting for the next scheduled sync.
    @ObservationIgnored private var syncAgain = false

    /// Everything: mail plus all the housekeeping. Pull to refresh, launch and background wake-ups use this.
    func syncAll() async { await run(mailOnly: false) }

    /// Pull to refresh on Today and Tasks: your tasks (Reminders, and iCloud from your other devices) come in now and
    /// the spinner stops; mail and the rest carry on behind. Before, the spinner waited for every mail account.
    func refreshNow() async {
        guard let container else { return }
        let ctx = container.mainContext
        try? ctx.save()                                   // anything just changed here goes up to iCloud first
        await runReminderSync(ctx)
        try? ctx.save()
        Task { @MainActor in await self.run(mailOnly: false) }
    }

    /// Just new mail: what a "new mail" push needs. Runs while you're using Keel, so it stays small;
    /// the heavy housekeeping waits for a full sync (at most every 10 minutes).
    func syncMail() async { await run(mailOnly: true) }

    @ObservationIgnored private var wantFull = false

    private func run(mailOnly: Bool) async {
        guard container != nil else { return }
        if !mailOnly { wantFull = true }
        if isSyncing { syncAgain = true; return }
        var rounds = 0
        repeat {
            syncAgain = false
            rounds += 1
            let full = wantFull
            wantFull = false
            // Held for the whole round, however it started (you left mid-sync, a mail push, a background refresh).
            let ctx = container?.mainContext
            let mine = BackgroundTime("keel.sync") { try? ctx?.save() }
            time = mine
            await syncOnce(full: full)
            time = nil
            mine.end()
        } while syncAgain && rounds < 3
    }

    /// The running round's background time.
    @ObservationIgnored private var time: BackgroundTime?
    /// iPhone is about to pause Keel: nothing more touches the database until next time.
    private var outOfTime: Bool { time?.isOver == true }
    /// A background refresh is being cut short.
    func hurry() { time?.expire() }

    /// The jobs that touch the whole library (reminders, every task's alerts, widgets, Spotlight, scans…).
    /// They used to run on every new email, on the same thread that draws the screen: the lag while scrolling.
    /// Now: when you ask (pull to refresh), at launch, in the background, or at most every 10 minutes.
    private func heavyDue(_ full: Bool) -> Bool {
        if passAway { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "throttle.sync.heavy"); return true }
        // Pull to refresh while you're in Keel used to run every whole-library job too, on the screen's thread, with you
        // watching it (the Today freezes "during sync (Follow-ups / Claude snapshot / Appointments / Autopilot)", Slow
        // moments build 277). A pull now gets mail, Reminders and task alerts at once (see syncOnce); the rest
        // runs when you leave Keel, unless it's overdue. On a Mac, which never leaves, a pull still runs everything.
        if full && ProcessInfo.processInfo.isMacCatalystApp {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "throttle.sync.heavy"); return true
        }
        // While you're using Keel the whole-library jobs (about 25 of them: every alert, every scan) froze the screen
        // for up to 4 seconds at a time (Slow moments, build 272). On iPhone and iPad they now run when you leave
        // Keel (syncOnLeave) and in background refresh, and while you're in Keel only if they haven't run for 6 hours.
        // A Mac is always in the foreground, so there they keep a 30-minute limit.
        return Throttle.due("sync.heavy", every: ProcessInfo.processInfo.isMacCatalystApp ? 1800 : 6 * 3600)
    }

    /// You just left Keel: do the whole-library jobs now, in the time iPhone gives an app as it leaves, instead of
    /// while you're using it. At most every 10 minutes, so hopping between apps doesn't start it each time.
    func syncOnLeave() {
        guard container != nil, Throttle.due("sync.leave", every: 600) else { return }
        let upkeep = BackgroundTime("keel.upkeep")
        leaving = true
        Task { @MainActor in
            await run(mailOnly: false)
            leaving = false
            if !upkeep.isOver, let ctx = container?.mainContext { await quietUpkeep(ctx) }
            upkeep.end()
        }
    }

    /// Set while the pass you started by leaving Keel runs.
    @ObservationIgnored private var leaving = false
    /// The running pass started while Keel was off screen.
    @ObservationIgnored private var passAway = false

    /// You came back while the leave-time work was still going (iPhone pauses it when it runs out of time, and it
    /// carried on the moment you reopened Keel: a stutter right as it opened). It stops here and is done next time.
    private var cameBack: Bool {
        passAway && UIApplication.shared.applicationState == .active && !ProcessInfo.processInfo.isMacCatalystApp
    }

    /// Upkeep you never see: search and voice indexes, backups, emptying old trash, reminders for the coming week.
    /// It used to run in the seconds after opening Keel. Now it runs as you leave and in background refresh; a Mac
    /// never leaves, so there it runs once Keel has settled.
    func quietUpkeep(_ ctx: ModelContext) async {
        let mac = ProcessInfo.processInfo.isMacCatalystApp
        let time = BackgroundTime("keel.quiet") { try? ctx.save() }
        defer { time.end() }
        let jobs: [@MainActor () async -> Void] = [
            { if Throttle.due("fg.morningplan", every: 3600) { MorningPlan.scheduleReminders() } },
            { HabitEngine.schedule(ctx: ctx) },
            { if Throttle.due("launch.meds", every: 3 * 3600) { MedEngine.scheduleAll(ctx: ctx) } },
            { if Throttle.due("fg.daywrap", every: 900) { DayWrap.reschedule(ctx: ctx) } },
            { if Throttle.due("fg.goalReminders", every: 86_400) { PeriodGoals.scheduleReminders() } },
            { if Throttle.due("backup", every: 6 * 3600) { BrainBackup.backupIfDue(ctx: ctx) } },
            { if Throttle.due("trash", every: 24 * 3600) { NoteTrash.purgeOld() } },
            { BrainIndex.shared.refresh(ctx: ctx) },
            { await VoiceVocabulary.mine(ctx) },
        ]
        for job in jobs {
            if mac { try? await Task.sleep(for: .milliseconds(250)) }
            else if UIApplication.shared.applicationState == .active { return }      // you're back: the rest waits
            guard time.has(3) else { return }                    // nearly out of time: the rest waits for next time
            await job()
        }
    }

    private func syncOnce(full: Bool) async {
        guard let container, !isSyncing else { return }
        isSyncing = true; defer { isSyncing = false; Self.step = "" }
        let ctx = container.mainContext
        passAway = leaving || UIApplication.shared.applicationState == .background
        defer { passAway = false }
        let heavy = heavyDue(full)
        let active = !passAway

        WidgetActions.applyPending(ctx: ctx)
        await SendLater.sendDue(ctx: ctx)
        if outOfTime { return stoppedEarly(heavy) }
        if full {
            // Tasks first: they're what you're looking at. Mail used to go first, so a pull waited on every account.
            await breathe("Reminders")
            await runReminderSync(ctx, time: time)
        }
        // On screen, what you can see comes first: mail, then the upkeep.
        if heavy && !active { await housekeepingBeforeMail(ctx) }
        if outOfTime { return stoppedEarly(heavy) }
        await mailPass(ctx, container: container, heavy: heavy, active: active)
        if outOfTime { return stoppedEarly(heavy) }
        if heavy && active { await housekeepingBeforeMail(ctx) }
        if !heavy && full {
            // You pulled to refresh: alerts now, the rest on leave.
            await breathe("Task alerts")
            TaskAlerts.rescheduleAll((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [])
            UserDefaults.standard.set(0, forKey: "throttle.sync.leave")      // so leaving Keel next does the upkeep
        }
        guard heavy else { if ctx.hasChanges { try? ctx.save() }; return }
        if !cameBack { await housekeepingAfterMail(ctx) }
        if outOfTime { return stoppedEarly(heavy) }
        if cameBack { UserDefaults.standard.set(0, forKey: "throttle.sync.leave") }      // finish it the next time you leave
    }

    /// Time ran out part-way. Save what's done if iPhone is still holding Keel awake, and finish the next time you leave.
    private func stoppedEarly(_ heavy: Bool) {
        if time?.isHeld == true, let ctx = container?.mainContext, ctx.hasChanges { try? ctx.save() }
        if heavy { UserDefaults.standard.set(0, forKey: "throttle.sync.leave") }
    }

    /// Between whole-library jobs: name the step (for Slow moments) and let the screen draw a frame and take your
    /// taps (Task.yield alone doesn't), longer while you're using Keel.
    /// Returns false when whole-library work should stop: you came back to Keel, or background time is up.
    @discardableResult
    private func breathe(_ name: String) async -> Bool {
        Self.step = name
        if UIApplication.shared.applicationState == .active { try? await Task.sleep(for: .milliseconds(120)) } else { await Task.yield() }
        return !cameBack && !outOfTime
    }

    private func housekeepingBeforeMail(_ ctx: ModelContext) async {
        guard await breathe("Calendar access") else { return }
        await CalendarService.shared.requestAccess()
        guard await breathe("Leave by") else { return }
        await LeaveBy.refresh()
        MeetingBuffers.refresh()                 // breathing room after meetings (if you turned it on)
        guard await breathe("Day wrap") else { return }
        DayWrap.reschedule(ctx: ctx)
        guard await breathe("Meeting autopilot") else { return }
        await MeetingAutopilot.refresh()
        guard await breathe("Location reminders") else { return }
        await LocationReminders.refresh(ctx: ctx)
        guard await breathe("Focus forecast") else { return }
        await FocusForecast.refresh(ctx: ctx)
        guard await breathe("Transition alerts") else { return }
        await TransitionAlerts.refresh()
    }

    private func mailPass(_ ctx: ModelContext, container: ModelContainer, heavy: Bool, active: Bool) async {
        // 1. Mail: download on each account (network, off the main thread while waiting), then save
        //    everything in one background batch so open screens update once instead of per message.
        let accounts = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        lastError = nil
        let syncing = Set(accounts.filter(\.isEnabled).map(\.id))
        for id in mailProblems.keys where !syncing.contains(id) { mailProblems[id] = nil }       // removed, or switched off
        await MailOutbox.flush(accounts: accounts)       // changes that didn't reach the server last time go first
        // Every account at once: this takes as long as the slowest one, not all of them added up.
        typealias Fetched = (messages: [FetchedMessage], cursor: String?)
        var downloads: [(account: MailAccount, job: Task<Fetched, Error>)] = []
        for account in accounts where account.isEnabled {
            let provider = MailProviderFactory.make(for: account), cursor = account.syncCursor
            downloads.append((account, Task { @MainActor in try await provider.fetchChanges(cursor: cursor) }))
        }
        var batches: [MailStore.Batch] = []
        var arrived: [(account: MailAccount, cursor: String?)] = []
        for (account, job) in downloads {
            do {
                let got = try await job.value
                if mailProblems[account.id] != nil { mailProblems[account.id] = nil }
                guard account.modelContext != nil else { continue }          // removed while its mail was on the way
                batches.append(MailStore.Batch(accountId: account.id, messages: got.messages))
                arrived.append((account, got.cursor))
            } catch {
                guard account.modelContext != nil else { continue }
                lastError = "\(account.address): \(error.localizedDescription)"
                if let kind = MailAccountHealth.kind(error, lastSynced: account.lastSyncedAt) {
                    let p = MailAccountProblem(id: account.id, provider: account.provider, address: account.address, kind: kind)
                    if mailProblems[account.id] != p { mailProblems[account.id] = p }
                }
            }
        }
        // Not enough time left to store it: the same mail is downloaded again next time, so none is missed.
        guard time?.has(6) ?? true else { return }
        let worker = mailStore(container)
        let newIds = await worker.upsert(batches)
        Self.pendingArrivals += newIds                           // ticked off below, once each email is dealt with
        Self.pendingAlerts += newIds
        // Only now that the mail is stored does the account move past it.
        for (account, cursor) in arrived where account.modelContext != nil {
            account.syncCursor = cursor
            account.lastSyncedAt = Date()
        }
        if outOfTime { return }
        let fresh: [EmailMessage] = newIds.isEmpty ? [] :
            ((try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { newIds.contains($0.id) }))) ?? [])

        // 1a. Muted conversations stay out of the inbox; then your smart rules run (a rule's category skips AI sorting).
        await breathe("Mail rules")
        await MutedThreads.apply(to: fresh, accounts: accounts)
        await MailRules.apply(to: fresh, accounts: accounts, ctx: ctx)
        if outOfTime { return }                                         // pendingArrivals finishes these next time
        let arrivals = fresh + emails(Self.pendingArrivals.filter { !newIds.contains($0) }, ctx)      // and any cut short before
        Self.pendingArrivals = []
        EmailToKeel.process(arrivals, accounts: accounts, ctx: ctx)     // forwarded to name+keel@… or “Task:” to yourself
        Automations.emailsArrived(arrivals, ctx: ctx)
        MailTabs.classifyInBackground(arrivals)                        // your plain-words inbox tabs
        AutoDrafts.generate(arrivals, accounts: accounts)                 // replies waiting before you open them
        Task { await ReadStatus.refresh() }                            // opens on emails you chose to track
        if heavy { MailScanners.backfillIfNeeded(ctx: ctx) }
        // Scanning mail for deliveries, receipts and trips took up to 2 s on the screen's thread for a big batch.
        // While you're in Keel, a big batch waits for the whole-library pass (when you leave); a few emails scan now.
        let deferScan = active && !heavy && arrivals.count > 8
        var toScan = arrivals
        if deferScan {
            Self.pendingScan = Self.pendingScan + arrivals.map(\.id)
            toScan = []
        } else if heavy, !Self.pendingScan.isEmpty {
            let ids = Self.pendingScan
            Self.pendingScan = []
            toScan += ((try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { ids.contains($0.id) }))) ?? [])
        }
        await breathe("Mail scanners")
        if !toScan.isEmpty { MailScanners.scan(toScan, ctx: ctx) }
        if heavy { Task { await TripScanner.backfillIfNeeded(ctx: ctx) } }   // one-time, in the background
        await breathe("Trips")
        if outOfTime { return }
        if !toScan.isEmpty { await TripScanner.scan(toScan, ctx: ctx) }
        if outOfTime { return }                                  // build 343 saved here with no time left, and iPhone closed Keel
        try? ctx.save()                                          // also stores each account's sync position, now that its mail is saved

        // 1b. Machines aren't people: automated mail the AI called important/actionable becomes an update (in the background).
        await worker.reclassifyAutomated()
        if outOfTime { return }

        // One time: sales and promotional mail already in the inbox moves to its own category.
        if !UserDefaults.standard.bool(forKey: "mail.promos.v1") {
            let since = Date().addingTimeInterval(-60 * 86_400)
            let recent = (try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isArchived && $0.receivedAt > since }))) ?? []
            for e in recent where e.category != .promotions && e.category != .calendar && MailNoise.isSalesOrPromo(e) {
                e.category = .promotions
                e.priorityScore = min(e.priorityScore, 0.2)
            }
            try? ctx.save()
            UserDefaults.standard.set(true, forKey: "mail.promos.v1")
        }

        // One time: mail the old, stricter "automated" rules pushed into Updates gets sorted again.
        if !UserDefaults.standard.bool(forKey: "mail.retriage.v2") {
            let since = Date().addingTimeInterval(-14 * 86_400)
            let recent = (try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isArchived && $0.receivedAt > since }))) ?? []
            for e in recent where e.category == .updates && !MailNoise.isAutomated(e) { e.triagedAt = nil }
            try? ctx.save()
            UserDefaults.standard.set(true, forKey: "mail.retriage.v2")
        }

        // 2. AI triage on anything new (on-device first — free). Results are written together at the end,
        //    so the inbox re-sorts once instead of flickering through every email.
        await breathe("Mail sorting")
        if outOfTime { return }
        // Only as many as this round sorts: fetching every unsorted email (thousands on a first sync) to use 5 froze
        // the screen ("Mail sorting", Slow moments build 277).
        var unsorted = FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.triagedAt == nil })
        // (A Mac never leaves the screen, so its whole-library pass sorts the big batch.)
        let few = active && !(heavy && ProcessInfo.processInfo.isMacCatalystApp)
        unsorted.fetchLimit = few ? 5 : 150
        let untriaged = (try? ctx.fetch(unsorted)) ?? []
        var updates: [MailStore.TriageUpdate] = []
        // While you're using Keel, sort in small bites (the rest follows next time); more when it's in the background.
        // While you're using Keel: 5 at a time with a pause between each, so the screen keeps answering (sorting 25
        // in a row froze it for about 20 seconds). The rest are sorted when you leave Keel, 150 at a time.
        for email in untriaged {
            if cameBack { break }
            guard time?.has(12) ?? true else { break }           // leave time for the rest of the upkeep
            if active { try? await Task.sleep(for: .milliseconds(300)) }
            guard let r = await AIRouter.shared.triage(email) else { continue }
            var category = r.category
            var priority = r.priority
            if (category == .important || category == .actionable) && MailNoise.isAutomated(email) {
                category = .updates; priority = min(r.priority, 0.3)
            }
            if category != .calendar && MailNoise.isSalesOrPromo(email) {      // sales and promotions always get their own category
                category = .promotions; priority = min(priority, 0.2)
            }
            let wantsTask = r.taskTitle != nil && (r.category == .actionable || r.category == .important)
            updates.append(MailStore.TriageUpdate(id: email.id, category: category, priority: priority, summary: r.summary,
                                                  taskTitle: wantsTask ? r.taskTitle : nil,
                                                  dueDate: wantsTask ? r.dueDateISO.flatMap { ISO8601DateFormatter.dateOnly.date(from: $0) } : nil))
            // Write category back as a label so Gmail/Outlook (and Claude Duet's connectors) see Keel's sorting.
            // In the background: waiting on Gmail/Outlook for each label made every sort take a network round trip.
            if let account = accounts.first(where: { $0.id == email.accountId }) {
                let provider = MailProviderFactory.make(for: account), messageId = email.providerMessageId, label = r.category.rawValue
                Task { try? await provider.applyLabel(messageId, label: label) }
            }
            // Big first sync: save in chunks so sorting shows up as it goes.
            if updates.count >= (active ? 200 : 40) { await worker.applyTriage(updates); updates.removeAll() }   // fewer screen refreshes while you're using Keel
        }
        if outOfTime { return }                                  // sorted again next time
        await worker.applyTriage(updates)

        // 2b. A heads-up only for VIPs and urgent mail.
        await breathe("Mail alerts")
        if outOfTime { return }
        let unseen = fresh + emails(Self.pendingAlerts.filter { !newIds.contains($0) }, ctx)
        Self.pendingAlerts = []
        await InboxBrain.notify(unseen, ctx: ctx)
    }

    private func emails(_ ids: [String], _ ctx: ModelContext) -> [EmailMessage] {
        ids.isEmpty ? [] : ((try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { ids.contains($0.id) }))) ?? [])
    }

    private func housekeepingAfterMail(_ ctx: ModelContext) async {
        guard !outOfTime else { return }
        let accounts = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        // 2c. Appointments in email (doctor, dentist, interviews…) → one-tap "Add to Calendar".
        guard await breathe("Appointments") else { return }
        await AppointmentFinder.scan(ctx: ctx)

        // 2a. Replies close "remind me if no reply" follow-ups; blocked senders are archived;
        //     mail from people on your Keep in touch list counts as contact.
        await Task.yield()
        guard await breathe("Follow-ups") else { return }
        FollowUps.check(ctx: ctx)
        Screener.archiveBlocked(ctx: ctx)
        if Throttle.due("sync.keepintouch", every: 900) { KeepInTouch.updateFromMail(ctx: ctx) }
        await Task.yield()

        // 2b. Promise tracker: commitments you made in sent mail
        guard await breathe("Promises") else { return }
        await PromiseTracker.scan(accounts: accounts, ctx: ctx)

        // 3. Apple Reminders ⇄ Keel tasks (one at a time, then duplicates are merged)
        await Task.yield()
        if Date().timeIntervalSince(lastReminderSync) > 60 { await runReminderSync(ctx, time: time) }      // not twice in one pass
        guard !outOfTime else { return }
        TaskAlerts.rescheduleAll((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [])

        // 3b. Booking link: new bookings onto your calendar; keep the open times fresh.
        guard await breathe("Booking link") else { return }
        await BookingLink.refreshIfDue()
        // 3b2. Body: Tide, Swell and Anchor from Apple Health (every 15 minutes at most; morning alert once a day).
        guard await breathe("Body") else { return }
        await BodyEngine.shared.refresh()
        // 3b2b. Focus mornings stay protected two weeks ahead.
        if ProtectMornings.on, Throttle.due("protect.refresh", every: 12 * 3600) { ProtectMornings.refresh() }
        // 3b3. A packing list for any trip starting within a week (made once).
        if Throttle.due("packing.auto", every: 6 * 3600) { await Packing.autoIfDue(ctx: ctx) }
        // 3c. Instant mail: keep Gmail and Outlook telling your server about new mail.
        guard await breathe("Mail push") else { return }
        await MailPush.refresh(ctx: ctx)

        // 4. Claude connector: apply what Claude queued, then publish a fresh snapshot
        guard await breathe("Claude actions") else { return }
        await ClaudeBridge.refresh(ctx: ctx)
        guard !outOfTime else { return }
        try? ctx.save()
        guard await breathe("Health habits") else { return }
        await HealthHabits.check(ctx: ctx)
        BreakReminders.schedule()
        guard await breathe("Briefing") else { return }
        await Briefing.refresh(ctx: ctx)
        guard await breathe("Meeting prep") else { return }
        await MeetingPrep.scheduleReminders(ctx: ctx)
        guard await breathe("Autopilot") else { return }
        await Autopilot.refresh(ctx: ctx)
        await Task.yield()
        // Heavy whole-library jobs: at most every 15 minutes, not on every pull-to-refresh.
        // Whole-library jobs: in the background (or at most every 3 hours while you're using Keel).
        let quiet = UIApplication.shared.applicationState != .active
        guard await breathe("Widgets") else { return }
        WidgetSync.update(ctx)
        guard await breathe("Spotlight") else { return }
        if Throttle.due("sync.spotlight", every: quiet ? 900 : 3 * 3600) { SpotlightIndex.refresh(ctx) }
        guard await breathe("Siri index") else { return }
        if quiet, Throttle.due("fg.siriIndex", every: 3600) { await SiriIndex.refresh(ctx: ctx) }
    }

    // MARK: Background

    static func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshId, using: nil) { task in
            // Cut short: the running round saves and stops at its next step, then the refresh reports back below.
            task.expirationHandler = { Task { @MainActor in SyncEngine.shared.hurry() } }
            Task { @MainActor in
                let time = BackgroundTime("keel.refresh")
                defer { time.end() }
                scheduleNextRefresh()
                await SyncEngine.shared.syncAll()
                if time.has(4), let ctx = SyncEngine.shared.container?.mainContext { await MedSafety.checkMissed(ctx: ctx) }   // tell someone about a missed dose
                if time.has(4), let ctx = SyncEngine.shared.container?.mainContext { await SyncEngine.shared.quietUpkeep(ctx) }
                if time.has(2) { await WaterHealth.refresh(); Drinks.scheduleWaterNudge() }      // water from other apps: re-plan today's reminders
                task.setTaskCompleted(success: SyncEngine.shared.lastError == nil)
            }
        }
    }

    /// Asks iPhone to wake Keel near a specific time (used by Send later).
    static func scheduleRefresh(at date: Date) { scheduleNextRefresh() }

    /// One pending request per app: ask for the sooner of 15 minutes or the next scheduled email.
    static func scheduleNextRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshId)
        var next = Date(timeIntervalSinceNow: 15 * 60)
        if let ctx = shared.container?.mainContext,
           let soonest = ((try? ctx.fetch(FetchDescriptor<ScheduledMail>())) ?? []).map(\.sendAt).min() {
            next = min(next, max(Date(timeIntervalSinceNow: 60), soonest))
        }
        req.earliestBeginDate = next
        try? BGTaskScheduler.shared.submit(req)
    }
}

extension ISO8601DateFormatter {
    /// "2026-12-25", in your own time zone.
    static let dateOnly = LocalDay()
}
