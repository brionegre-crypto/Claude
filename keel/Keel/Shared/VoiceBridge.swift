import Foundation

/// How the Keel keyboard and the Keel app talk during a Keel Voice session. iOS doesn't let keyboards use the
/// microphone, so (like Wispr Flow) the app listens and cleans up, and the keyboard types what it sends back.
/// Signals are Darwin notifications (they reach other processes instantly); the details sit in the shared App Group.
enum VoiceBridge {
    static let group = "group.com.briangreenejr.keel"
    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    enum Signal: String {
        case start = "com.keel.voice.start"          // keyboard → app: listen (details in `request`)
        case stop = "com.keel.voice.stop"            // keyboard → app: done talking
        case cancel = "com.keel.voice.cancel"        // keyboard → app: throw it away
        case state = "com.keel.voice.state"          // app → keyboard: state changed
        case partial = "com.keel.voice.partial"      // app → keyboard: live words
        case result = "com.keel.voice.result"        // app → keyboard: text to type
    }

    /// The session, as the app last wrote it.
    enum State: String, Codable { case off, ready, listening, working }

    /// What the keyboard sends with "start": the text before the cursor (for context and "Keel, …" edits) and
    /// what kind of field it is.
    struct Request: Codable, Equatable {
        var id = UUID()
        var before: String
        var kind: String          // "message", "email", "search", "general"
    }

    /// What the app sends back for the keyboard to type.
    struct Result: Codable, Equatable {
        enum Kind: String, Codable { case insert, polish, replaceBefore }
        var id = UUID()
        var request: UUID
        var kind: Kind
        var text: String
        var replacing: String = ""      // polish: the words just typed; replaceBefore: the text before the cursor it edits
    }

    private static let stateKey = "voice.kb.state", heartbeatKey = "voice.kb.heartbeat", requestKey = "voice.kb.request"
    private static let partialKey = "voice.kb.partial", resultKey = "voice.kb.result", sessionEndsKey = "voice.kb.ends"

    // MARK: Shared values
    //
    // Live words, state, heartbeat and results go through small files in the shared App Group folder: shared
    // UserDefaults can reach the other process late (the keyboard's live words lagged behind your voice). Files
    // written atomically are seen by the other side straight away.

    private static let folder: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.briangreenejr.keel")?
        .appendingPathComponent("voice", isDirectory: true)
    private static func fileURL(_ name: String) -> URL? {
        guard let f = folder else { return nil }
        if !FileManager.default.fileExists(atPath: f.path) { try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        return f.appendingPathComponent(name)
    }
    private static func readFile(_ name: String) -> Data? { fileURL(name).flatMap { try? Data(contentsOf: $0) } }
    private static func writeFile(_ name: String, _ data: Data?) {
        guard let u = fileURL(name) else { return }
        if let data { try? data.write(to: u, options: .atomic) } else { try? FileManager.default.removeItem(at: u) }
    }

    static var state: State {
        get { readFile("state").flatMap { String(data: $0, encoding: .utf8) }.flatMap(State.init(rawValue:)) ?? .off }
        set { writeFile("state", Data(newValue.rawValue.utf8)); post(.state) }
    }
    /// The app writes this every second while a session runs; a stale heartbeat means the app isn't there.
    static var heartbeat: Date? {
        get { readFile("heartbeat").flatMap { String(data: $0, encoding: .utf8) }.flatMap(Double.init).map(Date.init(timeIntervalSince1970:)) }
        set { writeFile("heartbeat", newValue.map { Data(String($0.timeIntervalSince1970).utf8) }) }
    }
    static var sessionAlive: Bool { (heartbeat.map { Date().timeIntervalSince($0) < 3.5 } ?? false) && state != .off }
    static var sessionEnds: Date? {
        get { defaults?.object(forKey: sessionEndsKey) as? Date }
        set { defaults?.set(newValue, forKey: sessionEndsKey) }
    }
    static var request: Request? {
        get { readFile("request").flatMap { try? JSONDecoder().decode(Request.self, from: $0) } }
        set { writeFile("request", newValue.flatMap { try? JSONEncoder().encode($0) }) }
    }
    static var partial: String {
        get { readFile("partial").flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        set { writeFile("partial", Data(newValue.utf8)) }
    }
    static var result: Result? {
        get { readFile("result").flatMap { try? JSONDecoder().decode(Result.self, from: $0) } }
        set { writeFile("result", newValue.flatMap { try? JSONEncoder().encode($0) }) }
    }

    // MARK: Darwin notifications

    static func post(_ s: Signal) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(s.rawValue as CFString), nil, nil, true)
    }

    nonisolated(unsafe) private static var handlers: [String: () -> Void] = [:]

    /// Calls `handler` on the main queue whenever `s` is posted (by either process).
    static func observe(_ s: Signal, _ handler: @escaping () -> Void) {
        handlers[s.rawValue] = handler
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
            guard let n = name?.rawValue as String? else { return }
            DispatchQueue.main.async { VoiceBridge.handlers[n]?() }
        }, s.rawValue as CFString, nil, .deliverImmediately)
    }

    // MARK: Typing it (keyboard side; pure, so it's tested)

    /// What the keyboard should do with a result, given the text now before the cursor:
    /// delete this many characters, then insert this text. Nil means leave it (you've typed since).
    static func edit(for r: Result, before: String) -> (delete: Int, insert: String)? {
        switch r.kind {
        case .insert:
            let needsSpace = !(before.isEmpty || before.hasSuffix(" ") || before.hasSuffix("\n")) && !r.text.hasPrefix("\n")
            return (0, (needsSpace ? " " : "") + r.text)
        case .polish:
            guard !r.replacing.isEmpty, before.hasSuffix(r.replacing) else { return nil }
            return (r.replacing.count, r.text)
        case .replaceBefore:
            guard !r.replacing.isEmpty, before.hasSuffix(r.replacing) else { return nil }
            return (r.replacing.count, r.text)
        }
    }
}
