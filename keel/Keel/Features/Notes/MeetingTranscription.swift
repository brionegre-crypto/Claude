import Foundation
import AVFoundation
import Speech
import EventKit
import SwiftUI

/// How a meeting is turned into words, chosen in Settings → Calendar → Meetings.
/// Live words always come from this iPhone (Apple's SpeechAnalyzer). When you stop, Keel reads the whole recording
/// again with the engine picked here, which is where the accuracy comes from: the full audio, with context
/// (who's in the meeting, what it's about), in one pass.
enum MeetingEngine: String, CaseIterable, Identifiable {
    case auto, apple, whisperLocal, speakers, whisper, gpt4o
    var id: String { rawValue }
    static let key = "meeting.engine"

    var title: String {
        switch self {
        case .auto: "Best available"
        case .apple: "On this iPhone (Apple)"
        case .whisperLocal: "Whisper on this iPhone"
        case .speakers: "With speaker labels (OpenAI)"
        case .whisper: "Whisper (OpenAI)"
        case .gpt4o: "GPT-4o Transcribe (OpenAI)"
        }
    }

    static var chosen: MeetingEngine { MeetingEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .auto }

    /// What actually runs: the cloud engines need your own OpenAI key (Settings → AI); without one, or in Private
    /// mode, this device's own.
    @MainActor static var effective: MeetingEngine {
        let hasKey = !PrivateMode.isOn && DirectAI.key(for: .openai) != nil
        let whisper = WhisperLocal.shared
        switch chosen {
        case .auto: return hasKey ? .speakers : (whisper.isReady && whisper.hears(MeetingLanguage.whisperLanguage) ? .whisperLocal : .apple)
        case .speakers, .whisper, .gpt4o: return hasKey ? chosen : .apple
        case .whisperLocal: return .whisperLocal
        case .apple: return .apple
        }
    }
}

// MARK: - Room microphone

/// Gets the iPhone hearing the whole room, not just the person holding it.
enum RoomMic {
    static let boostKey = "meeting.boost"
    static var boostOn: Bool { UserDefaults.standard.object(forKey: boostKey) as? Bool ?? true }

    /// The built-in mic, pointing every way (omnidirectional), at full hardware gain. A headset, lapel or USB mic
    /// you plugged in is left alone: that's a choice.
    static func prefer(_ s: AVAudioSession) {
        let current = s.currentRoute.inputs.first?.portType
        guard current == nil || current == .builtInMic,
              let mic = s.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        try? s.setPreferredInput(mic)
        if let sources = mic.dataSources {
            let omni = sources.filter { $0.supportedPolarPatterns?.contains(.omnidirectional) == true }
            if let pick = omni.first(where: { $0.orientation == .bottom }) ?? omni.first {
                try? pick.setPreferredPolarPattern(.omnidirectional)
                try? mic.setPreferredDataSource(pick)
            }
        }
        if s.isInputGainSettable { try? s.setInputGain(1.0) }
    }
}

/// Automatic gain for voices across a room: quiet, distant speech is lifted (up to about +22 dB) toward a steady
/// level, loud moments are pulled back so nothing clips, and silence isn't pumped up into hiss.
/// Runs on the audio thread, in place, before the audio reaches the transcriber and the saved recording.
final class MicBoost: @unchecked Sendable {
    private var gain: Float = 1
    private let target: Float = 0.08          // about -22 dBFS: where speech recognisers are happiest
    private let maxGain: Float = 12           // +21.6 dB
    private let floor: Float = 0.0012         // below this it's room noise, not a voice

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let n = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        let stride = buffer.format.isInterleaved ? channels : 1
        let lanes = buffer.format.isInterleaved ? 1 : channels
        var sum: Float = 0, peak: Float = 0
        for c in 0..<lanes {
            let p = data[c]
            for i in 0..<(n * stride) { let v = p[i]; sum += v * v; peak = max(peak, abs(v)) }
        }
        let rms = (sum / Float(max(1, n * stride * lanes))).squareRoot()
        if rms > floor {
            let want = min(maxGain, max(1, target / rms))
            // Turn down quickly, turn up gently, so words don't pump.
            gain += (want - gain) * (want < gain ? 0.5 : 0.08)
        } else {
            gain += (1 - gain) * 0.02            // drift back toward unity in silence
        }
        var g = gain
        if peak * g > 0.95 { g = 0.95 / max(peak, 1e-6) }   // never clip this buffer
        guard abs(g - 1) > 0.01 else { return }
        for c in 0..<lanes {
            let p = data[c]
            for i in 0..<(n * stride) { p[i] *= g }
        }
    }
}

