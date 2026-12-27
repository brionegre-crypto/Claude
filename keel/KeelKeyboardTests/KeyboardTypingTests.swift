import XCTest
import UIKit

/// What the Keel keyboard types, driven by touches on its real keys.
@MainActor
final class KeyboardTypingTests: XCTestCase {
    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "keyboard.nextwords.v1")
        // Undoing a correction teaches the iPhone the word, which would carry over from the last run.
        for w in ["teh", "adn", "wiht", "thier", "tommorow"] { UITextChecker.unlearnWord(w) }
        WordRanks.forLanguage("en").preload(); SwipeDecoder.shared.preload()
    }

    func testTypesASentence() {
        let t = Typist(); t.type("hello there how are you")
        XCTAssertEqual(t.text, "Hello there how are you")
    }

    func testEveryLetterTypesItself() {
        for c in "abcdefghijklmnopqrstuvwxyz" {
            let t = Typist(); t.field.text = "x "; t.keys.autoShift(); t.tap(String(c))
            XCTAssertEqual(t.text, "x " + String(c))
        }
    }

    func testAutocorrectAndUndo() {
        let t = Typist(); t.type("and teh ")
        XCTAssertEqual(t.text, "And the ")
        t.tap("delete")
        XCTAssertEqual(t.text, "And teh", "Delete straight after puts back what you typed")
    }

    func testContractions() {
        let t = Typist(); t.type("i dont know im sure ")
        XCTAssertEqual(t.text, "I don't know I'm sure ")
    }

    func testDoubleSpaceMakesAPeriodAndACapital() {
        let t = Typist(); t.type("hello  there")
        XCTAssertEqual(t.text, "Hello. There")
    }

    func testReturnStartsWithACapital() {
        let t = Typist(); t.type("yes\nno")
        XCTAssertEqual(t.text, "Yes\nNo")
    }

    /// A typed apostrophe goes in curly, and the word is still one word: "don’t", not "t".
    func testTypedApostropheKeepsTheWordWhole() {
        let t = Typist(); t.type("we don't")
        XCTAssertEqual(t.text, "We don’t")
        XCTAssertEqual(t.assist.currentWord.count, 5, "the word is don’t, not t")
        t.type(" ")
        XCTAssertEqual(t.text, "We don’t ")
    }

    func testAcceptingASuggestionReplacesTheWholeApostropheWord() {
        let t = Typist(); t.type("we don't")
        t.assist.accept("doesn't")
        XCTAssertEqual(t.text, "We doesn't ")
    }

    func testApostropheInANameFieldKeepsLowercase() {
        let t = Typist(); t.keys.capsMode = .words; t.keys.autoShift()
        t.type("don't stop")
        XCTAssertEqual(t.text, "Don’t Stop")
    }

    func testPeriodAfterASuggestionSitsAgainstTheWord() {
        let t = Typist(); t.type("see you tomor")
        t.assist.accept("tomorrow"); t.systemReportsChange()
        t.type(".")
        XCTAssertEqual(t.text, "See you tomorrow.")
    }

    /// Two thumbs overlap: the next key goes down before the last one lifts.
    func testRollover() {
        let t = Typist()
        var held: Finger?
        for name in ["t", "h", "e", "space", "c", "a", "t"] {
            let f = t.down(t.point(name)); if let h = held { t.up(h) }; t.systemReportsChange(); held = f
        }
        if let h = held { t.up(h) }
        XCTAssertEqual(t.text, "The cat")
    }

    /// Space on the numbers page goes back to letters even when the next letter is already down.
    func testRolloverFromNumbersToLetters() {
        let t = Typist(); t.field.text = "room "; t.keys.autoShift()
        let a = t.point("a")
        t.type("5")
        let s = t.down(t.point("space")); let f = t.down(a); t.up(s); t.up(f)
        XCTAssertEqual(t.text, "room 5 a")
    }

    /// A border tap uses the letters typed so far, including one whose finger is still down.
    func testBorderTapCountsTheLetterStillHeld() {
        let t = Typist(); t.field.text = "in "; t.keys.autoShift()
        t.tap("t")
        let h = t.down(t.point("h"))
        let e = t.point("e"), r = t.point("r")
        let border = CGPoint(x: (e.x + r.x) / 2 + 1.5, y: e.y)      // a hair nearer r
        let f = t.down(border); t.up(h); t.up(f)
        XCTAssertEqual(t.text, "in the")
    }

    /// Shift you tapped yourself stays, though iOS reports the last key's change a moment later.
    func testShiftYouTappedIsNotTakenBack() {
        let t = Typist(); t.type("ask ")
        t.tap("shift"); t.systemReportsChange()
        t.tap("s")
        t.type("am")
        XCTAssertEqual(t.text, "Ask Sam")
    }

    func testCapsLock() {
        let t = Typist(); t.field.text = "x "; t.keys.autoShift()
        t.tap("shift"); t.tap("shift")
        t.type("ok")
        XCTAssertEqual(t.text, "x OK")
    }

    func testDeleteAndDeleteWord() {
        let t = Typist(); t.type("good morning")
        t.tap("delete"); XCTAssertEqual(t.text, "Good mornin")
        t.assist.deleteWord(); XCTAssertEqual(t.text, "Good ")
    }

    func testEmailFieldStaysLowercaseAndUncorrected() {
        let t = Typist(); t.keys.capsMode = .none; t.keys.layout = .email; t.assist.autocorrects = false; t.keys.autoShift()
        t.type("teh"); t.tap("@"); t.type("mail")
        XCTAssertEqual(t.text, "teh@mail")
    }

    func testPasswordsAreNeitherSuggestedNorLearned() {
        let t = Typist(); t.assist.suggests = false; t.assist.autocorrects = false
        t.type("zebra lantern zebra lantern ")
        XCTAssertEqual(t.assist.suggestions(), [])
        XCTAssertEqual(NextWords.shared.count(after: "zebra", "lantern"), 0)
    }

    func testSlideToType() {
        for w in ["hello", "there", "today", "morning", "please", "work", "with", "about", "because", "church"] {
            let t = Typist(); t.field.text = "x "; t.keys.autoShift(); t.slide(w)
            XCTAssertTrue(t.swiped.contains(w), "\(w): got \(t.swiped)")
        }
    }

    func testSlideInAnEmailFieldStaysLowercase() {
        let t = Typist(); t.keys.capsMode = .none; t.keys.autoShift(); t.slide("hello")
        XCTAssertEqual(t.text, "hello")
    }

    func testCommonTyposAreFixed() {
        for (typo, word) in [("adn", "and"), ("becuase", "because"), ("recieve", "receive"), ("tommorow", "tomorrow"), ("definately", "definitely"), ("wiht", "with"), ("thier", "their")] {
            let t = Typist(); t.field.text = "x "; t.keys.autoShift(); t.type(typo + " ")
            XCTAssertEqual(t.text, "x \(word) ")
        }
    }

    func testAWordYouPutBackIsNotCorrectedAgain() {
        let t = Typist(); t.field.text = "x "; t.keys.autoShift(); t.type("teh ")
        t.tap("delete"); t.type(" "); t.type("teh ")
        XCTAssertEqual(t.text, "x teh teh ")
        UITextChecker.unlearnWord("teh")
    }

    /// Taps that land a little off, as thumbs do, still give the words you meant.
    func testSloppyTaps() {
        var seed: UInt64 = 7
        func jitter(_ r: CGFloat) -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (CGFloat(seed >> 40) / CGFloat(1 << 24) * 2 - 1) * r }
        let words = "please send the notes before the meeting tomorrow because everyone will want them and thank you again for helping with dinner on sunday after church".split(separator: " ").map(String.init)
        var right = 0, total = 0
        for _ in 0..<8 { for w in words {
            let t = Typist(); t.field.text = "x "; t.keys.autoShift()
            for c in w { let p = t.point(String(c)); t.tap(CGPoint(x: p.x + jitter(24), y: p.y + jitter(20))) }
            t.tap("space"); total += 1
            if t.text.lowercased() == "x \(w) " { right += 1 }
        } }
        print("KBSPEED sloppy taps: \(right) of \(total) words right")
        XCTAssertGreaterThan(Double(right) / Double(total), 0.85)
    }

    /// Names the word list doesn't have must come out as typed.
    func testNamesAreLeftAlone() {
        for n in ["Keel", "Britt", "Brittney", "COGIC", "Enoch", "Greene", "Priya", "Tamika", "DeShawn", "Oluwaseun", "Kroger", "Shopify", "Supabase"] {
            let t = Typist(); t.field.text = "I met " + n
            t.tap("space")
            XCTAssertEqual(t.text, "I met \(n) ")
        }
    }

    func testCorrectWordsAreLeftAlone() {
        let s = "the quick brown fox jumps over the lazy dog while we talk about faith work family and grace "
        let t = Typist(); t.field.text = "x "; t.keys.autoShift(); t.type(s)
        XCTAssertEqual(t.text, "x " + s)
    }
}
