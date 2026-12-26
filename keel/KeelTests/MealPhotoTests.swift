import XCTest
@testable import Keel

final class MealPhotoTests: XCTestCase {
    func testSameFoodOnlyWhenItIs() {
        XCTAssertTrue(PhotoFood.same("Pizza, pepperoni", "pepperoni pizza"))
        XCTAssertTrue(PhotoFood.same("Strawberries", "strawberry"))
        XCTAssertFalse(PhotoFood.same("Pumpkin", "Pumpkin seeds"))
        XCTAssertFalse(PhotoFood.same("Fish", "Fish and chips"))
        XCTAssertFalse(PhotoFood.same("Coffee cake", "Coffee"))
        XCTAssertFalse(PhotoFood.label("pineapple", means: "apple"))
        XCTAssertTrue(PhotoFood.label("granny smith apple", means: "apple"))
    }

    func testPicksTheCookedEntryClosestToThePhoto() {
        let rice: [(name: String, per100: Double)] = [(name: "Rice, white, raw", per100: 365), (name: "Rice, white, cooked", per100: 130), (name: "Rice, fried", per100: 174)]
        XCTAssertEqual(PhotoFood.closest(rice, to: 135), 1)
        XCTAssertEqual(PhotoFood.closest(rice, to: 360), 0)
        XCTAssertNil(PhotoFood.closest(rice, to: 600))
        XCTAssertNil(PhotoFood.closest(rice, to: 0))
    }

    func testCaloriesKeepAlcoholAndFixTheRest() {
        XCTAssertEqual(PhotoFood.calories(150, name: "Lager beer", protein: 1.6, carbs: 13, fat: 0, fiber: 0), 150)
        XCTAssertEqual(PhotoFood.calories(150, name: "Ginger beer", protein: 0, carbs: 38, fat: 0, fiber: 0), 150)
        XCTAssertEqual(PhotoFood.calories(900, name: "Chicken breast", protein: 50, carbs: 0, fat: 6, fiber: 0), 254)
        XCTAssertEqual(PhotoFood.calories(230, name: "Lentils", protein: 18, carbs: 40, fat: 1, fiber: 16), 230)
    }

    func testLearnsFromCorrections() {
        var l = PhotoLessons.adding("Chicken", was: "Tofu", to: [])
        XCTAssertEqual(l, ["chicken → tofu"])
        l = PhotoLessons.adding("chicken", was: "Paneer", to: l)
        XCTAssertEqual(l, ["chicken → paneer"])
        XCTAssertEqual(PhotoLessons.adding("Paneer", was: "Chicken", to: l), ["paneer → chicken"])
        XCTAssertEqual(PhotoLessons.adding("Rice", was: "rice", to: l), l)
        for i in 0..<60 { l = PhotoLessons.adding("food \(i)", was: "other", to: l) }
        XCTAssertEqual(l.count, PhotoLessons.limit)
        XCTAssertEqual(PhotoLessons.hint([]), "")
    }

    func testSaysWhyTheAIDidNotAnswer() {
        let old = "{\"error\":\"400 {\\\"type\\\":\\\"error\\\",\\\"message\\\":\\\"Your credit balance is too low to access the API\\\"}\"}"
        XCTAssertTrue(AIProblem.text(502, old).contains("out of credit"))
        XCTAssertFalse(AIProblem.passes(502, old))
        XCTAssertTrue(AIProblem.passes(500, "error code: 1101"))
        XCTAssertFalse(AIProblem.passes(429, "{\"error\":\"daily AI limit reached\"}"))
        XCTAssertTrue(AIProblem.text(429, "{\"error\":\"daily AI limit reached\"}").contains("tomorrow"))
        XCTAssertNil(AIProblem.lasting(500, "oops"))
    }
}
