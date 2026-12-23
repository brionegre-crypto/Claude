import SwiftUI
import AVFoundation
import HealthKit

// MARK: - Guided meditation
//
// Short sessions, written for Keel and read aloud by a voice on the device: nothing to download, and nothing leaves
// the phone. Every script stretches or shrinks to the length you pick, because the quiet between the lines is what
// changes, not the words.

struct Meditation: Identifiable, Hashable {
    enum Shelf: String, CaseIterable, Identifiable {
        case settle, focus, sleep
        var id: String { rawValue }
        var title: String { switch self { case .settle: "Settle"; case .focus: "Before you focus"; case .sleep: "Wind down" } }
    }
    struct Line: Hashable {
        /// Where it falls in the session, 0 (start) to 1 (end).
        let at: Double
        let text: String
    }

    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let shelf: Shelf
    let minutes: [Int]
    let sound: FocusSound.Kind
    let lines: [Line]
    /// Sleep sessions end by fading out, with no bell and nothing said.
    var endsQuietly: Bool { shelf == .sleep }

    // MARK: Timing

    struct Cue: Equatable { let time: Double; let text: String }

    /// How long a line takes to say at the slow pace used here, with a breath after it.
    static func spoken(_ text: String) -> Double { Double(text.split(separator: " ").count) / 1.9 + 1.5 }

    /// When each line is said in a session of this many seconds. A line never starts before the last one has
    /// finished; in a short session, lines that no longer fit are left out rather than rushed (the last always stays).
    func cues(seconds: Double) -> [Cue] {
        guard let last = lines.last else { return [] }
        let closing = max(0, min(last.at * seconds, seconds - Self.spoken(last.text) - 3))
        var out: [Cue] = []
        var free = 2.0
        for line in lines.dropLast() {
            let start = max(line.at * seconds, free)
            let end = start + Self.spoken(line.text)
            guard end + 3 <= closing else { continue }
            out.append(Cue(time: start, text: line.text))
            free = end + 3
        }
        out.append(Cue(time: closing, text: last.text))
        return out
    }

    static func find(_ id: String) -> Meditation? { all.first(where: { $0.id == id }) }

    // MARK: The sessions

