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
    private(set) var lastError: String?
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
        let wait = since > 10 ? 3.0 : max(3.0, 11 - since)
        pendingReminderSync?.cancel()
        pendingReminderSync = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await syncRemindersOnly()
        }
    }

    func syncRemindersOnly() async {
        guard let container else { return }
        let ctx = container.mainContext
        await runReminderSync(ctx)
        TaskAlerts.rescheduleAll((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [])
        try? ctx.save()
    }

    private var reminderSyncRunning = false
    private var lastReminderSync = Date.distantPast

    /// Only one Reminders sync at a time. Two at once each saw the same new reminder and both added it:
    /// that's where duplicate tasks came from.
    private func runReminderSync(_ ctx: ModelContext) async {
        guard !reminderSyncRunning else { return }
        reminderSyncRunning = true
        defer { reminderSyncRunning = false; lastReminderSync = Date() }
        let tasks = (try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? []
        await CalendarService.shared.syncReminders(tasks: tasks, insert: { ctx.insert($0) }, delete: { ctx.delete($0) })
        TaskDedupe.run(ctx: ctx)
        try? ctx.save()
    }

    /// Asked to sync while a sync is already running (say, new mail arrived mid-sync): run once more after,
    /// instead of dropping the request, so that mail isn't left waiting for the next scheduled sync.
    @ObservationIgnored private var syncAgain = false

    /// Everything: mail plus all the housekeeping. Pull to refresh, launch and background wake-ups use this.
    func syncAll() async { await run(mailOnly: false) }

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
            await syncOnce(full: full)
        } while syncAgain && rounds < 3
    }

    /// The jobs that touch the whole library (reminders, every task's alerts, widgets, Spotlight, scans…).
    /// They used to run on every new email, on the same thread that draws the screen: the lag while scrolling.
    /// Now: when you ask (pull to refresh), at launch, in the background, or at most every 10 minutes.
    private func heavyDue(_ full: Bool) -> Bool {
        let inBackground = UIApplication.shared.applicationState != .active
        if full || inBackground { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "throttle.sync.heavy"); return true }
        return Throttle.due("sync.heavy", every: 600)
    }

    private func syncOnce(full: Bool) async {
        guard let container, !isSyncing else { return }
        isSyncing = true; defer { isSyncing = false }
        let ctx = container.mainContext
        let heavy = heavyDue(full)
        let active = UIApplication.shared.applicationState == .active

        WidgetActions.applyPending(ctx: ctx)
        await SendLater.sendDue(ctx: ctx)
        if heavy { await housekeepingBeforeMail(ctx) }
        await mailPass(ctx, container: container, heavy: heavy, active: active)
        guard heavy else { try? ctx.save(); return }
        await housekeepingAfterMail(ctx)
    }

    private func housekeepingBeforeMail(_ ctx: ModelContext) async {
        await CalendarService.shared.requestAccess()
        await LeaveBy.refresh()
        MeetingBuffers.refresh()                 // breathing room after meetings (if you turned it on)
        DayWrap.reschedule(ctx: ctx)
        await MeetingAutopilot.refresh()
        await LocationReminders.refresh(ctx: ctx)
        await FocusForecast.refresh(ctx: ctx)
        await TransitionAlerts.refresh()
    }

    private func mailPass(_ ctx: ModelContext, container: ModelContainer, heavy: Bool, active: Bool) async {
        // 1. Mail: download on each account (network, off the main thread while waiting), then save
        //    everything in one background batch so open screens update once instead of per message.
        let accounts = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        await MailOutbox.flush(accounts: accounts)       // changes that didn't reach the server last time go first
        var batches: [MailStore.Batch] = []
        for account in accounts where account.isEnabled {
            do {
                let provider = MailProviderFactory.make(for: account)
                let (msgs, cursor) = try await provider.fetchChanges(cursor: account.syncCursor)
                batches.append(MailStore.Batch(accountId: account.id, messages: msgs))
                account.syncCursor = cursor
                account.lastSyncedAt = Date()
            } catch {
                lastError = "\(account.address): \(error.localizedDescription)"
            }
        }
        let worker = mailStore(container)
        let newIds = await worker.upsert(batches)
        let fresh: [EmailMessage] = newIds.isEmpty ? [] :
            ((try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { newIds.contains($0.id) }))) ?? [])

        // 1a. Muted conversations stay out of the inbox; then your smart rules run (a rule's category skips AI sorting).
        await MutedThreads.apply(to: fresh, accounts: accounts)
        await MailRules.apply(to: fresh, accounts: accounts, ctx: ctx)
        EmailToKeel.process(fresh, accounts: accounts, ctx: ctx)        // forwarded to name+keel@… or “Task:” to yourself
        Automations.emailsArrived(fresh, ctx: ctx)
        MailTabs.classifyInBackground(fresh)                           // your plain-words inbox tabs
        AutoDrafts.generate(fresh, accounts: accounts)                 // replies waiting before you open them
        Task { await ReadStatus.refresh() }                            // opens on emails you chose to track
        if heavy { MailScanners.backfillIfNeeded(ctx: ctx) }
        MailScanners.scan(fresh, ctx: ctx)
        if heavy { Task { await TripScanner.backfillIfNeeded(ctx: ctx) } }   // one-time, in the background
        await TripScanner.scan(fresh, ctx: ctx)
        try? ctx.save()                                          // also stores each account's sync position, now that its mail is saved

        // 1b. Machines aren't people: automated mail the AI called important/actionable becomes an update (in the background).
        await worker.reclassifyAutomated()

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
        let untriaged = (try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.triagedAt == nil }))) ?? []
        var updates: [MailStore.TriageUpdate] = []
        // While you're using Keel, sort in small bites (the rest follows next time); more when it's in the background.
        for email in untriaged.prefix(active ? 25 : 150) {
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
            if let account = accounts.first(where: { $0.id == email.accountId }) {
                try? await MailProviderFactory.make(for: account).applyLabel(email.providerMessageId, label: r.category.rawValue)
            }
            // Big first sync: save in chunks so sorting shows up as it goes.
            if updates.count >= 40 { await worker.applyTriage(updates); updates.removeAll() }
        }
        await worker.applyTriage(updates)

        // 2b. A heads-up only for VIPs and urgent mail.
        await InboxBrain.notify(fresh, ctx: ctx)
    }

    private func housekeepingAfterMail(_ ctx: ModelContext) async {
        let accounts = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        // 2c. Appointments in email (doctor, dentist, interviews…) → one-tap "Add to Calendar".
        await AppointmentFinder.scan(ctx: ctx)

        // 2a. Replies close "remind me if no reply" follow-ups; blocked senders are archived;
        //     mail from people on your Keep in touch list counts as contact.
        await Task.yield()
        FollowUps.check(ctx: ctx)
        Screener.archiveBlocked(ctx: ctx)
        if Throttle.due("sync.keepintouch", every: 900) { KeepInTouch.updateFromMail(ctx: ctx) }
        await Task.yield()

        // 2b. Promise tracker: commitments you made in sent mail
        await PromiseTracker.scan(accounts: accounts, ctx: ctx)

        // 3. Apple Reminders ⇄ Keel tasks (one at a time, then duplicates are merged)
        await Task.yield()
        await runReminderSync(ctx)
        TaskAlerts.rescheduleAll((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [])

        // 3b. Booking link: new bookings onto your calendar; keep the open times fresh.
        await BookingLink.refreshIfDue()
        // 3b2. Body: Tide, Swell and Anchor from Apple Health (every 15 minutes at most; morning alert once a day).
        await BodyEngine.shared.refresh()
        // 3b2b. Focus mornings stay protected two weeks ahead.
        if ProtectMornings.on, Throttle.due("protect.refresh", every: 12 * 3600) { ProtectMornings.refresh() }
        // 3b3. A packing list for any trip starting within a week (made once).
        if Throttle.due("packing.auto", every: 6 * 3600) { await Packing.autoIfDue(ctx: ctx) }
        // 3c. Instant mail: keep Gmail and Outlook telling your server about new mail.
        await MailPush.refresh(ctx: ctx)

        // 4. Claude connector: apply what Claude queued, then publish a fresh snapshot
        await ClaudeBridge.applyQueuedActions(ctx: ctx)
        try? ctx.save()
        await HealthHabits.check(ctx: ctx)
        BreakReminders.schedule()
        await Briefing.refresh(ctx: ctx)
        await MeetingPrep.scheduleReminders(ctx: ctx)
        await Autopilot.refresh(ctx: ctx)
        await Task.yield()
        // Heavy whole-library jobs: at most every 15 minutes, not on every pull-to-refresh.
        if Throttle.due("sync.snapshot", every: 900) { await ClaudeBridge.uploadSnapshot(ctx: ctx) }
        WidgetSync.update(ctx)
        if Throttle.due("sync.spotlight", every: 900) { SpotlightIndex.refresh(ctx) }
    }

    // MARK: Background

    static func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshId, using: nil) { task in
            Task { @MainActor in
                scheduleNextRefresh()
                await SyncEngine.shared.syncAll()
                if let ctx = SyncEngine.shared.container?.mainContext { await MedSafety.checkMissed(ctx: ctx) }   // tell someone about a missed dose
                await WaterHealth.refresh(); Drinks.scheduleWaterNudge()      // water from other apps: re-plan today's reminders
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
    static let dateOnly: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]; return f
    }()
}
