import Foundation

/// Attempts to open a blocked app, written by Keel's block-screen extensions and read by Keel (shared app group).
/// Only the app's name and the time are kept, on this iPhone, for 60 days.
enum ShieldLog {
    struct Event: Codable { var app: String; var at: Date; var wentBack: Bool }
    static let group = "group.com.briangreenejr.keel"
    static let key = "shield.log"
    private static var store: UserDefaults? { UserDefaults(suiteName: group) }

    static var events: [Event] {
        get { store?.data(forKey: key).flatMap { try? JSONDecoder().decode([Event].self, from: $0) } ?? [] }
        set {
            let keep = newValue.filter { $0.at > Date().addingTimeInterval(-60 * 86_400) }.suffix(3000)
            store?.set(try? JSONEncoder().encode(Array(keep)), forKey: key)
        }
    }

    /// The block screen appeared (repeats within 20 seconds for the same app are the same attempt).
    static func shown(_ app: String) {
        var e = events
        if let last = e.last, last.app == app, Date().timeIntervalSince(last.at) < 20 { return }
        e.append(Event(app: app, at: Date(), wentBack: false))
        events = e
    }

    /// "Back to what matters" on the block screen: the latest attempt counts as going back.
    static func wentBack() {
        var e = events
        guard !e.isEmpty else { return }
        e[e.count - 1].wentBack = true
        events = e
    }

    static func todayCount(_ app: String) -> Int {
        events.filter { $0.app == app && Calendar.current.isDateInToday($0.at) }.count
    }

    struct Stat: Identifiable { var app: String; var tries: Int; var id: String { app } }
    static func week() -> [Stat] {
        let start = Date().addingTimeInterval(-7 * 86_400)
        return Dictionary(grouping: events.filter { $0.at > start }, by: \.app).map { Stat(app: $0.key, tries: $0.value.count) }.sorted { $0.tries > $1.tries }
    }
}
