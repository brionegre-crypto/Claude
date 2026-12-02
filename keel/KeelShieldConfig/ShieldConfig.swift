import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Keel's own block screen (instead of Screen Time's plain one): the Captain's question, and every time it shows is
/// counted (shared with Keel through the app group) so Focus → Keel Pause can show blocked-app attempts per app.
final class ShieldConfig: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        ShieldLog.shown(application.localizedDisplayName ?? "An app")
        return screen(application.localizedDisplayName)
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        ShieldLog.shown(application.localizedDisplayName ?? category.localizedDisplayName ?? "An app")
        return screen(application.localizedDisplayName)
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        ShieldLog.shown(webDomain.domain ?? "A website")
        return screen(webDomain.domain)
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        ShieldLog.shown(webDomain.domain ?? "A website")
        return screen(webDomain.domain)
    }

    private func screen(_ name: String?) -> ShieldConfiguration {
        let today = ShieldLog.todayCount(name ?? "")
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterial,
            backgroundColor: UIColor(red: 0.96, green: 0.93, blue: 0.87, alpha: 1),
            icon: UIImage(systemName: "steeringwheel"),
            title: ShieldConfiguration.Label(text: "\(name ?? "This") can wait", color: UIColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1)),
            subtitle: ShieldConfiguration.Label(text: (today > 1 ? "That's \(today) tries today. " : "") + "What were you about to do? Your next thing is waiting in Keel.",
                                                color: UIColor(white: 0.35, alpha: 1)),
            primaryButtonLabel: ShieldConfiguration.Label(text: "Back to what matters", color: .white),
            primaryButtonBackgroundColor: UIColor(red: 0.78, green: 0.22, blue: 0.18, alpha: 1),
            secondaryButtonLabel: nil)
    }
}
