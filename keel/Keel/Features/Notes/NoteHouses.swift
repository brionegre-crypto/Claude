import SwiftUI
import SwiftData

// MARK: - Houses
//
// Notes as a set of Houses, one per area of life. A House is a workspace and its rooms are folders, so nothing about
// how pages are stored changes: every page keeps its links, history and sync, and the folder cards and page tree
// are still there (Notes menu → Layout). Every House has the same kinds of rooms (notes, ideas, admin, meetings,
// resources) plus rooms of its own, so there's always an obvious place for a thing.
//
// "Build my houses" proposes a House for each area, moves existing folders in, and files loose pages by what they're
// about. You see every move first, can change or skip any of them, and can undo the whole thing in one tap.

struct HouseBlueprint: Identifiable, Hashable {
    let key: String
    var name: String
    var icon: String
    var rooms: [String]
    var on: Bool = true
    var id: String { key }

    /// The church house, laid out like a ministry hub: the command center and its documents, then sermon prep and
    /// teaching (drafts, preached, tools and templates, the preaching calendar, every kind of class), then the people
    /// side (flock care, fellowship), then the everyday rooms.
    static let churchRooms = ["Command Center", "Admin Documents", "Meetings",
                              "Sermon Drafts", "Preached Sermons", "Sermon Tools & Templates", "Preaching Calendar",
                              "Bible Studies", "Sabbath Classes", "Feasts Classes", "Bible in a Year", "Bible Basics", "Kids' Classes", "Consecration",
                              "Flock Care", "Fellowship", "Ministries", "Feasts & Events", "Finance", "Ideas", "Resources"]

    static let defaults: [HouseBlueprint] = [
        HouseBlueprint(key: "church", name: "Church", icon: "⛪️", rooms: churchRooms),
        HouseBlueprint(key: "faith", name: "Faith & Study", icon: "📖", rooms: ["Bible Reading", "Devotions", "Prayer", "Word Studies"]),
        HouseBlueprint(key: "home", name: "Home & Family", icon: "🏡", rooms: ["Marriage", "Kids", "Meals & Recipes", "House Projects", "Preparedness"]),
        HouseBlueprint(key: "work", name: "Work", icon: "🛠️", rooms: ["Meetings", "Processes", "Jobs", "People"]),
        HouseBlueprint(key: "content", name: "Content", icon: "🎥", rooms: ["Content Plan", "Scripts", "YouTube", "Ideas", "Insights"]),
        HouseBlueprint(key: "business", name: "Business", icon: "🧵", rooms: ["Roadmap", "Products", "Marketing", "Admin", "Ideas"]),
        HouseBlueprint(key: "life", name: "Life OS", icon: "🧭", rooms: ["Goals & Planning", "Weekly Reviews", "Health", "Money"]),
        HouseBlueprint(key: "archive", name: "Archive", icon: "🗄️", rooms: ["Old"]),
    ]

    /// A watchtower over four rooms: ministry, business, money and home, each with its own areas inside.
    static let fourRooms: [HouseBlueprint] = [
        HouseBlueprint(key: "church", name: "Sanctuary", icon: "🏛️", rooms: churchRooms),
        HouseBlueprint(key: "business", name: "Market", icon: "🏪",
                       rooms: ["Storefront", "Content & Marketing", "Products & Suppliers", "Revenue & Analytics", "Marketing Plan", "Admin", "Ideas"]),
        HouseBlueprint(key: "money", name: "Vault", icon: "🏦",
                       rooms: ["Income & Work", "Monthly Obligations", "Budget & Debt", "Investments", "Money Reviews"]),
        HouseBlueprint(key: "home", name: "Den", icon: "🏠",
                       rooms: ["Marriage", "Daily Habits & Rhythms", "Health & Workouts", "Joy & Sabbath", "Kids", "Meals & Recipes", "House Projects", "Collections", "Preparedness"]),
        HouseBlueprint(key: "life", name: "Watchtower", icon: "🗼", rooms: ["Vision", "Goals & Planning", "Weekly Reviews", "Daily Scripture"]),
        HouseBlueprint(key: "faith", name: "Faith & Study", icon: "📖", rooms: ["Bible Reading", "Devotions", "Prayer", "Word Studies"]),
        HouseBlueprint(key: "work", name: "Work", icon: "🛠️", rooms: ["Meetings", "Processes", "Jobs", "People"]),
        HouseBlueprint(key: "content", name: "Content", icon: "🎥", rooms: ["Content Plan", "Scripts", "YouTube", "Ideas", "Insights"]),
        HouseBlueprint(key: "archive", name: "Archive", icon: "🗄️", rooms: ["Old"]),
    ]

    static func set(_ layout: HouseLayout) -> [HouseBlueprint] { layout == .fourRooms ? fourRooms : defaults }

    /// Where a room goes when the chosen layout doesn't have it ("house/Room" → "house/Room").
    static let redirects: [String: String] = [
        "life/Money": "money/Budget & Debt",
        "life/Health": "home/Health & Workouts",
        "business/Marketing": "business/Content & Marketing",
        "business/Products": "business/Products & Suppliers",
    ]
}

/// How the houses are laid out: one per area of life, or a watchtower over four rooms.
enum HouseLayout: String, CaseIterable, Identifiable {
    case areas, fourRooms
    var id: String { rawValue }
    var title: String { self == .areas ? "Areas of life" : "Four rooms" }
    var blurb: String {
        self == .areas
            ? "A house for each area: church, faith, home, work, content, business, life."
            : "A watchtower over four rooms: Sanctuary (ministry), Market (business), Vault (money) and Den (home, marriage, health, rest)."
    }
}

