import SwiftUI
import SwiftData
import CoreData
import CoreSpotlight
import UserNotifications

@main
struct KeelApp: App {
    @UIApplicationDelegateAdaptor(KeelAppDelegate.self) private var appDelegate
    let container = KeelStore.container
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        DemoData.prepare()                      // -KeelDemo YES: made-up data, no sign-ins (debug builds only)
        #endif
        PaletteCache.syncFromSettings()         // theme colors in memory before the first screen draws
        KeelChrome.apply()                      // serif large titles everywhere, matching Keel's type
        SyncEngine.registerBackgroundTasks()
        WidgetActions.startListening()          // widget check-offs land at once while Keel is open
        MailRevision.startListening()           // the Inbox redraws its list only when mail actually changed
        UNUserNotificationCenter.current().delegate = NotificationHandler.shared
        TaskAlerts.registerCategories()
        KeelDiagnostics.shared.start()
        LagWatch.shared.start()                 // notes any stutter over 120 ms and where (Settings → Data & Storage)
        // Opening fast: only what the first screen needs runs before it draws. The rest waits a moment, so the
        // first frame and your first taps never queue behind setup.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            WatchBridge.shared.activate()
            if !KeelRuntime.isTesting {
                KeelTips.configure()                 // one-time tips that explain features where you use them
                KeychainStore.moveToICloudKeychain() // AI keys and sign-ins follow you to your Mac and iPad (once)
            }
            if Throttle.due("launch.reminders", every: 6 * 3600) {
                if !UserDefaults.standard.bool(forKey: Prefs.reviewReminderOff) { WeeklyReview.scheduleReminder() }
                if !UserDefaults.standard.bool(forKey: "dayReview.off") { DayReviewView.scheduleReminder() }
                Journal.scheduleReminder()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(KeelTextSizeModifier())
                .environment(SyncEngine.shared)
                .environment(ShutdownManager.shared)
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "mailto" {
                        MailRouter.shared.pending = ComposeDraft.mailto(url)
                    } else if AppRouter.shared.handle(url) {
                        // opened from a widget or Live Activity
                    } else {
                        OAuthManager.shared.handleRedirect(url)
                    }
                }
                .task {
                    // Task, focus, habit and promise alerts all need this once.
                    #if DEBUG
                    if KeelRuntime.isDemo { await DemoData.seedEvents(); SyncEngine.shared.configure(container: container); return }   // nothing real: no sync, no prompts
                    #endif
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                    SyncEngine.shared.configure(container: container)
                    try? await Task.sleep(for: .milliseconds(600))     // the first screen draws and answers taps first
                    if !KeelRuntime.isTesting {
                        SettingsSync.shared.start()                          // your settings on every device
                        MailAccountSync.adopt(ctx: container.mainContext)    // mail accounts added on your other devices
                        MailAccountSync.publish(ctx: container.mainContext)
                    }
                    // Medication alerts read every dose you've logged; once a few hours is plenty (and on any change).
                    if Throttle.due("launch.meds", every: 3 * 3600) { MedEngine.scheduleAll(ctx: container.mainContext) }
                    // Asks once for full-screen task alarms, but never on top of onboarding or What's new.
                    let d = UserDefaults.standard
                    if TaskAlarms.globalOn, d.bool(forKey: "onboarding.done"), d.string(forKey: Discover.seenKey) == Discover.version {
                        _ = await TaskAlarms.authorize()
                    }
                    BreakReminders.schedule()
                    try? await Task.sleep(for: .seconds(1))             // let the first screen settle before the big sync
                    if Throttle.due("dedupe", every: 600) { TaskDedupe.run(ctx: container.mainContext) }   // duplicates left by older builds
                    await SyncEngine.shared.syncMail()                   // new mail now; housekeeping only if 10+ minutes since the last
                    SyncEngine.scheduleNextRefresh()
                    try? await Task.sleep(for: .seconds(2))
                    HTMLMailView.prewarm()                               // the first email you open shows at once
                }
        }
        .modelContainer(container)
        .commands { KeelCommands() }          // menu bar on Mac (and keyboard shortcuts on iPad)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Only what you'd notice is missing runs at once; everything else waits until Keel has drawn and
                // then runs one small job at a time, each at most every few minutes (coming back to Keel used to run
                // fifteen jobs on the screen's thread at once: the stutter on every return).
                WidgetActions.applyPending(ctx: container.mainContext)   // taps on interactive widgets
                Task { await KeelServer.refreshAccess() }        // a tester may have just been turned on for Claude (≤ every 10 min)
                if Throttle.due("crew.sync", every: 300) { Task { await Crew.sync() } }   // invites waiting, spaces joined elsewhere
                ShutdownManager.shared.restoreAfterRelaunch(ctx: container.mainContext)   // focus that ran while Keel was closed
                ShutdownManager.shared.refreshAuthorization()       // Screen Time permission, as iOS sees it now
                if Throttle.due("blocks.ensure", every: 900) { ScheduledBlocks.shareSelection(); ScheduledBlocks.ensureRunning() }   // scheduled blocks iOS may have dropped
                if Throttle.due("routine.alarms", every: 3600) { RoutineAlarms.refresh(); RoutinePopUps.refresh() }
                #if !targetEnvironment(macCatalyst)
                // Ask for alarm permission while Keel is on screen (iPhone won't show the prompt from the background).
                if TaskAlarms.globalOn, !UserDefaults.standard.bool(forKey: "alarms.asked") {
                    UserDefaults.standard.set(true, forKey: "alarms.asked")
                    Task { if await TaskAlarms.authorize() { TaskAlerts.rescheduleAll((try? container.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? [], force: true) } }
                }
                #endif
                #if !targetEnvironment(macCatalyst)
                FocusActivityMusic.installLockScreenControls()           // Lock Screen music buttons during focus
                #endif
                MeetingAutopilot.syncActivity()                         // Lock Screen timer for a meeting in progress
                KeyboardVoiceSession.shared.keelOpened()                 // keyboard mic ready without a trip to Keel (if chosen)
                Task { await WaterHealth.refresh(); Drinks.scheduleWaterNudge(); WaterHealth.startObserving() }   // HidrateSpark, Apple Watch and other apps' water, live while Keel runs
                // Shared items and the morning rollover: right after the first frame, they change what's on screen.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard UIApplication.shared.applicationState == .active else { return }
                    let ctx = container.mainContext
                    LinkSaver.importShared(into: ctx)                   // links saved from Safari's share sheet
                    SafariHighlights.importQueued(ctx: ctx)             // highlights saved with the Safari extension
                    LinkSaver.importSharedNotes(into: ctx)              // text/images shared from Notes, Messages, Photos…
                    Task { await SharedRecordings.importPending(ctx: ctx) }   // recordings shared in → meeting notes
                    // Changes made in Reminders or on another device while you were away: in now, not 5 seconds later.
                    if Throttle.due("fg.reminders.quick", every: 20) { Task { await SyncEngine.shared.syncRemindersOnly() } }
                    MorningRollover.runIfDue(ctx: ctx)                  // opt-in: yesterday's leftovers move to today
                    if UserDefaults.standard.bool(forKey: "onboarding.done") { MorningPlan.openIfDue() }   // the day starts with a plan
                    await MailNoise.warmUp()                            // the Inbox opens without sorting every email first
                }
                // Housekeeping waits until Keel has settled, so opening it is instant, and each job runs only occasionally.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2.5))
                    guard UIApplication.shared.applicationState == .active else { return }
                    let ctx = container.mainContext
                    // One small job at a time with a pause between, so a tap or a swipe never waits behind them.
                    func breathe() async { try? await Task.sleep(for: .milliseconds(250)) }
                    if Throttle.due("fg.reminders", every: 120) { SyncEngine.shared.scheduleReminderSync() }   // ticks made in Reminders while away
                    await breathe(); if Throttle.due("fg.morningplan", every: 3600) { MorningPlan.scheduleReminders() }   // "Plan your day" for the coming week
                    await breathe(); if Throttle.due("fg.timezone", every: 900) { TaskTimeZone.adjustIfMoved(ctx: ctx) }   // travelled: date-only tasks stay on their day
                    await breathe(); if Throttle.due("fg.daywrap", every: 900) { DayWrap.reschedule(ctx: ctx) }            // tonight's wrap-up, up to date
                    await breathe(); if Throttle.due("fg.habits", every: 900) { await HealthHabits.check(ctx: ctx) }
                    await breathe(); if Throttle.due("fg.missedDose", every: 600) { await MedSafety.checkMissed(ctx: ctx) }
                    // (Siri's index of your tasks, pages and routines is refreshed by background sync, not while you're using Keel.)
                    await breathe(); if Throttle.due("fg.themeRoll", every: 3600) { ThemeDays.rollForward(ctx: ctx) }    // a missed theme day waits for next week
                    if Throttle.due("fg.goalReminders", every: 86_400) { PeriodGoals.scheduleReminders() }               // set the week's, month's, year's goals
                    await breathe(); await KeelFocusFilter.syncCurrent()
                    await breathe(); await ReadStatus.refresh()          // who opened your tracked emails (every 5 min at most)
                    if Throttle.due("dedupe", every: 600) { TaskDedupe.run(ctx: ctx) }
                    if Throttle.due("meeting.recover", every: 1800) { await MeetingRecovery.runIfNeeded(ctx: ctx) }   // a meeting cut off mid-recording
                    await breathe(); WeeklyDigest.makeIfDue(ctx: ctx)
                    await breathe(); SmartTemplates.runScheduled(ctx: ctx)
                    await breathe(); OvernightAgent.runIfDue(ctx: ctx)
                    await breathe(); Coach.weeklyIfDue(ctx: ctx)
                    try? await Task.sleep(for: .seconds(1.5))
                    BrainIndex.shared.refresh(ctx: ctx)                 // only what changed, at most every 2 minutes
                    await breathe(); await VoiceVocabulary.mine(ctx)     // names and terms you use, for Keel Voice (at most daily)
                    await breathe(); if Throttle.due("backup", every: 6 * 3600) { BrainBackup.backupIfDue(ctx: ctx) }
                    await breathe(); if Throttle.due("trash", every: 24 * 3600) { NoteTrash.purgeOld() }
                    await breathe(); if MarkdownMirror.isOn, Throttle.due("mdpull", every: 600) { _ = MarkdownMirror.pull(ctx: ctx) }
                    if Throttle.due("spaces.changes", every: 600) { await SpaceChanges.check() }
                    await breathe(); if Throttle.due("mail.adopt", every: 300) { MailAccountSync.adopt(ctx: ctx) }                     // sign-ins may arrive from iCloud Keychain a little later     // "Sam updated Groceries"
                }
            }
            if phase == .background {
                SyncEngine.shared.syncOnLeave()                          // whole-library jobs now, not while you're using Keel
                // Save now, after open pages have stored what was just typed, so nothing waits on autosave
                // (iPhone may close Keel while it's in the background).
                Task { @MainActor in try? container.mainContext.save() }
                WidgetSync.updateNow(container.mainContext)
                if MarkdownMirror.isOn { MarkdownMirror.sync(ctx: container.mainContext) }   // Markdown copy of changed pages
                AppLock.shared.lockIfEnabled()
            }
        }

        // Mac and iPad: pages, emails and the Quick window in their own windows.
        WindowGroup("Page", id: "note", for: UUID.self) { $id in
            NoteWindow(id: id)
                .modifier(KeelTextSizeModifier())
                .environment(SyncEngine.shared)
                .environment(ShutdownManager.shared)
        }
        .modelContainer(container)
        WindowGroup("Email", id: "mail", for: String.self) { $id in
            EmailWindow(id: id)
                .modifier(KeelTextSizeModifier())
                .environment(SyncEngine.shared)
                .environment(ShutdownManager.shared)
        }
        .modelContainer(container)
        WindowGroup("Quick", id: "quick") {
            QuickWindowView()
                .modifier(KeelTextSizeModifier())
                .environment(SyncEngine.shared)
                .environment(ShutdownManager.shared)
        }
        .modelContainer(container)
    }
}