    static let all: [Meditation] = [
        Meditation(id: "minute", title: "One quiet minute", subtitle: "When there's no time to stop", icon: "circle.dotted", shelf: .settle, minutes: [1, 2], sound: .calmMusic, lines: [
            Line(at: 0, text: "Stop where you are. Let your shoulders drop."),
            Line(at: 0.25, text: "Breathe in through your nose. And a long breath out."),
            Line(at: 0.55, text: "Again. In, and slowly out."),
            Line(at: 0.9, text: "That's enough. Carry on, a little slower."),
        ]),
        Meditation(id: "breath", title: "Follow the breath", subtitle: "The simplest one, and a good first one", icon: "wind", shelf: .settle, minutes: [3, 5, 10, 15], sound: .calmMusic, lines: [
            Line(at: 0, text: "Sit or lie in a way you can hold without effort. Close your eyes, or let them rest on one spot."),
            Line(at: 0.09, text: "Take one deeper breath in. And let it all go."),
            Line(at: 0.16, text: "Now let your breathing do whatever it wants. You don't have to steer it."),
            Line(at: 0.24, text: "Find the place you feel it most. Your nose, your chest, or your belly. Rest your attention there."),
            Line(at: 0.38, text: "Your mind will wander. That isn't a mistake. Noticing it is the whole exercise."),
            Line(at: 0.5, text: "Wherever you've got to, come back to the next breath."),
            Line(at: 0.63, text: "If it helps, count. One on the way out, two on the next, up to five, and start again."),
            Line(at: 0.77, text: "Still here. Just this breath."),
            Line(at: 0.88, text: "Let go of the counting. Feel the weight of your body, and the sounds around you."),
            Line(at: 0.95, text: "When you're ready, open your eyes. You can take this with you."),
        ]),
        Meditation(id: "restless", title: "For a busy mind", subtitle: "Moves often, so there's less to drift from", icon: "tornado", shelf: .settle, minutes: [3, 5, 8], sound: .unwind, lines: [
            Line(at: 0, text: "You don't need to be calm for this. Bring the noise with you."),
            Line(at: 0.07, text: "Press both feet into the floor. Hold. And let go."),
            Line(at: 0.15, text: "Make two fists. Tight. Tighter. And open your hands."),
            Line(at: 0.23, text: "Listen for the furthest sound you can hear."),
            Line(at: 0.32, text: "Now the closest one."),
            Line(at: 0.4, text: "Feel where your clothes touch your skin."),
            Line(at: 0.48, text: "Look around slowly, if you like. Find three things that are blue."),
            Line(at: 0.58, text: "A breath in. And a longer one out."),
            Line(at: 0.67, text: "If a thought is shouting, give it a one-word name. Planning. Worrying. Remembering. Then let it stand there."),
            Line(at: 0.8, text: "One more. In. And slowly out."),
            Line(at: 0.92, text: "Notice what's changed, even a little. That's all we came for."),
        ]),
        Meditation(id: "body", title: "Body scan", subtitle: "Head to toe, letting go as you pass", icon: "figure.mind.and.body", shelf: .settle, minutes: [5, 10, 20], sound: .calmMusic, lines: [
            Line(at: 0, text: "Lie down if you can. Let whatever is under you take your full weight."),
            Line(at: 0.08, text: "Bring your attention to the top of your head. Your forehead. Let it smooth out."),
            Line(at: 0.16, text: "Your eyes. Your jaw. Let your teeth part a little."),
            Line(at: 0.24, text: "Your neck and shoulders. They've been holding something all day. They can put it down."),
            Line(at: 0.33, text: "Down your arms, past your elbows, into your hands. Each finger, one at a time."),
            Line(at: 0.43, text: "Your chest. Feel it rise and fall by itself."),
            Line(at: 0.51, text: "Your belly. Let it be soft."),
            Line(at: 0.59, text: "Your back, all the way down. Feel every place it touches what's beneath you."),
            Line(at: 0.68, text: "Your hips. Your thighs. Heavy."),
            Line(at: 0.76, text: "Your knees, your calves, your feet. Right to the ends of your toes."),
            Line(at: 0.85, text: "Now all of you at once. One body, resting."),
            Line(at: 0.95, text: "Wiggle your fingers and toes. Come back when you want to."),
        ]),
        Meditation(id: "kind", title: "Go easy on yourself", subtitle: "For after a hard day, or a mistake", icon: "heart", shelf: .settle, minutes: [5, 10], sound: .calmMusic, lines: [
            Line(at: 0, text: "Settle in. Put a hand on your chest if that feels all right."),
            Line(at: 0.1, text: "Think of what's been heavy today. You don't have to fix it. Just admit it's there."),
            Line(at: 0.22, text: "Say to yourself: this is hard. And lots of people have hard days."),
            Line(at: 0.34, text: "Now picture a friend who'd had the same day. What would you say to them?"),
            Line(at: 0.48, text: "Say it to yourself, in the same voice."),
            Line(at: 0.6, text: "May I be patient with myself. May I get some rest."),
            Line(at: 0.73, text: "If it feels strange, that's fine. Let the words be there anyway."),
            Line(at: 0.84, text: "One slow breath in. And out."),
            Line(at: 0.94, text: "Take one kind thing from this into the next hour."),
        ]),
        Meditation(id: "ready", title: "Ready to start", subtitle: "Two minutes between you and the hard thing", icon: "scope", shelf: .focus, minutes: [2, 3, 5], sound: .brown, lines: [
            Line(at: 0, text: "Put everything down for a moment. Feet on the floor."),
            Line(at: 0.14, text: "Breathe in. And out, longer than you breathed in."),
            Line(at: 0.28, text: "Think of the one thing you're about to do. Only the first step of it."),
            Line(at: 0.46, text: "Picture yourself doing that first step. Where your hands are. What's on the screen, or the table."),
            Line(at: 0.64, text: "Everything else can wait. It will still be there, and it isn't yours right now."),
            Line(at: 0.78, text: "One more breath. In. And out."),
            Line(at: 0.9, text: "Open your eyes, and begin with that first step."),
        ]),
        Meditation(id: "reset", title: "Between two things", subtitle: "Put one down before you pick up the next", icon: "arrow.left.arrow.right", shelf: .focus, minutes: [2, 3], sound: .rain, lines: [
            Line(at: 0, text: "That's done, or it's done for now. Sit back."),
            Line(at: 0.16, text: "Let the last thing play out in your head. If something's unfinished, name it once. It's noted."),
            Line(at: 0.38, text: "Roll your shoulders. Look at something far away."),
            Line(at: 0.55, text: "Breathe in. And a long breath out."),
            Line(at: 0.72, text: "Now, what's next? Just its name."),
            Line(at: 0.9, text: "Good. Go to that, and leave the rest here."),
        ]),
        Meditation(id: "winddown", title: "Put the day down", subtitle: "For the hour before bed", icon: "moon", shelf: .sleep, minutes: [5, 10, 15], sound: .drift, lines: [
            Line(at: 0, text: "The day is over. Nothing more is needed from you."),
            Line(at: 0.09, text: "Get comfortable. Let the pillow hold your head."),
            Line(at: 0.18, text: "Breathe in gently. And let the breath out be the longer one."),
            Line(at: 0.29, text: "Go back through today, quickly, like flicking through photos. Don't stop on any of them."),
            Line(at: 0.42, text: "If something wants to be solved, tell it: tomorrow."),
            Line(at: 0.54, text: "Let your face go soft. Your hands. Your legs."),
            Line(at: 0.66, text: "In. And slowly out."),
            Line(at: 0.8, text: "You're allowed to stop listening now. Rest."),
        ]),
        Meditation(id: "harbor", title: "The quiet harbor", subtitle: "A slow story to fall asleep to", icon: "sailboat", shelf: .sleep, minutes: [10, 20, 30], sound: .ocean, lines: [
            Line(at: 0, text: "Close your eyes. This story has no ending you need to stay awake for."),
            Line(at: 0.04, text: "It's evening in a small harbor. The last boats have come in, and the water has gone flat and dark."),
            Line(at: 0.11, text: "You're walking along the wall, slowly. The stone is still warm from the day."),
            Line(at: 0.18, text: "There are ropes coiled on the ground, and nets hung up to dry. Someone has left a lamp lit in a window."),
            Line(at: 0.26, text: "You come to a boat you know. It moves a little as you step on, and then it settles."),
            Line(at: 0.34, text: "Inside there's a low bed, and a thick blanket. You lie down, and pull it up to your chin."),
            Line(at: 0.42, text: "The water taps the side of the boat. It has nothing to tell you."),
            Line(at: 0.5, text: "Somewhere along the wall, a rope creaks. And goes quiet."),
            Line(at: 0.58, text: "Up and down, very slightly. The whole harbor is breathing."),
            Line(at: 0.67, text: "One by one, the windows go dark."),
            Line(at: 0.76, text: "The boat is tied up safely. There's nowhere to go tonight."),
            Line(at: 0.86, text: "Sleep well."),
        ]),
    ]
}

