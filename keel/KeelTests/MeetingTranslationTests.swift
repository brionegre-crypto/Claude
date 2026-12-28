import XCTest
@testable import Keel

/// Meeting translation: times and speakers survive, figures can't change unnoticed, and nothing is dropped.
@MainActor
final class MeetingTranslationTests: XCTestCase {
    private let spanish = """
    [00:03] Speaker 1: Bueno, vamos al grano: el lanzamiento se retrasa hasta marzo.
    [00:15] Priya: El presupuesto son 48.500 euros sin IVA, y todavía no está aprobado.
    [00:31] Speaker 1: Entonces llamo a Northwind el martes por la tarde.
    """

    func testLinesComeApartAndGoBackTogether() {
        let l = TranscriptLine.parse(spanish)
        XCTAssertEqual(l.map(\.speaker), ["Speaker 1", "Priya", "Speaker 1"])
        XCTAssertEqual(l.map(\.stamp), ["[00:03]", "[00:15]", "[00:31]"])
        XCTAssertTrue(l[0].text.hasPrefix("Bueno, vamos al grano:"))
        XCTAssertEqual(TranscriptLine.render(l), spanish)
        // No labels: a colon early in a sentence isn't a speaker, and "[Music]" isn't a time.
        XCTAssertEqual(TranscriptLine.parse("[00:01] note: buy milk").first?.text, "note: buy milk")
        XCTAssertEqual(TranscriptLine.parse("[Music] hello").first?.stamp, "")
    }

    func testNamesWithoutCapitalsAreSpeakersToo() {
        let t = MeetingTranscribe.rename("Speaker 1", to: "田中", in: "[00:01] Speaker 1: はい。\n[00:05] Speaker 2: そうですね。")
        XCTAssertEqual(MeetingTranscribe.speakerLabels(in: t), ["田中", "Speaker 2"])
    }

    func testFiguresCantChange() {
        let ok: [(String, String)] = [("son 48.500 euros", "it's 48,500 euros"), ("a las 16:30", "at 4:30 PM"), ("3,000,000 de euros", "3 million euros"),
                                      ("1.500.000 euros", "1.5 million euros"), ("3,000,000 yen", "300万円"), ("el 5 de mayo", "on May fifth"),
                                      ("quince de marzo", "March 15"), ("２０２７年", "in 2027"), ("un 12,5 %", "12.5%")]
        for (a, b) in ok { XCTAssertTrue(TranslationCheck.keepsFigures(a, b), "\(a) → \(b)") }
        let bad: [(String, String)] = [("3,000,000 yen", "300 million yen"), ("48.500 euros", "45,800 euros"), ("48.500 euros", "some euros"),
                                       ("en 2027", "in 2026"), ("3,000,000 de euros", "3 euros"), ("el 25 y el 27", "on the 25th")]
        for (a, b) in bad { XCTAssertFalse(TranslationCheck.keepsFigures(a, b), "\(a) → \(b)") }
        XCTAssertTrue(TranslationCheck.hasSpelledSize("予算は三百万円です"))
        XCTAssertTrue(TranslationCheck.hasSpelledSize("son tres millones"))
        XCTAssertFalse(TranslationCheck.hasSpelledSize("nos vemos el martes"))
    }

    func testTheWholeTranscriptKeepsItsShape() async {
        let texts = TranscriptLine.parse(spanish).map(\.text)
        var prompts: [String] = []
        let r = await MeetingTranslator.translate(texts, to: "en", names: ["Priya"], topic: "Launch") { system, user in
            prompts.append(system + user)
            // Out of order, repeated, and with a line nobody asked for.
            return .init(lines: [.init(n: 3, text: "Then I'll call Northwind on Tuesday afternoon."), .init(n: 9, text: "Extra"),
                                 .init(n: 1, text: "Right, let's get to the point: the launch slips to March."), .init(n: 1, text: "Again"),
                                 .init(n: 2, text: "The budget is 48,500 euros before VAT, and it isn't approved yet.")])
        }
        XCTAssertEqual(r.texts, ["Right, let's get to the point: the launch slips to March.",
                                 "The budget is 48,500 euros before VAT, and it isn't approved yet.",
                                 "Then I'll call Northwind on Tuesday afternoon."])
        XCTAssertTrue(r.untranslated.isEmpty)
        XCTAssertTrue(prompts[0].contains("NAMES: Priya") && prompts[0].contains("MEETING: Launch") && prompts[0].contains("into English"))
    }

