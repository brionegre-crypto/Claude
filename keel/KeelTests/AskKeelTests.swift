import SwiftData
import XCTest
@testable import Keel

/// Ask Keel: finds the right lines, checks what a model wrote, and says so when the answer isn't there.
final class AskKeelTests: XCTestCase {
    private let cal = Calendar.current
    private func day(_ m: Int, _ d: Int, _ h: Int = 9, year: Int = 2026) -> Date { cal.date(from: DateComponents(year: year, month: m, day: d, hour: h))! }
    private var now: Date { day(12, 23, 10) }

    private lazy var library: [AskPassage] = {
        let docs = [
            AskDoc(kind: .meeting, id: "old", title: "Harbor launch sync", date: day(12, 2), text: "The launch date is March 3. The budget is $48,500."),
            AskDoc(kind: .meeting, id: "new", title: "Harbor launch sync", date: day(12, 16), text: "We agreed to move the launch from March 3 to March 17 because the packaging is late."),
            AskDoc(kind: .mail, id: "table", title: "Your booking at The Lantern", date: day(12, 20), who: "from The Lantern", text: "Your table for 6 is confirmed for Saturday, January 9 at 7:30 PM. The address is 14 Quay Street."),
            AskDoc(kind: .task, id: "tax", title: "Pay property tax", date: day(12, 31), text: "Not done yet. Due December 31, 2026. List: Home\n$1,284 online."),
            AskDoc(kind: .note, id: "ja", title: "予算メモ", date: day(12, 1), text: "来年の予算は三百万円です。田中さんが確認します。"),
        ] + (0..<300).map { AskDoc(kind: .note, id: "n\($0)", title: "Garden \($0)", date: day(6, 1), text: "Tomatoes and soil, day \($0 % 28 + 1). Cost $\($0 + 5).") }
        return docs.flatMap { AskPassage.cut($0) }
    }()
    private func ids(_ q: String, after p: String? = nil) -> [String] { AskRank.find(q, after: p, in: library, now: now).hits.map(\.passage.itemId) }

    func testFindsTheRightThing() {
        XCTAssertEqual(Set(ids("When is the Harbor launch?")), ["old", "new"])
        XCTAssertEqual(ids("What time is our table at The Lantern?").first, "table")
        XCTAssertEqual(ids("what's the address?", after: "What time is our table at The Lantern?").first, "table")
        XCTAssertEqual(ids("来年の予算は？").first, "ja")
        XCTAssertTrue(ids("Who won the chess tournament?").isEmpty)
    }

    func testListsNeedNoModel() {
        let tasks = AskRank.find("What tasks are due this month?", after: nil, in: library, now: now)
        XCTAssertTrue(tasks.query.isList)
        XCTAssertEqual(tasks.hits.map(\.passage.itemId), ["tax"])
        XCTAssertEqual(ids("What meetings did I have last week?"), ["new"])
        // After an earlier question, a list is still a list.
        XCTAssertEqual(ids("What meetings did I have last week?", after: "Who is my dentist?"), ["new"])
    }

    func testTimesInQuestions() {
        func r(_ q: String) -> Range<Date>? { AskQuery(q, now: now).range }
        XCTAssertEqual(r("what did I do yesterday"), day(12, 22, 0)..<day(12, 23, 0))
        XCTAssertEqual(r("notes from the last 10 days")?.lowerBound, day(12, 13, 0))
        XCTAssertEqual(r("what happened in March?"), day(3, 1, 0)..<day(4, 1, 0))
        XCTAssertEqual(AskQuery("trips in november", now: day(3, 5)).range, day(11, 1, 0, year: 2025)..<day(12, 1, 0, year: 2025))
        XCTAssertNil(r("may I have the recipe"))
    }

    private func review(_ a: String, _ q: String = "q", _ i: [String] = ["new", "old", "table"]) -> AskCheck.Result {
        AskCheck.review(a, question: q, passages: i.map { id in library.first { $0.itemId == id }! })
    }

