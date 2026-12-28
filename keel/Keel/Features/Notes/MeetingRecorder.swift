import SwiftUI
import SwiftData
import Speech
import AVFoundation
import EventKit
import FoundationModels

/// Record a meeting, transcribe it on-device as people talk, then write up a summary,
/// decisions and action items with Apple Intelligence. Saved as a note linked to the calendar event.

/// The audio thread feeds buffers here (kept off the main actor on purpose): to live transcription, and to a file
/// on disk so nothing is lost even if live transcription hiccups.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?
    private var _file: AVAudioFile?
    private var _feeder: MeetingFeeder?
    private var _boost: MicBoost?
    private var _speakers: LiveSpeakers?
    /// Who's Speaking, live: a 16 kHz copy of the mic for the speaker models.
    var speakers: LiveSpeakers? {
        get { lock.withLock { _speakers } }
        set { lock.withLock { _speakers = newValue } }
    }
    var feeder: MeetingFeeder? {
        get { lock.withLock { _feeder } }
        set { lock.withLock { _feeder = newValue } }
    }
    /// Lifts distant voices before they're heard or saved (Room Mic Boost).
    var boost: MicBoost? {
        get { lock.withLock { _boost } }
        set { lock.withLock { _boost = newValue } }
    }
    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.withLock { _request } }
        set { lock.withLock { _request = newValue } }
    }
    var file: AVAudioFile? {
        get { lock.withLock { _file } }
        set { lock.withLock { _file = newValue } }
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        let (req, f, fd, b, sp) = lock.withLock { (_request, _file, _feeder, _boost, _speakers) }
        b?.process(buffer)
        sp?.feed(buffer)
        req?.append(buffer)
        fd?.feed(buffer)
        try? f?.write(from: buffer)
    }
}

/// One recorder for the whole app, so a meeting keeps recording if you switch screens or lock your iPhone.
@MainActor @Observable
final class MeetingRecorder {
    static let shared = MeetingRecorder()

    var transcript = ""
    var isRecording = false
    var startedAt: Date?
    var error: String?
    var repairing = false                  // re-reading the saved audio after you stop
    var recordedSeconds: TimeInterval = 0
    var liveTitle: String?                 // what the Lock Screen calls this recording (the event's name, if known)

