import DeviceActivity
import ManagedSettings
import FamilyControls
import Foundation

/// Scheduled app blocks: iOS runs this at the start and end of each scheduled window, even when Keel is closed.
/// It applies the apps you picked in Keel (shared through the App Group) and lifts them when the window ends.
final class FocusMonitor: DeviceActivityMonitor {
    private let store = ManagedSettingsStore(named: .init("keel.schedule"))
    private let defaults = UserDefaults(suiteName: "group.com.briangreenejr.keel")

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard let d = defaults?.data(forKey: "focus.schedule.selection"),
              let sel = try? JSONDecoder().decode(FamilyActivitySelection.self, from: d) else { return }
        store.shield.applications = sel.applicationTokens.isEmpty ? nil : sel.applicationTokens
        store.shield.applicationCategories = sel.categoryTokens.isEmpty ? nil : .specific(sel.categoryTokens)
        store.shield.webDomains = sel.webDomainTokens.isEmpty ? nil : sel.webDomainTokens
        store.application.denyAppRemoval = true          // no deleting Keel to get around a scheduled block
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        // Another window (or a focus block on your calendar) is still running: its block stays.
        if BlockWindow.blocking(defaults, except: activity.rawValue) { return }
        store.clearAllSettings()
    }
}
