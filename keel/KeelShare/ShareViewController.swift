import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// Safari (or any app) → Share → Keel. Saves the link into the App Group; Keel imports it next time it opens.
/// Recordings (Voice Memos, Zoom, Teams, screen recordings), PDFs and Word documents are copied there too: recordings
/// and transcripts become meeting notes, other documents a page with the original attached.
final class ShareViewController: UIViewController {
    private struct Shared: Codable { var url: String; var title: String?; var date: Date }
    private struct SharedRecording: Codable { var file: String; var name: String; var date: Date }
    private static let documents: [UTType] = [UTType.pdf, .rtf]
        + ["org.openxmlformats.wordprocessingml.document", "net.daringfireball.markdown"].compactMap { UTType($0) }
        + ["md", "vtt", "srt"].compactMap { UTType(filenameExtension: $0) }
    /// Files Keel reads as documents (transcripts become meeting notes), whatever type the sending app declared.
    private static let documentExtensions: Set<String> = ["pdf", "docx", "txt", "text", "md", "markdown", "rtf", "vtt", "srt"]
    private static let queued: [UTType] = documents + [.audio, .movie, .audiovisualContent]

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: SavedConfirmation())
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await save() }
    }

    private struct SharedNote: Codable { var text: String; var images: [String]; var date: Date }

    /// Links go to Read Later; text (from Notes, Messages, anywhere) and images become a Keel note.
    private func save() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var url: String?
        var texts: [String] = []
        var images: [UIImage] = []
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.briangreenejr.keel") else { return finish() }
        var recordings = 0
        for item in items {
            if let t = item.attributedContentText?.string, !t.isEmpty { texts.append(t) }
            for provider in item.attachments ?? [] {
                if let type = Self.queued.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
                    if await saveRecording(provider, type: type, in: dir) { recordings += 1 }
                } else if let ext = provider.suggestedName.map({ ($0 as NSString).pathExtension.lowercased() }),
                          Self.documentExtensions.contains(ext), provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                    if await saveRecording(provider, type: .data, in: dir) { recordings += 1 }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let u = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !u.isFileURL {
                    url = u.absoluteString
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier)
                    if let img = loaded as? UIImage { images.append(img) }
                    else if let u = loaded as? URL, let d = try? Data(contentsOf: u), let img = UIImage(data: d) { images.append(img) }
                    else if let d = loaded as? Data, let img = UIImage(data: d) { images.append(img) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier)
                    if let t = loaded as? String {
                        if t.lowercased().hasPrefix("http"), !t.contains(" ") { url = t } else { texts.append(t) }
                    } else if let u = loaded as? URL, u.isFileURL {
                        // A text file (Files, Otter, Zoom): Keel reads it; a transcript becomes meeting notes.
                        if await saveRecording(provider, type: .plainText, in: dir) { recordings += 1 }
                    } else if let d = loaded as? Data, let t = String(data: d, encoding: .utf8) {
                        texts.append(t)
                    }
                }
            }
        }
        if recordings > 0, url == nil, images.isEmpty {
            try? await Task.sleep(for: .milliseconds(700))
            return finish()
        }

        if let url, texts.isEmpty || texts.allSatisfy({ $0.contains(url) || $0.count < 200 }), images.isEmpty {
            let file = dir.appendingPathComponent("shared-links.json")
            var queue = (try? JSONDecoder().decode([Shared].self, from: Data(contentsOf: file))) ?? []
            queue.append(Shared(url: url, title: texts.first, date: Date()))
            try? JSONEncoder().encode(queue).write(to: file, options: .atomic)
        } else {
            let imageDir = dir.appendingPathComponent("shared-images", isDirectory: true)
            try? FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
            var names: [String] = []
            for img in images {
                let name = UUID().uuidString + ".jpg"
                if let data = img.jpegData(compressionQuality: 0.8), (try? data.write(to: imageDir.appendingPathComponent(name))) != nil {
                    names.append(name)
                }
            }
            var text = texts.joined(separator: "\n\n")
            if let url { text += (text.isEmpty ? "" : "\n") + url }
            let file = dir.appendingPathComponent("shared-notes.json")
            var queue = (try? JSONDecoder().decode([SharedNote].self, from: Data(contentsOf: file))) ?? []
            queue.append(SharedNote(text: text, images: names, date: Date()))
            try? JSONEncoder().encode(queue).write(to: file, options: .atomic)
        }
        try? await Task.sleep(for: .milliseconds(700))
        finish()
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Copies the recording into the App Group (the system's copy disappears when this sheet closes) and queues it.
    private func saveRecording(_ provider: NSItemProvider, type: UTType, in dir: URL) async -> Bool {
        let folder = dir.appendingPathComponent("shared-recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = provider.suggestedName ?? (type.conforms(to: .audiovisualContent) ? "Recording" : "Document")
        let saved: URL? = await withCheckedContinuation { c in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { c.resume(returning: nil); return }
                let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? (type == .data ? "txt" : "m4a")) : url.pathExtension
                let dest = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                c.resume(returning: (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : nil)
            }
        }
        guard let saved else { return false }
        let file = dir.appendingPathComponent("shared-recordings.json")
        var queue = (try? JSONDecoder().decode([SharedRecording].self, from: Data(contentsOf: file))) ?? []
        queue.append(SharedRecording(file: saved.lastPathComponent, name: name, date: Date()))
        try? JSONEncoder().encode(queue).write(to: file, options: .atomic)
        return true
    }
}

private struct SavedConfirmation: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text("Saved to Keel").font(.headline)
            Text("Links go to Read Later; recordings and transcripts become meeting notes; everything else goes to Notes.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(28)
        .background(.regularMaterial, in: .rect(cornerRadius: 22))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
