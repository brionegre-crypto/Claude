import XCTest
import SwiftUI
import SwiftData
@testable import Keel

/// The Mac's Home board in a window: it fills the width, and follows the window when it's resized.
/// (It measured itself, so it could start one narrow column wide and stay a thin strip in a wide window.)
@MainActor
final class MacBoardLayoutTests: XCTestCase {
    private func settle(_ seconds: TimeInterval = 1) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func boardScroll(_ v: UIView) -> UIScrollView? {
        if let s = v as? UIScrollView { return s }                  // outermost first: the board itself, not a block's own list
        for sub in v.subviews { if let s = boardScroll(sub) { return s } }
        return nil
    }

    func testBoardFillsTheWindowAndFollowsItsSize() throws {
        let schema = Schema(KeelStore.syncedTypes + KeelStore.localTypes)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: MacHomeBoard().modelContainer(container))
        for width in [1330.0, 700, 1100] {                          // opens wide, made narrower, made wider again
            window.frame = CGRect(x: 0, y: 0, width: width, height: 900)
            window.isHidden = false
            settle()
            let scroll = try XCTUnwrap(boardScroll(window))
            let shot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let a = XCTAttachment(image: shot); a.name = "board-\(Int(width))"; a.lifetime = .keepAlways; add(a)
            XCTAssertEqual(scroll.bounds.width, width, accuracy: 1, "the board should be as wide as the window")
            XCTAssertEqual(scroll.contentSize.width, width, accuracy: 2, "the blocks should fill it")
        }
    }
}
