import Foundation

// The thinking behind reading a meal photo that needs no camera and no AI, so it can be tested on its own:
// which food in a list is really the same food, which numbers to trust, and what Keel learned from your corrections.

enum PhotoFood {
    private static let filler: Set<String> = ["and", "or", "with", "of", "the", "in", "on", "raw", "cooked", "fresh", "plain", "whole", "large", "small", "medium"]
    private static let drinks: Set<String> = ["beer", "wine", "cocktail", "margarita", "vodka", "whiskey", "whisky", "rum", "gin", "tequila", "sake", "cider", "champagne",
                                              "prosecco", "liqueur", "mojito", "martini", "sangria", "ale", "lager", "ipa", "stout", "seltzer", "spritz", "bourbon", "brandy"]

    /// The words that matter, singular and lowercase: "Grilled Chicken Breasts" → grilled, chicken, breast.
    static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count > 2 && !filler.contains($0) }
            .map { (w: String) -> String in
                if w.hasSuffix("ies") && w.count > 4 { return String(w.dropLast(3)) + "y" }
                if w.hasSuffix("oes") && w.count > 4 { return String(w.dropLast(2)) }
                if w.hasSuffix("ches") || w.hasSuffix("shes") || w.hasSuffix("sses") { return String(w.dropLast(2)) }
                if w.hasSuffix("s") && !w.hasSuffix("ss") && w.count > 3 { return String(w.dropLast()) }
                return w
            }
    }

    /// The same food under the same words, in any order ("Pizza, pepperoni" and "pepperoni pizza"). "Pumpkin" isn't
    /// "Pumpkin seeds", and "fish" isn't "Fish and chips".
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Set(words(a)), y = Set(words(b))
        return !x.isEmpty && x == y
    }

    /// A camera label and a catalog word mean the same thing only as whole words: "pineapple" isn't "apple".
    static func label(_ label: String, means word: String) -> Bool {
        let l = Set(words(label)), w = words(word)
        return !w.isEmpty && w.allSatisfy { l.contains($0) }
    }

    /// The weight a portion states outright: "6 oz", "1 cup (195 g)", "12 fl oz". Nil when it only says "1 bowl".
    static func stated(_ portion: String) -> Double? {
        let units: [(String, Double)] = [("g|grams?", 1), ("kg", 1000), ("ml", 1), ("fl\\.?\\s*oz", 29.57), ("oz|ounces?", 28.35), ("lbs?|pounds?", 453.6)]
        for (unit, grams) in units {
            guard let re = try? NSRegularExpression(pattern: "([0-9]+(?:\\.[0-9]+)?)\\s*(?:" + unit + ")\\b", options: .caseInsensitive),
                  let m = re.firstMatch(in: portion, range: NSRange(portion.startIndex..., in: portion)), let r = Range(m.range(at: 1), in: portion),
                  let v = Double(portion[r]), v > 0 else { continue }
            return v * grams
        }
        return nil
    }

    /// No food holds more than 9 kcal a gram, or more protein, carbs and fat than it weighs. Numbers that do are wrong somewhere.
    static func possible(_ f: NutritionFacts, grams: Double) -> Bool {
        guard grams > 0 else { return true }
        return (f.calories ?? 0) <= grams * 9.1 + 5 && (f.protein ?? 0) + (f.carbs ?? 0) + (f.fat ?? 0) <= grams * 1.05 + 1
    }

    /// Which lab entry fits: the same food whose calories per 100 g sit closest to what the photo reader judged, and
    /// never further than 30% away. Raw entries only when nothing cooked fits (dry rice has three times the calories).
    static func closest(_ options: [(name: String, per100: Double)], to per100: Double) -> Int? {
        guard per100 > 0 else { return nil }
        func pick(_ raw: Bool) -> Int? {
            var best: (i: Int, off: Double)?
            for (i, o) in options.enumerated() where o.per100 > 0 {
                let n = o.name.lowercased()
                let isRaw = n.contains("raw") || n.contains("uncooked") || n.contains(", dry")
                guard isRaw == raw else { continue }
                let off = abs(o.per100 - per100) / per100
                if off <= 0.3, off < (best?.off ?? 9) { best = (i, off) }
            }
            return best?.i
        }
        return pick(false) ?? pick(true)
    }

    /// Calories should roughly equal 4 × protein + 4 × carbs + 9 × fat, with fiber counting half. A total that's far off is
    /// corrected, except for alcohol, whose calories aren't in any of the three.
    static func calories(_ kcal: Double, name: String, protein: Double, carbs: Double, fat: Double, fiber: Double) -> Double {
        if words(name).contains(where: { drinks.contains($0) }) { return kcal }
        let sum = 4 * protein + 4 * max(0, carbs - fiber) + 2 * min(fiber, carbs) + 9 * fat
        guard sum > 20 else { return kcal }
        return abs(kcal - sum) / sum > 0.25 ? sum.rounded() : kcal
    }
}