    private var finalized = ""             // everything from earlier segments
    private var segment = ""               // the current segment's latest text
    private var generation = 0             // ignores late results from a recognition task we already replaced
    private var segmentStarted = Date()
    private var segmentStamp = ""          // "[04:12]" where the current segment began
    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    private var task: SFSpeechRecognitionTask?
    private var interruptionObserver: NSObjectProtocol?
    /// The older recognizer, for when SpeechAnalyzer can't run. Made for the meeting's language when a recording starts.
    private var recognizer = MeetingRecorder.makeRecognizer()
    private static func makeRecognizer() -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: MeetingLanguage.locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }
    private(set) var audioParts: [URL] = []      // one file per stretch of recording (pause → resume starts a new one)
    /// Names and words for this meeting (its people, its title): help both the live and the final transcript.
    var vocabulary: [String] = []
    var topic: String?
    private(set) var engineName = ""             // "SpeechAnalyzer" or "Speech": what's writing the live words
    // SpeechAnalyzer (iOS 26): Apple's long-form, on-device transcriber, built for conversations at a distance.
    private var analyzer: SpeechAnalyzer?
    private var analyzerResults: Task<Void, Never>?
    private var finishing: Task<Void, Never>?
    private var volatileText = ""
    private var pendingStamp: String?
    private var paraStarted: Date?
    private var lastFinal = Date.distantPast
    // Who's Speaking, live (SpeechAnalyzer only): this stretch's settled lines with their times, labelled as
    // the speaker models catch up, and the transcript from before this stretch.
    private struct LiveLine { var stamp: String; var start: Double; var end: Double; var text: String; var newPara: Bool; var speaker: Int? }
    private var lines: [LiveLine] = []
    private var stretchBase = ""
    private var speakersLive = false
    private var labelsShown = false              // once a second voice is heard, for the rest of the meeting
    private let liveSpeakers = LiveSpeakers()
    private var speakerLoop: Task<Void, Never>?

    static var recordingsFolder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MeetingAudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Clears the last meeting so the next one starts fresh.
    func reset() {
        guard !isRecording else { return }
        transcript = ""; finalized = ""; segment = ""; segmentStamp = ""
        startedAt = nil; recordedSeconds = 0; error = nil
        audioParts = []
        lines = []; stretchBase = ""; labelsShown = false
        liveSpeakers.resetPeople()
    }

    func start(resume: Bool = false) async {
        error = nil
        await finishing?.value                     // the last stretch's words are still settling
        let micOK = await AVAudioApplication.requestRecordPermission()
        guard micOK else {
            error = "Keel needs Microphone access. Turn it on in Settings → Keel."
            return
        }
        if !resume { reset() }
        recognizer = Self.makeRecognizer()
        do {
            let session = AVAudioSession.sharedInstance()
            // Default mode keeps iOS's automatic gain on (measurement mode turned it off, which is why voices
            // across the table were too quiet to transcribe); the room mic and Keel's own boost do the rest.
            try session.setCategory(.record, mode: .default, options: [.duckOthers])
            try? session.setPreferredSampleRate(48_000)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            RoomMic.prefer(session)
            feed.boost = RoomMic.boostOn ? MicBoost() : nil
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            // Keep a compressed copy of the audio, appended across pauses.
            let url = Self.recordingsFolder.appendingPathComponent("meeting-\(Int(Date().timeIntervalSince1970))-\(audioParts.count).m4a")
            do {
                let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                               AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 48_000]
                feed.file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                if feed.file != nil { audioParts.append(url) }
            }
            input.removeTap(onBus: 0)
            let feed = self.feed
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                feed.append(buffer)
            }
            engine.prepare()
            try engine.start()
        } catch {
            self.error = "Couldn't start recording: \(error.localizedDescription)"
            return
        }
        if resume {
            finalized = transcript.isEmpty ? "" : transcript + "\n"
            segment = ""; segmentStamp = ""
        }
        isRecording = true
        if startedAt == nil { startedAt = Date() }
        segmentStarted = Date()
        MeetingAutopilot.recordingChanged(true, since: startedAt, title: liveTitle)
        UIApplication.shared.isIdleTimerDisabled = true       // the screen stays on while you record
        observeInterruptions()
        paraStarted = nil; pendingStamp = nil; volatileText = ""
        stretchBase = finalized; lines = []; speakersLive = false
        if await startAnalyzer() {
            engineName = "SpeechAnalyzer"
        } else {
            let speechOK = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
            guard speechOK, let recognizer, recognizer.isAvailable else {
                // Still recording to the file: the words are read from it when you stop.
                error = "Live transcript needs Speech Recognition (Settings → Keel). Still recording; Keel reads it when you stop."
                return
            }
            engineName = "Speech"
            beginRecognition()
        }
    }

    // MARK: Live words with SpeechAnalyzer

    private func startAnalyzer() async -> Bool {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: MeetingLanguage.locale) else { return false }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await install.downloadAndInstall() }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = Array(vocabulary.prefix(100))
                try? await analyzer.setContext(context)
            }
            guard isRecording, let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return false }
            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            try await analyzer.start(inputSequence: stream)
            let results = AsyncThrowingStream<(String, Bool, Double, Double), Error> { c in
                Task {
                    do {
                        for try await r in transcriber.results {
                            c.yield((String(r.text.characters), r.isFinal, r.range.start.seconds, r.range.end.seconds))
                        }
                        c.finish()
                    } catch { c.finish(throwing: error) }
                }
            }
            analyzerResults = Task { @MainActor [weak self] in
                do {
                    for try await (raw, isFinal, start, end) in results {
                        guard let self else { return }
                        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if isFinal { self.takeFinal(text, start: start, end: end) } else { self.takeVolatile(text) }
                    }
                } catch {}
            }
            // Who's Speaking, live: its clock starts with the transcriber's, on the same audio.
            let local = WhisperLocal.shared
            speakersLive = local.speakersOn && local.speakersReady
            if speakersLive {
                liveSpeakers.beginStretch()
                feed.speakers = liveSpeakers
                speakerLoop = Task { @MainActor [weak self] in await self?.runSpeakers() }
            }
            feed.feeder = MeetingFeeder(output: format, continuation: continuation)
            self.analyzer = analyzer
            return true
        } catch {
            return false
        }
    }

    private func takeVolatile(_ t: String) {
        guard !t.isEmpty else { return }
        if pendingStamp == nil { pendingStamp = stamp() }
        volatileText = t
        renderLive()
    }

    /// Settled words: added to the current paragraph, or a new "[mm:ss]" paragraph after a pause or half a minute.
    /// With Who's Speaking live, also a new paragraph each time someone else talks.
    private func takeFinal(_ t: String, start: Double = .nan, end: Double = .nan) {
        defer { volatileText = ""; renderLive() }
        guard !t.isEmpty else { return }
        let now = Date()
        let newPara = paraStarted.map { now.timeIntervalSince($0) > 30 } ?? true
        if speakersLive {
            let breakHere = newPara || now.timeIntervalSince(lastFinal) > 4
            lines.append(LiveLine(stamp: pendingStamp ?? stamp(), start: start, end: end, text: t, newPara: breakHere, speaker: nil))
            if breakHere { paraStarted = now }
            finalized = stretchBase + renderLines()
        } else if newPara || now.timeIntervalSince(lastFinal) > 4 {
            if !finalized.isEmpty && !finalized.hasSuffix("\n") { finalized += "\n" }
            finalized += pendingStamp ?? stamp()
            paraStarted = now
        } else {
            finalized += " "
        }
        finalized += t
        pendingStamp = nil
        lastFinal = now
    }

    /// This stretch's lines as "[mm:ss] Speaker 2: words…" paragraphs.
    private func renderLines() -> String {
        var out = ""
        var current: Int?
        for l in lines {
            let who = labelsShown ? l.speaker : nil
            let turn = who != nil && who != current
            if out.isEmpty || l.newPara || turn {
                if !out.isEmpty { out += "\n" }
                out += l.stamp + (who.map { "Speaker \($0 + 1): " } ?? "") + l.text
            } else {
                out += " " + l.text
            }
            if let who { current = who }
        }
        return out
    }

    /// Every ~15 s: who's been talking, and labels for the lines that just settled.
    private func runSpeakers() async {
        guard await liveSpeakers.load() else { return }
        while isRecording, speakersLive, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(LiveSpeakers.every))
            guard isRecording, speakersLive, !Task.isCancelled else { break }
            guard let got = await liveSpeakers.analyze(), !got.turns.isEmpty else { continue }
            var changed = false
            for i in lines.indices where lines[i].speaker == nil {
                if let s = LiveSpeakers.speaker(start: lines[i].start, end: lines[i].end, in: got.turns, covered: got.covered) {
                    lines[i].speaker = s
                    changed = true
                }
            }
            // One voice so far: no labels yet (they appear once a second person talks).
            if !labelsShown, Set(lines.compactMap(\.speaker)).count > 1 { labelsShown = true; changed = true }
            if changed, labelsShown {
                finalized = stretchBase + renderLines()
                renderLive()
            }
        }
    }

    private func stopSpeakers() {
        speakerLoop?.cancel(); speakerLoop = nil
        feed.speakers = nil
        let live = liveSpeakers
        Task { await live.unload() }
    }

    private func renderLive() {
        let base = finalized.trimmingCharacters(in: .newlines)
        if volatileText.isEmpty { transcript = base }
        else {
            let joiner = base.isEmpty ? (pendingStamp ?? "") : (finalized.hasSuffix("\n") || paraStarted == nil ? "\n" + (pendingStamp ?? "") : " ")
            transcript = base + joiner + volatileText
        }
        persistLive()
    }

    private func beginRecognition() {
        guard let recognizer, isRecording else { return }
        generation += 1
        let gen = generation
        segment = ""
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }   // private, no time limit
        feed.request = req
        task = recognizer.recognitionTask(with: req) { [weak self] result, err in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = err != nil
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                if let text { self.take(text) }
                if isFinal || failed {
                    // The recognizer ends a segment on a long pause or an error; bank it and keep listening.
                    self.commitSegment()
                    if self.isRecording {
                        try? await Task.sleep(for: .milliseconds(150))
                        if self.isRecording && gen == self.generation { self.beginRecognition() }
                    }
                }
            }
        }
    }

    /// New text for the current segment. On-device recognition sometimes starts over after a pause
    /// without saying so; when the new text no longer continues the old one, bank the old one first.
    private func take(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if !segment.isEmpty && !Self.continues(segment, with: t) {
            finalized += segmentStamp + segment + "\n"
            segmentStamp = ""
        }
        if segmentStamp.isEmpty { segmentStamp = stamp() }
        segment = t
        transcript = finalized + segmentStamp + segment
        persistLive()
    }

    // The transcript so far is also kept on disk (every ~10 s), so a meeting survives Keel being closed
    // mid-recording; MeetingRecovery turns it into a note next time.
    static var liveFile: URL { recordingsFolder.appendingPathComponent("meeting-live.txt") }
    private var lastPersist = Date.distantPast
    private func persistLive(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastPersist) > 10, !transcript.isEmpty else { return }
        lastPersist = Date()
        let head = (startedAt ?? Date()).timeIntervalSince1970
        try? "\(head)\n\(liveTitle ?? "")\n\(transcript)".write(to: Self.liveFile, atomically: true, encoding: .utf8)
    }

    private func commitSegment() {
        if !segment.isEmpty { finalized += segmentStamp + segment + "\n" }
        segment = ""
        segmentStamp = ""
        transcript = finalized.trimmingCharacters(in: .whitespacesAndNewlines)
        if !transcript.isEmpty { finalized = transcript + "\n" }
        persistLive(force: true)
    }

    /// "[mm:ss] " from the start of the meeting, like a transcript in a meeting app.
    private func stamp() -> String {
        let secs = Int(Date().timeIntervalSince(startedAt ?? Date()))
        return String(format: "[%02d:%02d] ", secs / 60, secs % 60)
    }

    /// True when `new` is a revision of `old` (same beginning), false when the recognizer started over.
    nonisolated static func continues(_ old: String, with new: String) -> Bool {
        let a = old.lowercased().split(separator: " ").prefix(3)
        let b = new.lowercased().split(separator: " ").prefix(3)
        if a.isEmpty || b.isEmpty { return true }
        if new.count + 12 < old.count / 2 { return false }               // far shorter: it reset
        return a.first == b.first || Array(a) == Array(b)
    }

    func stop(repair: Bool = true) {
        guard isRecording else { return }
        isRecording = false
        MeetingAutopilot.recordingChanged(false, since: nil)
        generation += 1
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        feed.request?.endAudio()
        feed.request = nil
        feed.file = nil                                    // closes the audio file
        task?.finish()
        stopSpeakers()
        if let analyzer {
            // Let SpeechAnalyzer settle its last words before anything reads the transcript.
            feed.feeder?.finish(); feed.feeder = nil
            self.analyzer = nil
            let results = analyzerResults
            analyzerResults = nil
            finishing = Task { @MainActor [weak self] in
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
                await results?.value
                guard let self else { return }
                if !self.volatileText.isEmpty { self.takeFinal(self.volatileText) }
                self.transcript = self.finalized.trimmingCharacters(in: .whitespacesAndNewlines)
                if !self.transcript.isEmpty { self.finalized = self.transcript + "\n" }
                self.persistLive(force: true)
                self.finishing = nil
            }
        } else {
            commitSegment()
        }
        if let s = startedAt { recordedSeconds = Date().timeIntervalSince(s) }
        UIApplication.shared.isIdleTimerDisabled = false
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o); interruptionObserver = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if repair { Task { await repairIfShort() } }
    }

    /// Names a speaker everywhere in the transcript ("Speaker 2" → "Priya").
    func renameSpeaker(_ from: String, to name: String) {
        let to = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ":", with: "")
        guard !to.isEmpty, to != from, !isRecording else { return }
        transcript = MeetingTranscribe.rename(from, to: to, in: transcript)
        finalized = transcript + "\n"
        persistLive(force: true)
    }

    /// The meeting is saved as a note: delete the temporary audio and start clean next time.
    func finishMeeting() {
        guard !isRecording else { return }
        MeetingAutopilot.recordingFinished()
        liveTitle = nil
        for url in audioParts { try? FileManager.default.removeItem(at: url) }
        try? FileManager.default.removeItem(at: Self.liveFile)
        reset()
    }

    /// A phone call or Siri pauses recording; pick it back up when the interruption ends.
    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                let rec = MeetingRecorder.shared
                guard rec.isRecording, raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                if !rec.engine.isRunning { try? rec.engine.start() }
                if rec.analyzer == nil {                     // SpeechAnalyzer just carries on with the new audio
                    rec.commitSegment()
                    rec.beginRecognition()
                }
            }
        }
    }

    /// The final transcript, like a meeting-notes app: when you stop, the whole recording is read again in one
    /// pass (Whisper with your OpenAI key, or Apple's SpeechAnalyzer on this iPhone), knowing who's in the meeting.
    /// That beats the live words, so it replaces them unless it came back much shorter (a failed read).
    /// Where neither can run, the old recognizer re-reads the audio only if the live transcript is clearly short.
    func repairIfShort() async {
        await finishing?.value
        let parts = audioParts.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !parts.isEmpty, !isRecording else { return }
        let words = MeetingWords.count(transcript)
        let seconds = recordedSeconds
        if seconds > 5 {
            repairing = true
            let full = await MeetingTranscribe.fullPass(parts: parts, vocabulary: vocabulary, topic: topic)
            repairing = false
            if let full, !isRecording {
                let got = MeetingWords.count(full)
                if got > 0 && Double(got) >= Double(words) * 0.7 {
                    transcript = full
                    finalized = full + "\n"
                    persistLive(force: true)
                    return
                }
            }
        }
        guard let recognizer else { return }
        guard seconds > 30, Double(words) < seconds * 0.6 else { return }
        repairing = true
        defer { repairing = false }
        var pieces: [String] = []
        for url in parts { pieces.append(await Self.transcribeFile(url, recognizer: recognizer)) }
        let full = pieces.filter { !$0.isEmpty }.joined(separator: " ")
        if !isRecording, MeetingWords.count(full) > words {
            transcript = full
            finalized = full + "\n"
        }
    }

    /// Reads a whole recording on device, banking each segment as it finishes.
    static func transcribeFile(_ url: URL, recognizer: SFSpeechRecognizer) async -> String {
        await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            let req = SFSpeechURLRecognitionRequest(url: url)
            req.shouldReportPartialResults = false
            req.addsPunctuation = true
            req.taskHint = .dictation
            if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
            final class Box: @unchecked Sendable { var parts: [String] = []; var done = false }
            let box = Box()
            _ = recognizer.recognitionTask(with: req) { result, err in
                if let r = result {
                    let t = r.bestTranscription.formattedString
                    if !t.isEmpty {
                        // A revision of the same stretch replaces it; a new stretch is added after it.
                        if let last = box.parts.last, MeetingRecorder.continues(last, with: t) { box.parts[box.parts.count - 1] = t }
                        else { box.parts.append(t) }
                    }
                    if r.isFinal && !box.done { box.done = true; c.resume(returning: box.parts.joined(separator: " ")) }
                } else if err != nil, !box.done {
                    box.done = true
                    c.resume(returning: box.parts.joined(separator: " "))
                }
            }
        }
    }
}

