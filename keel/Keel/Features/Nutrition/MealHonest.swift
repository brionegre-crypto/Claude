import Foundation

// MARK: - Honest numbers
//
// Photo and text food apps show one exact-looking number, and it runs low: they can't see oil, butter, dressing or how
// deep the bowl was. Keel says how sure it is instead. Every meal has a likely range, Keel asks the one question that
// would narrow it most (and none when it wouldn't matter), and it remembers how you answer, so it asks less over time.
// Plain math, no AI and no internet: the same on every device.

/// The likely calories, low to high, around a best guess.
struct KcalRange: Codable, Equatable {
    var low: Double, best: Double, high: Double
    var width: Double { high - low }

    /// "540–760", rounded so it never looks more exact than it is.
    var label: String {
        let step = width < 60 ? 5.0 : 10.0
        let a = Int((low / step).rounded() * step), b = Int((high / step).rounded() * step)
        return a >= b ? "\(Int(best.rounded()))" : "\(a.formatted())–\(b.formatted())"
    }

    /// Separate guesses don't all miss the same way, so their errors add like the sides of a triangle, not end to end.
    static func sum(_ parts: [KcalRange]) -> KcalRange {
        let best = parts.reduce(0) { $0 + $1.best }
        let down = parts.reduce(0) { $0 + pow($1.best - $1.low, 2) }.squareRoot()
        let up = parts.reduce(0) { $0 + pow($1.high - $1.best, 2) }.squareRoot()
        return KcalRange(low: max(0, best - down), best: best, high: best + up)
    }

    func scaled(_ x: Double) -> KcalRange { KcalRange(low: low * x, best: best * x, high: high * x) }
}

/// One food on the card, as the range and the questions see it.
struct MealGuess: Identifiable, Equatable {
    enum Source { case label, lab, guess }          // a package or database · USDA lab data · worked out from words or a photo
    var id: UUID
    var name: String
    var kcal: Double
    var fat: Double? = nil                          // grams: a lot of it means the dressing, mayo or oil is already counted
    var confidence: Int = 60                        // 0–100
    var source: Source = .guess
    var sized = false                               // you said how much it was
    var weighed = false                             // you typed the grams
    var together = false                            // one of several parts of a dish the model guessed at

    var range: KcalRange {
        var part: Double
        switch source {
        case .label: part = 0.05
        case .lab: part = 0.10
        case .guess: part = confidence >= 90 ? 0.12 : confidence >= 75 ? 0.18 : confidence >= 50 ? 0.28 : 0.4
        }
        if weighed { part = min(part, 0.07) } else if sized { part *= 0.6 }
        // Guesses from words and photos miss on the low side more often than the high side.
        let up = source == .guess && !weighed ? part * 1.3 : part
        return KcalRange(low: kcal * (1 - part), best: kcal, high: kcal * (1 + up))
    }
}

/// Something Keel can't see, and what each answer would change.
struct MealQuestion: Identifiable, Equatable {
    enum Kind: String { case fat, dressing, spread, sweet, diet, fried, size }
    enum Effect: Equatable {
        case none
        case oil(Int)                                              // the oil choice on the card
        case add(name: String, portion: String, kcal: Double, carbs: Double, fat: Double)
        case times(Double)                                         // this food's calories
        case size(Double)                                          // how much of it there was
    }
    struct Option: Equatable { let label: String; let effect: Effect }

    let kind: Kind
    let food: UUID?
    let foodName: String
    let text: String
    let options: [Option]
    let swing: Double                                              // calories between the likely answers
    var id: String { kind.rawValue + ":" + (food?.uuidString ?? "meal") }
    /// How the answer is remembered: this question about this food.
    var habit: String { kind.rawValue + "|" + MealHonest.key(foodName) }
}

