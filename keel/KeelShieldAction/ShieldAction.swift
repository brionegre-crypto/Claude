import ManagedSettings
import Foundation

/// The block screen's button: counted as "went back" for that app, then the shield closes.
final class KeelShieldActionHandler: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        ShieldLog.wentBack()
        completionHandler(.close)
    }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        ShieldLog.wentBack()
        completionHandler(.close)
    }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        ShieldLog.wentBack()
        completionHandler(.close)
    }
}
