import SwiftUI
import SwiftData

// MARK: - Food ideas: ask "what's in season?" or "what has protein?"
//
// Answers come from Keel's own food catalog plus a table of fruits and vegetables with the months they're at their
// best (US growing seasons; flipped six months for the Southern Hemisphere). A typed question is read for what you
// want (season, protein, fiber, low carb, under 200 calories, vegetarian, fruit, vegetables, fits what's left today…)
// and the matching foods are listed with the reason each one made the cut. With AI on, Keel also writes a short answer.
// Foods that break one of your diets are left out.

enum FoodIdeas {

    // MARK: What you can ask for

    enum Want: String, CaseIterable, Identifiable {
        case season, protein, fiber, light, lowCarb, lowSugar, lowSalt, snack, plant, fruit, vegetable, fitsToday
        var id: String { rawValue }

        var title: String {
            switch self {
            case .season: "In season"
            case .protein: "High protein"
            case .fiber: "High fiber"
            case .light: "Under 200 kcal"
            case .lowCarb: "Low carb"
            case .lowSugar: "Low sugar"
            case .lowSalt: "Low salt"
            case .snack: "Snacks"
            case .plant: "Vegetarian"
            case .fruit: "Fruit"
            case .vegetable: "Vegetables"
            case .fitsToday: "Fits my day"
            }
        }
        var icon: String {
            switch self {
            case .season: "leaf.fill"
            case .protein: "bolt.heart.fill"
            case .fiber: "leaf.arrow.triangle.circlepath"
            case .light: "flame"
            case .lowCarb: "chart.bar.xaxis"
            case .lowSugar: "cube"
            case .lowSalt: "drop"
            case .snack: "carrot"
            case .plant: "leaf"
            case .fruit: "apple.logo"
            case .vegetable: "carrot.fill"
            case .fitsToday: "target"
            }
        }
        /// The chips shown before you type anything.
        static let chips: [Want] = [.season, .protein, .fitsToday, .fiber, .light, .lowCarb, .lowSugar, .plant, .snack]
    }

    struct Question {
        var wants: Set<Want> = []
        var months: Set<Int> = []          // set when you name a month or season
        var maxKcal: Double?
        var leftovers = ""                 // words that weren't a filter: searched as food names
        var isEmpty: Bool { wants.isEmpty && months.isEmpty && maxKcal == nil && leftovers.isEmpty }
    }

    struct Idea: Identifiable {
        var food: CatalogFood
        var reason: String
        var id: String { food.id }
    }

    // MARK: Reading the question

