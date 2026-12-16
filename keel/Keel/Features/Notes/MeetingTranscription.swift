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
    case auto, apple, whisper, gpt4o
    var id: String { rawValue }
    static let key = "meeting.engine"

    var title: String {
        switch self {
        case .auto: "Best available"
        case .apple: "On this iPhone (Apple)"
        case .whisper: "Whisper (OpenAI)"
        case .gpt4o: "GPT-4o Transcribe (OpenAI)"
        }
    }

    static var chosen: MeetingEngine { MeetingEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .auto }

    /// What actually runs: the cloud engines need your own OpenAI key (Settings → AI); without one, Apple's.
    static var effective: MeetingEngine {
        let hasKey = DirectAI.key(for: .openai) != nil
        switch chosen {
        case .auto: return hasKey ? .whisper : .apple
        case .whisper, .gpt4o: return hasKey ? chosen : .apple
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
    struct Piece { var start: Double; var text: String }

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
        if engine != .apple, let key = DirectAI.key(for: .openai) {
            if let pieces = try? await openAI(parts: parts, key: key, model: engine == .gpt4o ? "gpt-4o-transcribe" : "whisper-1",
                                              vocabulary: vocabulary, topic: topic), !pieces.isEmpty {
                return layout(pieces)
            }
        }
        if let pieces = try? await apple(parts: parts, vocabulary: vocabulary), !pieces.isEmpty { return layout(pieces) }
        return nil
    }

    /// "[mm:ss] words…" paragraphs, a new one at each pause or every half minute, like a meeting app's transcript.
    static func layout(_ pieces: [Piece]) -> String {
        var out: [String] = []
        var para = ""
        var paraStart = 0.0
        var lastStart = -100.0
        for p in pieces {
            let t = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if para.isEmpty || p.start - paraStart > 30 || p.start - lastStart > 12 {
                if !para.isEmpty { out.append(stamp(paraStart) + para) }
                para = t; paraStart = p.start
            } else {
                para += " " + t
            }
            lastStart = p.start
        }
        if !para.isEmpty { out.append(stamp(paraStart) + para) }
        return out.joined(separator: "\n")
    }

    static func stamp(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "[%02d:%02d] ", s / 60, s % 60)
    }

    // MARK: Apple SpeechAnalyzer (on device)

    @MainActor
    static func apple(parts: [URL], vocabulary: [String]) async throws -> [Piece] {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: VoiceLanguage.locale) else { return [] }
        var pieces: [Piece] = []
        var offset = 0.0
        for url in parts {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
            if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await install.downloadAndInstall() }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = Array(vocabulary.prefix(100))
                try? await analyzer.setContext(context)
            }
            let base = offset
            async let collected: [Piece] = {
                var out: [Piece] = []
                for try await r in transcriber.results where r.isFinal {
                    let start = r.range.start.seconds
                    out.append(Piece(start: base + (start.isFinite ? start : 0), text: String(r.text.characters)))
                }
                return out
            }()
            let file = try AVAudioFile(forReading: url)
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
            pieces += try await collected
            offset += duration(of: url)
        }
        return pieces
    }

    // MARK: OpenAI Whisper / GPT-4o Transcribe (your own key; audio goes straight from this iPhone to OpenAI)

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
            Toggle("Room Mic Boost", isOn: $boost)
        } header: { Text("Meeting Transcription") } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let hasKey = DirectAI.key(for: .openai) != nil
        var s = "Live words come from this iPhone as people talk. When you stop, Keel reads the whole recording again for the final transcript, using the names of the people in the meeting."
        if hasKey {
            s += " Whisper and GPT-4o Transcribe send the audio straight from this iPhone to OpenAI with your own key."
        } else {
            s += " Add an OpenAI key in Settings → AI to use OpenAI's Whisper; until then Keel uses Apple's on-device engine."
        }
        s += " Room Mic Boost points the mic every way and lifts quiet, distant voices so the whole table is heard."
        return s
    }
}