/// One page's move in the plan.
struct HouseMove: Identifiable, Hashable {
    let id: UUID                      // note id
    let title: String
    let from: String?
    var to: String                    // "House/Room"
    var on: Bool
    let reason: String
}

@MainActor
enum NoteHouses {
    static let featuredKey = "notes.featuredHouse"
    static let undoKey = "notes.houses.undo"
    static let builtKey = "notes.houses.built"

    // What a page is about → (house key, room). Each word or phrase found adds its weight.
    private static let rules: [(house: String, room: String, words: [(String, Int)])] = [
        ("church", "Sermons", [("sermon", 3), ("preach", 3), ("central message", 3), ("central theme", 3), ("primary scripture", 3), ("altar call", 3), ("climactic close", 3), ("textual background", 3), ("congregation", 1), ("the church", 1)]),
        ("church", "Sermon Tools & Templates", [("c.r.a.c", 5), ("crac", 4), ("sermon flow", 5), ("sermon model", 5), ("sermon tool", 5), ("sermon template", 5), ("study template", 5), ("template", 2)]),
        ("church", "Preaching Calendar", [("preaching calendar", 6), ("preaching schedule", 6), ("sermon calendar", 6), ("sermon series plan", 5)]),
        ("church", "Command Center", [("command center", 5), ("weekly rhythm", 4), ("church dna", 5), ("mission statement", 4), ("core values", 3), ("church vision", 4), ("flock dashboard", 5), ("governance", 3)]),
        ("church", "Admin Documents", [("bylaws", 3), ("tax exempt", 3), ("exemption", 2), ("order of service", 3), ("intro letter", 3), ("logo", 1), ("ministry", 1), ("501(c)", 3), ("incorporat", 2),
                                       ("protocol", 3), ("handbook", 3), ("policy", 2), ("membership class", 4), ("membership group", 4), ("constitution", 3), ("sponsor", 2), ("reading schedule", 3)]),
        ("church", "Bible Studies", [("bible study", 4), ("anchor question", 5), ("one-sentence aim", 5), ("study guide", 3)]),
        ("church", "Sabbath Classes", [("sabbath class", 6), ("sabbath school", 6), ("sabbath lesson", 6)]),
        ("church", "Feasts Classes", [("feast class", 6), ("feasts class", 6), ("feast lesson", 6), ("feasts lesson", 6)]),
        ("church", "Bible in a Year", [("bible in a year", 6), ("reading plan", 4), ("discipleship program", 5)]),
        ("church", "Bible Basics", [("bible basics", 6), ("new believer", 4), ("foundations class", 5)]),
        ("church", "Kids' Classes", [("kids class", 6), ("kid's class", 6), ("kids' class", 6), ("children's church", 6), ("children's lesson", 6), ("sunday school", 4), ("children's sabbath", 6)]),
        ("church", "Consecration", [("consecration", 5), ("consecrate", 4), ("fasting", 3), ("fast day", 3)]),
        ("church", "Flock Care", [("pastoral care", 5), ("counseling", 3), ("member roadmap", 5), ("roadmap for", 2), ("visitation", 4), ("shepherd", 3), ("check in on", 2), ("follow up with", 2), ("pastoral", 2)]),
        ("church", "Fellowship", [("fellowship", 3), ("convocation", 5), ("credentials", 3), ("ordination", 4), ("pastor's walk", 5)]),
        ("church", "Meetings", [("minutes", 2), ("pastor's meeting", 3), ("pastors meeting", 3), ("leaders meeting", 3), ("men's meeting", 3), ("church meeting", 3)]),
        ("church", "Teaching", [("lesson", 2), ("class", 1), ("teaching", 2), ("course", 1)]),
        ("church", "Ministries", [("helps ministry", 3), ("usher", 3), ("outreach", 2), ("volunteer", 2), ("evangelism", 2), ("discipleship", 2)]),
        ("church", "Finance", [("tithe", 3), ("tithing", 3), ("offering", 2), ("church budget", 3)]),
        ("faith", "Word Studies", [("strong's", 3), ("hebrew", 2), ("greek", 2), ("etymology", 3), ("in the hebrew", 3)]),
        ("church", "Feasts & Events", [("feast", 2), ("passover", 3), ("atonement", 2), ("tabernacles", 2), ("new moon", 2), ("pentecost", 2), ("dedication", 1)]),
        ("faith", "Devotions", [("devotion", 3), ("devotional", 3), ("quiet time", 3)]),
        ("faith", "Prayer", [("prayer list", 3), ("pray for", 2), ("prayer", 1)]),
        ("home", "Meals & Recipes", [("recipe", 3), ("tablespoon", 2), ("teaspoon", 2), ("cups of", 2), ("grocery", 2), ("meals", 2), ("ingredients", 2)]),
        ("home", "Kids", [("kids", 1), ("school", 1), ("bedtime", 2), ("homework", 2), ("children", 1)]),
        ("home", "Marriage", [("my wife", 2), ("my husband", 2), ("date night", 3), ("marriage", 2), ("anniversary", 2)]),
        ("home", "Daily Habits & Rhythms", [("daily habits", 4), ("habit tracker", 4), ("morning declaration", 4), ("character log", 4), ("evening self-evaluation", 4)]),
        ("home", "Joy & Sabbath", [("family fun", 4), ("movie night", 3), ("sabbath rest", 4), ("game night", 3)]),
        ("home", "House Projects", [("paint", 2), ("limewash", 3), ("home depot", 2), ("lowe's", 2), ("repair", 2), ("supplies", 1)]),
        ("home", "Preparedness", [("emergency", 2), ("blackout", 3), ("preparedness", 3), ("first aid", 2)]),
        ("work", "Meetings", [("action items", 1), ("workload", 2), ("job tracking", 3), ("bids", 2), ("rfq", 3), ("estimat", 2), ("pricing", 1), ("vendor", 2)]),
        ("work", "Processes", [("process", 1), ("checklist", 1), ("sop", 3), ("handover", 2), ("workflow", 2)]),
        ("content", "Content Plan", [("reel", 2), ("reels", 2), ("posting schedule", 3), ("instagram", 2), ("hashtag", 2), ("b-roll", 3), ("stories", 1), ("content", 1)]),
        ("content", "YouTube", [("youtube", 3), ("thumbnail", 2)]),
        ("content", "Scripts", [("hook:", 3), ("script", 2), ("a-roll", 3)]),
        ("business", "Marketing", [("marketing", 2), ("coupon", 2), ("brand", 1), ("campaign", 2), ("social media", 1), ("client", 1)]),
        ("business", "Products", [("product", 2), ("shopify", 3), ("store", 1), ("inventory", 2), ("pricing", 1)]),
        ("life", "Weekly Reviews", [("tasks done", 3), ("habit check-ins", 3), ("weekly review", 3)]),
        ("life", "Goals & Planning", [("goals", 2), ("priorities", 2), ("plan", 1), ("vision", 1)]),
        ("life", "Money", [("debt", 2), ("budget", 2), ("bank", 1), ("payoff", 2), ("bills", 2)]),
        ("life", "Health", [("workout", 2), ("doctor", 2), ("appointment", 1), ("calories", 2), ("sleep", 1)]),
    ]

