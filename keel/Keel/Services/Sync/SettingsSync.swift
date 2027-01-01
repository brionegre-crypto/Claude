import Foundation
import SwiftData
import UIKit

// MARK: - Your settings on every device
//
// Settings (look, AI model, mail layout, focus, notes, booking…) go through iCloud's key-value store, so the Mac
// and iPad match your iPhone. Passwords, AI keys and mail sign-ins go through iCloud Keychain (KeychainStore).
// Things that only make sense on one device stay local: which device syncs Reminders, calendar choices
// (calendar ids differ per device), caches, and "last ran" timestamps of background jobs.

@MainActor
final class SettingsSync {
    static let shared = SettingsSync()
    private let kvs = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private var pending: Task<Void, Never>?
    private var started = false
    static let prefix = "s:"
    static let seededKey = "settingsSync.seeded"        // local only (starts with "settingsSync", denied below)

    /// Kept on this device.
    nonisolated static let deny: [String] = [
        "settingsSync.", "sync.", "account.adopted", "account.welcome", "kitlocal.", "throttle.", "push.", "keychain.", "mac.", "body.connected", "body.alerted", "body.refresh", "reminders.bridge", "store.split", "calendar.hidden",
        "mail.notified", "mail.retriage", "scanners.", "trips.backfilled", "appointments.scanned",
        "savepoints.", "timer.", "backup.", "mirror.", "briefing.text", "briefing.polishedAt",
        "health.connected", "meditate.health", "nutrition.health.sync", "printableRect", "paperRect", "autopilot.notified",
        "notes.autofile.last", "notes.autofile.seen", "spaces.seen", "batch.revealed",
        // Device-only: calendar ids differ per device; these are about this device's screen, alarms or files.
        "calendar.roles", "focus.live.", "alarms.asked", "tasks.timeZone", "md.mirror.", "health.metrics.asked",
        "reminders.failed", "hub.tab.", "notes.search.recents", "routine.alarms",
        "water.health.",            // each device asks for its own Apple Health access (a synced "asked" skipped it)
        // Screen Time: the apps you pick to block only work on the device you picked them on, and permission is
        // per device. Synced, another device's list replaced this one's (blocking "lost" its apps).
        "focus.block.", "focus.screenTime.", "lag.",      // this device's own speed log
        // Which notification address this device registered for shared spaces (each device has its own).
        "crew.push.",
        "focus.music.playlist",     // Apple Music numbers playlists differently on every device
        // Signing out, or turning iCloud sync off, is about this device: synced, it switched sync off on all of them.
        "icloud.sync",
    ]