/// Converts the microphone's buffers to the analyzer's format and passes them on.
final class MeetingFeeder: @unchecked Sendable {
    private var converter: AVAudioConverter?
    private var from: AVAudioFormat?
    private let output: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation

    init(output: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        self.output = output
        self.continuation = continuation
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        if buffer.format == output { continuation.yield(AnalyzerInput(buffer: buffer)); return }
        if from != buffer.format { converter = AVAudioConverter(from: buffer.format, to: output); from = buffer.format }
        guard let converter else { return }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
        var given = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buffer
        }
        if err == nil, out.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() { continuation.finish() }
}

// MARK: - Reading the whole recording

enum MeetingTranscribe {
    /// One stretch of speech: when it started (seconds from the start of the meeting) and what was said.
    struct Piece { var start: Double; var text: String; var speaker: String? = nil }

    /// Names and words that help the transcriber spell things right: the people in the meeting, its title,
    /// and the vocabulary you taught Keel Voice.
    @MainActor
    static func vocabulary(event: EKEvent?) -> [String] {
        var words: [String] = []
        if let e = event {
            words += (e.attendees ?? []).compactMap(\.name).flatMap { name in [name] + name.split(separator: " ").map(String.init) }
            if let t = e.title { words.append(t) }
            if let org = e.organizer?.name { words.append(org) }
        }
        var seen = Set<String>()
        return words.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 1 && seen.insert($0.lowercased()).inserted }
    }

    static func duration(of url: URL) -> Double {
        guard let f = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(f.length) / max(1, f.fileFormat.sampleRate)
    }

    /// The whole meeting, read again from its recording(s) with the chosen engine. Nil if it couldn't be read.
    /// Falls back to Apple's on-device engine if the cloud one fails (no network, a bad key, a file too big).
    @MainActor
    static func fullPass(parts: [URL], vocabulary: [String], topic: String?) async -> String? {
        let engine = MeetingEngine.effective
        let local = WhisperLocal.shared
        // Who's Speaking on but its models aren't here yet: fetch them now for next time.
        if [.apple, .whisperLocal].contains(engine), local.speakersOn, !local.speakersReady, local.isReady || engine == .apple {
            Task { await local.downloadSpeakers() }
        }
        if engine == .whisperLocal {
            // Whisper on this iPhone. Not downloaded yet: fetch it now for next time, and use Apple's engine today.
            if local.isReady {
                let pieces = local.hears(MeetingLanguage.whisperLanguage)
                    ? try? await local.transcribe(parts: parts, language: MeetingLanguage.whisperLanguage) : nil
                local.unload()
                if let pieces, !pieces.isEmpty { return layout(pieces) }
            } else {
                Task { await local.download() }
            }
        } else if engine == .speakers, let key = DirectAI.key(for: .openai) {
            // Who said what: one pass over the whole meeting (pauses joined into one file, so a person keeps
            // the same label all the way through). If that can't run, plain Whisper, then this iPhone.
            if let pieces = try? await speakers(parts: parts, key: key), !pieces.isEmpty { return layout(pieces) }
            if let pieces = try? await openAI(parts: parts, key: key, model: "whisper-1", vocabulary: vocabulary, topic: topic), !pieces.isEmpty {
                return layout(pieces)
            }
        } else if engine != .apple, let key = DirectAI.key(for: .openai) {
            if let pieces = try? await openAI(parts: parts, key: key, model: engine == .gpt4o ? "gpt-4o-transcribe" : "whisper-1",
                                              vocabulary: vocabulary, topic: topic), !pieces.isEmpty {
                return layout(pieces)
            }
        }
        if let pieces = try? await apple(parts: parts, vocabulary: vocabulary, locale: MeetingLanguage.locale), !pieces.isEmpty { return layout(pieces) }
        return nil
    }

    /// "[mm:ss] words…" paragraphs, a new one at each pause or every half minute, like a meeting app's transcript.
    /// With speaker labels: "[mm:ss] Speaker 1: words…", a new paragraph each time someone else talks.
    static func layout(_ pieces: [Piece]) -> String {
        var out: [String] = []
        var para = ""
        var paraStart = 0.0
        var paraSpeaker: String?
        var lastStart = -100.0
        func flush() {
            guard !para.isEmpty else { return }
            out.append(stamp(paraStart) + (paraSpeaker.map { "\($0): " } ?? "") + para)
        }
        for p in pieces {
            let t = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            let turn = p.speaker != paraSpeaker
            let long = p.speaker == nil ? p.start - paraStart > 30 : p.start - paraStart > 90
            if para.isEmpty || turn || long || p.start - lastStart > 12 {
                flush()
                para = t; paraStart = p.start; paraSpeaker = p.speaker
            } else {
                para += " " + t
            }
            lastStart = p.start
        }
        flush()
        return out.joined(separator: "\n")
    }

    /// The labels in a transcript, in the order they first speak ("Speaker 1", "Speaker 2", or names you gave them).
    static func speakerLabels(in transcript: String) -> [String] {
        var seen: [String] = []
        for line in transcript.split(separator: "\n") {
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let rest = line[line.index(after: close)...].drop(while: { $0 == " " })
            guard let colon = rest.firstIndex(of: ":") else { continue }
            let name = String(rest[..<colon])
            guard !name.isEmpty, name.count <= 40, !name.contains("."), name.split(separator: " ").count <= 3,
                  let first = name.first, first.isLetter, !first.isLowercase else { continue }      // 田中 and علي have no capitals
            if !seen.contains(name) { seen.append(name) }
        }
        // Only a labelled transcript counts (a line that happens to have a colon early isn't a speaker).
        return seen.contains(where: { $0.hasPrefix("Speaker ") }) || seen.count >= 2 && transcript.contains(": ") ? seen : []
    }

    /// "Speaker 2" becomes "Priya" everywhere in the transcript.
    static func rename(_ from: String, to: String, in transcript: String) -> String {
        transcript.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return String(line) }
            let head = line[...close]
            let rest = line[line.index(after: close)...].drop(while: { $0 == " " })
            guard rest.hasPrefix(from + ":") else { return String(line) }
            let said = String(rest.dropFirst(from.count + 1))
            return String(head) + " " + to + ":" + said
        }.joined(separator: "\n")
    }

    static func stamp(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "[%02d:%02d] ", s / 60, s % 60)
    }

    // MARK: Apple SpeechAnalyzer (on device)

    @MainActor
    static func apple(parts: [URL], vocabulary: [String], locale wanted: Locale? = nil) async throws -> [Piece] {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted ?? VoiceLanguage.locale) else { return [] }
        let speakersOn = await WhisperLocal.shared.speakersOn
        let speakersReady = await WhisperLocal.shared.speakersReady
        let wantSpeakers = speakersOn && speakersReady
        var spans: [WhisperLocal.Span] = []
        var pieces: [Piece] = []
        var offset = 0.0
        for url in parts {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: wantSpeakers ? [.audioTimeRange] : [])
            if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await install.downloadAndInstall() }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = Array(vocabulary.prefix(100))
                try? await analyzer.setContext(context)
            }
            let base = offset
            async let collected: ([Piece], [WhisperLocal.Span]) = {
                var out: [Piece] = []
                var words: [WhisperLocal.Span] = []
                for try await r in transcriber.results where r.isFinal {
                    let start = r.range.start.seconds
                    out.append(Piece(start: base + (start.isFinite ? start : 0), text: String(r.text.characters)))
                    if wantSpeakers { words += wordSpans(r.text, base: base, fallback: r.range) }
                }
                return (out, words)
            }()
            let file = try AVAudioFile(forReading: url)
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
            let (got, words) = try await collected
            pieces += got
            spans += words
            offset += duration(of: url)
        }
        // Who said what, on this iPhone (the same speaker models as Whisper on this iPhone).
        if wantSpeakers, let labelled = await WhisperLocal.shared.speakerPieces(spans, parts: parts) { return labelled }
        return pieces
    }

    /// Apple's words with their times: each timed run is a word; spaces and punctuation ride along with the word before.
    /// If no run carries a time, the whole phrase is one span.
    private static func wordSpans(_ text: AttributedString, base: Double, fallback: CMTimeRange) -> [WhisperLocal.Span] {
        var spans: [WhisperLocal.Span] = []
        var leading = ""                                   // untimed text before the first word
        for run in text.runs {
            let piece = String(text[run.range].characters)
            if let r = run.audioTimeRange, r.start.seconds.isFinite, r.end.seconds.isFinite {
                spans.append(.init(start: base + r.start.seconds, end: base + r.end.seconds, text: leading + piece))
                leading = ""
            } else if !spans.isEmpty {
                spans[spans.count - 1].text += piece
            } else {
                leading += piece
            }
        }
        // Phrases follow each other without a space between them; give each phrase's first word one.
        if !spans.isEmpty, !(spans[0].text.first?.isWhitespace ?? true) { spans[0].text = " " + spans[0].text }
        if spans.isEmpty, fallback.start.seconds.isFinite, fallback.end.seconds.isFinite {
            spans.append(.init(start: base + fallback.start.seconds, end: base + fallback.end.seconds,
                               text: String(text.characters), whole: true))
        }
        return spans
    }

    // MARK: OpenAI Whisper / GPT-4o Transcribe (your own key; audio goes straight from this iPhone to OpenAI)

    // MARK: Speaker labels (OpenAI GPT-4o Transcribe with diarization)

    static func speakers(parts: [URL], key: String) async throws -> [Piece] {
        // One file for the whole meeting where possible, so labels stay the same across pauses.
        let files: [URL]
        var merged: URL?
        if parts.count > 1, let one = merge(parts) { files = [one]; merged = one } else { files = parts }
        defer { if let merged { try? FileManager.default.removeItem(at: merged) } }
        var pieces: [Piece] = []
        var offset = 0.0
        var names: [String: String] = [:]        // "A" (per file) → "Speaker 1" (whole meeting)
        for (i, url) in files.enumerated() {
            let data = try Data(contentsOf: url)
            guard data.count < 24_500_000 else { throw TooBig() }
            let got = try await uploadDiarized(data, name: url.lastPathComponent, key: key)
            for g in got {
                // Separate files can't be matched up, so later files get new numbers (rename merges them).
                let raw = "\(i)|\(g.speaker ?? "?")"
                if names[raw] == nil { names[raw] = "Speaker \(names.count + 1)" }
                pieces.append(Piece(start: offset + g.start, text: g.text, speaker: names[raw]))
            }
            offset += duration(of: url)
        }
        return pieces
    }

    /// Joins the pause-separated recordings into one file (same format only). Nil if they can't be joined.
    static func merge(_ parts: [URL]) -> URL? {
        guard let first = try? AVAudioFile(forReading: parts[0]) else { return nil }
        let format = first.processingFormat
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-merged-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 48_000]
        do {
            let out = try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            for part in parts {
                let f = try AVAudioFile(forReading: part)
                guard f.processingFormat == format else { try? FileManager.default.removeItem(at: url); return nil }
                guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else { return nil }
                while f.framePosition < f.length {
                    try f.read(into: buf)
                    if buf.frameLength == 0 { break }
                    try out.write(from: buf)
                }
            }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    private static func uploadDiarized(_ audio: Data, name: String, key: String) async throws -> [Piece] {
        try PrivateMode.allowSending()
        let boundary = "keel-\(UUID().uuidString)"
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 900
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (k, v) in [("model", "gpt-4o-transcribe-diarize"), ("response_format", "diarized_json"), ("chunking_strategy", "auto")] {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: audio/mp4\r\n\r\n")
        body.append(audio)
        add("\r\n--\(boundary)--\r\n")
        req.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw DirectAI.Failure.http(code, String(data: data, encoding: .utf8) ?? "") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let segs = obj["segments"] as? [[String: Any]] else { return [] }
        return segs.compactMap { s in
            guard let text = s["text"] as? String else { return nil }
            let start = (s["start"] as? NSNumber)?.doubleValue ?? 0
            return Piece(start: start, text: text, speaker: (s["speaker"] as? String) ?? "?")
        }
    }

    struct TooBig: LocalizedError { var errorDescription: String? { "This recording is too long to send in one piece." } }

    static func openAI(parts: [URL], key: String, model: String, vocabulary: [String], topic: String?) async throws -> [Piece] {
        var pieces: [Piece] = []
        var offset = 0.0
        // Whisper reads a short "prompt" as the text that came before: names spelled right there come out right.
        var prompt = "A meeting"
        if let topic, !topic.isEmpty { prompt += " about \(topic)" }
        if !vocabulary.isEmpty { prompt += " with " + vocabulary.prefix(30).joined(separator: ", ") }
        prompt += ". Transcribed with punctuation."
        for url in parts {
            let data = try Data(contentsOf: url)
            guard data.count < 24_500_000 else { throw TooBig() }
            let length = duration(of: url)
            let got = try await upload(data, name: url.lastPathComponent, key: key, model: model, prompt: prompt, length: length)
            if got.isEmpty { offset += length; continue }
            pieces += got.map { Piece(start: offset + $0.start, text: $0.text) }
            offset += length
        }
        return pieces
    }

    private static func upload(_ audio: Data, name: String, key: String, model: String, prompt: String, length: Double) async throws -> [Piece] {
        try PrivateMode.allowSending()
        let boundary = "keel-\(UUID().uuidString)"
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let segments = model == "whisper-1"
        var fields: [(String, String)] = [("model", model), ("prompt", prompt),
                                          ("response_format", segments ? "verbose_json" : "json")]
        if segments { fields.append(("timestamp_granularities[]", "segment")) }
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (k, v) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: audio/mp4\r\n\r\n")
        body.append(audio)
        add("\r\n--\(boundary)--\r\n")
        req.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw DirectAI.Failure.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        if let segs = obj["segments"] as? [[String: Any]], !segs.isEmpty {
            return segs.compactMap { s in
                guard let text = s["text"] as? String else { return nil }
                let start = (s["start"] as? Double) ?? (s["start"] as? NSNumber)?.doubleValue ?? 0
                return Piece(start: start, text: text)
            }
        }
        // GPT-4o Transcribe gives one block of text: split it into sentences, spread across the recording.
        guard let text = obj["text"] as? String, !text.isEmpty else { return [] }
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s { sentences.append(s) }
        }
        if sentences.isEmpty { sentences = [text] }
        // No timings come back, so each sentence's time is estimated from how far into the text it is.
        let total = Double(max(1, text.count))
        var before = 0
        var out: [Piece] = []
        for s in sentences {
            out.append(Piece(start: length * Double(before) / total, text: s))
            before += s.count
        }
        return out
    }
}