    /// Existing folders: which house and room they belong in (by their names), or nil to leave them where they are.
    static func room(forFolder path: String) -> (house: String, room: String)? {
        let ws = (NotePath.workspace(path) ?? "").lowercased()
        let leaf = NotePath.leaf(path)
        let l = leaf.lowercased()
        if let exact = HouseBlueprint.churchRooms.first(where: { $0.lowercased() == l }),
           ws.contains("ministry") || ws.contains("church") || ws.contains("sanctuary") {
            return ("church", exact)
        }
        if l == "admin" && (ws.contains("church") || ws.contains("ministry")) { return ("church", "Admin Documents") }
        if ws.contains("ministry") || ws.contains("church") || ws.contains("sanctuary") || l.contains("church") || l.contains("ministry") {
            if l.contains("meeting") { return ("church", "Meetings") }
            if l.contains("teach") || l.contains("class") || l.contains("lesson") { return ("church", "Teaching") }
            if l.contains("sermon") || l.contains("message") { return ("church", "Sermons") }
            if l.contains("bible") || l.contains("reading") || l.contains("study") { return ("faith", "Bible Reading") }
            if l.contains("admin") || l.contains("legal") || l.contains("document") { return ("church", "Admin Documents") }
            if l.contains("care") || l.contains("flock") || l.contains("shepherd") { return ("church", "Flock Care") }
            return ("church", leaf)
        }
        if l.contains("weekly digest") || l.contains("weekly review") || l == "reviews" { return ("life", "Weekly Reviews") }
        if ws.contains("life os") || ws.contains("watchtower") || l.contains("goals") || l.contains("planning") { return ("life", l.contains("goal") || l.contains("plan") ? "Goals & Planning" : leaf) }
        if l.contains("recipe") || l == "meals" || l.contains("cooking") { return ("home", "Meals & Recipes") }
        if l.contains("bible") || l.contains("devotion") || l.contains("prayer") { return ("faith", l.contains("devotion") ? "Devotions" : l.contains("prayer") ? "Prayer" : "Bible Reading") }
        if l.contains("sermon") { return ("church", "Sermons") }
        if l.contains("meeting") && ws.contains("work") { return ("work", "Meetings") }
        return nil
    }

