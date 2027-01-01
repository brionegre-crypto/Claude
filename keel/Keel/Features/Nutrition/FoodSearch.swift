import SwiftUI
import SwiftData
import PhotosUI
import Vision
import FoundationModels

// MARK: - A food you can pick: from Keel's catalog, your own history, your scanned library, or the open food database

struct CatalogFood: Identifiable, Hashable, Codable {
    enum Source: String, Codable { case catalog, mine, library, web, photo }
    var id: String
    var emoji: String
    var name: String
    var aliases: [String] = []
    var serving: String
    var grams: Double?
    var facts: NutritionFacts             // for one serving
    var words: [String] = []              // what the camera calls it
    var imageURL: String?
    var barcode: String?
    var brand: String = ""
    var ingredients: String = ""
    var source: Source = .catalog
    var timesEaten = 0

    var kcal: Int { Int((facts.calories ?? 0).rounded()) }
}

private struct RankedFood { let food: CatalogFood; let score: Int; let order: Int }

enum FoodCatalog {
    /// The everyday list, which also feeds food ideas and the camera.
    static let core: [CatalogFood] = raw.split(separator: "\n").compactMap { parse(String($0)) }
    static let all: [CatalogFood] = core + rawMore.split(separator: "\n").compactMap { parse(String($0)) }

    static func parse(_ line: String) -> CatalogFood? {
        let c = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard c.count == 13 else { return nil }
        func d(_ i: Int) -> Double { Double(c[i]) ?? 0 }
        var f = NutritionFacts()
        f.calories = d(5); f.protein = d(6); f.carbs = d(7); f.fat = d(8)
        f.fiber = d(9); f.sugar = d(10); f.sodiumMg = d(11)
        f.servingLabel = c[3]
        return CatalogFood(id: "c:" + c[1].lowercased(), emoji: c[0], name: c[1],
                           aliases: c[2].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                           serving: c[3], grams: d(4), facts: f,
                           words: c[12].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
    }

    /// How well a food matches what's typed so far (0 = not at all).
    static func score(_ f: CatalogFood, _ q: String) -> Int {
        let n = f.name.lowercased()
        let aliases = f.aliases.map { $0.lowercased() }
        if n == q || aliases.contains(q) { return 100 }
        if n.hasPrefix(q) { return 85 }
        if aliases.contains(where: { $0.hasPrefix(q) }) { return 70 }
        let words = n.split(whereSeparator: { !$0.isLetter }).map(String.init)
        if words.contains(where: { $0.hasPrefix(q) }) { return 60 }
        if n.contains(q) { return 45 }
        if aliases.contains(where: { $0.contains(q) }) { return 35 }
        let tokens = q.split(separator: " ").map(String.init).filter { $0.count > 1 }
        if tokens.count > 1 {
            let hay = ([n] + aliases).joined(separator: " ")
            if tokens.allSatisfy({ hay.contains($0) }) { return 40 }
        }
        if !f.brand.isEmpty, f.brand.lowercased().hasPrefix(q) { return 30 }
        return 0
    }

    /// Best matches first. Foods you eat often get a lift, so your usual comes up after a letter or two.
    static func search(_ query: String, in pool: [CatalogFood], limit: Int = 14) -> [CatalogFood] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var seen = Set<String>()
        // Ties keep the pool's order: your foods first, then the catalog, which lists everyday foods before variations.
        return pool.enumerated().compactMap { i, f -> RankedFood? in
            let s = score(f, q)
            guard s > 0 else { return nil }
            return RankedFood(food: f, score: s + min(25, f.timesEaten * 5) + (f.source == .mine ? 10 : 0), order: i)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        .compactMap { r -> CatalogFood? in
            let key = r.food.name.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return r.food
        }
        .prefix(limit).map { $0 }
    }

    /// The catalog food a camera label most likely means ("hamburger" → Hamburger).
    static func match(label: String) -> CatalogFood? {
        let l = label.lowercased()
        return all.first { $0.words.contains(l) }
            ?? all.first { $0.name.lowercased() == l }
            ?? all.first { f in f.words.contains { w in w.count > 3 && PhotoFood.label(l, means: w) } }     // whole words: "pineapple" isn't "apple"
    }

    /// A picture for any food name, borrowed from the closest catalog food.
    static func emoji(for name: String) -> String {
        search(name, in: all, limit: 1).first?.emoji ?? "🍽️"
    }
}

// MARK: - Typing several things at once: "2 eggs, toast and a latte"

enum MealPhrase {
    struct Part: Hashable {
        var servings: Double
        var text: String
        var unit = ""                    // "cup", "slice", "bowl", when you said one
        var counted = false              // you gave a number of them ("6 nuggets"), not servings or bowls

        /// How many of the food's own serving that is: "2 eggs" is one serving of a food measured by "2 eggs".
        func servings(of f: CatalogFood) -> Double {
            let label = f.serving.lowercased().split(separator: " ").map(String.init)
            guard label.count > 1, let n = Double(label[0]), n >= 2 else { return servings }
            let noun = MealHonest.words(label[1])
            if !unit.isEmpty, noun.contains(unit) { return servings / n }          // "2 cups" of a food measured by "2 cups"
            guard counted else { return servings }
            let each = !noun.isDisjoint(with: MealHonest.words(text)) || (noun.contains("piece") && !text.contains("roll"))
            return each || !noun.isDisjoint(with: ["slice", "strip", "link"]) ? servings / n : servings
        }
    }

    private static let numbers: [String: Double] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                                   "half": 0.5, "½": 0.5, "¼": 0.25, "¾": 0.75, "couple": 2, "few": 3]

    static func parts(_ text: String) -> [Part] {
        let pieces = text.lowercased()
            .replacingOccurrences(of: " with ", with: ",").replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: "&", with: ",").replacingOccurrences(of: "+", with: ",")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return pieces.map { piece in
            var words = piece.split(separator: " ").map(String.init)
            var n = 1.0, counted = false, said = ""
            if let first = words.first {
                if let v = Double(first.replacingOccurrences(of: "x", with: "")) { n = v; counted = true; words.removeFirst() }
                else if let v = numbers[first] { n = v; counted = v > 1; words.removeFirst(); if words.first == "of" { words.removeFirst() } }
            }
            if let unit = words.first, ["cups", "cup", "slices", "slice", "pieces", "piece", "bowls", "bowl", "glasses", "glass", "servings", "serving"].contains(unit), words.count > 1 {
                said = unit.hasSuffix("sses") ? "glass" : unit.hasSuffix("s") && unit != "glass" ? String(unit.dropLast()) : unit
                if !["slice", "piece"].contains(said) { counted = false }
                words.removeFirst()
                if words.first == "of" { words.removeFirst() }
            }
            return Part(servings: max(0.25, n), text: words.joined(separator: " "), unit: said, counted: counted)
        }
    }

    /// For a phrase with more than one food, the best food for each part.
    static func resolve(_ text: String, pool: [CatalogFood]) -> [PlateItem] {
        let found = MealRead.read(text, mine: pool.filter { $0.source == .mine })
        guard found.count > 1 || found.first?.sized == true else { return [] }
        return found.compactMap { p in p.food.map { PlateItem(food: $0, servings: p.servings) } }
    }
}

// MARK: - Your own foods: everything you've logged, with how often, and what you usually have at each meal

@MainActor
enum MyFoods {
    private static let picturesKey = "nutrition.foodPictures"

