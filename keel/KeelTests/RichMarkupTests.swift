import XCTest
@testable import Keel

/// Rich text (beta) must save exactly what it loaded: any drift here would change people's notes.
@MainActor
final class RichMarkupTests: XCTestCase {
    private func roundTrip(_ s: String) -> String { RichMarkup.markup(RichMarkup.attributed(s)) }

    func testPlainTextUnchanged() {
        XCTAssertEqual(roundTrip("Just a normal line, with commas."), "Just a normal line, with commas.")
    }
    func testBoldItalicStrikeCode() {
        XCTAssertEqual(roundTrip("a **bold** word"), "a **bold** word")
        XCTAssertEqual(roundTrip("an *italic* word"), "an *italic* word")
        XCTAssertEqual(roundTrip("~~gone~~ now"), "~~gone~~ now")
        XCTAssertEqual(roundTrip("run `swift build` here"), "run `swift build` here")
    }
    func testUnderlineAndColours() {
        XCTAssertEqual(roundTrip("{u}under{/} line"), "{u}under{/} line")
        XCTAssertEqual(roundTrip("{c:red}red text{/}"), "{c:red}red text{/}")
        XCTAssertEqual(roundTrip("{b:green}marked{/}"), "{b:green}marked{/}")
        XCTAssertEqual(roundTrip("a ==highlight== here"), "a ==highlight== here")
    }
    func testLink() {
        XCTAssertEqual(roundTrip("see [Keel](https://example.com) now"), "see [Keel](https://example.com) now")
    }

    func testMixedAndNested() {
        XCTAssertEqual(roundTrip("**bold** and *italic* and ~~gone~~"), "**bold** and *italic* and ~~gone~~")
        XCTAssertEqual(roundTrip("***both***"), "***both***")
        XCTAssertEqual(roundTrip("Due **Dec 4, 2026** for [Weekly planning](com.keel.app://note/123)"), "Due **Dec 4, 2026** for [Weekly planning](com.keel.app://note/123)")
        XCTAssertEqual(roundTrip("#work #urgent call Sam"), "#work #urgent call Sam")
        XCTAssertEqual(roundTrip("Price: $5 * 3 = $15"), "Price: $5 * 3 = $15")
    }
}
