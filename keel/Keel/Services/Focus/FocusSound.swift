import AVFoundation
import UIKit
import CoreAudioTypes
#if canImport(CoreAudio)
import CoreAudio        // where the Mac keeps UnsafeMutableAudioBufferListPointer
#endif

/// Sounds made on the device (no downloads): noise, weather, and slow music that never repeats the same way twice.
@MainActor
final class FocusSound {
    static let shared = FocusSound()

    enum Kind: String, CaseIterable, Identifiable {
        case off, boostMusic, boost, brown, pink, white, ocean, rain, fan, calmMusic, unwind, drift
        var id: String { rawValue }
        var label: String {
            switch self {
            case .off: "Off"
            case .ocean: "Ocean waves"
            case .rain: "Rain"
            case .fan: "Fan"
            case .boost: "Boost noise (ADHD)"
            case .boostMusic: "Boost music (ADHD)"
            case .calmMusic: "Calm music"
            case .unwind: "Unwind (breathe along)"
            case .drift: "Drift (deep and dark)"
            default: rawValue.capitalized + " noise"
            }
        }
        /// Pulses quickly to keep you alert: right for work, wrong for bed.
        var isBoost: Bool { self == .boost || self == .boostMusic }
        /// Sounds that suit resting, meditating and falling asleep.
        static var restful: [Kind] { allCases.filter { $0 != .off && !$0.isBoost } }
    }

    /// How deep the Boost pulse goes. People differ, so it's yours to set.
    enum Strength: Int, CaseIterable, Identifiable {
        case gentle, medium, strong
        static let key = "focus.boost.strength"
        var id: Int { rawValue }
        var label: String { switch self { case .gentle: "Gentle"; case .medium: "Medium"; case .strong: "Strong" } }
        /// How much of the loudness each pulse takes away (0...1).
        var depth: Float { switch self { case .gentle: 0.35; case .medium: 0.64; case .strong: 0.88 } }
        static var current: Strength { Strength(rawValue: UserDefaults.standard.object(forKey: key) as? Int ?? 1) ?? .medium }
    }

    /// Audio-thread state (kept off the main actor; only the render block touches it).
    private final class Generator: @unchecked Sendable {
        var kind: Kind = .brown
        var brown: Float = 0
        var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
        var phase: Double = 0
        var sampleRate: Double = 44_100
        var volume: Float = 0.35
        var drop: Float = 0          // rain: the current droplet, fading out
        var low: Float = 0           // fan: a smooth low hum
        var depth: Float = 0.64      // how deep the Boost pulse goes
        var gain: Float = 0          // fades in and out, so starting and stopping never clicks
        var target: Float = 1
        var step: Float = 1 / 44_100

        // Music: four soft voices holding a chord, gliding to the next one every 16 seconds.
        private static let chords: [(Double, Double, Double, Double)] = [
            (110.00, 164.81, 246.94, 277.18),      // A  E  B  C♯
            (92.50, 138.59, 220.00, 329.63),       // F♯ C♯ A  E
            (146.83, 220.00, 277.18, 329.63),      // D  A  C♯ E
            (123.47, 185.00, 220.00, 293.66),      // B  F♯ A  D
            (82.41, 164.81, 207.65, 246.94),       // E  E  G♯ B
        ]
        private var chord = 0, chordTime = 0.0
        private var f0 = 110.0, f1 = 164.81, f2 = 246.94, f3 = 277.18
        private var p0 = 0.0, p1 = 0.0, p2 = 0.0, p3 = 0.0, wave = 0.0

        private func voice(_ p: inout Double, _ f: Double) -> Double {
            p += f / sampleRate
            if p >= 1 { p -= 1 }
            let a = 2 * Double.pi * p
            return sin(a) + 0.28 * sin(2 * a) + 0.08 * sin(3 * a)
        }