    func testAWrongFigureOrAMissingLineIsNeverPassedOff() async {
        let texts = TranscriptLine.parse(spanish).map(\.text)
        let r = await MeetingTranslator.translate(texts, to: "en") { _, _ in
            .init(lines: [.init(n: 1, text: "Right, let's get to the point: the launch slips to March."), .init(n: 2, text: "The budget is 45,800 euros before VAT.")])
        }
        XCTAssertFalse(r.texts[1].contains("45,800"))
        XCTAssertEqual(r.texts.count, 3)
        for i in 1...2 {                                             // done by another translator, or shown as spoken and counted
            XCTAssertEqual(r.untranslated.contains(i), r.texts[i] == texts[i])
        }
    }

    func testLinesAlreadyInYourLanguageAreLeftAlone() async {
        var asked = ""
        let r = await MeetingTranslator.translate(["Let's start with the budget for next year.", "Me parece bien, empezamos por el presupuesto.", "12:30", ""], to: "en") { _, user in
            asked = user
            return .init(lines: [.init(n: 1, text: "Sounds good, let's start with the budget.")])
        }
        XCTAssertFalse(asked.contains("1. Let's start"))
        XCTAssertEqual(r.texts, ["Let's start with the budget for next year.", "Sounds good, let's start with the budget.", "12:30", ""])
    }

    func testLongMeetingsAreSentInPartsAndNothingIsLost() async {
        let texts = (0..<230).map { "Línea número \($0): seguimos hablando del presupuesto y de los plazos del proyecto." }
        var calls = 0
        let r = await MeetingTranslator.translate(texts, to: "en") { _, user in
            calls += 1
            let lines = user.components(separatedBy: "LINES:\n")[1].split(separator: "\n")
            return .init(lines: lines.enumerated().map { i, l in
                .init(n: i + 1, text: "Line number \(TranslationCheck.figures(String(l))[1]): we are still talking about the budget and the project deadlines.") })
        }
        XCTAssertGreaterThan(calls, 4)
        for i in texts.indices { XCTAssertTrue(r.texts[i].hasPrefix("Line number \(i):"), r.texts[i]) }
    }

    func testLanguages() {
        XCTAssertEqual(MeetingLanguage.detect("Bueno, vamos a empezar con el presupuesto", fallback: nil), "es")
        XCTAssertEqual(MeetingLanguage.detect("OK", fallback: "es"), "es")
        XCTAssertTrue(MeetingLanguage.same("es_MX", "es"))
        XCTAssertFalse(MeetingLanguage.same("zh_CN", "zh_TW"))
        XCTAssertEqual(MeetingLanguage.dominant(spanish), "es")
        XCTAssertGreaterThan(MeetingWords.count("来週の火曜日までに見積もりを送ります。"), 5)
        XCTAssertEqual(MeetingWords.count("one two three"), 3)
    }

    func testANoteToShareKeepsNamesAndLeavesTheTranscriptOut() async {
        var t = NoteBlock(kind: .toggle, text: "Transcript"); t.body = spanish
        var old = NoteBlock(kind: .toggle, text: "Transcript in French"); old.body = "x"
        let blocks = [NoteBlock(kind: .heading2, text: "Action items"), NoteBlock(kind: .todo, text: "**Priya**: send the final budget to everyone"), .init(kind: .divider, text: ""), old, t]
        XCTAssertEqual(NoteTranslation.transcript(in: blocks), 4)
        let (copy, _) = await NoteTranslation.copyBlocks(blocks, target: "en")
        XCTAssertEqual(copy.map(\.text), ["Action items", "**Priya**: send the final budget to everyone"])
        XCTAssertNotEqual(copy[0].id, blocks[0].id)
    }

    func testAskingLooksThroughTheWholeMeeting() {
        let long = (0..<400).map { "[00:\($0)] Line \($0) about something that was said" }.joined(separator: "\n")
        let p = MeetingAI.pieces(long, limit: 1_000)
        XCTAssertTrue(p.allSatisfy { $0.count <= 1_000 })
        XCTAssertEqual(p.joined(separator: "\n"), long)
        XCTAssertEqual(MeetingAI.pieces(String(repeating: "あ", count: 2_500), limit: 1_000).joined(separator: "").filter { $0 == "あ" }.count, 2_500)
    }
}
