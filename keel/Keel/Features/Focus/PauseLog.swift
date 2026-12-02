import SwiftUI

// MARK: - Keel Pause: every attempt counted, a pass after "open anyway", and more friction the more you reach
//
// one sec's three best ideas: (1) a few minutes' pass after you choose to open the app, so the automation doesn't
// loop you back into the pause; (2) a pause that gets longer each time you reach for the same app in a day;
// (3) the numbers, per app: how often you reached for it and how often you went back to what mattered.

enum PauseLog {
    struct Event: Codable { var app: String; var at: Date; var wentBack: Bool? }
    static let key = "pause.log", passKey = "pause.pass.", passMinutesKey = "pause.passMinutes"

    static var events: [Event] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Event].self, from: $0) } ?? [] }
        set {
            let keep = newValue.filter { $0.at > Date().addingTimeInterval(-60 * 86_400) }
            UserDefaults.standard.set(try? JSONEncoder().encode(keep), forKey: key)
        }
    }

    static func norm(_ app: String) -> String { app.trimmingCharacters(in: .whitespaces).lowercased() }

    static func record(_ app: String) { events.append(Event(app: norm(app), at: Date(), wentBack: nil)) }

    static func decide(_ app: String, wentBack: Bool) {
        var e = events
        if let i = e.lastIndex(where: { $0.app == norm(app) && $0.wentBack == nil }) { e[i].wentBack = wentBack; events = e }
        if !wentBack { grantPass(app) }
    }

    /// Times you've reached for this app today (including this one).
    static func todayCount(_ app: String) -> Int {
        events.filter { $0.app == norm(app) && Calendar.current.isDateInToday($0.at) }.count
    }

    /// 6 seconds, then 3 more for each open past the third today, up to 20.
    static func seconds(for app: String) -> Int { min(20, 6 + max(0, todayCount(app) - 3) * 3) }

    // Pass: after "open anyway", the automation lets the app open for a few minutes.
    static var passMinutes: Int { let v = UserDefaults.standard.integer(forKey: passMinutesKey); return v > 0 ? v : 10 }
    static func grantPass(_ app: String) {
        UserDefaults.standard.set(Date().addingTimeInterval(Double(passMinutes * 60)).timeIntervalSince1970, forKey: passKey + norm(app))
    }
    static func hasPass(_ app: String) -> Bool {
        UserDefaults.standard.double(forKey: passKey + norm(app)) > Date().timeIntervalSince1970
    }

    struct Stat: Identifiable { var app: String; var reached: Int; var wentBack: Int; var id: String { app } }
    static func week() -> [Stat] {
        let start = Date().addingTimeInterval(-7 * 86_400)
        let recent = events.filter { $0.at > start }
        return Dictionary(grouping: recent, by: \.app).map { Stat(app: $0.key, reached: $0.value.count, wentBack: $0.value.filter { $0.wentBack == true }.count) }
            .sorted { $0.reached > $1.reached }
    }

    /// Opens the app itself after "open anyway", for apps with a known link; others you switch back to.
    static func appURL(_ app: String) -> URL? {
        let map = ["instagram": "instagram://", "tiktok": "snssdk1233://", "youtube": "youtube://", "x": "twitter://", "twitter": "twitter://",
                   "facebook": "fb://", "reddit": "reddit://", "snapchat": "snapchat://", "threads": "barcelona://", "pinterest": "pinterest://",
                   "linkedin": "linkedin://", "netflix": "nflx://", "discord": "discord://", "whatsapp": "whatsapp://", "messenger": "fb-messenger://"]
        return map[norm(app)].flatMap(URL.init(string:))
    }
}

/// Focus → Keel Pause → This week.
struct PauseStatsSection: View {
    @AppStorage(PauseLog.passMinutesKey) private var pass = 10
    var body: some View {
        let stats = PauseLog.week()
        Section {
            if stats.isEmpty {
                Text("Once Keel Pause is set up, you'll see how often you reached for each app, and how often you went back to what mattered.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            ForEach(stats) { s in
                HStack {
                    Text(s.app.capitalized)
                    Spacer()
                    Text("\(s.reached) reached · \(s.wentBack) went back").font(DS.Font.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
                }
            }
            if !stats.isEmpty {
                let r = stats.reduce(0) { $0 + $1.reached }, b = stats.reduce(0) { $0 + $1.wentBack }
                Text("This week you skipped \(b) of \(r) opens\(r > 0 ? " (\(b * 100 / r)%)" : "").").font(DS.Font.headline)
            }
            Picker("After “open anyway”, let it open for", selection: $pass) {
                Text("5 minutes").tag(5); Text("10 minutes").tag(10); Text("20 minutes").tag(20); Text("30 minutes").tag(30)
            }
        } header: { Text("This week") } footer: {
            Text("The pause gets 3 seconds longer each time you reach for the same app after the third time in a day.")
        }
        let blocked = ShieldLog.week()
        if !blocked.isEmpty {
            Section {
                ForEach(blocked) { b in
                    HStack { Text(b.app); Spacer(); Text("\(b.tries) tr\(b.tries == 1 ? "y" : "ies")").font(DS.Font.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft) }
                }
            } header: { Text("Tries to open a blocked app") } footer: { Text("Counted by Keel's block screen, on this iPhone.") }
        }
    }
}