        private func music() -> Float {
            chordTime += 1 / sampleRate
            if chordTime > 16 {
                chordTime = 0
                // Usually the next chord, sometimes a jump: it wanders instead of looping.
                chord = (chord + (Int.random(in: 0..<4) == 0 ? 2 : 1)) % Self.chords.count
            }
            let c = Self.chords[chord], glide = 1.2 / sampleRate
            f0 += (c.0 - f0) * glide; f1 += (c.1 - f1) * glide; f2 += (c.2 - f2) * glide; f3 += (c.3 - f3) * glide
            wave += 1 / sampleRate
            // Each voice swells on its own slow clock, so the mix keeps shifting.
            let v0 = voice(&p0, f0) * (0.75 + 0.25 * sin(wave * 0.21))
            let v1 = voice(&p1, f1) * (0.55 + 0.35 * sin(wave * 0.13 + 1))
            let v2 = voice(&p2, f2) * (0.40 + 0.30 * sin(wave * 0.17 + 2))
            let v3 = voice(&p3, f3) * (0.34 + 0.28 * sin(wave * 0.11 + 4))
            return Float((v0 + v1 + v2 + v3) * 0.2)
        }

        /// 16 pulses a second (the beta range).
        private func pulse() -> Float {
            phase += 1 / sampleRate
            if phase >= 1 { phase -= 1 }
            return 1 - depth * 0.5 * (1 + Float(sin(2 * Double.pi * 16 * phase)))
        }

        func sample() -> Float {
            if gain < target { gain = min(target, gain + step) } else if gain > target { gain = max(target, gain - step) }
            return next() * gain
        }

        private func next() -> Float {
            let white = Float.random(in: -1...1)
            switch kind {
            case .white, .off:
                return white * 0.5
            case .brown:
                brown = (brown + 0.02 * white) / 1.02
                return brown * 3.5
            case .boost:
                // Brain.fm's idea, made on the phone: a warm noise bed whose loudness pulses quickly (16 times a
                // second, in the beta range linked to focus), not slow enough to notice as a rhythm.
                brown = (brown + 0.02 * white) / 1.02
                b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759
                let bed = brown * 2.6 + (b0 + b1) * 0.25
                return bed * pulse()
            case .boostMusic:
                // The same quick pulse under slow chords, with a little warm noise to fill the gaps.
                brown = (brown + 0.02 * white) / 1.02
                return (music() + brown * 0.7) * pulse()
            case .calmMusic:
                return music()
            case .unwind:
                // Warm noise that rises for 4 seconds and falls for 6: about six slow breaths a minute.
                brown = (brown + 0.02 * white) / 1.02
                phase += 1 / sampleRate
                if phase >= 10 { phase -= 10 }
                let rising = phase < 4
                let x = rising ? phase / 4 : 1 - (phase - 4) / 6
                return brown * 4 * Float(0.25 + 0.75 * (0.5 - 0.5 * cos(Double.pi * x)))
            case .drift:
                // Brown noise with nearly everything above a rumble taken off, drifting very slowly.
                brown = (brown + 0.02 * white) / 1.02
                low += (brown - low) * 0.025
                phase += 1 / sampleRate
                if phase >= 40 { phase -= 40 }
                return low * Float(6.5 + 1.2 * sin(2 * Double.pi * phase / 40))
            case .fan:
                // Brown noise smoothed again: a steady, soft whoosh like a fan across the room.
                brown = (brown + 0.02 * white) / 1.02
                low += (brown - low) * 0.08
                return low * 4.2
            case .rain:
                // Soft hiss plus scattered droplets.
                b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759
                b2 = 0.96900 * b2 + white * 0.1538520
                let hiss = (b0 + b1 + b2 + white * 0.3) * 0.16
                if Float.random(in: 0...1) < 0.0009 { drop = Float.random(in: 0.25...0.7) }
                drop *= 0.985
                return hiss + white * drop
            case .pink, .ocean:
                // Paul Kellet's pink-noise filter
                b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759
                b2 = 0.96900 * b2 + white * 0.1538520; b3 = 0.86650 * b3 + white * 0.3104856
                b4 = 0.55000 * b4 + white * 0.5329522; b5 = -0.7616 * b5 - white * 0.0168980
                let pink = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.11
                b6 = white * 0.115926
                guard kind == .ocean else { return pink }
                // Slow swell, roughly one wave every 8 seconds
                phase += 1 / sampleRate
                let swell = Float(0.55 + 0.45 * sin(2 * Double.pi * phase / 8))
                return pink * swell * swell * 1.4
            }
        }
    }