enum MealHonest {
    /// Not worth asking below this: under 40 calories, or under 6% of the meal.
    static func worthAsking(_ swing: Double, total: Double) -> Bool { swing >= 40 && swing >= total * 0.06 }
    static let mostQuestions = 3

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter }.map(String.init).flatMap { w in w.count > 3 && w.hasSuffix("s") ? [w, String(w.dropLast())] : [w] })
    }
    /// The small model sometimes misspells a food you typed correctly: your spelling wins when only a letter differs.
    static func spelled(_ name: String, like said: String) -> String {
        let yours = said.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 }
        let out = name.split(separator: " ").map { w -> String in
            let l = w.lowercased()
            guard l.count >= 4, l.allSatisfy(\.isLetter), !yours.contains(l), let y = yours.first(where: { oneLetterOff(l, $0) }) else { return String(w) }
            return w.first?.isUppercase == true ? y.capitalized : y
        }.joined(separator: " ")
        return out.prefix(1).uppercased() + out.dropFirst()
    }
    /// One letter added, missing or changed. A plural isn't a misspelling.
    static func oneLetterOff(_ a: String, _ b: String) -> Bool {
        if a == b || a + "s" == b || b + "s" == a { return false }
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= 1 else { return false }
        var i = 0
        while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        return x.count == y.count ? Array(x[(i + 1)...]) == Array(y[(i + 1)...])
            : x.count < y.count ? Array(x[i...]) == Array(y[(i + 1)...]) : Array(x[(i + 1)...]) == Array(y[i...])
    }

    /// "Pizza, cheese" → "Cheese pizza" in a title, so a list of foods doesn't read as more foods than there are.
    static func plain(_ name: String) -> String {
        let p = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2, !p[1].contains(" ") || p[1].count < 14 else { return name }
        return p[1].prefix(1).uppercased() + p[1].dropFirst() + " " + p[0].lowercased()
    }
    /// "Coffee, black" is just "coffee" in a question.
    static func short(_ name: String) -> String { String(name.prefix { $0 != "," }).lowercased() }
    /// "Wings", "eggs" and "fries" are "were"; "salad" and "hummus" are "was".
    static func was(_ name: String) -> String {
        let last = short(name).split(separator: " ").last.map(String.init) ?? ""
        return last.count > 3 && MealRead.one(last) != last && !["dishes"].contains(last) ? "were" : "was"
    }
    private static func has(_ w: Set<String>, _ any: String) -> Bool { any.split(separator: " ").contains { w.contains(String($0)) } }

    /// The food's plain name for remembering answers: "Large Chicken Salad" and "chicken salad" are the same habit.
    static func key(_ name: String) -> String {
        let skip: Set<String> = ["a", "an", "the", "of", "with", "and", "my", "some", "large", "small", "big", "medium", "homemade", "fresh", "hot", "cup", "bowl", "plate"]
        return name.lowercased().split { !$0.isLetter }.map(String.init).filter { !skip.contains($0) }
            .map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 }.prefix(3).sorted().joined(separator: " ")
    }

    private static let cooked = "egg omelet omelette scramble scrambled chicken beef steak pork fish salmon shrimp tofu vegetable veggie broccoli potato rice pasta noodle stir fry fried saute sauteed curry hash pancake quesadilla burger mushroom asparagus spinach zucchini"
    private static let dry = "raw steamed boiled poached dry plain airfried sushi"

    /// Would anyone cook this in oil or butter? (Not yogurt, fruit or coffee.)
    static func cookedInFat(_ name: String) -> Bool {
        let w = words(name)
        return has(w, cooked) && !has(w, dry) && !has(w, "salad sandwich soup")
    }

    /// Everything worth asking about this meal, the most useful first. `said` is what you typed, so nothing you already
    /// said is asked again. `fatCounted`: the numbers already hold a normal amount of oil (photos do).
    static func questions(_ foods: [MealGuess], said: String = "", fatCounted: Bool = false, oilCounted: Bool = false, answered: Set<String> = []) -> [MealQuestion] {
        let text = words(said)
        let lower = " " + said.lowercased() + " "
        let names = words(foods.map(\.name).joined(separator: " "))
        let total = foods.reduce(0) { $0 + $1.kcal }
        var out: [MealQuestion] = []

        // Database foods already include whatever is in them.
        let loose = foods.filter { $0.source != .label }

        if let f = loose.filter({ cookedInFat($0.name) && ($0.fat ?? 0) < 18 }).max(by: { $0.kcal < $1.kcal }),
           !has(text, "oil butter ghee dry steamed boiled poached raw") {
            out.append(MealQuestion(kind: .fat, food: nil, foodName: f.name,
                                    text: fatCounted ? "More oil or butter than usual?" : "How much oil or butter was it cooked in?",
                                    options: [.init(label: fatCounted ? "No, normal" : "None", effect: .oil(0)), .init(label: fatCounted ? "1 tsp more" : "1 tsp", effect: .oil(1)),
                                              .init(label: fatCounted ? "1 tbsp more" : "1 tbsp", effect: .oil(2)), .init(label: "Lots", effect: .oil(3))],
                                    swing: fatCounted || oilCounted ? 70 : 120))
        }
        if let f = loose.first(where: { words($0.name).contains("salad") && !has(words($0.name), "fruit potato egg tuna pasta dressing") && ($0.fat ?? 0) < 9 }),
           !has(names.union(text), "dressing vinaigrette ranch caesar") {
            func d(_ l: String, _ k: Double) -> MealQuestion.Option { .init(label: l, effect: .add(name: "Salad dressing", portion: l.lowercased(), kcal: k, carbs: k * 0.02, fat: k * 0.1)) }
            out.append(MealQuestion(kind: .dressing, food: f.id, foodName: f.name, text: "Any dressing on the salad?",
                                    options: [.init(label: "None", effect: .none), d("A little", 70), d("Normal", 145), d("Creamy or lots", 260)], swing: 145))
        }
        if let f = loose.first(where: { has(words($0.name), "sandwich burger wrap sub hoagie panini bagel toast") && ($0.fat ?? 0) < 14 }),
           !has(names.union(text), "mayo mayonnaise butter aioli jam cheese avocado peanut dry") {
            let bread = has(words(f.name), "toast bagel")
            func d(_ l: String, _ k: Double) -> MealQuestion.Option {
                .init(label: l, effect: .add(name: bread ? "Butter or spread" : "Mayo or sauce", portion: l.lowercased(), kcal: k, carbs: k * 0.02, fat: k * 0.108))
            }
            out.append(MealQuestion(kind: .spread, food: f.id, foodName: f.name, text: bread ? "Butter or a spread on it?" : "Mayo or sauce on it?",
                                    options: [.init(label: "None", effect: .none), d("Thin", 45), d("Normal", 90), d("Thick", 180)], swing: 90))
        }
        if let f = loose.first(where: { has(words($0.name), "coffee latte cappuccino tea chai matcha mocha") && !has(words($0.name), "cake icecream green") }),
           // "Coffee" is matched to "Coffee, black" when looked up: only your own word settles it.
           !has(said.isEmpty ? names : text, "sugar unsweetened sweetened black syrup vanilla caramel honey sweet") {
            func d(_ l: String, _ k: Double) -> MealQuestion.Option { .init(label: l, effect: .add(name: "Sugar or syrup", portion: l.lowercased(), kcal: k, carbs: k / 4, fat: 0)) }
            out.append(MealQuestion(kind: .sweet, food: f.id, foodName: f.name, text: "Sugar or syrup in the \(short(f.name))?",
                                    options: [.init(label: "None", effect: .none), d("A little", 35), d("Sweet", 80), d("Very sweet", 140)], swing: 80))
        }
        if let f = loose.first(where: { has(words($0.name), "soda coke cola pepsi sprite") }), !has(words(f.name).union(text), "diet zero light sugarfree seltzer") {
            out.append(MealQuestion(kind: .diet, food: f.id, foodName: f.name, text: "Regular or diet \(short(f.name))?",
                                    options: [.init(label: "Regular", effect: .none), .init(label: "Diet or zero", effect: .times(0))], swing: f.kcal))
        }
        // More than half its calories from fat (wings): the frying is already in there.
        if let f = loose.first(where: { has(words($0.name), "chicken fish cod tilapia shrimp") && ($0.fat ?? 0) * 9 < $0.kcal * 0.45 }),
           !has(names.union(text), "fried grilled baked roast roasted breaded crispy nugget tender rotisserie soup salad curry steamed poached sushi stir raw") {
            out.append(MealQuestion(kind: .fried, food: f.id, foodName: f.name, text: "\(was(f.name).capitalized) the \(short(f.name)) breaded or fried?",
                                    options: [.init(label: "No", effect: .none), .init(label: "Pan-fried", effect: .times(1.2)), .init(label: "Breaded & fried", effect: .times(1.6))],
                                    swing: f.kcal * 0.6))
        }
        // How much there was: only for the food where it matters most.
        if let f = loose.filter({ !$0.sized && !$0.weighed }).max(by: { $0.range.width < $1.range.width }) {
            out.append(MealQuestion(kind: .size, food: f.id, foodName: f.name, text: was(f.name) == "were" ? "How big was the helping of \(short(f.name))?" : "How big was the \(short(f.name))?",
                                    options: [.init(label: "Small", effect: .size(0.7)), .init(label: "About that", effect: .size(1)),
                                              .init(label: "Big", effect: .size(1.4)), .init(label: "Huge", effect: .size(1.9))],
                                    swing: f.range.width))
        }
        if lower.contains(" no oil ") || lower.contains(" no butter ") { out.removeAll { $0.kind == .fat } }
        return out.filter { !answered.contains($0.id) && worthAsking($0.swing, total: total) }.sorted { $0.swing > $1.swing }
    }

    /// The meal's range: every food's own, plus what's still unanswered (which can only add).
    static func range(_ foods: [MealGuess], extras: Double = 0, open: [MealQuestion] = []) -> KcalRange {
        // A dish that was guessed at is over or under as a whole, so its parts' errors add up fully.
        let dish = foods.filter { $0.together && !$0.sized && !$0.weighed }.map(\.range), rest = foods.filter { !$0.together || $0.sized || $0.weighed }.map(\.range)
        let whole = dish.isEmpty ? [] : [KcalRange(low: dish.reduce(0) { $0 + $1.low }, best: dish.reduce(0) { $0 + $1.best }, high: dish.reduce(0) { $0 + $1.high })]
        var r = KcalRange.sum(rest + whole + (extras > 0 ? [KcalRange(low: extras * 0.8, best: extras, high: extras * 1.25)] : []))
        let hidden = open.filter { [.fat, .dressing, .spread, .sweet, .fried].contains($0.kind) }.map(\.swing)
        if !hidden.isEmpty {
            let up = hidden.reduce(pow(r.high - r.best, 2)) { $0 + $1 * $1 }.squareRoot()
            r.high = r.best + up
        }
        if open.contains(where: { $0.kind == .diet }) { r.low = max(0, r.low - open.filter { $0.kind == .diet }.reduce(0) { $0 + $1.swing }) }
        return r
    }
}

