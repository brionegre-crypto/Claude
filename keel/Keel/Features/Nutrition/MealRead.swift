import Foundation

// MARK: - Reading a meal said in words
//
// "Half a cup of rice, a dozen wings and coffee with milk" → each food, how much of it, from numbers Keel already has.
// No AI: the same answer every time, at once, offline. What isn't recognized is handed back by name for the model.
enum MealRead {
    struct Found: Equatable {
        var text: String                 // the food as you said it, without its amount
        var food: CatalogFood?           // nil: not in Keel's list
        var servings = 1.0               // of the food's own serving
        var amount = ""                  // your words for how much: "½ cup", "12", "6 oz"
        var sized = false                // you said how much
        var grams: Double?               // you gave a weight
        var with = false                 // said after "with": part of the food before it
        static func == (a: Found, b: Found) -> Bool { a.text == b.text && a.food?.id == b.food?.id && a.servings == b.servings }
    }

    // MARK: The list, by name

    private static let little: Set<String> = ["a", "an", "the", "of", "my", "some", "s", "with", "and", "n"]
    static func one(_ w: String) -> String {
        if w.count > 4, w.hasSuffix("ies"), !["cookies", "brownies", "smoothies"].contains(w) { return String(w.dropLast(3)) + "y" }
        if w.count > 4, ["oes", "ches", "shes", "sses"].contains(where: w.hasSuffix) { return String(w.dropLast(2)) }
        return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && w != "swiss" && w != "hummus" && w != "asparagus" && w != "couscous" ? String(w.dropLast()) : w
    }
    /// The same food however it's said: "wings, chicken" and "Chicken wing".
    static func normal(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .split { !$0.isLetter && !$0.isNumber && $0 != "%" }.map(String.init).filter { !little.contains($0) }.map(one).sorted().joined(separator: " ")
    }
    private static let index: [String: CatalogFood] = {
        var d: [String: CatalogFood] = [:]
        // A food's own name beats another food's nickname; "Pizza, cheese" is also just "pizza".
        for f in FoodCatalog.all where d[normal(f.name)] == nil { d[normal(f.name)] = f }
        for f in FoodCatalog.all { for a in f.aliases where d[normal(a)] == nil { d[normal(a)] = f } }
        for f in FoodCatalog.all { if let c = f.name.firstIndex(of: ",") { let k = normal(String(f.name[..<c])); if d[k] == nil { d[k] = f } } }
        return d
    }()

    /// Words that don't change which food it is.
    private static let fluff: Set<String> = ["grilled", "fresh", "homemade", "plain", "cooked", "warm", "hot", "cold", "leftover", "organic", "regular", "sliced", "chopped", "diced", "shredded", "baked",
                                             "roasted", "roast", "steamed", "boiled", "toasted", "good", "nice", "delicious", "little", "ripe", "raw", "frozen", "store", "bought", "side", "just", "about", "maybe", "like",
                                             "takeout", "takeaway", "restaurant", "medium", "normal", "order", "plate", "bowl", "serving"]
    private static let sizes: [String: Double] = ["small": 0.75, "large": 1.3, "big": 1.3, "huge": 1.7, "extra-large": 1.6, "mini": 0.5, "kids": 0.6]

    /// The food with exactly this name, trying it as said first and then without words like "fresh" and "homemade".
    static func named(_ s: String, mine: [String: CatalogFood] = [:]) -> CatalogFood? {
        let k = normal(s)
        guard !k.isEmpty else { return nil }
        if let f = mine[k] ?? index[k] { return f }
        let less = k.split(separator: " ").map(String.init).filter { !fluff.contains($0) }.joined(separator: " ")
        return less.isEmpty || less == k ? nil : mine[less] ?? index[less]
    }

    // MARK: Splitting

    /// Dish names with "and" or "with" inside, longest first, so "mac and cheese" stays one food.
    private static let whole: [String] = {
        let names = FoodCatalog.all.flatMap { [$0.name.lowercased()] + $0.aliases.map { $0.lowercased() } }
        // "Two eggs and toast" is two eggs, and toast.
        return Array(Set(names.filter { ($0.contains(" and ") || $0.contains(" with ")) && $0 != "eggs and toast" && $0 != "coffee with milk" })).sorted { $0.count > $1.count }
    }()

    private struct Piece { var text: String; var with: Bool }