// MARK: - Write-up

struct MeetingWriteUp {
    struct Topic { var title: String; var points: [String] }
    struct Action { var task: String; var owner: String; var due: Date? }
    var summary: String
    var topics: [Topic] = []
    var decisions: [String] = []
    var actions: [Action] = []
    var questions: [String] = []
    var enhancedNotes: [String] = []
}

@Generable
struct MeetingTopicOut {
    @Guide(description: "Short name for a topic that was discussed")
    var title: String
    @Guide(description: "2 to 4 specific details about it: names, numbers, dates, reasons, concerns raised, options compared", .maximumCount(5))
    var points: [String]
}

@Generable
struct MeetingActionOut {
    @Guide(description: "The follow-up action, starting with a verb")
    var task: String
    @Guide(description: "Name of the person who will do it, or empty if nobody was named")
    var owner: String
    @Guide(description: "Due date as YYYY-MM-DD if one was said, otherwise empty")
    var due: String
}

@Generable
struct MeetingPartOut {
    @Guide(description: "Two or three sentences on what this part of the meeting covered")
    var summary: String
    @Guide(description: "Topics discussed, in order", .maximumCount(5))
    var topics: [MeetingTopicOut]
    @Guide(description: "Decisions that were actually agreed", .maximumCount(6))
    var decisions: [String]
    @Guide(description: "Concrete follow-ups someone committed to", .maximumCount(8))
    var actions: [MeetingActionOut]
    @Guide(description: "Questions raised but not answered", .maximumCount(4))
    var questions: [String]
}

@Generable
struct EnhancedNotesOut {
    @Guide(description: "Each of the user's own notes, in the same order, rewritten as one fuller sentence with specific details from the transcript. Keep their meaning; never invent.", .maximumCount(20))
    var notes: [String]
}

/// Which calendar event a recording belongs to. Like picking the event you "Join and transcribe" from:
/// a real meeting (people or a call link) happening when you pressed record beats an all-day block,
/// a long "Work" hold, an event you declined, or Keel's own focus blocks.
@MainActor
enum MeetingEventMatcher {
    /// Events near this moment, best first (for the picker as well).
    static func candidates(around t: Date, window: TimeInterval = 2 * 3600) -> [EKEvent] {
        CalendarService.shared.events(from: t.addingTimeInterval(-window), to: t.addingTimeInterval(window))
            .filter { usable($0) }
            .sorted { score($0, at: t) > score($1, at: t) }
    }

    /// The event this recording is most likely for, or nil when nothing fits well.
    static func best(at t: Date) -> EKEvent? {
        let near = CalendarService.shared.events(from: t.addingTimeInterval(-6 * 3600), to: t.addingTimeInterval(1_800))
            .filter { usable($0) && $0.startDate <= t.addingTimeInterval(15 * 60) && $0.endDate >= t.addingTimeInterval(-5 * 60) }
        guard let top = near.max(by: { score($0, at: t) < score($1, at: t) }) else { return nil }
        // A solo, hours-long block ("Work", "Office") isn't a meeting someone records.
        let hours = top.endDate.timeIntervalSince(top.startDate) / 3600
        if !MeetingAutopilot.isMeeting(top) && hours > 2.5 { return nil }
        return top
    }

    private static func usable(_ e: EKEvent) -> Bool {
        guard !e.isAllDay, e.status != .canceled, e.calendar?.title != "Keel" else { return false }
        if let me = e.attendees?.first(where: \.isCurrentUser), me.participantStatus == .declined { return false }
        return true
    }

    static func score(_ e: EKEvent, at t: Date) -> Double {
        var s = 0.0
        let others = (e.attendees ?? []).filter { !$0.isCurrentUser }.count
        if others > 0 { s += 3 + min(Double(others), 5) * 0.2 }
        if MeetingLink.find(e) != nil { s += 2 }
        if e.availability == .free { s -= 1 }
        if e.startDate <= t && e.endDate >= t { s += 2 }                       // happening right now
        s -= abs(e.startDate.timeIntervalSince(t)) / 1_800                       // closer start, better
        s -= min(e.endDate.timeIntervalSince(e.startDate) / 3600, 8) * 0.4       // long holds lose
        return s
    }

    /// When the event was guessed (not chosen), check the conversation is actually that meeting.
    static func confirm(_ e: EKEvent, transcript: String) async -> Bool {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 400 else { return true }
        let people = (e.attendees ?? []).compactMap(\.name).prefix(6).joined(separator: ", ")
        let prompt = """
        A calendar event is titled "\(e.title ?? "")"\(people.isEmpty ? "" : " with \(people)")\(e.notes.map { ". Invite notes: \($0.prefix(200))" } ?? "").
        Below is the start of a recorded conversation. Reply with only YES if it could plausibly be this meeting, or NO if it is clearly about something unrelated.

        \(text.prefix(2_500))
        """
        guard let r = await AIRouter.shared.write(prompt) else { return true }
        return !r.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix("NO")
    }
}