/// Keel's data. Two stores in the App Group:
///  • default.store: your own content (tasks, notes, habits, goals, meds, food…). With iCloud sync on, it syncs
///    through your private iCloud database, so every iPhone, iPad and Mac signed in to your Apple Account matches.
///  • mail.store: the mail cache and things scanned from mail (bills, trips, promises). Each device builds its own
///    from your mail accounts, so nothing is scanned twice and iCloud isn't filled with email.
@MainActor enum KeelStore {
    static let cloudID = "iCloud.com.briangreenejr.keel"
    static let syncKey = "icloud.sync"                 // turned on when you sign in; takes effect next launch
    static let splitKey = "store.split.v1"
    static var syncWanted: Bool { UserDefaults.standard.bool(forKey: syncKey) }
    /// Whether this build carries the iCloud entitlements. CloudKit stops the app outright when they're missing,
    /// so a build made without them (ci_post_clone.sh with KEEL_ICLOUD unset) must never start it, even with sync on.
    static var cloudKitAvailable: Bool { Bundle.main.object(forInfoDictionaryKey: "KeelCloudKit") as? Bool == true }
    /// What actually happened at launch: "on", "off", or why sync couldn't start.
    static private(set) var syncState = "off"

    static let syncedTypes: [any PersistentModel.Type] = [
        TaskItem.self, Note.self, NoteAttachment.self, Habit.self, HabitStack.self, HabitLog.self, FocusSession.self, Goal.self,
        SavedLink.self, TimeEntry.self, IdealBlock.self, OdysseyPath.self, Person.self, CheckIn.self, TaskTemplate.self, Countdown.self,
        Project.self, Snippet.self, MailRule.self, Medication.self, MedDose.self, TaskAttachment.self, SmartList.self, FoodProduct.self, FoodEntry.self,
    ]
    static let localTypes: [any PersistentModel.Type] = [
        MailAccount.self, EmailMessage.self, Commitment.self, FollowUp.self, SenderRule.self, ScheduledMail.self, Subscription.self,
        Delivery.self, Reservation.self, Suggestion.self, SenderScore.self,
    ]

