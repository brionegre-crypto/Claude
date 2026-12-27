import XCTest
import UIKit

/// How long each key holds up the keyboard. The screen redraws every 8.3 ms on a 120 Hz iPhone, so a key has to be
/// done well inside that. The limits leave room for a busy computer running the tests.
@MainActor
final class KeyboardSpeedTests: XCTestCase {
    private let sentence = "the meeting tomorrow morning is about the budget and we should bring teh notes becuase people will ask "

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "keyboard.nextwords.v1")
    }

    private func report(_ name: String, _ v: [Double]) {
        print(String(format: "KBSPEED %@: median %.2f ms, p95 %.2f ms, worst %.2f ms (n=%d)", name, v.percentile(0.5), v.percentile(0.95), v.max() ?? 0, v.count))
    }

    func testWordListsLoad() {
        report("load word ranks", [ms { WordRanks(resource: "words-en").preload() }])
        report("load slide words", [ms { SwipeDecoder().preload() }])
    }

    func testLettersAndSpaces() {
        WordRanks.forLanguage("en").preload()
        let t = Typist(); t.type("warm up teh keys ")
        var letters: [Double] = [], spaces: [Double] = [], capitals: [Double] = [], suggest: [Double] = []
        t.assist.warmUp()
        for _ in 0..<5 {
            for ch in sentence {
                let p = t.point(ch == " " ? "space" : String(ch))
                let d = ms { t.tap(p) }
                if ch == " " { spaces.append(d) } else { letters.append(d) }
                suggest.append(ms { _ = t.assist.suggestions() })
            }
            t.field.text = "Done. "
            capitals.append(ms { t.systemReportsChange() })
            t.field.text = ""
        }
        report("letter", letters); report("space with autocorrect", spaces); report("shift change", capitals); report("suggestions", suggest)
        print("KBSPEED slowest letters at", letters.enumerated().sorted { $0.element > $1.element }.prefix(4).map { "\($0.offset): \(String(format: "%.1f", $0.element))" })
        XCTAssertLessThan(suggest.percentile(0.95), 8, "suggestions")
        XCTAssertLessThan(letters.percentile(0.95), 8, "letters")
        XCTAssertLessThan(spaces.percentile(0.95), 8, "space")
    }

    func testBorderTaps() {
        WordRanks.forLanguage("en").preload()
        let t = Typist(); t.type("warm ")
        var v: [Double] = []
        for (a, b) in [("e", "r"), ("s", "d"), ("i", "o"), ("n", "m"), ("a", "s"), ("t", "y")] {
            for _ in 0..<10 {
                let p = t.point(a), q = t.point(b)
                v.append(ms { t.tap(CGPoint(x: (p.x + q.x) / 2, y: p.y)) }); t.field.text = "warm "
            }
        }
        report("border tap", v)
        XCTAssertLessThan(v.percentile(0.95), 8)
    }

    func testSlides() {
        SwipeDecoder.shared.preload()
        let t = Typist(); var v: [Double] = []
        for w in ["hello", "something", "tomorrow", "please", "because", "congregation", "the", "sunday", "community", "praying"] {
            // The quickest of three: what the slide costs, not what else the computer was doing.
            var tries: [Double] = []
            for _ in 0..<3 {
                let path = zip(w, w.dropFirst()).flatMap { a, b in
                    (0...10).map { i -> CGPoint in let p = t.point(String(a)), q = t.point(String(b)), f = CGFloat(i) / 10; return CGPoint(x: p.x + (q.x - p.x) * f, y: p.y + (q.y - p.y) * f) }
                }
                tries.append(ms { t.keys.onSwipe?(path, t.keys) }); t.field.text = ""
            }
            v.append(tries.min() ?? 0)
        }
        report("slide a word", v)
        XCTAssertLessThan(v.percentile(0.95), 16)
    }

    func testLearningNeverStalls() {
        for i in 0..<3_900 { NextWords.shared.learn("word\(i)", "next\(i % 50)") }
        let v = (0..<60).map { i in ms { NextWords.shared.learn("word\(i)", "again") } }
        report("learn a word pair", v)
        XCTAssertLessThan(v.max() ?? 0, 8)
    }
}
