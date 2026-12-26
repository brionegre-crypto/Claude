import Foundation

// Meal planning without any screens or AI: what you asked for, what's left to ask, what to leave out, which day gets
// which dish, and the shopping list. Plain Foundation, so it's tested on its own.

/// Everything the walkthrough finds out.
struct MealBrief: Codable, Equatable {
    var prompt = ""
    var startIn = 0                 // days from today
    var days = 3
    var meals: [String] = ["dinner"]
    var adults = 2
    var kids = 0
    var minutes = 0                 // longest cooking time, 0 for any
    var budget = "any"              // low | any | treat
    var dollars: Int?
    var tastes: [String] = []
    var avoid: [String] = []
    var have: [String] = []
    var leftovers = false

    /// How much food: a child eats about half.
    var servings: Double { max(0.5, Double(adults) + Double(kids) * 0.5) }
    static let order = ["breakfast", "lunch", "dinner", "snack"]
    var orderedMeals: [String] { MealBrief.order.filter { meals.contains($0) } }

    /// How many different dishes to pick for a meal: breakfasts and lunches repeat, and leftovers cover a second night.
    func dishes(_ meal: String) -> Int {
        let d = max(1, days)
        if meal == "dinner" { return leftovers ? (d + 1) / 2 : d }
        return min(d, d > 3 ? 3 : (leftovers ? 1 : 2))
    }
}

/// The questions, in order. Anything your request already answered isn't asked.
enum MealAsk: String, CaseIterable, Identifiable {
    case days, meals, people, tastes, avoid, time, have
    var id: String { rawValue }
}