/// Names the meeting note: the calendar event's name when it's specific; otherwise a short title written from what
/// was actually discussed (a generic "Sync" or "Call" gets the subject added).
@MainActor
enum MeetingTitler {
    static let generic: Set<String> = ["meeting", "call", "sync", "catch up", "catch-up", "catchup", "chat", "1:1", "1-1", "1 on 1", "one on one",
                                       "busy", "hold", "blocked", "zoom", "zoom meeting", "teams meeting", "microsoft teams meeting", "google meet",
                                       "check-in", "check in", "standup", "stand-up", "huddle", "discussion", "event", "appointment", "new event",
                                       "phone call", "video call", "facetime", "quick call", "quick chat", "touch base", "connect", "tbd"]

    static func isGeneric(_ title: String?) -> Bool {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.count < 3 || generic.contains(t)
    }

    /// The title comes from what was actually said, once the transcript has been read. The calendar event is only
    /// background (who was there); its name is used only if the AI can't write a title.
    static func title(event: EKEvent?, summary: String, topics: [String], transcript: String) async -> String {
        let basis = summary.isEmpty ? String(transcript.prefix(3_000)) : summary + (topics.isEmpty ? "" : "\nTopics: " + topics.joined(separator: "; "))
        let people = (event?.attendees ?? []).compactMap(\.name).prefix(4).joined(separator: ", ")
        if basis.count > 40 {
            let prompt = """
            Write a short, specific title for these meeting notes based only on what was discussed: 3 to 7 words naming the main subject \
            and, if clear, who it was with (like "Q3 budget review with Dana" or "Kitchen remodel quote"). \
            No quotes, no date, no ending period. Reply with only the title.\(people.isEmpty ? "" : "\nPeople there: \(people)")

            \(basis.prefix(3_000))
            """
            if let r = await AIRouter.shared.write(prompt) {
                let clean = r.split(separator: "\n").first.map(String.init)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’*#. ").union(.whitespaces)) ?? ""
                if clean.count >= 3 && clean.count <= 80 && !clean.lowercased().hasPrefix("title") { return clean }
            }
        }
        let date = (event?.startDate ?? Date()).formatted(date: .abbreviated, time: .omitted)
        if let t = event?.title, !t.isEmpty, !isGeneric(t) { return "\(t) · \(date)" }
        return "Meeting · \(date)"
    }
}

/// Everything Keel knows that helps it understand this meeting.
@MainActor
enum MeetingContext {
    static func build(event: EKEvent?, title: String, ctx: ModelContext) -> (text: String, sources: [String]) {
        var lines: [String] = [], sources: [String] = []
        if let e = event {
            let people = (e.attendees ?? []).compactMap(\.name)
            lines.append("Meeting: \(e.title ?? title) on \(e.startDate.formatted(date: .abbreviated, time: .shortened)). Attendees: \(people.isEmpty ? "unknown" : people.joined(separator: ", ")).")
            if let agenda = e.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !agenda.isEmpty {
                lines.append("Agenda / invite notes: \(agenda.prefix(400))")
                sources.append("the invite's agenda")
            }
            let pack = MeetingPrep.build(e, ctx: ctx)
            if !pack.emails.isEmpty {
                lines.append("Recent emails with attendees: " + pack.emails.prefix(3).map { "\($0.fromName): \($0.subject)" }.joined(separator: "; "))
                sources.append("\(min(3, pack.emails.count)) recent emails")
            }
            if !pack.promises.isEmpty {
                lines.append("The user promised attendees: " + pack.promises.prefix(3).map(\.promise).joined(separator: "; "))
                sources.append("your promises")
            }
        }
        // The previous meeting with the same name: what was decided and still open.
        let key = (event?.title ?? title).lowercased()
        let notes = (try? ctx.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        if !key.isEmpty, let prev = notes.first(where: { $0.title.lowercased() == key && !$0.isLocked && $0.updatedAt < Date().addingTimeInterval(-3_600) }) {
            let open = prev.blocks.filter { $0.kind == .todo && !$0.checked && !$0.text.isEmpty }.prefix(5).map(\.text)
            lines.append("Previous meeting (\(prev.updatedAt.formatted(date: .abbreviated, time: .omitted))): \((prev.aiSummary ?? prev.plainText).prefix(350))" +
                         (open.isEmpty ? "" : " Still-open action items: " + open.joined(separator: "; ")))
            sources.append("last meeting's notes")
        }
        let memory = KeelMemory.shared.facts.suffix(6)
        if !memory.isEmpty { lines.append("About the user: " + memory.joined(separator: "; ")) }
        return (String(lines.joined(separator: "\n").prefix(1_600)), sources)
    }
}

/// What kind of meeting it was, so the notes focus on what matters for it.
enum MeetingTemplate: String, CaseIterable, Identifiable {
    case general, oneOnOne, standup, sales, interview, brainstorm, lecture
    var id: String { rawValue }
    static let key = "meeting.template"

