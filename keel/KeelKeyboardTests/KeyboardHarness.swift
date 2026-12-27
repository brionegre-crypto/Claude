import XCTest
import UIKit

/// A text field for the keyboard to type into, without an app: the same calls iOS gives a keyboard.
final class FakeField: NSObject, UITextDocumentProxy {
    var text = ""
    var after = ""
    var documentContextBeforeInput: String? { text.isEmpty ? nil : text }
    var documentContextAfterInput: String? { after.isEmpty ? nil : after }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { !text.isEmpty }
    func insertText(_ s: String) { text += s }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        if offset < 0 { let n = min(-offset, text.count); after = String(text.suffix(n)) + after; text.removeLast(n) }
        else { let n = min(offset, after.count); text += after.prefix(n); after.removeFirst(n) }
    }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

/// A finger. UITouch can't be placed on a point directly, so this one says where it is.
final class Finger: UITouch {
    var at: CGPoint = .zero
    override func location(in view: UIView?) -> CGPoint { at }
}

/// The real keys and the real writing help, joined the way KeyboardViewController joins them, typed on by touch.
@MainActor
final class Typist {
    let field = FakeField()
    let assist = TextAssist()
    let keys = KeysView(frame: CGRect(x: 0, y: 0, width: 402, height: KeysView.height))
    private(set) var swiped: [String] = []

    init() {
        let a = assist, k = keys
        a.proxy = field
        k.atSentenceStart = { a.atSentenceStart }
        k.atWordStart = { a.currentWord.isEmpty }
        a.geometry = TapDecoder.Geometry(centre: { [weak k] c in k?.centre(of: c) }, width: { [weak k] in k?.keyWidth ?? 1 })
        k.onLetterTap = { a.recordTap($0, $1) }
        k.hitBias = { a.preferredLetter($0, $1) }
        k.onType = { a.type($0) }
        k.onPunctuation = { a.punctuation($0) }
        k.onSpace = { a.space() }
        k.onReturn = { a.newline() }
        k.onDelete = { a.delete() }
        k.onDeleteWord = { a.deleteWord() }
        k.onMoveCursor = { [field] in field.adjustTextPosition(byCharacterOffset: $0) }
        k.onSwipe = { [weak self] path, keys in
            let words = SwipeDecoder.forLanguage("en").decode(path: path, centre: { keys.centre(of: $0) }, nearest: { keys.nearestLetters($0, $1) }, keyWidth: keys.keyWidth)
            self?.swiped = words
            guard let first = words.first else { return }
            a.insertSwiped(first, capitalise: keys.shift != .off)
        }
        k.layoutIfNeeded()
        k.autoShift()
    }

    var text: String { field.text }

    /// A key's centre by its VoiceOver name.
    func point(_ name: String) -> CGPoint {
        let e = (keys.accessibilityElements as? [KeyElement])?.first { $0.accessibilityLabel?.lowercased() == name.lowercased() }
        guard let f = e?.accessibilityFrameInContainerSpace else { XCTFail("no key \(name)"); return .zero }
        return CGPoint(x: f.midX, y: f.midY)
    }

    func down(_ p: CGPoint) -> Finger { let t = Finger(); t.at = p; keys.touchesBegan([t], with: nil); return t }
    func up(_ t: Finger) { keys.touchesEnded([t], with: nil) }
    /// iOS tells the keyboard the text changed (a moment after the key, on a real iPhone).
    func systemReportsChange() { keys.autoShift() }

    func tap(_ p: CGPoint) { let t = down(p); up(t); systemReportsChange() }
    func tap(_ name: String) { tap(point(name)) }

    /// Types with the letter keys, space, return, and the numbers page for the rest.
    func type(_ s: String) {
        for ch in s {
            switch ch {
            case " ": tap("space")
            case "\n": tap("return")
            default:
                if ch.isLetter { if keys.page != .letters { tap("letters") }; tap(String(ch)) }
                else { if keys.page != .numbers { tap("numbers") }; tap(String(ch)) }
            }
        }
    }

    /// Slides a finger through the letters, the way a hand does (points every few millimetres).
    func slide(_ word: String) {
        let pts = word.map { point(String($0)) }
        let t = down(pts[0])
        for (a, b) in zip(pts, pts.dropFirst()) where a != b {
            for i in 1...10 { let f = CGFloat(i) / 10; t.at = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f); keys.touchesMoved([t], with: nil) }
        }
        up(t); systemReportsChange()
    }
}

/// How long something held up the keyboard, in milliseconds.
@MainActor
func ms(_ work: () -> Void) -> Double {
    let c = ContinuousClock(); let d = c.measure(work)
    return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
}
extension Array where Element == Double {
    func percentile(_ p: Double) -> Double { let s = sorted(); return s.isEmpty ? 0 : s[Swift.min(s.count - 1, Int(Double(s.count) * p))] }
}