// MARK: - Playing one

@MainActor @Observable
final class MeditationPlayer {
    enum Phase: Equatable { case ready, playing, paused, finished }

    static let voiceKey = "meditate.voice"           // read aloud (default on)
    static let soundKey = "meditate.sound."          // + session id: the sound you chose for it

    private(set) var phase: Phase = .ready
    private(set) var elapsed = 0.0
    private(set) var line = ""
    private(set) var total = 300.0

    private var session: Meditation?
    private var cues: [Meditation.Cue] = []
    private var nextCue = 0
    private var began = Date()                       // when this stretch of playing started
    private var before = 0.0                         // seconds played before the last pause
    private var startedAt = Date()
    private var ticker: Task<Void, Never>?
    private var sound: FocusSound.Kind = .off
    private var logged = false
    private let synth = AVSpeechSynthesizer()

    func start(_ m: Meditation, minutes: Int, sound: FocusSound.Kind) {
        session = m
        total = Double(minutes * 60)
        cues = m.cues(seconds: total)
        nextCue = 0; before = 0; elapsed = 0; line = ""
        logged = false
        self.sound = sound
        startedAt = Date()
        run()
    }

    func pause() {
        guard phase == .playing else { return }
        before = clock
        phase = .paused
        ticker?.cancel()
        synth.pauseSpeaking(at: .word)
        FocusSound.shared.fadeOut(over: 0.8)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func resume() {
        guard phase == .paused else { return }
        run()
        synth.continueSpeaking()
    }

    /// Leaving early still counts: the minutes you did are logged.
    func stop() {
        guard phase == .playing || phase == .paused else { return }
        if phase == .playing { before = clock }
        close(fade: 1)
        phase = .ready
    }

    private var clock: Double { before + Date().timeIntervalSince(began) }

    private func run() {
        began = Date()
        phase = .playing
        UIApplication.shared.isIdleTimerDisabled = true
        if sound != .off {
            FocusSound.shared.play(sound, level: 0.7)
        } else {
            FocusSound.shared.stop()
            // The voice alone still needs to be heard with the ringer switched off.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func tick() {
        guard phase == .playing else { return }
        let now = min(total, clock)
        // Whole seconds are all the screen shows, so it only redraws once a second.
        if now.rounded(.down) != elapsed { elapsed = now.rounded(.down) }
        var due: Meditation.Cue?
        while nextCue < cues.count, cues[nextCue].time <= now { due = cues[nextCue]; nextCue += 1 }
        if let due {
            withAnimation(.easeInOut(duration: 0.8)) { line = due.text }
            speak(due.text)
        }
        if now >= total {
            before = total
            let quiet = session?.endsQuietly ?? false
            close(fade: quiet ? 25 : 4)
            if !quiet { Haptics.success() }
            withAnimation { phase = .finished }
        }
    }

    private func close(fade: Double) {
        ticker?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        if synth.isSpeaking { synth.stopSpeaking(at: .word) }
        // A focus session running underneath gets its own sound back.
        let focus = FocusSound.Kind(rawValue: UserDefaults.standard.string(forKey: "focus.sound") ?? "off") ?? .off
        if ShutdownManager.shared.active != nil, focus != .off { FocusSound.shared.play(focus) } else { FocusSound.shared.fadeOut(over: fade) }
        guard !logged, let session else { return }
        logged = true
        MindfulLog.meditated(session.title, seconds: Int(before), at: startedAt)
    }

    private func speak(_ text: String) {
        guard UserDefaults.standard.object(forKey: Self.voiceKey) as? Bool ?? true else { return }
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.8
        u.pitchMultiplier = 0.95
        synth.speak(u)
    }

    /// The best English voice on this device: Premium, then Enhanced, then the ordinary one.
    static let voice: AVSpeechSynthesisVoice? = {
        let mine = AVSpeechSynthesisVoice.currentLanguageCode()
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        let better = english.filter { $0.quality != .default }
        let ranked = better.sorted { a, b in
            if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
            return a.language == mine && b.language != mine
        }
        return ranked.first ?? AVSpeechSynthesisVoice(language: mine.hasPrefix("en") ? mine : "en-US")
    }()
}

// MARK: - Mindful minutes

@MainActor
enum MindfulLog {
    static let prefix = "Meditated"
    static let healthKey = "meditate.health"         // this device's choice: also write to Apple Health

    static func meditated(_ title: String, seconds: Int, at start: Date) {
        guard seconds >= 20 else { return }
        let mins = max(1, Int((Double(seconds) / 60).rounded()))
        DailyLog.add(LogEvent(date: start, kind: .breathe, title: "\(prefix) for \(mins) min", detail: title, source: "iPhone"))
        saveToHealth(seconds: seconds, at: start)
    }

    static func saveToHealth(seconds: Int, at start: Date) {
        guard seconds >= 20, UserDefaults.standard.bool(forKey: healthKey), HKHealthStore.isHealthDataAvailable(), !KeelRuntime.isTesting else { return }
        let sample = HKCategorySample(type: HKCategoryType(.mindfulSession), value: HKCategoryValue.notApplicable.rawValue,
                                      start: start, end: start.addingTimeInterval(Double(seconds)))
        Task { try? await HKHealthStore().save(sample) }
    }

    /// Asks once, when you turn it on.
    static func allowHealth() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await HKHealthStore().requestAuthorization(toShare: [HKCategoryType(.mindfulSession)], read: [])
    }

    /// This week's sessions and minutes. A count, not a streak: a missed day costs nothing.
    static func week(_ events: [LogEvent], now: Date = Date()) -> (sessions: Int, minutes: Int) {
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let mine = events.filter { $0.title.hasPrefix(prefix) && $0.date >= start && $0.date <= now }
        let minutes = mine.reduce(0) { sum, e in sum + (e.title.split(separator: " ").compactMap { Int($0) }.first ?? 0) }
        return (mine.count, minutes)
    }
}

// MARK: - Choosing one

struct MeditateView: View {
    @State private var week: (sessions: Int, minutes: Int) = (0, 0)
    @AppStorage(MeditationPlayer.voiceKey) private var voice = true
    @AppStorage(MindfulLog.healthKey) private var health = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                if week.sessions > 0 {
                    Text("This week: \(week.sessions) session\(week.sessions == 1 ? "" : "s"), \(week.minutes) min")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                ForEach(Meditation.Shelf.allCases) { shelf in
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text(shelf.title).font(DS.Font.headline)
                        ForEach(Meditation.all.filter { $0.shelf == shelf }) { m in
                            NavigationLink { LazyView(MeditationSessionView(session: m)) } label: { row(m) }.buttonStyle(.plain)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Toggle("Read aloud", isOn: $voice)
                    Toggle("Save mindful minutes to Apple Health", isOn: $health)
                        .onChange(of: health) { _, on in if on { Task { await MindfulLog.allowHealth() } } }
                    Text("For a more natural voice, download a Premium or Enhanced English one in iOS Settings → Accessibility, under the spoken content voices. Keel uses the best one it finds.")
                        .font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                }
                .font(DS.Font.body)
                .padding(DS.Space.m)
                .background { PremiumSurface() }
            }
            .padding(DS.Space.m)
        }
        .navigationTitle("Meditate")
        .onAppear { week = MindfulLog.week(DailyLog.events) }
    }