    var title: String {
        switch self {
        case .general: "General"; case .oneOnOne: "1:1"; case .standup: "Standup"; case .sales: "Sales or client call"
        case .interview: "Interview"; case .brainstorm: "Brainstorm"; case .lecture: "Class or lecture"
        }
    }
    var icon: String {
        switch self {
        case .general: "person.2"; case .oneOnOne: "person.line.dotted.person"; case .standup: "figure.stand"; case .sales: "briefcase"
        case .interview: "person.crop.rectangle.badge.plus"; case .brainstorm: "lightbulb"; case .lecture: "graduationcap"
        }
    }
    /// Extra direction for the writer.
    var focus: String {
        switch self {
        case .general: "Cover what was discussed, what was decided, and who is doing what next."
        case .oneOnOne: "Focus on wins, blockers, feedback given in both directions, growth and career topics, and commitments each person made."
        case .standup: "For each person: what they did, what they'll do next, and anything blocking them. Topics are people."
        case .sales: "Capture the customer's needs and pain points, current tools, objections, budget, decision makers, timeline, competitors mentioned, and agreed next steps."
        case .interview: "Capture the candidate's background, strongest answers, concerns or gaps, questions they asked, and an overall signal. Stay factual."
        case .brainstorm: "Group the ideas into themes, note which ideas got the most support, and capture open questions and next experiments."
        case .lecture: "Capture the key concepts with definitions, examples given, anything the speaker said will be tested or is important, and assignments with due dates."
        }
    }
}

enum MeetingAI {
    /// Context-aware write-up. With Claude connected the whole meeting is read at once; otherwise Apple Intelligence
    /// reads long transcripts in parts, then merges them, so nothing at the end is lost.
    @MainActor
    /// `language`: what to write the notes in, whatever was spoken. Your AI reads the original words; Apple Intelligence,
    /// which misreads figures in other languages, reads the checked translation (`translated`).
    static func writeUp(_ transcript: String, context: String, myNotes: String, template: MeetingTemplate = .general,
                        language: String? = nil, translated: () async -> String? = { nil }) async -> MeetingWriteUp {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let mine = myNotes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "-•* ")) }.filter { !$0.isEmpty }
        let instructions = """
        You write meeting notes like an excellent chief of staff. Use the context to understand names, projects and acronyms, \
        and to notice follow-ups from last time, but only report what was said in this transcript. Be specific: keep numbers, \
        names, dates and reasons. Never invent. Lines may start with who spoke ("Speaker 2:" or a name; "Me:" is the \
        person taking these notes): use that to say who owns each action item. Meeting type: \(template.title). \(template.focus) \
        Who said what: when it's clear from the words themselves (someone named, "thanks Sam", "as the CFO I…") and the \
        attendee list, put the person's name on decisions, opinions and action items ("Priya: will send the budget by Friday"). \
        When it isn't clear, don't guess a name. \(languageRule(language))
        CONTEXT:
        \(context)
        """
        // Meeting notes are the one place Claude goes first (when connected): it reads the whole meeting at once.
        // Apple Intelligence takes over if Claude isn't connected or doesn't answer.
        if text.count > 40, AIRouter.shared.cloudEnabled, let w = await cloudWriteUp(text, instructions: instructions, mine: mine) {
            return w
        }
        if let t = await translated() { text = t }
        guard AIRouter.shared.onDeviceAvailable, text.count > 40 else {
            return MeetingWriteUp(summary: String(text.prefix(400)), enhancedNotes: mine)
        }
        // 1. Read the transcript in parts.
        var parts: [MeetingPartOut] = []
        var i = text.startIndex
        while i < text.endIndex {
            let j = text.index(i, offsetBy: 4_500, limitedBy: text.endIndex) ?? text.endIndex
            let session = LanguageModelSession(instructions: instructions)
            if let p = try? await session.respond(to: "Transcript part:\n\(text[i..<j])", generating: MeetingPartOut.self).content {
                parts.append(p)
            }
            i = j
        }
        guard !parts.isEmpty else {
            return MeetingWriteUp(summary: await AIRouter.shared.summarize(String(text.prefix(6_000))) ?? String(text.prefix(400)), enhancedNotes: mine)
        }
        // 2. Merge.
        func unique(_ xs: [String]) -> [String] { var seen = Set<String>(); return xs.filter { seen.insert($0.lowercased()).inserted } }
        var w = MeetingWriteUp(summary: parts.map(\.summary).joined(separator: " "))
        w.topics = parts.flatMap(\.topics).map { .init(title: $0.title, points: $0.points) }
        w.decisions = unique(parts.flatMap(\.decisions))
        w.questions = unique(parts.flatMap(\.questions))
        var seenActions = Set<String>()
        w.actions = parts.flatMap(\.actions).filter { seenActions.insert($0.task.lowercased()).inserted }.map {
            .init(task: $0.task, owner: $0.owner, due: LocalDay.date($0.due))
        }
        if parts.count > 1, let tight = await AIRouter.shared.write("Combine these into one 3 to 4 sentence meeting summary. \(languageRule(language)) Reply with only the summary.\n\(w.summary)") {
            w.summary = tight
        }
        // 3. Enhance the user's own notes with detail from the transcript.
        if !mine.isEmpty {
            let session = LanguageModelSession(instructions: String(instructions.prefix(3_000)))
            let prompt = "MY NOTES:\n" + mine.map { "- \($0)" }.joined(separator: "\n") + "\n\nTRANSCRIPT:\n\(text.suffix(4_000))"
            w.enhancedNotes = (try? await session.respond(to: prompt, generating: EnhancedNotesOut.self).content.notes) ?? mine
        }
        return w
    }

    static func languageRule(_ language: String?) -> String {
        guard let language else { return "Write in the language the meeting was mostly held in." }
        let name = MeetingLanguage.englishName(language)
        return "Write every field in \(name), whatever languages were spoken, translating by meaning; keep names, amounts and dates exact."
    }

    /// One pass over the whole meeting with Claude (through your Keel server or your own key).
    @MainActor
    private static func cloudWriteUp(_ text: String, instructions: String, mine: [String]) async -> MeetingWriteUp? {
        let user = (mine.isEmpty ? "" : "MY NOTES (rewrite each into a fuller sentence using the transcript, same order):\n" + mine.map { "- \($0)" }.joined(separator: "\n") + "\n\n")
            + "TRANSCRIPT ([mm:ss] marks when each part was said):\n" + String(text.prefix(150_000))
        guard let r = try? await AIRouter.shared.cloud.meetingNotes(system: instructions, user: user) else { return nil }
        var w = MeetingWriteUp(summary: r.summary)
        w.topics = r.topics.map { .init(title: $0.title, points: $0.points) }
        w.decisions = r.decisions
        w.questions = r.questions
        w.actions = r.actions.map { .init(task: $0.task, owner: $0.owner, due: LocalDay.date($0.due)) }
        w.enhancedNotes = mine.isEmpty ? [] : (r.enhancedNotes.isEmpty ? mine : r.enhancedNotes)
        return w
    }

    /// "Ask about this meeting": answers only from the transcript.
    @MainActor
    static func ask(_ question: String, transcript: String) async -> String {
        let prompt = """
        Answer the question using only this meeting transcript. Answer in the language of the question, whatever \
        language the meeting was in. Give names, numbers and dates exactly, and when it was said ([mm:ss]). \
        If the transcript doesn't say, answer "That wasn't discussed." in the question's language. Keep it to a few sentences.
        QUESTION: \(question)
        TRANSCRIPT:

        """
        if AIRouter.shared.cloudEnabled, let a = try? await AIRouter.shared.cloud.answer(prompt + transcript.suffix(120_000)) { return a }
        let sorry = "Keel couldn't answer that right now."
        let parts = pieces(transcript, limit: 6_000)
        if parts.count < 2 { return await AIRouter.shared.write(prompt + transcript) ?? sorry }
        // Too long for Apple Intelligence at once: it looks through every part, then answers from what it found.
        // (It used to be shown only the end, so anything said earlier "wasn't discussed".)
        var found: [String] = [], failed = 0
        for p in parts {
            let r = await AIRouter.shared.write("""
            From this part of a meeting transcript, copy the lines that help answer the question, with their [mm:ss] times and exact numbers. \
            Reply with only those lines, or NONE.
            QUESTION: \(question)
            PART:
            \(p)
            """)
            guard let r else { failed += 1; continue }
            let t = r.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !t.uppercased().hasPrefix("NONE") { found.append(String(t.prefix(1_500))) }
        }
        if failed == parts.count { return sorry }
        let note = failed > 0 ? " (Keel couldn't read part of the transcript just now, so this may be missing something.)" : ""
        guard !found.isEmpty else { return "That wasn't discussed." + note }
        return (await AIRouter.shared.write(prompt + found.joined(separator: "\n").prefix(8_000)) ?? sorry) + note
    }

    /// The transcript in parts, cut between lines where possible.
    nonisolated static func pieces(_ transcript: String, limit: Int) -> [String] {
        var out: [String] = [], current = ""
        for line in transcript.split(separator: "\n") {
            var rest = Substring(line)
            while !rest.isEmpty {
                let bit = rest.prefix(limit)
                if !current.isEmpty, current.count + bit.count > limit { out.append(current); current = "" }
                current += (current.isEmpty ? "" : "\n") + bit
                rest = rest.dropFirst(bit.count)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

// MARK: - Recorder screen

struct MeetingRecorderView: View {
    var target: Note? = nil
    /// Opened from the meeting nudge or Today's Record button: start listening right away.
    var autoStart = false
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var accounts: [MailAccount]
    @State private var recorder = MeetingRecorder.shared
    @State private var event: EKEvent?
    @State private var eventChosen = false          // linked to the page, or picked by you: never second-guessed
    @State private var candidates: [EKEvent] = []
    @State private var writing = false
    @State private var makeTasks = true
    @State private var savedNote: Note?
    @State private var result: MeetingWriteUp?
    @State private var pane = 0
    @State private var myNotes = ""
    @State private var sources: [String] = []
    @State private var compose: ComposeDraft?
    @State private var openNote: Note?
    @AppStorage(MeetingTemplate.key) private var templateRaw = MeetingTemplate.general.rawValue
    @AppStorage(MeetingEngine.key) private var engineRaw = MeetingEngine.auto.rawValue
    @AppStorage(SpeakerSplit.key) private var splitRaw = SpeakerSplit.balanced.rawValue
    @AppStorage(RoomMic.boostKey) private var roomBoost = true
    @State private var question = ""
    @State private var answers: [(q: String, a: String)] = []
    @State private var asking = false
    @State private var live = LiveTranslation()
    @State private var translating = false
    @AppStorage(MeetingLanguage.targetKey) private var translateTo = ""

    private var template: MeetingTemplate { MeetingTemplate(rawValue: templateRaw) ?? .general }
    /// Until the transcript is read, the screen just says "Meeting notes"; the real title comes from what was said.
    private var title: String { savedNote?.title ?? (target?.title.isEmpty == false ? target!.title : "Meeting notes") }

    var body: some View {
        VStack(spacing: DS.Space.m) {
            VStack(spacing: 4) {
                Text(title).font(DS.Font.title).multilineTextAlignment(.center)
                if result == nil {
                    Menu {
                        Section("Which meeting is this?") {
                            ForEach(candidates, id: \.calendarItemIdentifier) { e in
                                Button {
                                    event = e; eventChosen = true
                                } label: {
                                    Label("\(e.title ?? "Event") · \(e.startDate.formatted(date: .omitted, time: .shortened))",
                                          systemImage: event?.calendarItemIdentifier == e.calendarItemIdentifier ? "checkmark" : "calendar")
                                }
                            }
                        }
                        Button("Not a calendar event", systemImage: "calendar.badge.minus") { event = nil; eventChosen = true }
                    } label: {
                        HStack(spacing: 4) {
                            if let e = event {
                                Text("\(e.startDate.formatted(date: .omitted, time: .shortened))\((e.attendees ?? []).isEmpty ? "" : " · " + (e.attendees ?? []).compactMap(\.name).prefix(3).joined(separator: ", "))")
                                    .lineLimit(1)
                            } else {
                                Text("No calendar event · Keel names it from the conversation")
                            }
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .accessibilityLabel(event == nil ? "No calendar event. Choose the meeting" : "Linked to \(event?.title ?? ""). Change the meeting")
                } else if let e = event {
                    Text("\(e.startDate.formatted(date: .omitted, time: .shortened)) · \((e.attendees ?? []).compactMap(\.name).prefix(4).joined(separator: ", "))")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                }
                if result == nil {
                    Menu {
                        Picker("Meeting type", selection: $templateRaw) {
                            ForEach(MeetingTemplate.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) }
                        }
                        Picker("Transcription", selection: $engineRaw) {
                            ForEach(MeetingEngine.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.menu)
                        MeetingLanguagePickers()
                        Toggle("Room Mic Boost", systemImage: "mic.badge.plus", isOn: $roomBoost)
                        if WhisperLocal.shared.speakersOn {
                            Picker("Split speakers", systemImage: "person.2", selection: $splitRaw) {
                                ForEach(SpeakerSplit.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                            .pickerStyle(.menu)
                        }
                    } label: {
                        Label(template.title + (translateTo.isEmpty ? "" : " · to \(MeetingLanguage.name(translateTo))"), systemImage: template.icon).font(DS.Font.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(DS.Palette.accent.opacity(0.12), in: Capsule())
                    }
                    .accessibilityLabel("Meeting type: \(template.title). Changes how the notes are written")
                }
                if !sources.isEmpty {
                    Label("Using context: " + sources.joined(separator: ", "), systemImage: "lightbulb")
                        .font(.caption2).foregroundStyle(DS.Palette.accent).lineLimit(2).multilineTextAlignment(.center)
                }
            }

            if result == nil { controls }

            if let r = result {
                resultView(r)
            } else {
                Picker("", selection: $pane) { Text("Transcript").tag(0); Text("My notes").tag(1) }.pickerStyle(.segmented)
                if pane == 0 && !recorder.isRecording && !recorder.repairing {
                    speakerChips
                }
                if pane == 0, !translateTo.isEmpty, let need = live.needsDownload {
                    LanguageDownloadRow(source: need, target: translateTo) { live.retry(names: people) }
                }
                if pane == 0, !translateTo.isEmpty, !recorder.transcript.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            BilingualLines(lines: live.lines) { live.text(for: $0) }.padding()
                            Color.clear.frame(height: 1).id("end")
                        }
                        .background { PremiumSurface() }
                        .onChange(of: recorder.transcript) { proxy.scrollTo("end", anchor: .bottom) }
                    }
                } else if pane == 0 {
                    ScrollViewReader { proxy in
                        ScrollView {
                            Text(recorder.transcript.isEmpty ? ([.apple, .whisperLocal].contains(MeetingEngine.effective) ? "The transcript appears here as people talk. Everything stays on this iPhone." : "The transcript appears here as people talk. When you stop, \(MeetingEngine.effective.title) polishes it with your own key.") : recorder.transcript)
                                .font(DS.Font.body)
                                .foregroundStyle(recorder.transcript.isEmpty ? DS.Palette.inkSoft : DS.Palette.ink)
                                .frame(maxWidth: .infinity, alignment: .leading).padding().id("end")
                        }
                        .background { PremiumSurface() }
                        .onChange(of: recorder.transcript) { proxy.scrollTo("end", anchor: .bottom) }
                    }
                } else {
                    TextEditor(text: $myNotes)
                        .scrollContentBackground(.hidden).padding(8)
                        .background { PremiumSurface() }
                        .overlay(alignment: .topLeading) {
                            if myNotes.isEmpty {
                                Text("Jot quick notes, one per line. Keel fills in the details from the conversation.")
                                    .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).padding(14).allowsHitTesting(false)
                            }
                        }
                }
                if !recorder.isRecording && !recorder.transcript.isEmpty {
                    Toggle("Turn my action items into tasks", isOn: $makeTasks).font(DS.Font.body)
                    Button { Task { await writeUp() } } label: {
                        Label(recorder.repairing ? "Polishing the transcript…" : writing ? (translating ? "Writing and translating…" : "Writing up with context…") : "Write up meeting notes",
                              systemImage: recorder.repairing ? "waveform" : "lightbulb")
                            .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                            .background(DS.Palette.accent, in: Capsule()).foregroundStyle(.white)
                    }
                    .disabled(writing || recorder.repairing)
                }
            }
        }
        .padding()
        .navigationTitle("AI Meeting Notes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $compose) { ComposeView(draft: $0) }
        .navigationDestination(item: $openNote) { NoteEditor(note: $0) }
        .task {
            await CalendarService.shared.requestAccess()
            let now = Date()
            let at = recorder.startedAt ?? now
            if let id = target?.linkedEventId, let e = CalendarService.shared.store.event(withIdentifier: id) {
                event = e
                eventChosen = true
            } else if !eventChosen {
                event = MeetingEventMatcher.best(at: at)
            }
            candidates = MeetingEventMatcher.candidates(around: at)
            recorder.vocabulary = MeetingTranscribe.vocabulary(event: event)
            recorder.topic = event?.title ?? target?.title
            recorder.liveTitle = nil          // named from the transcript once it's written up, not from the calendar
            // A finished meeting from hours ago shouldn't leak into this one.
            if !recorder.isRecording, let s = recorder.startedAt, Date().timeIntervalSince(s) > 4 * 3600 { recorder.reset() }
            if autoStart && !recorder.isRecording && recorder.transcript.isEmpty {
                await recorder.start()
            }
            sources = MeetingContext.build(event: event, title: title, ctx: ctx).sources
            // A quick look at the web (company sites, invite links) so you can see what Keel will use.
            let web = await WebContext.gather(event: event, title: title, transcript: "", deep: false)
            sources += web.sources
        }
        .onChange(of: recorder.transcript, initial: true) { updateLive() }
        .onChange(of: translateTo) { updateLive() }
        .onChange(of: event?.calendarItemIdentifier) {
            recorder.vocabulary = MeetingTranscribe.vocabulary(event: event)
            recorder.topic = event?.title ?? target?.title
        }
        .onDisappear { if !recorder.isRecording { MeetingAutopilot.setRecording(false) } }   // keeps recording if you switch screens
    }

    /// Who's who: tap a speaker to give them a name (an attendee, you, or anyone).
    @ViewBuilder private var speakerChips: some View {
        let labels = MeetingTranscribe.speakerLabels(in: recorder.transcript)
        if !labels.isEmpty {
            SpeakerChipRow(labels: labels, names: attendeeNames) { recorder.renameSpeaker($0, to: $1) }
        }
    }

    private var attendeeNames: [String] {
        (event?.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name)
    }

    /// Their names as people say them: "Priya Shah" and "Priya".
    private var people: [String] {
        Array(Set(attendeeNames.flatMap { [$0] + $0.split(separator: " ").map(String.init) })).sorted { $0.count > $1.count }
    }

    private func updateLive() { live.update(recorder.transcript, to: translateTo.isEmpty ? nil : translateTo, names: people) }

    private var controls: some View {
        VStack(spacing: DS.Space.s) {
            HStack(spacing: DS.Space.l) {
                Button {
                    Task {
                        if recorder.isRecording { recorder.stop() } else {
                            let first = recorder.transcript.isEmpty
                            await recorder.start(resume: !first)
                        }
                    }
                } label: {
                    ZStack {
                        Circle().fill(recorder.isRecording ? Color.red : DS.Palette.accent).frame(width: 84, height: 84)
                            .shadow(color: (recorder.isRecording ? Color.red : DS.Palette.accent).opacity(0.4), radius: 14)
                        Image(systemName: recorder.isRecording ? "pause.fill" : (recorder.transcript.isEmpty ? "mic.fill" : "play.fill"))
                            .font(.system(size: 32)).foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .symbolEffect(.pulse, isActive: recorder.isRecording)
                .accessibilityLabel(recorder.isRecording ? "Pause recording" : (recorder.transcript.isEmpty ? "Start recording" : "Resume recording"))

                if !recorder.transcript.isEmpty || recorder.isRecording {
                    Button { Task { await endMeeting() } } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Circle().fill(DS.Palette.ink).frame(width: 60, height: 60)
                                Image(systemName: "stop.fill").font(.title2).foregroundStyle(DS.Palette.canvas)
                            }
                            Text("End").font(DS.Font.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(writing || recorder.repairing)
                    .accessibilityLabel("End meeting and write the notes")
                }
            }
            if let start = recorder.startedAt, recorder.isRecording {
                Text(start, style: .timer).font(DS.Font.headline.monospacedDigit()).foregroundStyle(.red)
            } else if !recorder.transcript.isEmpty {
                Text(recorder.repairing ? "Polishing the transcript from the full recording…" : writing ? "Writing your notes…" : "Paused. Tap play to keep going, or End to write the notes.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            if let err = recorder.error { Text(err).font(DS.Font.caption).foregroundStyle(.red).multilineTextAlignment(.center) }
        }
    }

    private func resultView(_ r: MeetingWriteUp) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                GlassCard(tint: DS.Palette.accent) { Text(r.summary).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
                if !r.actions.isEmpty {
                    Text("Action items").font(DS.Font.headline)
                    ForEach(Array(r.actions.enumerated()), id: \.offset) { _, a in
                        Label(Self.actionLine(a), systemImage: "checkmark.circle").font(.callout)
                    }
                }
                if !r.topics.isEmpty {
                    Text("Key discussion points").font(DS.Font.headline)
                    ForEach(Array(r.topics.enumerated()), id: \.offset) { _, t in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.title).font(.callout.weight(.semibold))
                            ForEach(Array(t.points.enumerated()), id: \.offset) { _, p in
                                Text("• " + p).font(.callout).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                    }
                }
                if !r.decisions.isEmpty {
                    Text("Decisions").font(DS.Font.headline)
                    ForEach(r.decisions, id: \.self) { Label($0, systemImage: "checkmark.seal").font(.callout) }
                }
                askSection
                HStack {
                    if let n = savedNote { Button { openNote = n } label: { Label("Open notes", systemImage: "doc.text") }.buttonStyle(.borderedProminent).tint(DS.Palette.accent) }
                    Menu {
                        ForEach(MeetingLanguage.targets, id: \.self) { t in
                            Button("In \(MeetingLanguage.name(t))") { Task { await recap(r, in: t) } }
                        }
                    } label: {
                        Label(translating ? "Translating…" : "Email recap", systemImage: "envelope")
                    } primaryAction: { compose = followUpDraft(r) }
                    .buttonStyle(.bordered).disabled(translating)
                    .accessibilityHint("Touch and hold to send it in another language")
                }
                .padding(.top, DS.Space.s)
            }
        }
    }

    /// Ask about this meeting: answers come only from what was said.
    private var askSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Ask about this meeting").font(DS.Font.headline)
            ForEach(Array(answers.enumerated()), id: \.offset) { _, qa in
                VStack(alignment: .leading, spacing: 4) {
                    Text(qa.q).font(.callout.weight(.semibold))
                    Text(qa.a).font(.callout).foregroundStyle(DS.Palette.inkSoft).textSelection(.enabled)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.elevated, in: .rect(cornerRadius: 14))
            }
            HStack {
                TextField("What did we decide about…?", text: $question, axis: .vertical).lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await askQuestion() } }
                Button { Task { await askQuestion() } } label: {
                    if asking { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                }
                .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || asking)
                .accessibilityLabel("Ask")
            }
        }
        .padding(.top, DS.Space.s)
    }

    private func askQuestion() async {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let blocks = savedNote?.blocks, let i = NoteTranslation.transcript(in: blocks), var text = blocks[i].body else { return }
        // On this device, the checked translation is the safer thing to read.
        if !AIRouter.shared.cloudEnabled, let t = blocks.first(where: { $0.kind == .toggle && $0.text.hasPrefix("Transcript in ") })?.body { text = t }
        asking = true; defer { asking = false }
        question = ""
        let a = await MeetingAI.ask(q, transcript: text)
        withAnimation(DS.spring) { answers.append((q, a)) }
    }

    static func actionLine(_ a: MeetingWriteUp.Action) -> String {
        var s = a.owner.isEmpty ? a.task : "\(a.owner): \(a.task)"
        if let d = a.due { s += " (due \(d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())))" }
        return s
    }

    /// Is this action mine? Unassigned, "me", or my own name from Keel Memory.
    private func isMine(_ a: MeetingWriteUp.Action) -> Bool {
        let owner = a.owner.lowercased().trimmingCharacters(in: .whitespaces)
        if owner.isEmpty || ["me", "i", "myself", "you"].contains(owner) { return true }
        let myName = KeelMemory.shared.facts.first { $0.lowercased().hasPrefix("call me ") }?.dropFirst(8).lowercased() ?? ""
        return !myName.isEmpty && owner.contains(myName.trimmingCharacters(in: .whitespaces))
    }

    /// Like ending a meeting in a meeting-notes app: stop, recover anything the live transcript missed, then write the notes.
    private func endMeeting() async {
        writing = true
        if recorder.isRecording { recorder.stop(repair: false) }
        await recorder.repairIfShort()
        writing = false
        guard !recorder.transcript.isEmpty else { return }
        await writeUp()
    }

    private func writeUp() async {
        writing = true; defer { writing = false }
        // Settle which meeting this was, using when recording actually started, then make sure the
        // conversation matches it (a call taken during a scheduled block shouldn't be named after the block).
        if !eventChosen {
            event = MeetingEventMatcher.best(at: recorder.startedAt ?? Date())
            if let e = event, !(await MeetingEventMatcher.confirm(e, transcript: recorder.transcript)) { event = nil }
        }
        let context = MeetingContext.build(event: event, title: title, ctx: ctx)
        // Web context: company sites, invite links, Wikipedia for recurring topics, and (with your own AI key) a live web search.
        let web = await WebContext.gather(event: event, title: title, transcript: recorder.transcript, deep: true)
        sources = context.sources + web.sources
        let fullContext = web.text.isEmpty ? context.text : context.text + "\nFROM THE WEB (background only; the meeting itself is the source of truth):\n" + web.text
        let said = recorder.transcript
        let language = MeetingLanguage.target
        translating = language != nil; defer { translating = false }
        let translation = MeetingTranslator.inBackground(said, to: language, names: people, topic: event?.title)
        let w = await MeetingAI.writeUp(said, context: fullContext, myNotes: myNotes, template: template, language: language,
                                        translated: { await translation?.value?.text })
        let translated = await translation?.value

        var blocks: [NoteBlock] = []
        // Header: when, who, how long, what kind of meeting.
        var meta: [String] = [(event?.startDate ?? recorder.startedAt ?? Date()).formatted(date: .abbreviated, time: .shortened)]
        let minutes = Int((recorder.recordedSeconds > 0 ? recorder.recordedSeconds : Date().timeIntervalSince(recorder.startedAt ?? Date())) / 60)
        if minutes > 0 { meta.append("\(minutes) min") }
        meta.append(template.title)
        if let names = event?.attendees?.compactMap(\.name), !names.isEmpty { meta.append(names.joined(separator: ", ")) }
        var header = NoteBlock(kind: .callout, text: meta.joined(separator: " · ")); header.icon = "🎙️"
        blocks.append(header)

        blocks.append(.init(kind: .heading2, text: "Summary"))
        blocks.append(.init(kind: .text, text: w.summary))
        if !w.actions.isEmpty {
            blocks.append(.init(kind: .heading2, text: "Action items"))
            blocks += w.actions.map { a in NoteBlock(kind: .todo, text: a.owner.isEmpty ? Self.actionLine(a) : "**\(a.owner)**: " + Self.actionLine(.init(task: a.task, owner: "", due: a.due))) }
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
        if !w.enhancedNotes.isEmpty {
            blocks.append(.init(kind: .heading2, text: "Your notes"))
            blocks += w.enhancedNotes.map { NoteBlock(kind: .bullet, text: $0) }
        }
        var transcriptBlock = NoteBlock(kind: .toggle, text: "Transcript")
        transcriptBlock.body = recorder.transcript
        transcriptBlock.collapsed = true
        blocks.append(.init(kind: .divider, text: ""))
        if let translated, let language { blocks.append(NoteTranslation.block(translated.text, target: language, untranslated: translated.untranslated)) }
        blocks.append(transcriptBlock)

        let note: Note
        if let target {
            note = target
            note.blocks += blocks
            if note.title.trimmingCharacters(in: .whitespaces).isEmpty {
                note.title = await MeetingTitler.title(event: event, summary: w.summary, topics: w.topics.map(\.title), transcript: recorder.transcript)
            }
        } else {
            let name = await MeetingTitler.title(event: event, summary: w.summary, topics: w.topics.map(\.title), transcript: recorder.transcript)
            note = Note(title: name, blocks: blocks)
            note.icon = "🎙️"
            ctx.insert(note)
        }
        note.linkedEventId = note.linkedEventId ?? event?.eventIdentifier
        note.aiSummary = w.summary
        note.updatedAt = Date()

        if makeTasks {
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
            for a in w.actions {
                let mine = isMine(a)
                let t = TaskItem(title: mine ? a.task : "Follow up with \(a.owner): \(a.task)", dueDate: a.due ?? tomorrow)
                t.sourceNoteId = note.id
                t.tags = ["meeting"]
                t.isWaitingOn = !mine
                ctx.insert(t)
                try? CalendarService.shared.push(t)
            }
        }
        savedNote = note
        let made = makeTasks ? w.actions.count : 0
        Handoff.shared.suggest("Notes ready: \(note.title)\(made > 0 ? " · \(made) task\(made == 1 ? "" : "s") added" : "")", action: "Send recap") {
            compose = followUpDraft(w)
        }
        result = w
        live.reset()
        recorder.finishMeeting()             // saved in the note; clear the recorder and its audio for next time
        Haptics.milestone()
    }

    /// The recap in the language of the people it's going to.
    private func recap(_ r: MeetingWriteUp, in language: String) async {
        translating = true; defer { translating = false }
        var d = followUpDraft(r)
        let lines = [d.subject] + d.body.components(separatedBy: "\n")
        let t = await MeetingTranslator.translate(lines, to: language, names: people)
        if !t.untranslated.isEmpty {
            UndoCenter.shared.notify(t.untranslated.count > lines.count / 3
                ? "Couldn't translate the recap into \(MeetingLanguage.name(language)), so it's as written" : "Check the recap: some lines couldn't be translated")
        }
        if t.untranslated.count <= lines.count / 3 { d.subject = t.texts[0]; d.body = t.texts.dropFirst().joined(separator: "\n") }
        compose = d
    }

    /// A ready-to-send recap for everyone who was there.
    private func followUpDraft(_ r: MeetingWriteUp) -> ComposeDraft {
        var d = ComposeDraft()
        let mine = Set(accounts.map { $0.address.lowercased() })
        d.to = (event?.attendees ?? []).compactMap { p -> String? in
            let email = p.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
            return mine.contains(email.lowercased()) || p.isCurrentUser ? nil : email
        }.joined(separator: ", ")
        d.subject = "Recap: \(title)"
        var body = "Hi all,\n\nThanks for today. Here's a quick recap.\n\n\(r.summary)\n"
        if !r.decisions.isEmpty { body += "\nDecisions\n" + r.decisions.map { "• \($0)" }.joined(separator: "\n") + "\n" }
        if !r.actions.isEmpty { body += "\nNext steps\n" + r.actions.map { "• \(Self.actionLine($0))" }.joined(separator: "\n") + "\n" }
        d.body = body
        return d
    }
}


// MARK: - Recovering a meeting that wasn't saved

/// If Keel was closed mid-meeting (iPhone ended it in the background, a crash, a flat battery), or a meeting was
/// stopped but never saved, its words were lost. Now they come back as a note: from the transcript Keel kept on
/// disk, or by reading the saved audio again. Only when nothing is recording and no meeting is open.
@MainActor
enum MeetingRecovery {
    static func runIfNeeded(ctx: ModelContext) async {
        let rec = MeetingRecorder.shared
        guard !rec.isRecording, rec.startedAt == nil else { return }
        let fm = FileManager.default
        let folder = MeetingRecorder.recordingsFolder
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let audio = files.filter { $0.pathExtension == "m4a" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let live = MeetingRecorder.liveFile
        let hasLive = fm.fileExists(atPath: live.path)
        guard hasLive || !audio.isEmpty else { return }

        var started = Date()
        var title = ""
        var text = ""
        if hasLive, let raw = try? String(contentsOf: live, encoding: .utf8) {
            let lines = raw.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            if let t = lines.first.flatMap(Double.init) { started = Date(timeIntervalSince1970: t) }
            if lines.count > 1 { title = lines[1] }
            if lines.count > 2 { text = lines[2] }
        }
        // The audio holds the whole meeting. Its re-read wins when it gives more words, or (like a normal stop)
        // when it knows who said what and isn't much shorter: the live copy has no labels, or only rough ones.
        let saved = MeetingWords.count(text)
        if !audio.isEmpty, let full = await MeetingTranscribe.fullPass(parts: audio, vocabulary: [], topic: title.isEmpty ? nil : title),
           Self.better(full, than: text, savedWords: saved) {
            text = full
        } else if let recognizer = SFSpeechRecognizer(locale: MeetingLanguage.locale), !audio.isEmpty {
            var pieces: [String] = []
            for url in audio { pieces.append(await MeetingRecorder.transcribeFile(url, recognizer: recognizer)) }
            let heard = pieces.filter { !$0.isEmpty }.joined(separator: " ")
            if MeetingWords.count(heard) > saved { text = heard }
        }
        guard rec.startedAt == nil, !rec.isRecording else { return }      // a new meeting began meanwhile
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty {
            // Nothing readable. Keep the audio a week in case it can be read later, then let it go.
            let old = audio.filter { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()) < Date().addingTimeInterval(-7 * 86_400) }
            for u in old { try? fm.removeItem(at: u) }
            if audio.count == old.count { try? fm.removeItem(at: live) }
            return
        }
        let name = (title.isEmpty ? "Recovered meeting" : title) + " · " + started.formatted(date: .abbreviated, time: .shortened)
        var intro = "Keel recovered this meeting: it was still recording, or wasn't saved, when Keel closed."
        if !MeetingTranscribe.speakerLabels(in: body).isEmpty {
            intro += " Who spoke is labelled Speaker 1, Speaker 2…: tap a speaker above to name them."
        }
        var blocks = [NoteBlock(kind: .callout, text: intro)]
        blocks += body.split(separator: "\n").map { NoteBlock(kind: .text, text: String($0)) }
        let note = Note(title: name, blocks: blocks)
        note.folder = "Meetings"
        ctx.insert(note)
        try? ctx.save()
        for u in audio { try? fm.removeItem(at: u) }
        try? fm.removeItem(at: live)
        UndoCenter.shared.notify("Recovered an unsaved meeting: “\(name)” in Notes › Meetings")
    }

    /// The re-read beats the saved live transcript: more words, or labelled speakers at 70% of the words or more.
    static func better(_ full: String, than saved: String, savedWords: Int) -> Bool {
        let words = MeetingWords.count(full)
        if words > savedWords { return true }
        let labelled = !MeetingTranscribe.speakerLabels(in: full).isEmpty
        return labelled && Double(words) >= Double(savedWords) * 0.7
    }
}
