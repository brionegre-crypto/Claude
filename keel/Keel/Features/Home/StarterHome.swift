import Foundation

/// What Today starts with for someone new: three plain blocks. Everything else is there to add, one tap away.
/// It only ever runs once, at the end of the first setup. A page you've already arranged is never touched.
enum StarterHome: String, CaseIterable, Identifiable {
    case simple, balanced, everything
    var id: String { rawValue }
    var title: String { switch self { case .simple: "Simple"; case .balanced: "Balanced"; case .everything: "Everything" } }
    var what: String {
        switch self {
        case .simple: "What to do now, your day and today's tasks. Add more whenever you like."
        case .balanced: "Plus water and meds, email that needs you, and what you've finished."
        case .everything: "Plus all of Keel's cards, folded under Your cards."
        }
    }

    /// The blocks on Today. nil leaves the design's own.
    var blocks: [String]? {
        switch self {
        case .simple: ["now", "timeline", "anytime"]
        case .balanced: ["now", "timeline", "anytime", "care", "card:needsYou", "doneToday"]
        case .everything: nil
        }
    }
    /// The blocks on the Mac's Home board. nil leaves the board you start with.
    var board: [BoardBlock]? {
        let now = BoardBlock(id: "now", w: 2, h: 2), day = BoardBlock(id: "day", w: 1, h: 7), tasks = BoardBlock(id: "tasks", w: 1, h: 5)
        switch self {
        case .simple: return [now, day, tasks]
        case .balanced: return [now, BoardBlock(id: "replies", w: 1, h: 5), day, tasks, BoardBlock(id: "water", w: 1, h: 2)]
        case .everything: return nil
        }
    }
    /// The cards the other Today layouts draw, if one is picked later.
    private var modules: [HomeModule]? {
        switch self {
        case .simple: [.dayCheck, .calmDay]
        case .balanced: [.dayCheck, .calmDay, .needsYou, .meds]
        case .everything: nil
        }
    }

    static let boardKey = "mac.board.blocks"
    static var pageKey: String { DesignPage.today.prefsKey(.clearDay) }

    /// Nobody has finished setup on this device or this account, and nothing has been arranged yet.
    static func isNew(_ d: UserDefaults = .standard, existingAccount: Bool) -> Bool {
        !existingAccount && (d.string(forKey: Discover.seenKey) ?? "").isEmpty
            && [pageKey, HomeModules.key, boardKey].allSatisfy { (d.string(forKey: $0) ?? "").isEmpty }
    }

    func apply(_ d: UserDefaults = .standard) {
        guard let blocks, let board, let modules else { return }
        var page = PagePrefs()
        page.blocks = blocks.map { BlockPrefs($0) }
        page.placed = true
        d.set(page.encoded, forKey: Self.pageKey)
        d.set(BoardMath.encode(board), forKey: Self.boardKey)
        d.set(modules.map(\.rawValue).joined(separator: ","), forKey: HomeModules.key)
        // Cards that were added once for people who set Today up before they existed: not for a page made just now.
        for k in ["calmday", "teams", "captain", "daycare", "weekgoals", "voyage"] { d.set(true, forKey: "home.\(k).added") }
        if self == .simple { d.set(false, forKey: FocusBarSetting.key) }
    }
}
