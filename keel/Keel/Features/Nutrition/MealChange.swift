import Foundation

// MARK: - Changing a meal in words
//
// "No fries", "make it 3 eggs", "only half the rice", "add a pickle", "tofu instead of chicken": done exactly, at once,
// without AI. Anything not understood here goes to the model.
enum MealChange {
    enum Step: Equatable {
        case remove(String)
        case add(String)
        case times(Double, String?)          // nil: the whole meal
        case set(String)                     // "3 eggs", "large steak": that food, this much
        case swap(from: String, to: String)
    }

    /// Every part of the change, or nil when any of it isn't plain enough to be sure of.
    static func read(_ words: String) -> [Step]? {
        var t = " " + words.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " .!")) + " "
        for w in [" actually ", " please ", " just ", " only ", " i had ", " i ate ", " it was ", " there was ", " there were ", " they were ", " make it ", " make that ", " make the ", " change it to ", " change to ", " but "] {
            t = t.replacingOccurrences(of: w, with: " ").replacingOccurrences(of: w, with: " ")
        }
        t = t.replacingOccurrences(of: " didn't eat ", with: " no ").replacingOccurrences(of: " did not eat ", with: " no ").replacingOccurrences(of: " didn't have ", with: " no ")
        // "No cheese and add bacon": two changes. "Add bacon and eggs": one.
        var parts: [String] = []
        for p in t.replacingOccurrences(of: " and ", with: ",").split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !p.isEmpty { parts.append(p) }
        guard !parts.isEmpty else { return nil }
        var out: [Step] = []
        for p in parts {
            if let s = step(p) { out.append(s) }
            else if case .add? = out.last { out.append(.add(p)) }
            else if case .remove? = out.last { out.append(.remove(p)) }
            else { return nil }
        }
        return out
    }

    private static func step(_ p: String) -> Step? {
        func after(_ starts: [String]) -> String? {
            for s in starts where p.hasPrefix(s + " ") {
                let r = strip(String(p.dropFirst(s.count + 1)))
                return r.isEmpty ? nil : r
            }
            return nil
        }
        if let r = p.range(of: " instead of ") { return .swap(from: strip(String(p[r.upperBound...])), to: strip(String(p[..<r.lowerBound]), keepCount: true)) }
        for v in ["swap ", "replace ", "switch "] where p.hasPrefix(v) {
            guard let r = p.range(of: " for ") ?? p.range(of: " with ") ?? p.range(of: " to ") else { return nil }
            return .swap(from: strip(String(p[p.index(p.startIndex, offsetBy: v.count)..<r.lowerBound])), to: strip(String(p[r.upperBound...]), keepCount: true))
        }
        if let x = after(["no", "without", "hold", "remove", "skip", "minus", "take off", "take out", "leave out", "leave off", "delete"]) { return .remove(x) }
        if p.hasPrefix("add ") || p.hasPrefix("plus ") || p.hasPrefix("also ") || p.hasPrefix("with ") { return .add(String(p.drop { $0 != " " }).trimmingCharacters(in: .whitespaces)) }
        for (w, x) in [("half", 0.5), ("a half", 0.5), ("double", 2.0), ("twice", 2.0), ("triple", 3.0), ("a third", 1.0 / 3), ("a quarter", 0.25), ("two thirds", 2.0 / 3), ("three quarters", 0.75)] {
            if p == w || p == w + " of it" || p == w + " of that" || p == w + " that" { return .times(x, nil) }
            // "Half the rice" is about the rice already there; "half a bagel" is an amount.
            for mid in [" of the ", " the ", " of my ", " my "] where p.hasPrefix(w + mid) { return .times(x, strip(String(p.dropFirst(w.count + mid.count)))) }
        }
        // "Split it with my sister", "shared the salmon with a friend": half. More people than one is a question for the card.
        if let r = p.range(of: "^(split|shared|share) (.+) with (my|a|an) [a-z' ]+$", options: .regularExpression), r.lowerBound == p.startIndex, !p.hasSuffix("s") || p.hasSuffix("'s") || p.hasSuffix("boss"), let w = p.range(of: " with ", options: .backwards), let sp = p.firstIndex(of: " ") {
            let what = strip(String(p[p.index(after: sp)..<w.lowerBound]))
            return .times(0.5, ["it", "that", "this", "everything"].contains(what) ? nil : what)
        }
        let f = MealRead.read(p)
        return f.count == 1 && f[0].food != nil && !f[0].amount.isEmpty ? .set(p) : nil
    }
    private static func strip(_ s: String, keepCount: Bool = false) -> String {
        var w = s.split(separator: " ").map(String.init)
        while let f = w.first, w.count > 1, ["the", "my", "any", "of"].contains(f) || !keepCount && ["a", "an"].contains(f) { w.removeFirst() }
        return w.joined(separator: " ")
    }

    /// The same food, however each was named: "burger" is the "Hamburger" on the card, "chicken" the "Grilled chicken breast".
    static func same(_ said: String, _ name: String) -> Bool {
        if let a = MealRead.named(said), let b = MealRead.named(name), a.id == b.id { return true }
        let x = Set(MealRead.normal(said).split(separator: " ")), y = Set(MealRead.normal(name).split(separator: " "))
        return !x.isEmpty && x.isSubset(of: y)
    }

    private static let made = ["burger", "hamburger", "cheeseburger", "sandwich", "wrap", "taco", "burrito", "bowl", "pizza", "salad", "omelet", "omelette", "sub", "quesadilla", "spaghetti", "pasta", "bagel", "blt", "melt", "nacho", "dog", "gyro"]
    /// "No cheese" on a burger: about a slice's worth comes off, never more than a third of the dish.
    static func without(_ part: String, from name: String, facts f: NutritionFacts) -> NutritionFacts? {
        let w = Set(MealRead.normal(name).split(separator: " ").map(String.init))
        guard !w.isDisjoint(with: made), let p = MealRead.named(part), let k = f.calories, k > 0, let less = p.facts.calories else { return nil }
        let x = less > 0 ? min(1, k / 3 / less) : 1
        var out = f
        func take(_ a: Double?, _ b: Double?) -> Double? { a.map { max(0, $0 - (b ?? 0) * x) } }
        out.calories = take(f.calories, p.facts.calories); out.protein = take(f.protein, p.facts.protein); out.carbs = take(f.carbs, p.facts.carbs)
        out.fat = take(f.fat, p.facts.fat); out.fiber = take(f.fiber, p.facts.fiber); out.sugar = take(f.sugar, p.facts.sugar); out.sodiumMg = take(f.sodiumMg, p.facts.sodiumMg)
        return out
    }
}
