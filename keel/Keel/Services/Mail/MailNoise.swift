import Foundation
import SwiftData

/// Tells real people apart from machines. Automated mail (verification codes, alerts, receipts, bank and
/// card notices, newsletters) is never "Needs you", whatever the AI thought.
enum MailNoise {
    // Only addresses that are clearly machines. Business inboxes like info@, hello@, support@ or billing@ often carry
    // real replies (a support ticket, a booking), so those are judged by their content and the AI instead.
    private static let automatedSenders = ["noreply", "no-reply", "donotreply", "do-not-reply", "notification", "notify@", "alerts@", "alert@",
                                           "mailer", "bounce", "receipts@", "statements@", "news@", "newsletter", "updates@", "marketing", "digest"]

    /// Automated, but needs you: never left in Updates.
    private static let needsAction = ["action required", "action needed", "past due", "overdue", "payment failed", "payment declined",
                                      "card declined", "final notice", "suspicious", "unusual activity", "security alert", "account locked",
                                      "expires today", "expiring today", "last chance to respond", "response needed", "reply needed"]

    static func needsAttention(_ e: EmailMessage) -> Bool {
        remembered(e.id + "|na") {
            let subject = e.subject.lowercased()
            return needsAction.contains(where: subject.contains)
        }
    }

    /// Each email's answer, worked out once (the inbox asks for every row on every redraw).
    nonisolated(unsafe) private static var flagCache: [String: Bool] = [:]
    private static let flagLock = NSLock()
    private static func remembered(_ key: String, _ work: () -> Bool) -> Bool {
        flagLock.lock()
        if let hit = flagCache[key] { flagLock.unlock(); return hit }
        flagLock.unlock()
        let v = work()
        flagLock.lock()
        if flagCache.count > 10_000 { flagCache.removeAll() }
        flagCache[key] = v
        flagLock.unlock()
        return v
    }
    private static let automatedSubjects = ["verification code", "verify", "security code", "one-time", "one time", "otp", "passcode",
                                            "sign in", "sign-in", "signin", "log in", "login", "password", "2fa", "two-factor", "authentication",
                                            "your code", "confirm your", "receipt", "your order", "order #", "shipped", "delivered", "out for delivery",
                                            "declined", "transaction", "statement", "payment received", "autopay", "invoice available",
                                            "welcome to", "new device", "security alert", "unusual activity", "sudo"]

    /// Sending subdomains used by mailing services ("e.store.com", "mg.app.com", "notifications.site.com"). People write
    /// from their own domain or a mail provider, not from these.
    private static let machinePrefixes = ["e.", "em.", "mailer.", "mg.", "news.", "newsletter.", "notifications.", "notification.",
                                          "notify.", "alerts.", "info.", "messages.", "message.", "updates.", "reply.", "bounce.", "send.", "comms.", "txn.", "t."]

    /// A machine address, however it's spelled: no_reply@, no.reply@, noreply-xyz@, a service's sending subdomain, or
    /// a person's name relayed by a service ("Jane via TestFlight", "Sam (via Google Docs)").
    static func isMachineSender(_ e: EmailMessage) -> Bool {
        let addr = e.from.lowercased()
        let parts = addr.split(separator: "@", maxSplits: 1).map(String.init)
        let local = (parts.first ?? "").filter { $0.isLetter || $0.isNumber }
        if ["noreply", "donotreply", "dontreply", "notreply", "noresponse", "autoreply", "autoresponder", "mailerdaemon", "postmaster"].contains(where: local.contains) { return true }
        if let domain = parts.last, parts.count == 2, machinePrefixes.contains(where: domain.hasPrefix), domain.split(separator: ".").count >= 3 { return true }
        let name = " " + e.fromName.lowercased() + " "
        if name.contains(" via ") || name.contains("(via") { return true }
        return false
    }

    static func isAutomated(_ e: EmailMessage) -> Bool {
        remembered(e.id + "|auto") {
            let from = (e.from + " " + e.fromName).lowercased()
            let subject = e.subject.lowercased()
            if e.unsubscribeHeader != nil { return true }                      // bulk mail always carries one
            if isMachineSender(e) { return true }
            if automatedSenders.contains(where: from.contains) { return true }
            if automatedSubjects.contains(where: subject.contains) { return true }
            return false
        }
    }

    // MARK: Sales and promotions