    private var engine = AVAudioEngine()
    private let generator = Generator()
    private var node: AVAudioSourceNode?
    private(set) var playing: Kind = .off

    private var fading: Task<Void, Never>?
    private var interrupted = false      // a call or an alarm has the sound for now
    private var unplugged = false        // your headphones came off: never carry on out loud by itself

    private init() {
        let n = NotificationCenter.default
        n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in
                FocusSound.shared.interrupted = began
                if !began { FocusSound.shared.revive() }
            }
        }
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in if FocusSound.shared.playing != .off { FocusSound.shared.unplugged = true } }
        }
        // A new speaker or headphones stops the engine; it needs connecting again.
        n.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { note in
            let from = (note.object as? AVAudioEngine).map { ObjectIdentifier($0) }
            Task { @MainActor in
                guard from == ObjectIdentifier(FocusSound.shared.engine) else { return }
                try? await Task.sleep(for: .milliseconds(300))
                FocusSound.shared.revive(reconnect: true)
            }
        }
        n.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let s = FocusSound.shared
                s.engine = AVAudioEngine(); s.node = nil; s.interrupted = false
                s.revive()
            }
        }
        // iOS doesn't always say when an interruption is over; coming back to Keel means it is.
        n.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in FocusSound.shared.interrupted = false; FocusSound.shared.revive() }
        }
    }

    /// Carries on after something stopped the sound (it used to stay silent while the screen said it was playing).
    private func revive(reconnect: Bool = false) {
        guard playing != .off, !interrupted, !unplugged, !engine.isRunning || reconnect else { return }
        // Not while something is recording: that would take the microphone away from it.
        let using = AVAudioSession.sharedInstance().category
        guard using != .record, using != .playAndRecord else { return }
        if reconnect, let node { engine.stop(); engine.detach(node); self.node = nil }
        try? run()
    }

    /// Dictation used the audio session and let it go: a focus sound that was on carries on.
    func voiceDone() {
        guard playing != .off, !interrupted, !unplugged, !MeetingRecorder.shared.isRecording else { return }
        try? run()
    }

    /// `level` turns this sound down under a voice (1 = the usual loudness).
    func play(_ kind: Kind, level: Float = 1) {
        guard kind != .off else { stop(); return }
        fading?.cancel(); fading = nil
        if generator.kind != kind { generator.phase = 0 }
        generator.kind = kind
        generator.depth = Strength.current.depth
        generator.volume = 0.35 * level
        if playing == .off { generator.gain = 0 }
        generator.target = 1
        unplugged = false; interrupted = false
        do {
            try run()
            playing = kind
        } catch {
            playing = .off
        }
    }

    private func run() throws {
        if node == nil {
            let format = engine.outputNode.inputFormat(forBus: 0)
            generator.sampleRate = format.sampleRate > 0 ? format.sampleRate : 44_100
            let gen = generator
            let source = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
                let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for frame in 0..<Int(frameCount) {
                    let v = gen.sample() * gen.volume
                    for buffer in buffers {
                        buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = v
                    }
                }
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode,
                           format: AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1))
            node = source
        }
        if fading == nil { generator.step = Float(1 / (generator.sampleRate * 1.5)) }          // a second and a half to full loudness
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { try engine.start() }
    }

    /// Changes the pulse of a Boost sound that's already playing.
    func applyStrength() { generator.depth = Strength.current.depth }

    /// Fades away, then stops. Playing something else in the meantime cancels it.
    func fadeOut(over seconds: Double) {
        guard playing != .off else { return }
        fading?.cancel()
        generator.step = Float(1 / (generator.sampleRate * max(0.1, seconds)))
        generator.target = 0
        fading = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.2))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        fading?.cancel(); fading = nil
        engine.pause()
        playing = .off
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