// MARK: - What you usually say

/// Your last answers to each question about each food. Two the same in a row and Keel stops asking and uses it.
enum MealHabits {
    static let key = "food.habits"
    typealias Book = [String: [Int]]

    static func adding(_ answer: Int, to habit: String, in book: Book) -> Book {
        var b = book
        b[habit] = Array(((b[habit] ?? []) + [answer]).suffix(4))
        return b
    }
    static func usual(_ habit: String, in book: Book) -> Int? {
        guard let a = book[habit], a.count >= 2, a[a.count - 1] == a[a.count - 2] else { return nil }
        return a.last
    }
    static var saved: Book {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Book.self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
}

// MARK: - How sure each logged food was

/// Kept beside the food log on this device, so today can show a range too. The newest 80.
enum FoodSpread {
    static let key = "food.spread"
    struct Mark: Codable { var id: UUID; var low: Double; var high: Double }

    static var saved: [Mark] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(Array(newValue.suffix(80))), forKey: key) }
    }

    /// The day, from each food's calories. A food without a mark (scanned, or logged on another device) is taken as fairly sure.
    static func day(_ foods: [(id: UUID, kcal: Double, scanned: Bool)], marks: [Mark]) -> KcalRange {
        let by = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        return KcalRange.sum(foods.map { f in
            if let m = by[f.id] { return KcalRange(low: f.kcal * m.low, best: f.kcal, high: f.kcal * m.high) }
            let p = f.scanned ? 0.05 : 0.15
            return KcalRange(low: f.kcal * (1 - p), best: f.kcal, high: f.kcal * (1 + p))
        })
    }
}

