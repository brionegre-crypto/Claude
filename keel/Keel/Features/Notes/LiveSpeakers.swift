import Foundation
import AVFoundation
import SpeakerKit

/// Who's speaking, live, while a meeting records (Who's Speaking on, speaker models downloaded).
///
/// The audio thread drops a 16 kHz copy of the mic into a rolling 30-second window. Every ~15 seconds the
/// recorder asks SpeakerKit who talked in that window, all on this iPhone. Each window's voices are matched
/// to the people already heard, first by the stretch the windows share (the same voice at the same moment is
/// the same person), then by how alike the voices sound, so "Speaker 2" stays Speaker 2 all meeting, across
/// pauses too. When you stop, the whole recording is read again and its labels replace these.
final class LiveSpeakers: @unchecked Sendable {
    struct Turn { var start: Double; var end: Double; var speaker: Int }

    static let rate = 16_000.0
    static let window = 30.0                 // seconds looked at each time
    static let every = 15.0                  // how often (windows overlap by half)
    private static let keep = 45.0           // audio kept in memory

    private let lock = NSLock()
    private let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: LiveSpeakers.rate, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var from: AVAudioFormat?
    private var samples: [Float] = []
    private var dropped = 0                   // samples of this stretch already let go of
    private var received = 0                  // samples of this stretch so far

    // Matching state. Only the recorder's speaker loop touches these, one window at a time.
    private var centroids: [Int: [Float]] = [:]      // kept across pauses: the same people come back
    private var weights: [Int: Float] = [:]
    private var turns: [Turn] = []                   // this stretch, in its own seconds
    private var next = 0

    // MARK: Audio (audio thread)

    /// A new stretch of recording (start or resume): its clock starts at zero, like the live transcriber's.
    func beginStretch() {
        lock.withLock { samples = []; dropped = 0; received = 0; converter = nil; from = nil }
        turns = []
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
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
        guard err == nil, out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
        let n = Int(out.frameLength)
        samples.append(contentsOf: UnsafeBufferPointer(start: ch, count: n))
        received += n
        let max = Int(Self.keep * Self.rate)
        if samples.count > max {
            let cut = samples.count - max
            samples.removeFirst(cut)
            dropped += cut
        }
    }

    /// The last `window` seconds and where they start in this stretch.
    func recent() -> (audio: [Float], start: Double, end: Double) {
        lock.withLock {
            let want = Int(Self.window * Self.rate)
            let audio = Array(samples.suffix(want))
            let start = Double(received - audio.count) / Self.rate
            return (audio, start, Double(received) / Self.rate)
        }
    }

    // MARK: Speakers

    private var kit: SpeakerKit?

    /// Loads the speaker models (already on this iPhone; checked offline). False if they can't load.
    func load() async -> Bool {
        if kit != nil { return true }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WhisperKit", isDirectory: true)
        kit = try? await SpeakerKit(PyannoteConfig(downloadBase: base.path, download: true, load: true, verbose: false))
        return kit != nil
    }

    func unload() async {
        await kit?.unloadModels()
        kit = nil
    }

    /// Looks at the last half minute: who talked when (meeting-wide numbers), and the stretch it covered.
    func analyze() async -> (turns: [Turn], covered: ClosedRange<Double>)? {
        guard let kit else { return nil }
        let (audio, start, end) = recent()
        guard audio.count >= Int(8 * Self.rate),
              let result = try? await kit.diarize(audioArray: audio, options: SpeakerSplit.current.options) else { return nil }
        return (label(result, windowStart: start), start...end)
    }

    /// Who talked when in this window, in this stretch's seconds, with the meeting-wide speaker numbers.
    func label(_ result: DiarizationResult, windowStart: Double) -> [Turn] {
        let local = result.segments.compactMap { seg in
            seg.speaker.speakerId.map { Turn(start: windowStart + Double(seg.startTime), end: windowStart + Double(seg.endTime), speaker: $0) }
        }
        let split = SpeakerSplit.current
        var map: [Int: Int] = [:]
        let ids = Set(local.map(\.speaker)).sorted { a, b in talk(a, local) > talk(b, local) }     // the main voices first
        for id in ids {
            let mine = local.filter { $0.speaker == id }
            // 1. The windows overlap: whoever was already heard at the same moments.
            var votes: [Int: Double] = [:]
            for t in mine {
                for g in turns where g.end > t.start && g.start < t.end {
                    votes[g.speaker, default: 0] += min(g.end, t.end) - max(g.start, t.start)
                }
            }
            if let best = votes.filter({ !map.values.contains($0.key) }).max(by: { $0.value < $1.value }), best.value >= 1 {
                map[id] = best.key
            } else if let e = result.speakerCentroidEmbeddings[id], let near = nearest(e, excluding: Set(map.values)), near.distance < split.liveMatch {
                // 2. The voice sounds like someone already heard (after a pause, or between windows).
                map[id] = near.id
            } else if talk(id, local) >= split.newSpeakerSeconds {
                // 3. Someone new (a cough or a chair scrape isn't).
                map[id] = next
                next += 1
            }
            if let g = map[id], let e = result.speakerCentroidEmbeddings[id] { learn(g, e, weight: Float(talk(id, local))) }
        }
        let labelled = local.compactMap { t in map[t.speaker].map { Turn(start: t.start, end: t.end, speaker: $0) } }
        // The newer window knows more about its own stretch: it replaces what came before from where it starts.
        turns.removeAll { $0.start >= windowStart }
        turns += labelled
        turns.removeAll { $0.end < windowStart - 120 }
        return labelled
    }

    /// The speaker for a line from `start` to `end`, if this window covers most of it.
    static func speaker(start: Double, end: Double, in turns: [Turn], covered: ClosedRange<Double>) -> Int? {
        guard start.isFinite, end.isFinite else { return nil }
        let len = max(end - start, 0.01)
        let inside = min(end, covered.upperBound) - max(start, covered.lowerBound)
        guard inside / len >= 0.5 else { return nil }
        var talk: [Int: Double] = [:]
        for t in turns where t.end > start && t.start < end {
            talk[t.speaker, default: 0] += min(t.end, end) - max(t.start, start)
        }
        return talk.max { $0.value < $1.value }?.key
    }

    private func talk(_ id: Int, _ turns: [Turn]) -> Double {
        turns.filter { $0.speaker == id }.reduce(0) { $0 + ($1.end - $1.start) }
    }

    private func nearest(_ e: [Float], excluding: Set<Int>) -> (id: Int, distance: Float)? {
        var best: (id: Int, distance: Float)?
        for (id, c) in centroids where !excluding.contains(id) && c.count == e.count {
            let d = Self.cosineDistance(e, c)
            if d < (best?.distance ?? .infinity) { best = (id, d) }
        }
        return best
    }

    /// Each speaker's voice print, averaged over everything they've said, weighted by how long they spoke.
    private func learn(_ id: Int, _ e: [Float], weight: Float) {
        guard weight > 0 else { return }
        if let c = centroids[id], c.count == e.count, let w = weights[id] {
            centroids[id] = zip(c, e).map { ($0 * w + $1 * weight) / (w + weight) }
            weights[id] = w + weight
        } else {
            centroids[id] = e
            weights[id] = weight
        }
    }

    static func cosineDistance(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        guard na > 0, nb > 0 else { return 1 }
        return 1 - dot / (na.squareRoot() * nb.squareRoot())
    }

    /// A new meeting: forget everyone.
    func resetPeople() { centroids = [:]; weights = [:]; turns = []; next = 0 }
}