    private static func split(_ raw: String) -> [Piece] {
        var t = " " + raw.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "\n", with: ",") + " "
        for (a, b) in [(" & ", " and "), ("&", " and "), (" n' ", " and "), (" n ", " and "), (" w/ ", " with "), (" w/", " with "), (" + ", " and "), (" and a half ", " ½ "), (" half and half ", " creamer "), (" pb and j ", " peanut butter and jelly "), (" plus ", " and "), (" topped with ", " with "), (" over ", " with "), (" on top of ", " with "), (" served with ", " with ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        // The bread a sandwich came on is already in it.
        t = t.replacingOccurrences(of: "(sandwich|blt|melt|burger) on (?:a |an )?(?:whole )?(?:wheat|white|rye|sourdough|multigrain|ciabatta|brioche|bun|roll|bread|toast)(?: bread| toast| bun| roll)?", with: "$1", options: .regularExpression)
        for w in whole {
            for edge in [" ", ",", ".", ";"] where t.contains(" " + w + edge) {
                t = t.replacingOccurrences(of: " " + w + edge, with: " " + w.replacingOccurrences(of: " and ", with: "\u{1}").replacingOccurrences(of: " with ", with: "\u{2}") + edge)
            }
        }
        t = t.replacingOccurrences(of: " with ", with: ";\u{3}").replacingOccurrences(of: " and ", with: ";")
        // "1.5" keeps its point; a full stop after a word ends a food.
        t = t.replacingOccurrences(of: "\\.(?!\\d)", with: ";", options: .regularExpression)
        var with = false
        return t.split(whereSeparator: { ",;".contains($0) }).compactMap { s -> Piece? in
            if s.hasPrefix("\u{3}") { with = true } else if with, s.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            let own = s.replacingOccurrences(of: "\u{3}", with: "").replacingOccurrences(of: "\u{1}", with: " and ").replacingOccurrences(of: "\u{2}", with: " with ").trimmingCharacters(in: .whitespaces)
            guard !own.isEmpty else { return nil }
            return Piece(text: DayTalk.clean(own), with: with)
        }.filter { !$0.text.isEmpty }
    }

    // MARK: Amounts

    private static let numbers: [String: Double] = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
                                                    "half": 0.5, "third": 1.0 / 3, "quarter": 0.25, "½": 0.5, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "¼": 0.25, "¾": 0.75, "⅛": 0.125, "couple": 2, "few": 3, "several": 4, "dozen": 12, "double": 2]
    /// "2", "1/2", "1½", "2x", "seven".
    static func number(_ w: String) -> Double? {
        if let n = numbers[w] { return n }
        let s = w.hasSuffix("x") && w.count > 1 ? String(w.dropLast()) : w
        if let v = Double(s) { return v }
        if let slash = s.firstIndex(of: "/"), let a = Double(s[..<slash]), let b = Double(s[s.index(after: slash)...]), b > 0 { return a / b }
        if let l = s.last, let part = numbers[String(l)], !l.isLetter, let v = Double(s.dropLast()) { return v + part }
        return nil
    }

    private static let weights: [String: Double] = ["g": 1, "gram": 1, "gr": 1, "oz": 28.35, "ounce": 28.35, "lb": 453.6, "pound": 453.6, "kg": 1000, "ml": 1]
    /// In teaspoons, so a tablespoon of a food measured in cups still works out.
    private static let volumes: [String: Double] = ["tsp": 1, "teaspoon": 1, "tbsp": 3, "tablespoon": 3, "cup": 48, "pint": 96, "scoop": 24]
    private static let vessels: Set<String> = ["bowl", "glass", "can", "bottle", "plate", "mug", "serving", "order", "side", "portion", "bag", "pack", "packet", "box", "container", "jar", "helping", "handful", "slice", "piece", "strip", "stick", "link", "wedge", "dash", "splash", "bite", "bunch", "ear", "rack", "basket"]
    private static let grande: [String: Double] = ["tall": 0.75, "grande": 1, "venti": 1.3]

    private static func unit(_ w: String) -> String? {
        let s = w == "glasses" ? "glass" : one(w)
        return weights[s] != nil || volumes[s] != nil || vessels.contains(s) ? s : nil
    }

    /// The food's own serving, read: "¾ cup" → 0.75 cup, "3 slices" → 3 slice, "12 oz can" → 12 oz.
    static func label(_ f: CatalogFood) -> (n: Double, unit: String, words: Set<String>) {
        let w = f.serving.lowercased().replacingOccurrences(of: "-", with: " ").split { " (+)".contains($0) }.map(String.init)
        guard let first = w.first, let n = number(first), n > 0 else { return (1, "", Set(w.map(one))) }
        return (n, w.count > 1 ? one(w[1]) : "", Set(w.dropFirst().map(one)))
    }