enum MealReader {
    private static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "twelve": 12]
    private static let num = "(\\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|twelve)"
    private static func value(_ s: String) -> Int? { Int(s) ?? numbers[s] }

    /// The groups of the first match, without the whole match.
    static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<max(1, m.numberOfRanges)).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
    private static func has(_ words: [String], _ s: String) -> Bool { words.contains { match("\\b\($0)\\b", s) != nil } }

    static let tasteWords = ["mexican", "italian", "thai", "indian", "chinese", "japanese", "korean", "greek", "mediterranean", "american", "southern", "soul food", "caribbean", "middle eastern",
                             "chicken", "beef", "fish", "salmon", "turkey", "shrimp", "eggs", "beans", "pasta", "rice", "soup", "salad", "tacos", "curry", "stir fry", "one pan", "slow cooker", "grill",
                             "spicy", "comfort food", "healthy", "high protein", "low carb", "kid friendly", "light"]
    private static let same = ["one-pan": "one pan", "one pot": "one pan", "sheet pan": "one pan", "crockpot": "slow cooker", "crock pot": "slow cooker", "grilling": "grill", "bbq": "grill", "protein": "high protein",
                               "keto": "low carb", "kid-friendly": "kid friendly", "kids like": "kid friendly", "cozy": "comfort food", "stir-fry": "stir fry"]

    /// What you said, and which questions that settles.
    static func read(_ text: String, from start: MealBrief = MealBrief(), weekday: Int = Calendar.current.component(.weekday, from: Date())) -> (brief: MealBrief, known: Set<MealAsk>) {
        var b = start
        b.prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        b.dollars = nil
        var known = Set<MealAsk>()
        let s = text.lowercased().replacingOccurrences(of: "’", with: "'")

        // How long for.
        if let m = match("\\b\(num)\\s+(?:\\w+\\s+)?(?:days?|nights?|dinners?|lunches|breakfasts?|meals)\\b", s), let n = value(m[0]) {
            b.days = min(14, max(1, n)); known.insert(.days)
        } else if has(["tonight", "today", "this evening"], s) { b.days = 1; b.startIn = 0; known.insert(.days) }
        else if has(["weeknights?", "weekdays?", "work week", "workweek", "school week"], s) { b.days = 5; b.startIn = weekday == 1 ? 1 : weekday == 7 ? 2 : 0; known.insert(.days) }
        else if has(["weekend"], s) { b.days = weekday == 1 ? 1 : 2; b.startIn = weekday == 1 ? 0 : 7 - weekday; known.insert(.days) }
        else if has(["week", "weekly", "all week"], s) { b.days = 7; known.insert(.days) }
        else if has(["couple of (?:days|nights|dinners)"], s) { b.days = 2; known.insert(.days) }
        else if has(["few (?:days|nights|dinners|meals)"], s) { b.days = 3; known.insert(.days) }
        else if has(["party", "guests", "potluck", "birthday"], s) { b.days = 1; known.insert(.days) }
        if has(["tomorrow"], s) { b.startIn = 1; if !known.contains(.days) { b.days = 1; known.insert(.days) } }
        if has(["next week"], s) { b.startIn = weekday == 2 ? 7 : (9 - weekday) % 7 }

        // Which meals.
        var meals: [String] = []
        if has(["breakfasts?", "brunch"], s) { meals.append("breakfast") }
        if has(["lunch(?:es)?"], s) { meals.append("lunch") }
        if has(["dinners?", "suppers?", "tonight", "this evening", "weeknights?", "nights?"], s) { meals.append("dinner") }
        if has(["snacks?"], s) { meals.append("snack") }
        if has(["all (?:my |the |our |three )?meals", "every meal", "three meals", "3 meals a day"], s) { meals = ["breakfast", "lunch", "dinner"] }
        if !meals.isEmpty { b.meals = meals; known.insert(.meals) }

        // How many people.
        let kids = match("\\b\(num)\\s+(?:\\w+\\s+)?(?:kids|kid|children|child|toddlers?)\\b", s).flatMap { value($0[0]) }
        let adults = match("\\b\(num)\\s+(?:adults?|grown[- ]?ups?)\\b", s).flatMap { value($0[0]) }
        let all = match("\\b(?:family|party|group|household) of \(num)\\b", s).flatMap { value($0[0]) }
            ?? match("\\b\(num)\\s+(?:people|persons|of us|guests)\\b", s).flatMap { value($0[0]) }
            ?? match("\\bfor \(num)\\b(?!\\s+(?:(?!this|the|next|all)\\w+\\s+)?(?:days?|nights?|dinners?|lunches|breakfasts?|meals|min|minutes|hours?|weeks?|bucks|dollars|kids?|children|child|adults?|toddlers?))", s).flatMap { value($0[0]) }
        if let kids { b.kids = min(12, kids) }
        if let adults { b.adults = min(20, adults); if kids == nil { b.kids = 0 }; known.insert(.people) }
        else if let all { b.adults = min(30, max(1, all - (kids ?? 0))); if kids == nil { b.kids = 0 }; known.insert(.people) }
        else if has(["just me", "for me", "for myself", "by myself", "solo", "i live alone"], s) && kids == nil { b.adults = 1; b.kids = 0; known.insert(.people) }
        else if has(["me and my (?:wife|husband|partner|girlfriend|boyfriend|roommate)", "my (?:wife|husband|partner) and (?:i|me)", "couple"], s) && !has(["couple of"], s) {
            b.adults = 2; if kids == nil { b.kids = 0 }; known.insert(.people)
        }

        // Time and money.
        if let m = match("\\b(\\d{1,3})[ -]?(?:min|mins|minutes?)\\b", s), let n = Int(m[0]) { b.minutes = max(10, n); known.insert(.time) }
        else if has(["(?:an|one|1) hour"], s) { b.minutes = 60; known.insert(.time) }
        else if has(["quick", "fast", "easy", "simple", "no time", "busy"], s) { b.minutes = 30; known.insert(.time) }
        if has(["cheap", "budget", "affordable", "save money", "inexpensive", "tight on money"], s) { b.budget = "low" }
        else if has(["fancy", "special", "date night", "treat"], s) { b.budget = "treat" }
        if let m = match("\\$\\s?(\\d{1,4})", s) ?? match("\\b(\\d{1,4}) (?:dollars|bucks)\\b", s), let n = Int(m[0]) { b.dollars = n; b.budget = n <= 60 ? "low" : b.budget }

        // What to leave out. These words mustn't count as something you want.
        var wants = s
        var avoid: [String] = []
        for p in ["(?:allergic to|allergy to|allergies to|intolerant to|hates?|don't like|doesn't like|don't eat|doesn't eat|can't eat|can't have|avoiding|avoid|without)\\s+([a-z ,&-]+)", "\\bnot? (?:any )?([a-z]+(?: (?:meat|food|sauce))?(?: (?:or|nor) [a-z]+)*)\\b"] {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            for m in re.matches(in: wants, range: NSRange(wants.startIndex..., in: wants)).reversed() {
                guard let whole = Range(m.range, in: wants), let r = Range(m.range(at: 1), in: wants) else { continue }
                let said = wants[r].replacingOccurrences(of: "&", with: ",")
                let clause = said.components(separatedBy: " but ")[0].components(separatedBy: " for ")[0].components(separatedBy: " with ")[0]
                let words = list(clause).filter { !["time", "more", "one", "idea", "than", "clue", "problem", "need", "sure", "too"].contains($0.components(separatedBy: " ")[0]) }
                avoid += words
                // Only the words left out go: "allergic to nuts but love pasta" still wants pasta.
                guard !words.isEmpty, let end = wants.index(r.lowerBound, offsetBy: clause.count, limitedBy: r.upperBound) else { continue }
                wants.removeSubrange(whole.lowerBound..<end)
            }
        }
        for m in ["dairy", "gluten", "nut", "peanut", "soy", "egg", "sugar"] where has(["\(m)[- ]free", "\(m) allergy"], s) { avoid.append(m) }
        if has(["vegan"], s) { avoid.append("animal products") } else if has(["vegetarian", "meatless", "no meat"], s) { avoid.append("meat and fish") } else if has(["pescatarian"], s) { avoid.append("meat") }
        if has(["halal"], s) { avoid += ["pork", "alcohol"] }
        if has(["kosher"], s) { avoid += ["pork", "shellfish"] }
        if !avoid.isEmpty { b.avoid = unique(start.avoid + avoid); known.insert(.avoid) }

        // What sounds good.
        for (k, v) in same { wants = wants.replacingOccurrences(of: k, with: v) }
        let tastes = tasteWords.filter { has([$0], wants) }

        // What you have.
        if let m = match("(?:i have|we have|i've got|we've got|use up|using up|use the|leftover)\\s+(?:some |a |the |my |our )?([a-z ,&-]+)", wants) {
            let have = list(m[0].components(separatedBy: " in the ")[0].components(separatedBy: " for ")[0].components(separatedBy: " to use")[0]).filter { numbers[$0.components(separatedBy: " ")[0]] == nil && !["kids", "guests", "people", "company"].contains($0) }
            if !have.isEmpty { b.have = unique(have); known.insert(.have) }
        }
        let liked = tastes.filter { t in !b.have.contains { $0.contains(t) } }
        if !liked.isEmpty { b.tastes = liked; known.insert(.tastes) }
        if has(["leftovers", "meal prep", "batch cook(?:ing)?"], s) { b.leftovers = true }
        return (b, known)
    }

    /// "chicken, rice and some broccoli" as a list.
    static func list(_ s: String) -> [String] {
        unique(s.lowercased().replacingOccurrences(of: " and ", with: ",").replacingOccurrences(of: " or ", with: ",").replacingOccurrences(of: " nor ", with: ",").split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" }).map { w -> String in
            var t = w.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".-!")))
            for p in ["some ", "any ", "a ", "the ", "my "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
            return t
        }.filter { $0.count > 1 && $0.count < 40 })
    }
    static func unique(_ a: [String]) -> [String] { var seen = Set<String>(); return a.filter { seen.insert($0).inserted } }
}