    static let container: ModelContainer = {
        let all = Schema(syncedTypes + localTypes)
        // Lives in the App Group so widgets / intents extensions can read it too.
        let group = ModelConfiguration.GroupContainer.identifier("group.com.briangreenejr.keel")
        let single = ModelConfiguration(schema: all, groupContainer: group, cloudKitDatabase: .none)
        KeelBackup.applyPendingRestore(storeURL: single.url)       // finish a restore picked last session

        let mailURL = single.url.deletingLastPathComponent().appendingPathComponent("mail.store")
        // First launch with two stores: copy today's store so the mail side keeps your accounts and cache.
        if !UserDefaults.standard.bool(forKey: splitKey) {
            copyStore(from: single.url, to: mailURL)
        }
        // A copied store keeps the original's identity; two stores with the same ID get mixed up
        // ("Failed to find entity for this object in the schema"). Give the mail store its own.
        giveOwnIdentity(mailURL, unlike: single.url)
        KeelAccount.adoptExistingAccount()                       // a new device on your Apple Account signs itself in
        let wantCloud = syncWanted && cloudKitAvailable
        do {
            let content = ModelConfiguration("Content", schema: Schema(syncedTypes), url: single.url,
                                             cloudKitDatabase: wantCloud ? .private(cloudID) : .none)
            let mail = ModelConfiguration("Mail", schema: Schema(localTypes), url: mailURL, cloudKitDatabase: .none)
            let c = try ModelContainer(for: all, configurations: content, mail)
            UserDefaults.standard.set(true, forKey: splitKey)
            StoreIndexes.ensureSoon([single.url, mailURL])     // lists straight from an index: no freezes, no temp files
            syncState = wantCloud ? "on" : syncWanted ? "iCloud sync isn't available in this build" : "off"
            return c
        } catch {
            syncState = "Couldn't start iCloud sync: \(error.localizedDescription)"
            print("KeelStore:", error)
            if wantCloud {
                // Try again without iCloud so Keel still opens with all your data.
                let content = ModelConfiguration("Content", schema: Schema(syncedTypes), url: single.url, cloudKitDatabase: .none)
                let mail = ModelConfiguration("Mail", schema: Schema(localTypes), url: mailURL, cloudKitDatabase: .none)
                if let c = try? ModelContainer(for: all, configurations: content, mail) {
                    UserDefaults.standard.set(true, forKey: splitKey)
                    StoreIndexes.ensureSoon([single.url, mailURL])
                    return c
                }
            }
            if let c = try? ModelContainer(for: all, configurations: single) { return c }
            // Never crash on launch: open an empty, temporary store and show what went wrong.
            loadError = "Keel couldn't open your data (\(error.localizedDescription)). Nothing has been deleted. Send this message to support."
            return try! ModelContainer(for: all, configurations: ModelConfiguration(schema: all, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        }
    }()

    /// Shown at the top of the app if the data couldn't be opened, instead of crashing.
    static private(set) var loadError: String?

    private static func giveOwnIdentity(_ url: URL, unlike other: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path), fm.fileExists(atPath: other.path),
              var meta = try? NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: url, options: nil),
              let otherMeta = try? NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: other, options: nil),
              let id = meta[NSStoreUUIDKey] as? String, id == otherMeta[NSStoreUUIDKey] as? String else { return }
        meta[NSStoreUUIDKey] = UUID().uuidString
        try? NSPersistentStoreCoordinator.setMetadata(meta, forPersistentStoreOfType: NSSQLiteStoreType, at: url, options: nil)
    }

    /// Copies a SQLite store and its side files (-wal, -shm) before either is opened.
    private static func copyStore(from: URL, to: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { return }
        for suffix in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: from.path + suffix), dst = URL(fileURLWithPath: to.path + suffix)
            if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: dst) }
        }
    }
}