    private static let scriptureRef = try? NSRegularExpression(pattern: #"\b[1-3]?\s?[A-Z][a-z]+\.?\s\d{1,3}:\d{1,3}"#)

    /// A loose page: the best house and room, with a short reason, or nil if nothing fits well enough.
    static func guess(_ n: Note) -> (house: String, room: String, reason: String)? {
        let body = String(n.plainText.prefix(4000))
        let text = (n.title + "\n" + body).lowercased()
        var best: (String, String, Int, [String]) = ("", "", 0, [])
        for r in rules {
            var score = 0, hits: [String] = []
            for (w, weight) in r.words where text.contains(w) { score += weight; hits.append(w) }
            if score > best.2 { best = (r.house, r.room, score, hits) }
        }
        if n.title.hasPrefix("Week of ") { return ("life", "Weekly Reviews", "a weekly digest") }
        // Lots of verses and no stronger signal: a teaching.
        let refs = scriptureRef?.numberOfMatches(in: body, range: NSRange(body.startIndex..., in: body)) ?? 0
        if refs >= 4 && best.2 < 4 { return ("church", teachingRoom(n), "\(refs) scripture references") }
        if best.2 >= 3 {
            let why = "mentions " + best.3.prefix(3).map { "“\($0)”" }.joined(separator: ", ")
            if best.0 == "church" && best.1 == "Sermons" { let s = sermonRoom(n); return ("church", s.room, s.why) }
            if best.0 == "church" && best.1 == "Teaching" { return ("church", teachingRoom(n), why) }
            return (best.0, best.1, why)
        }
        // Untouched for two years: the archive.
        if n.updatedAt < Date().addingTimeInterval(-2 * 365 * 86_400) { return ("archive", "Old", "not opened in 2+ years") }
        return nil
    }

    private static let preachedDate = try? NSRegularExpression(pattern: #"date preached:\s*[0-9a-z]"#)

    /// Sermons split into drafts (still being written) and preached (done), the way sermon prep is laid out.
    static func sermonRoom(_ n: Note) -> (room: String, why: String) {
        let t = (n.title + "\n" + String(n.plainText.prefix(1500))).lowercased()
        if t.contains("draft") || t.contains("work in progress") { return ("Sermon Drafts", "marked as a draft") }
        if t.contains("preached on") || t.contains("preached at")
            || (preachedDate?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil) { return ("Preached Sermons", "has a date preached") }
        if n.updatedAt > Date().addingTimeInterval(-30 * 86_400) { return ("Sermon Drafts", "a sermon still being worked on") }
        return ("Preached Sermons", "a sermon finished a while ago")
    }

    /// Which class room a teaching belongs in, by what it says; plain studies go in Bible Studies.
    static func teachingRoom(_ n: Note) -> String {
        let t = (n.title + "\n" + String(n.plainText.prefix(1500))).lowercased()
        if t.contains("kids") || t.contains("kid's") || t.contains("children") { return "Kids' Classes" }
        if t.contains("sabbath") { return "Sabbath Classes" }
        if t.contains("feast") || t.contains("passover") || t.contains("tabernacles") || t.contains("unleavened") { return "Feasts Classes" }
        if t.contains("bible in a year") || t.contains("reading plan") || t.contains("discipleship") { return "Bible in a Year" }
        if t.contains("basics") || t.contains("new believer") || t.contains("foundation") { return "Bible Basics" }
        if t.contains("consecrat") { return "Consecration" }
        return "Bible Studies"
    }

    /// Builds the whole plan: folders moved in by name, loose pages filed by content. Reading every page's text
    /// takes a while with a big second brain, so it goes a few pages at a time and lets the screen draw in between
    /// (doing it in one go froze Notes for up to 4 seconds, Slow moments build 277).
    static func plan(_ notes: [Note], houses: [HouseBlueprint]) async -> [HouseMove] {
        let byKey = Dictionary(uniqueKeysWithValues: houses.filter(\.on).map { ($0.key, $0) })
        func path(_ h: String, _ room: String) -> String? {
            var (h, room) = (h, room)
            if let bp = byKey[h], !bp.rooms.contains(room), let r = HouseBlueprint.redirects["\(h)/\(room)"] {
                let bits = r.split(separator: "/", maxSplits: 1).map(String.init)
                if bits.count == 2, byKey[bits[0]] != nil { (h, room) = (bits[0], bits[1]) }
            }
            return byKey[h].map { NotePath.make($0.name, room) }
        }
        var out: [HouseMove] = []
        let ids = Set(notes.map(\.id))
        var started = Date()
        for n in notes where !n.isTemplate && !n.isLocked && (n.parentId == nil || !ids.contains(n.parentId!)) {
            if Date().timeIntervalSince(started) > 0.012 {          // under a frame's worth of work, then breathe
                try? await Task.sleep(for: .milliseconds(1))
                if Task.isCancelled { return [] }
                started = Date()
            }
            let title = n.title.isEmpty ? "Untitled" : n.title
            if let f = n.folder, !f.isEmpty {
                guard var r = room(forFolder: f) else { continue }
                var why = "was in \(f)"
                if r.house == "church" && r.room == "Sermons" { let s = sermonRoom(n); r.room = s.room; why += ", " + s.why }
                if r.house == "church" && r.room == "Teaching" { r.room = teachingRoom(n) }
                guard let to = path(r.house, r.room), to != f else { continue }
                out.append(HouseMove(id: n.id, title: title, from: f, to: to, on: true, reason: why))
            } else if let g = guess(n), let to = path(g.house, g.room) {
                if n.title.isEmpty && n.plainText.isEmpty { continue }
                out.append(HouseMove(id: n.id, title: title, from: nil, to: to, on: true, reason: g.reason))
            }
        }
        return out.sorted { $0.to == $1.to ? $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending : $0.to < $1.to }
    }

    static var aiReady: Bool { AIRouter.shared.onDeviceAvailable || AIRouter.shared.cloudEnabled }

    /// Your own directions ("sermons by year", "anything about the shop goes in Business"): the AI reads the
    /// pages a batch at a time, with the rule plan beside each one, and changes only what your directions call for.
    /// New rooms it names inside an existing house are added to that house. If the AI can't run, the rule plan stands.
    static func revise(_ base: [HouseMove], notes: [Note], houses: inout [HouseBlueprint], directions: String,
                       progress: (Int, Int) -> Void) async -> [HouseMove] {
        let wish = directions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wish.isEmpty, aiReady else { return base }
        var moves = base
        var index = Dictionary(uniqueKeysWithValues: moves.enumerated().map { ($1.id, $0) })
        let ids = Set(notes.map(\.id))
        // Every page is read. Pages the plan moves come first, then loose pages, then pages already in a folder; newest first in each.
        let eligible = notes.filter { !$0.isTemplate && !$0.isLocked && ($0.parentId == nil || !ids.contains($0.parentId!)) && !($0.title.isEmpty && $0.plainText.isEmpty) }
        func rank(_ n: Note) -> Int { index[n.id] != nil ? 0 : (n.folder ?? "").isEmpty ? 1 : 2 }
        let pages = eligible.sorted { rank($0) == rank($1) ? $0.updatedAt > $1.updatedAt : rank($0) < rank($1) }
        let batchSize = 20
        for start in stride(from: 0, to: pages.count, by: batchSize) {
            if Task.isCancelled { break }
            progress(start, pages.count)
            let batch = Array(pages[start..<min(start + batchSize, pages.count)])
            let on = houses.filter(\.on)
            let places = on.map { h in "\(h.name): " + h.rooms.joined(separator: ", ") }.joined(separator: "\n")
            var list = ""
            for (i, n) in batch.enumerated() {
                let title = n.title.isEmpty ? "Untitled" : n.title
                let now = (n.folder ?? "").isEmpty ? "no folder" : n.folder!
                let plan = index[n.id].map { moves[$0].to } ?? "stays"
                let about = n.plainText.prefix(110).replacingOccurrences(of: "\n", with: " ")
                list += "\(i + 1). \(title.prefix(70)) | now: \(now) | plan: \(plan) | \(about)\n"
            }
            let prompt = """
            You are organizing someone's notes into houses (areas of life) and rooms inside them.
            Houses and their rooms:
            \(places)

            Their directions, which come first:
            \(wish.prefix(1200))

            Pages (number. title | where it is now | where the current plan puts it | start of the page):
            \(list)
            Reply only for pages whose place should change because of the directions. One line each, exactly:
            number | House/Room
            Use a house name from the list. You may name a new room inside a listed house if the directions ask for one.
            To keep a page where it is now, write: number | stay
            If nothing should change, reply: none
            """
            guard let reply = await AIRouter.shared.write(prompt) else { continue }
            for line in reply.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'*-.`"))) }
                guard parts.count == 2, let k = Int(parts[0].filter(\.isNumber)), k >= 1, k <= batch.count else { continue }
                let n = batch[k - 1]
                let title = n.title.isEmpty ? "Untitled" : n.title
                if parts[1].lowercased().hasPrefix("stay") {
                    if let i = index[n.id] { moves[i] = HouseMove(id: n.id, title: title, from: moves[i].from, to: moves[i].to, on: false, reason: "your directions: leave it") }
                    continue
                }
                guard let dest = place(parts[1], houses: &houses) else { continue }
                if dest == n.folder { if let i = index[n.id] { moves[i].on = false }; continue }
                let m = HouseMove(id: n.id, title: title, from: n.folder, to: dest, on: true, reason: "your directions")
                if let i = index[n.id] { moves[i] = m } else { index[n.id] = moves.count; moves.append(m) }
            }
            await Task.yield()
        }
        progress(pages.count, pages.count)
        return moves.sorted { $0.to == $1.to ? $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending : $0.to < $1.to }
    }

    /// Rough time to read every page: about 4 seconds per batch of 20.
    static func estimate(pages: Int) -> String {
        let minutes = Int((Double(pages) / 20 * 4 / 60).rounded(.up))
        return minutes <= 1 ? "about a minute" : "about \(minutes) minutes"
    }

    /// "Church › Sermons", "church/sermons 2024" → a real "House/Room" path. A room the house doesn't have yet is added.
    private static func place(_ raw: String, houses: inout [HouseBlueprint]) -> String? {
        let s = raw.replacingOccurrences(of: " › ", with: "/").replacingOccurrences(of: " > ", with: "/").replacingOccurrences(of: ">", with: "/")
        let bits = s.split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'*`."))) }
        guard bits.count == 2, !bits[1].isEmpty, bits[1].count <= 40,
              let h = houses.firstIndex(where: { $0.on && $0.name.caseInsensitiveCompare(bits[0]) == .orderedSame }) else { return nil }
        let room: String
        if let r = houses[h].rooms.first(where: { $0.caseInsensitiveCompare(bits[1]) == .orderedSame }) {
            room = r
        } else {
            room = bits[1].prefix(1).uppercased() + bits[1].dropFirst()
            houses[h].rooms.append(room)
        }
        return NotePath.make(houses[h].name, room)
    }

    /// Moves the pages, adds every room (even empty ones), sets the house icons and the featured house, and
    /// remembers how things were so it can all be undone.
    static func apply(_ moves: [HouseMove], houses: [HouseBlueprint], featured: String?, notes: [Note], ctx: ModelContext) {
        let d = UserDefaults.standard
        let oldEmpty = d.string(forKey: "notes.emptyFolders") ?? ""
        var undo: [String: String] = [:]
        let byId = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        for m in moves where m.on {
            guard let n = byId[m.id] else { continue }
            undo[n.id.uuidString] = n.folder ?? ""
            n.folder = m.to
        }
        // Rooms that end up empty are still there, ready to use.
        var empty = oldEmpty.split(separator: "\n").map(String.init)
        let used = Set(notes.compactMap(\.folder))
        for h in houses where h.on {
            for r in h.rooms {
                let p = NotePath.make(h.name, r)
                if !used.contains(p) && !empty.contains(p) { empty.append(p) }
            }
        }
        let snapshot: [String: Any] = ["notes": undo, "empty": oldEmpty, "icons": NotePath.icons, "featured": d.string(forKey: featuredKey) ?? "", "at": Date().timeIntervalSince1970]
        d.set(snapshot, forKey: undoKey)
        d.set(empty.joined(separator: "\n"), forKey: "notes.emptyFolders")
        var icons = NotePath.icons
        for h in houses where h.on { icons[h.name] = h.icon }
        NotePath.icons = icons
        if let featured { d.set(featured, forKey: featuredKey) }
        d.set(true, forKey: builtKey)
        try? ctx.save()
    }

    /// The church house, grouped the way a ministry hub is: command center, sermon prep and teaching, the flock, fellowship.
    static let churchAreas: [(title: String, icon: String, rooms: [String])] = [
        ("Command Center", "⛪", ["Command Center", "Admin Documents", "Meetings", "Finance"]),
        ("Sermon Prep & Teaching", "📖", ["Sermon Drafts", "Preached Sermons", "Sermon Tools & Templates", "Preaching Calendar",
                                         "Bible Studies", "Sabbath Classes", "Feasts Classes", "Bible in a Year", "Bible Basics", "Kids' Classes", "Consecration"]),
        ("Flock Care", "🐑", ["Flock Care", "Ministries"]),
        ("Fellowship", "🤝", ["Fellowship", "Feasts & Events"]),
    ]

    /// Houses built before the ministry-hub rooms existed get them, once: every church room that's missing is added
    /// (empty, ready to use). Nothing moves; pages in the old rooms stay until you sort them.
    static func addChurchRooms(notes: [Note]) {
        let d = UserDefaults.standard
        let key = "notes.houses.churchRooms.v1"
        guard !d.bool(forKey: key) else { return }
        var empty = (d.string(forKey: "notes.emptyFolders") ?? "").split(separator: "\n").map(String.init)
        let paths = Set(notes.compactMap(\.folder)).union(empty)
        let icons = NotePath.icons
        let houses = Set(paths.compactMap(NotePath.workspace)).filter { w in
            let l = w.lowercased()
            return l.contains("church") || l.contains("sanctuary") || (l.contains("ministry") && !l.contains("men")) || icons[w] == "⛪️" || icons[w] == "🏛️"
        }
        guard !houses.isEmpty else { return }          // no church house yet: try again next time
        let lower = Set(paths.map { $0.lowercased() })
        for h in houses {
            for r in HouseBlueprint.churchRooms {
                let p = NotePath.make(h, r)
                if !lower.contains(p.lowercased()) { empty.append(p) }
            }
        }
        d.set(empty.joined(separator: "\n"), forKey: "notes.emptyFolders")
        d.set(true, forKey: key)
    }

    static var canUndo: Bool { UserDefaults.standard.dictionary(forKey: undoKey) != nil }

    static func undo(notes: [Note], ctx: ModelContext) {
        let d = UserDefaults.standard
        guard let s = d.dictionary(forKey: undoKey) else { return }
        let map = (s["notes"] as? [String: String]) ?? [:]
        for n in notes { if let old = map[n.id.uuidString] { n.folder = old.isEmpty ? nil : old } }
        d.set(s["empty"] as? String ?? "", forKey: "notes.emptyFolders")
        if let icons = s["icons"] as? [String: String] { NotePath.icons = icons }
        let f = s["featured"] as? String ?? ""
        if f.isEmpty { d.removeObject(forKey: featuredKey) } else { d.set(f, forKey: featuredKey) }
        d.removeObject(forKey: undoKey)
        d.set(false, forKey: builtKey)
        try? ctx.save()
    }

    // MARK: Room templates

    /// A new page for a room, already shaped for what goes there.
    static func newPage(in room: String, ctx: ModelContext) -> Note {
        let leaf = NotePath.leaf(room).lowercased()
        func h(_ t: String) -> NoteBlock { NoteBlock(kind: .heading2, text: t) }
        func p(_ t: String = "") -> NoteBlock { NoteBlock(kind: .text, text: t) }
        func b(_ t: String = "") -> NoteBlock { NoteBlock(kind: .bullet, text: t) }
        func todo(_ t: String = "") -> NoteBlock { NoteBlock(kind: .todo, text: t) }
        let date = Date().formatted(date: .abbreviated, time: .omitted)
        let (title, icon, blocks): (String, String, [NoteBlock]) = {
            switch leaf {
            case "sermons":
                return ("Sermon · \(date)", "🎙️", [p("Date preached: · Series:"), h("Scripture"), b("Primary: "), b("Supporting: "),
                        h("Central message"), p("One sentence the church should walk out with."), h("Points"), b("1. "), b("2. "), b("3. "),
                        h("Illustrations"), b(), h("Altar call / response"), p(), h("This week, the church will…"), todo()])
            case "sermon drafts", "preached sermons":
                // C.R.A.C. sermon flow: a hook, the text's background, three points with three subpoints and three scriptures each, then the close.
                var out: [NoteBlock] = [p("Date preached: · Series: · Text:"), h("Introduction"), b("Hook: "), b("Scene: "),
                                        h("Textual background"), p("Who wrote it, to whom, and what was happening.")]
                for k in 1...3 {
                    out.append(h("Point \(k): "))
                    for _ in 0..<3 { out.append(b("Subpoint · Scripture: ")) }
                }
                out.append(contentsOf: [h("Climactic close"), p("Bring it home: the one thing they carry out the door."), h("Altar call / response"), p()])
                return ("Sermon · \(date)", leaf == "preached sermons" ? "🎙️" : "✍️", out)
            case "bible studies", "sabbath classes", "feasts classes", "bible basics", "kids' classes", "bible in a year":
                // C.R.A.C. study: aim, anchor question, then Claim, Reason, Application, Conclusion.
                let kinds: [String: String] = ["sabbath classes": "Sabbath class", "feasts classes": "Feast class", "bible basics": "Bible Basics",
                                               "kids' classes": "Kids' class", "bible in a year": "Reading"]
                let kind = kinds[leaf] ?? "Bible study"
                return ("\(kind) · \(date)", leaf == "kids' classes" ? "🧒" : "📚",
                        [h("One-sentence aim"), p(), h("Anchor question"), p(), h("Claim"), p("What the text says."), b("Scripture: "),
                         h("Reason"), p("Why it's true: the verses that back it up."), b(), h("Application"), p("What changes this week."), todo(),
                         h("Conclusion"), p(), h("Discussion questions"), b()])
            case "flock care":
                return ("Care · \(date)", "🐑", [p("Who: · Last contact:"), h("How they're doing"), p(), h("Needs / prayer"), b(),
                        h("Next step"), todo("Follow up "), h("Notes"), p()])
            case "command center":
                return ("Week of \(date)", "⛪", [h("This week's rhythm"), b("Sabbath: "), b("Midweek: "), b("Admin: "),
                        h("Flock"), b(), h("Decisions"), b(), h("Next actions"), todo()])
            case "preaching calendar":
                return ("Preaching calendar", "🗓️", [h("This month"), b("Week 1 · Text: · Title:"), b("Week 2 · Text: · Title:"),
                        b("Week 3 · Text: · Title:"), b("Week 4 · Text: · Title:"), h("Series ideas"), b()])
            case "teaching":
                return ("Lesson · \(date)", "📚", [h("Aim"), p(), h("Scriptures"), b(), h("Teaching outline"), b("1. "), b("2. "), h("Discussion questions"), b(), h("Homework"), todo()])
            case "meetings":
                return ("Meeting · \(date)", "🤝", [p("Who: · Where:"), h("Agenda"), b(), h("Notes"), p(), h("Decisions"), b(), h("Action items"), todo()])
            case "ideas":
                return ("Idea · \(date)", "💡", [h("The idea"), p(), h("Why it matters"), p(), h("First small step"), todo()])
            case "admin", "admin documents":
                return ("Admin · \(date)", "🗂️", [h("What it is"), p(), h("Due"), p(), h("Steps"), todo(), h("Documents / links"), b()])
            case "meals & recipes":
                return ("Recipe", "🍽️", [h("Ingredients"), b(), h("Steps"), b("1. "), h("Notes"), p()])
            default:
                return ("", "", [])
            }
        }()
        let n = Note(title: title, blocks: blocks)
        if !icon.isEmpty { n.icon = icon }
        n.folder = room
        ctx.insert(n)
        try? ctx.save()
        return n
    }
}

/// The house card in the Houses layout. The featured one spans the width.
struct HouseCard: View {
    let name: String
    let icon: String
    let pages: Int
    let rooms: [String]
    let updated: Date?
    var featured = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Text(icon).font(featured ? .largeTitle : .title2)
                    Spacer()
                    if featured { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow.opacity(0.9)) }
                }
                Text(name).font(featured ? .system(.title2, design: .serif, weight: .semibold) : .system(.headline, design: .serif))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text("\(pages) page\(pages == 1 ? "" : "s")\(updated.map { " · " + $0.formatted(.relative(presentation: .named)) } ?? "")")
                    .font(.caption2).foregroundStyle(featured ? Color.white.opacity(0.75) : DS.Palette.inkSoft).lineLimit(1)
                if featured {
                    HouseRoomChips(items: rooms)
                        .padding(.top, 4)
                } else if !rooms.isEmpty {
                    Text(rooms.prefix(4).joined(separator: " · "))
                        .font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(2).multilineTextAlignment(.leading)
                        .padding(.top, 2)
                }
            }
            .foregroundStyle(featured ? Color.white : DS.Palette.ink)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: featured ? 150 : 118, alignment: .topLeading)
            .background {
                if featured {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [DS.Palette.ink, DS.Palette.ink.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    PremiumSurface()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(pages) pages")
        .accessibilityHint("Opens the house")
    }
}

/// Room names as small chips that wrap.
struct HouseRoomChips: View {
    let items: [String]
    var body: some View {
        HouseChipFlow(spacing: 6) {
            ForEach(items, id: \.self) { r in
                Text(r).font(.caption2.weight(.medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
            }
        }
    }
}

struct HouseChipFlow: SwiftUI.Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing; row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; row = max(row, size.height)
        }
    }
}