    static func unitIsCounted(_ u: String) -> Bool { volumes[u] == nil && weights[u] == nil }
    private static func isDrink(_ f: CatalogFood) -> Bool { "☕🍵🥤🍊🍺🍷🍸🧋🧃💧⚡🥃🥛".contains(f.emoji) && !["yogurt", "cheese", "cream"].contains { f.name.lowercased().contains($0) } }

    /// How many of the food's servings "`n` `unit`" is. Nil when the two can't be compared.
    static func servings(_ n: Double, _ unit: String, of f: CatalogFood, said: String) -> Double? {
        let l = label(f)
        let labelVolume = volumes[l.unit] ?? (isDrink(f) && l.unit == "oz" ? 6 : nil)
        if unit.isEmpty {
            // "6 nuggets" of a food measured by 6 pieces; "two sandwiches" of one measured by the sandwich.
            if l.n == 1 { return n }
            let noun = l.words, yours = Set(normal(said).split(separator: " ").map(String.init))
            let counts = volumes[l.unit] == nil && weights[l.unit] == nil
            // Dishes that come whole: "a pizza" is 8 slices, "a sushi roll" is a roll.
            if yours.contains("pizza") { return n * 8 / l.n }
            if yours.contains("roll"), noun.contains("piece") { return n }
            if counts && (!noun.isDisjoint(with: yours) || !noun.isDisjoint(with: ["piece", "slice", "strip", "link", "stick", "ring", "tot", "drumstick", "street"])) { return n / l.n }
            return !noun.isDisjoint(with: yours) ? n / l.n : n
        }
        if unit == l.unit { return n / l.n }
        if let v = volumes[unit] {
            if let lv = labelVolume { return n * v / (l.n * lv) }
            if ["bowl", "plate"].contains(l.unit), unit == "cup" { return n * 0.7 }
            if unit == "scoop" { return n }
            return nil
        }
        switch unit {
        case "bowl": return l.unit == "cup" ? n * max(1, 1.5 / l.n) : n
        case "glass", "mug": return l.unit == "cup" || l.unit == "oz" || l.unit == "glass" ? n : nil
        case "can": return n
        case "bottle":
            let name = f.name.lowercased()
            return name == "wine" ? n * 5 : name.contains("soda") || name.contains("tea") ? n * 1.67 : n
        case "handful": return l.unit == "oz" ? n / l.n : l.unit == "cup" ? n * 0.5 / l.n : n
        case "splash", "dash": return labelVolume.map { n * 3 / (l.n * $0) } ?? n * 0.25
        case "bite": return n * 0.1
        case "slice", "piece", "strip", "stick", "link", "wedge":
            // A slice of meat is about an ounce, a piece of chicken about four: not a whole steak each.
            if l.unit != "slice", l.unit != unit, "🍗🥩🍖🥪".contains(f.emoji), ["chicken", "steak", "turkey", "ham", "beef", "brisket", "pork", "corned"].contains(where: { f.name.lowercased().contains($0) }), !f.name.lowercased().contains("sandwich"), let g = f.grams, l.n == 1 || weights[l.unit] != nil {
                return n * (unit == "piece" ? 113 : 28.35) / g
            }
            if f.name == "Watermelon" { return n * 0.93 }
            if ["slice", "piece", "strip", "stick", "link"].contains(l.unit) || l.n > 1 && volumes[l.unit] == nil && weights[l.unit] == nil { return n / l.n }
            if l.unit == "oz" { return n * 0.75 / l.n }                       // a slice of cheese
            return l.n == 1 && ["slice", "piece"].contains(unit) && ["1 loaf", "1 cake"].contains(f.serving) ? nil : n
        default: return n
        }
    }

    // MARK: What goes with what