// MARK: - A whole day in one go

/// "Eggs and coffee at 8, chicken salad for lunch, then pizza around 7pm": three meals, each at its own time.
enum DayTalk {
    struct Piece: Equatable, Identifiable {
        var id = UUID()
        var text: String
        var meal: String                 // breakfast | lunch | dinner | snack
        var date: Date
        static func == (a: Piece, b: Piece) -> Bool { a.text == b.text && a.meal == b.meal && a.date == b.date }
    }

    private struct Cue { var range: Range<String.Index>; var meal: String?; var hour: Int?; var minute = 0; var half: String?; var day = 0; var wholeDay = false }
    private struct Open { var text: String; var meal: String?; var hour: Int?; var minute = 0; var half: String?; var day = 0 }

    /// The meals and times in what you said, in order. Empty when you named neither (then it's simply now).
    static func read(_ raw: String, now: Date = Date(), calendar cal: Calendar = .current) -> [Piece] {
        let text = raw.replacingOccurrences(of: "\n", with: ", ")
        let cues = find(text)
        guard !cues.isEmpty else { return [] }
        var done: [Open] = []
        var open: Open?                       // a meal named before its food: "for lunch, a salad"
        var pos = text.startIndex
        var lastEnd: String.Index?            // where the cue before this one ended

        func put(_ c: Cue, on o: inout Open) {
            if let m = c.meal { o.meal = m }
            if let h = c.hour { o.hour = h; o.minute = c.minute; o.half = c.half }
            if c.day != 0 { o.day = c.day }
        }
        for c in cues {
            let between = String(text[pos..<c.range.lowerBound])
            let food = clean(between)
            if food.isEmpty {
                // Two cues side by side ("for breakfast at 8") are the same meal, unless something separates them.
                if lastEnd != nil, open != nil { put(c, on: &open!) }
                else if lastEnd != nil, open == nil, !done.isEmpty, !separated(between) { put(c, on: &done[done.count - 1]) }
                else { var o = Open(text: ""); put(c, on: &o); open = o }
            } else if endsWithBreak(between) {
                // The cue starts a new meal; what came before belongs to the one that was open.
                if var o = open { o.text = join(o.text, food); done.append(o) }
                else if done.isEmpty { done.append(Open(text: food)) }
                else { done[done.count - 1].text = join(done[done.count - 1].text, food) }
                var o = Open(text: ""); put(c, on: &o); open = o
            } else if var o = open {
                let (first, last) = splitLast(between)
                // "For lunch a salad, coffee at 1" is one meal; "breakfast: eggs, pizza at 7pm" is two.
                if let last, !(c.meal == nil && o.hour == nil && fits(o.meal, c)) {
                    o.text = join(o.text, clean(first)); if !o.text.isEmpty { done.append(o) }
                    var n = Open(text: clean(last)); put(c, on: &n); done.append(n)
                } else { o.text = join(o.text, food); put(c, on: &o); done.append(o) }
                open = nil
            } else {
                var o = Open(text: food); put(c, on: &o); done.append(o)
            }
            pos = c.range.upperBound
            lastEnd = c.range.upperBound
        }
        let rest = clean(String(text[pos...]))
        if var o = open { o.text = join(o.text, rest); if !o.text.isEmpty { done.append(o) } }
        else if !rest.isEmpty, !done.isEmpty { done[done.count - 1].text = join(done[done.count - 1].text, rest) }

        // "Yesterday I had…" is about everything after it; "last night" is only that meal.
        let yesterday = cues.contains(where: \.wholeDay) ? -1 : 0
        var last: Date?
        return done.filter { !$0.text.isEmpty }.map { o in
            let day = o.day != 0 ? o.day : yesterday
            let (date, meal) = settle(o, day: day, after: last, now: now, cal: cal)
            last = date
            return Piece(text: o.text, meal: meal, date: date)
        }
    }

