import SwiftUI
import SwiftData

// MARK: - Log a meal: the card
//
// What Keel worked out, how sure it is, and the one question worth answering. See MealHonest for the thinking.

/// One meal being logged: its foods, your answers, your share, and when you ate it.
@MainActor @Observable
final class MealCard: Identifiable {
    struct Row: Identifiable {
        let id = UUID()
        var name: String
        var portion: String
        var base: NutritionFacts          // for the portion as first estimated
        var factor: Double = 1
        var confidence: Int
        var include = true
        var ingredients = ""              // what's in it, when the photo reader said
        var source: MealGuess.Source = .guess
        var grams: Double?                // the first estimate's weight, when known
        var sized = false                 // you said how much
        var weighed = false               // you typed the grams
        var guessed = false               // the model's idea of what's in a dish: its foods are wrong together, not separately
        var facts: NutritionFacts { base.scaled(factor) }
    }
    struct Answer: Identifiable { let question: MealQuestion; let option: Int; let usual: Bool; var before = 0; var id: String { question.id } }

    let id = UUID()
    var rows: [Row] = []
    var title = ""
    var cuisine = ""
    var said = ""
    var meal = FoodEntry.mealNow()
    var when = Date()
    var oil = 0                           // 0 none · 1 tsp · 2 tbsp · 3 lots
    var answers: [Answer] = []
    var share = 1.0
    var leftovers = 0                     // more portions like yours, kept for later
    var batch = false                     // you made a pot of it: the numbers are your bowl
    var working = true
    var looking: [String] = []            // the foods being worked out right now
    var note = ""                         // something that didn't work, said plainly
    private var logged = false
    var failed = false
    var unknown: [String] = []            // words no food was found for
    var fromPhoto = false
    var settled: Set<MealQuestion.Kind> = []   // answered before you changed the meal in words
    var breakdown: FoodAI.Breakdown?

    static let oils: [(label: String, kcal: Double, fat: Double)] = [("None", 0, 0), ("1 tsp", 40, 4.5), ("1 tbsp", 120, 14), ("Lots", 240, 27)]

    // MARK: What it adds up to

    private func times(_ r: Row) -> Double {
        answers.reduce(1) { x, a in
            if a.question.food == r.id, case .times(let t) = a.question.options[a.option].effect { return x * t }
            return x
        }
    }
    func facts(_ r: Row) -> NutritionFacts { r.facts.scaled(times(r)) }

    /// Dressing, sauce, sugar and cooking oil: what the answers put on the plate.
    var extras: [(name: String, facts: NutritionFacts)] {
        var out: [(String, NutritionFacts)] = answers.compactMap { a in
            // Left the salad out: its dressing goes too.
            if let food = a.question.food, rows.first(where: { $0.id == food })?.include != true { return nil }
            guard case .add(let name, let portion, let kcal, let carbs, let fat) = a.question.options[a.option].effect else { return nil }
            var f = NutritionFacts()
            f.calories = kcal; f.carbs = carbs; f.fat = fat; f.protein = 0; f.servingLabel = portion
            if a.question.kind == .sweet { f.sugar = carbs; f.addedSugar = carbs }
            return (name, f)
        }
        if oil > 0 {
            var f = NutritionFacts()
            f.calories = Self.oils[oil].kcal; f.fat = Self.oils[oil].fat; f.protein = 0; f.carbs = 0; f.servingLabel = Self.oils[oil].label
            out.append(("Cooking oil or butter", f))
        }
        return out
    }

    /// The whole dish.
    var whole: NutritionFacts { (rows.filter(\.include).map(facts) + extras.map(\.facts)).reduce(NutritionFacts()) { $0 + $1 } }
    /// What you ate of it.
    var total: NutritionFacts { whole.scaled(share) }

    var guesses: [MealGuess] {
        rows.filter(\.include).map { MealGuess(id: $0.id, name: $0.name, kcal: facts($0).calories ?? 0, fat: facts($0).fat, confidence: $0.confidence, source: $0.source, sized: $0.sized, weighed: $0.weighed, together: $0.guessed) }
    }
    var open: [MealQuestion] { MealHonest.questions(guesses, said: said, fatCounted: fromPhoto, oilCounted: oil > 0, answered: Set(answers.map(\.id))).filter { !settled.contains($0.kind) } }
    /// The one to ask now; none once you've answered three.
    var question: MealQuestion? { answers.filter { !$0.usual }.count < MealHonest.mostQuestions ? open.first : nil }
    var range: KcalRange {
        MealHonest.range(guesses, extras: extras.reduce(0) { $0 + ($1.facts.calories ?? 0) }, open: open).scaled(share)
    }

    // MARK: Answers

    func answer(_ q: MealQuestion, _ i: Int, usual: Bool = false) {
        guard q.options.indices.contains(i) else { return }
        let before = answers.first { $0.id == q.id }?.before ?? oil
        answers.removeAll { $0.id == q.id }
        switch q.options[i].effect {
        case .oil(let o): oil = o
        case .size(let x): if let r = rows.firstIndex(where: { $0.id == q.food }) { rows[r].factor = x; rows[r].sized = true }
        default: break
        }
        answers.append(Answer(question: q, option: i, usual: usual, before: before))
    }
    func takeBack(_ a: Answer) {
        answers.removeAll { $0.id == a.id }
        switch a.question.options[a.option].effect {
        case .oil: oil = a.before
        case .size: if let r = rows.firstIndex(where: { $0.id == a.question.food }) { rows[r].factor = 1; rows[r].sized = false }
        default: break
        }
    }
    /// You changed the oil on the card itself: that answers its question.
    func setOil(_ i: Int) {
        // Changing an answer already given replaces it, so the card never says two different things.
        if let a = answers.first(where: { $0.question.kind == .fat }) { answer(a.question, i) }
        else if let q = MealHonest.questions(guesses, said: said, fatCounted: fromPhoto, oilCounted: oil > 0).first(where: { $0.kind == .fat }) { answer(q, i) } else { oil = i }
    }
    /// Uses what you always say, so it isn't asked.
    func useHabits() {
        let book = MealHabits.saved
        for _ in 0..<6 {
            guard let (q, i) = open.lazy.compactMap({ q in MealHabits.usual(q.habit, in: book).map { (q, $0) } }).first(where: { $0.0.options.indices.contains($0.1) }) else { return }
            answer(q, i, usual: true)
        }
    }