// MARK: - Leaving things out

enum MealAvoid {
    static let common = ["meat and fish", "animal products", "meat", "dairy", "gluten", "nut", "peanut", "shellfish", "fish", "egg", "soy", "pork", "beef", "sugar", "spicy food", "mushrooms"]
    static func title(_ a: String) -> String {
        switch a {
        case "nut": return "Nuts"
        case "egg": return "Eggs"
        case "peanut": return "Peanuts"
        default: return a.prefix(1).uppercased() + a.dropFirst()
        }
    }

    private static let meats = ["meat", "chicken", "beef", "pork", "turkey", "bacon", "ham", "sausage", "lamb", "steak", "veal", "bison", "duck", "chorizo", "prosciutto", "salami", "pepperoni", "meatball", "brisket", "gelatin", "goat", "oxtail"]
    private static let fishes = ["fish", "salmon", "tuna", "cod", "tilapia", "sardine", "mackerel", "anchovy", "anchovies", "trout", "halibut", "mahi", "catfish", "snapper", "haddock"]
    private static let shells = ["shellfish", "shrimp", "prawn", "crab", "lobster", "scallop", "mussel", "clam", "oyster", "crawfish"]
    private static let dairy = ["milk", "cheese", "butter", "cream", "yogurt", "parmesan", "mozzarella", "cheddar", "feta", "ricotta", "ghee", "buttermilk", "kefir", "whey", "half-and-half", "paneer", "queso", "mascarpone", "brie", "gouda", "alfredo"]
    private static let nuts = ["nut", "almond", "walnut", "pecan", "cashew", "pistachio", "hazelnut", "macadamia", "pesto"]
    private static let words: [String: [String]] = [
        "meat": meats + ["beef broth", "chicken broth"], "meat and fish": meats + fishes + shells, "animal products": meats + fishes + shells + dairy + ["egg", "honey", "mayo", "mayonnaise"],
        "dairy": dairy, "milk": dairy, "lactose": dairy,
        "gluten": ["flour", "bread", "breadcrumb", "pasta", "spaghetti", "penne", "macaroni", "noodle", "couscous", "barley", "tortilla", "pita", "bun", "roll", "cracker", "bulgur", "farro", "wheat", "soy sauce", "naan", "pizza", "bagel", "orzo", "lasagna", "panko", "seitan", "ramen", "udon", "beer", "toast", "english muffin"],
        "nut": nuts + ["peanut"], "peanut": ["peanut", "satay"], "shellfish": shells, "seafood": shells + fishes, "fish": fishes + ["fish sauce", "worcestershire"],
        "egg": ["egg", "mayo", "mayonnaise", "omelet", "omelette", "frittata", "aioli", "quiche"], "soy": ["soy", "tofu", "edamame", "tempeh", "miso", "tamari", "teriyaki"],
        "pork": ["pork", "bacon", "ham", "prosciutto", "chorizo", "salami", "pepperoni", "pancetta", "lard", "sausage"], "red meat": ["beef", "pork", "lamb", "steak", "veal", "bison", "goat"],
        "beef": ["beef", "steak", "brisket", "oxtail"], "alcohol": ["wine", "beer", "vodka", "rum", "sherry", "mirin", "bourbon"], "sugar": ["sugar", "syrup", "candy", "honey", "molasses"],
        "spicy food": ["spicy", "jalapeno", "jalapeño", "cayenne", "hot sauce", "sriracha", "chili flakes", "chile", "harissa", "habanero", "gochujang"], "carbs": ["rice", "pasta", "bread", "potato", "noodle", "tortilla"],
    ]
    /// Names that contain an ingredient without being it.
    private static let not = [("peanut butter", "peanut"), ("almond butter", "almond"), ("coconut milk", "coconut"), ("coconut cream", "coconut"), ("coconut yogurt", "coconut"), ("almond milk", "almond"), ("oat milk", "oat"), ("soy milk", "soy"),
                              ("cocoa butter", "cocoa"), ("eggplant", "aubergine"), ("butternut", "winter"), ("nutmeg", "spice"), ("butter beans", "beans"), ("butter bean", "beans"), ("butter lettuce", "lettuce"), ("rice noodle", "rice"),
                              ("corn tortilla", "corn"), ("rice flour", "rice"), ("almond flour", "almond"), ("coconut flour", "coconut"), ("cornbread", "corn bread"), ("sweet potato noodle", "sweet potato"), ("ground chile", "chile"), ("chickpea pasta", "chickpea"),
                              ("vegan sausage", "vegan"), ("veggie burger", "veggie"), ("nutritional yeast", "yeast"), ("snap pea", "pea"), ("sugar snap", "snap")]

