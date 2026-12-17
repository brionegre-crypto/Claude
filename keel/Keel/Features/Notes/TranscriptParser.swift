import Foundation

/// Reads a meeting transcript that already says who spoke (a PDF or text export from Zoom, Teams, Otter, Google Meet,
/// Fireflies…) into Keel's transcript lines, so it gets speaker chips, a summary and action items like a recording.
///
/// It understands the common layouts:
///   "Sam Lee  00:04:12" or "Speaker 1 (0:04)" on its own line, words on the lines below (Otter, Teams);
///   "Sam Lee: words…" or "[00:04:12] Sam Lee: words…" (Zoom, Meet, plain text);
///   a bare "00:04:12" line between turns;
///   "0:0:4.2 --> 0:0:9.8" then the speaker's name on its own line (Teams Word exports), or "<v Sam Lee>words</v>".
/// Nil when the text doesn't look like a transcript (too few turns, one voice, or most words not in a turn).
enum TranscriptParser {
    private static let name = #"(Speaker \d{1,2}|\p{Lu}[\p{L}'’.\-]*(?: \p{Lu}[\p{L}'’.\-]*){0,2})"#
    private static let time = #"(\d{1,2}:\d{1,2}(?::\d{1,2})?(?:\.\d+)?)"#
    private static let header = try! NSRegularExpression(pattern: "^" + name + #"\s+[\(\[]?"# + time + #"[\)\]]?$"#)
    private static let headerTimeFirst = try! NSRegularExpression(pattern: #"^[\(\[]?"# + time + #"[\)\]]?\s+"# + name + "$")
    private static let inline = try! NSRegularExpression(pattern: #"^(?:[\(\[]?"# + time + #"[\)\]]?\s*[-–]?\s*)?"# + name + #":\s+(.+)$"#)
    private static let bareTime = try! NSRegularExpression(pattern: #"^[\(\[]?"# + time + #"[\)\]]?(?:\s*-->\s*\d{1,2}:[\d:.]+)?$"#)
    private static let nameOnly = try! NSRegularExpression(pattern: "^" + name + "$")
    private static let voiceTag = try! NSRegularExpression(pattern: #"^<v\s+([^>]{1,40})>(.*?)(?:</v>)?$"#)

    /// Words that look like a name before a colon but aren't one ("Note: …", "Agenda: …").
    private static let notNames: Set<String> = [
        "note", "notes", "total", "date", "time", "subject", "re", "agenda", "summary", "action", "actions", "location",
        "attendees", "topic", "meeting", "from", "to", "cc", "title", "page", "q", "a", "question", "answer", "transcript",
        "recording", "duration", "start", "end", "host", "participants", "link", "url", "tip", "step", "warning",
        "important", "example", "source", "next steps", "decision", "decisions", "owner", "due", "status",
    ]

    static func parse(_ raw: String) -> [MeetingTranscribe.Piece]? {
        struct Turn { var speaker: String; var time: Double?; var text: String }
        var turns: [Turn] = []
        var current: Turn?
        var pendingTime: Double?
        var looseWords = 0
        var afterTime = false

        func flush() {
            if let c = current, !c.text.trimmingCharacters(in: .whitespaces).isEmpty { turns.append(c) }
            current = nil
        }
        func start(_ speaker: String, _ time: Double?, _ text: String = "") {
            let waiting = current.flatMap { $0.text.isEmpty ? $0.time : nil }
            flush()
            current = Turn(speaker: speaker, time: time ?? pendingTime ?? waiting, text: text)
            pendingTime = nil
        }

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let r = NSRange(line.startIndex..., in: line)
            func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
                Range(m.range(at: i), in: line).map { String(line[$0]) }
            }
            let timed = afterTime
            afterTime = false
            if let m = voiceTag.firstMatch(in: line, range: r), let who = group(m, 1), isName(who) {
                start(who.trimmingCharacters(in: .whitespaces), nil, group(m, 2) ?? "")
            } else if let m = header.firstMatch(in: line, range: r), let who = group(m, 1), isName(who) {
                start(who, group(m, 2).flatMap(seconds))
            } else if let m = headerTimeFirst.firstMatch(in: line, range: r), let who = group(m, 2), isName(who) {
                start(who, group(m, 1).flatMap(seconds))
            } else if let m = inline.firstMatch(in: line, range: r), let who = group(m, 2), isName(who), let said = group(m, 3) {
                start(who, group(m, 1).flatMap(seconds), said)
            } else if let m = bareTime.firstMatch(in: line, range: r), let t = group(m, 1).flatMap(seconds) {
                // A time between paragraphs: the same person goes on from that moment, or the next turn starts there.
                if let c = current { flush(); current = Turn(speaker: c.speaker, time: t, text: "") } else { pendingTime = t }
                afterTime = true
            } else if timed, let m = nameOnly.firstMatch(in: line, range: r), let who = group(m, 1), isName(who) {
                // "0:0:4.2 --> 0:0:9.8" then the name on its own line: a new turn from that moment.
                start(who, nil)
            } else if current != nil {
                current!.text += (current!.text.isEmpty ? "" : " ") + line
            } else {
                looseWords += line.split(separator: " ").count
            }
        }
        flush()

        let speakers = Set(turns.map(\.speaker))
        let turnWords = turns.reduce(0) { $0 + $1.text.split(separator: " ").count }
        guard turns.count >= 4, (2...15).contains(speakers.count), turnWords >= looseWords else { return nil }

        // Times from the transcript where it has them; otherwise estimated from how much was said (about 150 words a minute).
        var pieces: [MeetingTranscribe.Piece] = []
        var clock = 0.0
        for t in turns {
            if let s = t.time { clock = max(clock, s) }
            pieces.append(.init(start: clock, text: t.text, speaker: t.speaker))
            clock += Double(t.text.split(separator: " ").count) / 2.5
        }
        return pieces
    }

    private static func isName(_ s: String) -> Bool {
        !notNames.contains(s.lowercased()) && s.count <= 40
    }

    /// "4:12" → 252, "1:04:12" → 3852.
    private static func seconds(_ s: String) -> Double? {
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard parts.count >= 2 else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}
