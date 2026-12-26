import SwiftUI
import SwiftData
import UserNotifications

// MARK: - Tapping a notification opens its screen, at once
//
// Before: tapping a task, medication or email alert often did nothing (only its buttons were handled), and when
// anything was already open on screen (a sheet, the Captain, Settings) the new screen couldn't appear on top, so
// it never showed. Now every tap is routed first, before any other work, and whatever is open is closed instantly
// so the screen you tapped for appears.

@MainActor
enum NotificationRoute {
    /// What a notification should open, from what it carries. Nil when it has nothing to open.
    enum Target: Equatable {
        case task(UUID), note(UUID), email(String), meds, water, promises, chat(String), channel(String, String), team(String), link(URL)
    }

    static func target(_ info: [AnyHashable: Any]) -> Target? {
        if let what = info["keel"] as? String, what == "chat" || what == "team", let s = info["space"] as? String, s.count == 32 {
            if what == "team" { return .team(s) }
            if let c = info["channel"] as? String, !c.isEmpty { return .channel(s, c) }
            return .chat(s)
        }
        if let t = info["taskId"] as? String, let id = UUID(uuidString: t) { return .task(id) }
        if info["medId"] != nil { return .meds }
        if info["water"] as? Bool == true { return .water }
        if info["commitmentId"] != nil { return .promises }
        if let e = info["emailId"] as? String, !e.isEmpty { return .email(e) }
        if let link = info["deeplink"] as? String, let url = URL(string: link) {
            // A note link opens the note directly.
            if url.host == "note", let id = url.pathComponents.dropFirst().first.flatMap(UUID.init(uuidString:)) { return .note(id) }
            return .link(url)
        }
        return nil
    }

    /// Opens what a tapped notification points at. Returns false when it had nothing to open.
    @discardableResult
    static func open(_ info: [AnyHashable: Any]) -> Bool {
        guard let target = target(info) else { return false }
        AppRouter.shared.present { apply(target) }
        return true
    }

    static func apply(_ target: Target) {
        let r = AppRouter.shared
        switch target {
        case .task(let id): r.tab = .tasks; r.openTaskId = id
        case .note(let id): r.tab = .notes; r.openNoteId = id
        case .email(let id): r.tab = .inbox; r.openEmailId = id
        case .meds: r.openTool = ToolRoute(id: "meds")
        case .water: r.openTool = ToolRoute(id: "drinks")
        case .promises: r.openTool = ToolRoute(id: "promises")
        case .chat(let space): r.openChatSpace = space
        case .channel(let space, let channel): r.openChatSpace = "\(space)/\(channel)"
        case .team(let space): r.openChatSpace = "team:" + space
        case .link(let url): if !r.handle(url) { r.tab = .today }
        }
    }
}

extension AppRouter {
    /// Closes anything showing (sheets, full-screen covers, the Captain, Settings) straight away, without animation,
    /// then shows the new screen on the next turn of the run loop, so it is never blocked by what was open.
    func present(_ show: @escaping @MainActor () -> Void) {
        let open = showCaptain || showQuickReplies || showFocus || showCapture || showSearch || showSettings || showMenuBar || showPlan
            || showAutopilot || showRecorder || showReview || showMoney || showLeaving || showJournal || showQuickOpen
            || showShortcuts || showVoice || openTool != nil || openTaskId != nil || openNoteId != nil || openEmailId != nil
            || openChatSpace != nil || pendingImport != nil || openTeamBoard != nil
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        let presented = root?.presentedViewController != nil
        guard open || presented else { show(); return }
        showCaptain = false; showQuickReplies = false; showFocus = false; showCapture = false; showSearch = false
        showSettings = false; showMenuBar = false; showPlan = false; showAutopilot = false; showRecorder = false; showReview = false
        showMoney = false; showLeaving = false; showJournal = false; showQuickOpen = false; showShortcuts = false
        showVoice = false; openTool = nil; openTaskId = nil; openNoteId = nil; openEmailId = nil; openChatSpace = nil
        pendingImport = nil; openTeamBoard = nil
        if presented {
            root?.dismiss(animated: false) { Task { @MainActor in show() } }
        } else {
            Task { @MainActor in show() }
        }
    }
}

/// The email a notification was about, in its thread.
struct EmailFromNotification: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @Query private var found: [EmailMessage]

    init(id: String) {
        self.id = id
        _found = Query(filter: #Predicate<EmailMessage> { $0.id == id })
    }

    var body: some View {
        NavigationStack {
            Group {
                if let e = found.first {
                    ThreadView(messages: thread(of: e))
                } else {
                    ContentUnavailableView("Email not here yet", systemImage: "envelope",
                                           description: Text("It may still be downloading. It will be in your Inbox in a moment."))
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func thread(of e: EmailMessage) -> [EmailMessage] {
        let tid = e.threadId
        guard !tid.isEmpty else { return [e] }
        let all = (try? KeelStore.container.mainContext.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.threadId == tid },
                                                                                             sortBy: [SortDescriptor(\.receivedAt)]))) ?? []
        return all.isEmpty ? [e] : all
    }
}

/// A string id made identifiable, for sheets.
struct EmailRoute: Identifiable { let id: String }