    static func read(_ text: String) -> Question {
        var q = Question()
        var s = " " + text.lowercased().replacingOccurrences(of: #"[^a-z0-9 ]"#, with: " ", options: .regularExpression) + " "
        func take(_ words: [String], _ want: Want? = nil) -> Bool {
            var hit = false
            for w in words where s.contains(" \(w) ") {
                s = s.replacingOccurrences(of: " \(w) ", with: " ")
                hit = true
            }
            if hit, let want { q.wants.insert(want) }
            return hit
        }
        _ = take(["in season", "seasonal", "season", "fresh now", "this month", "right now", "local", "harvest"], .season)
        _ = take(["high protein", "protein", "proteins", "muscle", "filling"], .protein)
        _ = take(["high fiber", "fiber", "fibre", "gut", "digestion"], .fiber)
        _ = take(["low carb", "low carbs", "keto", "carb free", "no carb", "low carbohydrate"], .lowCarb)
        _ = take(["low sugar", "no sugar", "sugar free", "diabetic"], .lowSugar)
        _ = take(["low salt", "low sodium", "no salt", "blood pressure"], .lowSalt)
        _ = take(["low calorie", "low cal", "light", "lean", "cutting"], .light)
        _ = take(["snack", "snacks", "quick", "grab"], .snack)
        _ = take(["vegetarian", "vegan", "plant based", "plant", "meatless", "no meat"], .plant)
        _ = take(["fruit", "fruits"], .fruit)
        _ = take(["vegetable", "vegetables", "veg", "veggie", "veggies", "greens"], .vegetable)
        _ = take(["fits my day", "my day", "left today", "what s left", "remaining", "still eat", "can i eat", "should i eat", "macros"], .fitsToday)

        if let m = s.range(of: #"(under|below|less than|max) ([0-9]{2,4})"#, options: .regularExpression) {
            let n = s[m].split(separator: " ").last.flatMap { Double($0) }
            q.maxKcal = n
            s.removeSubrange(m)
        }
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        for (i, name) in months.enumerated() where take([name, String(name.prefix(3))]) { q.months.insert(i + 1) }
        let seasons: [(String, [Int])] = [("spring", [3, 4, 5]), ("summer", [6, 7, 8]), ("fall", [9, 10, 11]), ("autumn", [9, 10, 11]), ("winter", [12, 1, 2])]
        for (name, ms) in seasons where take([name]) {
            ms.forEach { q.months.insert(southern ? (($0 + 5) % 12) + 1 : $0) }
        }
        if !q.months.isEmpty { q.wants.insert(.season) }

        let filler: Set<String> = ["what", "whats", "s", "is", "are", "in", "a", "an", "the", "some", "foods", "food", "has", "have", "with", "lots", "of",
                                   "good", "best", "give", "me", "show", "list", "ideas", "idea", "that", "which", "i", "can", "eat", "should", "for",
                                   "and", "or", "to", "now", "today", "high", "rich", "low", "kcal", "calories", "calorie", "cal", "options", "any", "something",
                                   "suggest", "suggestions", "recommend", "please", "things", "stuff", "more", "less", "healthy", "my", "do", "you", "know"]
        q.leftovers = s.split(separator: " ").map(String.init).filter { !filler.contains($0) && $0.count > 1 }.joined(separator: " ")
        return q
    }

    // MARK: Answering

    /// Every food Keel knows: the seasonal produce table first (it has the months), then the rest of the catalog.
    static let pool: [CatalogFood] = {
        var seen = Set(produce.map { $0.food.name.lowercased() })
        return produce.map(\.food) + FoodCatalog.all.filter { seen.insert($0.name.lowercased()).inserted }
    }()

    static func answer(_ q: Question, eaten: NutritionFacts, proteinGoal: Double, limit: Int = 40) -> (ideas: [Idea], hidden: Int) {
        let monthsWanted: Set<Int> = q.months.isEmpty ? [currentMonth] : q.months
        var list = pool
        var hidden = 0

        if q.wants.contains(.season) {
            list = list.filter { f in
                guard let p = produceByID[f.id] else { return false }
                return !p.months.isDisjoint(with: monthsWanted)
            }
        }
        if q.wants.contains(.fruit) { list = list.filter { produceByID[$0.id]?.isFruit == true || isFruitName($0.name) } }
        if q.wants.contains(.vegetable) { list = list.filter { produceByID[$0.id]?.isFruit == false } }
        if q.wants.contains(.plant) { list = list.filter { f in !meatWords.contains(where: { f.name.lowercased().contains($0) || f.aliases.joined(separator: " ").lowercased().contains($0) }) } }
        if q.wants.contains(.protein) { list = list.filter { protein($0) >= 10 || density($0) >= 8 } }
        if q.wants.contains(.fiber) { list = list.filter { ($0.facts.fiber ?? 0) >= 4 } }
        if q.wants.contains(.lowCarb) { list = list.filter { ($0.facts.carbs ?? 99) <= 10 } }
        if q.wants.contains(.lowSugar) { list = list.filter { ($0.facts.sugar ?? 99) <= 5 } }
        if q.wants.contains(.lowSalt) { list = list.filter { ($0.facts.sodiumMg ?? 999) <= 140 } }
        if q.wants.contains(.light) { list = list.filter { kcal($0) <= 200 } }
        if q.wants.contains(.snack) { list = list.filter { kcal($0) <= 300 && !isMealName($0.name) } }
        if let cap = q.maxKcal { list = list.filter { kcal($0) <= cap } }

        let leftKcal = max(0, NutritionGoals.calories - (eaten.calories ?? 0))
        let leftProtein = max(0, proteinGoal - (eaten.protein ?? 0))
        if q.wants.contains(.fitsToday) { list = list.filter { kcal($0) <= max(150, leftKcal) } }

        if !q.leftovers.isEmpty {
            let named = FoodCatalog.search(q.leftovers, in: list, limit: limit)
            // A word like "breakfast" or "nuts" narrows the list when it matches; otherwise it's ignored.
            if !named.isEmpty { list = named }
        }

        // Diets you follow: leave out what they rule out.
        list = list.filter { f in
            let red = DietChecker.check(name: f.name, ingredientsText: f.ingredients.isEmpty ? f.name : f.ingredients, facts: f.facts).verdict == .red
            if red { hidden += 1 }
            return !red
        }

        // Best first: what you asked about most, then the healthiest.
        let sorted = list.sorted { a, b in rank(a, q, leftProtein: leftProtein) > rank(b, q, leftProtein: leftProtein) }
        let ideas = sorted.prefix(limit).map { Idea(food: $0, reason: reason($0, q, leftKcal: leftKcal, leftProtein: leftProtein)) }
        return (Array(ideas), hidden)
    }

    private static func rank(_ f: CatalogFood, _ q: Question, leftProtein: Double) -> Double {
        var r = 0.0
        if q.wants.contains(.protein) || (q.wants.contains(.fitsToday) && leftProtein > 20) { r += protein(f) * 3 + density(f) * 2 }
        if q.wants.contains(.fiber) { r += (f.facts.fiber ?? 0) * 6 }
        if q.wants.contains(.lowCarb) { r -= (f.facts.carbs ?? 0) }
        if q.wants.contains(.lowSugar) { r -= (f.facts.sugar ?? 0) * 2 }
        if q.wants.contains(.lowSalt) { r -= (f.facts.sodiumMg ?? 0) / 20 }
        if q.wants.contains(.light) || q.wants.contains(.snack) { r -= kcal(f) / 25 }
        if q.wants.contains(.season), let p = produceByID[f.id] { r += p.months.count <= 4 ? 8 : 4 }   // short seasons first: get them while they last
        // Tie-break: nutrient-dense whole foods.
        r += (f.facts.fiber ?? 0) + density(f) * 0.5 - (f.facts.sugar ?? 0) * 0.2 - (f.facts.sodiumMg ?? 0) / 300
        return r
    }

    private static func reason(_ f: CatalogFood, _ q: Question, leftKcal: Double, leftProtein: Double) -> String {
        var bits: [String] = []
        if q.wants.contains(.season), let p = produceByID[f.id] { bits.append(p.seasonNote) }
        if q.wants.contains(.protein) || q.wants.contains(.fitsToday) { bits.append("\(Int(protein(f).rounded())) g protein") }
        if q.wants.contains(.fiber) { bits.append("\(Int((f.facts.fiber ?? 0).rounded())) g fiber") }
        if q.wants.contains(.lowCarb) { bits.append("\(Int((f.facts.carbs ?? 0).rounded())) g carbs") }
        if q.wants.contains(.lowSugar) { bits.append("\(Int((f.facts.sugar ?? 0).rounded())) g sugar") }
        if q.wants.contains(.lowSalt) { bits.append("\(Int(f.facts.sodiumMg ?? 0)) mg sodium") }
        if q.wants.contains(.fitsToday) && leftKcal > 0 { bits.append("\(Int(leftKcal)) kcal left today") }
        if bits.isEmpty, let p = produceByID[f.id], !p.months.isDisjoint(with: [currentMonth]) { bits.append(p.seasonNote) }
        return bits.joined(separator: " · ")
    }

    private static func isFruitName(_ n: String) -> Bool { let l = n.lowercased(); return fruitWords.contains { l.contains($0) } }
    private static func isMealName(_ n: String) -> Bool { let l = n.lowercased(); return mealWords.contains { l.contains($0) } }

    static func kcal(_ f: CatalogFood) -> Double { f.facts.calories ?? 0 }
    static func protein(_ f: CatalogFood) -> Double { f.facts.protein ?? 0 }
    /// Grams of protein per 100 kcal.
    static func density(_ f: CatalogFood) -> Double { kcal(f) > 0 ? protein(f) / kcal(f) * 100 : 0 }

    private static let meatWords = ["chicken", "beef", "pork", "bacon", "ham", "sausage", "turkey", "steak", "burger", "salmon", "tuna", "fish",
                                    "shrimp", "meat", "pepperoni", "wings", "nuggets", "lamb", "jerky", "hot dog", "brisket", "ribs", "crab", "lobster", "sushi", "pho"]
    private static let mealWords = ["plate", "bowl", "burrito", "pizza", "pasta", "spaghetti", "curry", "sandwich", "burger", "ramen", "stew", "roast", "dinner", "bento", "fettuccine"]
    private static let fruitWords = ["banana", "apple", "orange", "berr", "grape", "melon", "mango", "pineapple", "peach", "pear", "cherr", "kiwi", "fruit"]

    // MARK: Seasons

    static var southern: Bool {
        ["AU", "NZ", "ZA", "AR", "CL", "UY", "PY"].contains(Locale.current.region?.identifier ?? "")
    }
    static var currentMonth: Int { Calendar.current.component(.month, from: Date()) }
    static var monthName: String { Calendar.current.monthSymbols[currentMonth - 1] }

    struct Produce {
        var food: CatalogFood
        var months: Set<Int>
        var isFruit: Bool

        /// "Peak now · through February" or "Back in June".
        var seasonNote: String {
            let now = FoodIdeas.currentMonth
            let names = Calendar.current.shortMonthSymbols
            if months.contains(now) {
                var last = now
                for step in 1..<12 {
                    let m = (now - 1 + step) % 12 + 1
                    if months.contains(m) { last = m } else { break }
                }
                return last == now ? "Last month of its season" : "In season through \(names[last - 1])"
            }
            for step in 1..<12 {
                let m = (now - 1 + step) % 12 + 1
                if months.contains(m) { return "Back in \(names[m - 1])" }
            }
            return ""
        }
    }

    static let produce: [Produce] = produceRaw.split(separator: "\n").compactMap { line in
        var cols = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard cols.count == 14 else { return nil }
        let seasonCol = cols.removeLast()
        guard var food = FoodCatalog.parse(cols.joined(separator: "|")) else { return nil }
        food.id = "p:" + food.name.lowercased()
        let parts = seasonCol.split(separator: ":")
        guard parts.count == 2 else { return nil }
        var months = Set(parts[1].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        if southern { months = Set(months.map { ($0 + 5) % 12 + 1 }) }
        return Produce(food: food, months: months, isFruit: parts[0] == "f")
    }
    static let produceByID: [String: Produce] = Dictionary(produce.map { ($0.food.id, $0) }, uniquingKeysWith: { a, _ in a })

    // Typical US servings (USDA-style, rounded). Same columns as the catalog, plus f/v and the peak months (US).
    private static let produceRaw = """
🍎|Apple|apples;honeycrisp;gala|1 medium|182|95|0.5|25|0.3|4.4|19|2|apple|f:8,9,10,11,12
🍐|Pear|pears;bartlett;bosc|1 medium|178|101|0.6|27|0.2|5.5|17|2|pear|f:8,9,10,11,12
🍇|Grapes|grape|1 cup|151|104|1.1|27|0.2|1.4|23|3|grape|f:8,9,10
🔴|Cranberries|cranberry|1 cup fresh|100|46|0.5|12|0.1|3.6|4|2|cranberry|f:10,11,12
🔴|Pomegranate seeds|pomegranate;arils|½ cup|87|72|1.5|16|1|3.5|12|3|pomegranate|f:10,11,12,1
🟠|Persimmon|persimmons;fuyu|1 fruit|168|118|1|31|0.3|6|21|2|persimmon|f:10,11,12
🍊|Orange|oranges;navel orange;cara cara|1 medium|131|62|1.2|15|0.2|3.1|12|0|orange|f:12,1,2,3,4
🍊|Grapefruit|grapefruits|½ fruit|123|52|0.9|13|0.2|2|8.5|0|grapefruit|f:12,1,2,3,4
🍊|Clementines|clementine;mandarin;satsuma;tangerine|2 fruits|148|70|1.3|18|0.2|2.5|14|1|orange;citrus|f:11,12,1
🥝|Kiwi|kiwifruit|2 kiwis|150|90|1.7|22|0.8|4.5|13|4|kiwi|f:10,11,12,1,2,3,4
🍓|Strawberries|strawberry|1 cup|152|49|1|12|0.5|3|7.4|2|strawberry|f:4,5,6
🫐|Blueberries|blueberry|1 cup|148|84|1.1|21|0.5|3.6|15|1|blueberry|f:6,7,8
🍓|Raspberries|raspberry|1 cup|123|64|1.5|15|0.8|8|5.4|1|raspberry|f:6,7,8,9
🍒|Cherries|cherry|1 cup|138|87|1.5|22|0.3|2.9|18|0|cherry|f:6,7
🍑|Peach|peaches;nectarine|1 medium|150|59|1.4|14|0.4|2.3|12.6|0|peach|f:6,7,8,9
🟣|Plums|plum|2 plums|132|60|0.9|15|0.4|1.8|13|0|plum|f:7,8,9
🍉|Watermelon|melon|2 cups|300|90|1.8|23|0.5|1.2|19|3|watermelon|f:6,7,8
🍈|Cantaloupe|muskmelon;melon|1 cup|160|54|1.3|13|0.3|1.4|12.6|26|cantaloupe;melon|f:6,7,8,9
🟤|Figs|fig;fresh figs|2 figs|100|74|0.8|19|0.3|2.9|16|1|fig|f:7,8,9
🟠|Apricots|apricot|3 apricots|105|50|1.5|12|0.4|2|10|1|apricot|f:5,6,7
🥑|Avocado|avocados;guacamole|½ avocado|100|160|2|9|15|7|0.7|7|avocado|f:3,4,5,6,7,8,9
🌿|Rhubarb|rhubarb stalks|1 cup|122|26|1.1|5.5|0.2|2.2|1.3|5|rhubarb|v:4,5,6
🌱|Asparagus|asparagus spears|6 spears|90|18|2|3.5|0.1|1.9|1.7|2|asparagus|v:3,4,5,6
🫛|Green peas|peas;sweet peas;snap peas|1 cup|145|117|7.9|21|0.6|7.4|8|7|peas|v:4,5,6
🌸|Artichoke|artichokes|1 medium|120|64|3.5|14|0.4|7|1.3|72|artichoke|v:3,4,5,10
🔴|Radishes|radish|1 cup|116|19|0.8|4|0.1|1.9|2.2|45|radish|v:4,5,6,9,10
🥬|Spinach|baby spinach|2 cups raw|60|14|1.7|2.2|0.2|1.3|0.3|47|spinach;leaf vegetable|v:3,4,5,9,10,11
🥬|Romaine lettuce|lettuce;romaine|2 cups|94|16|1.2|3|0.3|2|1.1|8|lettuce|v:4,5,6,9,10
🥬|Kale|kale greens|1 cup cooked|130|36|2.5|7|0.5|2.6|1.6|30|kale|v:10,11,12,1,2,3
🥬|Brussels sprouts|brussel sprouts;sprouts|1 cup cooked|156|56|4|11|0.8|4|2.7|33|brussels sprout|v:9,10,11,12,1,2
🥬|Cabbage|red cabbage;green cabbage|1 cup shredded|89|22|1.1|5|0.1|2.2|2.9|16|cabbage|v:10,11,12,1,2,3
🥦|Cauliflower|cauliflower rice|1 cup|107|27|2.1|5|0.3|2.1|2|32|cauliflower|v:9,10,11,12
🥦|Broccoli|broccoli florets|1 cup|91|31|2.5|6|0.3|2.4|1.5|30|broccoli|v:9,10,11,12,1,2,3
🥕|Carrots|baby carrots;carrot|1 cup|128|52|1.2|12|0.3|3.6|6|88|carrot|v:8,9,10,11,12
🟣|Beets|beet;beetroot|1 cup|136|58|2.2|13|0.2|3.8|9|106|beet|v:6,7,8,9,10,11,12
🍠|Sweet potato|yam|1 medium|130|112|2|26|0.1|4|5.4|72|sweet potato|v:9,10,11,12
🎃|Butternut squash|winter squash;squash;acorn squash|1 cup cooked|205|82|1.8|22|0.2|6.6|4|8|squash|v:9,10,11,12,1,2
🎃|Pumpkin|pumpkin puree|1 cup cooked|245|49|1.8|12|0.2|2.7|5|2|pumpkin|v:9,10,11
🥕|Parsnips|parsnip|1 cup cooked|156|111|2|27|0.5|5.6|7.5|16|parsnip|v:10,11,12,1,2,3
⚪|Turnips|turnip|1 cup cooked|156|34|1.1|8|0.1|3.1|4.6|25|turnip|v:10,11,12,1,2
🧅|Leeks|leek|1 cup|89|54|1.3|12.6|0.3|1.6|3.5|18|leek|v:10,11,12,1,2,3
🥬|Collard greens|collards|1 cup cooked|190|63|5|11|1.4|7.6|0.8|30|collard greens|v:11,12,1,2,3
🥬|Swiss chard|chard;rainbow chard|1 cup cooked|175|35|3.3|7|0.1|3.7|1.9|313|chard|v:6,7,8,9,10,11
🌿|Fennel|fennel bulb|1 cup sliced|87|27|1.1|6.4|0.2|2.7|3.4|45|fennel|v:10,11,12,1,2,3,4
🍅|Tomato|tomatoes;cherry tomatoes;heirloom tomato|1 medium|123|22|1.1|4.8|0.2|1.5|3.2|6|tomato|v:7,8,9
🌽|Corn|sweet corn;corn on the cob|1 ear|100|90|3.3|19|1.4|2|6.3|15|corn|v:7,8,9
🥒|Zucchini|courgette;summer squash|1 medium|196|33|2.4|6|0.6|2|4.9|16|zucchini|v:6,7,8,9
🥒|Cucumber|cucumbers|1 cup|120|18|0.8|4|0.1|0.6|2|2|cucumber|v:6,7,8,9
🫑|Bell pepper|peppers;red pepper|1 medium|120|31|1.2|7|0.4|2.5|5|5|bell pepper;pepper|v:7,8,9,10
🍆|Eggplant|aubergine|1 cup cooked|99|35|0.8|8.6|0.2|2.5|3.2|1|eggplant|v:7,8,9,10
🫛|Green beans|string beans|1 cup|125|44|2.4|10|0.4|4|2|1|green beans|v:6,7,8,9
🌿|Okra|okra pods|1 cup cooked|160|35|3|7|0.3|4|2.4|10|okra|v:7,8,9
🫛|Edamame|soybeans|1 cup|155|190|17|14|8|8|3.4|10|edamame|v:7,8,9
"""
}

// MARK: - The screen

struct FoodIdeasView: View {
    @Environment(\.modelContext) private var ctx
    @Query private var today: [FoodEntry]
    @State private var text = ""
    @State private var question = FoodIdeas.Question()
    @State private var ideas: [FoodIdeas.Idea] = []
    @State private var hidden = 0
    @State private var aiAnswer: String?
    @State private var thinking = false
    @State private var aiTask: Task<Void, Never>?
    @State private var weight: Double?
    @FocusState private var focused: Bool

    var startWith: FoodIdeas.Want? = nil

    init(startWith: FoodIdeas.Want? = nil) {
        self.startWith = startWith
        let start = Calendar.current.startOfDay(for: Date())
        _today = Query(filter: #Predicate<FoodEntry> { $0.date >= start })
    }

    private var eaten: NutritionFacts { today.reduce(NutritionFacts()) { $0 + $1.facts } }
    private var aiReady: Bool { AIRouter.shared.onDeviceAvailable || AIRouter.shared.cloudEnabled }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                askBar
                chips
                if thinking || aiAnswer != nil { aiCard }
                if question.isEmpty { seasonStrip } else { results }
            }
            .padding()
        }
        .navigationTitle("Food ideas")
        .navigationBarTitleDisplayMode(.inline)
        .premiumBackground(.green)
        .task {
            weight = await NutritionHealth.weightKg()
            if let w = startWith, question.isEmpty { toggle(w) }
        }
        .onDisappear { aiTask?.cancel() }
    }

