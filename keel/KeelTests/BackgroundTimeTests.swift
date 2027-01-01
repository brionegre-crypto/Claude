import SwiftData
import XCTest
@testable import Keel

/// iPhone closes an app it pauses mid-save (0xdead10cc, build 343). Work must stop when time is up, and lose nothing.
@MainActor
final class BackgroundTimeTests: XCTestCase {
    private var away = false
    private var container: ModelContainer!
    private var engine: SyncEngine!
    private var server: FakeMail!
    private var kept: [String: Any?] = [:]
    private let keys = ["sync.pendingArrivals", "sync.pendingAlerts", "sync.pendingScan", "throttle.sync.heavy",
                        "throttle.sync.leave", "mail.promos.v1", "mail.retriage.v2"]

    override func setUp() async throws {
        let d = UserDefaults.standard
        for k in keys { kept[k] = d.object(forKey: k) }
        for k in keys.prefix(3) { d.removeObject(forKey: k) }
        d.set(Date().timeIntervalSince1970, forKey: "throttle.sync.heavy")       // just the mail, not the whole library
        d.set(true, forKey: "mail.promos.v1"); d.set(true, forKey: "mail.retriage.v2")
        BackgroundTime.isAway = { [unowned self] in away }
        let schema = Schema(KeelStore.syncedTypes + KeelStore.localTypes)
        container = try ModelContainer(for: schema, configurations:
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        engine = SyncEngine()
        engine.configure(container: container)
        server = FakeMail()
        MailProviderFactory.standIn = server
        container.mainContext.insert(MailAccount(provider: .gmail, address: "test@example.com", displayName: "Test"))
        try container.mainContext.save()
    }

    override func tearDown() async throws {
        MailProviderFactory.standIn = nil
        BackgroundTime.isAway = { UIApplication.shared.applicationState == .background }
        for (k, v) in kept { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
    }

    private var account: MailAccount { get throws { try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<MailAccount>()).first) } }
    private func stored() throws -> Int { try ModelContext(container).fetchCount(FetchDescriptor<EmailMessage>()) }

    func testWorkSavesOnceThenStops() async throws {
        away = true
        var saves = 0
        let time = BackgroundTime("test") { saves += 1 }
        XCTAssertFalse(time.isOver)
        XCTAssertTrue(time.isHeld)
        time.expire(); time.expire()
        XCTAssertTrue(time.isOver)
        XCTAssertEqual(saves, 1)
        XCTAssertFalse(time.has(0))
        XCTAssertTrue(time.isHeld, "Still held for a moment, so a save already under way can finish")
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(time.isHeld, "iPhone closes apps that don't let go in time")
        away = false
        XCTAssertFalse(time.isOver, "Back on screen, nothing needs to stop")
    }

    func testFinishedWorkIgnoresALateWarning() {
        var saves = 0
        let time = BackgroundTime("test") { saves += 1 }
        time.end()
        time.expire()
        XCTAssertEqual(saves, 0)
        XCTAssertFalse(time.isHeld)
    }

    /// A sign-in that ran out is said out loud, and the warning goes once mail comes in again.
    func testASignedOutAccountIsReportedUntilItsMailArrives() async throws {
        server.failure = MailHTTPError(status: 401)
        await engine.syncMail()
        XCTAssertEqual(engine.mailProblems[try account.id]?.kind, .signedOut)
        server.failure = nil
        await engine.syncMail()
        XCTAssertTrue(engine.mailProblems.isEmpty)
        XCTAssertEqual(try stored(), 1)
    }

    /// Time runs out while mail is downloading (the likeliest moment): nothing is written, and it all comes in next time.
    func testMailCutShortWhileDownloadingArrivesNextTime() async throws {
        server.onFetch = { [unowned self] in away = true; engine.hurry() }
        await engine.syncMail()
        XCTAssertEqual(try stored(), 0)
        XCTAssertNil(try account.syncCursor, "The account must not move past mail that was never stored")

        away = false; server.onFetch = {}
        await engine.syncMail()
        XCTAssertEqual(try stored(), 1)
        XCTAssertEqual(try account.syncCursor, "next")
        XCTAssertEqual(SyncEngine.pendingArrivals, [])
    }

    /// Time runs out after the mail is stored but before Keel has acted on it: it's remembered, not skipped.
    func testMailStoredButNotDealtWithIsFinishedNextTime() async throws {
        container.mainContext.insert(MailRule(field: "subject", contains: "lunch", action: "star"))
        try container.mainContext.save()
        server.onStar = { [unowned self] in away = true; engine.hurry() }
        await engine.syncMail()
        XCTAssertEqual(try stored(), 1)
        XCTAssertEqual(SyncEngine.pendingArrivals.count, 1)
        XCTAssertEqual(SyncEngine.pendingAlerts.count, 1)

        away = false; server.onStar = {}; server.empty = true
        await engine.syncMail()
        XCTAssertEqual(SyncEngine.pendingArrivals, [])
        XCTAssertEqual(SyncEngine.pendingAlerts, [])
        XCTAssertEqual(try stored(), 1)
    }
}

@MainActor
private final class FakeMail: MailProvider {
    var onFetch: () -> Void = {}
    var onStar: () -> Void = {}
    var empty = false
    var failure: Error?

    func fetchChanges(cursor: String?) async throws -> (messages: [FetchedMessage], cursor: String?) {
        onFetch()
        if let failure { throw failure }
        let m = FetchedMessage(providerId: "m1", threadId: "t1", from: "dana@example.com", fromName: "Dana", subject: "Lunch on Friday?",
                               snippet: "Are you free?", body: "Are you free?", date: Date(), isRead: false)
        return (empty ? [] : [m], "next")
    }
    func setStarred(_ providerId: String, starred: Bool) async throws { onStar() }
    func archive(_ providerId: String) async throws {}
    func markRead(_ providerId: String, read: Bool) async throws {}
    func trash(_ providerId: String) async throws {}
    func applyLabel(_ providerId: String, label: String) async throws {}
    func send(_ mail: OutgoingMail) async throws {}
    func fetchSent(since: Date) async throws -> [FetchedMessage] { [] }
    func search(_ query: String) async throws -> [FetchedMessage] { [] }
    func attachments(for providerId: String) async throws -> [MailAttachment] { [] }
    func download(_ attachment: MailAttachment, messageId: String) async throws -> Data { Data() }
}