// MARK: - Settings

/// Settings → Calendar → Meetings: how meetings are transcribed.
struct MeetingTranscriptionSettings: View {
    @AppStorage(MeetingEngine.key) private var engineRaw = MeetingEngine.auto.rawValue
    @AppStorage(RoomMic.boostKey) private var boost = true

    var body: some View {
        Section {
            Picker("Transcription", selection: $engineRaw) {
                ForEach(MeetingEngine.allCases) { Text($0.title).tag($0.rawValue) }
            }
            if engineRaw == MeetingEngine.whisperLocal.rawValue || engineRaw == MeetingEngine.auto.rawValue {
                WhisperLocalRows()
            }
            if [MeetingEngine.whisperLocal, .apple, .auto].map(\.rawValue).contains(engineRaw) {
                SpeakerRows()
            }
            Toggle("Room Mic Boost", isOn: $boost)
        } header: { Text("Meeting Transcription") } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let hasKey = !PrivateMode.isOn && DirectAI.key(for: .openai) != nil
        var s = "Live words come from this iPhone as people talk. When you stop, Keel reads the whole recording again for the final transcript, using the names of the people in the meeting."
        if hasKey {
            s += " With speaker labels, the transcript shows who said what (Speaker 1, Speaker 2…); tap a speaker above the transcript to name them. OpenAI engines send the audio straight from this iPhone to OpenAI with your own key."
        } else if PrivateMode.isOn {
            s += " Private mode is on, so recordings are only read on this device, whichever engine is picked."
        } else {
            s += " Add an OpenAI key in Settings → AI to use OpenAI's Whisper in the cloud; until then Keel uses this iPhone's own engines."
        }
        s += " Whisper on this iPhone is OpenAI's open-source Whisper running on the Neural Engine: download the model once (Wi-Fi recommended), then no network, no key, and the audio never leaves the device. Who's Speaking labels who said what (Speaker 1, Speaker 2…) for Whisper on this iPhone and Apple's engine, on this iPhone too: live as you record, then checked over the whole meeting when you stop. Voice notes of a conversation get them too. Tap a speaker above the transcript to name them."
        s += " Room Mic Boost points the mic every way and lifts quiet, distant voices so the whole table is heard."
        return s
    }
}

