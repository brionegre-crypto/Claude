import Foundation
import SwiftUI
import WhisperKit

/// OpenAI's Whisper, running entirely on this iPhone (WhisperKit, Core ML on the Neural Engine).
/// The model downloads once (a few hundred MB, from WhisperKit's public model library), then meetings are
/// transcribed with no network and no account: the audio never leaves the device.
@MainActor @Observable
final class WhisperLocal {
    static let shared = WhisperLocal()

    enum Size: String, CaseIterable, Identifiable {
        case recommended, small
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recommended: "Most accurate for this device"
            case .small: "Smaller and faster"
            }
        }
    }

    static let sizeKey = "whisperkit.size"
    private static let folderKey = "whisperkit.folder"
    private static let variantKey = "whisperkit.variant"

    private(set) var progress: Double?           // 0…1 while the model downloads
    private(set) var error: String?
    private(set) var working = false             // transcribing right now
    private var kit: WhisperKit?
    private var kitFolder: String?

    static var modelsBase: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WhisperKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var size: Size { Size(rawValue: UserDefaults.standard.string(forKey: Self.sizeKey) ?? "") ?? .recommended }

    /// The model on this device, if one has finished downloading.
    var installedFolder: String? {
        guard let f = UserDefaults.standard.string(forKey: Self.folderKey), FileManager.default.fileExists(atPath: f) else { return nil }
        return f
    }
    var installedVariant: String? { installedFolder == nil ? nil : UserDefaults.standard.string(forKey: Self.variantKey) }
    var isReady: Bool { installedFolder != nil }

    /// The model WhisperKit recommends for this exact device (bigger on newer iPhones and Macs).
    func variant(for size: Size) -> String {
        let support = WhisperKit.recommendedModels()
        guard size == .small else { return support.default }
        let english = VoiceLanguage.locale.language.languageCode?.identifier == "en"
        let smalls = support.supported.filter { $0.contains("small") }
        let pick = smalls.first { english ? $0.contains("small.en") : !$0.contains(".en") }
        return pick ?? smalls.first ?? support.default
    }

    /// Downloads the model once. Safe to call again: it's skipped while a download runs.
    func download() async {
        guard progress == nil else { return }
        let v = variant(for: size)
        progress = 0
        error = nil
        do {
            let url = try await WhisperKit.download(variant: v, downloadBase: Self.modelsBase, progressCallback: { p in
                let f = p.fractionCompleted
                Task { @MainActor in if WhisperLocal.shared.progress != nil { WhisperLocal.shared.progress = f } }
            })
            if let old = installedFolder, old != url.path { try? FileManager.default.removeItem(atPath: old) }
            UserDefaults.standard.set(url.path, forKey: Self.folderKey)
            UserDefaults.standard.set(v, forKey: Self.variantKey)
            kit = nil
        } catch {
            self.error = "Couldn't download Whisper: \(error.localizedDescription)"
        }
        progress = nil
    }

    func remove() {
        if let f = installedFolder { try? FileManager.default.removeItem(atPath: f) }
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        UserDefaults.standard.removeObject(forKey: Self.variantKey)
        kit = nil
        kitFolder = nil
    }

    /// Frees the model's memory (it's loaded only while a meeting is being read).
    func unload() { kit = nil; kitFolder = nil }

    struct NotInstalled: LocalizedError { var errorDescription: String? { "Download Whisper first (Settings → Calendar → Meeting Transcription)." } }

    /// Reads the recording(s) on device. Times are seconds from the start of the meeting.
    func transcribe(parts: [URL]) async throws -> [MeetingTranscribe.Piece] {
        guard let folder = installedFolder else { throw NotInstalled() }
        working = true
        defer { working = false }
        if kit == nil || kitFolder != folder {
            let config = WhisperKitConfig(model: installedVariant, modelFolder: folder,
                                          verbose: false, prewarm: false, load: true, download: false)
            kit = try await WhisperKit(config)
            kitFolder = folder
        }
        guard let kit else { return [] }
        let language = VoiceLanguage.locale.language.languageCode?.identifier
        let options = DecodingOptions(language: language, skipSpecialTokens: true, chunkingStrategy: .vad)
        // Streams long recordings in pieces, so an hour-long meeting doesn't need an hour of audio in memory.
        let input = AudioInputOptions(audioLoadingMode: .incremental)
        var pieces: [MeetingTranscribe.Piece] = []
        var offset = 0.0
        for url in parts {
            let results = try await kit.transcribe(audioPath: url.path, audioInputOptions: input, decodeOptions: options)
            for r in results {
                for s in r.segments {
                    let text = Self.clean(s.text)
                    if !text.isEmpty { pieces.append(.init(start: offset + Double(s.start), text: text)) }
                }
            }
            offset += MeetingTranscribe.duration(of: url)
        }
        pieces.sort { $0.start < $1.start }
        return pieces
    }

    /// Drops Whisper's control tokens ("<|en|>", "<|0.00|>") and its stock hallucinations on silence.
    nonisolated static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let junk = ["[BLANK_AUDIO]", "[Music]", "(music)", "[MUSIC]", "[silence]", "Thank you.", "Thanks for watching!"]
        if junk.contains(s) { return "" }
        return s
    }
}

/// Settings rows for on-device Whisper: download, progress, size, remove.
struct WhisperLocalRows: View {
    @State private var whisper = WhisperLocal.shared
    @AppStorage(WhisperLocal.sizeKey) private var sizeRaw = WhisperLocal.Size.recommended.rawValue

    var body: some View {
        if let p = whisper.progress {
            HStack {
                Label("Downloading Whisper…", systemImage: "arrow.down.circle")
                Spacer()
                Text(p.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: p)
        } else if let v = whisper.installedVariant {
            LabeledContent("Whisper on this iPhone", value: Self.pretty(v))
            Button("Remove Whisper model", systemImage: "trash", role: .destructive) { whisper.remove() }
        } else {
            Picker("Whisper model", selection: $sizeRaw) {
                ForEach(WhisperLocal.Size.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Button("Download Whisper", systemImage: "arrow.down.circle") { Task { await whisper.download() } }
        }
        if let e = whisper.error { Text(e).font(.caption).foregroundStyle(.red) }
    }

    /// "openai_whisper-large-v3-v20240930_626MB" → "large-v3 · 626 MB"
    static func pretty(_ variant: String) -> String {
        var s = variant.replacingOccurrences(of: "openai_whisper-", with: "").replacingOccurrences(of: "distil-whisper_", with: "distil ")
        var size = ""
        if let r = s.range(of: #"_(\d+)MB$"#, options: .regularExpression) {
            let mb = String(s[r].dropFirst().dropLast(2))
            size = " · \(mb) MB"
            s.removeSubrange(r)
        }
        s = s.replacingOccurrences(of: #"-v\d{8}"#, with: "", options: .regularExpression)
        return s + size
    }
}
