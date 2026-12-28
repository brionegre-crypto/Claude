import Foundation
import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers
import PDFKit

// MARK: - Recordings shared to Keel become meeting notes

/// A recording shared to Keel (Voice Memos, a Zoom or Teams recording, a screen recording, Files) or imported from
/// Notes becomes a meeting note: transcript with who said what (worked out on this iPhone with Who's Speaking),
/// summary, action items, decisions and questions, in Notes › Meetings. The file waits in the App Group until
/// its note is saved, so a recording that couldn't be finished (Keel closed) is picked up again next time.
/// Documents come the same way (PDF, Word, plain text, Markdown, RTF, and Zoom / Teams caption files): a transcript
/// becomes a meeting note with its speakers; any other document a page with its text and the original attached.
/// Transcript text shared from another app (Otter, Teams chat, Messages) becomes a meeting note too.
@MainActor
enum SharedRecordings {
    struct Item: Codable { var file: String; var name: String; var date: Date }

    private static var running = false

    private static var groupDir: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.groupId) }
    private static var folder: URL? { groupDir?.appendingPathComponent("shared-recordings", isDirectory: true) }
    private static var queueFile: URL? { groupDir?.appendingPathComponent("shared-recordings.json") }

    static var pending: [Item] {
        guard let f = queueFile, let d = try? Data(contentsOf: f) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: d)) ?? []
    }

    private static func save(_ items: [Item]) {
        guard let f = queueFile else { return }
        if items.isEmpty { try? FileManager.default.removeItem(at: f) } else { try? JSONEncoder().encode(items).write(to: f, options: .atomic) }
    }

    /// A file picked in Notes → Import a recording, transcript or document: copied in and queued like a shared one.
    static func add(_ url: URL, ctx: ModelContext) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)
        guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else {
            UndoCenter.shared.notify("Couldn't open that file")
            return
        }
        save(pending + [Item(file: dest.lastPathComponent, name: url.deletingPathExtension().lastPathComponent, date: Date())])
        Task { await importPending(ctx: ctx) }
    }

    /// Transcript text shared from another app: queued as a text file, so it becomes a meeting note like any other.
    static func addText(_ text: String, name: String, date: Date) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("txt")
        guard (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil else { return }
        save(pending + [Item(file: dest.lastPathComponent, name: name, date: date)])
    }

    /// Turns every waiting recording into a meeting note, one at a time.
    static func importPending(ctx: ModelContext) async {
        guard !running, let folder else { return }
        running = true
        defer { running = false }
        while let item = pending.first {
            let source = folder.appendingPathComponent(item.file)
            if FileManager.default.fileExists(atPath: source.path) {
                let isDoc = documentKind(source) != nil
                UndoCenter.shared.notify(isDoc ? "Reading “\(item.name)”…" : "Reading “\(item.name)”: who said what, summary and action items…")
                let made: (Note, Bool)?
                if isDoc {
                    made = await documentNote(from: source, item: item, ctx: ctx)
                } else {
                    let note = await makeNote(from: source, item: item, ctx: ctx)
                    made = note.map { ($0, true) }
                }
                if let made {
                    let (note, meeting) = made
                    let detail = meeting ? (isDoc ? "Meeting notes from a transcript" : "Meeting notes from a recording") : "New page from a document"
                    SharedArrivals.add(.init(id: note.id, kind: .note, title: note.title, detail: detail, at: item.date))
                    UndoCenter.shared.notify(meeting ? "Meeting notes ready: “\(note.title)” in Notes › Meetings" : "Saved “\(note.title)” to Notes")
                    Haptics.success()
                } else {
                    UndoCenter.shared.notify(isDoc ? "Couldn't open “\(item.name)”" : "Couldn't hear any words in “\(item.name)”")
                }
                try? FileManager.default.removeItem(at: source)
            }
            save(pending.filter { $0.file != item.file })
        }
    }

    private static func makeNote(from source: URL, item: Item, ctx: ModelContext) async -> Note? {
        // Video, or audio the transcribers can't open directly: take its sound as an m4a first.
        guard let audio = await audioFile(from: source) else { return nil }
        defer { if audio != source { try? FileManager.default.removeItem(at: audio) } }
        let seconds = MeetingTranscribe.duration(of: audio)

        // Who said what, on this iPhone. The meeting engine you chose reads it (on-device ones label speakers
        // themselves); with a cloud engine that doesn't label speakers, this iPhone's engines go first.
        var transcript: String?
        if [.whisper, .gpt4o].contains(MeetingEngine.effective),
           let pieces = await MeetingTranscribe.onDeviceSpeakers(parts: [audio], vocabulary: [], locale: MeetingLanguage.locale) {
            transcript = MeetingTranscribe.layout(pieces)
        }
        if transcript == nil {
            transcript = await MeetingTranscribe.fullPass(parts: [audio], vocabulary: [], topic: item.name)
        }
        guard let text = transcript?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

        return await meetingNote(transcript: text, item: item, seconds: seconds, origin: "From a shared recording", ctx: ctx)
    }

    /// Summary, action items, discussion points, decisions, questions and the transcript, in Notes › Meetings.
    private static func meetingNote(transcript text: String, item: Item, seconds: Double, origin: String, ctx: ModelContext) async -> Note {
        let target = MeetingLanguage.target
        let translation = MeetingTranslator.inBackground(text, to: target)
        let w = await MeetingAI.writeUp(text, context: "Recording: \(item.name)", myNotes: "", language: target,
                                        translated: { await translation?.value?.text })
        let translated = await translation?.value
        var blocks: [NoteBlock] = []
        var meta = [item.date.formatted(date: .abbreviated, time: .shortened)]
        if seconds >= 60 { meta.append("\(Int(seconds / 60)) min") }
        meta.append(origin)
        var header = NoteBlock(kind: .callout, text: meta.joined(separator: " · ")); header.icon = "🎙️"
        blocks.append(header)
        blocks.append(.init(kind: .heading2, text: "Summary"))
        blocks.append(.init(kind: .text, text: w.summary))
        if !w.actions.isEmpty {
            blocks.append(.init(kind: .heading2, text: "Action items"))
            blocks += w.actions.map { NoteBlock(kind: .todo, text: MeetingRecorderView.actionLine($0)) }
        }
        if !w.topics.isEmpty {
            blocks.append(.init(kind: .heading2, text: "Key discussion points"))
            for t in w.topics {
                blocks.append(.init(kind: .heading3, text: t.title))
                blocks += t.points.map { NoteBlock(kind: .bullet, text: $0) }
            }
        }
        if !w.decisions.isEmpty {
            blocks.append(.init(kind: .heading2, text: "Decisions"))
            blocks += w.decisions.map { NoteBlock(kind: .bullet, text: $0) }
        }
        if !w.questions.isEmpty {
            blocks.append(.init(kind: .heading2, text: "Open questions"))
            blocks += w.questions.map { NoteBlock(kind: .bullet, text: $0) }
        }
        var transcriptBlock = NoteBlock(kind: .toggle, text: "Transcript")
        transcriptBlock.body = text
        transcriptBlock.collapsed = true
        blocks.append(.init(kind: .divider, text: ""))
        if let translated, let target { blocks.append(NoteTranslation.block(translated.text, target: target, untranslated: translated.untranslated)) }
        blocks.append(transcriptBlock)

        let title = isGeneric(item.name)
            ? await MeetingTitler.title(event: nil, summary: w.summary, topics: w.topics.map(\.title), transcript: text)
            : item.name
        let note = Note(title: title, blocks: blocks)
        note.icon = "🎙️"
        note.folder = "Meetings"
        note.aiSummary = w.summary
        ctx.insert(note)
        try? ctx.save()
        return note
    }

    private static func isGeneric(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["recording", "new recording", "audio", "video", "transcript", "document", "untitled"].contains(n)
            || n.hasPrefix("new recording") || n.hasPrefix("gmt") || n.allSatisfy { $0.isNumber || "-_ .".contains($0) }
    }

    // MARK: Documents (PDF, Word, text, Markdown, RTF, captions)

    static let documentTypes: Set<String> = ["pdf", "docx", "txt", "text", "md", "markdown", "rtf", "vtt", "srt"]

    /// How Keel reads a file as a document: by its extension, and any other plain text (.log, …) as text.
    static func documentKind(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if documentTypes.contains(ext) { return ext }
        if let t = UTType(filenameExtension: ext), t.conforms(to: .plainText) { return "txt" }
        return nil
    }

    /// What Notes → Import offers: recordings, PDFs, Word documents, text, Markdown, RTF and caption files.
    static let importTypes: [UTType] = [UTType.audio, .movie, .audiovisualContent, .pdf, .plainText, .rtf]
        + ["org.openxmlformats.wordprocessingml.document", "net.daringfireball.markdown"].compactMap { UTType($0) }
        + ["md", "vtt", "srt"].compactMap { UTType(filenameExtension: $0) }

    /// What a document holds: its words (for the transcript reader), a title if it names one, its blocks for a
    /// page, and how to attach the original.
    private struct Document {
        var text: String
        var title: String?
        var body: [NoteBlock]
        var emptyHint: String
        var attach: (_ note: Note, _ name: String) -> Void
    }

    private static func readDocument(_ source: URL, ctx: ModelContext) -> Document? {
        guard let data = try? Data(contentsOf: source) else { return nil }
        switch documentKind(source) ?? "" {
        case "pdf":
            guard let doc = PDFDocument(data: data) else { return nil }
            let text = doc.string ?? ""
            let title = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Document(text: text, title: title, body: paragraphs(text).map { NoteBlock(kind: .text, text: $0) },
                            emptyHint: "This PDF is a scan with no text to copy. Open it above to read it.",
                            attach: { note, name in PDFImport.add(source, to: note, ctx: ctx, name: name) })
        case "docx":
            guard let word = WordDoc.read(data) else { return nil }
            var body: [NoteBlock] = []
            for p in word.paragraphs where !p.text.isEmpty {
                switch p.style {
                case .title, .heading1: body.append(.init(kind: .heading, text: p.text))
                case .heading2: body.append(.init(kind: .heading2, text: p.text))
                case .heading3: body.append(.init(kind: .heading3, text: p.text))
                case .list: body.append(.init(kind: .bullet, text: p.text))
                case .plain: body.append(.init(kind: .text, text: p.text))
                }
            }
            if body.first?.kind == .heading, body.first?.text == word.title { body.removeFirst() }    // the title is the page's title
            let text = WordDoc.text(word.paragraphs)
            return Document(text: text, title: word.title, body: body,
                            emptyHint: "This document has no words to copy. Open it above to see it.",
                            attach: { note, name in attachFile(data, as: name + ".docx", text: text, to: note, ctx: ctx) })
        case "txt", "text", "md", "markdown":
            guard let raw = decodeText(data) else { return nil }
            let md = MarkdownImport.parse(raw, dir: "")
            let ext = source.pathExtension.isEmpty ? "txt" : source.pathExtension.lowercased()
            return Document(text: raw, title: ext.hasPrefix("m") ? md.title : nil, body: md.blocks,
                            emptyHint: "This file is empty.",
                            attach: { note, name in attachFile(data, as: name + "." + ext, text: raw, to: note, ctx: ctx) })
        case "rtf":
            guard let a = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                  documentAttributes: nil) else { return nil }
            let text = a.string
            let body = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                .map { NoteBlock(kind: .text, text: $0) }
            return Document(text: text, title: nil, body: body, emptyHint: "This document has no words to copy.",
                            attach: { note, name in attachFile(data, as: name + ".rtf", text: text, to: note, ctx: ctx) })
        case "vtt", "srt":
            guard let raw = decodeText(data) else { return nil }
            let ext = source.pathExtension.isEmpty ? "txt" : source.pathExtension.lowercased()
            let cues = captions(raw)
            // Captions without names: the words as paragraphs, without the timings.
            let words = cues.components(separatedBy: "\n").filter { !$0.contains("-->") && !$0.isEmpty }.joined(separator: "\n")
            let plain = paragraphs(words.replacingOccurrences(of: #"</?v[^>]*>"#, with: "", options: .regularExpression))
            return Document(text: cues, title: nil, body: plain.map { NoteBlock(kind: .text, text: $0) },
                            emptyHint: "These captions have no words.",
                            attach: { note, name in attachFile(data, as: name + "." + ext, text: words, to: note, ctx: ctx) })
        default:
            return nil
        }
    }

    /// The original file on the page, opened with Quick Look; its words make it searchable.
    private static func attachFile(_ data: Data, as fileName: String, text: String, to note: Note, ctx: ModelContext) {
        let a = NoteAttachment(noteId: note.id, data: data, kind: "file")
        a.recognizedText = fileName + "\n" + String(text.prefix(50_000))
        ctx.insert(a)
        var b = NoteBlock(kind: .code, text: fileName)
        b.lang = SpecialBlock.file
        b.refId = a.id.uuidString
        note.blocks.append(b)
    }

    private static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// A WebVTT or SRT caption file as transcript lines: without the header, notes, styles and cue numbers, with
    /// "00:00:01,000" written "00:00:01.000", and without inline styling ("<c>", "<00:00:01.000>").
    static func captions(_ raw: String) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: "\n")
        var out: [String] = []
        var skipping = false
        for (i, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { skipping = false; out.append(""); continue }
            if skipping { continue }
            if t.hasPrefix("WEBVTT") || t.hasPrefix("NOTE") || t.hasPrefix("STYLE") || t.hasPrefix("REGION") { skipping = true; continue }
            if t.contains("-->") {
                // Keep the start and end only: "00:00:01,000 --> 00:00:04,000 align:start" → "00:00:01.000 --> 00:00:04.000".
                let times = t.replacingOccurrences(of: ",", with: ".").split(separator: " ").filter { $0 == "-->" || $0.first?.isNumber == true }
                out.append(times.joined(separator: " "))
                continue
            }
            if i + 1 < lines.count, lines[i + 1].contains("-->") { continue }    // a cue number or id
            out.append(t.replacingOccurrences(of: #"</?c[^>]*>|<\d[^>]*>|</?[biu]>"#, with: "", options: .regularExpression))
        }
        return out.joined(separator: "\n")
    }

    /// A transcript becomes meeting notes (true); any other document a page with its text and the original (false).
    private static func documentNote(from source: URL, item: Item, ctx: ModelContext) async -> (Note, Bool)? {
        guard let doc = readDocument(source, ctx: ctx) else { return nil }
        let name = (doc.title?.isEmpty == false && isGeneric(item.name)) ? doc.title! : item.name
        let named = Item(file: item.file, name: name, date: item.date)
        let kind: String
        switch documentKind(source) ?? "" {
        case "pdf": kind = "PDF"
        case "docx": kind = "Word document"
        case "vtt", "srt": kind = "caption file"
        default: kind = "text file"
        }

        if let pieces = TranscriptParser.parse(doc.text) {
            let transcript = MeetingTranscribe.layout(pieces)
            let note = await meetingNote(transcript: transcript, item: named, seconds: pieces.last?.start ?? 0,
                                         origin: "From a transcript \(kind)", ctx: ctx)
            note.blocks.append(.init(kind: .heading3, text: "Original"))
            doc.attach(note, name)
            note.updatedAt = Date()
            try? ctx.save()
            return (note, true)
        }

        let note = Note(title: isGeneric(name) ? "\(kind) · \(item.date.formatted(date: .abbreviated, time: .omitted))" : name, blocks: [])
        ctx.insert(note)
        doc.attach(note, name)
        if doc.body.isEmpty {
            var hint = NoteBlock(kind: .callout, text: doc.emptyHint)
            hint.icon = "📄"
            note.blocks.append(hint)
        } else {
            let shown = doc.body.prefix(400)
            note.blocks += shown
            if doc.body.count > shown.count {
                var more = NoteBlock(kind: .callout, text: "The rest is in the original above, and all of it is searchable.")
                more.icon = "📄"
                note.blocks.append(more)
            }
        }
        note.updatedAt = Date()
        try? ctx.save()
        return (note, false)
    }

    /// A PDF's text comes one printed line at a time; join lines back into paragraphs.
    static func paragraphs(_ text: String) -> [String] {
        var out: [String] = []
        var para = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !para.isEmpty { out.append(para); para = "" }
                continue
            }
            if para.hasSuffix("-") { para.removeLast(); para += line }    // a word split across lines
            else { para += (para.isEmpty ? "" : " ") + line }
            if let end = line.last, ".?!:".contains(end), para.count > 200 { out.append(para); para = "" }
        }
        if !para.isEmpty { out.append(para) }
        return out
    }

    /// The sound of a recording as a file the transcribers can read: the file itself if it's plain audio,
    /// otherwise its audio track exported to m4a (videos from Zoom, Teams, screen recordings).
    private static func audioFile(from source: URL) async -> URL? {
        if (try? AVAudioFile(forReading: source)) != nil { return source }
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        do {
            try await session.export(to: out, as: .m4a)
            return out
        } catch {
            return nil
        }
    }
}