// MARK: - Naming speakers

/// "Speaker 1 · Speaker 2 · Me" chips: tap one to say who it is (someone from the meeting, Me, or a typed name),
/// or that it's the same person as another label. Used while a meeting is open and in its saved note.
struct SpeakerChipRow: View {
    let labels: [String]
    var names: [String] = []
    let rename: (String, String) -> Void
    @State private var renaming: String?
    @State private var renameText = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Image(systemName: "person.2.wave.2").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                ForEach(labels, id: \.self) { label in
                    Menu {
                        Section("Who is \(label)?") {
                            ForEach(names.filter { !labels.contains($0) }, id: \.self) { n in
                                Button(n) { rename(label, n) }
                            }
                            if !labels.contains("Me") { Button("Me", systemImage: "person.fill") { rename(label, "Me") } }
                            Button("Type a name…", systemImage: "pencil") { renaming = label; renameText = "" }
                        }
                        if labels.count > 1 {
                            Section("Same person as") {
                                ForEach(labels.filter { $0 != label }, id: \.self) { other in
                                    Button(other) { rename(label, other) }
                                }
                            }
                        }
                    } label: {
                        Label(label, systemImage: label.hasPrefix("Speaker ") ? "person.crop.circle.badge.questionmark" : "person.crop.circle.fill")
                            .font(DS.Font.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(DS.Palette.accent.opacity(label.hasPrefix("Speaker ") ? 0.08 : 0.16), in: Capsule())
                    }
                    .accessibilityLabel("\(label). Tap to name this speaker")
                }
            }
        }
        .alert("Name \(renaming ?? "")", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let r = renaming, !name.isEmpty { rename(r, name) }
                renaming = nil
            }
        }
    }
}