    func testWrongFiguresNeverGetThrough() {
        XCTAssertEqual(review("The budget is $48,500. [2]").text, "The budget is $48,500. [2]")
        XCTAssertEqual(review("The budget is 48.5k. [2]").dropped, 0)
        let bad = review("The budget is $45,800. [2]")
        XCTAssertEqual(bad.dropped, 1); XCTAssertTrue(bad.text.isEmpty)
        XCTAssertEqual(review("The table is at 8:30 PM. [3]").dropped, 1)
        XCTAssertEqual(review("The table is at 7:30 in the evening. [3]").dropped, 0)
        // A wrong month or a stranger's name stays, with a warning.
        XCTAssertEqual(review("It launches in April. [1]").doubts, ["April"])
        XCTAssertEqual(review("The launch was moved by Gregor. [1]").doubts, ["Gregor"])
        // A name that is only in the question isn't proof.
        XCTAssertEqual(review("Your table in Tokyo is at 7:30 PM. [3]", "What time is my table in Tokyo?").doubts, ["Tokyo"])
    }

    func testTheNothingHereSignalIsNeverShown() {
        XCTAssertEqual(review("The budget is $48,500. [2]\nThe sources don't say who approved it. NOT FOUND for the approver.").text.contains("NOT FOUND"), false)
    }

    func testSourceNumbersAreCorrected() {
        XCTAssertEqual(review("The address is 14 Quay Street. [1]").used, [3])
        XCTAssertEqual(review("The address is 14 Quay Street.").used, [3])
        XCTAssertEqual(review("The address is 14 Quay Street [9].").used, [3])
    }

    func testAnOldDateIsReplaced() async {
        let p = AskRank.find("When is the Harbor launch?", after: nil, in: library, now: now).hits.map(\.passage)
        // A model that keeps repeating the old date.
        let stubborn = await AskEngine.answer("When is the Harbor launch?", from: p) { _, _ in "The launch is on March 3. [2]" }
        XCTAssertTrue(stubborn.text.contains("March 17"), stubborn.text)
        let right = await AskEngine.answer("When is the Harbor launch?", from: p) { _, _ in "The launch is on March 17. [1]" }
        XCTAssertEqual(right.text, "The launch is on March 17. [1]")
        XCTAssertEqual(right.status, .checked)
    }

    func testWithoutAModelYouGetYourOwnWords() async {
        let p = AskRank.find("What time is our table at The Lantern?", after: nil, in: library, now: now).hits.map(\.passage)
        let a = await AskEngine.answer("What time is our table at The Lantern?", from: p, model: nil)
        XCTAssertEqual(a.status, .quotes)
        XCTAssertTrue(a.text.contains("7:30 PM"))
        // A model that only makes things up is replaced by your own words too.
        let liar = await AskEngine.answer("What time is our table at The Lantern?", from: p) { _, _ in "It is at 9:45 PM. [1]" }
        XCTAssertEqual(liar.status, .quotes)
        let none = await AskEngine.answer("x", from: [], model: nil)
        XCTAssertEqual(none.status, .nothing)
    }