    /// Could this meal have been at that time?
    private static func fits(_ meal: String?, _ c: Cue) -> Bool {
        guard let h = c.hour else { return true }
        switch meal {
        case "breakfast": return c.half != "pm" && (4...11).contains(h)
        case "lunch": return c.half != "am" ? [11, 12, 1, 2, 3, 13, 14, 15].contains(h) : h == 11
        case "dinner": return c.half != "am" && ((4...10).contains(h) || (16...22).contains(h))
        default: return true
        }
    }

    // MARK: Finding the cues

    private static let meals: [String: String] = ["breakfast": "breakfast", "brunch": "lunch", "lunch": "lunch", "dinner": "dinner", "supper": "dinner", "snack": "snack", "dessert": "snack"]

    /// Built once: the box reads what you type as you go.
    private static let built = NSCache<NSString, NSRegularExpression>()
    private static func regex(_ p: String) -> NSRegularExpression? {
        if let r = built.object(forKey: p as NSString) { return r }
        guard let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return nil }
        built.setObject(r, forKey: p as NSString)
        return r
    }

    private static func find(_ text: String) -> [Cue] {
        var out: [Cue] = []
        func each(_ pattern: String, _ make: (NSTextCheckingResult, (Int) -> String?) -> Cue?) {
            guard let re = regex(pattern) else { return }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let g: (Int) -> String? = { i in Range(m.range(at: i), in: text).map { String(text[$0]).lowercased() } }
                guard let c = make(m, g), !out.contains(where: { $0.range.overlaps(c.range) }) else { continue }
                out.append(c)
            }
        }
        func r(_ m: NSTextCheckingResult) -> Range<String.Index> { Range(m.range, in: text)! }
        let names = "breakfast|brunch|lunch|dinner|supper|snack|dessert"
        // "for lunch", "as a snack", "at dinner", but not "breakfast burrito" or "lunch meat".
        each("\\b(?:for|as|at)\\s+(?:my\\s+|a\\s+|an\\s+)?(\(names))\\b(?:\\s+(?:i\\s+(?:had|ate)|was|were|:))?(?!\\s+(?:burrito|sausage|sandwich|taco|bar|meat|roll|special|plate|bowl))") { m, g in
            Cue(range: r(m), meal: g(1).flatMap { meals[$0] })
        }
        each("\\b(?:my\\s+)?(\(names))\\s*(?::|=|was\\b|were\\b|i\\s+had\\b|i\\s+ate\\b)") { m, g in Cue(range: r(m), meal: g(1).flatMap { meals[$0] }) }
        each("\\b(\(names))\\b(?=\\s+(?:at|around)\\s+\\d)") { m, g in Cue(range: r(m), meal: g(1).flatMap { meals[$0] }) }
        each("\\b(this morning|this afternoon|this evening|tonight|last night|yesterday)\\b") { m, g in
            switch g(1) ?? "" {
            case "this morning": Cue(range: r(m), meal: "breakfast")
            case "this afternoon": Cue(range: r(m), meal: "snack")
            case "this evening", "tonight": Cue(range: r(m), meal: "dinner")
            case "last night": Cue(range: r(m), meal: "dinner", day: -1)
            default: Cue(range: r(m), day: -1, wholeDay: true)
            }
        }
        each("\\b(at|around)\\s+(noon|midday|(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm|a\\.m\\.?|p\\.m\\.?)?(?![\\d%]))(?!\\s*(?:g|grams?|oz|kcal|cal|calories|cups?|slices?|pieces?|bites?)\\b)") { m, g in
            if g(3) == nil { return Cue(range: r(m), hour: 12, half: "pm") }
            guard let h = g(3).flatMap(Int.init), (0...23).contains(h) else { return nil }
            // "Around 2 eggs" is an amount, not a time.
            if g(1) == "around", g(4) == nil, g(5) == nil {
                let next = text[r(m).upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
                guard next.isEmpty || ",;.".contains(next.first!) || ["and ", "then ", "for ", "i "].contains(where: next.hasPrefix) else { return nil }
            }
            return Cue(range: r(m), hour: h, minute: min(59, g(4).flatMap(Int.init) ?? 0), half: g(5).map { $0.hasPrefix("a") ? "am" : "pm" })
        }
        // "8am: oatmeal", with no "at".
        each("\\b(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm)\\b:?") { m, g in
            guard let h = g(1).flatMap(Int.init), (1...12).contains(h) else { return nil }
            return Cue(range: r(m), hour: h, minute: min(59, g(2).flatMap(Int.init) ?? 0), half: g(3))
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    // MARK: Words between the cues

    private static let edges = CharacterSet(charactersIn: " ,;.:-–—\t")

    /// The food in a stretch of text, without "I had", "and then" and stray commas around it.
    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: edges)
        var changed = true
        while changed {
            changed = false
            for w in ["and then", "and", "then", "i had", "i ate", "i've had", "had", "ate", "also", "later", "plus", "was", "were"] {
                let l = t.lowercased()
                if l == w { return "" }
                if l.hasPrefix(w + " ") || l.hasPrefix(w + ",") { t = String(t.dropFirst(w.count)).trimmingCharacters(in: edges); changed = true }
                if l.hasSuffix(" " + w) { t = String(t.dropLast(w.count)).trimmingCharacters(in: edges); changed = true }
            }
        }
        return t
    }
    private static func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : b.isEmpty ? a : a + ", " + b }
    private static func separated(_ s: String) -> Bool { s.contains { ",;.".contains($0) } || s.lowercased().contains("then") || s.lowercased().contains(" and ") }
    private static func endsWithBreak(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        return t.last.map { ",;.".contains($0) } == true || t.hasSuffix(" and") || t.hasSuffix(" then")
    }
    /// "salad, pizza" → "salad" and "pizza": the last food before a trailing "for dinner" is dinner's.
    private static func splitLast(_ s: String) -> (String, String?) {
        let l = s.lowercased()
        let cuts = [",", ";", ".", " then "].compactMap { l.range(of: $0, options: .backwards) }
        guard let c = cuts.max(by: { $0.lowerBound < $1.lowerBound }) else { return (s, nil) }
        let a = l.distance(from: l.startIndex, to: c.lowerBound), b = l.distance(from: l.startIndex, to: c.upperBound)
        return (String(s.prefix(a)), String(s.dropFirst(b)))
    }

    // MARK: The clock

    private static func settle(_ o: Open, day: Int, after last: Date?, now: Date, cal: Calendar) -> (Date, String) {
        let base = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: now)) ?? now
        func at(_ h: Int, _ m: Int) -> Date { cal.date(bySettingHour: min(23, h), minute: m, second: 0, of: base) ?? base }
        if var h = o.hour {
            if o.half == "pm", h < 12 { h += 12 } else if o.half == "am", h == 12 { h = 0 } else if o.half == nil, h <= 12 {
                // No am or pm: the meal says, or the usual hour for it, moved to the evening if an earlier meal was already later.
                switch o.meal {
                case "breakfast": break
                case "dinner": if h < 12 { h += 12 }
                case "lunch": if h < 10 { h += 12 }
                default:
                    if h < 6 { h += 12 } else if h < 12, let last, at(h, o.minute) <= last { h += 12 }
                }
            }
            let d = min(at(h, o.minute), now)
            return (d, o.meal ?? meal(at: h))
        }
        let m = o.meal ?? meal(at: cal.component(.hour, from: now))
        // Named the meal you'd be eating now: it's now.
        if day == 0, o.meal == nil || m == meal(at: cal.component(.hour, from: now)) { return (now, m) }
        let usual: Date = switch m { case "breakfast": at(8, 0); case "lunch": at(12, 30); case "dinner": at(18, 30); default: at(15, 30) }
        return (min(usual, now), m)
    }

    /// The same hours the rest of Food uses.
    static func meal(at h: Int) -> String { h < 11 ? "breakfast" : h < 15 ? "lunch" : h < 17 ? "snack" : h < 21 ? "dinner" : "snack" }
}

