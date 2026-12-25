import Foundation
import SwiftData
import Security
import UserNotifications
import CoreSpotlight

/// Settings → Data & Storage → Erase All Keel Data. Everything you made or logged goes: every kind of item, the logs and
/// lists kept as settings, files, and saved sign-ins. (It used to leave journals, medications, food, people, workouts and more.)
@MainActor
enum EraseAll {
    /// Whether everything went.
    static func run(ctx: ModelContext) -> Bool {
        // Mail accounts are marked removed first, or your other devices would hand them straight back.
        for id in ((try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.id) {
            KeychainStore.delete("tokens.\(id)")
            KeychainStore.delete("imap.\(id)")
            MailAccountSync.didRemove(id, ctx: ctx)
        }
        var clean = true
        for type in KeelStore.syncedTypes + KeelStore.localTypes { if !wipe(type, ctx) { clean = false } }
        do { try ctx.save() } catch { clean = false }

        StrengthStore.sessions = []
        files()
        signIns()
        SettingsSync.shared.eraseAll()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        RoutineProgress.shared.reload()
        WidgetSync.update(ctx)
        return clean
    }

    private static func wipe<T: PersistentModel>(_ type: T.Type, _ ctx: ModelContext) -> Bool {
        if (try? ctx.delete(model: type)) != nil { return true }
        guard let all = try? ctx.fetch(FetchDescriptor<T>()) else { return false }      // one by one when it can't do them together
        for x in all { ctx.delete(x) }
        return true
    }

    private static let names = ["mail-outbox.json", "teams.json", "body-days.json", "brain-index.plist", "mail-ai-tabs.json",
                                "mail-autodrafts.json", "spotlight-index-v2.json", "Backups", "Diagnostics", "HealthRecords", "MeetingAudio",
                                "MorningPages", "NoteHistory", "Reader", "Trash", "VoiceNotes"]
    private static func files() {
        for n in names { try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appendingPathComponent(n)) }
        NotionCache.clearAll()
        CSSearchableIndex.default().deleteAllSearchableItems { _ in }          // and out of iPhone search
    }

    /// AI keys, mail, Notion and the rest. Your Keel sign-in stays (sign out in Settings → Account), and so does the key
    /// that opens locked pages, which a backup you kept somewhere else may need.
    private static func signIns() {
        let keep = ["keel.session", "keel.apple.user", "keel.page.key"]
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] else { return }
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String, !account.isEmpty, !keep.contains(account) else { continue }
            guard (item[kSecAttrService as String] as? String ?? "").isEmpty else { continue }        // not one of ours
            KeychainStore.delete(account)
        }
    }
}