    /// Said after "with", these are already part of the dish.
    private static let inside: [(dish: String, parts: Set<String>)] = [
        ("burrito", ["rice", "bean", "beans", "cheese", "salsa", "chicken", "steak", "beef", "lettuce", "black"]), ("bowl", ["rice", "bean", "cheese", "salsa", "lettuce"]),
        ("taco", ["cheese", "lettuce", "salsa", "beef", "chicken", "onion", "cilantro"]), ("quesadilla", ["cheese", "chicken"]), ("nacho", ["cheese"]),
        ("burger", ["cheese", "lettuce", "tomato", "onion", "ketchup", "mustard", "pickle", "bun"]), ("hamburger", ["cheese", "lettuce", "tomato", "onion", "ketchup", "mustard", "pickle"]),
        ("cheeseburger", ["cheese", "lettuce", "tomato", "onion", "ketchup", "mustard", "pickle"]),
        ("sandwich", ["cheese", "lettuce", "tomato", "mayo", "mustard", "bread", "onion", "pickle"]), ("wrap", ["cheese", "lettuce", "tomato", "chicken"]), ("sub", ["cheese", "lettuce", "tomato", "onion"]),
        ("salad", ["lettuce", "tomato", "cucumber", "carrot", "onion"]), ("cereal", ["milk"]), ("cheerio", ["milk"]), ("latte", ["milk"]), ("cappuccino", ["milk"]), ("pizza", ["cheese", "sauce"]),
        ("spaghetti", ["sauce", "marinara"]), ("shakshuka", ["egg"]), ("biryani", ["chicken", "rice"]), ("bibimbap", ["rice", "egg", "beef"]), ("curry", []), ("ramen", ["noodle", "broth"]), ("hotdog", ["bun", "ketchup", "mustard"]), ("dog", ["bun", "ketchup", "mustard", "onion"]),
    ]
    /// A bit of something in or on something else is less than a serving of it: milk in coffee, butter on toast.
    private static func small(_ part: String, on dish: String) -> (food: String, servings: Double, amount: String)? {
        func on(_ any: String) -> Bool { any.split(separator: " ").contains { dish.split(separator: " ").contains($0) } }
        switch part {
        case "milk", "whole milk", "2% milk", "skim milk":
            if on("coffee tea espresso") { return ("milk", 0.125, "a splash") }
            if on("oatmeal oat porridge") { return ("milk", 0.5, "½ cup") }
        case "almond milk", "oat milk": if on("coffee tea espresso oatmeal") { return (part, 0.125, "a splash") }
        case "sugar": if on("coffee tea oatmeal espresso") { return ("sugar", 2, "2 tsp") }
        case "honey": if on("tea coffee yogurt oatmeal") { return ("honey", 0.5, "½ tbsp") }
        case "butter": if on("toast bread bagel muffin pancake waffle potato roll biscuit cornbread corn naan") { return ("butter", 0.5, "½ tbsp") }
        case "dressing", "salad dressing": return ("ranch dressing", 1, "2 tbsp")
        case "cheese": if on("egg scrambled omelet omelette") { return ("cheese", 0.75, "¾ oz") }
        case "chicken", "chicken breast": if on("salad pasta caesar alfredo spaghetti soup") { return ("chicken breast", 2.0 / 3, "4 oz") }
        case "avocado": if on("toast sandwich burger salad egg") { return ("avocado", 0.5, "¼ avocado") }
        default: break
        }
        return nil
    }

    // MARK: Read