/// Sends a section that isn't in your tab bar to a sheet. Only this empty view re-runs when the tab changes.
private struct HiddenTabGuard: View {
    let items: [String]
    @Binding var hiddenSection: HiddenSection?
    private var router = AppRouter.shared

    init(items: [String], hiddenSection: Binding<HiddenSection?>) {
        self.items = items
        _hiddenSection = hiddenSection
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: router.tab) { old, new in
                guard let id = TabBarConfig.id(for: new), !items.contains(id) else { return }
                router.tab = items.contains(TabBarConfig.id(for: old) ?? "") ? old : .today
                hiddenSection = HiddenSection(id: id)
            }
    }
}

struct RootView: View {
    @State private var router = AppRouter.shared
    @State private var showCommandBar = false
    @State private var mailRouter = MailRouter.shared
    @AppStorage("onboarding.done") private var onboarded = false
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage("accent") private var accentName = "indigo"
    @AppStorage(KeelLook.key) private var lookRaw = KeelLook.chart.rawValue      // Chart Table is Keel's own look
    @AppStorage(KeelLook.fontKey) private var fontRaw = KeelFontStyle.system.rawValue
    @State private var appLock = AppLock.shared
    @State private var savePoints = SavePointCenter.shared
    @Environment(\.scenePhase) private var phase

    enum Tab: Hashable { case today, inbox, calendar, tasks, notes, settings, tool(String) }
    @AppStorage(TabBarConfig.revKey) private var tabBarRev = 0
    @AppStorage(SidebarStyle.key) private var sidebarHidden = false
    @State private var hiddenSection: HiddenSection?
    @AppStorage(Binnacle.key) private var binnacleOn = true
    @AppStorage(MacDesk.key) private var macDeskOn = true

    private func openTask(_ id: UUID) -> TaskItem? {
        try? KeelStore.container.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
    }
    private func openNote(_ id: UUID) -> Note? {
        try? KeelStore.container.mainContext.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first
    }

    private var tabBarItems: [String] { _ = tabBarRev; return TabBarConfig.items }
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Only where there's a sidebar (Mac, and iPad at full width). Never on iPhone.
    private var showsSidebarSettings: Bool { UIDevice.current.userInterfaceIdiom != .phone && sizeClass == .regular }