    // MARK: Working it out

    func load(_ source: ConfirmSource, ctx: ModelContext) async {
        defer { useHabits(); working = false }
        switch source {
        case .food(let f):
            title = f.brand.isEmpty ? f.name : "\(f.brand) \(f.name)"
            rows = [Row(name: title, portion: f.serving, base: f.facts, confidence: f.facts.calories == nil ? 50 : 95,
                        source: f.barcode?.isEmpty == false || !f.brand.isEmpty ? .label : .lab, grams: f.grams)]
            failed = f.facts.calories == nil
        case .photo(let found):
            fromPhoto = true
            title = found.count == 1 ? found[0].food.name : found.prefix(3).map(\.food.name).joined(separator: ", ")
            rows = found.map { Row(name: $0.food.name, portion: $0.food.serving, base: $0.food.facts.scaled($0.servings), confidence: Int($0.confidence * 100),
                                   ingredients: $0.food.ingredients, grams: $0.food.grams.map { [s = $0.servings] g in g * s }) }
        case .piece(let p):
            meal = p.meal; when = p.date
            await read(p.text, ctx: ctx)
        case .text(let t):
            await read(t, ctx: ctx)
        }
    }

    private func read(_ typed: String, ctx: ModelContext) async {
        let t = Fridge.bowl(from: typed) ?? typed
        batch = t != typed
        said = t
        // Foods Keel has numbers for are used at once. The model only works out the rest.
        let known = Self.lookUp(t)
        if known.exact { rows = known.rows; name(t); return }
        looking = known.unknown
        if let b = await FoodAI.breakdown(known.unknown.joined(separator: ", "), whole: known.rows.isEmpty ? nil : t, ctx: ctx), b.items.contains(where: { !$0.isAddedFat }) {
            apply(b)
            rows = known.rows + rows
            if !known.rows.isEmpty { title = "" }
            name(t)
            return
        }
        // No answer from the model: a rough number for one dish, or the nearest food by name. Anything not found is said, never dropped.
        rows = known.rows
        for w in known.unknown {
            if let e = await MealEstimator.estimate(w) { rows.append(Row(name: MealHonest.spelled(e.name, like: said), portion: "1 serving", base: e.facts, confidence: 30, guessed: true)) }
            else if let f = FoodCatalog.search(w, in: FoodCatalog.all, limit: 1).first { rows.append(Row(name: f.name, portion: f.serving, base: f.facts, confidence: 30, grams: f.grams)) }
            else { unknown.append(w) }
        }
        name(t)
        failed = rows.isEmpty
    }
    private func name(_ said: String) {
        if title.isEmpty || title == said { title = rows.isEmpty ? said : rows.prefix(3).map { MealHonest.plain($0.name) }.joined(separator: ", ") }
    }

    /// Each food you named that Keel has numbers for, and the words left over. `exact`: nothing is left over.
    static func lookUp(_ t: String) -> (rows: [Row], unknown: [String], exact: Bool) {
        var rows: [Row] = [], unknown: [String] = []
        let found = MealRead.read(t)
        var i = 0
        while i < found.count {
            // A dish Keel doesn't know, "with" things in it, is one question for the model: the chicken in a casserole isn't extra.
            var j = i + 1
            while j < found.count, found[j].with { j += 1 }
            if found[i].food == nil, !found[i].with {
                unknown.append(found[i].text + (j > i + 1 ? " with " + found[(i + 1)..<j].map(\.text).joined(separator: " and ") : ""))
                i = j; continue
            }
            for p in found[i..<j] {
                guard let f = p.food else { unknown.append(p.text); continue }
                // How big a "bowl" or a plain "steak" was is the largest unknown; a count or a measure is not.
                var r = Row(name: f.name, portion: portion(p, f), base: f.facts.scaled(p.servings), confidence: p.sized ? 80 : 65,
                            source: p.grams != nil ? .lab : .guess, grams: p.grams ?? f.grams.map { $0 * p.servings })
                r.sized = p.sized; r.weighed = p.grams != nil
                rows.append(r)
            }
            i = j
        }
        return (rows, unknown, unknown.isEmpty && !rows.isEmpty)
    }
    private static func portion(_ p: MealRead.Found, _ f: CatalogFood) -> String {
        if let g = p.grams { return "\(Int(g.rounded())) g" }
        if p.amount.isEmpty { return f.serving }
        if p.amount == "small" || p.amount == "large" { return p.amount }
        // "6" of a food counted by the wing is "6 wings".
        let unit = MealRead.label(f).unit
        guard p.amount.last.map({ $0.isNumber || "½¼¾⅓⅔⅛".contains($0) }) == true, unit.count >= 3, unit.allSatisfy(\.isLetter), !["medium", "street", "small", "large", "serving", "jar", "tbsp"].contains(unit),
              MealRead.unitIsCounted(unit), !(f.name.contains("Pizza") && p.text.contains("pizza")) else { return p.amount }
        return p.amount + " " + unit + (p.amount == "1" || p.amount.first.map { !$0.isNumber } == true ? "" : unit.hasSuffix("ch") || unit.hasSuffix("sh") ? "es" : "s")
    }