    private static let promoWords = ["% off", "percent off", "flash sale", "big sale", "sale ends", "sale starts", "on sale", "limited time",
                                     "limited-time", "promo code", "coupon", "use code", "free shipping", "shop now", "buy now", "order now",
                                     "exclusive offer", "special offer", "deal of", "deals", "black friday", "cyber monday", "doorbuster",
                                     "new arrivals", "last chance", "ends tonight", "ends today", "ends soon", "don't miss", "save up to",
                                     "save $", "clearance", "bogo", "buy one", "gift with purchase", "members-only", "early access",
                                     "your cart", "left in your cart", "back in stock", "price drop", "upgrade now", "subscribe and save"]
    private static let pitchWords = ["quick call", "15 minutes", "15-minute", "20 minutes", "30-minute call", "book a demo",
                                     "schedule a demo", "a quick demo", "would you be open", "are you open to", "open to a",
                                     "our platform", "our solution", "our software", "our agency", "our team helps", "we help companies",
                                     "we help businesses", "we help brands", "we specialize in", "increase your revenue", "grow your business",
                                     "boost your", "more leads", "qualified leads", "lead generation", "seo services", "web design services",
                                     "partnership opportunity", "partner with you", "circling back", "following up on my last", "following up on my previous",
                                     "bumping this", "just bumping", "worth a conversation", "worth a chat", "grab time", "calendly.com",
                                     "reply stop", "reply \"stop\"", "not the right person", "who handles", "decision maker",
                                     "case study", "free audit", "free consultation"]

    /// Promotional or sales mail: store promotions, offers and cold sales pitches. These get their own
    /// "Sales & promos" tab, never count as needing you, and Keel never drafts replies to them.
    /// `knownSender`: someone you've written back to before. Their mail is never treated as a cold pitch.
    static func isSalesOrPromo(_ e: EmailMessage, knownSender: Bool = false) -> Bool {
        // Worked out once per email (the inbox asks for every row on every redraw).
        let key = e.id + (knownSender ? "|k" : "")
        promoLock.lock()
        if let hit = promoCache[key] { promoLock.unlock(); return hit }
        promoLock.unlock()
        let v = computeSalesOrPromo(e, knownSender: knownSender)
        promoLock.lock()
        if promoCache.count > 5_000 { promoCache.removeAll() }
        promoCache[key] = v
        promoLock.unlock()
        return v
    }
    nonisolated(unsafe) private static var promoCache: [String: Bool] = [:]

    /// Sorts your recent mail in the background right after Keel opens, so the first visit to the Inbox doesn't
    /// stop to read every email (about a third of a second with a big mailbox).
    static func warmUp() async {
        await Task.detached(priority: .utility) {
            let ctx = ModelContext(KeelStore.container)
            var d = FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isArchived }, sortBy: [SortDescriptor(\.receivedAt, order: .reverse)])
            d.fetchLimit = 1000
            let known = Set(((try? ctx.fetch(FetchDescriptor<SenderScore>())) ?? []).filter { $0.replies >= 1 }.map(\.sender))
            for e in (try? ctx.fetch(d)) ?? [] {
                _ = isSalesOrPromo(e, knownSender: known.contains(e.from.lowercased()))
                _ = isAutomated(e); _ = needsAttention(e)
            }
        }.value
    }
    private static let promoLock = NSLock()

    private static func computeSalesOrPromo(_ e: EmailMessage, knownSender: Bool) -> Bool {
        if needsAttention(e) { return false }
        let subject = e.subject.lowercased()
        let text = subject + " " + e.bodyPlain.prefix(2_000).lowercased()
        let from = (e.from + " " + e.fromName).lowercased()
        if from.contains("marketing") || from.contains("promo") || from.contains("offers@") || from.contains("deals@") || from.contains("sales@") { return true }
        let promoHits = promoWords.filter { text.contains($0) }.count
        if promoHits >= 2 || (promoHits >= 1 && e.unsubscribeHeader != nil) { return true }
        if subject.contains("% off") || (subject.contains(" sale") && (subject.contains("off") || subject.contains("ends"))) { return true }
        // A cold pitch written to look personal: several sales phrases at once.
        guard !knownSender else { return false }
        let pitchHits = pitchWords.filter { text.contains($0) }.count
        return pitchHits >= 3
    }

    /// Mail a person actually wrote to you and is waiting on.
    static func needsYou(_ e: EmailMessage, myAddresses: Set<String>) -> Bool {
        guard !e.isArchived, !e.isRead || e.isStarred,
              e.category == .important || e.category == .actionable,
              !myAddresses.contains(e.from.lowercased()),
              e.receivedAt > Date().addingTimeInterval(-7 * 86_400) else { return false }
        return !isAutomated(e) && !isSalesOrPromo(e)
    }
}
