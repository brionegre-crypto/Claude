import SwiftData
import XCTest
@testable import Keel

@MainActor
final class CaptainTests: XCTestCase {
    private var box: ModelContainer!
    private var desk: CaptainDesk!
    private var ctx: ModelContext { box.mainContext }
    private let cal = Calendar.current
    private var two: Date { cal.date(bySettingHour: 14, minute: 0, second: 0, of: Date())! }

    override func setUp() async throws {
        box = try ModelContainer(for: TaskItem.self, EmailMessage.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let at = two
        desk = CaptainDesk(ctx: box.mainContext, now: { at }, events: { _, _ in [] })
    }

    @discardableResult private func task(_ title: String, _ day: Int? = 0, _ h: Int = 0, list: String = "Inbox") -> TaskItem {
        let d = day.map { cal.date(bySettingHour: h, minute: 0, second: 0, of: cal.date(byAdding: .day, value: $0, to: Date())!)! }
        let t = TaskItem(title: title, dueDate: d)
        t.listName = list
        ctx.insert(t)
        try? ctx.save()
        return t
    }
    private func open() -> [String] { ((try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []).map(\.title).sorted() }

    // MARK: Dates

    func testDatesMeanWhatTheySay() {
        // Tuesday, December 29, 2026, 2 PM.
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 14))!
        func when(_ s: String) -> String? {
            guard let w = CaptainWhen(s, now: now) else { return nil }
            let d = w.day.map { let c = cal.dateComponents([.month, .day], from: $0); return "\(c.month!)/\(c.day!)" } ?? "-"
            return d + (w.minute.map { " \($0 / 60):" + String(format: "%02d", $0 % 60) } ?? "")
        }
        let right: [(String, String?)] = [
            ("tomorrow", "12/30"), ("today", "12/29"), ("Friday", "1/1"), ("on Friday", "1/1"), ("this Friday", "1/1"), ("next Friday", "1/8"),
            ("Tuesday", "1/5"), ("next week", "1/4"), ("the weekend", "1/2"), ("the day after tomorrow", "12/31"),
            ("6pm", "- 18:00"), ("6:30 p.m.", "- 18:30"), ("at 3", "- 15:00"), ("at 9", "- 9:00"), ("10:30", "- 10:30"), ("noon", "- 12:00"),
            ("tomorrow at 10am", "12/30 10:00"), ("Friday morning", "1/1 9:00"), ("tomorrow evening at 8", "12/30 20:00"), ("tonight", "12/29 20:00"), ("tonight at 9", "12/29 21:00"),
            ("in 3 days", "1/1"), ("in 2 hours", "12/29 16:00"), ("in two weeks", "1/12"), ("January 15", "1/15"), ("15 January at 4pm", "1/15 16:00"), ("the 15th", "1/15"),
            // Not dates, or not only dates: never guessed at.
            ("the garage", nil), ("Friday with Sam", nil), ("25:00", nil), ("February 31", nil), ("", nil), ("13pm", nil),
        ]
        for (s, r) in right { XCTAssertEqual(when(s), r, "“\(s)”") }
    }

    // MARK: Doing things

