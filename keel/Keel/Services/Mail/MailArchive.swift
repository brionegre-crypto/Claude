import Foundation
import SwiftData

/// Archives an email in its real mailbox, for places that only have the email. Hiding it in Keel alone left it in
/// your inbox everywhere else.
@MainActor
enum MailArchive {
    static func onServer(_ e: EmailMessage, ctx: ModelContext) {
        let owner = e.accountId, id = e.providerMessageId
        let accounts = (try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []
        guard let a = accounts.first(where: { $0.id == owner }) else { return }
        let p = MailProviderFactory.make(for: a)
        Task { try? await p.archive(id) }
    }
}
