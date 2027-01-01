import XCTest
@testable import Keel

/// Today shows that day's tasks. Undated and later ones wait on the Tasks screen.
@MainActor
final class TodayTasksTests: XCTestCase {
    private func task(_ t: String, _ days: Int?, high: Bool = false) -> TaskItem {
        let x = TaskItem(title: t, dueDate: days.map { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: Date()))! })
        if high { x.priority = .high; x.isPinned = true }
        return x
    }

    func testOnlyDatedTasksReachToday() {
        let undated = task("Undated", nil, high: true), later = task("Later", 1, high: true)
        let now = task("Today", 0), old = task("Yesterday", -1), done = task("Done", 0), someday = task("Someday", 0)
        done.isDone = true; someday.isSomeday = true
        let all = [undated, later, now, old, done, someday]
        XCTAssertEqual(Set(HomeDay.forToday(all).map(\.title)), ["Today", "Yesterday"])
        let day = HomeDay(tasks: all, doneToday: 0)
        XCTAssertEqual(Set(day.waypoints.map(\.title)), ["Today", "Yesterday"])
        XCTAssertTrue(["Today", "Yesterday"].contains(day.nextTask?.title ?? ""), "Next up was \(day.nextTask?.title ?? "nothing")")
        XCTAssertNil(HomeDay(tasks: [undated, later], doneToday: 0).nextTask, "a task with no date for today was offered as next")
    }

    /// The widget's pick, from every task, must not blank out Today's.
    func testPicksFromDifferentListsDoNotMix() {
        let a = task("A", 0), b = task("B", 0)
        XCTAssertEqual(ADHDCoach.nextThing(tasks: [a], energy: .medium)?.title, "A")
        XCTAssertEqual(ADHDCoach.nextThing(tasks: [b], energy: .medium)?.title, "B")
    }

    func testGivingItADateBringsItOver() {
        let t = task("Call the bank", nil)
        XCTAssertTrue(HomeDay.forToday([t]).isEmpty)
        t.dueDate = Calendar.current.startOfDay(for: Date())
        XCTAssertEqual(HomeDay.forToday([t]).count, 1)
    }
}