    /// A food from the model. It names foods well and counts calories badly, so a food Keel knows gets Keel's numbers for that amount.
    static func row(_ i: FoodAI.Item, said: String) -> Row {
        let name = MealHonest.spelled(i.name, like: said)
        // "Large" or "half" says nothing on its own: show the weight it meant.
        let size = i.portion.contains(where: \.isNumber) || i.grams <= 0 ? i.portion : "about \(i.grams) g"
        if let f = MealRead.named(name) {
            // Your own amount first, then the one it gave, then its weight; an unlikely one (400 g of chicken in a pie) is one serving.
            let yours = MealRead.read(said).first { $0.food?.id == f.id && $0.sized }?.servings
            let told = MealRead.read(i.portion + " " + name).first { $0.food?.id == f.id && $0.sized }?.servings
            let weight = f.grams.flatMap { $0 > 0 && i.grams > 0 ? Double(i.grams) / $0 : nil }
            let n = yours ?? [weight, told].compactMap { $0 }.first { (0.1...1.6).contains($0) } ?? 1
            let g = f.grams.map { $0 * n }
            return Row(name: name, portion: n == 1 ? f.serving : g.map { "about \(Int($0.rounded())) g" } ?? size, base: f.facts.scaled(n), confidence: 45, grams: g, sized: yours != nil, guessed: yours == nil)
        }
        var f = FoodAI.facts(i)
        // Calories that don't match their own protein, carbs and fat are put right.
        f.calories = PhotoFood.calories(Double(i.calories), name: i.name, protein: Double(i.protein), carbs: Double(i.carbs), fat: Double(i.fat), fiber: Double(i.fiber))
        return Row(name: name, portion: size, base: f, confidence: min(i.confidence, 45), grams: i.grams > 0 ? Double(i.grams) : nil, guessed: true)
    }

    private func apply(_ b: FoodAI.Breakdown) {
        breakdown = b
        title = MealHonest.spelled(b.title, like: said)
        cuisine = b.cuisine
        answers = []
        // The model counts the oil it assumed as an item; show it as the oil choice instead, so it's one tap to change.
        // Dressing, mayo and cheese stay as foods of their own.
        let cooking = b.items.filter { $0.isAddedFat && !MealHonest.words($0.name).isDisjoint(with: ["oil", "butter", "ghee", "lard", "margarine", "fat", "shortening"]) }
        let others = b.items.filter { i in !cooking.contains { $0.name == i.name } }
        let fatKcal = cooking.reduce(0) { $0 + $1.calories }
        oil = fatKcal == 0 ? 0 : fatKcal < 80 ? 1 : fatKcal < 180 ? 2 : 3
        rows = others.map { Self.row($0, said: said) }
        failed = rows.isEmpty
        unknown = []
    }

    func add(_ text: String, ctx: ModelContext) async {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        said += ", " + t                       // so nothing you've just added is asked about
        let f = Self.lookUp(t)
        rows += f.rows
        if !f.unknown.isEmpty {
            let left = f.unknown.joined(separator: ", ")
            if let b = await FoodAI.breakdown(left, ctx: ctx), !b.items.isEmpty { rows += b.items.map { Self.row($0, said: t) } }
            else if let e = await MealEstimator.estimate(left) { rows.append(Row(name: e.name, portion: "1 serving", base: e.facts, confidence: 30, guessed: true)) }
            else { unknown += f.unknown }
        }
        failed = rows.isEmpty
        name(said)
        useHabits()
    }

    /// Your change in words, made to the meal as it stands: your portions, answers and added foods included.
    func revise(_ words: String) async {
        note = ""
        if change(words) { said += ", " + words; failed = rows.isEmpty; useHabits(); return }
        func n(_ x: Double?) -> Int { Int((x ?? 0).rounded()) }
        func item(_ name: String, _ size: String, _ g: Double?, _ f: NutritionFacts, _ sure: Int, fat: Bool) -> FoodAI.Item {
            FoodAI.Item(name: name, portion: size, grams: n(g), calories: n(f.calories), protein: n(f.protein), carbs: n(f.carbs), fat: n(f.fat),
                        fiber: n(f.fiber), addedSugar: n(f.addedSugar), sodiumMg: n(f.sodiumMg), confidence: sure, isAddedFat: fat)
        }
        let had = rows.filter(\.include)
        let now = FoodAI.Breakdown(title: title, cuisine: cuisine, items: had.map { item($0.name, portion($0), $0.grams.map { [x = $0.factor] g in g * x }, facts($0), $0.confidence, fat: false) }
            + extras.map { item($0.name, $0.facts.servingLabel, nil, $0.facts, 80, fat: true) })
        working = true
        defer { working = false }
        guard let new = await FoodAI.revise(now, instruction: words), new.items.contains(where: { !$0.isAddedFat }) else {
            note = "Couldn't make that change in words. Try “no cheese” or “2 eggs”, or use the buttons on each food."
            return
        }
        let before = (kinds: Set(answers.map { $0.question.kind }), oil: oil, extras: extras)
        said += ", " + words
        apply(new)
        // Foods you didn't mention stay exactly as they were: the model nudges, halves and forgets them.
        let about = MealHonest.words(words)
        let untouched = had.filter { MealHonest.words($0.name).isDisjoint(with: about) }
        rows = untouched + rows.filter { r in !untouched.contains { MealChange.same(r.name, $0.name) || MealChange.same($0.name, r.name) } }
        name(said)
        settled.formUnion(before.kinds)
    }