    static func picture(for name: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: picturesKey) as? [String: String])?[name.lowercased()]
    }
    static func remember(_ f: CatalogFood) {
        var d = (UserDefaults.standard.dictionary(forKey: picturesKey) as? [String: String]) ?? [:]
        d[f.name.lowercased()] = f.imageURL ?? f.emoji
        if d.count > 600 { d = Dictionary(uniqueKeysWithValues: d.prefix(500).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(d, forKey: picturesKey)
    }

    /// One food per name: the latest serving's numbers, and how many times you've had it.
    static func foods(from entries: [FoodEntry]) -> [CatalogFood] {
        var out: [String: CatalogFood] = [:]
        for e in entries {                                         // newest first
            let key = e.name.lowercased()
            if var f = out[key] { f.timesEaten += 1; out[key] = f; continue }
            let per = e.facts.scaled(1 / max(e.servings, 0.25))
            let pic = picture(for: e.name)
            let isURL = pic?.hasPrefix("http") == true
            out[key] = CatalogFood(id: "m:" + key, emoji: isURL ? FoodCatalog.emoji(for: e.name) : (pic ?? FoodCatalog.emoji(for: e.name)),
                                   name: e.name, serving: per.servingLabel == "estimate" || per.servingLabel.isEmpty ? "1 serving" : per.servingLabel,
                                   facts: per, imageURL: isURL ? pic : nil, barcode: e.barcode, source: .mine, timesEaten: 1)
        }
        return Array(out.values)
    }

    /// What you usually eat at this meal, most often first, then the catalog's usual picks for it.
    static func usual(entries: [FoodEntry], meal: String, mine: [CatalogFood]) -> [CatalogFood] {
        let counts = Dictionary(grouping: entries.filter { $0.meal == meal }, by: { $0.name.lowercased() }).mapValues(\.count)
        let byName = Dictionary(mine.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let yours = counts.sorted { $0.value > $1.value }.prefix(8).compactMap { byName[$0.key] }
        let starters: [String: [String]] = [
            "breakfast": ["Greek yogurt, plain", "Egg, large", "Oatmeal", "Banana", "Coffee, black", "Avocado toast", "Protein shake", "Toast, whole wheat"],
            "lunch": ["Chicken salad bowl", "Turkey sandwich", "Burrito bowl", "Poke bowl", "Grilled chicken breast", "Garden salad", "Tacos", "Wrap, chicken"],
            "dinner": ["Salmon fillet", "Grilled chicken breast", "Steak", "Spaghetti with marinara", "White rice", "Broccoli", "Chicken curry", "Roasted vegetables"],
            "snack": ["Apple", "Almonds", "Protein bar", "Greek yogurt, plain", "String cheese", "Hummus", "Dark chocolate", "Popcorn"],
        ]
        let fill = (starters[meal] ?? []).compactMap { n in FoodCatalog.all.first { $0.name == n } }
            .filter { f in !yours.contains { $0.name.lowercased() == f.name.lowercased() } }
        return Array((yours + fill).prefix(10))
    }
}

// MARK: - The open food database (branded and packaged foods, with photos)

@MainActor
enum FoodWebSearch {
    private static var cache: [String: [CatalogFood]] = [:]
    private static var lastAsk = Date.distantPast

    /// Products matching the words, with photos. The database asks apps to keep searches to a few a minute,
    /// so Keel waits for you to pause typing, spaces searches out and remembers every answer.
    static func search(_ query: String) async -> [CatalogFood] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 3 else { return [] }
        if let c = cache[q] { return c }
        let wait = 4 - Date().timeIntervalSince(lastAsk)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        if Task.isCancelled { return [] }
        lastAsk = Date()
        var comps = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl")!
        comps.queryItems = [
            URLQueryItem(name: "search_terms", value: q), URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"), URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "12"), URLQueryItem(name: "sort_by", value: "unique_scans_n"),
            URLQueryItem(name: "fields", value: "code,product_name,product_name_en,brands,image_front_small_url,serving_size,serving_quantity,nutriments,ingredients_text"),
        ]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Keel/1.0 (iOS food search)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10
        // USDA's verified lab data (plain foods) alongside the open database's branded products.
        async let verified = FoodUSDA.search(q)
        async let labels = FoodUSDA.searchBranded(q)
        var foods: [CatalogFood] = []
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let products = obj["products"] as? [[String: Any]] { foods = products.compactMap(food(from:)) }
        // Plain lab-measured foods first, then makers' labels, then the open database (one entry per barcode).
        let branded = await labels
        let offCodes = Set(foods.compactMap { $0.barcode.map { String($0.drop { $0 == "0" }) } })
        foods = await verified + branded.filter { !offCodes.contains(String(($0.barcode ?? "").drop { $0 == "0" })) || $0.barcode == nil } + foods
        let good = foods.filter { !FoodCheck.check($0.facts, grams: $0.grams).isSuspicious }
        foods = good + foods.filter { FoodCheck.check($0.facts, grams: $0.grams).isSuspicious }
        cache[q] = foods
        return foods
    }

    private static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    // MARK: As you type (with photos)

    private static var suggestCache: [String: [CatalogFood]] = [:]

    /// Brand and product suggestions while you type, with product photos: Open Food Facts' fast search, which
    /// matches the start of each word ("kirkl chick" finds Kirkland chicken). Answers in a few milliseconds and is
    /// remembered, so going back over the same letters is instant. Falls back to the slower search if it fails.
    static func suggest(_ query: String) async -> [CatalogFood] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { return [] }
        if let c = suggestCache[q] { return c }
        let words = q.split(whereSeparator: { $0.isWhitespace }).map { String($0).filter { $0.isLetter || $0.isNumber || $0 == "'" } }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        let lucene = words.map { $0.count >= 2 ? $0 + "*" : $0 }.joined(separator: " ")
        var comps = URLComponents(string: "https://search.openfoodfacts.org/search")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: lucene), URLQueryItem(name: "page_size", value: "16"), URLQueryItem(name: "langs", value: "en"),
            URLQueryItem(name: "sort_by", value: "-unique_scans_n"),
            URLQueryItem(name: "fields", value: "code,product_name,product_name_en,brands,image_front_small_url,serving_size,serving_quantity,nutriments,ingredients_text"),
        ]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Keel/1.0 (iOS food search)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 6
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = obj["hits"] as? [[String: Any]] else {
            return q.count >= 3 ? await search(q) : []
        }
        var seen = Set<String>()
        let foods = hits.compactMap { loose(from: $0) }
            .filter { seen.insert(($0.brand + "|" + $0.name).lowercased()).inserted }
            // Ones with a photo first: that's what makes the list easy to scan.
            .sorted { ($0.imageURL != nil ? 1 : 0) > ($1.imageURL != nil ? 1 : 0) }
        if suggestCache.count > 300 { suggestCache.removeAll() }
        suggestCache[q] = foods
        return foods
    }

    /// Like `food(from:)`, but keeps products that don't have their nutrition in the search result yet
    /// (they're filled in by barcode when you pick one).
    static func loose(from p: [String: Any]) -> CatalogFood? {
        var item = p
        // The fast search returns brands as a list ("xx:chobani"); the product page as text.
        if let list = p["brands"] as? [String] {
            item["brands"] = list.map { b -> String in
                let raw = b.hasPrefix("xx:") ? String(b.dropFirst(3)) : b
                return raw.replacingOccurrences(of: "-", with: " ").capitalized
            }.first ?? ""
        }
        if let full = food(from: item) { return full }
        let name = OFFNumbers.name(main: p["product_name"] as? String, english: p["product_name_en"] as? String, code: p["code"] as? String ?? "")
        guard !name.isEmpty, let code = p["code"] as? String, !code.isEmpty else { return nil }
        var f = NutritionFacts(); f.servingLabel = "1 serving"
        return CatalogFood(id: "w:" + code, emoji: FoodCatalog.emoji(for: name), name: name, serving: "Tap for details",
                           grams: nil, facts: f, imageURL: p["image_front_small_url"] as? String, barcode: code,
                           brand: (item["brands"] as? String) ?? "", ingredients: (p["ingredients_text"] as? String) ?? "", source: .web)
    }

    /// Fills in the nutrition for a suggestion that came without it, from the product's barcode page.
    static func complete(_ f: CatalogFood) async -> CatalogFood {
        guard f.facts.calories == nil, let code = f.barcode, let p = try? await OpenFoodFacts.fetch(code) else { return f }
        var out = f
        out.facts = p.facts
        out.serving = p.facts.servingLabel.isEmpty ? "1 serving" : p.facts.servingLabel
        out.grams = p.servingGrams
        if out.ingredients.isEmpty { out.ingredients = p.ingredients }
        if out.imageURL == nil { out.imageURL = p.imageURL }
        if out.brand.isEmpty { out.brand = p.brand }
        return out
    }

    static func food(from p: [String: Any]) -> CatalogFood? {
        let name = OFFNumbers.name(main: p["product_name"] as? String, english: p["product_name_en"] as? String, code: p["code"] as? String ?? "")
        guard !name.isEmpty else { return nil }
        let n = p["nutriments"] as? [String: Any] ?? [:]
        let read = OFFNumbers.facts(n.compactMapValues { num($0) }, serving: p["serving_size"] as? String, quantity: num(p["serving_quantity"]))
        var f = read.facts
        guard f.calories != nil else { return nil }
        let serving = read.isServing ? ((p["serving_size"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "1 serving") : "100 g"
        f.servingLabel = serving
        let brand = ((p["brands"] as? String) ?? "").components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        let code = (p["code"] as? String) ?? ""
        return CatalogFood(id: "w:" + (code.isEmpty ? name.lowercased() : code), emoji: FoodCatalog.emoji(for: name), name: name, serving: serving,
                           grams: read.grams, facts: f,
                           imageURL: p["image_front_small_url"] as? String, barcode: code.isEmpty ? nil : code, brand: brand,
                           ingredients: (p["ingredients_text"] as? String) ?? "", source: .web)
    }
}

// MARK: - The plate: what you're about to log

struct PlateItem: Identifiable, Hashable {
    var id = UUID()
    var food: CatalogFood
    var servings: Double = 1
    var facts: NutritionFacts { food.facts.scaled(servings) }
}

@MainActor
enum PlateLogger {
    /// Logs each item as its own entry (so you can delete one later), checked against your diet, and saved to Apple Health.
    @discardableResult
    static func log(_ items: [PlateItem], meal: String, at date: Date, ctx: ModelContext) -> [FoodEntry] {
        var made: [FoodEntry] = []
        for item in items {
            let f = item.food
            let ingredients = f.ingredients.isEmpty ? f.name : f.ingredients
            let verdict = DietChecker.check(name: f.name, brand: f.brand, ingredientsText: ingredients, facts: item.facts).verdict
            var facts = item.facts
            facts.servingLabel = f.serving
            let e = NutritionLog.logMeal(name: f.name, ingredients: ingredients, facts: facts, verdict: verdict, meal: meal, ctx: ctx)
            e.servings = item.servings
            e.barcode = f.barcode
            e.date = date
            MyFoods.remember(f)
            made.append(e)
        }
        try? ctx.save()
        return made
    }
}

// MARK: - Pieces

/// The food's picture: its product photo when there is one, otherwise a soft tile with its emoji.
struct FoodThumb: View {
    let food: CatalogFood
    var size: CGFloat = 44

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        ZStack {
            shape.fill(Self.tint(food.name).opacity(0.18))
            Text(food.emoji).font(.system(size: size * 0.55))
            if let s = food.imageURL, let url = URL(string: s) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image { img.resizable().scaledToFill() } else { Color.clear }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    static func tint(_ name: String) -> Color {
        let palette: [Color] = [.orange, .green, .pink, .yellow, .mint, .teal, .red, .purple, .brown, .cyan]
        let n = name.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }   // same color every launch
        return palette[n % palette.count]
    }
}

/// "32P · 40C · 12F" in their colors.
struct MacroLine: View {
    let facts: NutritionFacts
    var body: some View {
        HStack(spacing: 6) {
            part(facts.protein, "P", DS.Palette.focus)
            part(facts.carbs, "C", .orange)
            part(facts.fat, "F", .pink)
        }
        .font(.caption2.weight(.semibold)).monospacedDigit()
    }
    private func part(_ v: Double?, _ l: String, _ c: Color) -> some View {
        Text("\(Int((v ?? 0).rounded()))\(l)").foregroundStyle(c)
    }
}

private struct FoodPickRow: View {
    let food: CatalogFood
    let added: Bool
    var onAdd: () -> Void
    var onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    FoodThumb(food: food)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(food.name).font(DS.Font.body).foregroundStyle(DS.Palette.ink).lineLimit(1)
                        HStack(spacing: 6) {
                            Text([food.brand.isEmpty ? nil : food.brand, food.serving, food.facts.calories == nil ? nil : "\(food.kcal) kcal"].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                            switch FoodCheck.check(food.facts, grams: food.grams) {
                            case .checked: Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(.green).accessibilityLabel("Numbers check out")
                            case .suspicious: Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange).accessibilityLabel("Numbers don't add up")
                            case .unchecked: EmptyView()
                            }
                        }
                        MacroLine(facts: food.facts)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: onAdd) {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title2).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(added ? DS.Palette.calm : DS.Palette.accent)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(added ? "Added \(food.name)" : "Add \(food.name)")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Log food: search with predictions, snap a meal, scan a barcode, build a plate, log it in one go

struct LogFoodView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var history: [FoodEntry]
    @Query(sort: \FoodProduct.lastScanned, order: .reverse) private var library: [FoodProduct]

    @State private var query = ""
    @State private var meal = FoodEntry.mealNow()
    @State private var when = Date()
    @State private var plate: [PlateItem] = []
    @State private var web: [CatalogFood] = []
    @State private var searchingWeb = false
    @State private var portion: CatalogFood?
    @State private var snapping = false
    @State private var scanning = false
    @State private var reviewing = false
    @State private var said: ConfirmSource?
    @State private var wholeDay: DayDraft?
    @State private var mine: [CatalogFood] = []
    @State private var pool: [CatalogFood] = FoodCatalog.all
    /// What was just logged, shown at the top: if this screen can't close itself (it's a tab, or the review sheet
    /// was still closing), you still see that it worked, and can log the next thing straight away.
    @State private var justLogged: String?
    @State private var leaveAfterReview = false

    init(startWithCamera: Bool = false) {
        let start = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        var d = FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.date >= start }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 600
        _history = Query(d)
        _snapping = State(initialValue: startWithCamera)
    }

    // Worked out once per keystroke (the screen reads them several times per redraw).
    @State private var local: [CatalogFood] = []
    @State private var phrase: [PlateItem] = []
    @State private var severalMeals = false
    private func recompute() {
        local = FoodCatalog.search(query, in: pool)
        phrase = query.count > 3 ? MealPhrase.resolve(query, pool: pool) : []
        severalMeals = DayTalk.read(query).count > 1
    }
    private var recent: [CatalogFood] {
        var seen = Set<String>()
        return history.compactMap { e -> CatalogFood? in
            let k = e.name.lowercased()
            guard !seen.contains(k) else { return nil }
            seen.insert(k)
            return mine.first { $0.name.lowercased() == k }
        }
        .prefix(12).map { $0 }
    }

    var body: some View {
        List {
            if let justLogged, query.isEmpty, plate.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(DS.Palette.calm)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Logged").font(DS.Font.headline)
                            Text(justLogged).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if query.isEmpty {
                Section {
                    FoodActionStrip {
                        Button { snapping = true } label: { BigAction(title: "Snap meal", icon: "camera") }
                        Button { scanning = true } label: { BigAction(title: "Barcode", icon: "barcode.viewfinder") }
                        Button { query = ""; focusHint = true } label: { BigAction(title: "Say it", icon: "text.bubble") }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                } footer: {
                    if focusHint { Text("Type it the way you'd say it: “2 eggs, toast and a latte”. Or a whole day: “eggs at 8, salad for lunch, pizza at 7pm”.") }
                }
                if !Fridge.all.isEmpty { Section { FridgeRow() } }
                let yesterday = history.filter { Calendar.current.isDateInYesterday($0.date) && $0.meal == meal }
                if !yesterday.isEmpty {
                    Section {
                        Button {
                            let items = yesterday.map { e -> PlateItem in
                                let f = mine.first { $0.name.lowercased() == e.name.lowercased() }
                                    ?? CatalogFood(id: "y:" + e.id.uuidString, emoji: FoodCatalog.emoji(for: e.name), name: e.name, serving: "1 serving",
                                                   facts: e.facts.scaled(1 / max(e.servings, 0.25)), source: .mine)
                                return PlateItem(food: f, servings: e.servings)
                            }
                            withAnimation(DS.spring) { plate.append(contentsOf: items) }
                            Haptics.success()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.uturn.backward.circle.fill").font(.title2).foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Same as yesterday's \(meal)").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                                    Text(yesterday.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                                }
                                Spacer()
                                Text("\(Int(yesterday.reduce(0) { $0 + ($1.facts.calories ?? 0) })) kcal").font(.caption.weight(.semibold)).monospacedDigit()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                let usual = MyFoods.usual(entries: history, meal: meal, mine: mine)
                if !usual.isEmpty {
                    Section(history.isEmpty ? "Popular for \(meal)" : "Your usual \(meal)") { rows(usual) }
                }
                if !recent.isEmpty { Section("Recent") { rows(recent) } }
            } else {
                Section {
                    Button { sayIt() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "text.bubble.fill").font(.title3).foregroundStyle(DS.Palette.accent).frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(severalMeals ? "Log all these meals" : "Log it as you said it").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                                Text("“\(query)”").font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("meal.sayit")
                }
                if phrase.count > 1 || (phrase.count == 1 && phrase[0].servings != 1) {
                    Section {
                        Button {
                            withAnimation(DS.spring) { plate.append(contentsOf: phrase) }
                            Haptics.success()
                            query = ""
                        } label: {
                            HStack(spacing: 12) {
                                HStack(spacing: -10) { ForEach(phrase.prefix(4)) { FoodThumb(food: $0.food, size: 34) } }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add all \(phrase.count)").font(DS.Font.headline)
                                    Text(phrase.map { "\($0.servings.formatted())× \($0.food.name)" }.joined(separator: ", "))
                                        .font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                                }
                                Spacer()
                                Text("\(Int(phrase.reduce(0) { $0 + ($1.facts.calories ?? 0) })) kcal").font(.caption.weight(.semibold)).monospacedDigit()
                            }
                        }
                        .buttonStyle(.plain)
                    } header: { Text("Keel heard") }
                }
                if !local.isEmpty { Section("Best matches") { rows(local) } }
                Section {
                    if searchingWeb && web.isEmpty {
                        HStack { ProgressView(); Text("Looking up products…").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                    }
                    rows(web)
                } header: { if searchingWeb || !web.isEmpty { Text("Products") } }
            }
        }
        .listStyle(.insetGrouped)
        .premiumBackground(.green)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search, or say what you ate all day")
        .onSubmit(of: .search) { sayIt() }
        .sheet(item: $said) { MealConfirmSheet(source: $0).presentationDetents([.large]) }
        .sheet(item: $wholeDay) { MealDaySheet(draft: $0) }
        .autocorrectionDisabled()
        .navigationTitle("Log food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Meal", selection: $meal) {
                        ForEach(["breakfast", "lunch", "dinner", "snack"], id: \.self) { Text($0.capitalized) }
                    }
                } label: { Label(meal.capitalized, systemImage: "fork.knife").labelStyle(.titleAndIcon) }
            }
        }
        .safeAreaInset(edge: .bottom) { if !plate.isEmpty { tray } }
        .task {
            mine = MyFoods.foods(from: history)
            let lib = library.prefix(300).map { p in
                CatalogFood(id: "l:" + p.barcode, emoji: FoodCatalog.emoji(for: p.displayName), name: p.displayName,
                            serving: p.facts.servingLabel, grams: p.servingGrams, facts: p.facts, imageURL: p.imageURL,
                            barcode: p.barcode, brand: p.brand, ingredients: p.ingredients, source: .library, timesEaten: min(5, p.scanCount))
            }
            pool = mine + lib + FoodCatalog.all
        }
        .onChange(of: query) { recompute() }
        .onChange(of: pool.count) { recompute() }
        .task(id: query) {
            let q = query
            // Earlier suggestions stay up until the new ones arrive (no empty flash between letters).
            guard q.count >= 2, MealPhrase.parts(q).count == 1 else { web = []; searchingWeb = false; return }
            try? await Task.sleep(for: .milliseconds(160))           // a beat between letters, then search
            if Task.isCancelled { return }
            searchingWeb = true
            let found = await FoodWebSearch.suggest(q)               // brands and products with photos, as you type
            if Task.isCancelled { return }
            let localNames = Set(local.map { $0.name.lowercased() })
            web = found.filter { !localNames.contains($0.name.lowercased()) }
            searchingWeb = false
        }
        .sheet(item: $portion) { f in
            NavigationStack {
                PortionView(food: f) { servings in
                    withAnimation(DS.spring) { plate.append(PlateItem(food: f, servings: servings)) }
                    Haptics.success()
                }
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $snapping) {
            NavigationStack {
                MealScanView { items in
                    withAnimation(DS.spring) { plate.append(contentsOf: items) }
                }
            }
        }
        .sheet(isPresented: $scanning) { NavigationStack { FoodScanView().macClose() } }
        .sheet(isPresented: $reviewing, onDismiss: {
            // Logged from the review sheet: leave only once it has closed (closing both at once left this screen stuck).
            if leaveAfterReview { leaveAfterReview = false; dismiss() }
        }) {
            NavigationStack { PlateReview(plate: $plate, meal: $meal, when: $when) { logPlate() }.macClose() }
                .presentationDetents([.medium, .large])
        }
    }

    @State private var focusHint = false

    private func rows(_ foods: [CatalogFood]) -> some View {
        ForEach(foods) { f in
            FoodPickRow(food: f, added: plate.contains { $0.food.id == f.id }, onAdd: {
                Haptics.tap()
                Task {
                    let full = await FoodWebSearch.complete(f)          // nutrition by barcode, if the suggestion had none
                    withAnimation(DS.spring) { plate.append(PlateItem(food: full)) }
                }
            }, onOpen: { Task { portion = await FoodWebSearch.complete(f) } })
        }
    }


    private var tray: some View {
        let total = plate.reduce(NutritionFacts()) { $0 + $1.facts }
        return HStack(spacing: 12) {
            Button { reviewing = true } label: {
                HStack(spacing: 10) {
                    HStack(spacing: -12) { ForEach(plate.suffix(3)) { FoodThumb(food: $0.food, size: 36).overlay(RoundedRectangle(cornerRadius: 10).stroke(DS.Palette.canvas, lineWidth: 2)) } }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(plate.count) item\(plate.count == 1 ? "" : "s") · \(Int((total.calories ?? 0).rounded())) kcal").font(.subheadline.weight(.semibold))
                        MacroLine(facts: total)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button("Log") { logPlate() }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func logPlate() {
        guard !plate.isEmpty else { return }
        let items = plate
        let made = PlateLogger.log(items, meal: meal, at: when, ctx: ctx)
        let kcal = Int(items.reduce(0) { $0 + ($1.facts.calories ?? 0) }.rounded())
        let names = items.map(\.food.name).joined(separator: ", ")
        let summary = "\(meal.capitalized) · \(items.count) item\(items.count == 1 ? "" : "s") · \(kcal) kcal"
        Haptics.success()
        UndoCenter.shared.offer("Logged \(summary)", undo: { [ctx] in
            made.forEach { NutritionLog.delete($0, ctx: ctx) }
            try? ctx.save()
        })
        // A fresh screen for the next thing: nothing left over from this meal.
        withAnimation(DS.spring) {
            plate = []
            query = ""
            web = []
            justLogged = summary + " — " + names
        }
        when = Date()
        if reviewing {
            leaveAfterReview = true
            reviewing = false
        } else {
            dismiss()
        }
    }

    /// What you typed, as a meal (or a whole day of them): the same card the Food page opens.
    private func sayIt() {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 1 else { return }
        query = ""
        let pieces = DayTalk.read(t)
        if pieces.count > 1 { wholeDay = DayDraft(pieces: pieces) }
        else if let p = pieces.first { said = .piece(p) }
        else { said = .text(t) }
    }
}

// MARK: - Portion

struct PortionView: View {
    let food: CatalogFood
    var onAdd: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var servings = 1.0

    var body: some View {
        let f = food.facts.scaled(servings)
        Form {
            Section {
                HStack(spacing: 14) {
                    FoodThumb(food: food, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(food.name).font(DS.Font.headline)
                        Text([food.brand.isEmpty ? nil : food.brand, food.serving].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        switch FoodCheck.check(food.facts, grams: food.grams) {
                        case .checked: Label("Numbers check out", systemImage: "checkmark.seal.fill").font(.caption2).foregroundStyle(.green)
                        case .suspicious(let why): Label("Check this one: \(why.lowercased())", systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                        case .unchecked: EmptyView()
                        }
                    }
                }
                HStack {
                    ForEach([0.5, 1, 1.5, 2], id: \.self) { v in
                        Button(v == 0.5 ? "½" : v == 1.5 ? "1½" : v.formatted()) { withAnimation(DS.spring) { servings = v } }
                            .buttonStyle(.bordered).tint(servings == v ? DS.Palette.accent : .gray)
                    }
                }
                Stepper("\(servings.formatted()) × \(food.serving)\(food.grams.map { " · \(Int(($0 * servings).rounded())) g" } ?? "")", value: $servings, in: 0.25...20, step: 0.25)
            }
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(Int((f.calories ?? 0).rounded()))").font(.largeTitle.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                        Text("calories").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    MacroDonut(facts: f).frame(width: 70, height: 70)
                }
                FactsGrid(facts: f)
            }
        }
        .navigationTitle("Portion")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Add") { onAdd(servings); dismiss() } }
        }
    }
}

/// Protein, carbs and fat as shares of the calories.
struct MacroDonut: View {
    let facts: NutritionFacts
    var body: some View {
        let p = (facts.protein ?? 0) * 4, c = (facts.carbs ?? 0) * 4, fat = (facts.fat ?? 0) * 9
        let total = max(p + c + fat, 1)
        ZStack {
            Circle().stroke(Color.gray.opacity(0.15), lineWidth: 9)
            Circle().trim(from: 0, to: p / total).stroke(DS.Palette.focus, style: StrokeStyle(lineWidth: 9, lineCap: .butt))
            Circle().trim(from: p / total, to: (p + c) / total).stroke(Color.orange, style: StrokeStyle(lineWidth: 9, lineCap: .butt))
            Circle().trim(from: (p + c) / total, to: 1).stroke(Color.pink, style: StrokeStyle(lineWidth: 9, lineCap: .butt))
                .opacity(fat > 0 ? 1 : 0)
        }
        .rotationEffect(.degrees(-90))
        .animation(DS.spring, value: total)
        .accessibilityLabel("Protein \(Int(p / total * 100))%, carbs \(Int(c / total * 100))%, fat \(Int(fat / total * 100))% of calories")
    }
}

// MARK: - Review the plate

private struct PlateReview: View {
    @Binding var plate: [PlateItem]
    @Binding var meal: String
    @Binding var when: Date
    var onLog: () -> Void

    var body: some View {
        let total = plate.reduce(NutritionFacts()) { $0 + $1.facts }
        List {
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(Int((total.calories ?? 0).rounded())) kcal").font(.title2.weight(.bold)).monospacedDigit()
                        MacroLine(facts: total)
                    }
                    Spacer()
                    MacroDonut(facts: total).frame(width: 54, height: 54)
                }
                Picker("Meal", selection: $meal) { ForEach(["breakfast", "lunch", "dinner", "snack"], id: \.self) { Text($0.capitalized) } }
                DatePicker("When", selection: $when, in: ...Date().addingTimeInterval(3600))
            }
            Section("On your plate") {
                ForEach($plate) { $item in
                    HStack(spacing: 12) {
                        FoodThumb(food: item.food, size: 38)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.food.name).lineLimit(1)
                            Text("\(item.servings.formatted()) × \(item.food.serving) · \(Int((item.facts.calories ?? 0).rounded())) kcal")
                                .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Stepper("", value: $item.servings, in: 0.25...20, step: 0.25).labelsHidden()
                    }
                }
                .onDelete { plate.remove(atOffsets: $0) }
            }
            Section { Button("Log \(plate.count) item\(plate.count == 1 ? "" : "s")", systemImage: "checkmark.circle.fill") { onLog() }.disabled(plate.isEmpty) }
        }
        .premiumBackground(.green)
        .navigationTitle("Your plate")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Snap a meal: the camera finds each food and its portion

struct DetectedFood: Identifiable, Hashable {
    var id = UUID()
    var food: CatalogFood
    var servings: Double = 1
    var confidence: Double
    var include = true
    /// Where the numbers were checked, e.g. "USDA", once the food's weight was matched to lab-measured data.
    var checked: String?
    /// What else it could be, when the photo leaves room for doubt. One tap swaps it in.
    var alternatives: [String] = []
}

@MainActor
enum MealVision {
    private static let generic: Set<String> = ["food", "meal", "dish", "plate", "table", "tableware", "dining", "cuisine", "produce", "dinnerware",
                                               "kitchen", "restaurant", "bowl", "cup", "drink", "beverage", "utensil", "fork", "spoon", "structure",
                                               "people", "adult", "hand", "indoor", "outdoor", "container", "wood", "textile", "fast food", "baked goods",
                                               "dessert", "fruit", "vegetable", "meat", "seafood", "bread", "snack", "sweet", "jar", "bottle", "glass"]

    /// On this iPhone, nothing sent anywhere: Apple's image recognition names the foods, Keel matches each to its catalog.
    static func onDevice(_ image: UIImage) async -> [DetectedFood] {
        guard let cg = image.cgImage else { return [] }
        let labels: [(String, Double)] = await Task.detached(priority: .userInitiated) {
            // The whole photo, then the middle where the plate usually is: a table full of other things drowns the food otherwise.
            var best: [String: Double] = [:]
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            let middle = cg.cropping(to: CGRect(x: w * 0.15, y: h * 0.15, width: w * 0.7, height: h * 0.7))
            for img in [cg, middle].compactMap({ $0 }) {
                let req = VNClassifyImageRequest()
                try? VNImageRequestHandler(cgImage: img, orientation: .up).perform([req])
                for o in req.results ?? [] where o.confidence > 0.2 {
                    let name = o.identifier.replacingOccurrences(of: "_", with: " ")
                    best[name] = max(best[name] ?? 0, Double(o.confidence))
                }
            }
            let ranked: [(String, Double)] = best.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
            return Array(ranked.prefix(15))
        }.value
        var out: [DetectedFood] = []
        for (label, conf) in labels where !generic.contains(label) {
            guard let f = FoodCatalog.match(label: label), !out.contains(where: { $0.food.id == f.id }) else { continue }
            // A broad label isn't a reading of the plate: only clear ones start ticked.
            out.append(DetectedFood(food: f, confidence: min(conf, 0.7), include: conf >= 0.6))
            if out.count == 5 { break }
        }
        if out.isEmpty, MealEstimator.isAvailable {
            let words = labels.map(\.0).filter { !generic.contains($0) }.prefix(4).joined(separator: ", ")
            if !words.isEmpty, let e = await MealEstimator.estimate(words) {
                var f = e.facts
                f.servingLabel = "1 plate"
                out.append(DetectedFood(food: CatalogFood(id: "p:" + UUID().uuidString, emoji: FoodCatalog.emoji(for: e.name), name: e.name,
                                                          serving: "1 plate", facts: f, ingredients: e.ingredients, source: .photo), confidence: 0.4))
            }
        }
        return out
    }

    // MARK: Apple's own AI reads the photo on this iPhone (iOS 27). Private Cloud Compute needs an Apple-granted
    // entitlement Keel doesn't have yet; without it FoundationModels stops the app, so it's never used here.

    @Generable
    struct PlateRead {
        @Generable struct Item {
            @Guide(description: "The specific food or drink, e.g. 'white rice', 'grilled chicken breast', 'ranch dressing'") var name: String
            @Guide(description: "The portion in everyday words, e.g. '1 cup', '2 slices', '1 medium'") var portion: String
            @Guide(description: "Estimated weight of this portion in grams") var grams: Double
            @Guide(description: "Calories for this portion") var calories: Double
            @Guide(description: "Protein grams for this portion") var protein: Double
            @Guide(description: "Carbohydrate grams for this portion") var carbs: Double
            @Guide(description: "Fat grams for this portion") var fat: Double
            @Guide(description: "Fiber grams for this portion") var fiber: Double
            @Guide(description: "How sure you are this item and portion are right, from 0 to 1") var confidence: Double
            @Guide(description: "Up to three other foods it could be if you're not sure; empty when it's clear", .maximumCount(3)) var alternatives: [String]
        }
        @Guide(description: "Each distinct food or drink you can actually see; empty if there's no food", .maximumCount(10)) var items: [Item]
    }

    static let plateInstructions = """
        You are an expert dietitian reading one meal photo for a food log. First work out what the meal is as a whole \
        (the dish, the cuisine, home-cooked or restaurant, packaged or fresh), then list each separate food and drink you \
        can actually see. Be specific: say "chicken tikka masala", "brown rice", "fried egg", "glazed donut", "iced latte", \
        never vague words like "food", "meat", "dish" or "vegetables". Read any visible packaging, brand or menu text and \
        use it. Name the cooking method (fried, grilled, roasted, steamed). Mixed dishes like a burrito, sandwich, pasta, \
        curry or salad are one item named by the dish, unless parts are clearly separate on the plate. Judge portions \
        from reference objects: a dinner plate is about 27 cm across, a fork about 19 cm, a can 12 oz, a hand about the \
        size of a palm-sized portion of meat. Include visible sauces, dressings, cheese, butter and drinks as their own \
        items. Count the cooking oil or butter a dish is normally made with inside that dish's own numbers, never as a \
        separate item. For each item work the weight out before the calories: count the pieces, or judge the volume from \
        its width and height against the plate, then turn that into cooked grams, and make the calories and macros match \
        those grams. Give realistic restaurant or home numbers for that portion, never optimistic ones. Look at texture, \
        colour, cut and how it's served before naming a protein or grain: chicken, pork, turkey, tofu and white fish \
        look alike, and so do rice, cauliflower rice, couscous and quinoa. When two foods are both plausible, name the \
        likelier one, lower the confidence, and list the others as alternatives. Never invent foods you can't see. Use a \
        lower confidence when the food is hidden, blurry or ambiguous.
        """

    /// True when this iPhone's Apple Intelligence can look at photos (iOS 27 and later).
    static var appleCanSee: Bool {
        if #available(iOS 27.0, *) {
            return SystemLanguageModel.default.isAvailable && SystemLanguageModel.default.capabilities.contains(.vision)
        }
        return false
    }

    static func withApple(_ image: UIImage, details: String = "") async -> [DetectedFood] {
        guard #available(iOS 27.0, *), let cg = resized(image, maxSide: 1024).cgImage else { return [] }
        let note = details.trimmingCharacters(in: .whitespacesAndNewlines)
        var question = "What's on this plate? Each item with its portion and nutrition."
        if !note.isEmpty { question += " What I know about it: \(note)" }
        let learned = PhotoLessons.hint(PhotoLessons.saved)
        if !learned.isEmpty { question += "\n" + learned }
        let asked = question
        func ask(_ session: LanguageModelSession) async -> PlateRead? {
            try? await session.respond(generating: PlateRead.self) {
                asked
                Attachment(cg)
            }.content
        }
        guard SystemLanguageModel.default.capabilities.contains(.vision),
              let read = await ask(LanguageModelSession(model: SystemLanguageModel.default, instructions: plateInstructions)) else { return [] }
        return read.items.compactMap { i in
            guard !i.name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            var f = NutritionFacts()
            f.calories = i.calories; f.protein = i.protein; f.carbs = i.carbs; f.fat = i.fat; f.fiber = i.fiber
            var d = detected(name: i.name, portion: i.portion, grams: i.grams, facts: f, confidence: i.confidence)
            d.alternatives = others(i.alternatives, than: i.name)
            return d
        }
    }

    /// One found item, checked against real food data: when Keel's catalog (USDA) has the same food with a known weight,
    /// its numbers are used for the estimated grams; otherwise the AI's numbers, with calories kept consistent with the macros.
    static func detected(name: String, portion: String, grams: Double, facts: NutritionFacts, confidence: Double, emoji: String? = nil,
                         ingredients: String = "") -> DetectedFood {
        var f = facts
        var sure = min(1, max(0, confidence)), grams = grams
        let label = portion.isEmpty ? "1 serving" : portion
        // "6 oz" and "80 g" can't both be right: the portion in words is what you see and check, so its weight is used.
        if let said = PhotoFood.stated(portion), grams <= 0 || abs(said - grams) / said > 0.2 {
            if grams > 0 { sure = min(sure, 0.5) }
            grams = said
        }
        let clean = name.trimmingCharacters(in: .whitespaces)
        // Only the very same food ("pumpkin" once got pumpkin seeds' numbers), and only when it roughly agrees with what
        // was seen on the plate: a creamy version of the same dish keeps its own numbers.
        if grams > 0, let known = catalog(clean, grams: grams) {
            let seen = facts.calories ?? 0, k = known.calories ?? 0
            if seen <= 0 || abs(k - seen) / max(seen, 1) <= 0.35 || !PhotoFood.possible(facts, grams: grams) { f = known }
            else { sure = min(sure, 0.5) }                       // the same food, far apart: one to check, not a sure thing
        } else if !PhotoFood.possible(facts, grams: grams) { sure = min(sure, 0.3) }
        if let c = f.calories {
            f.calories = PhotoFood.calories(c, name: clean, protein: f.protein ?? 0, carbs: f.carbs ?? 0, fat: f.fat ?? 0, fiber: f.fiber ?? 0)
        }
        f.servingLabel = label
        let food = CatalogFood(id: "p:" + UUID().uuidString, emoji: emoji ?? FoodCatalog.emoji(for: clean),
                               name: clean.prefix(1).uppercased() + clean.dropFirst(), serving: label,
                               grams: grams > 0 ? grams : nil, facts: f, ingredients: ingredients, source: .photo)
        return DetectedFood(food: food, confidence: sure)
    }

    /// Keel's own numbers for exactly this food, for this many grams.
    private static func catalog(_ name: String, grams: Double) -> NutritionFacts? {
        let hit = FoodCatalog.all.first(where: { PhotoFood.same($0.name, name) })
            ?? FoodCatalog.all.first(where: { f in f.aliases.contains(where: { PhotoFood.same($0, name) }) })
        guard let hit, let g = hit.grams, g > 0 else { return nil }
        return hit.facts.scaled(grams / g)
    }

    private static func others(_ names: [String], than name: String) -> [String] {
        var out: [String] = []
        for n in names {
            let t = n.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, t.count < 50, !PhotoFood.same(t, name), !out.contains(t) else { continue }
            out.append(t)
        }
        return Array(out.prefix(3))
    }

    /// You said what a food really is: its numbers for the same amount on the plate. The photo is read again for that
    /// one food when an AI can see it; otherwise Keel's list, USDA, then an estimate on this device.
    static func corrected(_ d: DetectedFood, to name: String, images: [UIImage]) async -> DetectedFood? {
        let grams = d.food.grams ?? 0
        var fixed: DetectedFood?
        if useCloud || appleCanSee, let first = images.first {
            let note = "The item that looked like “\(d.food.name)” is really “\(name)”. List only that one item, named “\(name)”, with its portion and numbers."
            if useCloud { fixed = (try? await withAI(images, details: note))?.first }
            if fixed == nil, appleCanSee { fixed = await withApple(first, details: note).first }
            fixed?.food.name = name
        }
        if fixed == nil, grams > 0, let f = catalog(name, grams: grams) {
            fixed = detected(name: name, portion: d.food.serving, grams: grams, facts: f, confidence: 0.9)
        }
        if fixed == nil, grams > 0, let hit = await FoodUSDA.search(name).first(where: { sameFood(name, $0.name) && !$0.name.lowercased().contains("raw") }) {
            fixed = detected(name: name, portion: d.food.serving, grams: grams, facts: hit.facts.scaled(grams / 100), confidence: 0.9)
            fixed?.checked = "USDA"
        }
        if fixed == nil, let e = await MealEstimator.estimate("\(d.food.serving) of \(name)" + (grams > 0 ? ", about \(Int(grams)) g" : "")) {
            fixed = detected(name: name, portion: d.food.serving, grams: grams, facts: e.facts, confidence: 0.75, ingredients: e.ingredients)
        }
        guard var out = fixed else { return nil }
        out.id = d.id
        out.servings = d.servings
        out.include = true
        out.confidence = max(out.confidence, 0.8)            // you named it
        out.alternatives = []
        return out
    }

    /// Foods you log often, so a familiar meal is recognised as yours. Names only.
    private static func usuals() -> [String] {
        let start = Calendar.current.date(byAdding: .day, value: -45, to: Date()) ?? Date()
        let all = (try? KeelStore.container.mainContext.fetch(FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.date >= start }))) ?? []
        let counts = Dictionary(grouping: all, by: { $0.name }).mapValues { $0.count }.filter { $0.value >= 3 && $0.key.count < 50 }
        return counts.sorted { $0.value > $1.value }.prefix(12).map { $0.key }
    }

    /// True when a cloud reader can look at the photo: your own AI key, or Claude on your Keel server. Off in Private mode.
    static var canSharpen: Bool {
        guard !UserDefaults.standard.bool(forKey: "ai.privateMode") else { return false }
        return DirectAI.visionProvider != nil || KeelServer.serverClaude
    }
    /// Who reads meal photos: the best one available, or only Apple Intelligence, so the photo never leaves this device.
    static let readerKey = "food.photo.reader"
    static var appleOnly: Bool { UserDefaults.standard.string(forKey: readerKey) == "apple" }
    /// Send meal photos to the cloud reader without being asked each time.
    static var useCloud: Bool { canSharpen && !appleOnly }

    static var sharpenName: String {
        if KeelServer.serverClaude { return "Claude" }
        if let p = DirectAI.visionProvider { return p == .openrouter ? "OpenRouter" : p.name }
        return "Claude"
    }

    static func withAI(_ image: UIImage) async throws -> [DetectedFood] { try await withAI([image]) }

    /// Your AI key or Keel server: every food and drink in the photos, each with its portion, ingredients and numbers.
    /// More than one photo (the plate, then the label or the other side) and your own details make it sharper.
    static func withAI(_ images: [UIImage], details: String = "") async throws -> [DetectedFood] {
        // Enough detail to tell rice from quinoa and read a label, still quick to send.
        let jpegs = images.prefix(3).compactMap { resized($0, maxSide: images.count > 1 ? 1568 : 2048).jpegData(compressionQuality: 0.82) }
        guard !jpegs.isEmpty else { return [] }
        let item: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "required": ["name", "emoji", "portion", "grams", "ingredients", "calories", "protein", "carbs", "fat", "fiber", "sugar", "sodium_mg", "confidence", "alternatives"],
            "properties": [
                "name": ["type": "string"], "emoji": ["type": "string"], "portion": ["type": "string"],
                "ingredients": ["type": "string", "description": "Main ingredients, comma separated, including likely hidden oil, butter and sauce"],
                "grams": ["type": "number"], "calories": ["type": "number"], "protein": ["type": "number"], "carbs": ["type": "number"],
                "fat": ["type": "number"], "fiber": ["type": "number"], "sugar": ["type": "number"], "sodium_mg": ["type": "number"],
                "confidence": ["type": "number"],
                "alternatives": ["type": "array", "items": ["type": "string"], "description": "Up to three other foods it could be; empty when it's clear"] as [String: Any],
            ] as [String: Any],
        ]
        let schema: [String: Any] = ["type": "object", "additionalProperties": false, "required": ["items"],
                                     "properties": ["items": ["type": "array", "items": item] as [String: Any]]]
        let system = plateInstructions + " Confidence is 0 to 1. Use one food emoji per item. If nothing edible is visible, return no items."
        let hour = Calendar.current.component(.hour, from: Date())
        let when = hour < 11 ? "breakfast time" : hour < 15 ? "lunchtime" : hour < 21 ? "dinner time" : "late evening"
        let note = details.trimmingCharacters(in: .whitespacesAndNewlines)
        var user = "What's in this meal, with portions and nutrition for each item? (It's \(when) where I am.)"
        if jpegs.count > 1 { user += " These \(jpegs.count) photos show the same meal from different angles or its packaging: count each food once." }
        if !note.isEmpty { user += "\nWhat I know about it (trust this over the photo): \(note)" }
        let learned = PhotoLessons.hint(PhotoLessons.saved)
        if !learned.isEmpty { user += "\n" + learned }
        let often = usuals()
        if !often.isEmpty { user += "\nFoods I log often, only if one really matches what's on the plate: " + often.joined(separator: ", ") }
        // Your Keel server comes first; a saved AI key is the backup if the server can't answer.
        let data: Data
        if KeelServer.serverClaude {
            do {
                data = try await serverRead(system: system, user: user, schema: schema, images: jpegs)
            } catch {
                guard let p = DirectAI.visionProvider else { throw error }
                data = try await DirectAI.json(task: "meal_photo", system: system, user: user, schema: schema, images: jpegs, provider: p)
            }
        } else if let p = DirectAI.visionProvider {
            data = try await DirectAI.json(task: "meal_photo", system: system, user: user, schema: schema, images: jpegs, provider: p)
        } else {
            throw DirectAI.Failure.empty
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let items = obj["items"] as? [[String: Any]] else { return [] }
        func n(_ d: [String: Any], _ k: String) -> Double { (d[k] as? Double) ?? (d[k] as? Int).map(Double.init) ?? 0 }
        return items.compactMap { d in
            guard let name = d["name"] as? String, !name.isEmpty else { return nil }
            var f = NutritionFacts()
            f.calories = n(d, "calories"); f.protein = n(d, "protein"); f.carbs = n(d, "carbs"); f.fat = n(d, "fat")
            f.fiber = n(d, "fiber"); f.sugar = n(d, "sugar"); f.sodiumMg = n(d, "sodium_mg")
            let portion = (d["portion"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "1 serving"
            let emoji = (d["emoji"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(2)) }
            var food = detected(name: name, portion: portion, grams: n(d, "grams"), facts: f, confidence: n(d, "confidence"), emoji: emoji,
                                ingredients: (d["ingredients"] as? String) ?? "")
            food.alternatives = others((d["alternatives"] as? [String]) ?? [], than: name)
            return food
        }
    }

    /// Your Keel server, with one more try when it only stumbled.
    private static func serverRead(system: String, user: String, schema: [String: Any], images: [Data]) async throws -> Data {
        do {
            return try await KeelServer.vision(task: "meal_photo", system: system, user: user, schema: schema, images: images)
        } catch DirectAI.Failure.http(let code, let body) where AIProblem.passes(code, body) {
            try await Task.sleep(for: .seconds(1.5))
            return try await KeelServer.vision(task: "meal_photo", system: system, user: user, schema: schema, images: images)
        }
    }

    // MARK: Each food checked against lab data (USDA), like a food database behind the camera

    /// For each food with an estimated weight, looks up the same plain food in USDA FoodData Central and, when the
    /// names match and the numbers agree within reason, uses USDA's measured numbers (with every vitamin and mineral)
    /// for that weight. Mixed dishes and anything that doesn't match clearly keep the AI's estimate.
    /// One lookup at a time (the USDA cache isn't shared safely), at most six foods and about eight seconds.
    static func checkAgainstUSDA(_ items: [DetectedFood]) async -> [DetectedFood] {
        var out = items
        let started = Date()
        var looked = 0
        for i in out.indices {
            guard looked < 6, Date().timeIntervalSince(started) < 8 else { break }
            let d = out[i]
            guard d.checked == nil, d.food.source == .photo, let grams = d.food.grams, grams > 0 else { continue }
            looked += 1
            let name = d.food.name
            // The entry whose calories sit closest to what was seen, cooked before raw; a wildly different one is the wrong food.
            let same = await FoodUSDA.search(name).filter { sameFood(name, $0.name) }
            let seen = (d.food.facts.calories ?? 0) / grams * 100
            guard let i2 = PhotoFood.closest(same.map { (name: $0.name, per100: $0.facts.calories ?? 0) }, to: seen) else { continue }
            var f = same[i2].facts.scaled(grams / 100)
            f.servingLabel = d.food.facts.servingLabel
            if f.addedSugar == nil { f.addedSugar = d.food.facts.addedSugar }
            out[i].food.facts = f
            out[i].checked = "USDA"
            out[i].confidence = max(d.confidence, 0.75)
        }
        return out
    }

    /// "grilled chicken breast" and "Chicken, broilers or fryers, breast, meat only, cooked, grilled" are the same food;
    /// "chicken tikka masala" and "Chicken, breast" aren't. Every main word of the USDA name's first part must be in ours,
    /// and most of our words must be in USDA's full name.
    private static func sameFood(_ ours: String, _ theirs: String) -> Bool {
        let skip: Set<String> = ["and", "or", "with", "of", "the", "a", "raw", "cooked", "fresh", "plain", "whole", "large", "small", "medium"]
        func words(_ s: String) -> [String] {
            s.lowercased().components(separatedBy: CharacterSet.letters.inverted)
                .filter { $0.count > 2 && !skip.contains($0) }
                .map { (w: String) -> String in
                    if w.hasSuffix("es") && w.count > 4 { return String(w.dropLast(2)) }
                    if w.hasSuffix("s") && w.count > 3 { return String(w.dropLast()) }
                    return w
                }
        }
        let mine = words(ours)
        let head = words(theirs.components(separatedBy: ",").first ?? theirs)
        let all = Set(words(theirs))
        guard !mine.isEmpty, !head.isEmpty else { return false }
        guard head.allSatisfy({ w in mine.contains(w) }) else { return false }
        let covered = mine.filter { all.contains($0) }.count
        return Double(covered) / Double(mine.count) >= 0.6
    }

    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let s = image.size
        let scale = min(1, maxSide / max(s.width, s.height))
        guard scale < 1 || image.imageOrientation != .up else { return image }     // redrawing also turns camera photos upright
        let size = CGSize(width: s.width * scale, height: s.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// Who reads meal photos. On Snap a meal and in Food settings.
struct PhotoReaderPicker: View {
    @AppStorage(MealVision.readerKey) private var reader = "auto"
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Photos read by", selection: $reader) {
                Text("Best available").tag("auto")
                Text("Apple Intelligence").tag("apple")
            }
            Text(note).font(.caption).foregroundStyle(DS.Palette.inkSoft)
        }
    }
    private var note: String {
        if reader != "apple" { return "\(MealVision.canSharpen ? MealVision.sharpenName : "Your AI") first, then Apple Intelligence if it doesn't answer." }
        if MealVision.appleCanSee { return "Free, and the photo stays on this device. Portions can be less exact on mixed dishes." }
        return "Needs iOS 27 with Apple Intelligence turned on. Until then this device can only guess broad foods."
    }
}

