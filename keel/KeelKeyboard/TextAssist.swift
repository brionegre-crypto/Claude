import UIKit
import NaturalLanguage

/// The writing help Apple's keyboard gives: suggestions for the word you're typing, autocorrect when you finish a
/// word (Delete straight after puts back what you typed), a period on double space, capitals at the start of a
/// sentence, and a space between words you slide.
@MainActor
final class TextAssist {
    weak var proxy: UITextDocumentProxy?
    private let checker = UITextChecker()
    /// The language you're typing in right now: one of your iPhone's languages, recognised from the sentence you're
    /// writing (so suggestions and autocorrect follow you between, say, English and Spanish without switching).
    private var detected: String?
    private var language: String { detected ?? Self.myLanguages.first ?? "en_US" }

    /// Your iPhone's languages that spell-checking supports (e.g. en_US, es_ES).
    static let myLanguages: [String] = {
        let available = Set(UITextChecker.availableLanguages)
        var out: [String] = []
        for p in Locale.preferredLanguages {
            let code = p.replacingOccurrences(of: "-", with: "_")
            if available.contains(code) { out.append(code); continue }
            let base = String(code.prefix(2))
            if let match = UITextChecker.availableLanguages.first(where: { $0.hasPrefix(base) }) { out.append(match) }
        }
        return out.isEmpty ? ["en_US"] : out
    }()

    /// Re-checks the language from the last sentence or so (only matters when you have more than one language).
    private func updateLanguage() {
        guard Self.myLanguages.count > 1 else { return }
        let recent = String(before.suffix(120))
        guard recent.split(separator: " ").count >= 3 else { return }
        let r = NLLanguageRecognizer()
        r.languageHints = Dictionary(uniqueKeysWithValues: Self.myLanguages.map { (NLLanguage(String($0.prefix(2))), 1.0 / Double(Self.myLanguages.count)) })
        r.processString(recent)
        guard let (lang, p) = r.languageHypotheses(withMaximum: 1).first, p > 0.6 else { return }
        detected = Self.myLanguages.first { $0.hasPrefix(lang.rawValue) } ?? detected
    }
    private var isEnglish: Bool { language.hasPrefix("en") }
    /// The language you're typing in, for slide to type.
    var currentLanguage: String { language }

    /// The correction just made, so Delete right after can undo it.
    private var lastCorrection: (typed: String, corrected: String)?
    /// The last thing typed was a slid word (the next word, slid or tapped, gets a space first).
    private(set) var afterSwipe = false
    private var lastSpaceAt = Date.distantPast
    /// The space before the cursor came with a suggestion you tapped, so punctuation goes in front of it.
    private var autoSpace = false

    // What the field allows (set from the app's text settings each time it changes).
    var autocorrects = true          // off in fields that ask for no autocorrection (codes, usernames)
    var suggests = true              // off in password fields
    var smartQuotes = true
    /// Your Text Replacements from iPhone Settings → Keyboard (shortcut → phrase), like Apple's keyboard.
    var replacements: [String: String] = [:]

    private static let contractions: [String: String] = [
        "i": "I", "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't", "didnt": "didn't",
        "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't", "arent": "aren't", "werent": "weren't", "couldnt": "couldn't",
        "shouldnt": "shouldn't", "wouldnt": "wouldn't", "havent": "haven't", "hasnt": "hasn't", "youre": "you're",
        "theyre": "they're", "thats": "that's", "whats": "what's", "theres": "there's", "youve": "you've", "theyve": "they've",
        "weve": "we've", "youll": "you'll", "itll": "it'll", "hadnt": "hadn't", "mustnt": "mustn't", "aint": "ain't",
        "yall": "y'all", "lets": "let's", "heres": "here's", "wheres": "where's", "whos": "who's", "hows": "how's",
    ]

    private var before: String { proxy?.documentContextBeforeInput ?? "" }

