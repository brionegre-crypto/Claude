import UIKit

/// Slide to type: turns the path your finger drew across the letters into the most likely word.
/// Compares the path's shape with each candidate word's ideal path (key centre to key centre), keeps only words
/// whose letters the path actually passes near, and leans towards common words. Candidates share the first and
/// last keys, so the word list (most common first, built from the system dictionary) only needs to rank words
/// against others that start the same way.
final class SwipeDecoder {
    static let shared = SwipeDecoder()          // English

    /// One decoder per language (Spanish, French, German, Portuguese, Italian), loaded the first time you slide in it.
    private static var byLanguage: [String: SwipeDecoder] = [:]
    private static let languageLock = NSLock()
    static func forLanguage(_ code: String) -> SwipeDecoder {
        let l = String(code.prefix(2))
        guard ["es", "fr", "de", "pt", "it"].contains(l) else { return shared }
        languageLock.lock(); defer { languageLock.unlock() }
        if let d = byLanguage[l] { return d }
        let d = SwipeDecoder(resource: "words-\(l)")
        byLanguage[l] = d
        return d
    }

    private let resource: String
    init(resource: String = "words-en") { self.resource = resource }

    /// "é" and "ñ" have no keys of their own: a slide over e and n finds them.
    private static func folded(_ w: String) -> String {
        w.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "ß", with: "ss")
    }

    /// A word and the keys its slide passes over (a = 0 … z = 25, a repeated letter once: "hello" → h e l o),
    /// worked out once when the list loads and filed under its first and last key.
    private struct Entry { let word: String; let rank: Int32; let start: Int32; let count: Int32 }
    private var byEnds: [[Entry]] = Array(repeating: [], count: 26 * 26)
    private var keyList: [UInt8] = []
    private var loaded = false
    private let lock = NSLock()

    /// Load the word list now (off the main thread) so the first slide is instant.
    func preload() { lock.lock(); load(); lock.unlock() }

    private func load() {
        guard !loaded else { return }
        guard let url = Bundle(for: SwipeDecoder.self).url(forResource: resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { loaded = true; return }
        use(text)
    }

    /// The word list (one per line, most common first). The bundled list is used unless a test supplies one.
    func use(_ text: String) {
        loaded = true
        byEnds = Array(repeating: [], count: 26 * 26)
        keyList = []
        for (rank, line) in text.split(separator: "\n").enumerated() {
            let w = String(line)
            let start = keyList.count
            var letters = 0, usable = true, previous: UInt8 = 255
            func add(_ c: UInt8) {
                letters += 1
                let k = (c | 0x20) &- 97
                if k > 25 { usable = false } else if k != previous { keyList.append(k); previous = k }
            }
            func isLetter(_ c: UInt8) -> Bool { (c | 0x20) >= 97 && (c | 0x20) <= 122 }
            if w.utf8.allSatisfy({ $0 < 128 }) { for c in w.utf8 where isLetter(c) { add(c) } }
            else { for c in Self.folded(w) where c.isLetter { if let a = c.asciiValue { add(a) } else { usable = false } } }
            let n = keyList.count - start
            guard usable, letters >= 2, n >= 2 else { keyList.removeLast(n); continue }
            byEnds[Int(keyList[start]) * 26 + Int(previous)].append(Entry(word: w, rank: Int32(rank), start: Int32(start), count: Int32(n)))
        }
    }

    /// The best words for `path` (best first), or [] if nothing fits.
    /// `centre(c)` gives a letter key's centre; `keyWidth` scales distances.
    func decode(path: [CGPoint], centre: (Character) -> CGPoint?, nearest: (CGPoint, Int) -> [Character], keyWidth: CGFloat, limit: Int = 3) -> [String] {
        lock.lock(); load(); lock.unlock()
        guard path.count >= 3, let start = path.first, let end = path.last else { return [] }
        func index(_ c: Character) -> Int? { c.lowercased().utf8.first.map { Int($0) - 97 }.flatMap { (0..<26).contains($0) ? $0 : nil } }
        let starts = Set(nearest(start, 2).compactMap(index)), ends = Set(nearest(end, 3).compactMap(index))
        let centres: [CGPoint?] = (0..<26).map { centre(Character(UnicodeScalar(UInt8($0 + 97)))) }
        let sample = Self.resample(path, 32)
        let pathLength = Self.length(path)
        var scored: [(String, Double)] = []
        var keys: [CGPoint] = []
        for s in starts { for e in ends { for entry in byEnds[s * 26 + e] {
            keys.removeAll(keepingCapacity: true)
            for i in Int(entry.start)..<Int(entry.start + entry.count) { if let c = centres[Int(keyList[i])] { keys.append(c) } }
            guard keys.count == Int(entry.count), passesNear(path, keys, keyWidth) else { continue }
            let ideal = Self.resample(keys, 32)
            var d: CGFloat = 0
            for i in 0..<32 { d += hypot(ideal[i].x - sample[i].x, ideal[i].y - sample[i].y) }
            let shape = Double(d / 32 / keyWidth)
            let lengthGap = Double(abs(Self.length(keys) - pathLength) / keyWidth) * 0.12     // a long slide isn't a short word
            let prior = 0.08 * log(Double(entry.rank) + 2)            // common words win close calls
            scored.append((entry.word, shape + lengthGap + prior))
        } } }
        var seen = Set<String>()
        return scored.sorted { $0.1 < $1.1 }.map(\.0).filter { seen.insert($0.lowercased()).inserted }.prefix(limit).map { $0 }
    }

    /// Every letter of the word must be passed near, in order: each letter takes the first stretch of path that
    /// comes close to it (its closest point there), and the next letter is looked for after that.
    private func passesNear(_ path: [CGPoint], _ keys: [CGPoint], _ kw: CGFloat) -> Bool {
        var i = 0
        let limit = kw * 1.0
        for k in keys {
            var j = i
            while j < path.count && hypot(path[j].x - k.x, path[j].y - k.y) > limit { j += 1 }
            guard j < path.count else { return false }
            var best = hypot(path[j].x - k.x, path[j].y - k.y)
            while j + 1 < path.count {
                let d = hypot(path[j + 1].x - k.x, path[j + 1].y - k.y)
                if d > best || d > limit { break }
                best = d; j += 1
            }
            i = j
        }
        return true
    }

    private static func length(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        var t: CGFloat = 0
        for i in 1..<pts.count { t += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }
        return t
    }

    /// `n` points evenly spaced along the line through `pts`.
    static func resample(_ pts: [CGPoint], _ n: Int) -> [CGPoint] {
        guard pts.count > 1 else { return Array(repeating: pts.first ?? .zero, count: n) }
        var total: CGFloat = 0
        for i in 1..<pts.count { total += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }
        guard total > 0 else { return Array(repeating: pts[0], count: n) }
        let step = total / CGFloat(n - 1)
        var out = [pts[0]]
        var acc: CGFloat = 0
        var i = 1
        var a = pts[0]
        while out.count < n - 1 && i < pts.count {
            let b = pts[i]
            let seg = hypot(b.x - a.x, b.y - a.y)
            if acc + seg >= step && seg > 0 {
                let t = (step - acc) / seg
                let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                out.append(p); a = p; acc = 0
            } else { acc += seg; a = b; i += 1 }
        }
        while out.count < n { out.append(pts[pts.count - 1]) }
        return out
    }
}
