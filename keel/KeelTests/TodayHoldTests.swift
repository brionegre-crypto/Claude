import SwiftData
import XCTest
@testable import Keel

@MainActor
final class TodayHoldTests: XCTestCase {
    private func make(_ title: String = "Call the bank") -> (TaskItem, TaskDo, ModelContext) {
        let ctx = KeelStore.container.mainContext
        let t = TaskItem(title: title, dueDate: Calendar.current.startOfDay(for: Date()))
        ctx.insert(t)
        return (t, TaskDo(ctx: ctx, start: { _ in }, open: { _ in }), ctx)
    }

    func testCardsMovePastWhatIsOnScreen() {
        let all = ["a", "hidden", "b", "c"], shown = ["a", "b", "c"]
        XCTAssertEqual(HoldOrder.moved(all, "a", by: 1, among: shown), ["hidden", "b", "a", "c"])
        XCTAssertEqual(HoldOrder.moved(all, "b", by: -1, among: shown), ["b", "a", "hidden", "c"])
        XCTAssertNil(HoldOrder.moved(all, "a", by: -1, among: shown))
        XCTAssertNil(HoldOrder.moved(all, "c", by: 1, among: shown))
    }

    func testRemindersStayTodayAndRoundUp() {
        let cal = Calendar.current
        let two = cal.date(bySettingHour: 14, minute: 2, second: 10, of: Date())!
        XCTAssertEqual(TaskDo.soon(30, from: two), cal.date(bySettingHour: 14, minute: 35, second: 0, of: Date())!)
        XCTAssertNil(TaskDo.soon(60, from: cal.date(bySettingHour: 23, minute: 30, second: 0, of: Date())!))
    }

    func testEveryChangeCanBeUndone() {
        let (t, act, ctx) = make()
        defer { ctx.delete(t); try? ctx.save() }
        t.microSteps = [MicroStep(text: "Find the number", minutes: 2), MicroStep(text: "Call", minutes: 5)]
        let due = t.dueDate
        let at = Calendar.current.date(byAdding: .day, value: 3, to: Date())!

        act.set(t, to: at, timed: true, alert: true)
        XCTAssertEqual(t.dueDate, at); XCTAssertEqual(t.alertOffsetMinutes, 0)
        UndoCenter.shared.performUndo()
        XCTAssertEqual(t.dueDate, due); XCTAssertNil(t.alertOffsetMinutes)

        act.someday(t)
        XCTAssertTrue(t.isSomeday); XCTAssertNil(t.dueDate)
        UndoCenter.shared.performUndo()
        XCTAssertFalse(t.isSomeday); XCTAssertEqual(t.dueDate, due)

        act.tickStep(t)
        XCTAssertEqual(TaskDo.step(t)?.text, "Call")
        UndoCenter.shared.performUndo()
        XCTAssertEqual(TaskDo.step(t)?.text, "Find the number")
    }

    func testChangingTheDayKeepsTheTimeAndReminder() {
        let (t, act, ctx) = make()
        defer { ctx.delete(t); try? ctx.save() }
        let cal = Calendar.current
        t.dueDate = cal.date(bySettingHour: 10, minute: 30, second: 0, of: Date())!
        t.alertOffsetMinutes = 15
        act.shift(t, toDaysFromNow: 7)
        XCTAssertEqual(cal.dateComponents([.hour, .minute], from: t.dueDate!), DateComponents(hour: 10, minute: 30))
        XCTAssertEqual(cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: t.dueDate!)).day, 7)
        XCTAssertEqual(t.alertOffsetMinutes, 15)
        t.dueDate = cal.startOfDay(for: Date())
        act.shift(t, toDaysFromNow: 1)
        XCTAssertFalse(t.hasDueTime)
    }

    func testDeletingARepeatAsksFirst() {
        let (t, act, ctx) = make("Water the plants")
        t.recurrence = Recurrence(frequency: .daily)
        defer { HoldCenter.shared.ask = nil; ctx.delete(t); try? ctx.save() }
        act.delete(t)
        XCTAssertFalse(t.isDeleted)
        guard case .deleteRepeat(let asked)? = HoldCenter.shared.ask else { return XCTFail("should ask") }
        XCTAssertEqual(asked.id, t.id)
    }

    func testDoingItAgainMakesACopyForTomorrow() throws {
        let (t, act, ctx) = make("Again test \(UUID().uuidString)")
        defer { ctx.delete(t); try? ctx.save() }
        t.isDone = true
        let title = t.title
        act.again(t)
        let found = { try ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title && !$0.isDone })) }
        XCTAssertEqual(try found().first?.dueDate, TaskDo.tomorrowDate)
        UndoCenter.shared.performUndo()
        XCTAssertTrue(try found().isEmpty)
        XCTAssertTrue(t.isDone)
    }
}