    /// Smart quotes put ’ in the text; the word lists and spell checker know '.
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "’", with: "'") }
    private static func inWord(_ c: Character) -> Bool { c.isLetter || c == "'" || c == "’" }
    /// The last `n` words before the cursor, in lowercase.
    private func lastWords(_ n: Int) -> [String] {
        before.suffix(160).split(whereSeparator: { !Self.inWord($0) }).suffix(n).map { Self.plain($0.lowercased()) }
    }

    // MARK: Touch-aware typing

    /// Where the keys are (set by the keyboard), so corrections can use where each tap landed.
    var geometry: TapDecoder.Geometry?
    private var taps: [(c: Character, p: CGPoint)] = []
    private var pendingTap: (c: Character, p: CGPoint)?
    func recordTap(_ c: Character, _ p: CGPoint) { pendingTap = (c, p) }

    /// The tap positions for the word being typed, if every letter of it was tapped here (not pasted, slid or moved into).
    private func tapsFor(_ w: String) -> [CGPoint]? {
        let cs = Array(w.lowercased())
        guard !cs.isEmpty, taps.count >= cs.count else { return nil }
        let tail = taps.suffix(cs.count)
        return tail.map(\.c) == cs ? tail.map(\.p) : nil
    }

    private var ranks: WordRanks { WordRanks.forLanguage(language) }

    /// A tap on the border between two letters: the one that makes the likelier word.
    func preferredLetter(_ a: Character, _ b: Character) -> Character? {
        guard suggests, autocorrects else { return nil }
        guard ranks.ready else { return nil }
        return TapDecoder.preferred(a, b, after: Self.plain(currentWord.lowercased()), ranks: ranks)
    }

    // MARK: Next words from Apple Intelligence (when neither your history nor the starter table knows)

    /// The last few sentences the next word depends on.
    var aiContext: String { String(before.suffix(220)) }
    private(set) var aiNext: (context: String, words: [String])?
    /// True when the bar after this space would fall back to generic words: worth asking the model.
    var wantsAINext: Bool {
        guard suggests, isEnglish, before.hasSuffix(" "), !atSentenceStart else { return false }
        let prev = lastWords(1).last ?? ""
        return NextWords.shared.predict(after: prev).count + StarterWords.after(prev).count < 3 && aiNext?.context != aiContext
    }
    func setAINext(_ words: [String], for context: String) { aiNext = (context, words) }

    private var previousWord: String {
        let words = lastWords(2)
        return words.count == 2 ? words[0] : ""
    }

    /// The letters just before the cursor (the word being typed).
    var currentWord: String {
        var w = ""
        for ch in before.reversed() { if Self.inWord(ch) { w.append(ch) } else { break } }
        return String(w.reversed())
    }

    var atSentenceStart: Bool {
        let b = before
        if b.hasSuffix("\n") { return true }
        // The last character that isn't a space or tab (no regex: this runs on every key).
        guard let last = b.last(where: { $0 != " " && $0 != "\t" }) else { return true }
        return ".?!".contains(last) && b.hasSuffix(" ")
    }

    // MARK: Typing

    func type(_ s: String) {
        autoSpace = false
        if afterSwipe, s.first?.isLetter == true, let last = before.last, !last.isWhitespace { proxy?.insertText(" ") }
        afterSwipe = false
        lastCorrection = nil
        proxy?.insertText(smartQuotes ? curl(s) : s)
        if let t = pendingTap, s.count == 1, s.lowercased().first == t.c { taps.append(t) } else if s.first?.isLetter != true { taps.removeAll() }
        if taps.count > 40 { taps.removeFirst(taps.count - 40) }
        pendingTap = nil
    }

    /// Straight quotes become curly ones, opening after a space or bracket and closing otherwise (as Apple does).
    private func curl(_ s: String) -> String {
        guard s == "'" || s == "\"" else { return s }
        let prev = before.last
        let opening = prev == nil || prev!.isWhitespace || "([{“‘".contains(prev!)
        if s == "'" { return opening ? "‘" : "’" }
        return opening ? "“" : "”"
    }

    /// Space: finish the word (autocorrect), or a period after a double space.
    func space() {
        afterSwipe = false; autoSpace = false
        let b = before
        if Date().timeIntervalSince(lastSpaceAt) < 0.45, b.hasSuffix(" "), let prev = b.dropLast().last, prev.isLetter || prev.isNumber {
            proxy?.deleteBackward(); proxy?.insertText(". ")
            lastSpaceAt = .distantPast; lastCorrection = nil
            return
        }
        lastSpaceAt = Date()
        updateLanguage()
        autocorrect()
        learnLastPair()
        taps.removeAll()
        proxy?.insertText(" ")
    }

    /// Learns which word you type after which (on this iPhone only, never in password fields), so the bar can
    /// suggest your next word the moment you press space.
    private func learnLastPair() {
        guard suggests else { return }
        let words = lastWords(2)
        guard words.count == 2 else { return }
        NextWords.shared.learn(words[0], words[1])
    }

    func newline() { afterSwipe = false; autocorrect(); taps.removeAll(); proxy?.insertText("\n") }

    /// Punctuation finishes a word too (autocorrect first), like Apple's keyboard.
    func punctuation(_ s: String) {
        afterSwipe = false
        autocorrect()
        taps.removeAll()
        if (s == "." || s == "," || s == "?" || s == "!") && before.hasSuffix(" ") && (autoSpace || lastSpaceWasOurs) { proxy?.deleteBackward() }
        autoSpace = false
        proxy?.insertText(s)
    }
    private var lastSpaceWasOurs: Bool { Date().timeIntervalSince(lastSpaceAt) < 3 }

    func delete() {
        afterSwipe = false; autoSpace = false
        if let c = lastCorrection, before.hasSuffix(c.corrected + " ") {
            for _ in 0..<(c.corrected.count + 1) { proxy?.deleteBackward() }
            proxy?.insertText(c.typed)                         // Delete straight after a correction undoes it
            if c.typed.count > 1 { UITextChecker.learnWord(c.typed); checked.removeAll() }   // and Keel stops correcting that word
            lastCorrection = nil
            return
        }
        lastCorrection = nil
        if !taps.isEmpty { taps.removeLast() }
        proxy?.deleteBackward()
    }

    /// Hold Delete long enough and it goes a word at a time.
    func deleteWord() {
        afterSwipe = false; lastCorrection = nil
        let b = before
        var n = 0
        var seenLetter = false
        for ch in b.reversed() {
            if ch.isLetter || ch.isNumber { seenLetter = true; n += 1 } else if seenLetter { break } else { n += 1 }
        }
        for _ in 0..<max(1, n) { proxy?.deleteBackward() }
    }

    /// A slid word: a space before it if needed, capitalised at a sentence start.
    func insertSwiped(_ word: String, capitalise: Bool) {
        let b = before
        if let last = b.last, !last.isWhitespace, !"([{\"“".contains(last) { proxy?.insertText(" ") }
        let w = capitalise ? word.prefix(1).uppercased() + word.dropFirst() : word
        proxy?.insertText(w)
        taps.removeAll()
        afterSwipe = true
        lastCorrection = nil
    }

    /// Replace the slid word with another candidate (tapped in the bar).
    func replaceSwiped(_ old: String, with new: String) {
        guard before.hasSuffix(old) else { return }
        for _ in 0..<old.count { proxy?.deleteBackward() }
        proxy?.insertText(new)
    }

    /// A suggestion tapped in the bar: replaces the word being typed, then a space.
    func accept(_ suggestion: String) {
        let w = currentWord
        for _ in 0..<w.count { proxy?.deleteBackward() }
        proxy?.insertText(suggestion + " ")
        afterSwipe = false; lastCorrection = nil; autoSpace = true
        taps.removeAll()
    }

    // MARK: Suggestions and corrections

    /// Up to three: what you typed (quoted when it would be corrected), the correction, completions.
    func suggestions() -> [String] {
        guard suggests else { return [] }
        let w = currentWord
        guard !w.isEmpty else {
            // Before a word, Apple offers common starts; Keel does the same.
            let b = before
            if !isEnglish {
                // Other languages: your own next words only (no English starters).
                let prev = lastWords(1).last ?? ""
                return b.hasSuffix(" ") ? NextWords.shared.predict(after: prev) : []
            }
            if b.isEmpty || b.hasSuffix("\n") { return ["I", "The", "I'm"] }
            if atSentenceStart { return ["I", "The", "Thanks"] }
            if b.hasSuffix(" ") {
                // Your own next words after the last word, topped up with common ones.
                let prev = lastWords(1).last ?? ""
                var out = NextWords.shared.predict(after: prev)
                for w in StarterWords.after(prev) where out.count < 3 && !out.contains(w) { out.append(w) }   // day one
                if let ai = aiNext, ai.context == aiContext { for w in ai.words where out.count < 3 && !out.contains(w) { out.append(w) } }
                for w in ["the", "and", "to", "I", "a"] where out.count < 3 && !out.contains(w) { out.append(w) }
                return Array(out.prefix(3))
            }
            return []
        }
        var list = baseSuggestions(w)
        if let e = EmojiData.shared.suggestion(for: w) {
            if list.count >= 3 { list[2] = e } else { list.append(e) }
        }
        return list
    }

    /// The word list for the language you're typing, when it has one and it's in memory. Never waits for it.
    private var list: WordRanks? {
        guard WordRanks.hasList(for: language) else { return nil }
        let r = ranks
        if r.ready { return r }
        r.loadSoon()
        return nil
    }

    private func baseSuggestions(_ typed: String) -> [String] {
        let w = Self.plain(typed)
        var out: [String] = []
        let wrong = isMisspelled(w)
        if wrong, let fix = correction(for: w, askChecker: false) { out = ["“\(typed)”", fix] }
        // The word list answers at once; the spell checker (tens of milliseconds) only for languages without one.
        var completions = list?.completions(w, limit: 3) ?? []
        if completions.isEmpty, !WordRanks.hasList(for: language) {
            completions = checker.completions(forPartialWordRange: NSRange(location: 0, length: (w as NSString).length), in: w, language: language) ?? []
        }
        for c in completions where c.lowercased() != w.lowercased() {
            let m = matchCase(c, like: w)
            if !out.contains(m) { out.append(m) }
            if out.count >= 3 { break }
        }
        if out.isEmpty || (!out.contains(typed) && !wrong) { out.insert(typed, at: 0) }
        return Array(out.prefix(3))
    }

    /// The spell checker reads its dictionary the first time it's asked (tens of milliseconds): done as the keyboard
    /// settles, not in the middle of your first unusual word.
    func warmUp() { _ = isMisspelled("wrold") }

    /// Words already checked, so the bar and the space after it don't ask the spell checker twice.
    private var checked: [String: Bool] = [:]
    private func isMisspelled(_ w: String) -> Bool {
        guard w.count > 1 else { return false }
        if list?.rankOfLowercase(w.lowercased()) != nil { return false }
        let key = language + w
        if let known = checked[key] { return known }
        let r = checker.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length), startingAt: 0, wrap: false, language: language)
        if checked.count > 300 { checked.removeAll() }
        checked[key] = r.location != NSNotFound
        return r.location != NSNotFound
    }

    /// The fix that best fits where you tapped, how common the word is and what you usually type next. The word list
    /// is tried first; the spell checker is asked only when you finish a word the list can't fix.
    private func correction(for w: String, askChecker: Bool) -> String? {
        let prev = previousWord
        let next: (String) -> Int = { NextWords.shared.count(after: prev, $0) }
        if let list, let fix = TapDecoder.correct(w, taps: tapsFor(w), geo: geometry, guesses: [], ranks: list, next: next) { return matchCase(fix, like: w) }
        guard askChecker || !WordRanks.hasList(for: language), ranks.ready else { return nil }
        let guesses = (checker.guesses(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w, language: language) ?? [])
            .filter { w.first?.isUppercase != true || !$0.contains { $0 == " " || $0 == "-" } }   // "alot" → "a lot", but a name is never split
        return TapDecoder.correct(w, taps: tapsFor(w), geo: geometry, guesses: guesses, ranks: ranks, next: next).map { matchCase($0, like: w) }
    }

    private func autocorrect() {
        let typed = currentWord, w = Self.plain(typed)
        guard !w.isEmpty, !w.hasSuffix("'") else { return }          // a closing quote, not a word to fix
        // Text Replacements first ("omw" → "On my way!"), then contractions, then spelling.
        if let r = replacements[w.lowercased()] { swap(typed, r); return }
        guard autocorrects else { return }
        if isEnglish, let c = Self.contractions[w.lowercased()], w != c, !(w == "i" && before.dropLast(1).last == "-") {
            swap(typed, w.first?.isUppercase == true ? c.prefix(1).uppercased() + c.dropFirst() : c); return
        }
        guard w.count >= 3, isMisspelled(w), let fix = correction(for: w, askChecker: true), fix != w else { return }
        swap(typed, fix)
    }

    private func swap(_ w: String, _ fix: String) {
        for _ in 0..<w.count { proxy?.deleteBackward() }
        proxy?.insertText(fix)
        lastCorrection = (w, fix)
    }

    private func matchCase(_ s: String, like w: String) -> String {
        if w.count > 1, w == w.uppercased() { return s.uppercased() }
        if w.first?.isUppercase == true { return s.prefix(1).uppercased() + s.dropFirst() }
        return s
    }

    /// Edit distance with transposition counted as one.
    nonisolated static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 2, !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }
}


