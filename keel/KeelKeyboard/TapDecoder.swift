import UIKit

// MARK: - Touch-aware typing (what makes Apple's keyboard feel like it reads your mind)
//
// Two things, both on this iPhone:
// 1. Corrections use where your finger actually landed. "tge" typed with the second tap on the right edge of t is
//    almost certainly "the"; the same letters tapped dead centre are less sure. Each candidate word is scored by how
//    far each tap was from that word's keys, how common the word is, and whether you usually type it after the
//    previous word. The spell checker's own guesses join in for missing or extra letters.
// 2. Taps on the border between two keys go to the letter that makes the likelier word so far ("th" + a tap between
//    e and r becomes "the"), like Apple's invisible key resizing.

final class WordRanks: @unchecked Sendable {
    private static var byLanguage: [String: WordRanks] = [:]
    private static let lock = NSLock()

    static func forLanguage(_ code: String) -> WordRanks {
        let l = String(code.prefix(2))
        let file = ["es", "fr", "de", "pt", "it"].contains(l) ? "words-\(l)" : "words-en"
        lock.lock(); defer { lock.unlock() }
        if let r = byLanguage[file] { return r }
        let r = WordRanks(resource: file)
        byLanguage[file] = r
        return r
    }

    /// Listed with a capital, but everyday words too: suggested without one.
    private static let ordinary = Set("""
        kids ok zen mats max miles mod sim angles angers acts cactus dahlia hibiscus fuchsia sequoia tiki nemesis odyssey epiphany
        mogul fauna gothic goth lesbian lesbianism maelstrom italic mimosa acacia ficus hydra sumo tangerine macadamia novo orca echinacea
        burgundy fedora vandal hunter revised dares hydrangea mayo rubicon viburnum populist quiche titan sophist listeria
        machetes poinsettia leads mycobacteria mycobacterium pitta cyclops gestalt rugby ninja oryx pogo eclectics maelstrom
        amazon agave zinnia euphorbia galleria romanization
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Languages with a word list of their own (others use only the iPhone's spell checker).
    static func hasList(for code: String) -> Bool { ["en", "es", "fr", "de", "pt", "it"].contains(String(code.prefix(2))) }

    private let resource: String
    private var rank: [String: Int] = [:]
    private var sorted: [String] = []
    private var sortedRank: [Int32] = []                 // the rank of each word in `sorted`
    private var display: [String: String] = [:]          // words that keep a capital ("monday" → "Monday")
    /// The letters this language's words use (for corrections: ñ, é…).
    private(set) var letters: [Character] = []
    private var loaded = false
    private let loadLock = NSLock()

    init(resource: String) { self.resource = resource }
    /// For tests: a list given directly (most common first).
    init(words: [String]) { resource = ""; use(words) }

    func preload() { loadLock.lock(); load(); loadLock.unlock() }

    /// True once the words are in memory. Never waits: a key press must not stop for a list that's still loading.
    var ready: Bool { guard loadLock.try() else { return false }; defer { loadLock.unlock() }; return loaded }
    private var asked = false
    /// Starts loading in the background if nothing has yet (you switched language mid-sentence).
    func loadSoon() {
        guard !asked else { return }
        asked = true
        DispatchQueue.global(qos: .userInitiated).async { self.preload() }
    }

    private func load() {
        guard !loaded else { return }
        guard let url = Bundle(for: WordRanks.self).url(forResource: resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { loaded = true; return }
        use(text.split(separator: "\n").map(String.init))
    }

    private func use(_ words: [String]) {
        rank.reserveCapacity(words.count)
        for (i, w) in words.enumerated() {
            let k = w.lowercased()
            guard !k.isEmpty, rank[k] == nil else { continue }
            rank[k] = i
            if k != w, !Self.ordinary.contains(k) { display[k] = w }
        }
        let order = rank.sorted { $0.key < $1.key }
        sorted = order.map(\.key)
        sortedRank = order.map { Int32($0.value) }
        var seen = Set("abcdefghijklmnopqrstuvwxyz'")
        for w in sorted where w.utf8.contains(where: { $0 > 127 }) { for c in w where c.isLetter { seen.insert(c) } }
        letters = Array(seen)
        loaded = true
    }

    /// 0 = most common. Words not in the list count as rare.
    func rankOf(_ w: String) -> Int? { loadLock.lock(); load(); loadLock.unlock(); return rank[w.lowercased()] }
    /// The same for a word already in lowercase, once `ready` (no lock: thousands of these run per correction).
    func rankOfLowercase(_ w: String) -> Int? { rank[w] }
    /// How the word is written ("monday" → "Monday").
    func written(_ w: String) -> String { display[w] ?? w }

    /// Where the words starting with `p` begin and end in `sorted`.
    private func range(_ p: String) -> Range<Int> {
        func first(_ from: Int, _ after: (String) -> Bool) -> Int {
            var lo = from, hi = sorted.count
            while lo < hi { let m = (lo + hi) / 2; if after(sorted[m]) { hi = m } else { lo = m + 1 } }
            return lo
        }
        let lo = first(0) { $0 >= p }
        let end = p + "\u{10FFFF}"
        return lo..<first(lo) { $0 > end }
    }

    /// The most common words starting with `prefix` (not the prefix itself), most common first.
    func completions(_ prefix: String, limit: Int) -> [String] {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return [] }
        var best: [(rank: Int32, i: Int)] = []
        for i in range(p) where best.count < limit || sortedRank[i] < best[best.count - 1].rank {
            if sorted[i] == p { continue }
            best.insert((sortedRank[i], i), at: best.firstIndex { $0.rank > sortedRank[i] } ?? best.count)
            if best.count > limit { best.removeLast() }
        }
        return best.map { written(sorted[$0.i]) }
    }

    /// How likely words starting with `prefix` are (more common words weigh more).
    func prefixWeight(_ prefix: String) -> Double {
        let p = prefix.lowercased()
        guard !p.isEmpty else { return 1 }
        return range(p).prefix(400).reduce(0) { $0 + 1 / Double(sortedRank[$1] + 25) }
    }
}

enum TapDecoder {
    struct Geometry {
        let centre: (Character) -> CGPoint?
        let width: () -> CGFloat           // read when needed: the keys are laid out after the keyboard appears
        var keyWidth: CGFloat { max(1, width()) }
    }

    static let sigma: Double = 0.5            // how far (in key widths) a typical tap lands from the key's centre

    /// How well a word's keys fit the taps (higher is better, 0 is a perfect fit).
    static func spatial(_ word: String, taps: [CGPoint], geo: Geometry) -> Double? {
        let cs = Array(word.lowercased())
        guard cs.count == taps.count else { return nil }
        var s = 0.0
        for (c, t) in zip(cs, taps) {
            guard let k = geo.centre(c) else { return nil }
            let dx = Double((t.x - k.x) / geo.keyWidth), dy = Double((t.y - k.y) / (geo.keyWidth * 1.35))
            s -= (dx * dx + dy * dy) / (2 * sigma * sigma)
        }
        return s
    }

    static func prior(_ w: String, ranks: WordRanks) -> Double {
        -log(Double((ranks.rankOf(w) ?? 60_000) + 30))
    }

    /// The best replacement for a misspelled word, or nil when nothing is clearly better.
    /// `taps` are where each letter was tapped (nil when unknown, e.g. after moving the cursor); `guesses` are the
    /// spell checker's suggestions; `next` scores how often you type a word after the previous one.
    static func correct(_ typed: String, taps: [CGPoint]?, geo: Geometry?, guesses: [String], ranks: WordRanks,
                        next: (String) -> Int = { _ in 0 }) -> String? {
        let low = typed.lowercased()
        var candidates: [String: Double] = [:]

        func score(_ w: String) -> Double? {
            let word = w.lowercased()
            var fit: Double?
            let d = TextAssist.distance(word, low)
            // Two letters the wrong way round ("teh") are one slip, however far apart their keys are.
            let different = word.count == low.count ? zip(word, low).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) } : 0
            if let taps, let geo, word.count == taps.count { fit = spatial(word, taps: taps, geo: geo) }
            if d <= 2 {
                var s = -Double(d) * 3.2          // an extra, missing or swapped letter
                if word.count == low.count, d == different {
                    // A wrong letter: a slip to the next key when there are no taps to go by, otherwise a spelling
                    // mistake ("definately"), which where you tapped says nothing about.
                    if fit == nil, let geo { s += keyDistancePenalty(word, low, geo: geo) } else { s -= Double(d) * 0.5 }
                }
                fit = max(fit ?? -.infinity, s)
            }
            guard let fit else { return nil }
            return prior(word, ranks: ranks) + fit + min(3, Double(next(word))) * 0.6
        }

        for w in nearby(low, taps: taps, geo: geo, ranks: ranks) { if let s = score(w) { candidates[ranks.written(w)] = s } }
        for g in guesses where g.lowercased() != low { if let s = score(g) { candidates[g] = max(candidates[g] ?? -.infinity, s) } }

        guard let best = candidates.max(by: { $0.value < $1.value }) else { return nil }
        // Only when it's a clear fit: the word is reasonably common or the taps fit it well.
        let others = candidates.filter { $0.key != best.key }.map(\.value).max() ?? -.infinity
        guard best.value > -16, best.value - others > 0.35 || others == -.infinity else { return guesses.first { TextAssist.distance($0.lowercased(), low) <= 1 } }
        return best.key
    }

    /// Real words one slip away (a letter extra, missing, wrong or swapped), with doubled letters in the wrong place
    /// ("tommorow"), or with two letters off to a neighbouring key. Looked up in the word list, so it takes well
    /// under a millisecond or two; the spell checker's own guesses take tens.
    static func nearby(_ low: String, taps: [CGPoint]?, geo: Geometry?, ranks: WordRanks) -> Set<String> {
        let cs = Array(low), n = cs.count
        guard n >= 2, n <= 24 else { return [] }
        var out = Set<String>()
        func check(_ x: [Character]) { let w = String(x); if ranks.rankOfLowercase(w) != nil { out.insert(w) } }
        for i in 0..<n { var x = cs; x.remove(at: i); check(x) }
        for i in 0..<(n - 1) where cs[i] != cs[i + 1] { var x = cs; x.swapAt(i, i + 1); check(x) }
        for i in 0..<n { var x = cs; for c in ranks.letters where c != cs[i] { x[i] = c; check(x) } }
        for i in 0...n { var x = cs; x.insert("a", at: i); for c in ranks.letters { x[i] = c; check(x) } }
        // One doubled letter that shouldn't be, and one that should.
        for i in 0..<(n - 1) where cs[i] == cs[i + 1] {
            var x = cs; x.remove(at: i)
            for j in x.indices { var y = x; y.insert(x[j], at: j); check(y) }
        }
        // Two letters each off to a neighbouring key.
        if let geo, n >= 4, n <= 14 {
            let keys = "abcdefghijklmnopqrstuvwxyz".compactMap { c in geo.centre(c).map { (c, $0) } }
            let near: [[Character]] = cs.indices.map { i in
                guard let at = taps?[i] ?? geo.centre(cs[i]) else { return [] }
                return keys.filter { $0.0 != cs[i] && hypot(at.x - $0.1.x, (at.y - $0.1.y) / 1.35) <= geo.keyWidth * 1.25 }.map(\.0)
            }
            for i in 0..<(n - 1) { for a in near[i] {
                var x = cs; x[i] = a
                for j in (i + 1)..<n { for b in near[j] { x[j] = b; check(x) }; x[j] = cs[j] }
            } }
        }
        out.remove(low)
        return out
    }

    /// Without tap positions: substitutions between neighbouring keys are cheaper than far-apart ones.
    private static func keyDistancePenalty(_ a: String, _ b: String, geo: Geometry) -> Double {
        var s = 0.0
        for (x, y) in zip(a.lowercased(), b.lowercased()) where x != y {
            guard let p = geo.centre(x), let q = geo.centre(y) else { continue }
            let d = Double(hypot(p.x - q.x, p.y - q.y) / geo.keyWidth)
            s += d < 1.6 ? 2.0 : -1.0       // a neighbouring key is an easy slip; a far one is unlikely
        }
        return s
    }

    /// For a tap between two keys: which letter makes the likelier word.
    static func preferred(_ a: Character, _ b: Character, after prefix: String, ranks: WordRanks) -> Character? {
        let wa = ranks.prefixWeight(prefix + String(a)), wb = ranks.prefixWeight(prefix + String(b))
        if wa == 0 && wb == 0 { return nil }
        if wa > wb * 3 { return a }
        if wb > wa * 3 { return b }
        return nil
    }
}