extension MeetingTranscribe {
    /// A recording read again on this iPhone only (never uploaded, whatever the meeting engine), with who said what.
    /// Whisper on this iPhone when that's your engine and it's downloaded, otherwise Apple's engine.
    /// Nil when Who's Speaking is off, its models aren't here, or only one voice was heard.
    @MainActor
    static func onDeviceSpeakers(parts: [URL], vocabulary: [String], locale wanted: Locale? = nil) async -> [Piece]? {
        let locale = wanted ?? VoiceLanguage.locale
        let local = WhisperLocal.shared
        guard local.speakersOn, local.speakersReady else { return nil }
        let pieces: [Piece]?
        if MeetingEngine.effective == .whisperLocal, local.isReady, local.hears(locale.language.languageCode?.identifier) {
            pieces = try? await local.transcribe(parts: parts, language: locale.language.languageCode?.identifier)
            local.unload()
        } else {
            pieces = try? await apple(parts: parts, vocabulary: vocabulary, locale: locale)
        }
        guard let pieces, Set(pieces.compactMap(\.speaker)).count > 1 else { return nil }
        return pieces
    }

    /// Every speaker label in a note: its lines and the inside of its toggles (where a meeting's transcript lives).
    static func speakerLabels(inNote blocks: [NoteBlock]) -> [String] {
        let text = blocks.flatMap { [$0.text] + ($0.body.map { [$0] } ?? []) }.joined(separator: "\n")
        return speakerLabels(in: text)
    }

    /// Names a speaker across a whole note. Transcript lines change their label; a "Speaker 2" mentioned anywhere
    /// else (the summary, "Speaker 2 will send the deck") becomes the name too. A label that's already a name only
    /// changes where it labels a line, so the same word elsewhere is left alone.
    static func renameSpeaker(_ from: String, to raw: String, in blocks: inout [NoteBlock]) {
        let to = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ":", with: "")
        guard !to.isEmpty, to != from else { return }
        let generic = from.range(of: #"^Speaker \d+$"#, options: .regularExpression) != nil
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: from) + "\\b"
        let template = NSRegularExpression.escapedTemplate(for: to)
        func fix(_ s: String) -> String {
            let labelled = rename(from, to: to, in: s)
            guard generic else { return labelled }
            return labelled.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        for i in blocks.indices {
            blocks[i].text = fix(blocks[i].text)
            if let b = blocks[i].body { blocks[i].body = fix(b) }
        }
    }
}
