import XCTest
@testable import Keel

final class CalendarScrollTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; c.firstWeekday = 1; return c }
    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }

    func testTheLabelFollowsTheArrows() {
        let now = d(2026, 12, 31, 18)
        func say(_ date: Date, _ u: Calendar.Component) -> String { ChartMath.away(date, unit: u, now: now, cal: cal) }
        XCTAssertEqual(say(d(2026, 12, 31), .day), "Today")
        XCTAssertEqual(say(d(2027, 1, 1), .day), "Tomorrow")
        XCTAssertEqual(say(d(2026, 12, 30), .day), "Yesterday")
        XCTAssertEqual(say(d(2027, 1, 3), .day), "In 3 days")
        XCTAssertEqual(say(d(2026, 12, 28), .day), "3 days ago")
        XCTAssertEqual(say(d(2027, 1, 2), .weekOfYear), "This week")
        XCTAssertEqual(say(d(2027, 1, 3), .weekOfYear), "Next week")
        XCTAssertEqual(say(d(2026, 12, 26), .weekOfYear), "Last week")
        XCTAssertEqual(say(d(2027, 1, 31), .month), "Next month")
        XCTAssertEqual(say(d(2026, 11, 1), .month), "Last month")
        XCTAssertEqual(say(d(2027, 3, 1), .month), "In 3 months")
    }

    func testClockChangesDontLoseADay() {
        XCTAssertEqual(ChartMath.away(d(2027, 3, 15), unit: .day, now: d(2027, 3, 14, 1), cal: cal), "Tomorrow")
        XCTAssertEqual(ChartMath.away(d(2027, 3, 21), unit: .weekOfYear, now: d(2027, 3, 14, 1), cal: cal), "Next week")
        XCTAssertEqual(ChartMath.away(d(2027, 11, 8), unit: .day, now: d(2027, 11, 7, 23), cal: cal), "Tomorrow")
    }

    func testMonthsStepFromTheFirst() {
        let now = d(2026, 12, 31, 18)
        // From the 31st, a month on was Jan 31, then Feb 28, then stuck on the 28th.
        XCTAssertEqual(ChartMath.step(now, by: 1, unit: .month, now: now, cal: cal), d(2027, 1, 1))
        XCTAssertEqual(ChartMath.step(d(2027, 1, 31), by: 1, unit: .month, now: now, cal: cal), d(2027, 2, 1))
        XCTAssertEqual(ChartMath.step(d(2027, 1, 20), by: -1, unit: .month, now: now, cal: cal), d(2026, 12, 31))
        XCTAssertEqual(ChartMath.step(d(2026, 12, 31), by: 1, unit: .day, now: now, cal: cal), d(2027, 1, 1))
    }

    func testPagesRunBothWaysWithoutGaps() {
        for unit in [Calendar.Component.day, .weekOfYear, .month] {
            let at = ChartMath.start(of: unit, at: d(2026, 12, 31), cal: cal)
            let all = ChartMath.pages(around: at, unit: unit, cal: cal)
            XCTAssertEqual(Set(all).count, all.count)
            XCTAssertEqual(all, all.sorted())
            XCTAssertEqual(all[all.count / 2], at)
            let days = all.prefix(40).flatMap { ChartMath.dates(of: unit, at: $0, cal: cal) }
            for (a, b) in zip(days, days.dropFirst()) { XCTAssertEqual(cal.date(byAdding: .day, value: 1, to: a), b) }
        }
    }
}
