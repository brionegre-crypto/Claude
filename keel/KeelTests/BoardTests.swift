import XCTest
@testable import Keel

/// The Mac Home board: blocks fill the window with no holes, and never sit on each other.
final class BoardTests: XCTestCase {
    private func cells(_ s: [BoardSpot]) -> [String] {
        s.flatMap { b in (b.y..<(b.y + b.h)).flatMap { r in (b.x..<(b.x + b.w)).map { c in "\(c),\(r)" } } }
    }

    func testTheStartingBoardFillsEveryWindowWidth() {
        for columns in 1...4 {
            let s = BoardMath.pack(BoardMath.start, columns: columns)
            XCTAssertEqual(s.count, BoardMath.start.count)
            let c = cells(s)
            XCTAssertEqual(c.count, Set(c).count)                              // nothing overlaps
            XCTAssertEqual(c.count, columns * BoardMath.rows(s))               // no holes
        }
        XCTAssertEqual(BoardMath.rows(BoardMath.pack(BoardMath.start, columns: 4)), 7)
    }

    func testAnyMixOfSizesNeverOverlaps() {
        var seed = 7
        func next(_ n: Int) -> Int { seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648; return seed / 65_536 % n }
        for _ in 0..<200 {
            let blocks = (0..<(1 + next(12))).map { BoardBlock(id: "b\($0)", w: 1 + next(4), h: 1 + next(6)) }
            for columns in 1...4 {
                for fill in [true, false] {
                    let s = BoardMath.pack(blocks, columns: columns, fill: fill)
                    let c = cells(s)
                    XCTAssertEqual(s.map(\.id), blocks.map(\.id))
                    XCTAssertEqual(c.count, Set(c).count)
                    XCTAssertTrue(s.allSatisfy { $0.x >= 0 && $0.x + $0.w <= columns })
                }
            }
        }
    }

    func testMovingSizingAndSaving() {
        let list = BoardMath.start
        XCTAssertEqual(BoardMath.dropped(list, "jot", on: "now").first?.id, "jot")
        XCTAssertEqual(BoardMath.dropped(list, "now", on: "day").map(\.id).prefix(3).joined(separator: " "), "replies day now")
        XCTAssertEqual(BoardMath.dropped(list, "gone", on: "now"), list)
        XCTAssertEqual(BoardMath.resized(list[0], w: 0, h: 99), BoardBlock(id: "now", w: 1, h: BoardMath.maxH))
        XCTAssertEqual(BoardMath.decode(BoardMath.encode(list)) { _ in true }, list)
        XCTAssertEqual(BoardMath.decode("") { _ in true }, list)               // never saved: the starting board
        XCTAssertEqual(BoardMath.decode("[]") { _ in true }, [])               // emptied on purpose stays empty
        XCTAssertEqual(BoardMath.decode(BoardMath.encode(list + list)) { $0 != "water" }.map(\.id), list.map(\.id).filter { $0 != "water" })
    }

    func testTheDayIsDrawnToScale() {
        let a = DaySpan(id: "a", start: 540, end: 600), b = DaySpan(id: "b", start: 570, end: 630)
        let c = DaySpan(id: "c", start: 600, end: 660), d = DaySpan(id: "d", start: 700, end: 720)
        let l = BoardMath.lanes([d, c, b, a])
        XCTAssertEqual(l["a"], BoardMath.Lane(lane: 0, of: 2))
        XCTAssertEqual(l["b"], BoardMath.Lane(lane: 1, of: 2))
        XCTAssertEqual(l["c"], BoardMath.Lane(lane: 0, of: 2))
        XCTAssertEqual(l["d"], BoardMath.Lane(lane: 0, of: 1))
        XCTAssertEqual(BoardMath.hours([a], now: 720, bed: 1_350), 9...23)
        XCTAssertEqual(BoardMath.hours([], now: 1_430, bed: 1_350), 18...24)
        XCTAssertEqual(BoardMath.minute(at: 8 + 100, top: 8, perHour: 50, from: 9), 660)
        XCTAssertEqual(BoardMath.minute(at: 8 + 21, top: 8, perHour: 60, from: 9), 555)
        XCTAssertEqual(BoardMath.minute(at: -500, top: 8, perHour: 60, from: 0), 0)
        XCTAssertEqual(BoardMath.unit(height: 900, rows: 7, gap: 12), (900.0 - 72) / 7, accuracy: 0.001)
        XCTAssertEqual(BoardMath.unit(height: 300, rows: 7, gap: 12), 84)
    }
}