// MARK: - Leftovers

/// What's left of a dish you made or shared: already worked out, so the next bowl is one tap.
struct Leftover: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [SavedMeal.Item]              // one portion
    var low = 0.85, high = 1.2               // how sure the numbers were
    var portions: Int
    var made: Date

    var kcal: Int { Int(items.reduce(0) { $0 + ($1.facts.calories ?? 0) }.rounded()) }
}

enum Fridge {
    static let key = "food.leftovers"
    static var all: [Leftover] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Leftover].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// "A big pot of chili" is one bowl of it to log, and a pot of leftovers. (Asked about the pot, a model answers with a
    /// plate anyway, and a quarter of that would be far too little.) Nil when no pot, pan or batch was mentioned.
    static func bowl(from said: String) -> String? {
        let pattern = "\\b(?:(?:a|an|the|one|my|our)\\s+)?(?:(?:big|large|huge|whole|full)\\s+)*(?:pot|crockpot|crock pot|slow cooker|batch|tray|pan|casserole dish)\\s+of\\s+"
        guard let r = said.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return said.replacingCharacters(in: r, with: "a bowl of ")
    }

    static func age(_ l: Leftover, now: Date = Date(), cal: Calendar = .current) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: l.made), to: cal.startOfDay(for: now)).day ?? 0
    }
    /// USDA: cooked leftovers keep 3 to 4 days in the fridge.
    static func note(_ l: Leftover, now: Date = Date(), cal: Calendar = .current) -> (text: String, late: Bool) {
        switch age(l, now: now, cal: cal) {
        case ..<1: ("made today", false)
        case 1: ("from yesterday", false)
        case 2: ("2 days old", false)
        case 3: ("eat by tomorrow", true)
        case 4: ("last day", true)
        default: ("past 4 days", true)
        }
    }

    static func taking(_ id: UUID, from list: [Leftover]) -> [Leftover] {
        list.compactMap { l in
            guard l.id == id else { return l }
            var n = l; n.portions -= 1
            return n.portions > 0 ? n : nil
        }
    }
}

