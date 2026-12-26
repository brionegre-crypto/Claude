import XCTest
@testable import Keel

/// Meal planning: reading what you asked for, leaving out what you avoid, and adding up the shopping.
final class MealPlanTests: XCTestCase {
    private func read(_ s: String) -> (brief: MealBrief, known: Set<MealAsk>) { MealReader.read(s, weekday: 4) }      // a Wednesday

    func testReadsWhatYouSaidAndAsksTheRest() {
        var r = read("Easy dinners for 4 this week, 2 kids, no dairy")
        XCTAssertEqual(r.brief.days, 7); XCTAssertEqual(r.brief.meals, ["dinner"])
        XCTAssertEqual(r.brief.adults, 2); XCTAssertEqual(r.brief.kids, 2)
        XCTAssertEqual(r.brief.avoid, ["dairy"]); XCTAssertEqual(r.brief.minutes, 30)
        XCTAssertEqual(r.known, [.days, .meals, .people, .avoid, .time])

        r = read("3 dinners under 25 minutes for two, something mexican")
        XCTAssertEqual(r.brief.days, 3); XCTAssertEqual(r.brief.minutes, 25); XCTAssertEqual(r.brief.adults, 2); XCTAssertEqual(r.brief.tastes, ["mexican"])

        r = read("what should I make tonight? I have chicken, rice and broccoli")
        XCTAssertEqual(r.brief.days, 1); XCTAssertEqual(r.brief.have, ["chicken", "rice", "broccoli"])
        XCTAssertFalse(r.known.contains(.people))

        r = read("cheap meal prep lunches for work, just me, vegetarian")
        XCTAssertEqual(r.brief.budget, "low"); XCTAssertEqual(r.brief.meals, ["lunch"]); XCTAssertEqual(r.brief.adults, 1)
        XCTAssertEqual(r.brief.avoid, ["meat and fish"]); XCTAssertTrue(r.brief.leftovers)

        r = read("dinner for 3 nights for a family of 5")
        XCTAssertEqual(r.brief.days, 3); XCTAssertEqual(r.brief.adults, 5)
        r = read("this weekend, I'm allergic to nuts and shellfish but love pasta")
        XCTAssertEqual(r.brief.startIn, 3); XCTAssertEqual(r.brief.days, 2); XCTAssertEqual(r.brief.avoid, ["nuts", "shellfish"]); XCTAssertEqual(r.brief.tastes, ["pasta"])
        r = read("no pork or beef please, $80 for the week")
        XCTAssertEqual(r.brief.avoid, ["pork", "beef"]); XCTAssertEqual(r.brief.dollars, 80)
        XCTAssertTrue(r.brief.tastes.isEmpty)
        r = read("dinner for 3 kids"); XCTAssertEqual(r.brief.kids, 3); XCTAssertFalse(r.known.contains(.people))
        r = read("birthday dinner for 12 people tomorrow"); XCTAssertEqual(r.brief.days, 1); XCTAssertEqual(r.brief.startIn, 1); XCTAssertEqual(r.brief.adults, 12)
        r = read("meals for the family"); XCTAssertEqual(r.known, [])
        r = read("no time, need dinner ideas"); XCTAssertTrue(r.brief.avoid.isEmpty)
        XCTAssertEqual(MealReader.read("next week", weekday: 1).brief.startIn, 1); XCTAssertEqual(MealReader.read("next week", weekday: 4).brief.startIn, 5); XCTAssertEqual(MealReader.read("next week", weekday: 2).brief.startIn, 7)
    }

    func testLeavesOutWhatYouAvoid() {
        XCTAssertEqual(MealAvoid.hit(["dairy"], in: "Penne with parmesan"), "dairy")
        XCTAssertNil(MealAvoid.hit(["dairy"], in: "Coconut milk curry, peanut butter, butternut squash, butter beans"))
        XCTAssertEqual(MealAvoid.hit(["nuts"], in: "Oats with walnuts"), "nuts"); XCTAssertNil(MealAvoid.hit(["nut"], in: "Butternut soup with nutmeg"))
        XCTAssertEqual(MealAvoid.hit(["nut"], in: "peanut butter smoothie"), "nut")
        XCTAssertNil(MealAvoid.hit(["egg"], in: "Eggplant parmesan")); XCTAssertEqual(MealAvoid.hit(["eggs"], in: "Mayo"), "eggs")
        XCTAssertNil(MealAvoid.hit(["gluten"], in: "gluten-free pasta with corn tortillas")); XCTAssertEqual(MealAvoid.hit(["gluten"], in: "soy sauce"), "gluten")
        XCTAssertEqual(MealAvoid.hit(["mushrooms"], in: "Steak, mushroom gravy"), "mushrooms")
        for (avoid, bad) in [("meat and fish", ["chicken", "beef", "turkey", "salmon", "cod", "shrimp", "tuna", "steak"]), ("animal products", [" egg", "yogurt", "cheddar", "honey", "milk:"])] {
            for meal in MealBrief.order {
                var b = MealBrief(); b.avoid = [avoid]
                for d in MealBook.suggest(b, meal: meal, count: 40) {
                    let t = (d.name + " " + d.items.map(\.name).joined(separator: " ")).lowercased()
                    for w in bad { XCTAssertFalse(t.contains(w)) }
                }
            }
        }
    }