    /// A plain change, made exactly. False when it needs the model.
    func change(_ words: String) -> Bool {
        guard let steps = MealChange.read(words) else { return false }
        let old = (rows: rows, answers: answers, oil: oil, share: share)
        func fail() -> Bool { rows = old.rows; answers = old.answers; oil = old.oil; share = old.share; return false }
        func at(_ x: String) -> Int? { rows.firstIndex { $0.include && MealRead.named(x)?.id == MealRead.named($0.name)?.id && MealRead.named(x) != nil } ?? rows.firstIndex { $0.include && MealChange.same(x, $0.name) } }
        for s in steps {
            switch s {
            case .remove(let x):
                if let i = at(x) { rows.remove(at: i) }
                else if ["oil", "butter"].contains(x) { setOil(0) }
                else if let a = answers.first(where: { a in if case .add(let n, _, _, _, _) = a.question.options[a.option].effect { return MealChange.same(x, n) }; return false }) { answers.removeAll { $0.id == a.id }; settled.insert(a.question.kind) }
                else if let i = rows.firstIndex(where: { $0.include && MealChange.without(x, from: $0.name, facts: $0.base) != nil }) {
                    rows[i].base = MealChange.without(x, from: rows[i].name, facts: rows[i].base) ?? rows[i].base
                    rows[i].name += ", no \(x)"
                } else { return fail() }
            case .add(let x):
                let l = Self.lookUp(x)
                guard l.exact else { return fail() }
                rows += l.rows
            case .times(let n, let x):
                if let x { guard let i = at(x) else { return fail() }; rows[i].factor *= n; rows[i].sized = true }
                else if n <= 1 { share = n } else { for i in rows.indices { rows[i].factor *= n } }
            case .set(let x):
                guard let new = Self.lookUp(x).rows.first, let i = at(new.name) else { return fail() }
                rows[i] = new
            case .swap(let from, let to):
                let l = Self.lookUp(to)
                guard l.exact, let i = at(from) else { return fail() }
                rows.replaceSubrange(i...i, with: l.rows)
            }
        }
        title = ""
        name(said)
        // Answers about foods that are gone go with them.
        let ids = Set(rows.map(\.id))
        answers.removeAll { a in a.question.food.map { !ids.contains($0) } ?? false }
        return true
    }

    // MARK: Logging

    func portion(_ r: Row) -> String {
        if r.weighed, let g = r.grams { return "\(Int((g * r.factor).rounded())) g" }
        return r.factor == 1 ? r.portion : "\(r.factor.formatted(.number.precision(.fractionLength(0...2)))) × \(r.portion)"
    }

    /// Everything on the plate as it will be saved, for the whole dish.
    private var items: [(item: SavedMeal.Item, low: Double, high: Double)] {
        rows.filter(\.include).map { r in
            var f = facts(r)
            f.servingLabel = portion(r)
            let what = r.ingredients.isEmpty ? r.name : r.name + ", " + r.ingredients
            let g = guesses.first { $0.id == r.id }?.range
            let k = max(1, f.calories ?? 0)
            return (SavedMeal.Item(name: r.name, ingredients: r.ingredients.isEmpty ? r.name : r.ingredients, facts: f,
                                   verdict: DietChecker.check(name: r.name, ingredientsText: what, facts: f).verdict.rawValue), (g?.low ?? k) / k, (g?.high ?? k) / k)
        } + extras.map { (SavedMeal.Item(name: $0.name, ingredients: $0.name, facts: $0.facts, verdict: DietVerdict.unknown.rawValue), 0.8, 1.25) }
    }

    var canLog: Bool { !working && !logged && rows.contains(where: \.include) }

    /// Saves it, remembers your answers, and puts the rest in the fridge. Returns what to take back for Undo.
    func log(ctx: ModelContext) -> () -> Void {
        guard canLog else { return {} }          // a second tap while the card closes
        logged = true
        let mine = items.map { i -> (SavedMeal.Item, Double, Double) in
            var n = i.item
            let label = n.facts.servingLabel
            n.facts = n.facts.scaled(share)
            n.facts.servingLabel = share == 1 ? label : "\(MealShare.label(share)) of \(label)"
            return (n, i.low, i.high)
        }
        let made = MealLogger.log(mine, meal: meal, at: when, ctx: ctx)

        let oldHabits = MealHabits.saved
        // Only what you answered yourself: a habit must not strengthen itself.
        MealHabits.saved = answers.filter { !$0.usual }.reduce(oldHabits) { MealHabits.adding($1.option, to: $1.question.habit, in: $0) }

        var kept: UUID?
        if leftovers > 0 {
            let l = Leftover(name: title.isEmpty ? "Leftovers" : title, items: mine.map(\.0), portions: leftovers, made: when)
            Fridge.all = [l] + Fridge.all
            kept = l.id
        }
        return {
            MealLogger.remove(made, ctx: ctx)
            MealHabits.saved = oldHabits
            if let kept { Fridge.all = Fridge.all.filter { $0.id != kept } }
        }
    }
}

/// Writes a meal's foods with their time and how sure they were.
@MainActor
enum MealLogger {
    static func log(_ items: [(item: SavedMeal.Item, low: Double, high: Double)], meal: String, at date: Date, ctx: ModelContext) -> [FoodEntry] {
        var marks = FoodSpread.saved
        let made = items.map { i -> FoodEntry in
            let e = NutritionLog.logMeal(name: i.item.name, ingredients: i.item.ingredients, facts: i.item.facts,
                                         verdict: DietVerdict(rawValue: i.item.verdict) ?? .unknown, meal: meal, at: date, ctx: ctx)
            marks.append(.init(id: e.id, low: (i.low * 100).rounded() / 100, high: (i.high * 100).rounded() / 100))
            return e
        }
        FoodSpread.saved = marks
        return made
    }
    static func remove(_ made: [FoodEntry], ctx: ModelContext) {
        made.filter { !$0.isDeleted && $0.modelContext != nil }.forEach { NutritionLog.delete($0, ctx: ctx) }
        try? ctx.save()
    }
    /// One portion from the fridge, now.
    static func eat(_ l: Leftover, ctx: ModelContext) {
        let before = Fridge.all
        let made = log(l.items.map { ($0, l.low, l.high) }, meal: FoodEntry.mealNow(), at: Date(), ctx: ctx)
        Fridge.all = Fridge.taking(l.id, from: before)
        Haptics.success()
        UndoCenter.shared.offer("Logged \(l.name)") { remove(made, ctx: ctx); Fridge.all = before }
    }
}