    /// iPhone in a nautical look: the Binnacle (floating bar + Log). Otherwise the system tab bar / sidebar.
    @ViewBuilder private var shell: some View {
        let _ = binnacleOn          // redraw when the setting changes
        let _ = macDeskOn
        if Binnacle.isOn {
            BinnacleShell(router: router, items: tabBarItems)
        } else if MacDesk.isOn {
            MacDeskShell(router: router, items: tabBarItems)          // Mac: sidebar, section, panel beside it
        } else {
            TabView(selection: $router.tab) {
            // Your tab bar (Settings → Look & Feel → Tab bar).
            ForEach(tabBarItems, id: \.self) { id in
                SwiftUI.Tab(TabBarConfig.title(id), systemImage: TabBarConfig.icon(id), value: TabBarConfig.value(id)) { TabBarConfig.content(id) }
            }
            // Mac and iPad: Settings sits at the bottom of the sidebar. iPhone uses the gear on each tab.
            // Left out of the iPhone tab bar entirely: a sixth tab pushes Notes behind "More".
            if showsSidebarSettings {
                SwiftUI.Tab("Settings", systemImage: "gearshape", value: Tab.settings) { AccountsView() }
                    .tabPlacement(.sidebarOnly)
            }
        }
            .modifier(SidebarStyle(hidden: sidebarHidden && showsSidebarSettings))   // tabs on iPhone; a sidebar on Mac and iPad (hideable)
            // Focus lives above the tab bar (like Music's mini-player): always one tap away, shows the live timer.
            .modifier(FocusBarSetting { router.showFocus = true })
        }
    }

    var body: some View {
        let _ = PaletteCache.sync(accent: accentName, look: lookRaw)      // theme colors kept in memory (refreshed when you change them)
        shell
        .onChange(of: showsSidebarSettings) { _, shown in if !shown && router.tab == .settings { router.tab = .today } }

        // A section you took out of the tab bar still opens (from a link, widget or ⌘-shortcut), as a sheet.
        // Watched from a tiny background view, so switching tabs doesn't redraw this whole shell
        // (every overlay, sheet and banner below) on each tap.
        .background { HiddenTabGuard(items: tabBarItems, hiddenSection: $hiddenSection) }
        .sheet(item: $hiddenSection) { HiddenSectionSheet(sectionId: $0.id) }
        // Handoff: pick up the page or task you had open on another device.
        .onContinueUserActivity(KeelHandoff.noteType) { a in
            if let s = a.userInfo?["id"] as? String, let id = UUID(uuidString: s) { router.tab = .notes; router.openNoteId = id }
        }
        .onContinueUserActivity(KeelHandoff.taskType) { a in
            if let s = a.userInfo?["id"] as? String, let id = UUID(uuidString: s) { router.openTaskId = id }
        }
        .overlay(alignment: .bottom) { UndoToast() }
        .modifier(AppWideExtras())                                   // shake to undo, routine player, banners
        .overlay { EveningCalm() }                                   // warmer after sunset
        // Top banners float over the screen. As safe-area insets wrapping the whole TabView they changed every tab's
        // layout (one even added its default gap while empty), so each tab's bar and title re-settled after
        // appearing: the "snap into place" on every switch.
        .overlay(alignment: .top) {
            if let err = KeelStore.loadError {
                Text(err).font(DS.Font.caption).foregroundStyle(.white).padding(10).frame(maxWidth: .infinity)
                    .background(.red.gradient).textSelection(.enabled)
            }
        }
        .overlay(alignment: .top) { AccountSyncBanner() }       // "Welcome back" on a new device
        .overlay(alignment: .top) {
            if let p = savePoints.showing {
                SavePointBanner(point: p, resume: {
                    withAnimation(DS.spring) { savePoints.showing = nil }
                    SavePoints.resume(p, ctx: KeelStore.container.mainContext)
                }, dismiss: {
                    withAnimation(DS.spring) { savePoints.showing = nil }
                })
                .transition(.move(edge: .top).combined(with: .opacity))
                .padding(.top, 4)
            }
        }
        .onChange(of: phase) { _, p in
            if p == .background { savePoints.showing = nil; SavePoints.didEnterBackground() }
            if p == .active {
                Task { await KeelAccount.shared.checkCredential() }      // signed in on another device meanwhile
                ClaudeBridge.openPendingDrafts()
                Task { try? await Task.sleep(for: .seconds(4)); if Throttle.due("team.news", every: 600) { await TeamAPI.checkForNews() } }
            }   // drafts Claude left; team news for you      // a draft email or text Claude left for you to check and send
            if p == .active, let sp = SavePoints.pendingResume() {
                UserDefaults.standard.removeObject(forKey: SavePoints.awayKey)
                withAnimation(DS.spring) { savePoints.showing = sp }
            }
        }
        .modifier(RouterSheets(router: router, mailRouter: mailRouter))
        .modifier(OpenItemSheets(router: router))
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { if !$0 { onboarded = true } })) { OnboardingFlow() }
        .modifier(WhatsNewModifier())
        .preferredColorScheme(KeelLook(rawValue: lookRaw)?.scheme ?? (appearance == "light" ? .light : appearance == "dark" ? .dark : nil))
        .fontDesign(KeelFontStyle(rawValue: fontRaw)?.design ?? .default)
        .tint(Theme(rawValue: accentName)?.color ?? DS.Palette.accent)
        .id(accentName + lookRaw)          // redraw everything with the new accent
        // Superhuman-style universal command bar: ⌘K on a keyboard
        .overlay(alignment: .top) {
            if showCommandBar || router.showCapture {
                CommandBar(isPresented: Binding(get: { showCommandBar || router.showCapture },
                                                set: { if !$0 { showCommandBar = false; router.showCapture = false } }))
            }
        }
        .background(
            Button("") { showCommandBar.toggle() }
                .keyboardShortcut("k", modifiers: .command).hidden()
        )
        .overlay {
            if appLock.isLocked { LockScreen().transition(.opacity) }
            else if AppLock.isEnabled && phase != .active { PrivacyCover() }
        }
    }
}

