import AVFoundation
import CoreAudioTypes
#if canImport(CoreAudio)
import CoreAudio        // where the Mac keeps UnsafeMutableAudioBufferListPointer
#endif

/// Focus sounds generated on-device (no downloads): brown, pink and white noise, and ocean waves.
@MainActor
final class FocusSound {
    static let shared = FocusSound()

    enum Kind: String, CaseIterable, Identifiable {
        case off, boost, brown, pink, white, ocean, rain, fan
        var id: String { rawValue }
        var label: String {
            switch self {
            case .off: "Off"
            case .ocean: "Ocean waves"
            case .rain: "Rain"
            case .fan: "Fan"
            case .boost: "Boost (ADHD)"
            default: rawValue.capitalized + " noise"
            }
        }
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

        func next() -> Float {
            let white = Float.random(in: -1...1)
            switch kind {
            case .white, .off:
                return white * 0.5
            case .brown:
                brown = (brown + 0.02 * white) / 1.02
                return brown * 3.5
            case .boost:
                // Brain.fm's idea, made on the phone: a warm noise bed whose loudness pulses quickly (16 times a
                // second, in the beta range linked to focus), not slow enough to notice as a rhythm. Experimental:
                // the research is early and mostly the vendor's, so it's offered as one option among many.
                brown = (brown + 0.02 * white) / 1.02
                b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759
                let bed = brown * 2.6 + (b0 + b1) * 0.25
                phase += 1 / sampleRate
                let pulse = Float(1 - 0.32 * (1 + sin(2 * Double.pi * 16 * phase)))
                return bed * pulse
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

    private let engine = AVAudioEngine()
    private let generator = Generator()
    private var node: AVAudioSourceNode?
    private(set) var playing: Kind = .off

    func play(_ kind: Kind) {
        guard kind != .off else { stop(); return }
        generator.kind = kind
        if node == nil {
            let format = engine.outputNode.inputFormat(forBus: 0)
            generator.sampleRate = format.sampleRate
            let gen = generator
            let source = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
                let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for frame in 0..<Int(frameCount) {
                    let v = gen.next() * gen.volume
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
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
            playing = kind
        } catch {
            playing = .off
        }
    }

    func stop() {
        engine.pause()
        playing = .off
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