enum MealShare {
    static let options: [Double] = [1, 0.5, 1.0 / 3, 0.25, 1.0 / 6, 0.125]
    static func label(_ x: Double) -> String {
        switch x { case 1: "All of it"; case 0.5: "½"; case 0.25: "¼"; case 0.125: "⅛"; case 1.0 / 3: "⅓"; case 1.0 / 6: "⅙"; default: x.formatted(.percent.precision(.fractionLength(0))) }
    }
}

// MARK: - The card on screen

struct MealConfirmSheet: View {
    var source: ConfirmSource?
    /// Part of a whole day: Done goes back to the day instead of logging.
    var inDay = false
    @State private var card: MealCard
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var today: [FoodEntry]
    @State private var missed = ""
    @State private var change = ""
    @State private var weighing: MealCard.Row?
    @State private var grams = ""
    @State private var adding = false

    init(source: ConfirmSource) { self.init(card: MealCard(), source: source, inDay: false) }
    init(card: MealCard, source: ConfirmSource? = nil, inDay: Bool = true) {
        self.source = source
        self.inDay = inDay
        _card = State(initialValue: card)
        let start = Calendar.current.startOfDay(for: Date())
        _today = Query(filter: #Predicate<FoodEntry> { $0.date >= start })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if card.working {
                        HStack(spacing: 10) { ProgressView(); Text(card.looking.isEmpty ? "Working out what's on the plate…" : "Working out \(card.looking.joined(separator: ", "))…").foregroundStyle(DS.Palette.inkSoft).lineLimit(3) }
                            .padding(.vertical, 30).frame(maxWidth: .infinity)
                    } else {
                        head
                        if !card.rows.isEmpty { answerBox }
                        if card.failed {
                            Text("No food found for that. Add the foods one at a time below, or use Quick add if you know the calories.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                        }
                        ForEach(card.unknown, id: \.self) { w in notFound(w) }
                        VStack(spacing: 0) { ForEach($card.rows) { $r in rowView($r) } }
                        ForEach(card.extras.indices, id: \.self) { i in extraRow(card.extras[i]) }
                        if showOil { oilCard }
                        addMissed
                        if !card.rows.isEmpty { changeInWords }
                        if !card.note.isEmpty { Text(card.note).font(.caption).foregroundStyle(DS.Palette.warmth) }
                        if !card.rows.isEmpty { shareCard }
                        whenRow
                        totals
                    }
                }
                .padding(18)
                .frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
            .background(DS.Palette.canvas)
            .navigationTitle("Log a meal").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if inDay {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Log it") { log() }.disabled(!card.canLog) }
                }
            }
        }
        .interactiveDismissDisabled(!inDay && !card.rows.isEmpty)          // a stray swipe doesn't lose the meal; Cancel does
        .task { if let source, card.working, card.rows.isEmpty { await card.load(source, ctx: ctx) } }
        .alert("How many grams?", isPresented: Binding(get: { weighing != nil }, set: { if !$0 { weighing = nil } })) {
            TextField("Grams", text: $grams).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) { }
            Button("Use it") { weigh() }
        } message: { Text(weighing.map { "\($0.name): Keel guessed \(Int(($0.grams ?? 0).rounded())) g." } ?? "") }
    }

    // MARK: Top

    private var head: some View {
        VStack(alignment: .leading, spacing: 4) {
            let how = switch source { case .photo: "FROM YOUR PHOTO"; case .food: "FROM THE FOOD DATABASE"; default: "FROM WHAT YOU SAID" }
            Text(card.cuisine.isEmpty ? how : how + " · " + card.cuisine.uppercased()).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
            Text(card.title.isEmpty ? "Your meal" : card.title).font(.system(.title2, design: .serif).weight(.semibold)).foregroundStyle(DS.Palette.ink)
        }
    }

    /// The likely calories, and the one question that would narrow them.
    private var answerBox: some View {
        let r = card.range
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(r.label).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    .foregroundStyle(DS.Palette.ink)
                Text("calories").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                Spacer()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("meal.range")
            RangeBar(range: r)
            if let q = card.question {
                VStack(alignment: .leading, spacing: 8) {
                    Text(q.text).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink).accessibilityIdentifier("meal.question")
                    FlowLayout(spacing: 6) {
                        ForEach(q.options.indices, id: \.self) { i in
                            Button { withAnimation(DS.spring) { card.answer(q, i) }; Haptics.tap() } label: { MealChip(q.options[i].label) }.buttonStyle(.plain)
                        }
                    }
                    Text("This is the answer that would narrow it most. Skip it if you like.").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            } else {
                Label("That's as close as it needs to be.", systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(DS.Palette.calm)
            }
            if !card.answers.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(card.answers) { a in
                        Button { withAnimation(DS.spring) { card.takeBack(a) }; Haptics.tap() } label: {
                            HStack(spacing: 4) {
                                Text("\(short(a.question)): \(a.question.options[a.option].label)\(a.usual ? ", as usual" : "")")
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            }
                            .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .overlay(Capsule().strokeBorder(DS.Palette.ink.opacity(0.18), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain).accessibilityHint("Takes this answer back")
                    }
                }
            }
        }
        .padding(14)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func short(_ q: MealQuestion) -> String {
        switch q.kind { case .fat: "Oil"; case .dressing: "Dressing"; case .spread: "Spread"; case .sweet: "Sugar"; case .diet: "Kind"; case .fried: "Fried"; case .size: q.foodName }
    }

    // MARK: Foods

    private func rowView(_ r: Binding<MealCard.Row>) -> some View {
        let v = r.wrappedValue
        let f = card.facts(v)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Button { r.wrappedValue.include.toggle(); Haptics.tap() } label: {
                    Image(systemName: v.include ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(v.include ? DS.Palette.ink : DS.Palette.inkSoft)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(v.include ? "Leave out \(v.name)" : "Include \(v.name)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(v.name).font(.body.weight(.medium)).foregroundStyle(DS.Palette.ink)
                    if !v.ingredients.isEmpty { Text(v.ingredients).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2) }
                    Text("\(card.portion(v)) · \(Int(f.calories ?? 0)) kcal · \(Int(f.protein ?? 0)) P".uppercased()).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
            }
            FlowLayout(spacing: 6) {
                ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { x in
                    Button { size(r, x) } label: {
                        MealChip(x == 0.5 ? "½" : x == 1.5 ? "1½" : x == 2 ? "2×" : "As \(card.fromPhoto ? "shown" : "said")", on: v.factor == x && !v.weighed)
                    }
                    .buttonStyle(.plain)
                }
                if let g = v.grams, g > 0 {
                    Button { grams = "\(Int((g * v.factor).rounded()))"; weighing = v } label: { MealChip(v.weighed ? "\(Int((g * v.factor).rounded())) g" : "Grams", on: v.weighed) }
                        .buttonStyle(.plain).accessibilityLabel("Set the grams of \(v.name)")
                }
            }
            .padding(.leading, 34)
        }
        .padding(.vertical, 10)
        .opacity(v.include ? 1 : 0.45)
        .overlay(alignment: .bottom) { Rectangle().fill(DS.Palette.ink.opacity(0.12)).frame(height: 0.6) }
    }

    private func size(_ r: Binding<MealCard.Row>, _ x: Double) {
        withAnimation(DS.spring) {
            card.answers.removeAll { $0.question.kind == .size && $0.question.food == r.wrappedValue.id }
            r.wrappedValue.factor = x; r.wrappedValue.sized = true; r.wrappedValue.weighed = false
        }
        Haptics.tap()
    }
    private func weigh() {
        guard let w = weighing, let g = w.grams, g > 0, let typed = Double(grams.replacingOccurrences(of: ",", with: ".")), typed > 0, typed < 5000,
              let i = card.rows.firstIndex(where: { $0.id == w.id }) else { return }
        card.answers.removeAll { $0.question.kind == .size && $0.question.food == w.id }
        card.rows[i].factor = typed / g; card.rows[i].sized = true; card.rows[i].weighed = true
        Haptics.success()
    }

    private func extraRow(_ e: (name: String, facts: NutritionFacts)) -> some View {
        HStack {
            Image(systemName: "drop.fill").foregroundStyle(DS.Palette.inkSoft).frame(width: 24)
            Text(e.name).font(.subheadline).foregroundStyle(DS.Palette.ink)
            Spacer()
            Text("\(e.facts.servingLabel) · \(Int(e.facts.calories ?? 0)) kcal".uppercased()).font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    private func notFound(_ w: String) -> some View {
        HStack {
            Label("Couldn't find “\(w)”", systemImage: "questionmark.circle").font(.subheadline).foregroundStyle(DS.Palette.ink)
            Spacer()
            Button("Reword it") { missed = w; card.unknown.removeAll { $0 == w } }.font(.subheadline.weight(.medium))
            Button { card.unknown.removeAll { $0 == w } } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain).accessibilityLabel("Leave out \(w)")
        }
        .padding(12).background(DS.Palette.warmth.opacity(0.12), in: .rect(cornerRadius: 12))
    }

    /// Only for food someone would cook in fat, and not while the question above is asking the same thing.
    private var showOil: Bool {
        card.question?.kind != .fat && (card.oil > 0 || card.guesses.contains { $0.source != .label && MealHonest.cookedInFat($0.name) })
    }
    private var oilCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(card.fromPhoto ? "More oil or butter than usual? A normal amount is already counted." : "Cooked with oil or butter?", systemImage: "drop.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(DS.Palette.ink)
            FlowLayout(spacing: 6) {
                ForEach(MealCard.oils.indices, id: \.self) { i in
                    Button { withAnimation(DS.spring) { card.setOil(i) }; Haptics.tap() } label: { MealChip(MealCard.oils[i].label, on: card.oil == i) }.buttonStyle(.plain)
                }
            }
        }
    }

    private var addMissed: some View {
        HStack {
            Image(systemName: "plus.circle").foregroundStyle(DS.Palette.inkSoft)
            TextField("Add something it missed, e.g. ranch", text: $missed).onSubmit { addNow() }
            if adding { ProgressView().controlSize(.small) }
            else if !missed.isEmpty { Button("Add") { addNow() }.fontWeight(.medium) }
        }
        .font(.subheadline)
    }
    private func addNow() {
        let t = missed; missed = ""; adding = true
        Task { await card.add(t, ctx: ctx); adding = false; Haptics.tap() }
    }

    private var changeInWords: some View {
        HStack {
            Image(systemName: "text.bubble").foregroundStyle(DS.Palette.inkSoft)
            TextField("Change it in words: “no cheese”, “large fries”", text: $change).onSubmit {
                let t = change.trimmingCharacters(in: .whitespaces); change = ""
                if !t.isEmpty { Task { await card.revise(t) } }
            }
        }
        .font(.subheadline)
    }

    // MARK: Shared, and when

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if card.batch {
                Label("These numbers are for one bowl, not the whole pot.", systemImage: "info.circle").font(.subheadline).foregroundStyle(DS.Palette.ink)
            } else {
                Label("How much of this did you eat?", systemImage: "person.2.fill").font(.subheadline.weight(.medium)).foregroundStyle(DS.Palette.ink)
                FlowLayout(spacing: 6) {
                    ForEach(MealShare.options, id: \.self) { x in
                        Button { withAnimation(DS.spring) { card.share = x }; Haptics.tap() } label: { MealChip(MealShare.label(x), on: card.share == x) }.buttonStyle(.plain)
                    }
                }
            }
            Stepper(value: $card.leftovers, in: 0...12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.leftovers == 0 ? "Any leftovers?" : "Keep \(card.leftovers) more portion\(card.leftovers == 1 ? "" : "s") like yours").font(.subheadline)
                    if card.leftovers > 0 { Text("They wait on the Food page, one tap to log.").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
            }
            .accessibilityIdentifier("meal.leftovers")
        }
    }

    private var whenRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            DatePicker("Eaten", selection: Binding(get: { card.when }, set: { d in
                card.when = d
                card.meal = DayTalk.meal(at: Calendar.current.component(.hour, from: d))
            }), in: ...Date().addingTimeInterval(60)).font(.subheadline.weight(.medium))
            MealChips(meal: $card.meal)
        }
    }

    private var totals: some View {
        let t = card.total
        let isToday = Calendar.current.isDateInToday(card.when)
        let goal = NutritionGoals.protein(weightKg: nil)
        let before = GalleyScore.score(GalleyScore.bites(today), proteinGoal: goal)?.score
        let added = card.rows.filter(\.include).map { r -> GalleyScore.Bite in
            let f = card.facts(r).scaled(card.share)
            return GalleyScore.Bite(facts: f, verdict: DietChecker.check(name: r.name, ingredientsText: r.name, facts: f).verdict, brain: !BrainFoods.tags(for: r.name).isEmpty, date: card.when)
        }
        let after = GalleyScore.score(GalleyScore.bites(today) + added, proteinGoal: goal)?.score
        let delta = (after ?? 0) - (before ?? 0)
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(card.share < 1 ? "YOUR SHARE" : "BEST GUESS") \(Int(t.calories ?? 0)) KCAL · \(Int(t.protein ?? 0)) P · \(Int(t.carbs ?? 0)) C · \(Int(t.fat ?? 0)) F")
                .font(DS.Font.mono).foregroundStyle(DS.Palette.ink)
            if isToday, let after, !added.isEmpty {
                Text(before == nil ? "STARTS TODAY'S SCORE AT \(after)" : "\(delta >= 0 ? "+" : "")\(delta) SCORE → \(after)")
                    .font(DS.Font.mono).foregroundStyle(delta >= 0 ? DS.Palette.calm : Nautical.chartRed)
            }
        }
    }

    private func log() {
        guard card.canLog else { return }
        let undo = card.log(ctx: ctx)
        Haptics.success()
        UndoCenter.shared.offer("Logged \(card.title.isEmpty ? "your meal" : card.title)", undo: undo)
        dismiss()
    }
}