    /// Keel's own settings start with a lowercase letter; iOS and its frameworks use NS…, Apple…, com.apple… and so on.
    nonisolated static func syncs(_ key: String) -> Bool {
        // iCloud allows keys of at most 64 bytes ("s:" + the setting's name).
        guard let first = key.first, first.isLowercase, !key.hasPrefix("com."), key.utf8.count <= 60 else { return false }
        return !deny.contains { key == $0 || key.hasPrefix($0) }
    }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs, queue: .main) { n in
            let keys = n.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated {
                SettingsSync.shared.pull(keys)
                if keys?.contains(where: { $0.hasPrefix("sync.mail") }) ?? true { MailAccountSync.adopt(ctx: KeelStore.container.mainContext) }
            }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { _ in
            MainActor.assumeIsolated { SettingsSync.shared.schedulePush() }
        }
        kvs.synchronize()
        let firstTime = !defaults.bool(forKey: Self.seededKey)
        // The first time on a device: your iPhone's settings win; a new Mac or iPad takes what's already in iCloud.
        // A new iPhone that found your account takes iCloud's settings too, rather than overwriting them with blanks.
        let adopted = defaults.bool(forKey: KeelAccount.adoptedKey)
        if defaults.bool(forKey: KeelBackup.settingsKey) {
            // Just restored from a backup: what you restored wins over what's in iCloud.
            defaults.removeObject(forKey: KeelBackup.settingsKey)
            absorbLists(revive: true)                        // things you deleted since that backup come back
            push(overwrite: true, deleteMissing: false)
            pull(nil, onlyMissing: true)
        } else if firstTime && UIDevice.current.userInterfaceIdiom == .phone && !adopted {
            push(overwrite: true, deleteMissing: false)
            pull(nil, onlyMissing: true)
        } else {
            pull(nil)
            push(overwrite: true, deleteMissing: !firstTime)
        }
        defaults.set(true, forKey: Self.seededKey)
    }

    func schedulePush() {
        guard started else { return }
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            pending = nil
            push(overwrite: true, deleteMissing: true)
        }
    }

    /// Sends what's waiting now, as you leave Keel: the two-second wait stopped with the app, so something logged just
    /// before you put the phone down didn't go up until you next opened Keel.
    func flush(always: Bool = false) {
        guard started, always || pending != nil else { return }
        pending?.cancel()
        pending = nil
        push(overwrite: true, deleteMissing: true)
        kvs.synchronize()
    }

    /// Drinks are combined, never replaced or cleared: each device adds its own through the day.
    private static let combined = [Drinks.key, Drinks.removedKey]
    private func absorbDrinks() {
        var changed = false
        let mineGone = Drinks.removed
        if let theirs = kvs.array(forKey: Self.prefix + Drinks.removedKey) as? [String] {
            let both = Drinks.mergeRemoved(mine: mineGone, theirs: theirs)
            if both != mineGone {
                defaults.set(both, forKey: Drinks.removedKey)
                for id in Set(both).subtracting(mineGone) {
                    if let u = UUID(uuidString: id) { Task { await WaterHealth.remove(u) } }     // this device may be the one that saved it
                }
                changed = true
            }
            if both != theirs { sent[Drinks.removedKey] = nil }
        }
        let gone = Set(Drinks.removed)
        let mine = defaults.data(forKey: Drinks.key)
        if let theirs = kvs.data(forKey: Self.prefix + Drinks.key), theirs != mine {
            let both = Drinks.merge(mine: mine, theirs: theirs, gone: gone)
            if let both, both != mine { defaults.set(both, forKey: Drinks.key); changed = true }
            if both != theirs { sent[Drinks.key] = nil }          // iCloud is missing some of ours: send them again
        }
        let left = Drinks.all.filter { !gone.contains($0.id.uuidString) }
        if left.count != Drinks.all.count { Drinks.all = left; changed = true }
        if changed { waterArrived() }
    }
    /// Water from another device: every water card and today's reminders catch up at once.
    private func waterArrived() {
        WaterHealth.announce()
        Task { await WaterHealth.refresh(); Drinks.scheduleWaterNudge() }
    }

    /// Erase All: every log, list and setting, here and in iCloud. What tells Keel how this device is set up stays.
    func eraseAll() {
        pending?.cancel(); pending = nil
        let keep = ["settingsSync.seeded", "store.split", "icloud.sync", "keychain.", "account.", "push.", "crew.push.", "onboarding."]
        for k in defaults.dictionaryRepresentation().keys {
            guard let c = k.first, c.isLowercase, !k.hasPrefix("com."), !keep.contains(where: { k.hasPrefix($0) }) else { continue }
            defaults.removeObject(forKey: k)
        }
        base = [:]; sent = [:]
        try? FileManager.default.removeItem(at: Self.baseURL)
        guard started else { return }
        for rk in kvs.dictionaryRepresentation.keys where rk.hasPrefix(Self.prefix) && !keep.contains(where: { rk.hasPrefix(Self.prefix + $0) }) {
            kvs.removeObject(forKey: rk)
        }
        kvs.removeObject(forKey: Self.goneCloud)
        kvs.synchronize()
    }

    // MARK: Lists (see SyncMerge)

    private static let goneKey = "settingsSync.gone"        // what was deleted, this device's copy
    private static let goneCloud = "sync.gone"              // and the one your devices share
    /// Each list as this device last sent or received it: how it tells "deleted here" from "not arrived yet".
    /// A file, since it's as big as the lists themselves; without it nothing is lost, lists are just joined.
    private static var baseURL: URL { URL.applicationSupportDirectory.appendingPathComponent("settings-base.plist") }
    private static let disk = DispatchQueue(label: "keel.settings.base", qos: .utility)
    private lazy var base: [String: Any] = {
        guard let d = try? Data(contentsOf: Self.baseURL) else { return [:] }
        return ((try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]) ?? [:]
    }()
    private var cloudMoved = true                            // something came from iCloud since lists were last combined

    private func saveBase() {
        let file = Self.baseURL
        guard let d = blob(base) else { return }
        Self.disk.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: file, options: .atomic)
        }
    }
    private func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let x = a as? NSObject, let y = b as? NSObject else { return false }
        return x.isEqual(y)
    }

    /// Combines every list with iCloud's copy, both ways. `revive`: what's here now counts as wanted, even if it was deleted.
    private func absorbLists(revive: Bool = false) {
        let mine = defaults.dictionaryRepresentation().filter { item in
            guard item.value is Data || item.value is [String: Any] else { return false }
            return Self.syncs(item.key) && !Self.combined.contains(item.key)
        }
        let start = (defaults.dictionary(forKey: Self.goneKey) as? [String: Double]) ?? [:]
        var marks = start
        let now = Date().timeIntervalSince1970
        for (k, v) in mine where revive || !same(base[k], v) {
            let last: Any? = revive ? Data("[]".utf8) : base[k]
            let c = SyncMerge.changes(last: last, mine: v)
            // A screen that was open when something arrived, and saved its older copy: that isn't you deleting it.
            let unseen = LocalLog.arrivedUnread(k)
            for id in c.gone where !unseen {
                let m = k + "|" + id
                marks[m] = max(now, abs(marks[m] ?? 0) + 0.001)
            }
            for id in c.added {
                let m = k + "|" + id
                if let was = marks[m], was > 0 { marks[m] = -max(now, was + 0.001) }
            }
        }
        let shared = (kvs.dictionary(forKey: Self.goneCloud) as? [String: Double]) ?? [:]
        marks = SyncMerge.mergeMarks(marks, shared)
        if marks != shared { kvs.set(marks, forKey: Self.goneCloud) }
        let marksMoved = marks != start
        if marksMoved { defaults.set(marks, forKey: Self.goneKey) }

        var newBase = false
        for (k, v) in mine where cloudMoved || marksMoved || !same(base[k], v) {
            guard let theirs = kvs.object(forKey: Self.prefix + k) else {
                if !same(base[k], v), SyncMerge.isList(v) { base[k] = v; newBase = true }
                continue
            }
            if same(theirs, v), !marksMoved {
                if !same(base[k], v), base[k] != nil || SyncMerge.isList(v) { base[k] = v; newBase = true }
                continue
            }
            let dead: (String) -> Bool = { (marks[k + "|" + $0] ?? 0) > 0 }
            guard let both = SyncMerge.merge(mine: v, theirs: theirs, last: base[k], dead: dead) else {
                if base[k] != nil { base[k] = nil; newBase = true }
                continue
            }
            if !same(both, v) { defaults.set(both, forKey: k); arrived(k) }
            if !same(both, theirs) { sent[k] = nil }                 // iCloud is missing something of ours: send it
            if !same(base[k], both) { base[k] = both; newBase = true }
        }
        cloudMoved = false
        if newBase { saveBase() }
    }

    /// A setting came from another device: what's worked out from it catches up now, not the next time Keel opens.
    private func arrived(_ k: String) {
        LocalLog.markArrived(k)
        if k == WaterHealth.sharedKey { waterArrived() }
        if k == RoutineStore.key { RoutineProgress.shared.reload(); RoutineAlarms.refresh(); RoutinePopUps.refresh() }
    }

    private func blob(_ v: Any) -> Data? {
        try? PropertyListSerialization.data(fromPropertyList: v, format: .binary, options: 0)
    }

    /// When settings last went to or came from iCloud (shown in Keel status).
    static var lastSync: Date? {
        let t = UserDefaults.standard.double(forKey: "settingsSync.last"); return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
    private func stamp() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "settingsSync.last") }

    /// What this device last sent (value and size), so settings that haven't changed aren't re-encoded every time.
    private var sent: [String: (value: NSObject, size: Int)] = [:]

    /// Sends this device's settings up (only what changed).
    private func push(overwrite: Bool, deleteMissing: Bool) {
        var changed = false
        // Stamp only when something went up: the stamp is itself a settings write, so stamping every time
        // scheduled another push 2 s later, forever (a main-thread pass over every setting every 2 seconds).
        defer { if changed { stamp() } }
        absorbLists()
        absorbDrinks()                                         // before sending: iCloud may hold drinks this device hasn't seen
        let mine = defaults.dictionaryRepresentation().filter { Self.syncs($0.key) }
        var used = 0
        var count = 0
        // Small settings first: iCloud holds 1 MB and 1,024 keys in total. Going alphabetically let a few big logs
        // early in the alphabet use it all, so settings later on (routines, tasks, Today…) never reached your Mac.
        let ordered = mine.map { item -> (k: String, v: Any, size: Int) in
            if let obj = item.value as? NSObject, let prev = sent[item.key], prev.value.isEqual(obj) { return (item.key, item.value, prev.size) }
            return (item.key, item.value, blob(item.value)?.count ?? .max)      // only re-measured when it changed
        }.sorted { $0.size < $1.size }
        for (k, v, _) in ordered {
            count += 1
            guard count <= 1_000 else { break }
            let obj = v as? NSObject
            if let obj, let prev = sent[k], prev.value.isEqual(obj) {          // unchanged since last time
                used += prev.size
                guard used < 900_000 else { break }
                continue
            }
            guard let data = blob(v), data.count < 64_000 else { continue }       // big blobs stay local
            used += data.count
            guard used < 900_000 else { break }                                  // iCloud allows 1 MB in total
            if let obj { sent[k] = (obj, data.count) }
            let rk = Self.prefix + k
            if let cur = kvs.object(forKey: rk) {
                if !overwrite || blob(cur) == data { continue }
            }
            kvs.set(v, forKey: rk)
            changed = true
        }
        if deleteMissing {
            for rk in kvs.dictionaryRepresentation.keys where rk.hasPrefix(Self.prefix) {
                let k = String(rk.dropFirst(Self.prefix.count))
                if Self.syncs(k) && mine[k] == nil && !Self.combined.contains(k) && k != WaterHealth.sharedKey { base[k] = nil; kvs.removeObject(forKey: rk); sent[k] = nil; changed = true }    // you cleared it here
            }
        }
    }

    /// Takes settings saved on your other devices.
    private func pull(_ changed: [String]?, onlyMissing: Bool = false) {
        defer { stamp() }
        let keys = changed ?? Array(kvs.dictionaryRepresentation.keys)
        cloudMoved = true
        absorbLists()
        schedulePush()                                         // anything iCloud was missing goes up
        if keys.contains(where: { k in Self.combined.contains { Self.prefix + $0 == k } }) { absorbDrinks(); schedulePush() }
        for rk in keys where rk.hasPrefix(Self.prefix) {
            let k = String(rk.dropFirst(Self.prefix.count))
            guard Self.syncs(k), !Self.combined.contains(k) else { continue }
            if onlyMissing && defaults.object(forKey: k) != nil { continue }
            if let v = kvs.object(forKey: rk) {
                if let cur = defaults.object(forKey: k), base[k] != nil || blob(cur) == blob(v) { continue }     // lists were combined above
                defaults.set(v, forKey: k)
                arrived(k)
            } else if changed != nil {
                defaults.removeObject(forKey: k)
                base[k] = nil
            }
        }
    }
}