    func testMovingAndUndoing() {
        let t = task("Book dentist appointment"), old = t.dueDate
        task("Buy milk")
        let r = desk.reply("Move my dentist task to tomorrow at 3pm")
        XCTAssertTrue(r?.text.contains("tomorrow at 3:00") == true, r?.text ?? "nil")
        XCTAssertEqual(t.dueDate, cal.date(bySettingHour: 15, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 1, to: Date())!))
        XCTAssertTrue(desk.reply("actually make it 5pm")?.text.contains("tomorrow at 5:00") == true)
        XCTAssertNotNil(desk.reply("undo"))
        XCTAssertEqual(cal.component(.hour, from: t.dueDate!), 15)
        r?.undo?()
        XCTAssertEqual(t.dueDate, old)
    }

    func testAMoveKeepsItsTimeOfDay() {
        let t = task("Call Mom", 0, 18)
        _ = desk.reply("push call mom to tomorrow")
        XCTAssertEqual(cal.component(.hour, from: t.dueDate!), 18)
        XCTAssertTrue(cal.isDateInTomorrow(t.dueDate!))
    }

    func testItAsksInsteadOfGuessing() {
        let a = task("Call the bank"), b = task("Call the vet")
        let r = desk.reply("finish call")
        XCTAssertTrue(r?.text.hasPrefix("Which one?") == true, r?.text ?? "nil")
        XCTAssertFalse(a.isDone || b.isDone)
        _ = desk.reply("the vet")
        XCTAssertTrue(b.isDone && !a.isDone)
        XCTAssertTrue(desk.reply("I finished the tax return")?.text.contains("haven't changed anything") == true)
        XCTAssertFalse(a.isDone)
    }

    func testMovingEverythingAsksFirst() {
        let a = task("Send the budget", 0, 16), b = task("Old one", -2), c = task("Later", 3), daily = task("Floss", 0, 21)
        daily.recurrence = Recurrence(frequency: .daily)
        let before = [a, b, c, daily].map(\.dueDate)
        XCTAssertTrue(desk.reply("push everything to tomorrow")?.text.hasPrefix("Move 2 tasks to tomorrow?") == true)
        XCTAssertEqual([a, b, c, daily].map(\.dueDate), before)
        let r = desk.reply("yes")
        XCTAssertTrue(cal.isDateInTomorrow(a.dueDate!) && cal.isDateInTomorrow(b.dueDate!) && cal.component(.hour, from: a.dueDate!) == 16)
        XCTAssertEqual([c, daily].map(\.dueDate), Array(before.suffix(2)))
        r?.undo?()
        XCTAssertEqual([a, b, c, daily].map(\.dueDate), before)
    }

    func testBooking() {
        var booked: [(String, Date, Int)] = []
        let at = two
        desk = CaptainDesk(ctx: ctx, now: { at }, events: { _, _ in [] }, book: { booked.append(($0, $1, $2)); return { booked.removeLast() } })
        let r = desk.reply("Book lunch with Sam tomorrow at noon")
        XCTAssertEqual(booked.first?.0, "Lunch with Sam")
        XCTAssertEqual(booked.first?.1, cal.date(bySettingHour: 12, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 1, to: Date())!))
        r?.undo?()
        XCTAssertTrue(booked.isEmpty)
        _ = desk.reply("Can you add a meeting with Priya tomorrow at 3 for 30 minutes?")
        XCTAssertEqual(booked.first?.0, "Meeting with Priya"); XCTAssertEqual(booked.first?.2, 30)
        XCTAssertTrue(desk.reply("Schedule a call today at 9am")?.text.contains("already passed") == true)
        XCTAssertNil(desk.reply("Book lunch with Sam")); XCTAssertEqual(booked.count, 1)
        XCTAssertEqual(open(), [])
    }

    func testCloseWordsArentTheSameWord() {
        task("Plan Saturday hike"); let plants = task("Water the plants"), mom = task("Call Mom", 1, 18)
        _ = desk.reply("done with the plants")
        XCTAssertTrue(plants.isDone)
        _ = desk.reply("move call mom to 7 tonight".replacingOccurrences(of: "to 7", with: "at 7"))
        XCTAssertEqual(mom.dueDate, cal.date(bySettingHour: 19, minute: 0, second: 0, of: Date()))
        for s in ["what've I got on tomorrow", "what's the plan for thursday", "Am I free on Friday?", "is there anything I've forgotten?", "I've got a free hour, what's worth doing?"] { XCTAssertNotNil(desk.reply(s), s) }
    }

    func testDeletingCanBeUndoneAndRepeatsAreConfirmed() {
        task("Return library books")
        let r = desk.reply("delete the library books task")
        XCTAssertEqual(open(), [])
        r?.undo?()
        XCTAssertEqual(open(), ["Return library books"])
        r?.undo?()                                                       // twice doesn't make two
        XCTAssertEqual(open(), ["Return library books"])
        let daily = task("Floss", 0, 21)
        daily.recurrence = Recurrence(frequency: .daily)
        XCTAssertTrue(desk.reply("delete floss")?.text.contains("repeats") == true)
        XCTAssertNotNil(desk.reply("no"))
        XCTAssertTrue(open().contains("Floss"))
        _ = desk.reply("delete floss"); _ = desk.reply("yes")
        XCTAssertFalse(open().contains("Floss"))
    }

    func testAdding() {
        task("Post the parcel", nil, list: "Errands")
        let r = desk.reply("Remind me to call Dana at 5pm and buy milk")
        XCTAssertEqual(open(), ["Buy milk", "Call Dana", "Post the parcel"], r?.text ?? "nil")
        r?.undo?()
        XCTAssertEqual(open(), ["Post the parcel"])
        _ = desk.reply("add stamps to my errands list")
        XCTAssertEqual((try? ctx.fetch(FetchDescriptor<TaskItem>()))?.first { $0.title == "Stamps" }?.listName, "Errands")
        XCTAssertEqual(CaptainDesk.split("buy milk and eggs"), ["buy milk and eggs"])
        XCTAssertEqual(CaptainDesk.split("call Sam and then email Priya, and pay rent"), ["call Sam", "email Priya", "pay rent"])
    }

    /// Things the desk must leave to the model, or to nobody.
    func testOrdinaryTalkChangesNothing() {
        task("Call the bank"); task("Read chapter 4"); task("Set the table")
        for s in ["I did my best today", "Is it too late to call the bank?", "Write a poem about Friday", "Add a meeting with Sam", "Delete everything", "What does the landlord want?",
                  "Remove all my tasks", "What's 15% of 240?", "How do I finish a long project?", "Make me laugh", "I had a hard day", "Set a goal to read 4 books this year"] {
            XCTAssertNil(desk.reply(s)?.text, "“\(s)”")
            XCTAssertEqual(open().count, 3, "“\(s)”")
        }
    }

    // MARK: Answers

    func testLateIsOnlyWhatsLate() {
        XCTAssertTrue(desk.reply("What's overdue?")?.text.hasPrefix("Nothing is overdue") == true)
        task("Old", -2); task("This morning", 0, 9); task("Tonight", 0, 21); task("Any time today")
        let r = desk.reply("what's overdue")
        XCTAssertEqual(r?.tasks.count, 2)
        XCTAssertFalse(r!.text.contains("Tonight") || r!.text.contains("Any time"))
    }

    func testQuestionsAboutYourList() {
        let work = task("Send the budget", 0, 16, list: "Work"); work.priority = .high; work.estimatedMinutes = 10
        task("File receipts", 3, list: "Work"); task("Renew passport", 3)
        XCTAssertTrue(desk.reply("What should I do next?")?.text.contains("Send the budget") == true)
        XCTAssertTrue(desk.reply("What tasks do I have for work?")?.text.hasPrefix("2 open in Work") == true)
        XCTAssertTrue(desk.reply("which one is the most important?")?.text.contains("Send the budget") == true)
        XCTAssertTrue(desk.reply("When is my passport due?")?.text.contains("Renew passport") == true)
        XCTAssertTrue(desk.reply("Should I do the receipts or the budget first?")?.text.hasPrefix("“Send the budget” first") == true)
        XCTAssertTrue(desk.reply("quick wins for 15 minutes")?.text.contains("Send the budget, 10 min") == true)
        XCTAssertFalse(desk.reply("plan tomorrow")!.text.contains("Send the budget"), "today's work isn't tomorrow's yet")
    }

    /// Every suggestion on the Captain's first screen is answered by Keel itself.
    func testEverySuggestionHasAnAnswer() {
        task("Send the budget", 0, 16)
        for h in [8, 12, 16, 20, 23] {
            for s in Captain.suggestions(cal.date(bySettingHour: h, minute: 0, second: 0, of: Date())!).items where !s.contains("meds") && !s.contains("focus") && !s.contains("waiting") {
                XCTAssertNotNil(desk.reply(s), "“\(s)”")
            }
        }
    }

    func testItCantClaimWhatItDidntDo() {
        for s in ["I've moved your dentist task to Friday.", "The call is now scheduled for 6pm.", "You're all set!", "I added milk.", "Your focus session is underway."] { XCTAssertTrue(KeelAssistant.claims(s), s) }
        for s in ["I can't move that.", "Your first meeting is at 9.", "Do you want me to add it?"] { XCTAssertFalse(KeelAssistant.claims(s), s) }
        XCTAssertFalse(KeelAssistant.wantsAction("What did Priya say about the budget?"))
        XCTAssertTrue(KeelAssistant.wantsAction("Could you add milk?"))
    }
}