/// How wide the guess is, at a glance: the band gets shorter as you answer.
struct RangeBar: View {
    let range: KcalRange
    var body: some View {
        GeometryReader { g in
            let top = max(200, (range.best * 1.8).rounded())
            let x0 = min(1, range.low / top), x1 = min(1, range.high / top), mid = min(1, range.best / top)
            ZStack(alignment: .leading) {
                Capsule().fill(DS.Palette.ink.opacity(0.08))
                Capsule().fill(DS.Palette.accent.opacity(0.45)).frame(width: max(8, (x1 - x0) * g.size.width)).offset(x: x0 * g.size.width)
                Capsule().fill(DS.Palette.ink).frame(width: 3, height: 14).offset(x: mid * g.size.width - 1.5)
            }
            .frame(height: 8).frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

struct MealChip: View {
    let label: String
    var on = false
    init(_ label: String, on: Bool = false) { self.label = label; self.on = on }
    var body: some View {
        Text(label).font(.subheadline)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(on ? DS.Palette.ink : DS.Palette.ink.opacity(0.07), in: Capsule())
            .foregroundStyle(on ? DS.Palette.canvas : DS.Palette.ink)
            .contentShape(Capsule())
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - A whole day at once

@MainActor
final class DayDraft: Identifiable {
    let id = UUID()
    let pieces: [DayTalk.Piece]
    let cards: [MealCard]
    init(pieces: [DayTalk.Piece]) {
        self.pieces = pieces
        cards = pieces.map { p in let c = MealCard(); c.meal = p.meal; c.when = p.date; c.title = p.text; return c }
    }
}

struct MealDaySheet: View {
    let draft: DayDraft
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var off: Set<UUID> = []
    @State private var opened: MealCard?

    private var chosen: [MealCard] { draft.cards.filter { !off.contains($0.id) && $0.canLog } }
    private var working: Bool { draft.cards.contains { $0.working } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    let r = KcalRange.sum(chosen.map(\.range))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(draft.cards.count) meals").font(.system(.title2, design: .serif).weight(.semibold)).foregroundStyle(DS.Palette.ink)
                        Text(working ? "Working them out…" : "\(r.label) calories together. Tap a meal to check it.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                    }
                    ForEach(draft.cards) { c in card(c) }
                }
                .padding(18).frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
            .background(DS.Palette.canvas)
            .navigationTitle("Your day").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(working || chosen.count == draft.cards.count ? "Log all" : "Log \(chosen.count)") { log() }.disabled(working || chosen.isEmpty) }
            }
        }
        .interactiveDismissDisabled()
        .task {
            // One after another: the model on the phone answers one question at a time.
            for (c, p) in zip(draft.cards, draft.pieces) where c.working { await c.load(.piece(p), ctx: ctx) }
        }
        .sheet(item: $opened) { MealConfirmSheet(card: $0) }
    }

    private func card(_ c: MealCard) -> some View {
        let on = !off.contains(c.id)
        return HStack(alignment: .top, spacing: 10) {
            Button { if on { off.insert(c.id) } else { off.remove(c.id) }; Haptics.tap() } label: {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? DS.Palette.ink : DS.Palette.inkSoft)
            }
            .buttonStyle(.plain).accessibilityLabel(on ? "Leave out \(c.meal)" : "Include \(c.meal)")
            Button { opened = c } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(c.meal.capitalized) · \(c.when.formatted(date: Calendar.current.isDateInToday(c.when) ? .omitted : .abbreviated, time: .shortened))")
                            .font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                        Text(c.title).font(.body.weight(.medium)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading)
                        if !c.working {
                            Text(c.rows.isEmpty ? "No food found. Tap to fix it." : "\(c.range.label) calories · \(Int(c.total.protein ?? 0)) g protein").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                            if let q = c.question { Text(q.text).font(.caption).foregroundStyle(DS.Palette.accent).multilineTextAlignment(.leading) }
                            if !c.unknown.isEmpty { Text("Couldn't find: \(c.unknown.joined(separator: ", "))").font(.caption).foregroundStyle(DS.Palette.warmth) }
                        }
                    }
                    Spacer(minLength: 6)
                    if c.working { ProgressView().controlSize(.small) } else { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(c.working)
        }
        .padding(14)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 16, style: .continuous))
        .opacity(on ? 1 : 0.5)
    }

    private func log() {
        let list = chosen
        let undos = list.map { $0.log(ctx: ctx) }
        Haptics.success()
        UndoCenter.shared.offer("Logged \(list.count) meal\(list.count == 1 ? "" : "s")") { undos.reversed().forEach { $0() } }
        dismiss()
    }
}

