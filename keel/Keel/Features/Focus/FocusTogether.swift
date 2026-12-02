import SwiftUI

// MARK: - Focus with a real person (Focusmate and FLOWN's body doubling, with your own people)
//
// Start a Focus Room session and invite your family space (or anyone, by message): they get an alert, tap the
// link, and their Focus Room starts a session that ends when yours does, showing who they're working alongside.
// When you finish, Keel posts how it went, so you both see the other showed up.

@MainActor
enum FocusTogether {
    static let boardKey = "room.together.board"
    static let partnerKey = "room.together.partner", partnerUntilKey = "room.together.until", partnerWhatKey = "room.together.what"

    static var board: TeamBoardRef? {
        let id = UserDefaults.standard.string(forKey: boardKey) ?? ""
        return id.isEmpty ? nil : TeamAPI.boards.first { $0.id == id }
    }

    /// The link that starts a matching session for whoever opens it.
    static func link(until: Date, what: String) -> URL {
        var c = URLComponents()
        c.scheme = "com.keel.app"; c.host = "focuswith"
        c.queryItems = [.init(name: "name", value: TeamAPI.me), .init(name: "until", value: String(Int(until.timeIntervalSince1970))),
                        .init(name: "what", value: String(what.prefix(60)))]
        return c.url!
    }

    static func inviteText(until: Date, what: String) -> String {
        "🎧 \(TeamAPI.me) is focusing on “\(what)” until \(until.formatted(date: .omitted, time: .shortened)). Want to work alongside? Open in Keel: \(link(until: until, what: what).absoluteString)"
    }

    static func postStart(until: Date, what: String) {
        guard let b = board else { return }
        Task { _ = try? await TeamAPI.change(b, ["op": "chat", "text": inviteText(until: until, what: what)]) }
    }

    static func postEnd(minutes: Int, what: String, early: Bool) {
        guard let b = board, minutes >= 3 else { return }
        let text = early ? "✅ \(TeamAPI.me) did \(minutes) minutes on “\(what)”. Every bit counts." : "✅ \(TeamAPI.me) finished \(minutes) focused minutes on “\(what)”. Thanks for the company!"
        Task { _ = try? await TeamAPI.change(b, ["op": "chat", "text": text]) }
    }

    /// Someone you're working alongside (from their link), while their session lasts.
    static var partner: (name: String, until: Date, what: String)? {
        let d = UserDefaults.standard
        let until = Date(timeIntervalSince1970: d.double(forKey: partnerUntilKey))
        guard until > Date(), let name = d.string(forKey: partnerKey), !name.isEmpty else { return nil }
        return (name, until, d.string(forKey: partnerWhatKey) ?? "")
    }

    /// From com.keel.app://focuswith?name=…&until=…&what=…
    static func accept(_ url: URL) -> Bool {
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func v(_ k: String) -> String? { q.first { $0.name == k }?.value }
        guard let name = v("name"), let t = v("until").flatMap(Double.init) else { return false }
        let until = Date(timeIntervalSince1970: t)
        guard until > Date().addingTimeInterval(60), until < Date().addingTimeInterval(4 * 3600) else { return false }
        let d = UserDefaults.standard
        d.set(String(name.prefix(40)), forKey: partnerKey)
        d.set(t, forKey: partnerUntilKey)
        d.set(String((v("what") ?? "").prefix(60)), forKey: partnerWhatKey)
        return true
    }

    static func clearPartner() { UserDefaults.standard.removeObject(forKey: partnerUntilKey) }
}

/// Focus Room → "Focus with someone": where the invite goes, plus a message link for anyone else.
struct FocusTogetherPicker: View {
    @AppStorage(FocusTogether.boardKey) private var boardId = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Focus with someone", systemImage: "person.2.fill").font(DS.Font.headline)
            if TeamAPI.boards.isEmpty {
                Text("Start a family space (Today → ⊞ → Team boards) to invite your people with one tap. Or send the link from a session by message.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Picker("Invite", selection: $boardId) {
                    Text("Just me").tag("")
                    ForEach(TeamAPI.boards) { Text("Invite \($0.name)").tag($0.id) }
                }
                .pickerStyle(.menu)
                if !boardId.isEmpty {
                    Text("They get an alert with a link that starts a session ending when yours does.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.m)
        .background { PremiumSurface() }
    }
}
