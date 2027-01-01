import XCTest
@testable import Keel

/// Someone new starts simple; someone who already has a Today keeps it.
@MainActor
final class StarterHomeTests: XCTestCase {
    private var d: UserDefaults!
    override func setUp() { d = UserDefaults(suiteName: "starter-tests"); d.removePersistentDomain(forName: "starter-tests") }
    override func tearDown() { d.removePersistentDomain(forName: "starter-tests") }

    func testSimpleIsThreeBlocks() {
        XCTAssertTrue(StarterHome.isNew(d, existingAccount: false))
        StarterHome.simple.apply(d)
        let page = PagePrefs.decode(d.string(forKey: StarterHome.pageKey) ?? "")
        XCTAssertEqual(page.blocks?.map(\.kind), ["now", "timeline", "anytime"])
        XCTAssertEqual(page.placed, true, "cards would be put in front by themselves")
        XCTAssertEqual(BoardMath.decode(d.string(forKey: StarterHome.boardKey) ?? "") { _ in true }.map(\.id), ["now", "day", "tasks"])
        XCTAssertEqual(HomeModules.current(d.string(forKey: HomeModules.key) ?? ""), [.dayCheck, .calmDay])
    }

    func testEverythingLeavesTheDefaults() {
        StarterHome.everything.apply(d)
        XCTAssertNil(d.string(forKey: StarterHome.pageKey)); XCTAssertNil(d.string(forKey: HomeModules.key))
    }

    func testEveryBlockExists() {
        for s in StarterHome.allCases {
            for b in s.blocks ?? [] { XCTAssertNotNil(CanvasBlock(b, on: .today), b) }
            for b in s.board ?? [] { XCTAssertNotNil(BoardOwn(rawValue: b.id), b.id) }
        }
        let own = DesignBlock.allCases.filter { $0.page == .today }.map { CardGallery.Item(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        let groups = PageCard.popularFirst(own)
        XCTAssertEqual(groups[0].items.count, 8)
        let ids = groups.flatMap { $0.items.map(\.id) }
        XCTAssertEqual(ids.count, Set(ids).count, "a card is listed twice")
    }

    func testSomeoneWithATodayIsLeftAlone() {
        XCTAssertFalse(StarterHome.isNew(d, existingAccount: true))
        for key in [Discover.seenKey, StarterHome.pageKey, HomeModules.key, StarterHome.boardKey] {
            d.set("something", forKey: key)
            XCTAssertFalse(StarterHome.isNew(d, existingAccount: false), key)
            d.removeObject(forKey: key)
        }
    }
}