struct MealScanView: View {
    var onAdd: ([PlateItem]) -> Void
    /// When set, gets the foods as found (with how sure Keel is and whether USDA checked them) instead of `onAdd`.
    var onFound: (([DetectedFood]) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var found: [DetectedFood] = []
    @State private var busy = false
    @State private var sharpened = false
    @State private var readBy = ""          // who read this photo, for the footer
    @State private var error: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var addingMissed = false
    @State private var missedText = ""
    /// More photos of the same meal: another angle, the label, the menu. Read together with the first.
    @State private var extras: [UIImage] = []
    @State private var extraPickerItem: PhotosPickerItem?
    @State private var cameraForExtra = false
    /// What you know that a photo can't show: "cooked in olive oil", "large bowl", "oat milk".
    @State private var details = ""
    @State private var checking = false
    /// Foods being looked up again because you said what they really are.
    @State private var fixing: Set<UUID> = []
    @State private var renaming: DetectedFood?
    @State private var newName = ""
    @State private var lessons = PhotoLessons.saved.count
    @AppStorage(MealVision.readerKey) private var reader = "auto"

    var body: some View {
        List {
            Section {
                ZStack(alignment: .bottomLeading) {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill().frame(height: 240).frame(maxWidth: .infinity).clipped()
                    } else {
                        // Two clear ways in: the camera, or a photo you already took.
                        VStack(spacing: 10) {
                            if CameraCapture.available {
                                Button { showCamera = true } label: {
                                    Label("Take a photo", systemImage: "camera.fill").font(.headline)
                                        .frame(maxWidth: .infinity).frame(height: 92)
                                        .background(Color.orange.opacity(0.14), in: .rect(cornerRadius: 20, style: .continuous))
                                }
                                .buttonStyle(.plain).foregroundStyle(.orange)
                            }
                            PhotosPicker(selection: $pickerItem, matching: .images) {
                                Label("Choose from Photos", systemImage: "photo.on.rectangle").font(.headline)
                                    .frame(maxWidth: .infinity).frame(height: CameraCapture.available ? 92 : 200)
                                    .background(Color.orange.opacity(0.08), in: .rect(cornerRadius: 20, style: .continuous))
                            }
                            .buttonStyle(.plain).foregroundStyle(.orange)
                            Label("Get a fork, glass or your hand in the shot: it helps judge portions.", systemImage: "hand.raised")
                                .font(.caption).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
                        }
                    }
                    if busy {
                        HStack(spacing: 8) { ProgressView().tint(.white); Text(sharpened ? "Sharpening…" : "Finding the foods…").foregroundStyle(.white) }
                            .font(.caption.weight(.semibold)).padding(10).background(.black.opacity(0.55), in: Capsule()).padding(10)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                if image != nil {
                    HStack {
                        if CameraCapture.available { Button("Retake", systemImage: "camera") { cameraForExtra = false; showCamera = true } }
                        Spacer()
                        PhotosPicker(selection: $pickerItem, matching: .images) { Label("From Photos", systemImage: "photo") }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    if MealVision.useCloud { morePhotos }
                }
                if image == nil, let error {
                    Text(error).font(.caption).foregroundStyle(.red).listRowBackground(Color.clear)
                }
            }

            if image != nil, !busy, !sharpened, let error { problem(error) }

            if image != nil && !busy {
                Section {
                    if found.isEmpty {
                        Text("Keel couldn't name the food in this photo. Add it below, or try a closer, brighter shot.").foregroundStyle(DS.Palette.inkSoft)
                    }
                    ForEach($found) { $d in
                        HStack(spacing: 12) {
                            Button { d.include.toggle() } label: {
                                Image(systemName: d.include ? "checkmark.circle.fill" : "circle").font(.title3)
                                    .foregroundStyle(d.include ? DS.Palette.accent : DS.Palette.inkSoft)
                            }
                            .buttonStyle(.plain)
                            FoodThumb(food: d.food, size: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(d.food.name).lineLimit(2)
                                    if fixing.contains(d.id) { ProgressView().controlSize(.mini) }
                                }
                                if !d.food.ingredients.isEmpty {
                                    Text(d.food.ingredients).font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                                }
                                // Photo estimates aren't exact: show how sure Keel is, and a range rather than a false precise number.
                                let kcal = (d.food.facts.calories ?? 0) * d.servings
                                let spread = d.confidence >= 0.8 ? 0.1 : d.confidence >= 0.55 ? 0.2 : 0.3
                                HStack(spacing: 6) {
                                    Text("\(d.servings.formatted()) × \(d.food.serving) · \(Int((kcal * (1 - spread)).rounded()))–\(Int((kcal * (1 + spread)).rounded())) kcal")
                                        .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                                    Text(d.confidence >= 0.8 ? "Sure" : d.confidence >= 0.55 ? "Likely" : "Check this")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(d.confidence >= 0.8 ? Color.green : d.confidence >= 0.55 ? Color.orange : Color.red)
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background((d.confidence >= 0.8 ? Color.green : d.confidence >= 0.55 ? Color.orange : Color.red).opacity(0.12), in: Capsule())
                                    if let source = d.checked {
                                        Text(source).font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.calm)
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(DS.Palette.calm.opacity(0.12), in: Capsule())
                                            .accessibilityLabel("Numbers checked against \(source) lab data")
                                    }
                                }
                                MacroLine(facts: d.food.facts.scaled(d.servings))
                                notRight(d)
                            }
                            Spacer()
                            Stepper("", value: $d.servings, in: 0.25...10, step: 0.25).labelsHidden()
                        }
                        .opacity(d.include ? 1 : 0.45)
                    }
                    .onDelete { found.remove(atOffsets: $0) }
                    if addingMissed {
                        HStack {
                            TextField("Something it missed, e.g. ranch", text: $missedText).onSubmit(addMissed)
                            Button("Add", action: addMissed).disabled(missedText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } else {
                        Button("Add something it missed", systemImage: "plus") { addingMissed = true }
                    }
                } header: { Text("On the plate") } footer: {
                    Text(checking ? "Checking each food against USDA lab data…" :
                         found.contains(where: { $0.checked != nil }) ? "Foods marked USDA use lab-measured numbers for the estimated weight, vitamins and minerals included. Adjust anything that looks off." :
                         sharpened ? "Portions estimated by \(MealVision.sharpenName) from your photo. Adjust anything that looks off." :
                         !readBy.isEmpty ? "Portions estimated by \(readBy) from your photo, checked against USDA food data where Keel has it. Adjust anything that looks off." :
                         "A rough guess: this iPhone can only name broad foods from a photo. Check each item, or connect your Keel server or add an AI key in Settings → AI & Privacy for an accurate read.")
                }
                if MealVision.canSharpen || MealVision.appleCanSee {
                    Section {
                        TextField("Portion, ingredients, how it was cooked…", text: $details, axis: .vertical).lineLimit(1...4)
                        Button { Task { await read() } } label: { Label("Read again with these details", systemImage: "arrow.clockwise") }
                            .disabled(details.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                    } header: { Text("Add details") } footer: {
                        Text("A photo can't see the oil, the milk or how big the bowl was. Say it here, like “cooked in olive oil, large bowl, oat milk”.")
                    }
                }
                if MealVision.canSharpen && !sharpened {
                    Section {
                        Button { Task { await sharpen() } } label: { Label("Sharper read with \(MealVision.sharpenName)", systemImage: "camera.viewfinder") }
                    } footer: { Text(KeelServer.serverClaude ? "Sends this photo to Claude on your Keel server, for every item and its portion." : "Sends this photo to \(MealVision.sharpenName) with your own key, for every item and its portion.") }
                }
                if sharpened, let error { Section { Text(error).font(.caption).foregroundStyle(.red) } }
                Section { PhotoReaderPicker() }
                if lessons > 0 { learned }
            }
        }
        .premiumBackground(.orange)
        .alert("What is it really?", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("e.g. grilled tofu", text: $newName)
            Button("Fix it") { if let d = renaming { fix(d, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Keel works out the numbers again for the same amount, and remembers it for next time.") }
        .navigationTitle("Snap a meal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add \(found.filter(\.include).count)") {
                    let chosen = found.filter(\.include)
                    if let onFound { onFound(chosen) } else { onAdd(chosen.map { PlateItem(food: $0.food, servings: $0.servings) }) }
                    Haptics.success()
                    dismiss()
                }
                .disabled(found.filter(\.include).isEmpty)
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraCapture { img in
                showCamera = false
                // Cancelling the camera stays here, so "Choose from Photos" is still one tap away.
                if let img { Task { if cameraForExtra { await addExtra(img) } else { await analyze(img) } } }
                cameraForExtra = false
            }
            .ignoresSafeArea()
        }
        .onChange(of: reader) { if image != nil { Task { await read() } } }
        .onChange(of: extraPickerItem) {
            guard let item = extraPickerItem else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                extraPickerItem = nil
                if let data, let img = UIImage(data: data) { await addExtra(img) }
                else { error = "Couldn't open that photo. If it's in iCloud, wait for it to download and try again." }
            }
        }
        .onChange(of: pickerItem) {
            guard let item = pickerItem else { return }
            Task {
                busy = true
                let data = try? await item.loadTransferable(type: Data.self)
                busy = false
                pickerItem = nil                                       // so choosing the same photo again still fires
                if let data, let img = UIImage(data: data) {
                    await analyze(img)
                } else {
                    error = "Couldn't open that photo. If it's in iCloud, wait for it to download and try again."
                }
            }
        }
    }

    /// More photos of the same meal, read together: the other side, the label, the menu. Up to three in all.
    private var morePhotos: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(extras.indices, id: \.self) { i in
                    Image(uiImage: extras[i]).resizable().scaledToFill().frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Button { extras.remove(at: i); Task { await read() } } label: {
                                Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.white, .black.opacity(0.6))
                            }
                            .buttonStyle(.plain).padding(2)
                            .accessibilityLabel("Remove this photo")
                        }
                }
                if extras.count < 2 {
                    Menu {
                        if CameraCapture.available { Button("Take another photo", systemImage: "camera") { cameraForExtra = true; showCamera = true } }
                        PhotosPicker(selection: $extraPickerItem, matching: .images) { Label("Choose from Photos", systemImage: "photo") }
                    } label: {
                        Label("Add an angle or the label", systemImage: "plus.viewfinder").font(.caption.weight(.medium))
                            .padding(.horizontal, 12).frame(height: 56)
                            .background(Color.orange.opacity(0.1), in: .rect(cornerRadius: 10, style: .continuous))
                    }
                    .foregroundStyle(.orange)
                    .disabled(busy)
                }
            }
        }
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 4, trailing: 0))
    }

    private func analyze(_ img: UIImage) async {
        let upright = MealVision.resized(img, maxSide: 2048)
        withAnimation { image = upright }
        extras = []
        await read()
    }

    private func addExtra(_ img: UIImage) async {
        guard image != nil, extras.count < 2 else { return }
        extras.append(MealVision.resized(img, maxSide: 1600))
        await read()
    }

    /// The best reader available goes first: your own AI key or Keel server, then Apple Intelligence's photo reading
    /// (iOS 27), and only then the basic on-device labels (which can only name broad foods). Then each food the AI
    /// weighed is checked against USDA lab data.
    private func read() async {
        guard let image else { return }
        sharpened = false
        error = nil
        found = []
        if MealVision.useCloud {
            await sharpen()
            if sharpened && !found.isEmpty { await checkFoods(); return }
        }
        busy = true
        if MealVision.appleCanSee {
            let items = await MealVision.withApple(image, details: details)
            if !items.isEmpty {
                withAnimation(DS.spring) { found = items }
                readBy = "Apple Intelligence"; error = nil; busy = false
                await checkFoods()
                return
            }
        }
        found = await MealVision.onDevice(image)
        readBy = ""
        if MealVision.appleOnly {
            error = MealVision.appleCanSee ? "Apple Intelligence couldn't name the food in this photo."
                                           : "Apple Intelligence can't look at photos on this device yet. It needs iOS 27 and Apple Intelligence turned on."
        }
        busy = false
    }

    private func sharpen() async {
        guard let image else { return }
        busy = true
        sharpened = true
        defer { busy = false }
        do {
            let items = try await MealVision.withAI([image] + extras, details: details)
            if !items.isEmpty { withAnimation(DS.spring) { found = items } }
            else { error = "\(MealVision.sharpenName) didn't see any food in this photo." }
        } catch {
            sharpened = false
            self.error = error.localizedDescription
        }
    }

    /// Lab numbers for each food the AI weighed, swapped in without undoing anything you changed meanwhile.
    private func checkFoods() async {
        guard found.contains(where: { $0.checked == nil && $0.food.grams != nil }) else { return }
        checking = true
        let checked = await MealVision.checkAgainstUSDA(found)
        for c in checked where c.checked != nil {
            guard let i = found.firstIndex(where: { $0.id == c.id }) else { continue }
            withAnimation(DS.spring) {
                found[i].food.facts = c.food.facts
                found[i].checked = c.checked
                found[i].confidence = c.confidence
            }
        }
        checking = false
    }

    /// The AI that reads photos didn't answer: say so first, not under a list of guesses.
    private func problem(_ why: String) -> some View {
        Section {
            Label(why, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(DS.Palette.ink)
            Button("Try again", systemImage: "arrow.clockwise") { Task { await read() } }
        } footer: {
            Text(found.isEmpty ? "Add the foods below for now." : "The list below is only this device's guess. Tick what's right.")
        }
    }

    private var learned: some View {
        let count = lessons == 1 ? "1 food" : "\(lessons) foods"
        return Section {
            Button("Forget my corrections", systemImage: "arrow.counterclockwise") { PhotoLessons.saved = []; lessons = 0 }
        } footer: {
            Text("Keel remembers \(count) you corrected and tells the photo reader, so it doesn't repeat them. It also gets the names of foods you log often.")
        }
    }

    /// Wrong food? One tap on what it could be, or type what it is.
    private func notRight(_ d: DetectedFood) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(d.alternatives, id: \.self) { other in
                    Button { fix(d, to: other) } label: { chip(other + "?") }.buttonStyle(.plain)
                }
                Button { newName = ""; renaming = d } label: { chip(d.alternatives.isEmpty ? "Not right?" : "Something else") }.buttonStyle(.plain)
            }
        }
        .disabled(fixing.contains(d.id))
    }

    private func chip(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.medium)).lineLimit(1).foregroundStyle(DS.Palette.ink)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color.orange.opacity(0.12), in: Capsule())
    }

    private func fix(_ d: DetectedFood, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).capitalizedFirst
        guard name.count > 1, let i = found.firstIndex(where: { $0.id == d.id }) else { return }
        PhotoLessons.saved = PhotoLessons.adding(d.food.name, was: name, to: PhotoLessons.saved)
        lessons = PhotoLessons.saved.count
        withAnimation(DS.spring) {
            found[i].food.name = name
            found[i].food.emoji = FoodCatalog.emoji(for: name)
            found[i].food.ingredients = ""
            found[i].alternatives = []
        }
        Haptics.tap()
        fixing.insert(d.id)
        let photos = [image].compactMap { $0 } + extras
        Task {
            let better = await MealVision.corrected(d, to: name, images: photos)
            fixing.remove(d.id)
            guard let j = found.firstIndex(where: { $0.id == d.id }) else { return }
            if let better {
                withAnimation(DS.spring) {
                    let n = found[j].servings
                    found[j] = better
                    found[j].servings = n
                }
            } else {
                found[j].confidence = 0.3            // the name is right, the numbers are still the old food's
                error = "Couldn't work out new numbers for \(name). Check its calories before you add it."
            }
        }
    }

    private func addMissed() {
        let t = missedText.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        if let f = FoodCatalog.search(t, in: FoodCatalog.all, limit: 1).first {
            withAnimation(DS.spring) { found.append(DetectedFood(food: f, confidence: 1)) }
            missedText = ""
            addingMissed = false
        } else {
            Task {
                if let e = await MealEstimator.estimate(t) {
                    var f = e.facts
                    f.servingLabel = "1 serving"
                    found.append(DetectedFood(food: CatalogFood(id: "e:" + UUID().uuidString, emoji: FoodCatalog.emoji(for: e.name), name: e.name,
                                                                serving: "1 serving", facts: f, source: .photo), confidence: 1))
                } else {
                    error = "Couldn't find “\(t)”. Try a simpler name, like “salad dressing”."
                }
                missedText = ""
                addingMissed = false
            }
        }
    }
}