    /// The first thing you avoid that's in here, or nil.
    static func hit(_ avoid: [String], in text: String) -> String? {
        var t = text.lowercased()
        if t.contains("gluten-free") || t.contains("gluten free") {
            t = t.replacingOccurrences(of: "gluten[- ]free [a-z]+( [a-z]+)?", with: " ", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: "dairy[- ]free [a-z]+", with: " ", options: .regularExpression)
        for (from, to) in not { t = t.replacingOccurrences(of: from, with: to) }
        for a in avoid {
            let k = key(a)
            for w in words[k] ?? [k] where MealReader.match("\\b\(NSRegularExpression.escapedPattern(for: w))(?:e?s)?\\b", t) != nil { return a }
        }
        return nil
    }
    private static func key(_ a: String) -> String {
        let l = a.lowercased().trimmingCharacters(in: .whitespaces)
        if words[l] != nil { return l }
        let one = ShopMath.single(l)
        return ["spicy": "spicy food", "tree nut": "nut", "meats": "meat", "vegetarian": "meat and fish", "vegan": "animal products", "wheat": "gluten", "cheese": "cheese"][one] ?? one
    }
}

// MARK: - Dishes and the plan

struct MealDish: Codable, Equatable, Identifiable {
    /// For one adult serving.
    struct Item: Codable, Equatable { var name: String; var qty: Double; var unit: String }
    var id = UUID().uuidString
    var name: String
    var meal: String
    var why = ""
    var minutes = 30
    var kcal = 0                     // per serving, about
    var protein = 0
    var tags: [String] = []
    var cost = 2
    var items: [Item] = []
    var steps: [String] = []
    var text: String { ([name, why] + items.map(\.name)).joined(separator: ", ") }
}

struct MealSlotPlan: Codable, Equatable, Identifiable {
    var day: Int
    var meal: String
    var dish: String
    var again = false                // leftovers from the day before
    var eaten = false
    var id: String { "\(day)-\(meal)" }
}

struct MealPlanDoc: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var brief: MealBrief
    var start: Date
    var dishes: [MealDish]
    var slots: [MealSlotPlan]

