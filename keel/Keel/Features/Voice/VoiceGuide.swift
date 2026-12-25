import SwiftUI

/// "How to use Keel Voice and the keyboard": the whole thing, step by step, in plain words.
/// Opened from Settings → Keel Voice, the keyboard's "Keel Voice is on" screen, and Help.
struct VoiceGuideView: View {
    @State private var section = 0

    var body: some View {
        List {
            Section {
                Picker("Guide", selection: $section) {
                    Text("In Keel").tag(0); Text("Other apps").tag(1); Text("Typing").tag(2); Text("Fixes").tag(3)
                }
                .pickerStyle(.segmented)
            }
            switch section {
            case 0: inKeel
            case 1: otherApps
            case 2: typing
            default: fixes
            }
        }
        .navigationTitle("Keel Voice guide")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: Int, _ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(DS.Palette.accent.gradient).frame(width: 30, height: 30)
                Text("\(n)").font(.subheadline.weight(.bold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Label(title, systemImage: icon).font(DS.Font.headline)
                Text(detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var inKeel: some View {
        Section("Talk instead of type, anywhere in Keel") {
            step(1, "Tap the mic", "It's in every Keel text box, on Today's top bar, and you can hold the Captain's wheel to talk.", "mic.fill")
            step(2, "Just talk", "Talk normally. Say “um”, change your mind (“Friday, no, Thursday”): Keel keeps only what you meant.", "waveform")
            step(3, "Tap ✓ when you're done", "Your words appear at once, then tidy themselves a moment later: punctuation, paragraphs, lists.", "checkmark.circle.fill")
            step(4, "Want your exact words?", "Tap “Use what I said” to put back exactly what you said.", "arrow.uturn.backward")
            step(5, "Edit by voice", "Start with “Keel, …”: “Keel, make this shorter”, “Keel, turn this into a list”, “Keel, make it friendlier”.", "pencil.line")
        }
        Section("Make it know your words") {
            step(1, "Tell it your work", "Settings → Keel Voice → Your work (e.g. “pastor and men's coach”). It learns the words of your field.", "briefcase")
            step(2, "Add words it misses", "Settings → Keel Voice → Your words. Names, places, brand names.", "text.book.closed")
            step(3, "Fix a word once", "When you correct a dictated word, Keel remembers it for next time.", "brain")
        }
    }

    @ViewBuilder private var otherApps: some View {
        Section("Set up the Keel keyboard (once)") {
            step(1, "Add the keyboard", "iPhone Settings → General → Keyboard → Keyboards → Add New Keyboard → Keel.", "keyboard")
            step(2, "Allow Full Access", "Tap Keel in that list and turn on Allow Full Access. It's how the keyboard talks to Keel. Nothing you type is collected.", "lock.open")
            step(3, "Switch to it", "In any app, tap or hold 🌐 under the keys and pick Keel.", "globe")
            Button("Open iPhone Settings", systemImage: "gear") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
        }
        Section("Dictate in any app") {
            step(1, "Tap the red mic", "On the keys (next to 😀) or the mic on the bar above the keys.", "mic.fill")
            step(2, "The first time, Keel opens for a moment", "iOS doesn't let keyboards use the microphone, so Keel switches it on. Swipe right along the bottom edge (or tap ‹ at the top left) to go back to your app.", "arrow.uturn.backward.circle")
            step(3, "Talk", "You'll see a red dot, a timer and your words appearing. iOS shows an orange dot while Keel is ready to listen.", "record.circle")
            step(4, "Tap ✓ to put the words in", "Or ✕ to throw them away. A green check means they're in.", "checkmark.circle.fill")
            step(5, "From now on, no trip to Keel", "Every tap of the mic dictates right where you are, while Keel stays ready.", "bolt.fill")
        }
        Section("Never get sent to Keel") {
            step(1, "Stay ready until you end it", "Settings → Keel Voice → Stay ready for → Until I end it.", "infinity")
            step(2, "Get ready when Keel opens", "Turn on “Get the keyboard ready when I open Keel”. Opening Keel once arms the keyboard.", "bolt.circle")
        }
    }

    @ViewBuilder private var typing: some View {
        Section {
            Text("Typing like Apple's keyboard, and more").font(DS.Font.headline)
            step(1, "Slide to type", "Slide across the letters of a word without lifting. Wrong word? Tap another one in the bar.", "scribble")
            step(2, "Emoji", "Tap 😀. Search at the top, Frequently Used first, hold an emoji for skin tones, ABC to go back.", "face.smiling")
            step(3, "Suggestions", "Tap a word in the bar to use it. Type “love” or “pizza” and the emoji appears there too.", "text.badge.checkmark")
            step(4, "Autocorrect", "Fixes typos when you press space. Press Delete right after to undo it, and Keel learns the word.", "delete.left")
            step(5, "Shortcuts", "Two spaces = period. Double-tap shift = caps lock. Hold space to move the cursor. Hold a letter for accents, - for dashes, $ for currencies.", "hand.tap")
            step(6, "Your Text Replacements work", "The ones in iPhone Settings → Keyboard → Text Replacement (“omw” → “On my way!”).", "text.insert")
            step(7, "Writing tools", "Tap the lightbulb next to the mic: fix grammar, shorter, friendlier, professional, or translate what you wrote (or selected). Undo puts it back.", "lightbulb")
            step(8, "Your languages", "Suggestions, autocorrect and slide to type follow the language you're writing: English, Spanish, French, German, Portuguese or Italian (from your iPhone's languages).", "character.bubble")
        } footer: {
            Text("Slide-to-type word lists for Spanish, French, German, Portuguese and Italian: FrequencyWords by Hermit Dave, CC BY-SA 4.0.")
        }
    }

    @ViewBuilder private var fixes: some View {
        Section("If something's off") {
            step(1, "“Turn on Allow Full Access”", "Settings → General → Keyboard → Keyboards → Keel → Allow Full Access.", "lock")
            step(2, "“Reconnecting to Keel…”", "iOS paused Keel in the background. Keel opens once to switch the microphone back on; go back to your app and talk.", "arrow.clockwise")
            step(3, "Nothing appears after talking", "Keel will say “didn't send your words back”. Tap the mic and try again. If it keeps happening, open Keel once.", "exclamationmark.bubble")
            step(4, "A call or Siri interrupted", "Keel gets the mic ready again by itself when it's over.", "phone.down")
            step(5, "Stop listening completely", "Settings → Keel Voice → End the session now. The orange dot goes away.", "mic.slash")
        }
    }
}