/// Word-pair counts from your own typing: "see" → "you" (9), "see" → "the" (3)… Kept small, on this iPhone.
final class NextWords {
    static let shared = NextWords()
    private var pairs: [String: [String: Int]] = [:]
    private let key = "keyboard.nextwords.v1"
    private var dirty = 0

    private init() {
        if let d = UserDefaults.standard.data(forKey: key), let p = try? JSONDecoder().decode([String: [String: Int]].self, from: d) { pairs = p }
    }

    func learn(_ a: String, _ b: String) {
        guard a.count < 30, b.count < 30 else { return }
        pairs[a, default: [:]][b, default: 0] += 1
        if pairs.count > 4000 {                                  // stay small: drop the rarest starting words
            let rare = pairs.sorted { $0.value.values.reduce(0, +) < $1.value.values.reduce(0, +) }.prefix(800).map(\.key)
            rare.forEach { pairs[$0] = nil }
        }
        dirty += 1
        if dirty >= 10 { saveSoon() }
    }

    func count(after a: String, _ b: String) -> Int { pairs[a]?[b] ?? 0 }

    func predict(after a: String) -> [String] {
        guard let next = pairs[a] else { return [] }
        return next.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(3).map(\.key)
    }

    /// While you type: written out in the background, so the space bar never waits for it.
    private let saving = DispatchQueue(label: "keel.nextwords", qos: .utility)
    private func saveSoon() {
        dirty = 0
        let snapshot = pairs, key = key
        saving.async { if let d = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(d, forKey: key) } }
    }

    /// When the keyboard goes away: written before iOS can pause it.
    func save() {
        dirty = 0
        saving.sync {}
        if let d = try? JSONEncoder().encode(pairs) { UserDefaults.standard.set(d, forKey: key) }
    }
}