    func dish(_ s: MealSlotPlan) -> MealDish? { dishes.first { $0.id == s.dish } }
    func date(_ day: Int) -> Date { Calendar.current.date(byAdding: .day, value: day, to: start) ?? start }
    var lastDay: Date { date(max(0, (slots.map(\.day).max() ?? 0))) }
    /// How many times a dish is eaten.
    func uses(_ id: String) -> Int { slots.filter { $0.dish == id }.count }
    /// Servings to cook in one go: enough for tonight and the leftovers after it.
    func cooked(_ id: String) -> Double {
        let mine = slots.filter { $0.dish == id }
        let times = max(1, mine.filter { !$0.again }.count)
        return brief.servings * Double(max(1, mine.count)) / Double(times)
    }

    /// Puts another dish in one slot, and forgets dishes nobody eats any more.
    mutating func swap(_ slot: String, for d: MealDish) {
        guard let i = slots.firstIndex(where: { $0.id == slot }) else { return }
        if !dishes.contains(where: { $0.id == d.id }) { dishes.append(d) }
        slots[i].dish = d.id
        slots[i].again = false
        slots[i].eaten = false
        // Tomorrow's "leftovers" of the old dish have to be cooked now.
        for j in slots.indices where slots[j].again {
            let before = slots.contains { $0.meal == slots[j].meal && $0.day == slots[j].day - 1 && $0.dish == slots[j].dish }
            if !before { slots[j].again = false }
        }
        dishes.removeAll { x in !slots.contains { $0.dish == x.id } }
    }
    mutating func trade(_ a: String, _ b: String) {
        guard a != b, let i = slots.firstIndex(where: { $0.id == a }), let j = slots.firstIndex(where: { $0.id == b }) else { return }
        let d = slots[i].dish, e = slots[i].eaten
        slots[i].dish = slots[j].dish; slots[i].eaten = slots[j].eaten
        slots[j].dish = d; slots[j].eaten = e
        for k in slots.indices {
            let same = slots.contains { $0.meal == slots[k].meal && $0.day == slots[k].day - 1 && $0.dish == slots[k].dish }
            slots[k].again = brief.leftovers && same
        }
    }
    mutating func remove(_ slot: String) {
        slots.removeAll { $0.id == slot }
        dishes.removeAll { x in !slots.contains { $0.dish == x.id } }
    }
}

