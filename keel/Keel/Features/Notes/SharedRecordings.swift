import Foundation
import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Recordings shared to Keel become meeting notes

/// A recording shared to Keel (Voice Memos, a Zoom or Teams recording, a screen recording, Files) or imported from
/// Notes becomes a meeting note: transcript with who said what (worked out on this iPhone with Who's Speaking),
/// summary, action items, decisions and questions, in Notes › Meetings. The file waits in the App Group until
/// its note is saved, so a recording that couldn't be finished (Keel closed) is picked up again next time.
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

    /// A file picked in Notes → Import a recording: copied in and queued like a shared one.
    static func add(_ url: URL, ctx: ModelContext) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)
        guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else {
            UndoCenter.shared.notify("Couldn't open that recording")
            return
        }
        save(pending + [Item(file: dest.lastPathComponent, name: url.deletingPathExtension().lastPathComponent, date: Date())])
        Task { await importPending(ctx: ctx) }
    }

    /// Turns every waiting recording into a meeting note, one at a time.
    static func importPending(ctx: ModelContext) async {
        guard !running, let folder else { return }
        running = true
        defer { running = false }
        while let item = pending.first {
            let source = folder.appendingPathComponent(item.file)
            if FileManager.default.fileExists(atPath: source.path) {
                UndoCenter.shared.notify("Reading “\(item.name)”: who said what, summary and action items…")
                if let note = await makeNote(from: source, item: item, ctx: ctx) {
                    SharedArrivals.add(.init(id: note.id, kind: .note, title: note.title, detail: "Meeting notes from a recording", at: item.date))
                    UndoCenter.shared.notify("Meeting notes ready: “\(note.title)” in Notes › Meetings")
                    Haptics.success()
                } else {
                    UndoCenter.shared.notify("Couldn't hear any words in “\(item.name)”")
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
           let pieces = await MeetingTranscribe.onDeviceSpeakers(parts: [audio], vocabulary: []) {
            transcript = MeetingTranscribe.layout(pieces)
        }
        if transcript == nil {
            transcript = await MeetingTranscribe.fullPass(parts: [audio], vocabulary: [], topic: item.name)
        }
        guard let text = transcript?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

        let w = await MeetingAI.writeUp(text, context: "Recording: \(item.name)", myNotes: "")
        var blocks: [NoteBlock] = []
        var meta = [item.date.formatted(date: .abbreviated, time: .shortened)]
        if seconds >= 60 { meta.append("\(Int(seconds / 60)) min") }
        meta.append("From a shared recording")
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
        blocks += [.init(kind: .divider, text: ""), transcriptBlock]

        let generic = ["recording", "new recording", "audio", "video"].contains(item.name.lowercased()) || item.name.hasPrefix("New Recording")
        let title = generic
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
