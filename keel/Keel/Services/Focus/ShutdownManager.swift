import Foundation
import Observation
import Combine
import SwiftData
#if !targetEnvironment(macCatalyst)
import ActivityKit
import FamilyControls
import ManagedSettings
#endif
import AppIntents
import UserNotifications

/// Escalating Shutdown for uninterrupted work.
///  Level 1 – Soft:   Keel hides inbox + badges, holds its own notifications, distraction-free UI.
///  Level 2 – Shield: Screen Time shields the apps/sites YOU picked (FamilyControls, on-device, private).
///  Level 3 – Locked: same shields, but ending early requires a 60-second "are you sure?" cool-down.
/// Plus the end-of-day Shutdown Ritual (see ShutdownRitualView).
@MainActor @Observable
final class ShutdownManager {
    static let shared = ShutdownManager()

    enum Level: Int, CaseIterable, Identifiable {
        case soft = 1, shield, locked
        var id: Int { rawValue }
        var title: String { switch self { case .soft: "Soft"; case .shield: "Shield"; case .locked: "Locked" } }
        var detail: String {
            switch self {
            case .soft: "Hide inbox and hold Keel alerts"
            case .shield: "Also block the apps you choose"
            case .locked: "Blocks + a cool-down before quitting"
            }
        }
    }

    #if !targetEnvironment(macCatalyst)
    private let store = ManagedSettingsStore(named: .init("keel.focus"))
    /// The apps and sites you picked to block. Saved, so they're still blocked after Keel restarts (they used
    /// to be forgotten on every launch, so a later focus session blocked nothing).
    var selection: FamilyActivitySelection = ShutdownManager.savedSelection() {
        didSet {
            if let d = try? JSONEncoder().encode(selection) {
                UserDefaults.standard.set(d, forKey: Self.selectionKey)
                // Kept in the App Group too: scheduled blocks (run by iOS while Keel is closed) always use the apps
                // you picked last, and the list survives if Keel's own settings are ever reset.
                ScheduledBlocks.group?.set(d, forKey: "focus.schedule.selection")
            }
        }
    }
    private static let selectionKey = "focus.block.selection"
    private static func savedSelection() -> FamilyActivitySelection {
        let d = UserDefaults.standard.data(forKey: selectionKey) ?? ScheduledBlocks.group?.data(forKey: "focus.schedule.selection")
        guard let d, let s = try? JSONDecoder().decode(FamilyActivitySelection.self, from: d) else { return FamilyActivitySelection() }
        return s
    }
    var hasBlockList: Bool { !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty }
    #else
    var hasBlockList: Bool { false }
    #endif
    /// Screen Time permission. iOS often reports "not decided" for a moment after Keel opens, even when you allowed
    /// it long ago, and Keel used to take that as "not allowed": the Focus screen asked to connect again and a
    /// Shield focus skipped blocking. Now Keel remembers that you allowed it, listens for the real answer from iOS,
    /// and only forgets when iOS says it was actually turned off.
    private(set) var isAuthorized: Bool = {
        #if targetEnvironment(macCatalyst)
        false
        #else
        AuthorizationCenter.shared.authorizationStatus == .approved || UserDefaults.standard.bool(forKey: ShutdownManager.approvedKey)
        #endif
    }()
    private static let approvedKey = "focus.screenTime.approved"
    private(set) var active: FocusSession?
    private(set) var level: Level = .soft
    /// While paused, the end keeps moving with the clock, so what's left stays the same everywhere it's shown.
    var endsAt: Date? {
        active.map { s in
            let start = pausedAt.map { DayMath.resumedStart(s.startedAt, pausedAt: $0, now: Date()) } ?? s.startedAt
            return start.addingTimeInterval(Double(s.plannedMinutes * 60))
        }
    }
    private(set) var pausedAt: Date?
    func secondsLeft(at now: Date) -> Double {
        guard let s = active else { return 0 }
        return max(0, Double(s.plannedMinutes * 60) - (pausedAt ?? now).timeIntervalSince(s.startedAt))
    }

    /// Why app blocking isn't available, if it isn't (shown in the Focus screen instead of failing silently).
    private(set) var blockingUnavailableReason: String?