    func testTheBookIsWholeAndAlwaysHasSomething() {
        XCTAssertGreaterThan(MealBook.all.count, 50)
        XCTAssertEqual(Set(MealBook.all.map(\.id)).count, MealBook.all.count)
        for d in MealBook.all { XCTAssertTrue(d.items.count >= 3 && !d.steps.isEmpty && d.kcal > 100 && d.minutes > 0) }
        var b = MealBrief(); b.days = 7
        XCTAssertEqual(MealBook.suggest(b, meal: "dinner", count: 10).count, 10)
        b.minutes = 25; b.tastes = ["fish"]
        XCTAssertEqual(MealBook.suggest(b, meal: "dinner", count: 1).first?.name, "Fish tacos with slaw")
        b.avoid = ["animal products", "gluten"]
        XCTAssertGreaterThan(MealBook.suggest(b, meal: "dinner", count: 4).count, 3)
        XCTAssertTrue(MealBook.suggest(MealBrief(), meal: "dinner", count: 2, wish: "something with shrimp").first?.name.contains("Shrimp") == true)
    }

    func testDaysLeftoversAndSwaps() {
        var b = MealBrief(); b.days = 5; b.leftovers = true
        XCTAssertEqual(b.dishes("dinner"), 3)
        let d = MealBook.suggest(b, meal: "dinner", count: 4)
        var p = MealPlanDoc(brief: b, start: Date(timeIntervalSince1970: 0), dishes: Array(d.prefix(3)), slots: MealWeek.slots(b, picked: Array(d.prefix(3))))
        XCTAssertEqual(p.slots.map(\.day), [0, 1, 2, 3, 4]); XCTAssertEqual(p.slots.map(\.again), [false, true, false, true, false])
        p.swap("0-dinner", for: d[3])
        XCTAssertEqual(p.slots[1].again, false); XCTAssertEqual(p.dishes.count, 4)
        p.swap("1-dinner", for: d[3]); XCTAssertEqual(p.dishes.count, 3); XCTAssertEqual(p.uses(d[3].id), 2)
        p.trade("0-dinner", "4-dinner"); XCTAssertEqual(p.slots[4].dish, d[3].id)
        p.remove("4-dinner"); XCTAssertEqual(p.slots.count, 4)
        b.leftovers = false; b.meals = ["breakfast", "dinner"]
        let two = MealBook.suggest(b, meal: "breakfast", count: 2)
        XCTAssertEqual(MealWeek.slots(b, picked: two).map(\.dish), [two[0].id, two[1].id, two[0].id, two[1].id, two[0].id])
    }

    func testAmountsAddUp() {
        var b = MealBrief(); b.adults = 2; b.kids = 2; b.have = ["rice"]                     // three servings
        XCTAssertEqual(b.servings, 3)
        let one = MealDish(id: "1", name: "One", meal: "dinner", items: [.init(name: "Chicken thighs", qty: 8, unit: "oz"), .init(name: "Onions, diced", qty: 0.25, unit: ""), .init(name: "Olive oil", qty: 1, unit: "tbsp"), .init(name: "White rice", qty: 0.25, unit: "cup")])
        let two = MealDish(id: "2", name: "Two", meal: "dinner", items: [.init(name: "chicken thigh", qty: 0.25, unit: "pounds"), .init(name: "Onion", qty: 0.5, unit: "whole"), .init(name: "Garlic", qty: 1, unit: "cloves")])
        let p = MealPlanDoc(brief: b, start: Date(), dishes: [one, two], slots: [.init(day: 0, meal: "dinner", dish: "1"), .init(day: 1, meal: "dinner", dish: "2")])
        let s = ShopMath.shopping(p)
        XCTAssertEqual(s.map(\.title), ["Chicken thighs (2¼ lb)", "Olive oil (3 tbsp)", "White rice (¾ cup)", "Garlic (3 cloves)", "Onions (3)"])
        XCTAssertEqual(s.filter(\.have).map(\.name), ["Olive oil", "White rice"])
        XCTAssertEqual(ShopMath.line(.init(name: "x", qty: 0.25, unit: "tsp"), servings: 1), "¼ tsp")
        XCTAssertEqual(ShopMath.line(.init(name: "x", qty: 0.5, unit: "can"), servings: 4), "2 cans")
        XCTAssertEqual(ShopMath.line(.init(name: "x", qty: 100, unit: "g"), servings: 2), "200 g")
        XCTAssertEqual(ShopMath.aisle("canned black bean"), "Pantry"); XCTAssertEqual(ShopMath.aisle("eggplant"), "Produce"); XCTAssertEqual(ShopMath.aisle("green bean"), "Produce")
        XCTAssertEqual(ShopMath.aisle("chicken broth"), "Pantry"); XCTAssertEqual(ShopMath.aisle("frozen corn"), "Frozen")
    }
}