/// Notes menu → Build my houses: name the houses, see every move, then apply (or undo later).
struct HouseSetupView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var notes: [Note]
    @State private var houses = HouseBlueprint.defaults
    @AppStorage("notes.houses.layout") private var layout = HouseLayout.areas.rawValue
    @State private var step = 0
    @State private var moves: [HouseMove] = []
    @State private var featured = "church"
    @State private var planning = false
    @State private var planTask: Task<Void, Never>?
    @State private var reading: (done: Int, total: Int)?
    @AppStorage("notes.houses.directions") private var directions = ""
    @FocusState private var directionsFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                if step == 0 { namesStep } else { movesStep }
            }
            .navigationTitle(step == 0 ? "Build your houses" : "Where everything goes").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(step == 0 ? "Cancel" : "Back") { if step == 0 { dismiss() } else { withAnimation { step = 0 } } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if step == 0 {
                        if planning {
                            Button("Stop") { planTask?.cancel() }
                        } else {
                            Button("Preview") { preview() }
                            .disabled(!houses.contains(where: \.on))
                        }
                    } else {
                        Button("Move \(moves.filter(\.on).count)") {
                            let f = houses.first { $0.key == featured && $0.on }?.name
                            NoteHouses.apply(moves, houses: houses, featured: f, notes: notes, ctx: ctx)
                            Haptics.success(); dismiss()
                        }
                    }
                }
            }
            .onAppear {
                houses = HouseBlueprint.set(HouseLayout(rawValue: layout) ?? .areas)
                prefill()
            }
            .onDisappear { planTask?.cancel() }
        }
        .presentationDetents([.large])
    }

    private var namesStep: some View {
        Group {
            Section {
                Text("Each house is an area of your life with the same kinds of rooms inside. Name them your way: your church, your brand, your business. Nothing moves until you see the preview.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Section {
                Picker("Layout", selection: $layout) {
                    ForEach(HouseLayout.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: layout) { _, _ in
                    withAnimation { houses = HouseBlueprint.set(HouseLayout(rawValue: layout) ?? .areas); featured = "church"; prefill() }
                }
            } header: {
                Text("Layout").textCase(nil)
            } footer: {
                Text((HouseLayout(rawValue: layout) ?? .areas).blurb)
            }
            directionsSection
            ForEach($houses) { $h in
                Section {
                    Toggle(isOn: $h.on) {
                        HStack {
                            TextField("Icon", text: $h.icon).frame(width: 34).multilineTextAlignment(.center)
                            TextField("Name", text: $h.name).font(DS.Font.headline)
                        }
                    }
                    if h.on {
                        Text(h.rooms.joined(separator: " · ")).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        if h.key != "archive" {
                            Button(featured == h.key ? "On top of Notes" : "Put on top of Notes", systemImage: featured == h.key ? "star.fill" : "star") { featured = h.key }
                                .font(DS.Font.caption).disabled(featured == h.key)
                        }
                    }
                } footer: {
                    if h.key == "church" { Text("Tip: type your church's name here. It's laid out like a ministry hub: command center and admin documents, sermon drafts and preached sermons, tools and templates, the preaching calendar, every kind of class, flock care and fellowship.") }
                    if h.key == "money" { Text("Income, monthly obligations, budget and debt, investments.") }
                    if h.key == "content" { Text("Your channel or brand's name.") }
                    if h.key == "business" { Text("Your business's name.") }
                }
            }
        }
    }

    private var directionsSection: some View {
        Section {
            TextField("e.g. Put every sermon in Church › Sermons by year. Recipes go in Home. Leave my work notes alone.",
                      text: $directions, axis: .vertical)
                .lineLimit(3...8)
                .focused($directionsFocused)
                .disabled(planning)
            if let r = reading {
                HStack(spacing: 10) {
                    ProgressView(value: Double(r.done), total: Double(max(r.total, 1)))
                    Text("Reading \(r.done) of \(r.total)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).monospacedDigit()
                }
                if r.total > r.done {
                    Text("This may take a while: \(NoteHouses.estimate(pages: r.total - r.done)) left. Keep Keel open; the screen stays on. Stop shows what's done so far.")
                        .font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        } header: {
            Text("Tell Keel how to organize").textCase(nil)
        } footer: {
            if NoteHouses.aiReady {
                Text("Optional. Your AI reads all \(notes.count) pages with these directions (on this device first) and shapes the preview to match. This may take a while, \(NoteHouses.estimate(pages: notes.count)). New rooms you ask for are added. You still check every move before anything changes.")
            } else {
                Text("Turn on Apple Intelligence or connect Claude in Settings to use directions. Without them, the preview sorts by what each page mentions.")
            }
        }
    }

    /// Rule plan first (fast), then your directions on top of it if you gave any.
    private func preview() {
        directionsFocused = false
        planning = true
        planTask = Task {
            var plan = await NoteHouses.plan(notes, houses: houses)
            if Task.isCancelled { planning = false; planTask = nil; return }      // stopped before anything was ready
            if !directions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, NoteHouses.aiReady, !Task.isCancelled {
                var h = houses
                reading = (0, 0)
                UIApplication.shared.isIdleTimerDisabled = true          // a long read shouldn't die when the screen locks
                defer { UIApplication.shared.isIdleTimerDisabled = false }
                plan = await NoteHouses.revise(plan, notes: notes, houses: &h, directions: directions) { done, total in
                    reading = (done, total)
                }
                houses = h
            }
            reading = nil
            planning = false
            planTask = nil
            moves = plan
            withAnimation { step = 1 }
        }
    }

    private var movesStep: some View {
        Group {
            Section {
                let on = moves.filter(\.on).count
                Text("\(on) of \(moves.count) pages will move. Untick any to leave it where it is, or tap the place to pick another room. Pages not listed stay put; the rest can be sorted later from the Inbox.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            let rooms = houses.filter(\.on).flatMap { h in h.rooms.map { NotePath.make(h.name, $0) } }
            let groups = Dictionary(grouping: moves.indices, by: { moves[$0].to })
            ForEach(groups.keys.sorted(), id: \.self) { dest in
                Section {
                    ForEach(groups[dest] ?? [], id: \.self) { i in
                        HStack(alignment: .top) {
                            Button { moves[i].on.toggle() } label: {
                                Image(systemName: moves[i].on ? "checkmark.circle.fill" : "circle").foregroundStyle(moves[i].on ? DS.Palette.calm : DS.Palette.inkSoft)
                            }
                            .buttonStyle(.plain)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(moves[i].title).font(DS.Font.body).lineLimit(2)
                                Text(moves[i].reason).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                            }
                            Spacer()
                            Menu {
                                ForEach(rooms, id: \.self) { r in Button(r) { moves[i].to = r; moves[i].on = true } }
                            } label: { Image(systemName: "arrow.triangle.branch") }
                            .accessibilityLabel("Pick another room for \(moves[i].title)")
                        }
                    }
                } header: {
                    let ws = NotePath.workspace(dest) ?? dest
                    Text("\(houses.first { $0.name == ws }?.icon ?? "🗂️") \(dest.replacingOccurrences(of: "/", with: " › "))").textCase(nil)
                }
            }
        }
    }

    /// Uses the names of houses you already have where they match (a workspace with "church" in it, and so on).
    private func prefill() {
        guard (HouseLayout(rawValue: layout) ?? .areas) == .areas else { return }      // four rooms keeps its own names
        let existing = Set(notes.compactMap(\.folder).compactMap(NotePath.workspace))
        for i in houses.indices {
            let k = houses[i].key
            if let match = existing.first(where: { w in
                let l = w.lowercased()
                switch k {
                case "church": return l.contains("church") || (l.contains("ministry") && !l.contains("men"))
                case "life": return l.contains("life os")
                case "work": return l == "work"
                default: return false
                }
            }), !(k == "church" && match.lowercased() == "ministry") {
                houses[i].name = match
            }
        }
    }
}