    @MainActor func testLockedPagesAreNeverRead() async throws {
        let box = try ModelContainer(for: Note.self, NoteAttachment.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let open = Note(title: "Cabin", blocks: [NoteBlock(kind: .text, text: "Password: maple-otter-93")])
        let secret = Note(title: "Diary", blocks: [NoteBlock(kind: .text, text: "Nobody may read this")]); secret.isLocked = true
        box.mainContext.insert(open); box.mainContext.insert(secret)
        try box.mainContext.save()
        let lib = AskLibrary()
        let first = await lib.passages(box, scope: .notes, events: []).map(\.title)
        XCTAssertEqual(first, ["Cabin"])
        open.isLocked = true
        try box.mainContext.save()
        let after = await lib.passages(box, scope: .notes, events: [])
        XCTAssertTrue(after.isEmpty)
    }

    /// Ten thousand passages: a question must still feel instant.
    func testSearchIsQuickInABigLibrary() {
        let docs = (0..<5_000).map { i in AskDoc(kind: .note, id: "\(i)", title: "Page \(i)", date: now, text: (0..<28).map { "Some words about topic \(i % 90) and more, line \($0)." }.joined(separator: "\n")) }
        let all = docs.flatMap { AskPassage.cut($0) }
        XCTAssertGreaterThan(all.count, 9_000)
        let t = Date()
        _ = AskRank.find("what did we decide about topic 42", after: nil, in: all, now: now)
        let s = Date().timeIntervalSince(t)
        print("ASK search over \(all.count) passages: \(Int(s * 1000)) ms")
        XCTAssertLessThan(s, 1.5)
    }
}

/// Web answers: the right words go out, the pages come back, and nothing odd can be opened from one.
@MainActor
final class AskWebTests: XCTestCase {
    /// Plays the part of each AI company, with replies in the shape their documentation gives.
    final class Fake: URLProtocol {
        nonisolated(unsafe) static var bodies: [String] = []
        static let replies: [String: String] = [
            "api.anthropic.com": #"{"stop_reason":"end_turn","content":[{"type":"text","text":"I'll search for that."},{"type":"server_tool_use","id":"s","name":"web_search","input":{}},{"type":"web_search_tool_result","tool_use_id":"s","content":[]},{"type":"text","text":"It opens "},{"type":"text","text":"at 9 AM.","citations":[{"type":"web_search_result_location","url":"https://museum.example/hours","title":"Hours"},{"type":"web_search_result_location","url":"https://museum.example/hours","title":"Hours"},{"type":"web_search_result_location","url":"javascript:alert(1)","title":"Bad"}]}]}"#,
            "api.openai.com": #"{"output":[{"type":"web_search_call"},{"type":"message","content":[{"type":"output_text","text":"It opens at 9 AM.","annotations":[{"type":"url_citation","url":"https://museum.example/hours","title":"Hours"}]}]}]}"#,
            "generativelanguage.googleapis.com": #"{"candidates":[{"content":{"parts":[{"text":"It opens at 9 AM."}]},"groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://museum.example/hours","title":"Hours"}}]}}]}"#,
            "openrouter.ai": #"{"choices":[{"message":{"content":"It opens at 9 AM.","annotations":[{"type":"url_citation","url_citation":{"url":"https://museum.example/hours","title":"Hours"}}]}}]}"#,
        ]
        override class func canInit(with r: URLRequest) -> Bool { replies[r.url?.host() ?? ""] != nil }
        override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
        override func startLoading() {
            if let s = request.httpBodyStream {
                s.open(); var d = Data(); var b = [UInt8](repeating: 0, count: 4_096)
                while case let n = s.read(&b, maxLength: b.count), n > 0 { d.append(b, count: n) }
                Self.bodies.append(String(decoding: d, as: UTF8.self))
            }
            let u = request.url!
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: u, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.replies[u.host()!]!.utf8)); client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func testEveryProviderGivesAnAnswerWithItsPages() async throws {
        let all: [AIProvider] = [.claude, .openai, .gemini, .openrouter]
        try XCTSkipIf(all.contains { KeychainStore.read($0.keychainKey) != nil }, "A real key is saved here")
        URLProtocol.registerClass(Fake.self)
        defer {
            URLProtocol.unregisterClass(Fake.self)
            for p in all { KeychainStore.delete(p.keychainKey) }
            UserDefaults.standard.removeObject(forKey: "ai.provider")
        }
        for p in all {
            KeychainStore.save("test-not-a-real-key", for: p.keychainKey)
            UserDefaults.standard.set(p.rawValue, forKey: "ai.provider")
            Fake.bodies = []
            let a = await AskWeb.search("When does the museum open?")
            XCTAssertFalse(a.failed, "\(p): \(a.text)")
            XCTAssertEqual(a.text, "It opens at 9 AM.", "\(p)")
            XCTAssertEqual(a.links, [.init(title: "Hours", url: URL(string: "https://museum.example/hours")!)], "\(p)")
            XCTAssertEqual(Fake.bodies.count, 1)
            XCTAssertTrue(Fake.bodies[0].contains("When does the museum open?"))
        }
    }
}

/// Private mode: nothing of yours goes to an AI company or server, whichever screen asks.
@MainActor
final class PrivateModeTests: XCTestCase {
    /// Stands in for the internet: notes every request and lets none through.
    final class Trap: URLProtocol {
        nonisolated(unsafe) static var seen: [String] = []
        override class func canInit(with r: URLRequest) -> Bool { true }
        override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
        override func startLoading() { Self.seen.append(request.url?.host() ?? "?"); client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        override func stopLoading() {}
    }
    private let fake = "test-not-a-real-key"
    private var ready = false

