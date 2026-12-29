import XCTest
import SwiftData
@testable import Keel

/// Log a meal: the honest range, the one question, your usual answers, a whole day in a sentence, leftovers, missed meals.
@MainActor
final class MealHonestTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    private func day(_ h: Int, _ m: Int = 0, _ d: Int = 15) -> Date { cal.date(from: DateComponents(year: 2026, month: 9, day: d, hour: h, minute: m))! }
    private func food(_ n: String, _ k: Double, _ c: Int = 60, _ s: MealGuess.Source = .guess, sized: Bool = false) -> MealGuess {
        MealGuess(id: UUID(), name: n, kcal: k, confidence: c, source: s, sized: sized)
    }
    private func read(_ t: String, _ now: Date? = nil) -> [String] {
        DayTalk.read(t, now: now ?? day(22), calendar: cal).map { p in
            let c = cal.dateComponents([.day, .hour, .minute], from: p.date)
            return "\(p.meal)|\(c.day! == 15 ? "" : "d\(c.day!) ")\(c.hour!):\(String(format: "%02d", c.minute!))|\(p.text)"
        }
    }

    // MARK: Range

    func testRangeHoldsTheGuessAndNarrowsAsYouSayMore() {
        let g = food("Rice", 200).range, said = food("Rice", 200, sized: true).range
        XCTAssertTrue(g.low < 200 && g.high > 200)
        XCTAssertLessThan(said.width, g.width)
        XCTAssertLessThan(food("Bar", 200, 95, .label).range.width, food("Rice", 200, 95).range.width)
        XCTAssertGreaterThan(g.high - 200, 200 - g.low, "guesses run low, so there's more room above")
    }
    func testRangesAddLikeSeparateErrors() {
        let a = KcalRange(low: 70, best: 100, high: 140)
        let s = KcalRange.sum([a, a])
        XCTAssertEqual(s.best, 200)
        XCTAssertLessThan(s.width, a.width * 2)
        XCTAssertGreaterThan(s.width, a.width)
        XCTAssertEqual(KcalRange.sum([]).best, 0)
    }
    func testLabel() {
        XCTAssertEqual(KcalRange(low: 541, best: 600, high: 758).label, "540–760")
        XCTAssertEqual(KcalRange(low: 100, best: 100, high: 101).label, "100")
    }

    // MARK: Questions

    func testAsksWhatMattersMostFirst() {
        let q = MealHonest.questions([food("Chicken salad", 300)], said: "chicken salad")
        XCTAssertEqual(q, q.sorted { $0.swing > $1.swing })
        XCTAssertTrue(q.contains { $0.kind == .dressing })
        XCTAssertFalse(q.contains { $0.kind == .fat || $0.kind == .fried }, "nobody fries a salad")
    }
    func testNeverAsksWhatYouSaid() {
        XCTAssertFalse(MealHonest.questions([food("Salad", 150)], said: "salad with ranch dressing").contains { $0.kind == .dressing })
        XCTAssertFalse(MealHonest.questions([food("Eggs", 150)], said: "2 eggs cooked in butter").contains { $0.kind == .fat })
        XCTAssertFalse(MealHonest.questions([food("Coffee", 5)], said: "black coffee").contains { $0.kind == .sweet })
        XCTAssertFalse(MealHonest.questions([food("Grilled chicken", 250)], said: "grilled chicken").contains { $0.kind == .fried })
    }
    func testDressingAndOilAreNeverCountedTwice() {
        var bowl = food("Chicken salad bowl", 430, 80); bowl.fat = 23
        XCTAssertFalse(MealHonest.questions([bowl], said: "chicken salad").contains { $0.kind == .dressing }, "23 g of fat already has the dressing in it")
        XCTAssertTrue(MealHonest.questions([food("Coffee, black", 5)], said: "coffee").contains { $0.kind == .sweet }, "you never said black")
    }
    func testAsksNothingWhenItWouldNotMatter() {
        XCTAssertTrue(MealHonest.questions([food("Apple", 95, 90, .lab, sized: true)]).isEmpty)
        XCTAssertTrue(MealHonest.questions([food("Protein bar", 200, 95, .label)]).filter { $0.kind != .size }.isEmpty)
        XCTAssertFalse(MealHonest.cookedInFat("Greek yogurt")); XCTAssertFalse(MealHonest.cookedInFat("Steamed rice"))
        XCTAssertTrue(MealHonest.cookedInFat("Scrambled eggs"))
    }
    func testUnansweredOilWidensTheTop() {
        let f = [food("Stir fry chicken", 400)]
        let open = MealHonest.questions(f)
        XCTAssertGreaterThan(MealHonest.range(f, open: open).high, MealHonest.range(f).high)
    }

    // MARK: The card

    func testAnswersChangeTheMealAndCanBeTakenBack() throws {
        let c = MealCard()
        c.said = "salad"
        c.rows = [MealCard.Row(name: "Salad", portion: "1 bowl", base: NutritionFacts(calories: 100, protein: 5, carbs: 10, fat: 3), confidence: 60)]
        let before = c.range
        let q = try XCTUnwrap(c.open.first { $0.kind == .dressing })
        c.answer(q, 2)
        XCTAssertEqual(c.whole.calories ?? 0, 245, accuracy: 0.5)
        XCTAssertLessThan(c.range.high - (c.whole.calories ?? 0), before.high - 100, "less is unknown now")
        XCTAssertFalse(c.open.contains { $0.kind == .dressing })
        c.rows[0].include = false
        XCTAssertEqual(c.whole.calories ?? 0, 0, "its dressing goes with it")
        c.rows[0].include = true
        c.takeBack(c.answers[0])
        XCTAssertEqual(c.whole.calories, 100)
        c.share = 0.25
        XCTAssertEqual(c.total.calories, 25)
    }
    func testOilAndSizeAnswers() throws {
        let c = MealCard()
        c.rows = [MealCard.Row(name: "Scrambled eggs", portion: "2 eggs", base: NutritionFacts(calories: 180, protein: 12, carbs: 1, fat: 12), confidence: 60)]
        c.setOil(2)
        XCTAssertEqual(c.whole.calories, 300)
        XCTAssertFalse(c.open.contains { $0.kind == .fat })
        let q = try XCTUnwrap(c.open.first { $0.kind == .size })
        c.answer(q, 2)
        XCTAssertEqual(c.whole.calories ?? 0, 180 * 1.4 + 120, accuracy: 0.5)
    }
    func testWithoutAIEveryFoodIsFoundOrNamed() {
        let r = MealCard.lookUp("2 eggs, zzqxv and banana")
        XCTAssertEqual(r.rows.count, 2)
        XCTAssertEqual(r.unknown, ["zzqxv"])
    }

    func testKnownFoodsAreInstantAndWeightsAreWeights() throws {
        XCTAssertTrue(MealCard.lookUp("banana and coffee").exact)
        XCTAssertFalse(MealCard.lookUp("my aunt's banana surprise").exact, "extra words: ask the model")
        XCTAssertTrue(MealCard.lookUp("burger and fries").exact, "the catalog's other names count")
        XCTAssertEqual(MealRead.read("6 oz chicken").first?.grams ?? 0, 170.1, accuracy: 0.1)
        XCTAssertEqual(MealRead.read("150g of rice").first?.food?.name, "White rice")
        XCTAssertNil(MealRead.read("2 eggs").first?.grams)
        for t in ["100 g banana", "100g banana"] {
            let k = try XCTUnwrap(MealCard.lookUp(t).rows.first?.base.calories)
            XCTAssertLessThan(k, 130, t); XCTAssertGreaterThan(k, 60, t)
        }
    }

    func testCountsAreNotServings() throws {
        let two = try XCTUnwrap(MealCard.lookUp("2 scrambled eggs").rows.first), plain = try XCTUnwrap(MealCard.lookUp("scrambled eggs").rows.first)
        XCTAssertEqual(two.name, "Scrambled eggs")
        XCTAssertEqual(two.base.calories, plain.base.calories, "a serving is already 2 eggs")
        let nuggets = try XCTUnwrap(MealCard.lookUp("12 chicken nuggets").rows.first), six = try XCTUnwrap(MealCard.lookUp("chicken nuggets").rows.first)
        XCTAssertEqual(nuggets.base.calories ?? 0, (six.base.calories ?? 0) * 2, accuracy: 0.5)
        let rolls = try XCTUnwrap(MealCard.lookUp("2 sushi rolls").rows.first), roll = try XCTUnwrap(MealCard.lookUp("sushi roll").rows.first)
        XCTAssertEqual(rolls.base.calories ?? 0, (roll.base.calories ?? 0) * 2, accuracy: 0.5)
        let bananas = try XCTUnwrap(MealCard.lookUp("2 bananas").rows.first), banana = try XCTUnwrap(MealCard.lookUp("banana").rows.first)
        XCTAssertEqual(bananas.base.calories ?? 0, (banana.base.calories ?? 0) * 2, accuracy: 0.5)
        let pop = try XCTUnwrap(MealCard.lookUp("popcorn").rows.first), cups = try XCTUnwrap(MealCard.lookUp("3 cups popcorn").rows.first)
        XCTAssertEqual(cups.base.calories, pop.base.calories, "a serving is already 3 cups")
        XCTAssertEqual(MealCard.lookUp("2 slices of pizza").rows.first?.base.calories, MealCard.lookUp("pizza").rows.first?.base.calories)
    }

    /// What people really say, and the calories it should come to (within 15%, or 12 kcal). All without AI.
    func testEverydayAmounts() {
        let said: [(String, Double)] = [
            ("mac and cheese", 380), ("baked mac & cheese", 380), ("spaghetti and meatballs", 640), ("fish and chips", 840), ("a ham and cheese sandwich", 430), ("peanut butter and jelly sandwich", 380),
            ("rice and beans", 340), ("chips and salsa", 280), ("chicken and waffles", 900), ("cereal with milk", 250), ("biscuits and gravy", 720),
            ("coffee with milk", 20), ("tea with milk and sugar", 49), ("coffee with cream", 50), ("coffee with half and half", 50), ("a slice of pizza", 285), ("one slice of pepperoni pizza", 310), ("3 slices of pizza", 855),
            ("a taco", 210), ("a cookie", 75), ("a pancake", 113), ("eggs", 144), ("an egg", 72), ("two eggs and toast", 224), ("a dozen wings", 1020), ("half a dozen wings", 510), ("ten chicken nuggets", 467),
            ("1/2 cup rice", 103), ("1 1/2 cups of rice", 308), ("a cup and a half of rice", 308), ("half a cup of rice", 103), ("2 tbsp peanut butter", 190), ("a tablespoon of peanut butter", 95), ("a tsp of honey", 21),
            ("half an avocado", 160), ("an avocado", 320), ("half a pizza", 1140), ("a whole pizza", 2280), ("half a bagel", 140), ("half a turkey sandwich", 200), ("3 strips of bacon", 130), ("a strip of bacon", 43),
            ("a handful of almonds", 165), ("a glass of milk", 122), ("a glass of wine", 125), ("2 beers", 310), ("bottle of wine", 625), ("can of coke", 140), ("toast with butter", 130), ("bagel with cream cheese", 380),
            ("4 oz chicken", 187), ("200g chicken breast", 329), ("a quarter pounder", 520), ("large fries", 475), ("small coffee", 4), ("large banana", 137), ("a double cheeseburger", 750),
            ("sweet potato fries", 320), ("rice cake", 35), ("cream cheese", 100), ("chocolate milk", 190), ("fish", 180), ("ham", 120), ("potatoes", 320), ("a cup of coffee", 3), ("two cups of coffee", 7),
            ("salad with dressing", 170), ("salad with ranch", 170), ("chipotle burrito with rice, beans and cheese", 975), ("burger with cheese and lettuce", 540), ("a big mac and medium fries", 945),
            ("two al pastor tacos", 360), ("a grande caramel macchiato", 250), ("2 scoops of ice cream", 275), ("a banana and 2 tablespoons of almond butter", 295), ("eggs with cheese", 230),
            ("tuna sandwich on wheat", 430), ("chicken tikka masala with naan", 640), ("beef stroganoff over egg noodles", 580), ("shakshuka with 2 eggs", 320), ("2 slices of turkey", 60), ("a piece of chicken", 187), ("pad thai takeout", 900), ("a blt on toast", 440)]
        for (t, want) in said {
            let l = MealCard.lookUp(t), got = l.rows.reduce(0) { $0 + ($1.base.calories ?? 0) }
            XCTAssertTrue(l.exact, "\(t): not known: \(l.unknown)")
            XCTAssertEqual(got, want, accuracy: max(12, want * 0.15), "\(t): \(l.rows.map { "\($0.name) [\($0.portion)]" })")
        }
    }
    func testADishKeelDoesNotKnowKeepsItsParts() {
        let c = MealCard.lookUp("zorbly casserole with chicken and rice")
        XCTAssertTrue(c.rows.isEmpty); XCTAssertEqual(c.unknown, ["zorbly casserole with chicken and rice"], "one dish, asked about once")
        let m = MealCard.lookUp("2 eggs, zorbly stew and a banana")
        XCTAssertEqual(m.rows.map(\.name), ["Egg, large", "Banana"]); XCTAssertEqual(m.unknown, ["zorbly stew"], "only the unknown food is asked about")
    }
    /// Every food can be found by its own name, and its calories match its protein, carbs and fat.
    func testTheFoodListIsSound() {
        XCTAssertEqual(Set(FoodCatalog.all.map(\.id)).count, FoodCatalog.all.count)
        for f in FoodCatalog.all { XCTAssertEqual(MealRead.named(f.name)?.name, f.name) }
        for l in FoodCatalog.rawMore.split(separator: "\n") { XCTAssertNotNil(FoodCatalog.parse(String(l)), String(l)) }
    }
    func testTheModelsFoodsGetKeelsNumbers() {
        func item(_ n: String, _ p: String, _ g: Int, _ k: Int) -> FoodAI.Item {
            FoodAI.Item(name: n, portion: p, grams: g, calories: k, protein: 0, carbs: 0, fat: 0, fiber: 0, addedSugar: 0, sodiumMg: 0, confidence: 90, isAddedFat: false)
        }
        XCTAssertEqual(MealCard.row(item("Cheesecake", "1 slice", 125, 250), said: "").base.calories ?? 0, 400, accuracy: 1)
        XCTAssertEqual(MealCard.row(item("White rice", "1 cup", 100, 90), said: "2 cups of white rice").base.calories ?? 0, 410, accuracy: 1, "what you said wins")
        XCTAssertEqual(MealCard.row(item("Banana", "9000 g", 9000, 90), said: "").base.calories ?? 0, 105, accuracy: 1, "no one eats that")
        XCTAssertLessThanOrEqual(MealCard.row(item("Zorbly stew", "1 bowl", 300, 400), said: "").confidence, 45, "it's always too sure of itself")
    }
    func testAPhotoBecomesACard() async throws {
        let box = try ModelContainer(for: FoodEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let old = MealHabits.saved; MealHabits.saved = [:]; defer { MealHabits.saved = old }
        let eggs = DetectedFood(food: try XCTUnwrap(MealRead.named("scrambled eggs")), confidence: 0.6)
        let c = MealCard()
        await c.load(.photo([eggs]), ctx: box.mainContext)
        XCTAssertEqual(c.whole.calories ?? 0, 200, accuracy: 1); XCTAssertTrue(c.canLog)
        let q = try XCTUnwrap(c.open.first { $0.kind == .fat })
        XCTAssertEqual(q.text, "More oil or butter than usual?", "a normal amount is already in a photo's numbers")
        c.answer(q, 2)
        XCTAssertEqual(c.whole.calories ?? 0, 320, accuracy: 1)
    }
    func testADishGuessedAtIsUnsureAsAWhole() {
        func part(_ t: Bool) -> MealGuess { MealGuess(id: UUID(), name: "x", kcal: 200, confidence: 45, together: t) }
        XCTAssertGreaterThan(MealHonest.range([part(true), part(true)]).width, MealHonest.range([part(false), part(false)]).width)
    }
    func testItReadsLikeAPersonWroteIt() {
        XCTAssertEqual(MealHonest.was("Chicken wings"), "were"); XCTAssertEqual(MealHonest.was("Garden salad"), "was"); XCTAssertEqual(MealHonest.was("Hummus"), "was")
        XCTAssertEqual(MealCard.lookUp("half a dozen wings").rows.first?.portion, "6 wings")
        XCTAssertEqual(MealCard.lookUp("2 eggs").rows.first?.portion, "2 eggs")
        XCTAssertEqual(MealCard.lookUp("a slice of pizza").rows.first?.portion, "1 slice")
        let wings = MealCard(); wings.rows = MealCard.lookUp("6 wings").rows
        XCTAssertFalse(wings.open.contains { $0.kind == .fried }, "wings already count the frying")
    }
    func testChangesInWordsAreExact() {
        func after(_ meal: String, _ change: String) -> Double? {
            let c = MealCard(); c.said = meal; c.rows = MealCard.lookUp(meal).rows
            return c.change(change) ? (c.total.calories ?? 0).rounded() : nil
        }
        for (meal, change, want) in [("burger with fries and a coke", "no fries", 680.0), ("two eggs, toast and bacon", "make it 3 eggs", 426), ("chicken and rice", "only half the rice", 383), ("turkey sandwich and chips", "add a pickle", 563),
                                     ("steak and mashed potatoes", "large steak", 786), ("salad with ranch and salmon", "no dressing", 390), ("chicken and rice", "tofu instead of chicken", 385), ("chicken and rice", "swap the rice for quinoa", 502),
                                     ("burger and fries", "double the fries", 1270), ("chicken and rice", "half", 243), ("a burger", "no cheese", 425), ("eggs and toast", "add bacon and coffee", 359), ("burger and fries", "no fries and add a salad", 580),
                                     ("salad and salmon", "split the salmon with my sister", 215), ("chicken and rice", "split it with a friend", 243)] {
            XCTAssertEqual(after(meal, change) ?? -1, want, accuracy: 3, "\(meal) → \(change)")
        }
        XCTAssertNil(after("chicken and rice", "it was from that greasy place downtown"), "not a plain change: the model's turn")
        XCTAssertNil(after("chicken and rice", "no zorbly"))
    }
    func testOneMealIsLoggedOnce() throws {
        let box = try ModelContainer(for: FoodEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let c = MealCard(); c.rows = MealCard.lookUp("banana").rows; c.working = false
        let undo = c.log(ctx: box.mainContext); _ = c.log(ctx: box.mainContext)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<FoodEntry>()), 1, "a double tap is one meal")
        undo()
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<FoodEntry>()), 0)
    }
    func testTheOilNeverSaysTwoThings() {
        let c = MealCard()
        c.rows = [MealCard.Row(name: "Scrambled eggs", portion: "2 eggs", base: NutritionFacts(calories: 180, protein: 12, carbs: 1, fat: 12), confidence: 60)]
        c.setOil(2); c.setOil(0)
        XCTAssertEqual(c.oil, 0); XCTAssertEqual(c.answers.count, 1); XCTAssertEqual(c.answers.first?.option, 0)
    }

    // MARK: Habits

    func testUsualNeedsTwoInARow() {
        let k = "fat|" + MealHonest.key("Large Scrambled Eggs")
        XCTAssertEqual(k, "fat|" + MealHonest.key("scrambled egg"))
        var b = MealHabits.adding(1, to: k, in: [:])
        XCTAssertNil(MealHabits.usual(k, in: b))
        b = MealHabits.adding(1, to: k, in: b)
        XCTAssertEqual(MealHabits.usual(k, in: b), 1)
        b = MealHabits.adding(2, to: k, in: b)
        XCTAssertNil(MealHabits.usual(k, in: b), "changed your mind: ask again")
    }

    // MARK: A whole day

    func testWholeDay() {
        XCTAssertEqual(read("Eggs and coffee at 8, chicken salad for lunch, then pizza around 7pm"),
                       ["breakfast|8:00|Eggs and coffee", "lunch|12:30|chicken salad", "dinner|19:00|pizza"])
        XCTAssertEqual(read("for breakfast I had oatmeal, for lunch a turkey sandwich, and for dinner salmon and rice"),
                       ["breakfast|8:00|oatmeal", "lunch|12:30|a turkey sandwich", "dinner|18:30|salmon and rice"])
        XCTAssertEqual(read("Breakfast: eggs, toast. Lunch: soup. Dinner: tacos"),
                       ["breakfast|8:00|eggs, toast", "lunch|12:30|soup", "dinner|18:30|tacos"])
        XCTAssertEqual(read("8am: oatmeal, 1pm: salad"), ["breakfast|8:00|oatmeal", "lunch|13:00|salad"])
        XCTAssertEqual(read("breakfast at 9 was pancakes and dinner at 6 was steak"), ["breakfast|9:00|pancakes", "dinner|18:00|steak"])
    }
    func testTimesAndDays() {
        XCTAssertEqual(read("burger at 1"), ["lunch|13:00|burger"])
        XCTAssertEqual(read("soup at noon"), ["lunch|12:00|soup"])
        XCTAssertEqual(read("pizza last night"), ["dinner|d14 18:30|pizza"])
        XCTAssertEqual(read("yesterday I had eggs for breakfast and tacos for dinner"), ["breakfast|d14 8:00|eggs", "dinner|d14 18:30|tacos"])
        XCTAssertEqual(read("salad for dinner", day(12)), ["dinner|12:00|salad"], "never in the future")
        XCTAssertEqual(read("sandwich for lunch", day(12, 10)), ["lunch|12:10|sandwich"], "naming this meal means now")
    }
    func testPlainFoodIsNotADay() {
        for t in ["2 eggs and toast", "breakfast burrito", "around 2 eggs", "lunch meat sandwich", "yogurt with 100 g berries", "half a pizza"] {
            XCTAssertEqual(read(t), [], t)
        }
    }

    // MARK: Leftovers

    func testAPotIsLoggedAsABowl() {
        XCTAssertEqual(Fridge.bowl(from: "a big pot of turkey chili with beans"), "a bowl of turkey chili with beans")
        XCTAssertEqual(Fridge.bowl(from: "the whole tray of lasagna"), "a bowl of lasagna")
        XCTAssertNil(Fridge.bowl(from: "pot roast and potatoes")); XCTAssertNil(Fridge.bowl(from: "pan fried fish"))
    }
    func testYourSpellingWins() {
        XCTAssertEqual(MealHonest.spelled("cili", like: "turkey chili"), "Chili")
        XCTAssertEqual(MealHonest.spelled("Cili with beans", like: "turkey chili, beans"), "Chili with beans")
        XCTAssertEqual(MealHonest.spelled("bean", like: "beans"), "Bean")
        XCTAssertEqual(MealHonest.spelled("Rice", like: "toast"), "Rice")
    }
    func testLeftovers() {
        let l = Leftover(name: "Chili", items: [], portions: 2, made: day(19))
        XCTAssertEqual(Fridge.note(l, now: day(9, 0, 16), cal: cal).text, "from yesterday")
        XCTAssertTrue(Fridge.note(l, now: day(9, 0, 19), cal: cal).late)
        let one = Fridge.taking(l.id, from: [l])
        XCTAssertEqual(one.first?.portions, 1)
        XCTAssertTrue(Fridge.taking(l.id, from: one).isEmpty)
    }

    // MARK: Missed meals

    func testMissedMeal() {
        let e = [MealGap.Seen(title: "Lunch with Sam", start: day(12, 15), end: day(13))]
        let g = MealGap.find(eaten: [("breakfast", day(8))], events: e, skipped: [], now: day(16), cal: cal)
        XCTAssertEqual(g, MealGap.Gap(meal: "lunch", date: day(12, 15), clue: "Lunch with Sam"))
        XCTAssertNil(MealGap.find(eaten: [("breakfast", day(8)), ("lunch", day(13))], events: e, skipped: [], now: day(16), cal: cal))
        XCTAssertNil(MealGap.find(eaten: [], events: [], skipped: [], now: day(9), cal: cal), "too early to ask")
        XCTAssertNil(MealGap.find(eaten: [("breakfast", day(8))], events: [], skipped: [MealGap.skipKey("lunch", day(16), cal)], now: day(16), cal: cal))
    }
    func testTypicalMealIsYourOwnMiddle() {
        let past = [400.0, 900, 500].enumerated().map { (meal: "lunch", day: day(0, 0, $0.offset + 1), facts: NutritionFacts(calories: $0.element)) }
        XCTAssertEqual(MealGap.typical("lunch", past: past, dailyKcal: 2000, protein: 100).calories, 500)
        XCTAssertEqual(MealGap.typical("dinner", past: past, dailyKcal: 2000, protein: 100).calories, 700)
    }

    func testDayRangeUsesEachFoodsOwnMark() {
        let id = UUID()
        let r = FoodSpread.day([(id, 100, false)], marks: [.init(id: id, low: 0.6, high: 1.5)])
        XCTAssertEqual(r.low, 60, accuracy: 0.01); XCTAssertEqual(r.high, 150, accuracy: 0.01)
    }
}