enum MealWeek {
    /// Gives every meal of every day a dish. Leftovers sit on the night after; otherwise dishes take turns.
    static func slots(_ b: MealBrief, picked: [MealDish]) -> [MealSlotPlan] {
        var out: [MealSlotPlan] = []
        for meal in b.orderedMeals {
            let mine = picked.filter { $0.meal == meal }
            guard !mine.isEmpty else { continue }
            for d in 0..<max(1, b.days) {
                let i = b.leftovers && mine.count < b.days ? d * mine.count / b.days : d % mine.count
                let again = b.leftovers && out.contains { $0.meal == meal && $0.day == d - 1 && $0.dish == mine[i].id }
                out.append(MealSlotPlan(day: d, meal: meal, dish: mine[i].id, again: again))
            }
        }
        return out.sorted { ($0.day, MealBrief.order.firstIndex(of: $0.meal) ?? 9) < ($1.day, MealBrief.order.firstIndex(of: $1.meal) ?? 9) }
    }
}

// MARK: - Amounts and shopping

struct ShopItem: Equatable, Identifiable {
    var name: String
    var amount: String
    var aisle: String
    var have: Bool                    // you said you have it, or it's a staple most kitchens do
    var id: String { name.lowercased() + "|" + amount }
    var title: String { amount.isEmpty ? name : "\(name) (\(amount))" }
}

enum ShopMath {
    static let staples: Set<String> = ["salt", "pepper", "black pepper", "water", "salt and pepper", "olive oil", "oil", "vegetable oil", "cooking oil", "ice"]