/// The system camera, for one photo.
struct CameraCapture: UIViewControllerRepresentable {
    var onDone: (UIImage?) -> Void

    static var available: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return UIImagePickerController.isSourceTypeAvailable(.camera)
        #endif
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = Self.available ? .camera : .photoLibrary
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }
}


/// USDA FoodData Central: lab-measured nutrition for plain foods (eggs, rice, chicken breast…), the data
/// Cronometer is known for. Free, public; the shared demo key allows a few searches an hour, so answers are kept.
enum FoodUSDA {
    nonisolated(unsafe) private static var cache: [String: [CatalogFood]] = [:]
    /// Your own key (Settings), else Keel's (added at build time), else USDA's shared demo key (about 30 searches an hour).
    static var key: String {
        if let k = UserDefaults.standard.string(forKey: "food.usda.key"), !k.isEmpty { return k }
        if let k = Bundle.main.object(forInfoDictionaryKey: "KeelUSDAKey") as? String, k.count >= 20, !k.hasPrefix("$(") { return k }
        return "DEMO_KEY"
    }

    static var hasOwnKey: Bool { key != "DEMO_KEY" }

    static func search(_ q: String) async -> [CatalogFood] {
        if let c = cache[q] { return c }
        var comps = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
        comps.queryItems = [URLQueryItem(name: "query", value: q), URLQueryItem(name: "dataType", value: "Foundation,SR Legacy"),
                            URLQueryItem(name: "pageSize", value: "6"), URLQueryItem(name: "api_key", value: key)]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url); req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let foods = obj["foods"] as? [[String: Any]] else { return [] }
        let out = foods.compactMap { food(from: $0) }
        cache[q] = out
        return out
    }

    // MARK: Branded products (USDA Branded Foods: ~450,000 US products, label data sent by the makers)

    nonisolated(unsafe) private static var brandedCache: [String: [CatalogFood]] = [:]

    /// Packaged products by name ("kirkland chicken breast", "chobani greek yogurt"), from the makers' own labels,
    /// per serving as printed on the pack. Cronometer draws on the same data.
    static func searchBranded(_ q: String, pageSize: Int = 8) async -> [CatalogFood] {
        if let c = brandedCache[q] { return c }
        let foods = await brandedRaw(query: q, pageSize: pageSize)
        let out = foods.compactMap { food(from: $0, branded: true) }
        if !out.isEmpty { brandedCache[q] = out }                // an empty answer may only mean the hour's allowance ran out
        return out
    }

    private static func brandedRaw(query: String, pageSize: Int) async -> [[String: Any]] {
        var comps = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
        comps.queryItems = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "dataType", value: "Branded"),
                            URLQueryItem(name: "pageSize", value: String(pageSize)), URLQueryItem(name: "api_key", value: key)]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url); req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return obj["foods"] as? [[String: Any]] ?? []
    }

    /// A barcode Open Food Facts doesn't know: the USDA label for that UPC, if a US maker sent one.
    static func product(barcode code: String) async -> (food: CatalogFood, ingredients: String)? {
        let digits = code.filter(\.isNumber)
        guard digits.count >= 8 else { return nil }
        let raw = await brandedRaw(query: digits, pageSize: 5)
        guard let hit = raw.first(where: { ProductCode.same(($0["gtinUpc"] as? String) ?? "", digits) }),
              var f = food(from: hit, branded: true) else { return nil }
        f.barcode = digits
        return (f, (hit["ingredients"] as? String) ?? "")
    }

    /// USDA values are per 100 g. Plain foods are shown per 100 g; branded ones per the pack's serving.
    private static func food(from f: [String: Any], branded: Bool = false) -> CatalogFood? {
        guard let name = f["description"] as? String, let id = f["fdcId"] else { return nil }
        var n: [Int: Double] = [:]
        var everything: [String: Double] = [:]
        for x in (f["foodNutrients"] as? [[String: Any]]) ?? [] {
            if let num = x["nutrientNumber"] as? String, let i = Int(num), let v = x["value"] as? Double {
                n[i] = v
                // Every nutrient USDA measured, kept for the full breakdown (amino acids, each fatty acid, all vitamins).
                if let name = x["nutrientName"] as? String, let unit = x["unitName"] as? String, v > 0 {
                    everything["usda:\(i)"] = v
                    FullNutrients.remember(number: i, name: name, unit: unit)
                }
            }
            else if let i = x["nutrientId"] as? Int, let v = x["value"] as? Double { n[i] = v }
        }
        // USDA nutrient numbers (energy, protein, carbs, fat, fiber, sugars, sodium, caffeine, magnesium, zinc, iron).
        func v(_ num: Int, _ id: Int) -> Double? { n[num] ?? n[id] }
        var facts = NutritionFacts()
        facts.calories = v(208, 1008); facts.protein = v(203, 1003); facts.carbs = v(205, 1005); facts.fat = v(204, 1004)
        facts.fiber = v(291, 1079); facts.sugar = v(269, 2000); facts.sodiumMg = v(307, 1093); facts.caffeineMg = v(262, 1057)
        facts.magnesiumMg = v(304, 1090); facts.zincMg = v(309, 1095); facts.ironMg = v(303, 1089)
        var micros: [String: Double] = [:]
        for m in MicroNutrient.all where m.usda > 0 { if let x = n[m.usda] { micros[m.id] = x * m.usdaFactor } }
        if let epa = n[629], let dha = n[621] { micros["omega3"] = epa + dha }
        micros.merge(everything) { a, _ in a }
        if !micros.isEmpty { facts.micros = micros }
        facts.servingLabel = "per 100 g"
        guard facts.calories != nil else { return nil }
        let pretty = name.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
        let title = pretty.prefix(1).uppercased() + pretty.dropFirst()
        if branded {
            // Scale to the serving on the label (e.g. 28 g, 1 cup = 245 g) when it's given in grams or ml.
            let size = (f["servingSize"] as? Double) ?? (f["servingSize"] as? Int).map(Double.init)
            let unit = ((f["servingSizeUnit"] as? String) ?? "").lowercased()
            let grams = (size != nil && ["g", "grm", "ml", "mlt"].contains(unit)) ? size! : 100
            let k = grams / 100
            var s = facts
            func scale(_ v: Double?) -> Double? { v.map { ($0 * k * 10).rounded() / 10 } }
            s.calories = scale(facts.calories); s.protein = scale(facts.protein); s.carbs = scale(facts.carbs); s.fat = scale(facts.fat)
            s.fiber = scale(facts.fiber); s.sugar = scale(facts.sugar); s.sodiumMg = scale(facts.sodiumMg); s.caffeineMg = scale(facts.caffeineMg)
            s.magnesiumMg = scale(facts.magnesiumMg); s.zincMg = scale(facts.zincMg); s.ironMg = scale(facts.ironMg)
            s.micros = facts.micros?.mapValues { $0 * k }
            let household = (f["householdServingFullText"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let serving = household.map { "\($0) (\(Int(grams)) \(unit.hasPrefix("m") ? "ml" : "g"))" } ?? "\(Int(grams)) \(unit.hasPrefix("m") ? "ml" : "g")"
            s.servingLabel = "per serving, " + serving
            let brandName = ((f["brandName"] as? String) ?? (f["brandOwner"] as? String) ?? "").capitalized
            var food = CatalogFood(id: "usdab:\(id)", emoji: FoodCatalog.emoji(for: pretty), name: title, serving: serving, grams: grams, facts: s)
            food.brand = brandName.isEmpty ? "Maker's label (USDA)" : brandName + " · maker's label"
            food.barcode = (f["gtinUpc"] as? String)
            food.ingredients = (f["ingredients"] as? String) ?? ""
            food.source = .web
            return food
        }
        var food = CatalogFood(id: "usda:\(id)", emoji: FoodCatalog.emoji(for: pretty), name: title,
                               serving: "100 g", grams: 100, facts: facts)
        food.brand = "USDA verified"
        food.source = .web
        return food
    }
}


/// Names and units of every USDA nutrient Keel has seen (filled as foods arrive), for the full breakdown.
enum FullNutrients {
    private static let key = "food.usda.names.v1"
    nonisolated(unsafe) private static var names: [Int: (String, String)] = {
        guard let d = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] else { return [:] }
        var out: [Int: (String, String)] = [:]
        for (k, v) in d where v.count == 2 { if let i = Int(k) { out[i] = (v[0], v[1]) } }
        return out
    }()

    private static let lock = NSLock()              // lookups run side by side

    static func remember(number: Int, name: String, unit: String) {
        lock.withLock {
            guard names[number] == nil else { return }
            names[number] = (name, unit.lowercased() == "ug" ? "µg" : unit.lowercased())
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: names.map { ("\($0.key)", [$0.value.0, $0.value.1]) }), forKey: key)
        }
    }

    /// Today's totals of every nutrient, by name, for foods that carry the USDA breakdown.
    static func rows(_ facts: NutritionFacts) -> [(name: String, value: Double, unit: String)] {
        let names = lock.withLock { self.names }
        return (facts.micros ?? [:]).compactMap { k, v -> (String, Double, String)? in
            guard k.hasPrefix("usda:"), let i = Int(k.dropFirst(5)), let n = names[i] else { return nil }
            return (n.0, v, n.1)
        }
        .sorted { $0.0 < $1.0 }
    }
}

/// Food → Vitamins & minerals → Full breakdown: every nutrient measured in what you ate today.
struct FullNutrientsView: View {
    let facts: NutritionFacts
    var body: some View {
        let rows = FullNutrients.rows(facts)
        List {
            Section {
                Text("Every nutrient USDA measured in the verified foods you logged today: \(rows.count) so far. Foods without USDA data (most packaged products) add only their label values.")
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            ForEach(rows, id: \.name) { r in
                LabeledContent(r.name) { Text("\(r.value < 10 ? String(format: "%.2f", r.value) : "\(Int(r.value))") \(r.unit)").monospacedDigit() }
                    .font(.subheadline)
            }
        }
        .navigationTitle("Full breakdown")
    }
}