    // MARK: Asking

    private var askBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle.magnifyingglass").foregroundStyle(.green)
            TextField("Ask: what's in season? what has protein?", text: $text)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit(ask)
                .onChange(of: text) { _, t in if t.isEmpty { reset() } }
            if !text.isEmpty {
                Button { text = ""; reset() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(DS.Palette.inkSoft) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(12)
        .background { PremiumSurface(radius: 14) }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FoodIdeas.Want.chips) { w in
                    let on = question.wants.contains(w)
                    Button { toggle(w) } label: {
                        Label(w == .season ? "In season · \(FoodIdeas.monthName)" : w.title, systemImage: w.icon)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(on ? Color.green.opacity(0.22) : DS.Palette.elevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? Color.green : DS.Palette.ink.opacity(0.2), lineWidth: on ? 1.2 : 0.7))
                            .foregroundStyle(DS.Palette.ink)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: AI answer

    private var aiCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Keel's take", systemImage: "sparkles").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink)
            if thinking && aiAnswer == nil {
                HStack(spacing: 8) { ProgressView(); Text("Thinking about your day…").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
            } else if let a = aiAnswer {
                Text(a).font(.subheadline).foregroundStyle(DS.Palette.ink).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bodyCard()
    }

    // MARK: Results

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(summary).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                Spacer()
                if aiReady && aiAnswer == nil && !thinking {
                    Button { askAI(text.isEmpty ? summary : text) } label: { Label("Meal ideas", systemImage: "sparkles").font(.caption.weight(.semibold)) }
                        .buttonStyle(.bordered).tint(.green)
                }
            }
            if ideas.isEmpty {
                Text("Nothing in Keel's food list matches that yet. Try fewer filters\(aiReady ? ", or tap Meal ideas" : "").")
                    .font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            } else {
                VStack(spacing: 0) {
                    ForEach(ideas) { idea in
                        row(idea)
                        if idea.id != ideas.last?.id { Divider().padding(.leading, 56) }
                    }
                }
                .bodyCard()
            }
            if hidden > 0 {
                Text("\(hidden) left out because they don't fit your diets.").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    private func row(_ idea: FoodIdeas.Idea) -> some View {
        HStack(spacing: 12) {
            FoodThumb(food: idea.food, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(idea.food.name).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                HStack(spacing: 6) {
                    Text("\(idea.food.serving) · \(idea.food.kcal) kcal").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    MacroLine(facts: idea.food.facts)
                }
                if !idea.reason.isEmpty {
                    Text(idea.reason).font(.caption.weight(.medium)).foregroundStyle(.green)
                }
            }
            Spacer(minLength: 8)
            Button { log(idea.food) } label: {
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.green)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log \(idea.food.name) for \(FoodEntry.mealNow())")
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    /// Before you ask: what's at its best this month, as a quick strip.
    private var seasonStrip: some View {
        let now = FoodIdeas.produce.filter { $0.months.contains(FoodIdeas.currentMonth) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Fresh in \(FoodIdeas.monthName)").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                ForEach(now, id: \.food.id) { p in
                    Button { text = p.food.name; ask() } label: {
                        VStack(spacing: 4) {
                            FoodThumb(food: p.food, size: 40)
                            Text(p.food.name).font(.caption.weight(.medium)).foregroundStyle(DS.Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background { PremiumSurface(radius: 12) }
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Try: \"high protein snacks\", \"low carb vegetables\", \"what's in season in June\", \"under 200 calories\", \"what fits my day\".")
                .font(.caption).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    private var summary: String {
        var parts = question.wants.sorted { $0.rawValue < $1.rawValue }.filter { $0 != .season }.map(\.title)
        if question.wants.contains(.season) {
            let names = Calendar.current.monthSymbols
            let ms = question.months.isEmpty ? [FoodIdeas.currentMonth] : question.months.sorted()
            parts.insert("In season in " + ms.map { names[$0 - 1] }.joined(separator: ", "), at: 0)
        }
        if let k = question.maxKcal { parts.append("under \(Int(k)) kcal") }
        if !question.leftovers.isEmpty { parts.append("“\(question.leftovers)”") }
        return parts.isEmpty ? "Ideas" : parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func toggle(_ w: FoodIdeas.Want) {
        Haptics.tap()
        if question.wants.contains(w) { question.wants.remove(w) } else { question.wants.insert(w) }
        if w == .season && !question.wants.contains(.season) { question.months = [] }
        aiTask?.cancel(); aiAnswer = nil; thinking = false
        refresh()
    }

    private func ask() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        focused = false
        question = FoodIdeas.read(t)
        refresh()
        if aiReady { askAI(t) } else { aiAnswer = nil }
    }

    private func reset() {
        question = FoodIdeas.Question(); ideas = []; hidden = 0
        aiTask?.cancel(); aiAnswer = nil; thinking = false
    }

    private func refresh() {
        let r = FoodIdeas.answer(question, eaten: eaten, proteinGoal: NutritionGoals.protein(weightKg: weight))
        withAnimation(.snappy) { ideas = r.ideas; hidden = r.hidden }
    }

    private func askAI(_ q: String) {
        aiTask?.cancel()
        thinking = true; aiAnswer = nil
        let picks = ideas.prefix(12).map(\.food.name).joined(separator: ", ")
        let place = FoodIdeas.southern ? "Southern Hemisphere" : "Northern Hemisphere"
        let prompt = """
        You suggest food. Today is \(Date().formatted(date: .long, time: .omitted)) (\(place)). \(FoodAI.context(ctx: ctx))
        Foods Keel already matched: \(picks.isEmpty ? "none" : picks).
        Question: \(q)
        Answer in 3 to 6 short lines, each starting with "• ": name specific foods or simple meals, with a number where it helps \
        (grams of protein, calories, when it's in season). Respect their diets and what they avoid. No intro, no disclaimer.
        """
        aiTask = Task {
            let r = await AIRouter.shared.write(prompt)
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) {
                thinking = false
                aiAnswer = r?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Couldn't reach AI right now. The list below still answers your question."
            }
        }
    }

    private func log(_ f: CatalogFood) {
        PlateLogger.log([PlateItem(food: f)], meal: FoodEntry.mealNow(), at: Date(), ctx: ctx)
        Haptics.success()
        UndoCenter.shared.notify("Logged \(f.name) for \(FoodEntry.mealNow().lowercased())")
        refresh()
    }
}