// MARK: - Mail accounts on every device

/// Your mail accounts follow you: their sign-ins travel in iCloud Keychain, and this list tells the other devices
/// which accounts to set up. Each device still downloads its own mail.
@MainActor
enum MailAccountSync {
    static let listKey = "sync.mailAccounts"
    static let removedKey = "sync.mailRemoved"
    private static let hiddenKey = "sync.mailNotHere"       // accounts you don't want on this device (stays on it)
    static func hide(_ id: String) {
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) + [id], forKey: hiddenKey)
    }
    private struct Entry: Codable { var id: String; var provider: String; var address: String; var displayName: String; var colorHex: String; var signature: String? }

    private static var kvs: NSUbiquitousKeyValueStore { .default }
    private static func list() -> [Entry] {
        kvs.data(forKey: listKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }
    private static var removed: Set<String> {
        get { Set(kvs.array(forKey: removedKey) as? [String] ?? []) }
        set { kvs.set(Array(newValue), forKey: removedKey) }
    }
    static func hasSignIn(_ id: String) -> Bool {
        KeychainStore.read("tokens.\(id)") != nil || KeychainStore.read("imap.\(id)") != nil
    }

    /// Accounts from your other devices that can't show mail here yet, because their sign-in never arrived.
    static func waiting(ctx: ModelContext) -> [MailAccountProblem] {
        let here = Set(((try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []).map(\.id)), gone = removed.union(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [])
        return list().compactMap { e in
            guard !here.contains(e.id), !gone.contains(e.id), !hasSignIn(e.id), let kind = MailProviderKind(rawValue: e.provider) else { return nil }
            return MailAccountProblem(id: e.id, provider: kind, address: e.address, kind: .notHere)
        }
    }

    /// Adds this device's accounts to the shared list.
    static func publish(ctx: ModelContext) {
        let local = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        var byId = Dictionary(list().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for a in local {
            byId[a.id] = Entry(id: a.id, provider: a.provider.rawValue, address: a.address, displayName: a.displayName, colorHex: a.colorHex, signature: a.signature)
        }
        let gone = removed
        let entries = byId.values.filter { !gone.contains($0.id) }.sorted { $0.id < $1.id }
        if let d = try? JSONEncoder().encode(entries), d != kvs.data(forKey: listKey) { kvs.set(d, forKey: listKey) }
    }

    /// Sets up accounts added on another device (once their sign-in has arrived), and drops ones you removed there.
    static func adopt(ctx: ModelContext) {
        let local = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        let localIds = Set(local.map(\.id))
        let gone = removed
        var added = 0
        for e in list() where !localIds.contains(e.id) && !gone.contains(e.id) && hasSignIn(e.id) {
            guard let kind = MailProviderKind(rawValue: e.provider) else { continue }
            let a = MailAccount(provider: kind, address: e.address, displayName: e.displayName, colorHex: e.colorHex)
            a.signature = e.signature
            ctx.insert(a)
            added += 1
        }
        var removedAny = false
        for a in local where gone.contains(a.id) && !hasSignIn(a.id) {
            let id = a.id
            for m in (try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.accountId == id }))) ?? [] { ctx.delete(m) }
            ctx.delete(a)
            removedAny = true
        }
        // Save only when something changed: a save wakes every screen that lists mail, tasks or notes.
        if added > 0 || removedAny { try? ctx.save() }
        if added > 0 { UndoCenter.shared.notify("Added \(added) mail account\(added == 1 ? "" : "s") from your other devices") }
    }

    static func didAdd(_ id: String, ctx: ModelContext) {
        var r = removed; r.remove(id); removed = r
        publish(ctx: ctx)
    }
    static func didRemove(_ id: String, ctx: ModelContext) {
        var r = removed; r.insert(id); removed = r
        publish(ctx: ctx)
    }
}
