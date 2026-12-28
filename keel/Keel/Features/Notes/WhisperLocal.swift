import Foundation
import SwiftUI
import WhisperKit
import SpeakerKit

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
    /// "Who's Speaking": label who said what, on device (SpeakerKit). On unless turned off.
    static let speakersKey = "whisperkit.speakers"
    private static let speakersReadyKey = "speakerkit.ready"

    private(set) var progress: Double?           // 0…1 while the model downloads
    private(set) var error: String?
    private(set) var working = false             // transcribing right now
    private var kit: WhisperKit?
    private var kitFolder: String?
    private(set) var speakerDownloading = false
    private(set) var speakerError: String?

    var speakersOn: Bool { UserDefaults.standard.object(forKey: Self.speakersKey) as? Bool ?? true }
    var speakersReady: Bool { UserDefaults.standard.bool(forKey: Self.speakersReadyKey) }

    nonisolated static var modelsBase: URL {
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
    /// Some models only know English. Asked for anything else, they write English-sounding nonsense.
    var englishOnly: Bool { installedVariant.map { $0.contains(".en") || $0.contains("distil") } ?? false }
    func hears(_ language: String?) -> Bool { !englishOnly || language == "en" }

    /// The model WhisperKit recommends for this exact device (bigger on newer iPhones and Macs).
    func variant(for size: Size) -> String {
        let support = WhisperKit.recommendedModels()
        guard size == .small else { return support.default }
        let english = VoiceLanguage.locale.language.languageCode?.identifier == "en" && MeetingLanguage.whisperLanguage == "en"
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
        if isReady, speakersOn, !speakersReady { await downloadSpeakers() }
    }

    /// The speaker models (pyannote, Core ML). Small, downloaded once next to Whisper.
    func downloadSpeakers() async {
        guard !speakerDownloading else { return }
        speakerDownloading = true
        speakerError = nil
        do {
            let kit = try await SpeakerKit(Self.speakerConfig(load: false))
            await kit.unloadModels()
            UserDefaults.standard.set(true, forKey: Self.speakersReadyKey)
        } catch {
            speakerError = "Couldn't download the speaker models: \(error.localizedDescription)"
        }
        speakerDownloading = false
    }

    func removeSpeakers() {
        let dir = Self.modelsBase.appendingPathComponent("models/argmaxinc/speakerkit-coreml", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: Self.speakersReadyKey)
    }

    /// Once the models are on disk SpeakerKit checks them offline, so this works with no network.
    private nonisolated static func speakerConfig(load: Bool) -> PyannoteConfig {
        PyannoteConfig(downloadBase: modelsBase.path, download: true, load: load, verbose: false)
    }

    func remove() {
        if let f = installedFolder { try? FileManager.default.removeItem(atPath: f) }      // speaker models stay: Apple's engine uses them too
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        UserDefaults.standard.removeObject(forKey: Self.variantKey)
        kit = nil
        kitFolder = nil
    }

    /// Frees the model's memory (it's loaded only while a meeting is being read).
    func unload() { kit = nil; kitFolder = nil }

    struct NotInstalled: LocalizedError { var errorDescription: String? { "Download Whisper first (Settings → Calendar → Meeting Transcription)." } }

    /// Reads the recording(s) on device. Times are seconds from the start of the meeting.
    /// With Who's Speaking on, each piece also says who spoke ("Speaker 1"…), worked out on device too.
    /// `language` nil: worked out from the audio, again for each stretch, so people can switch languages.
    func transcribe(parts: [URL], language: String?) async throws -> [MeetingTranscribe.Piece] {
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
        let durations = parts.map { MeetingTranscribe.duration(of: $0) }
        // Speakers need the whole meeting in memory (16 kHz, ~230 MB an hour), so very long ones skip them.
        let labelSpeakers = speakersOn && speakersReady && durations.reduce(0, +) < 3 * 3600
        let options = DecodingOptions(language: language, detectLanguage: language == nil, skipSpecialTokens: true,
                                      wordTimestamps: labelSpeakers, chunkingStrategy: .vad)
        // Streams long recordings in pieces, so an hour-long meeting doesn't need an hour of audio in memory.
        let input = AudioInputOptions(audioLoadingMode: .incremental)
        var spans: [Span] = []
        var offset = 0.0
        for (i, url) in parts.enumerated() {
            let results = try await kit.transcribe(audioPath: url.path, audioInputOptions: input, decodeOptions: options)
            for r in results {
                for seg in r.segments {
                    let words = (seg.words ?? []).map {
                        Span(start: offset + Double($0.start), end: offset + Double($0.end), text: $0.word)
                    }
                    if labelSpeakers, !words.isEmpty {
                        spans += words
                    } else {
                        spans.append(Span(start: offset + Double(seg.start), end: offset + Double(seg.end), text: seg.text, whole: true))
                    }
                }
            }
            offset += durations[i]
        }
        spans.sort { $0.start < $1.start }
        if labelSpeakers {
            self.kit = nil; kitFolder = nil      // free Whisper before the speaker models load
            if let labelled = await speakerPieces(spans, parts: parts) { return labelled }
        }
        return Self.plain(spans)
    }

    /// Who said what, on device, for any engine that knows when each word was said (Whisper, Apple's).
    /// Nil when it's off, the models aren't here, the meeting is very long, or only one voice was heard.
    func speakerPieces(_ spans: [Span], parts: [URL]) async -> [MeetingTranscribe.Piece]? {
        guard speakersOn, speakersReady, !spans.isEmpty else { return nil }
        let durations = parts.map { MeetingTranscribe.duration(of: $0) }
        guard durations.reduce(0, +) < 3 * 3600 else { return nil }
        guard let turns = try? await Self.speakerTurns(parts: parts, durations: durations),
              Set(turns.map(\.speaker)).count > 1 else { return nil }
        return Self.label(spans, turns: turns)
    }

    /// A word (or, without word times, a whole Whisper segment) with its time in the meeting.
    struct Span { var start: Double; var end: Double; var text: String; var whole = false }
    struct Turn { var start: Double; var end: Double; var speaker: Int }

    /// Who talked when, over the whole meeting at once, so a person keeps one label through pauses.
    private nonisolated static func speakerTurns(parts: [URL], durations: [Double]) async throws -> [Turn] {
        let rate = Double(WhisperKit.sampleRate)
        var audio: [Float] = []
        for (i, url) in parts.enumerated() {
            var samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: url.path)
            let want = Int(durations[i] * rate)    // keep each part exactly as long as the transcript thinks
            if samples.count > want { samples.removeLast(samples.count - want) }
            else if samples.count < want { samples += [Float](repeating: 0, count: want - samples.count) }
            audio += samples
        }
        guard audio.count > Int(rate * 5) else { return [] }
        let kit = try await SpeakerKit(speakerConfig(load: true))
        let result = try await kit.diarize(audioArray: audio, options: SpeakerSplit.current.options)
        await kit.unloadModels()
        return result.segments.compactMap { seg in
            seg.speaker.speakerId.map { Turn(start: Double(seg.startTime), end: Double(seg.endTime), speaker: $0) }
        }
    }

    /// Gives each word to whoever was talking over most of it, then joins runs of one speaker into pieces.
    /// Speakers are numbered in the order they first talk: "Speaker 1", "Speaker 2"…
    nonisolated static func label(_ spans: [Span], turns: [Turn]) -> [MeetingTranscribe.Piece] {
        var names: [Int: String] = [:]
        var pieces: [MeetingTranscribe.Piece] = []
        var current: Int?
        var text = ""
        var start = 0.0
        func flush() {
            let t = clean(text)
            if !t.isEmpty, let c = current {
                if names[c] == nil { names[c] = "Speaker \(names.count + 1)" }
                pieces.append(.init(start: start, text: t, speaker: names[c]))
            }
            text = ""
        }
        for s in spans {
            let who = speaker(at: s, turns: turns) ?? current
                ?? turns.min { abs($0.start - s.start) < abs($1.start - s.start) }?.speaker
            if who != current || text.isEmpty {
                flush()
                current = who
                start = s.start
            }
            text += s.whole ? " " + s.text : s.text      // Whisper's words carry their own leading space
        }
        flush()
        return pieces
    }

    private nonisolated static func speaker(at s: Span, turns: [Turn]) -> Int? {
        var best: (Int, Double)?
        for t in turns where t.end > s.start && t.start < s.end {
            let overlap = min(t.end, s.end) - max(t.start, s.start)
            if overlap > (best?.1 ?? 0) { best = (t.speaker, overlap) }
        }
        if let best { return best.0 }
        // Between turns (a breath, a gap): whoever is nearest, within a second.
        let mid = (s.start + s.end) / 2
        let near = turns.min { abs(($0.start + $0.end) / 2 - mid) < abs(($1.start + $1.end) / 2 - mid) }
        if let near, min(abs(near.start - mid), abs(near.end - mid)) < 1 { return near.speaker }
        return nil
    }

    /// No speakers: one piece per Whisper segment (or per sentence-ish run of words).
    nonisolated static func plain(_ spans: [Span]) -> [MeetingTranscribe.Piece] {
        guard spans.contains(where: { !$0.whole }) else {
            return spans.compactMap { s in
                let t = clean(s.text)
                return t.isEmpty ? nil : .init(start: s.start, text: t)
            }
        }
        var pieces: [MeetingTranscribe.Piece] = []
        var text = ""
        var start = 0.0
        var last = -10.0
        for s in spans {
            if text.isEmpty || s.start - last > 1.5 {
                let t = clean(text)
                if !t.isEmpty { pieces.append(.init(start: start, text: t)) }
                text = ""
                start = s.start
            }
            text += s.whole ? " " + s.text : s.text
            last = s.end
        }
        let t = clean(text)
        if !t.isEmpty { pieces.append(.init(start: start, text: t)) }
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

/// How readily Who's Speaking tells voices apart. "Fewer" merges voices that sound alike (one person isn't split
/// when they move or change tone); "More" separates similar voices (two people who sound alike aren't merged).
enum SpeakerSplit: String, CaseIterable, Identifiable {
    case fewer, balanced, more
    static let key = "whisperkit.speakers.split"
    var id: String { rawValue }

    static var current: SpeakerSplit { SpeakerSplit(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .balanced }

    var title: String {
        switch self {
        case .fewer: "Fewer speakers"
        case .balanced: "Balanced"
        case .more: "More speakers"
        }
    }

    var help: String {
        switch self {
        case .fewer: "Voices that sound alike count as one person. Pick this if one person keeps getting split in two."
        case .balanced: "Keel's best guess for most rooms."
        case .more: "Similar voices are kept apart. Pick this if two people keep getting merged into one."
        }
    }

    /// Whole-meeting grouping: voices closer than this are one person (SpeakerKit's own default is 0.6).
    var clusterThreshold: Float {
        switch self { case .fewer: 0.72; case .balanced: 0.6; case .more: 0.5 }
    }
    /// Live: how close a new window's voice must be to someone already heard to be them.
    var liveMatch: Float {
        switch self { case .fewer: 0.65; case .balanced: 0.55; case .more: 0.45 }
    }
    /// Live: how long someone new must talk before they get their own label.
    var newSpeakerSeconds: Double {
        switch self { case .fewer: 2.5; case .balanced: 1.5; case .more: 1.0 }
    }

    var options: PyannoteDiarizationOptions { PyannoteDiarizationOptions(clusterDistanceThreshold: clusterThreshold) }
}

/// Settings rows for "Who's Speaking": on-device speaker labels for Whisper on this iPhone and Apple's engine.
struct SpeakerRows: View {
    @State private var whisper = WhisperLocal.shared
    @AppStorage(WhisperLocal.speakersKey) private var speakers = true
    @AppStorage(SpeakerSplit.key) private var splitRaw = SpeakerSplit.balanced.rawValue

    var body: some View {
        Toggle("Who's Speaking", isOn: $speakers)
        if speakers {
            Picker("Split speakers", selection: $splitRaw) {
                ForEach(SpeakerSplit.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Text((SpeakerSplit(rawValue: splitRaw) ?? .balanced).help)
                .font(.caption).foregroundStyle(.secondary)
            if whisper.speakerDownloading {
                HStack {
                    Label("Downloading speaker models…", systemImage: "arrow.down.circle")
                    Spacer()
                    ProgressView()
                }
            } else if whisper.speakersReady {
                Button("Remove speaker models", systemImage: "trash", role: .destructive) { whisper.removeSpeakers() }
            } else {
                Button("Download speaker models", systemImage: "person.2.wave.2") { Task { await whisper.downloadSpeakers() } }
            }
            if let e = whisper.speakerError { Text(e).font(.caption).foregroundStyle(.red) }
        }
    }
}
