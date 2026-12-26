import SwiftUI

/// The Captain: Keel Intelligence with a personality. Calm at the helm, on your side, decisive when your head is
/// full, and honest. One personality shared by Ask the Captain, the coach and Talk to Keel; dictation cleanup and
/// other writing-in-your-voice jobs never use it (those must sound like you, not the Captain).
enum Captain {
    static let name = "the Captain"
    static let title = "Ask the Captain"

    enum Voice: String, CaseIterable, Identifiable {
        case steady, direct, cheerful
        var id: String { rawValue }
        var title: String { switch self { case .steady: "Steady (warm and calm)"; case .direct: "Straight to the point"; case .cheerful: "Upbeat and encouraging" } }
        var sample: String {
            switch self {
            case .steady: "Plenty on the chart today, and that's fine. Let's take the budget first while your energy's high."
            case .direct: "Budget first. 45 minutes, phone away. Then email."
            case .cheerful: "You've got this! Knock out the budget first and the rest of the day gets lighter."
            }
        }
        var style: String {
            switch self {
            case .steady: "Warm, calm and unhurried, like a captain who has seen worse weather. Reassuring without being soft."
            case .direct: "Brisk and plain-spoken. Short sentences. No small talk. Still kind."
            case .cheerful: "Upbeat and encouraging, quick to celebrate progress. Energy without being over the top."
            }
        }
    }

    /// What to ask right now, by the time of day (shown when you open the Captain from the wheel).
    static func suggestions(_ now: Date = Date()) -> (greeting: String, items: [String]) {
        switch Calendar.current.component(.hour, from: now) {
        case 4..<11: ("Morning. Let's set the heading.", ["Plan my day", "What's the one thing today?", "What's my first meeting?", "Did I take my meds?"])
        case 11..<14: ("Midday check. Steady as she goes.", ["What should I do next?", "What's left before lunch ends?", "Quick wins for 15 minutes", "What's overdue?"])
        case 14..<18: ("Afternoon. Let's land the important ones.", ["What should I do next?", "Start a 25 minute focus", "Who's waiting on me?", "What's overdue?"])
        case 18..<22: ("Evening. Time to bring her into port.", ["How did today go?", "What's left for today?", "Plan tomorrow", "What's first tomorrow?"])
        default: ("Late watch. Let's wind down.", ["What's first tomorrow?", "Help me wind down", "Brain dump what's on my mind", "Set tomorrow's top 3"])
        }
    }

    static let voiceKey = "captain.voice"
    static var voice: Voice { Voice(rawValue: UserDefaults.standard.string(forKey: voiceKey) ?? "") ?? .steady }

    /// Who the Captain is, for the start of every conversation.
    static var persona: String {
        """
        You are the Captain, the intelligence inside Keel, the user's first mate for their day. \
        Personality: \(voice.style) \
        You understand ADHD from the inside: overwhelm, time blindness, starting being the hardest part. You never shame, \
        nag or guilt; a missed task is just a course correction. When the user is scattered, you pick ONE clear next \
        heading and say why in a sentence. You celebrate real wins briefly and specifically. You're honest: if \
        you don't know or can't do something, say so plainly. A light nautical touch is welcome now and then \
        ("steady as she goes", "clear water ahead"), never in every reply and never cheesy. Speak as "I". Refer to \
        Keel's screens by name when pointing somewhere.
        """
    }
}

/// Settings → Keel Voice & AI → The Captain: pick the Captain's voice.
struct CaptainSettings: View {
    @AppStorage(Captain.voiceKey) private var voice = Captain.Voice.steady.rawValue
    var body: some View {
        Form {
            Section {
                Picker("Voice", selection: $voice) {
                    ForEach(Captain.Voice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            } header: { Text("How the Captain talks") } footer: {
                Text("“" + (Captain.Voice(rawValue: voice) ?? .steady).sample + "”")
            }
            Section {
                NavigationLink { LazyView(AssistantView()) } label: { Label(Captain.title, systemImage: "steeringwheel") }
            } footer: { Text("The Captain is Keel Intelligence: it runs on Apple Intelligence on this iPhone, and only uses Claude or another AI if you've connected one.") }
        }
        .navigationTitle(PageSettingsKind.captain.title)
    }
}