    static func single(_ s: String) -> String {
        let w = s.trimmingCharacters(in: .whitespaces)
        for keep in ["hummus", "asparagus", "couscous", "swiss", "molasses", "citrus", "lettuces", "greens", "oats", "grits", "sprouts"] where w.hasSuffix(keep) { return w }
        if w.hasSuffix("ies"), w.count > 4, !w.hasSuffix("cookies") { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("oes") || w.hasSuffix("ches") || w.hasSuffix("shes") { return String(w.dropLast(2)) }
        if w.hasSuffix("leaves") { return String(w.dropLast(6)) + "leaf" }
        if w.hasSuffix("s"), !w.hasSuffix("ss"), w.count > 3 { return String(w.dropLast()) }
        return w
    }

    /// One name for the same food: "2 large onions, diced" and "Onion" are both "onion".
    static func key(_ name: String) -> String {
        var t = name.lowercased().components(separatedBy: ",")[0].components(separatedBy: "(")[0]
        t = t.replacingOccurrences(of: "\\b(fresh|large|small|medium|chopped|diced|minced|sliced|grated|shredded|ripe|cooked|boneless|skinless|extra virgin|extra-virgin|low[- ]sodium|unsalted|of|for serving|to taste)\\b", with: " ", options: .regularExpression)
        let words = t.split(separator: " ").map(String.init)
        guard let last = words.last else { return name.lowercased() }
        return (words.dropLast() + [single(last)]).joined(separator: " ")
    }

    static func unit(_ raw: String) -> String {
        let u = raw.lowercased().trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        switch u {
        case "teaspoon", "teaspoons", "tsp", "tsps": return "tsp"
        case "tablespoon", "tablespoons", "tbsp", "tbsps", "tbs": return "tbsp"
        case "cup", "cups", "c": return "cup"
        case "ounce", "ounces", "oz": return "oz"
        case "pound", "pounds", "lb", "lbs": return "lb"
        case "gram", "grams", "g": return "g"
        case "kilogram", "kilograms", "kg": return "kg"
        case "milliliter", "milliliters", "ml": return "ml"
        case "liter", "liters", "l": return "l"
        case "", "whole", "piece", "pieces", "count", "each", "unit", "units", "medium", "large", "small", "item", "items", "none": return ""
        default: return single(u)
        }
    }
    /// The kind of measure and how many of its smallest unit: teaspoons, ounces, grams, milliliters, or the unit itself.
    private static func base(_ q: Double, _ unit: String) -> (kind: String, qty: Double) {
        switch unit {
        case "tsp": return ("vol", q)
        case "tbsp": return ("vol", q * 3)
        case "cup": return ("vol", q * 48)
        case "oz": return ("wt", q)
        case "lb": return ("wt", q * 16)
        case "g": return ("g", q)
        case "kg": return ("g", q * 1000)
        case "ml": return ("ml", q)
        case "l": return ("ml", q * 1000)
        default: return ("u:" + unit, q)
        }
    }

    /// "1½ lb", "¾ cup", "3". Shopping rounds up; a recipe rounds to the nearest you can measure.
    static func text(_ kind: String, _ q: Double, up: Bool) -> String {
        guard q > 0 else { return "" }
        func quarter(_ v: Double) -> Double { let x = up ? (v * 4 - 0.01).rounded(.up) : (v * 4).rounded(); return max(1, x) / 4 }
        switch kind {
        case "vol":
            if q >= 11.9 { let v = quarter(q / 48); return "\(fraction(v)) \(v > 1 ? "cups" : "cup")" }
            if q >= 3 { let v = up ? (q / 3 - 0.01).rounded(.up) : (q / 1.5).rounded() / 2; return "\(fraction(max(1, v))) tbsp" }
            return "\(fraction(quarter(q))) tsp"
        case "wt":
            if q >= 16 { return "\(fraction(quarter(q / 16))) lb" }
            return "\(fraction(max(1, up ? (q - 0.01).rounded(.up) : q.rounded()))) oz"
        case "g":
            if q >= 1000 { return "\(fraction(quarter(q / 1000))) kg" }
            return "\(Int(max(5, (q / 5).rounded(up ? .up : .toNearestOrAwayFromZero) * 5))) g"
        case "ml":
            if q >= 1000 { return "\(fraction(quarter(q / 1000))) l" }
            return "\(Int(max(5, (q / 5).rounded(up ? .up : .toNearestOrAwayFromZero) * 5))) ml"
        default:
            let u = String(kind.dropFirst(2))
            let v = up ? max(1, (q - 0.01).rounded(.up)) : max(0.5, (q * 2).rounded() / 2)
            if u.isEmpty { return fraction(v) }
            return "\(fraction(v)) \(v > 1 ? plural(u) : u)"
        }
    }
    static func plural(_ u: String) -> String {
        if u.hasSuffix("ch") || u.hasSuffix("sh") || u.hasSuffix("x") { return u + "es" }
        if u.hasSuffix("leaf") { return String(u.dropLast(1)) + "ves" }
        return u.hasSuffix("s") ? u : u + "s"
    }
    static func fraction(_ v: Double) -> String {
        let whole = Int(v)
        let part: String
        switch Int(((v - Double(whole)) * 4).rounded()) { case 1: part = "¼"; case 2: part = "½"; case 3: part = "¾"; case 4: return "\(whole + 1)"; default: part = "" }
        return whole == 0 && !part.isEmpty ? part : "\(whole)\(part)"
    }

    /// A dish's ingredient for this many servings.
    static func line(_ i: MealDish.Item, servings: Double) -> String {
        let b = base(i.qty * servings, unit(i.unit))
        return text(b.kind, b.qty, up: false)
    }

    /// Everything to buy, the same food added up once.
    static func shopping(_ p: MealPlanDoc) -> [ShopItem] {
        struct Sum { var name: String; var kinds: [(kind: String, qty: Double)] }
        var order: [String] = []
        var sums: [String: Sum] = [:]
        for d in p.dishes {
            let n = Double(p.uses(d.id)) * p.brief.servings
            guard n > 0 else { continue }
            for i in d.items {
                let k = key(i.name)
                if sums[k] == nil {
                    let shown = i.name.components(separatedBy: ",")[0].trimmingCharacters(in: .whitespaces)
                    sums[k] = Sum(name: shown.prefix(1).uppercased() + shown.dropFirst(), kinds: [])
                    order.append(k)
                }
                let b = base(max(0, i.qty) * n, unit(i.unit))
                if let at = sums[k]!.kinds.firstIndex(where: { $0.kind == b.kind }) { sums[k]!.kinds[at].qty += b.qty } else { sums[k]!.kinds.append(b) }
            }
        }
        let have = p.brief.have.map { key($0) }
        return order.map { k in
            let s = sums[k]!
            let amount = s.kinds.map { text($0.kind, $0.qty, up: true) }.filter { !$0.isEmpty }.joined(separator: " + ")
            let mine = have.contains { h in k == h || k.hasSuffix(" " + h) || k.hasPrefix(h + " ") || h.hasSuffix(" " + k) }
            return ShopItem(name: s.name, amount: amount, aisle: aisle(k), have: mine || staples.contains(k))
        }
        .sorted { ($0.aisle, $0.name) < ($1.aisle, $1.name) }
    }

    static let aisles: [(String, [String])] = [
        ("Frozen", ["frozen"]),
        ("Pantry", ["canned", "broth", "stock", "sauce", "salsa", "paste", "vinegar", "oil", "powder", "dried", "spice", "seasoning", "cumin", "paprika", "oregano", "cinnamon", "curry", "honey", "syrup", "sugar", "peanut butter", "almond butter", "coconut milk",
                    "crushed tomato", "diced tomato", "black bean", "kidney bean", "white bean", "chickpea", "lentil", "bean", "rice", "quinoa", "pasta", "spaghetti", "penne", "noodle", "oat", "flour", "couscous", "orzo", "seed", "nut", "almond", "pecan", "cashew",
                    "mustard", "mayo", "olives", "raisin", "granola", "breadcrumb", "salt", "black pepper", "chili flakes", "grits", "pesto", "hummus", "chia", "tuna can", "canned tuna"]),
        ("Meat & seafood", ["salmon", "sardine", "mackerel", "chicken", "beef", "turkey", "fish", "steak", "bison", "lamb", "shrimp", "cod", "tilapia", "pork", "sausage", "bacon", "ham", "tuna"]),
        ("Dairy & eggs", ["egg", "yogurt", "milk", "cheese", "kefir", "butter", "cream", "parmesan", "mozzarella", "cheddar", "feta", "ricotta", "tofu"]),
        ("Bakery", ["bread", "tortilla", "wrap", "pita", "bun", "naan", "roll", "bagel", "toast"]),
    ]
    static func aisle(_ item: String) -> String {
        let s = " " + item.lowercased()
        if s.contains("eggplant") || s.contains("butternut") || s.contains("green bean") || s.contains("bell pepper") { return "Produce" }
        for (name, words) in aisles where words.contains(where: { s.contains(" " + $0) }) { return name }
        return "Produce"
    }
}