/// Every screen the app can open from anywhere (widgets, Siri, shortcuts, the menu bar), kept out of RootView's
/// body so the compiler can check it quickly.
private struct RouterSheets: ViewModifier {
    @Bindable var router: AppRouter
    @Bindable var mailRouter: MailRouter

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $router.showFocus) { NavigationStack { FocusView() } }
            .sheet(item: $router.textDraft) { TextComposerView(draft: $0) }
            .sheet(item: $router.mailHandoff) { MailHandoffSheet(draft: $0) }
            .sheet(item: $router.teamInvite) { TeamJoinView(invite: $0) }
            .sheet(item: $router.openTeamBoard) { ref in NavigationStack { TeamBoardView(ref: ref) } }
            .sheet(item: $mailRouter.pending) { ComposeView(draft: $0) }
            .sheet(isPresented: $router.showSearch) { NavigationStack { SearchView() } }
            .sheet(isPresented: $router.showSettings) { AccountsView() }
            .sheet(isPresented: $router.showPlan) { PlanRitualView() }
            .modifier(MoreRouterSheets(router: router))
            .fullScreenCover(isPresented: $router.showVoiceSession) { NavigationStack { VoiceSessionView() } }
            .sheet(isPresented: $router.showQuickReplies) { NavigationStack { QuickRepliesView() } }
            .sheet(isPresented: $router.showCaptain) { NavigationStack { AssistantView(fromWheel: true) } }
            .fullScreenCover(item: Binding(get: { router.pauseApp.map { PauseItem(app: $0) } }, set: { router.pauseApp = $0?.app })) { p in PauseView(app: p.app) }
    }
}

/// A task or page opened from a widget, Spotlight or the menu bar.
private struct OpenItemSheets: ViewModifier {
    @Bindable var router: AppRouter

    private func openTask(_ id: UUID) -> TaskItem? {
        try? KeelStore.container.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
    }
    private func openNote(_ id: UUID) -> Note? {
        try? KeelStore.container.mainContext.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { router.openTaskId.flatMap { id in openTask(id) } }, set: { if $0 == nil { router.openTaskId = nil } })) { t in
                NavigationStack { TaskDetailView(task: t) }
            }
            .sheet(item: Binding(get: { router.openNoteId.flatMap { id in openNote(id) } }, set: { if $0 == nil { router.openNoteId = nil } })) { n in
                NavigationStack { NoteOrCanvas(note: n) }
            }
            // Tapping a Keel result in iPhone search
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2, let uuid = UUID(uuidString: parts[1]) else { return }
                if parts[0] == "task" { router.openTaskId = uuid } else { router.openNoteId = uuid }
            }
    }
}

private struct MoreRouterSheets: ViewModifier {
    @Bindable var router: AppRouter

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $router.showAutopilot) { NavigationStack { AutopilotView() } }
            .sheet(isPresented: $router.showRecorder) { NavigationStack { MeetingRecorderView(autoStart: true) } }
            .sheet(isPresented: $router.showReview) { NavigationStack { WeeklyReviewView() } }
            .sheet(isPresented: $router.showMoney) { NavigationStack { SubscriptionsView() } }
            .sheet(isPresented: $router.showLeaving) { LeavingChecklistView() }
            .sheet(isPresented: $router.showJournal) { JournalEntryView() }
            .sheet(item: $router.openTool) { r in ToolSheet(id: r.id) }
            .sheet(item: Binding(get: { router.openEmailId.map(EmailRoute.init) }, set: { router.openEmailId = $0?.id })) { EmailFromNotification(id: $0.id) }
            .sheet(item: Binding(get: { router.openChatSpace.map(EmailRoute.init) }, set: { router.openChatSpace = $0?.id })) { r in
                NavigationStack {
                    SpaceChatView(space: Spaces.all.first { $0.id == r.id } ?? SpaceRef(id: r.id, name: "Shared space", url: ""))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { router.openChatSpace = nil } } }
                }
            }
            .sheet(item: $router.pendingImport) { KeelImportSheet(item: $0) }
            .sheet(isPresented: $router.showQuickOpen) { QuickOpenView() }
            .sheet(isPresented: $router.showShortcuts) { KeyboardShortcutsView() }
            .sheet(isPresented: $router.showVoice) { VoiceNoteView() }
    }
}