    static func read(_ said: String, mine: [CatalogFood] = []) -> [Found] {
        let own = Dictionary(mine.map { (normal($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Found] = []
        var dish = ""                                                          // what the "with" is about
        for p in split(said) {
            let bare = normal(p.text)
            if p.with, !dish.isEmpty {
                let heads = Set(dish.split(separator: " ").map(String.init)), parts = Set(bare.split(separator: " ").map(String.init).filter { number($0) == nil })
                if !parts.isEmpty, inside.contains(where: { heads.contains($0.dish) && parts.isSubset(of: $0.parts) }) { continue }
                if let s = small(bare, on: dish), let f = named(s.food) {
                    out.append(Found(text: p.text, food: f, servings: s.servings, amount: s.amount, with: true)); continue
                }
            }
            var f = part(p.text, own)
            f.with = p.with && !out.isEmpty
            if !p.with || dish.isEmpty { dish = normal(f.text + " " + (f.food?.name ?? "")) }
            out.append(f)
        }
        return out
    }

    private static func part(_ said: String, _ own: [String: CatalogFood]) -> Found {
        // The whole thing is a food's name: "quarter pounder", "double cheeseburger".
        var words = said.split(separator: " ").map(String.init)
        let article = words.first.map { ["a", "an", "one", "the", "my"].contains($0) } ?? false
        if !words.isEmpty, let f = named(said, mine: own), number(words[0]) == nil || index[normal(said)] != nil && !article && Double(words[0]) == nil {
            let last = words.last ?? ""
            // "An egg", "a taco": one of them. "Eggs" on its own is more than one.
            if article, let n = servings(1, "", of: f, said: said), n != 1, !words.contains("some"), last == one(last) { return Found(text: said, food: f, servings: n, amount: "1", sized: true) }
            if !article, last != one(last), label(f).n == 1, ["egg", "medium", "taco"].contains(label(f).unit) { return Found(text: said, food: f, servings: 2, amount: "2") }
            return Found(text: said, food: f)
        }

        // How many, of what.
        var n: Double?, unitSaid = "", size = 1.0, about = false
        func eat() { words.removeFirst() }
        while let w = words.first {
            if ["a", "an", "of", "the", "my", "some", "about", "around", "roughly", "whole", "full", "entire"].contains(w), words.count > 1 { if w == "whole", n == nil { n = 1 }; eat(); continue }
            if let v = number(w), words.count > 1 {
                // "Half a dozen" and "two dozen" multiply; "1 ½" adds.
                if let had = n { n = w == "dozen" || had == 0.5 && v >= 1 ? had * v : v < 1 ? had + v : had * v } else { n = !unitSaid.isEmpty && v < 1 ? 1 + v : v }   // "a cup ½"
                eat(); continue
            }
            if let g = glued(w), words.count > 1 { n = g.0; unitSaid = g.1; eat(); continue }      // "150g"
            if unitSaid.isEmpty, let u = unit(w), words.count > 1, !(u == "side" && words.count == 2 && words[1] == "salad"), named(words.joined(separator: " "), mine: own) == nil || n != nil && index[normal(words.joined(separator: " "))] == nil {
                unitSaid = u; eat(); continue
            }
            if w == "fl" || w == "heaping" || w == "level" || w == "big" && words.count > 2 && unit(words[1]) != nil { if w == "big" { size = 1.3 }; eat(); continue }
            if let s = sizes[w] ?? grande[w], words.count > 1, index[normal(words.joined(separator: " "))] == nil { size = s; about = true; eat(); continue }
            break
        }
        if words.first == "extra", words.count > 2, words[1] == "large" { size = 1.6; about = true; words.removeFirst(2) }
        let text = words.joined(separator: " ")
        guard let f = named(text, mine: own) else { return Found(text: said) }
        let oneOf = n ?? 1

        if let g = weights[unitSaid] {
            guard let per = f.grams, per > 0 else { return Found(text: said) }
            return Found(text: text, food: f, servings: oneOf * g / per, amount: "\(spoken(oneOf)) \(unitSaid)", sized: true, grams: oneOf * g)
        }
        guard n != nil || !unitSaid.isEmpty || article || about else { return Found(text: text, food: f) }
        // "A small coffee": the size is the amount.
        guard let count = n == nil && unitSaid.isEmpty && (about || last(text) != one(last(text))) ? 1 : servings(oneOf, unitSaid, of: f, said: text) else { return Found(text: said) }
        let vague = ["bowl", "plate", "handful", "serving", "helping", "order", "side", "portion", "some", "bunch", "mug", "glass", "basket"].contains(unitSaid)
        let amount = [size == 1 ? "" : size < 1 ? "small" : "large", n == nil && unitSaid.isEmpty && about ? "" : spoken(oneOf), unitSaid].filter { !$0.isEmpty }.joined(separator: " ")
        return Found(text: text, food: f, servings: count * size, amount: amount, sized: !vague && !(n == nil && unitSaid.isEmpty && !article))
    }
    private static func last(_ s: String) -> String { s.split(separator: " ").last.map(String.init) ?? "" }

    private static func glued(_ w: String) -> (Double, String)? {
        guard let cut = w.firstIndex(where: { $0.isLetter }), cut != w.startIndex, let n = number(String(w[..<cut])), let u = unit(String(w[cut...])) else { return nil }
        return (n, u)
    }
    /// 0.5 → "½", 1.5 → "1½", 12 → "12".
    static func spoken(_ n: Double) -> String {
        let whole = n.rounded(.down), rest = n - whole
        for (v, s) in [(0.5, "½"), (0.25, "¼"), (0.75, "¾"), (1.0 / 3, "⅓"), (2.0 / 3, "⅔"), (0.125, "⅛")] where abs(rest - v) < 0.01 { return whole == 0 ? s : "\(Int(whole))\(s)" }
        return n.formatted(.number.precision(.fractionLength(0...2)))
    }
}