// MARK: - The meal that didn't get logged

/// Lunch came and went with nothing logged. Keel says so once, with what your calendar remembers about it.
enum MealGap {
    struct Gap: Equatable { var meal: String; var date: Date; var clue: String? }
    struct Seen { var title: String; var start: Date; var end: Date; var allDay = false }

    private static let windows: [(meal: String, from: Int, to: Int, ask: Double, usual: Double)] =
        [("breakfast", 5, 11, 11, 8), ("lunch", 11, 16, 15, 12.5), ("dinner", 17, 23, 21, 18.5)]

    /// The latest main meal of today that has passed with nothing eaten in its hours.
    static func find(eaten: [(meal: String, date: Date)], events: [Seen], skipped: Set<String>, now: Date = Date(), cal: Calendar = .current) -> Gap? {
        let start = cal.startOfDay(for: now)
        let hour = Double(cal.component(.hour, from: now)) + Double(cal.component(.minute, from: now)) / 60
        for w in windows.reversed() where hour >= w.ask {
            let a = start.addingTimeInterval(Double(w.from) * 3600), b = start.addingTimeInterval(Double(w.to) * 3600)
            if skipped.contains(skipKey(w.meal, now, cal)) { continue }
            if eaten.contains(where: { cal.isDate($0.date, inSameDayAs: now) && ($0.meal == w.meal || ($0.date >= a && $0.date < b && $0.meal != "snack")) }) { continue }
            let food = events.filter { !$0.allDay && $0.start < b && $0.end > a && isFood($0.title, w.meal) }.min { $0.start < $1.start }
            let usual = start.addingTimeInterval(w.usual * 3600)
            return Gap(meal: w.meal, date: min(food?.start ?? usual, now), clue: food?.title)
        }
        return nil
    }

