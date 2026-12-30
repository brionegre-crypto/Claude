import SwiftData
import UIKit

/// The time iPhone gives Keel to finish something after you leave.
///
/// Keel's data lives in a folder it shares with its widgets, and iPhone closes any app it pauses while that
/// database is being written (crash code 0xdead10cc: builds 314 and 343). Telling iPhone "done" when time ran out
/// didn't stop the work, so it carried on at the next wake-up with nothing holding Keel awake. Now work asks
/// `isOver` before each step: what's changed is saved while there's still time, and the rest waits for next time.
@MainActor
final class BackgroundTime {
    /// Whether Keel is off screen. Replaced in tests.
    static var isAway: @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }

    /// How long work gets to reach its next check once time is up. iPhone warns about 5 seconds ahead.
    static let grace: Duration = .milliseconds(1500)

    private var id = UIBackgroundTaskIdentifier.invalid
    private var ranOut = false
    private var finished = false
    private let lastChance: @MainActor () -> Void

    /// `lastChance` runs the moment time is up, while saving is still safe.
    init(_ name: String, lastChance: @escaping @MainActor () -> Void = {}) {
        self.lastChance = lastChance
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.expire() }          // iPhone calls this on the main thread
        }
        if id == .invalid, Self.isAway() { ranOut = true }       // no time to give: don't start
    }

    /// Time is up and Keel is still off screen: stop before the next step. (If you came back, there's no hurry.)
    var isOver: Bool { ranOut && Self.isAway() }

    /// Still held: iPhone won't pause Keel, so a last save is safe.
    var isHeld: Bool { id != .invalid }

    /// Enough time for something that shouldn't be cut in half. Always yes on screen.
    func has(_ seconds: TimeInterval) -> Bool {
        if isOver { return false }
        return !Self.isAway() || UIApplication.shared.backgroundTimeRemaining > seconds
    }

    func expire() {
        guard !ranOut, !finished else { return }
        ranOut = true
        lastChance()
        Task { @MainActor in
            try? await Task.sleep(for: Self.grace)
            self.end()
        }
    }

    func end() {
        finished = true
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