    override func setUp() async throws {
        try XCTSkipIf(KeychainStore.read(AIProvider.openai.keychainKey) != nil, "A real key is saved here")
        ready = true
        KeychainStore.save(fake, for: AIProvider.openai.keychainKey)
        UserDefaults.standard.set("openai", forKey: "ai.provider")
        URLProtocol.registerClass(Trap.self)
    }
    override func tearDown() async throws {
        guard ready else { return }
        URLProtocol.unregisterClass(Trap.self)
        KeychainStore.delete(AIProvider.openai.keychainKey)
        for k in [PrivateMode.key, "ai.provider", MeetingEngine.key] { UserDefaults.standard.removeObject(forKey: k) }
    }

    private func tryEverything() async throws {
        let schema: [String: Any] = ["type": "object"]
        _ = try? await DirectAI.json(task: "gym_photo", system: "s", user: "u", schema: schema, images: [Data([1])], provider: .openai)
        _ = try? await DirectAI.research(system: "s", question: "q")
        _ = await AskWeb.search("tallest mountain in Africa")
        _ = try? await WebContext.wikipediaSearch("kilimanjaro")
        _ = try? await KeelServer.vision(task: "meal_photo", system: "s", user: "u", schema: schema, images: [Data([1])])
        _ = try? await AIRouter.shared.cloud.answer("q")
        do { for try await _ in WriterStreams.pieces(.openai, model: "m", key: "k", system: "s", user: "u") {} } catch {}
        let audio = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "dictation-sample", withExtension: "aiff"))
        for engine in [MeetingEngine.speakers, .whisper, .gpt4o] {
            UserDefaults.standard.set(engine.rawValue, forKey: MeetingEngine.key)
            _ = await MeetingTranscribe.fullPass(parts: [audio], vocabulary: [], topic: nil)
        }
    }

    func testNothingLeavesInPrivateMode() async throws {
        let ai = ["api.openai.com", "api.anthropic.com", "openrouter.ai", "generativelanguage.googleapis.com", "en.wikipedia.org"]
        UserDefaults.standard.set(true, forKey: PrivateMode.key)
        Trap.seen = []
        try await tryEverything()
        XCTAssertEqual(Trap.seen.filter(ai.contains), [])
        XCTAssertNil(DirectAI.visionProvider)
        XCTAssertNil(AskKeel.connected)
        XCTAssertFalse(AskWeb.allowed)
        XCTAssertFalse([.speakers, .whisper, .gpt4o].contains(MeetingEngine.effective))

        // The same calls do go out with Private mode off, so the check above proves something.
        UserDefaults.standard.set(false, forKey: PrivateMode.key)
        Trap.seen = []
        try await tryEverything()
        XCTAssertGreaterThanOrEqual(Trap.seen.filter(ai.contains).count, 6, "\(Trap.seen)")
    }
}