// MARK: - On the Food page

/// Leftovers waiting: tap one to log a portion.
struct FridgeRow: View {
    @Environment(\.modelContext) private var ctx
    @AppStorage(Fridge.key) private var raw = Data()          // redraws when it changes
    var body: some View {
        let _ = raw
        let all = Fridge.all
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Leftovers").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(all) { l in
                            let note = Fridge.note(l)
                            Button { MealLogger.eat(l, ctx: ctx) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l.name).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                                    Text("\(l.portions) left · \(l.kcal) kcal each").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                                    Text(note.text).font(.caption2.weight(.medium)).foregroundStyle(note.late ? DS.Palette.warmth : DS.Palette.calm)
                                }
                                .frame(maxWidth: 220, alignment: .leading)
                                .padding(10).background { PremiumSurface(tint: .green, radius: 14) }
                            }
                            .buttonStyle(.plain).accessibilityHint("Logs one portion")
                            .contextMenu {
                                Button("Log a portion", systemImage: "fork.knife") { MealLogger.eat(l, ctx: ctx) }
                                Button("Someone else had one", systemImage: "person") { Fridge.all = Fridge.taking(l.id, from: Fridge.all) }
                                Button("All gone", systemImage: "trash", role: .destructive) {
                                    let before = Fridge.all
                                    Fridge.all = before.filter { $0.id != l.id }
                                    UndoCenter.shared.offer("Removed \(l.name)") { Fridge.all = before }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// "Lunch isn't logged": one line, a rough amount from your own usual, and it's done.
struct MealGapCard: View {
    /// The last week or more, newest first.
    let entries: [FoodEntry]
    @Environment(\.modelContext) private var ctx
    @State private var text = ""
    @State private var confirming: ConfirmSource?
    @State private var tick = 0

    private var gap: MealGap.Gap? {
        _ = tick
        guard !entries.isEmpty else { return nil }                    // someone who doesn't log food isn't nagged
        let day = Calendar.current.startOfDay(for: Date())
        let events = CalendarService.shared.events(from: day, to: day.addingTimeInterval(86_400))
            .map { MealGap.Seen(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay) }
        return MealGap.find(eaten: entries.map { ($0.meal, $0.date) }, events: events, skipped: MealGap.skipped)
    }

    var body: some View {
        if let g = gap {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(g.meal.capitalized) isn't logged").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    Text(g.clue.map { "Your calendar had “\($0)” at \(g.date.formatted(date: .omitted, time: .shortened)). A rough answer is fine." } ?? "A rough answer is fine.")
                        .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                FlowLayout(spacing: 6) {
                    Button { rough(g, 0.65, "light") } label: { MealChip("Light") }
                    Button { rough(g, 1, "usual") } label: { MealChip("My usual") }
                    Button { rough(g, 1.45, "big") } label: { MealChip("Big") }
                    Button { skip(g) } label: { MealChip("Didn't eat") }
                }
                .buttonStyle(.plain)
                HStack {
                    TextField("Or say what it was", text: $text).font(.subheadline).submitLabel(.done).onSubmit { say(g) }
                    if !text.isEmpty { Button("Next") { say(g) }.font(.subheadline.weight(.medium)) }
                }
            }
            .bodyCard()
            .sheet(item: $confirming) { MealConfirmSheet(source: $0).presentationDetents([.large]) }
        }
    }

    private func say(_ g: MealGap.Gap) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""
        confirming = .piece(DayTalk.Piece(text: t, meal: g.meal, date: g.date))
    }
    private func skip(_ g: MealGap.Gap) {
        let k = MealGap.skipKey(g.meal, Date())
        MealGap.skipped.insert(k); tick += 1
        Haptics.tap()
        UndoCenter.shared.offer("No \(g.meal) today") { MealGap.skipped.remove(k); tick += 1 }
    }
    private func rough(_ g: MealGap.Gap, _ x: Double, _ word: String) {
        let cal = Calendar.current
        var f = MealGap.typical(g.meal, past: entries.filter { !cal.isDateInToday($0.date) }.map { ($0.meal, cal.startOfDay(for: $0.date), $0.facts) },
                                dailyKcal: NutritionGoals.calories, protein: NutritionGoals.protein(weightKg: nil)).scaled(x)
        f.servingLabel = "rough guess"
        let made = MealLogger.log([(SavedMeal.Item(name: "\(g.meal.capitalized), \(word) (rough)", ingredients: "", facts: f, verdict: DietVerdict.unknown.rawValue), 0.65, 1.4)],
                                  meal: g.meal, at: g.date, ctx: ctx)
        Haptics.success()
        UndoCenter.shared.offer("Logged a \(word) \(g.meal)") { MealLogger.remove(made, ctx: ctx) }
    }
}