/// What you corrected before: "looked like chicken, was tofu". Sent along with the next photo, so the same mistake
/// isn't made twice. Kept on your devices; clear it from Snap a meal.
enum PhotoLessons {
    static let key = "food.photo.lessons"
    static let limit = 40

    /// Newest last; each food read wrongly keeps only its latest correction, and correcting it back forgets it.
    static func adding(_ saw: String, was: String, to list: [String]) -> [String] {
        let a = clean(saw), b = clean(was)
        guard !a.isEmpty, !b.isEmpty, a != b else { return list }
        var out = list.filter { !$0.hasPrefix(a + " → ") && $0 != b + " → " + a }
        out.append(a + " → " + b)
        return Array(out.suffix(limit))
    }

    private static func clean(_ s: String) -> String {
        String(s.replacingOccurrences(of: "→", with: " ").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces).lowercased().prefix(60))
    }

    static func hint(_ list: [String]) -> String {
        guard !list.isEmpty else { return "" }
        let said = list.suffix(20).map { (l: String) -> String in l.replacingOccurrences(of: " → ", with: " was really ") }
        return "Corrections I made on earlier photos (what you said, then what it was): " + said.joined(separator: "; ")
            + ". Only use one when this photo really shows that food."
    }

    static var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Why the AI didn't answer, in words that say what to do about it.
enum AIProblem {
    /// Set while the AI account can't answer at all (no credit, a refused key), so Settings can show it.
    static let key = "kitlocal.ai.problem"

    static func text(_ code: Int, _ body: String) -> String {
        if let p = lasting(code, body) { return p }
        let b = body.lowercased()
        if b.contains("daily ai limit") { return "You've reached today's AI limit on your Keel server. It starts again tomorrow." }
        if b.contains("ownkey") { return "This Keel server doesn't run Claude for your account. Add your own AI key in Settings → AI & Privacy." }
        if code == 429 { return "The AI is busy right now. Try again in a minute." }
        if code == 0 { return body }
        if code >= 500, !b.contains("\"error\":\"4") { return "The AI didn't answer this time (\(code)). Try again." }
        return "The AI service answered \(code): \(body.prefix(160))"
    }

    /// Problems that stay until someone fixes them.
    static func lasting(_ code: Int, _ body: String) -> String? {
        let b = body.lowercased()
        if b.contains("credit balance") { return "Claude is out of credit, so it can't answer. Add credit at platform.claude.com → Billing, then try again." }
        if b.contains("insufficient_quota") || b.contains("insufficient credits") {
            return "Your AI account is out of credit. Add credit with your AI provider, then try again."
        }
        if b.contains("invalid x-api-key") || b.contains("incorrect api key") { return "The AI key was refused. Check it in Settings → AI & Privacy." }
        return nil
    }

    /// Worth one quiet second try: a crash, a timeout or a busy moment, not a refusal or an empty account.
    static func passes(_ code: Int, _ body: String) -> Bool {
        lasting(code, body) == nil && code >= 500 && !body.contains("\"error\":\"4")
    }

    static func note(_ code: Int, _ body: String) {
        guard let p = lasting(code, body), UserDefaults.standard.string(forKey: key) != p else { return }
        UserDefaults.standard.set(p, forKey: key)
    }
    static func answered() {
        if UserDefaults.standard.string(forKey: key) != nil { UserDefaults.standard.removeObject(forKey: key) }
    }
}