/// The bar above the tabs: "Start focus" when idle; a live countdown while a session runs.
struct FocusAccessory: View {
    @Environment(ShutdownManager.self) private var shutdown
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: shutdown.active == nil ? "moon.zzz" : "moon.zzz.fill")
                    .foregroundStyle(DS.Palette.focus)
                    .symbolEffect(.pulse, isActive: shutdown.active != nil)
                if let end = shutdown.endsAt, end > Date() {
                    Text("Focusing").font(DS.Font.headline)
                    Spacer()
                    Text(timerInterval: Date()...end, countsDown: true)
                        .font(DS.Font.headline.monospacedDigit())
                        .foregroundStyle(DS.Palette.focus)
                } else {
                    Text(shutdown.active == nil ? "Start focus" : "Focus block done").font(DS.Font.headline)
                    Spacer()
                    Image(systemName: "chevron.up").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .padding(.horizontal, DS.Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(shutdown.active == nil ? "Start a focus session" : "Open focus session")
    }
}

/// Menu bar commands and keyboard shortcuts (Mac, and iPad with a keyboard).
struct KeelCommands: Commands {
    @AppStorage(SidebarStyle.key) private var sidebarHidden = false
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Task") { AppRouter.shared.showCapture = true }
                .keyboardShortcut("n")
            Button("New Note") { KeelCommands.newNote() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Record a Meeting") { AppRouter.shared.showRecorder = true }
                .keyboardShortcut("r", modifiers: [.command, .option])       // ⇧⌘R is Reply All while reading email
            Button("Open Page…") { AppRouter.shared.showQuickOpen = true }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { AppRouter.shared.showShortcuts = true }.keyboardShortcut("/")
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { AppRouter.shared.showSettings = true }.keyboardShortcut(",")
        }
        // Not ⌃⌘S: the system already uses it, and two menu items with the same shortcut crash the app at launch.
        CommandGroup(after: .sidebar) {
            Button(sidebarHidden ? "Show Keel Sidebar" : "Hide Keel Sidebar") { withAnimation(.smooth(duration: 0.3)) { sidebarHidden.toggle() } }
                .keyboardShortcut("s", modifiers: [.command, .option])
        }
        CommandMenu("Go") {
            Button("Today") { AppRouter.shared.tab = .today }.keyboardShortcut("1")
            Button("Inbox") { AppRouter.shared.tab = .inbox }.keyboardShortcut("2")
            Button("Calendar") { AppRouter.shared.tab = .calendar }.keyboardShortcut("3")
            Button("Tasks") { AppRouter.shared.tab = .tasks }.keyboardShortcut("4")
            Button("Notes") { AppRouter.shared.tab = .notes }.keyboardShortcut("5")
            Divider()
            Button("Search Everything") { AppRouter.shared.showSearch = true }.keyboardShortcut("f")
            Button("Start Focus") { AppRouter.shared.showFocus = true }.keyboardShortcut("f", modifiers: [.command, .option])   // ⇧⌘F is Forward in email
            Button("Plan My Day") { AppRouter.shared.showPlan = true }.keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Speak to Keel (Keel Voice)") { AppRouter.shared.showVoice = true }.keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Journal") { AppRouter.shared.showJournal = true }.keyboardShortcut("j", modifiers: [.command, .shift])
        }
    }

    @MainActor static func newNote() {
        let n = Note(title: "")
        KeelStore.container.mainContext.insert(n)
        try? KeelStore.container.mainContext.save()
        AppRouter.shared.tab = .notes
        AppRouter.shared.openNoteId = n.id
    }
}

// MARK: - Haptic Touch on the app icon

/// Press and hold the Keel icon: New Task, New Note, Start Focus, Record a Meeting, Search.
@MainActor
final class KeelAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if !KeelRuntime.isTesting { application.registerForRemoteNotifications() }   // silent pushes for instant mail (no prompt needed)
        ArrivalMonitor.shared.start()           // ready before iPhone hands over an arrival (it relaunches Keel for it)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MainActor.assumeIsolated { MailPush.register(deviceToken) }
    }

    /// Your Keel server says new mail arrived: fetch it now (alerts come from Keel's usual rules).
    /// Uses the completion-handler form on purpose: iPhone requires that handler be called on the main
    /// thread (it updates the app snapshot). The async form can finish on a background thread and crash.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard userInfo["keel"] as? String == "mail" else { completionHandler(.noData); return }
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            await SyncEngine.shared.syncMail()          // just the new mail: this arrives while you're using Keel
            done(.newData)
        }
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { KeelQuickActions.perform(item.type, delay: 0.6) }   // Keel wasn't running yet
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = KeelSceneDelegate.self
        return config
    }
}

@MainActor
final class KeelSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        KeelQuickActions.perform(shortcutItem.type, delay: 0.1)
        completionHandler(true)
    }
}

enum KeelQuickActions {
    static func perform(_ type: String, delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                let r = AppRouter.shared
                switch type.components(separatedBy: ".").last {
                case "capture": r.showCapture = true
                case "note": KeelCommands.newNote()
                case "focus": r.showFocus = true
                case "record": r.showRecorder = true
                case "search": r.showSearch = true
                default: break
                }
            }
        }
    }
}