    static func isFood(_ title: String, _ meal: String) -> Bool {
        let w = MealHonest.words(title)
        let any = ["restaurant", "cafe", "café", "bistro", "grill", "diner", "pizza", "bbq", "cookout", "potluck", "sushi", "tacos", "brunch", "eat", "food"]
        return w.contains(meal) || (meal == "dinner" && w.contains("supper")) || any.contains { w.contains($0) }
    }

    static func skipKey(_ meal: String, _ d: Date, _ cal: Calendar = .current) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)-\(meal)"
    }
    static let key = "food.skipped"
    static var skipped: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        set { UserDefaults.standard.set(Array(newValue.sorted().suffix(30)), forKey: key) }
    }

    /// A rough log from your own meals: the middle of what you usually eat then, or a share of your day's target.
    static func typical(_ meal: String, past: [(meal: String, day: Date, facts: NutritionFacts)], dailyKcal: Double, protein: Double) -> NutritionFacts {
        let days = Dictionary(grouping: past.filter { $0.meal == meal }, by: \.day).values
            .map { $0.reduce(NutritionFacts()) { $0 + $1.facts } }.filter { ($0.calories ?? 0) > 0 }.sorted { ($0.calories ?? 0) < ($1.calories ?? 0) }
        if days.count >= 3 { return days[days.count / 2] }
        let part = meal == "breakfast" ? 0.25 : meal == "lunch" ? 0.32 : 0.35
        var f = NutritionFacts()
        f.calories = (dailyKcal * part).rounded(); f.protein = (protein * part).rounded()
        f.fat = (dailyKcal * part * 0.33 / 9).rounded()
        f.carbs = max(0, ((f.calories ?? 0) - (f.protein ?? 0) * 4 - (f.fat ?? 0) * 9) / 4).rounded()
        return f
    }
}