    private func row(_ m: Meditation) -> some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: m.icon).font(.title3).foregroundStyle(DS.Palette.calm).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title).font(DS.Font.body.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                Text(m.subtitle).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer(minLength: 0)
            Text("\(m.minutes.first ?? 1)–\(m.minutes.last ?? 1) min").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
        }
        .padding(DS.Space.m)
        .background { PremiumSurface() }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - During one

struct MeditationSessionView: View {
    let session: Meditation
    @State private var player = MeditationPlayer()
    @State private var minutes = 0
    @State private var sound: FocusSound.Kind = .off
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: DS.Space.l) {
            Spacer(minLength: 0)
            switch player.phase {
            case .ready: setup
            case .playing, .paused: playing
            case .finished: finished
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [DS.Palette.calm.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard minutes == 0 else { return }
            minutes = session.minutes[min(1, session.minutes.count - 1)]
            let saved = UserDefaults.standard.string(forKey: MeditationPlayer.soundKey + session.id)
            sound = saved.flatMap { FocusSound.Kind(rawValue: $0) } ?? session.sound
        }
        .onDisappear { player.stop() }
    }

    private var setup: some View {
        VStack(spacing: DS.Space.l) {
            Image(systemName: session.icon).font(.system(size: 54)).foregroundStyle(DS.Palette.calm)
            Text(session.subtitle).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
            Picker("Length", selection: $minutes) {
                ForEach(session.minutes, id: \.self) { Text("\($0) min").tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Label("Sound", systemImage: "waveform")
                Spacer()
                Picker("Sound", selection: $sound) {
                    Text("None").tag(FocusSound.Kind.off)
                    ForEach(FocusSound.Kind.restful) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .onChange(of: sound) { _, new in UserDefaults.standard.set(new.rawValue, forKey: MeditationPlayer.soundKey + session.id) }
            }
            Button { player.start(session, minutes: minutes, sound: sound); Haptics.tap() } label: {
                Text("Begin").font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).tint(DS.Palette.calm)
            Text(sound == .off ? "With no sound chosen, keep Keel open: the voice stops if you lock the screen." : "You can lock the screen; it keeps going.")
                .font(.caption2).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
        }
    }

    private var playing: some View {
        VStack(spacing: DS.Space.xl) {
            ZStack {
                Circle().stroke(DS.Palette.calm.opacity(0.15), lineWidth: 6)
                Circle().trim(from: 0, to: min(1, player.elapsed / max(1, player.total)))
                    .stroke(DS.Palette.calm, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(still ? nil : .linear(duration: 1), value: player.elapsed)
                Text(left).font(.title2.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
            }
            .frame(width: 190, height: 190)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(left) left")
            Text(player.line)
                .font(.title3).multilineTextAlignment(.center).foregroundStyle(DS.Palette.ink)
                .frame(minHeight: 120, alignment: .top)
                .id(player.line)
                .transition(.opacity)
            HStack(spacing: DS.Space.l) {
                Button { if player.phase == .paused { player.resume() } else { player.pause() }; Haptics.tap() } label: {
                    Image(systemName: player.phase == .paused ? "play.fill" : "pause.fill").font(.title2).frame(width: 64, height: 64)
                        .background(DS.Palette.calm.opacity(0.18), in: Circle())
                }
                .accessibilityLabel(player.phase == .paused ? "Continue" : "Pause")
                Button("End") { player.stop() }.font(DS.Font.body)
            }
            .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
        }
    }

    private var finished: some View {
        VStack(spacing: DS.Space.m) {
            Image(systemName: "checkmark.circle").font(.system(size: 54)).foregroundStyle(DS.Palette.calm)
            Text("Done").font(DS.Font.title)
            Text("It's in today's log.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            Button("Again") { player.start(session, minutes: minutes, sound: sound) }.buttonStyle(.bordered)
        }
    }

    private var left: String {
        let s = max(0, Int(player.total - player.elapsed))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Breathing patterns

struct BreathPattern: Identifiable, Hashable {
    struct Step: Hashable { let label: String; let seconds: Double; let size: Double }     // size: 0 small, 1 full
    let id: String
    let title: String
    let about: String
    let steps: [Step]

    var cycle: Double { steps.reduce(0) { $0 + $1.seconds } }
    /// Whole rounds that come closest to this many minutes.
    func rounds(minutes: Int) -> Int { max(1, Int((Double(minutes) * 60 / cycle).rounded())) }

    static let all: [BreathPattern] = [
        BreathPattern(id: "box", title: "Box", about: "In 4 · hold 4 · out 4 · hold 4", steps: [
            Step(label: "Breathe in", seconds: 4, size: 1), Step(label: "Hold", seconds: 4, size: 1),
            Step(label: "Breathe out", seconds: 4, size: 0), Step(label: "Hold", seconds: 4, size: 0)]),
        BreathPattern(id: "even", title: "Slow and even", about: "In 5 · out 5, about six breaths a minute", steps: [
            Step(label: "Breathe in", seconds: 5, size: 1), Step(label: "Breathe out", seconds: 5, size: 0)]),
        BreathPattern(id: "sigh", title: "Double sigh", about: "In · a sip more · a long breath out", steps: [
            Step(label: "Breathe in", seconds: 3, size: 0.8), Step(label: "And a sip more", seconds: 1.5, size: 1),
            Step(label: "Long breath out", seconds: 7, size: 0)]),
        BreathPattern(id: "478", title: "4-7-8", about: "In 4 · hold 7 · out 8, often used before sleep", steps: [
            Step(label: "Breathe in", seconds: 4, size: 1), Step(label: "Hold", seconds: 7, size: 1),
            Step(label: "Breathe out", seconds: 8, size: 0)]),
    ]
    static func find(_ id: String) -> BreathPattern { all.first(where: { $0.id == id }) ?? all[0] }
}