    #if !targetEnvironment(macCatalyst)
    @ObservationIgnored private var statusWatch: AnyCancellable?
    private init() {
        // The real permission arrives from iOS a moment after launch, and again whenever it changes in Settings.
        statusWatch = AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in MainActor.assumeIsolated { self?.statusChanged(status) } }
    }

    private func statusChanged(_ status: AuthorizationStatus) {
        switch status {
        case .approved:
            isAuthorized = true
            blockingUnavailableReason = nil
            UserDefaults.standard.set(true, forKey: Self.approvedKey)
        case .denied:
            isAuthorized = false
            UserDefaults.standard.set(false, forKey: Self.approvedKey)
        default:
            break   // "not decided" right after launch: keep what Keel last knew
        }
    }
    #else
    private init() {}
    #endif

    /// Re-checks permission when Keel comes back to the screen (you may have changed it in Settings).
    func refreshAuthorization() {
        #if !targetEnvironment(macCatalyst)
        statusChanged(AuthorizationCenter.shared.authorizationStatus)
        #endif
    }

    func authorize() async {
        #if targetEnvironment(macCatalyst)
        isAuthorized = false
        blockingUnavailableReason = "Blocking apps uses Screen Time on iPhone. On Mac, focus hides your inbox and holds Keel's alerts."
        #else
        // Already allowed: never ask again (Screen Time permission lasts until you turn it off in Settings).
        if AuthorizationCenter.shared.authorizationStatus == .approved { statusChanged(.approved); return }
        for attempt in 0..<2 {
            do {
                // Asking again when it's already allowed shows nothing and just confirms it, so this also fixes the
                // "not decided yet" moment after launch.
                try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
                statusChanged(.approved)
                return
            } catch let error as FamilyControlsError {
                switch error {
                case .networkError where attempt == 0:
                    try? await Task.sleep(for: .seconds(1)); continue          // a blip talking to Apple: try once more
                case .networkError:
                    blockingUnavailableReason = "Couldn't reach Apple to turn on app blocking. Check your connection and try again."
                case .authorizationCanceled:
                    blockingUnavailableReason = nil                               // you closed the prompt; nothing to warn about
                case .restricted:
                    blockingUnavailableReason = "Screen Time is restricted on this iPhone (by a parent or a work profile), so Keel can't block apps."
                case .authorizationConflict:
                    blockingUnavailableReason = "Another app is managing Screen Time on this iPhone. Turn it off there, then try again."
                case .unavailable, .invalidAccountType:
                    blockingUnavailableReason = "App blocking isn't available in this build yet. Soft focus still hides your inbox and holds Keel's alerts."
                default:
                    blockingUnavailableReason = "Screen Time permission wasn't granted. You can allow it in Settings → Screen Time."
                }
            } catch {
                blockingUnavailableReason = "Screen Time permission wasn't granted. You can allow it in Settings → Screen Time."
            }
            break
        }
        // Whatever the error, trust what iOS now says.
        if AuthorizationCenter.shared.authorizationStatus == .approved { statusChanged(.approved) }
        #endif
    }

    static let endsAtKey = "focus.live.endsAt", sessionKey = "focus.live.session", levelKey = "focus.live.level", pausedKey = "focus.live.pausedAt"

    /// Keel was closed while a focus session ran. Still running: carry on (timer, hidden inbox). Over: finish it
    /// at its planned end, lift app blocking, end the Lock Screen timer and stop the focus sound.
    func restoreAfterRelaunch(ctx: ModelContext) {
        guard active == nil else { return }
        let d = UserDefaults.standard
        let endsAtRaw = d.double(forKey: Self.endsAtKey)
        guard endsAtRaw > 0 else { return }
        let endsAt = Date(timeIntervalSince1970: endsAtRaw)
        let id = d.string(forKey: Self.sessionKey).flatMap(UUID.init(uuidString:))
        let session = id.flatMap { sid in try? ctx.fetch(FetchDescriptor<FocusSession>(predicate: #Predicate { $0.id == sid })).first }
        // Paused when Keel was closed: still paused. Left for half a day, it's over as of the pause.
        let paused = d.double(forKey: Self.pausedKey)
        if paused > 0, let session, session.endedAt == nil {
            let at = Date(timeIntervalSince1970: paused)
            if Date().timeIntervalSince(at) < 12 * 3600 {
                active = session
                level = Level(rawValue: d.integer(forKey: Self.levelKey)) ?? .soft
                pausedAt = at
                return
            }
            session.endedAt = at
            session.brokeEarly = true
        }
        if endsAt > Date(), let session, session.endedAt == nil {
            active = session
            level = Level(rawValue: d.integer(forKey: Self.levelKey)) ?? .soft
            return
        }
        // Over while Keel was closed.
        if let session, session.endedAt == nil { session.endedAt = endsAt; session.brokeEarly = false }
        #if !targetEnvironment(macCatalyst)
        store.clearAllSettings()
        #endif
        endLiveActivities()
        FocusSound.shared.stop()
        for k in [Self.endsAtKey, Self.sessionKey, Self.levelKey, Self.pausedKey] { d.removeObject(forKey: k) }
        try? ctx.save()
    }

    func start(minutes: Int, level: Level, task: TaskItem?) -> FocusSession {
        let s = FocusSession(plannedMinutes: minutes, mode: "deep", taskId: task?.id)
        active = s
        pausedAt = nil
        UserDefaults.standard.removeObject(forKey: Self.pausedKey)
        // Remembered on disk: if iPhone closes Keel mid-session, the session is picked back up (or finished,
        // with app blocking lifted) when Keel opens again. Before, blocked apps could stay blocked.
        let d = UserDefaults.standard
        d.set(s.startedAt.addingTimeInterval(Double(minutes * 60)).timeIntervalSince1970, forKey: Self.endsAtKey)
        d.set(s.id.uuidString, forKey: Self.sessionKey)
        d.set(level.rawValue, forKey: Self.levelKey)
        Haptics.start()
        BreakReminders.schedule(skipUntil: Date().addingTimeInterval(Double(minutes * 60)))   // no breaks mid-focus
        self.level = level
        #if !targetEnvironment(macCatalyst)
        refreshAuthorization()
        #endif
        applyBlocks()
        scheduleTransitionNudges(seconds: Double(minutes * 60))
        HabitEngine.focusStarted(endsAt: s.startedAt.addingTimeInterval(Double(minutes * 60)))
        startLiveActivity(endsAt: s.startedAt.addingTimeInterval(Double(minutes * 60)), task: task?.title)
        FocusSound.shared.play(FocusSound.Kind(rawValue: UserDefaults.standard.string(forKey: "focus.sound") ?? "off") ?? .off)
        FocusMusic.shared.focusStarted()                // your music (Apple Music, Spotify…), mixed with the focus sound
        Haptics.milestone()
        return s
    }

    /// Shield and Locked: put the block on the apps you chose.
    private func applyBlocks() {
        #if !targetEnvironment(macCatalyst)
        // Blocks whenever there's something to block. If iOS hasn't confirmed permission yet this moment, the
        // shields are still written: iOS applies them when allowed and ignores them when not, so a slow answer
        // from iOS never turns a Shield focus into an unblocked one.
        if level != .soft, hasBlockList {
            store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
            store.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
            store.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
            // Locked: Keel can't be deleted to get around the block until the session ends.
            if level == .locked { store.application.denyAppRemoval = true }
        }
        #endif
    }

    /// Stops the clock (not in Locked, where stepping away has its own cool-down). Blocked apps open again until you
    /// carry on, and nothing tells you the time is up while it's stopped.
    func pause() {
        guard active != nil, pausedAt == nil, level != .locked else { return }
        let now = Date()
        pausedAt = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.pausedKey)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.timerNotes)
        HabitEngine.focusEnded(early: true, endsAt: endsAt)          // hold the habit that follows focus
        endLiveActivities()
        FocusSound.shared.stop()
        #if !targetEnvironment(macCatalyst)
        store.clearAllSettings()
        #endif
        Haptics.tap()
    }

    /// Carries on with exactly the time that was left.
    func resume(task: String?) {
        guard let s = active, let p = pausedAt else { return }
        s.startedAt = DayMath.resumedStart(s.startedAt, pausedAt: p, now: Date())
        pausedAt = nil
        UserDefaults.standard.removeObject(forKey: Self.pausedKey)
        applyBlocks()
        FocusSound.shared.play(FocusSound.Kind(rawValue: UserDefaults.standard.string(forKey: "focus.sound") ?? "off") ?? .off)
        retime(task: task)
        Haptics.start()
    }

    /// More time on the session that's running.
    func extend(minutes: Int, task: String?) {
        guard let s = active else { return }
        s.plannedMinutes = DayMath.extended(start: s.startedAt, planned: s.plannedMinutes, by: minutes, now: pausedAt ?? Date())
        if pausedAt == nil { retime(task: task) }
        Haptics.tap()
    }

    private static let timerNotes = ["now.half", "focus.5min", "focus.end", "focus.hyper"]

    /// The end moved: everything that counts down to it follows.
    private func retime(task: String?) {
        guard let end = endsAt else { return }
        UserDefaults.standard.set(end.timeIntervalSince1970, forKey: Self.endsAtKey)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.timerNotes)
        scheduleTransitionNudges(seconds: end.timeIntervalSinceNow)
        HabitEngine.focusStarted(endsAt: end)
        BreakReminders.schedule(skipUntil: end)
        #if !targetEnvironment(macCatalyst)
        // One after the other: ending the old Lock Screen timer must not catch the new one.
        Task {
            for activity in Activity<FocusActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            if active != nil, pausedAt == nil { startLiveActivity(endsAt: end, task: task) }
        }
        #endif
    }

    /// Lock Screen + Dynamic Island countdown.
    private func startLiveActivity(endsAt: Date, task: String?) {
        #if !targetEnvironment(macCatalyst)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: FocusActivityAttributes.ContentState(endsAt: endsAt, taskTitle: task),
                                      staleDate: endsAt.addingTimeInterval(60))
        _ = try? Activity.request(attributes: FocusActivityAttributes(startedAt: Date()), content: content)
        #endif
    }

    private func endLiveActivities() {
        #if !targetEnvironment(macCatalyst)
        Task {
            for activity in Activity<FocusActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        #endif
    }

    func end(early: Bool) {
        defer { BreakReminders.schedule(skipUntil: Date()) }
        if active != nil { HabitEngine.focusEnded(early: early, endsAt: endsAt) }
        if active != nil { Automations.focusEnded(ctx: KeelStore.container.mainContext) }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["now.half"])
        // Focus Room check-ins stop whenever the session ends, wherever it was ended from.
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: (0..<12).map { "room.checkin.\($0)" })
        endLiveActivities()
        FocusSound.shared.stop()
        FocusMusic.shared.focusEnded()
        #if !targetEnvironment(macCatalyst)
        store.clearAllSettings()
        #endif
        active?.endedAt = pausedAt ?? Date()          // time spent paused isn't focus
        active?.brokeEarly = early
        active = nil
        pausedAt = nil
        for k in [Self.endsAtKey, Self.sessionKey, Self.levelKey, Self.pausedKey] { UserDefaults.standard.removeObject(forKey: k) }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["focus.5min", "focus.end", "focus.hyper"])
    }

    /// ADHD: transitions are hard. Warn 5 min before the end, and guard against hyperfocus afterwards.
    private func scheduleTransitionNudges(seconds left: Double) {
        let center = UNUserNotificationCenter.current()
        func note(_ id: String, _ title: String, _ body: String, after seconds: Double) {
            guard seconds > 0 else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.interruptionLevel = .timeSensitive
            center.addKeel(UNNotificationRequest(identifier: id, content: c,
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
        }
        note("focus.5min", "5 minutes left", "Start wrapping up — jot where you stopped so future-you can restart fast.", after: left - 300)
        note("focus.end", "Focus block done 🎉", "Stand up, water, 5-minute break. Your next thing is ready when you are.", after: left)
        if UserDefaults.standard.bool(forKey: "focus.hyperfocusOff") { return }
        note("focus.hyper", "Hyperfocus check", "You've gone 30 min past your block. Still the right thing to be doing?", after: left + 1_800)
    }
}

/// iOS Focus Filter: when the user's system Focus (e.g. "Work") turns on, Keel auto-enters Soft shutdown.
struct KeelFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Keel Focus"
    static let description: IntentDescription? = "Hide the inbox and only show what you're working on."

    // iOS calls perform() with the *default* values when the Focus turns off, so the default must be
    // the no-Focus state (inbox visible). Users switch this on when adding the filter to a Focus.
    @Parameter(title: "Hide inbox", default: false) var hideInbox: Bool

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Keel: \(hideInbox ? "inbox hidden" : "normal")") }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(hideInbox, forKey: "focus.hideInbox")
        return .result()
    }

    /// Re-reads the active Focus filter (defaults when no Focus is on) so a stale "hide inbox" never sticks.
    static func syncCurrent() async {
        let hide = (try? await KeelFocusFilter.current)?.hideInbox ?? false
        UserDefaults.standard.set(hide, forKey: "focus.hideInbox")
    }
}