/// The gear at the top of every tab: Settings is always one tap away, in the same place.
struct SettingsButton: ViewModifier {
    var help: HelpArea? = nil
    @State private var account = KeelAccount.shared
    @State private var showPage = false
    @State private var openAllAfter = false
    /// The page's own settings, for the main pages.
    private var page: PageSettingsKind? {
        switch help {
        case .today: .today
        case .inbox: .inbox
        case .calendar: .calendar
        case .tasks: .tasks
        case .notes: .notes
        default: nil
        }
    }
    @State private var showHelp = false
    @State private var showTour = false
    func body(content: Content) -> some View {
        content.toolbar {
            if let help {
                // Every main screen: what it does and how, plus the tour of Keel.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        // Mac has no gear in the toolbar, so the page's settings live here too.
                        if ProcessInfo.processInfo.isMacCatalystApp, let page {
                            Button("\(page.name) settings…", systemImage: "slider.horizontal.3") { showPage = true }
                        }
                        Button("How do I… (\(help.title))", systemImage: "questionmark.circle") { showHelp = true }
                        Button("Take the tour", systemImage: "map") { showTour = true }
                    } label: { Image(systemName: "questionmark.circle") }
                    primaryAction: { showHelp = true }
                    .accessibilityLabel("Help with \(help.title)")
                }
            }
            // Mac: Settings lives in the sidebar, and one more toolbar button pushed the others into a "…" overflow
            // that covered the search field.
            if !ProcessInfo.processInfo.isMacCatalystApp { ToolbarItem(placement: .topBarTrailing) {
                if let page {
                    PageSettingsButton(page: page)       // tap: this page's settings; hold: all of Keel's
                } else {
                Button { AppRouter.shared.showSettings = true } label: {
                    Image(systemName: "gearshape")
                        .overlay(alignment: .topTrailing) {
                            if !account.isSignedIn { Circle().fill(.red).frame(width: 7, height: 7).offset(x: 3, y: -2) }   // sign-in reminder
                        }
                }
                .accessibilityLabel(account.isSignedIn ? "Settings" : "Settings. Sign in to sync your devices")
                }
            } }
        }
        .fullScreenCover(isPresented: $showTour) { WelcomeTour() }
        .sheet(isPresented: $showPage, onDismiss: {
            if openAllAfter { openAllAfter = false; AppRouter.shared.showSettings = true }
        }) {
            if let page { PageSettingsSheet(page: page) { openAllAfter = true; showPage = false } }
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                HelpCenterView(area: help)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showHelp = false } } }
            }
        }
    }
}

extension View {
    func keelSettingsButton(help: HelpArea? = nil) -> some View { modifier(SettingsButton(help: help)) }
}


/// Mac and iPad: the sidebar, or (hidden with View → Hide Keel Sidebar, ⌥⌘S) a compact tab strip so the page gets the room.
struct SidebarStyle: ViewModifier {
    static let key = "mac.sidebarHidden"          // per device (the Mac's choice shouldn't change the iPad)
    let hidden: Bool
    func body(content: Content) -> some View {
        if hidden { content.tabViewStyle(.tabBarOnly) } else { content.tabViewStyle(.sidebarAdaptable) }
    }
}


enum KeelRuntime {
    /// True while the automated tests run (Xcode Cloud's Test action). The app then skips iCloud, push and
    /// Health sign-ins, which a test simulator doesn't have and which have nothing to do with the tests.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil
    /// Debug builds launched with `-KeelDemo YES`: made-up data, nothing synced (see DemoData).
    static var isDemo: Bool {
        #if DEBUG
        DemoData.isOn
        #else
        false
        #endif
    }
}


/// App-wide layers, kept out of RootView's long modifier chain so it stays quick to compile:
/// the offline banner, the next-step banner, the capture button, shake to undo and the routine player.
private struct AppWideExtras: ViewModifier {
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) { OfflineBanner() }                // says so when there's no internet
            .overlay(alignment: .bottom) { HandoffBanner().animation(DS.spring, value: Handoff.shared.current?.id) }      // the natural next step
            .overlay(alignment: .bottom) { CaptureButton().padding(.bottom, 104) }       // capture anything, from anywhere
            .modifier(ShakeToUndo())                                     // shake to undo, like Apple's apps
            .modifier(MacHardEdges())
            .fullScreenCover(item: Binding(get: { RoutineLaunch.shared.routine }, set: { RoutineLaunch.shared.routine = $0 })) { RoutinePlayer(routine: $0) }
    }
}


/// Mac: a solid edge under every title bar, as Mac apps have. With the soft iPhone-style edge, rows scrolled up
/// showed straight through the title and the round toolbar buttons.
private struct MacHardEdges: ViewModifier {
    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.isMacCatalystApp { content.scrollEdgeEffectStyle(.hard, for: .top) } else { content }
    }
}

/// The Focus bar above the tab bar, with an on/off setting (Settings → Customize Keel → Focus bar).
/// Off by default on Mac, where it sat over the bottom of screens and hid what was underneath.
struct FocusBarSetting: ViewModifier {
    static let key = "focus.bar.on"
    @AppStorage(FocusBarSetting.key) private var on = !ProcessInfo.processInfo.isMacCatalystApp
    var open: () -> Void
    func body(content: Content) -> some View {
        // The tab bar stays put while you scroll: shrinking it on every scroll was the biggest scroll lag Instruments found.
        if on { content.tabViewBottomAccessory { FocusAccessory(onOpen: open) }.tabBarMinimizeBehavior(.never) } else { content.tabBarMinimizeBehavior(.never) }
    }
}
