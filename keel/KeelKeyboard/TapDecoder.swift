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

    private let resource: String
    private var rank: [String: Int] = [:]
    private var byLength: [Int: [String]] = [:]
    private var sorted: [String] = []
    private var loaded = false
    private let loadLock = NSLock()

    init(resource: String) { self.resource = resource }
    /// For tests: a list given directly (most common first).
    init(words: [String]) { resource = ""; use(words) }

    func preload() { loadLock.lock(); load(); loadLock.unlock() }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let url = Bundle(for: WordRanks.self).url(forResource: resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        use(text.split(separator: "\n").map(String.init))
    }

    private func use(_ words: [String]) {
        loaded = true
        for (i, w) in words.enumerated() {
            let k = w.lowercased()
            guard !k.isEmpty, rank[k] == nil else { continue }
            rank[k] = i
            byLength[k.count, default: []].append(k)
        }
        sorted = rank.keys.sorted()
    }

    /// 0 = most common. Words not in the list count as rare.
    func rankOf(_ w: String) -> Int? { loadLock.lock(); load(); loadLock.unlock(); return rank[w.lowercased()] }

    func words(ofLength n: Int) -> [String] { loadLock.lock(); load(); loadLock.unlock(); return byLength[n] ?? [] }

    /// How likely words starting with `prefix` are (more common words weigh more).
    func prefixWeight(_ prefix: String) -> Double {
        loadLock.lock(); load(); loadLock.unlock()
        let p = prefix.lowercased()
        guard !p.isEmpty else { return 1 }
        var lo = 0, hi = sorted.count
        while lo < hi { let m = (lo + hi) / 2; if sorted[m] < p { lo = m + 1 } else { hi = m } }
        var w = 0.0, i = lo, n = 0
        while i < sorted.count, n < 400, sorted[i].hasPrefix(p) {
            w += 1 / Double((rank[sorted[i]] ?? 50_000) + 25)
            i += 1; n += 1
        }
        return w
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
            var s = prior(w, ranks: ranks)
            if let taps, let geo, w.count == taps.count, let sp = spatial(w, taps: taps, geo: geo) {
                s += sp
            } else {
                let d = TextAssist.distance(w.lowercased(), low)
                guard d <= 2 else { return nil }
                s -= Double(d) * 3.2              // an extra, missing or swapped letter
                if let geo, w.count == low.count { s += keyDistancePenalty(w, low, geo: geo) }
            }
            s += min(3, Double(next(w.lowercased()))) * 0.6
            return s
        }

        // Same-length words whose letters are all near the taps (at most two letters different).
        if let taps, let geo, taps.count == low.count, low.count >= 2 {
            let near: [Set<Character>] = taps.map { t in
                Set("abcdefghijklmnopqrstuvwxyz".filter { c in
                    guard let k = geo.centre(c) else { return false }
                    return hypot(t.x - k.x, (t.y - k.y) / 1.35) <= geo.keyWidth * 1.6
                })
            }
            let typedChars = Array(low)
            for w in ranks.words(ofLength: low.count) {
                let cs = Array(w)
                var diff = 0, ok = true
                for i in cs.indices {
                    if cs[i] != typedChars[i] { diff += 1; if diff > 2 || !near[i].contains(cs[i]) { ok = false; break } }
                }
                if ok, diff > 0, let s = score(w) { candidates[w] = s }
            }
        }
        for g in guesses where g.lowercased() != low { if let s = score(g) { candidates[g] = max(candidates[g] ?? -.infinity, s) } }

        guard let best = candidates.max(by: { $0.value < $1.value }) else { return nil }
        // Only when it's a clear fit: the word is reasonably common or the taps fit it well.
        let others = candidates.filter { $0.key != best.key }.map(\.value).max() ?? -.infinity
        guard best.value > -16, best.value - others > 0.35 || others == -.infinity else { return guesses.first { TextAssist.distance($0.lowercased(), low) <= 1 } }
        return best.key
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
