import XCTest
import SwiftUI
import SwiftData
import CoreImage.CIFilterBuiltins
@testable import Keel

/// What a scan gets right, measured against labels and barcodes whose true numbers are known.
@MainActor
final class ScanAccuracyTests: XCTestCase {
    // MARK: Barcodes

    func testOnlyRealBarcodesAreLookedUp() {
        XCTAssertEqual(ProductCode.read("049000028911"), .product("049000028911"))
        XCTAssertEqual(ProductCode.read("0049000028911"), .product("049000028911"))
        XCTAssertEqual(ProductCode.read("0 49000 02891 1"), .product("049000028911"))
        XCTAssertEqual(ProductCode.read("3017620422003"), .product("3017620422003"))
        XCTAssertEqual(ProductCode.read("96385074"), .product("96385074"))
        XCTAssertEqual(ProductCode.read("04252614"), .product("042100005264"))                    // the short code on small packs
        XCTAssertEqual(ProductCode.read("10049000028918"), .product("049000028911"))              // the case it ships in
        XCTAssertEqual(ProductCode.read("https://id.gs1.org/01/09506000134352/10/ABC"), .product("9506000134352"))
        XCTAssertEqual(ProductCode.read("0109506000134352"), .product("9506000134352"))
        XCTAssertEqual(ProductCode.read("https://example.com/win/12345678"), .notProduct)
        XCTAssertEqual(ProductCode.read("9780306406157"), .notProduct)
        XCTAssertEqual(ProductCode.read("212345678901".prefix(11) + String(ProductCode.checkDigit("21234567890"))), .storeWeighed)
        XCTAssertEqual(ProductCode.read("12345"), .misread)
    }

    /// Any one wrong digit is caught, every time.
    func testEverySingleDigitMistakeIsCaught() {
        for code in ["049000028911", "3017620422003", "96385074"] {
            for i in code.indices { for d in "0123456789" where d != code[i] {
                var wrong = code; wrong.replaceSubrange(i...i, with: String(d))
                XCTAssertFalse(ProductCode.valid(wrong), wrong)
            } }
        }
    }

    func testFindsTheSameProductHoweverItWasSaved() {
        let v = ProductCode.variants("049000028911")
        for saved in ["049000028911", "0049000028911", "49000028911", "00049000028911"] { XCTAssertTrue(v.contains(saved), saved) }
        XCTAssertTrue(ProductCode.same("00049000028911", "049000028911"))
        XCTAssertFalse(ProductCode.same("049000028911", "049000028928"))
    }

    // MARK: Labels

    private struct Truth { var kcal: Double?, fat: Double?, sodium: Double?, carbs: Double?, fiber: Double?, sugar: Double?, added: Double?, protein: Double?, grams: Double? }

    private func check(_ p: LabelParser.Parsed, _ t: Truth, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let f = p.facts
        for (what, got, want) in [("calories", f.calories, t.kcal), ("fat", f.fat, t.fat), ("sodium", f.sodiumMg, t.sodium), ("carbs", f.carbs, t.carbs),
                                  ("fiber", f.fiber, t.fiber), ("sugar", f.sugar, t.sugar), ("added sugar", f.addedSugar, t.added), ("protein", f.protein, t.protein), ("serving", p.grams, t.grams)] {
            XCTAssertEqual(got, want, "\(name): \(what)", file: file, line: line)
        }
    }

    func testReadsEveryKindOfPanel() {
        check(LabelParser.parse("Nutrition Facts\n8 servings per container\nServing size 2/3 cup (55g)\nAmount per serving\nCalories 230\n% Daily Value*\nTotal Fat 8g 10%\nSaturated Fat 1g 5%\nTrans Fat 0g\nCholesterol 0mg 0%\nSodium 160mg 7%\nTotal Carbohydrate 37g 13%\nDietary Fiber 4g 14%\nTotal Sugars 12g\nIncludes 10g Added Sugars 20%\nProtein 3g\nVitamin D 2mcg 10%\nCalcium 260mg 20%\nIron 8mg 45%\n* The % Daily Value (DV) tells you how much a nutrient in a serving of food contributes to a daily diet. 2,000 calories a day is used for general nutrition advice."),
              Truth(kcal: 230, fat: 8, sodium: 160, carbs: 37, fiber: 4, sugar: 12, added: 10, protein: 3, grams: 55), "today's US label")
        check(LabelParser.parse("Serving Size 1 cup (228g)\nCalories 250 Calories from Fat 110\nTotal Fat 12g 18%\nSaturated Fat 3g 15%\nSodium 470mg 20%\nTotal Carbohydrate 31g 10%\nDietary Fiber 0g 0%\nSugars 5g\nProtein 5g\nCalories per gram: Fat 9 Carbohydrate 4 Protein 4"),
              Truth(kcal: 250, fat: 12, sodium: 470, carbs: 31, fiber: 0, sugar: 5, added: nil, protein: 5, grams: 228), "the old US label")
        check(LabelParser.parse("Serving size 1 bottle (355 mL)\nCalories 150\nTotal Fat 0g 0%\nSodium 30mg 1%\nTotal Carb. 41g 15%\nTotal Sugars 41g\nIncl. 41g Added Sugars 82%\nProtein 0g"),
              Truth(kcal: 150, fat: 0, sodium: 30, carbs: 41, fiber: nil, sugar: 41, added: 41, protein: 0, grams: 355), "a small bottle")
        check(LabelParser.parse("Nutrition per 100 g\nEnergy 2252 kJ / 539 kcal\nFat 30,9 g\nof which saturates 10,6 g\nCarbohydrate 57,5 g\nof which sugars 56,3 g\nProtein 6,3 g\nSalt 0,107 g"),
              Truth(kcal: 539, fat: 30.9, sodium: 43, carbs: 57.5, fiber: nil, sugar: 56.3, added: nil, protein: 6.3, grams: 100), "a European label")
        // Per serving and per container side by side: the serving's column comes first.
        check(LabelParser.parse("2 servings per container\nServing size 1 cup (255g)\nPer serving Per container\nCalories 220 440\nTotal Fat 5g 6% 10g 13%\nSodium 240mg 10% 480mg 21%\nTotal Carbohydrate 35g 13% 70g 25%\nDietary Fiber 6g 21% 12g 43%\nTotal Sugars 7g 14g\nIncludes 4g Added Sugars 8% 8g 16%\nProtein 9g 18g"),
              Truth(kcal: 220, fat: 5, sodium: 240, carbs: 35, fiber: 6, sugar: 7, added: 4, protein: 9, grams: 255), "two columns")
    }

    func testPutsCameraSlipsRight() {
        check(LabelParser.parse("Serving size 2/3 cup (559)\nCalories 230\nTotal Fat 89 10%\nSodium 16Omg 7%\nTotal Carbohydrate 379 13%\nDietary Fiber 49 14%\nTotal Sugars 129\nIncludes 109 Added Sugars 20%\nProtein 39"),
              Truth(kcal: 230, fat: 8, sodium: 160, carbs: 37, fiber: 4, sugar: 12, added: 10, protein: 3, grams: 55), "g read as 9")
        check(LabelParser.parse("Calories 90\nTotal Fat Og 0%\nSodium 5mg 0%\nTotal Carbohydrate 22g 8%\nDietary Fiber less than 1g\nTotal Sugars 17g\nProtein lg"),
              Truth(kcal: 90, fat: 0, sodium: 5, carbs: 22, fiber: 0.5, sugar: 17, added: nil, protein: 1, grams: nil), "O and l for 0 and 1")
        // Real numbers that end in 9 stay as they are.
        check(LabelParser.parse("Calories 320\nTotal Fat 9g 12%\nSodium 390mg 17%\nTotal Carbohydrate 49g 18%\nTotal Sugars 19g\nProtein 9g"),
              Truth(kcal: 320, fat: 9, sodium: 390, carbs: 49, fiber: nil, sugar: 19, added: nil, protein: 9, grams: nil), "true nines")
        XCTAssertNil(LabelParser.parse("Calories 100\nTotal Fat 10%\nProtein").facts.fat, "a % Daily Value was taken for grams")
    }

    func testIngredientsAfterTwoPercentAreKept() {
        let p = LabelParser.parse("INGREDIENTS: Whole wheat flour, sugar, contains 2% or less of: salt, soy lecithin, Red 40.\nCONTAINS: WHEAT, SOY.\nDistributed by Acme")
        XCTAssertTrue(p.ingredients.lowercased().contains("soy lecithin") && p.ingredients.contains("Red 40"), p.ingredients)
        XCTAssertFalse(p.ingredients.contains("Acme"))
        XCTAssertEqual(Set(p.allergens), ["en:gluten", "en:soybeans"])
    }

    /// Drawn labels, photographed badly (tilted, small, soft), read by the real text reader.
    func testReadsPhotographedLabels() async {
        let lines: [(String, String)] = [("Total Fat 8g", "10%"), ("Saturated Fat 1g", "5%"), ("Sodium 160mg", "7%"), ("Total Carbohydrate 37g", "13%"), ("Dietary Fiber 4g", "14%"), ("Total Sugars 12g", ""), ("Includes 10g Added Sugars", "20%"), ("Protein 3g", "")]
        func label(tilt: Double, blur: Double, scale: CGFloat) -> UIImage {
            let view = VStack(alignment: .leading, spacing: 5) {
                Text("Nutrition Facts").font(.system(size: 34, weight: .black))
                Text("8 servings per container").font(.system(size: 15))
                HStack { Text("Serving size"); Spacer(); Text("2/3 cup (55g)") }.font(.system(size: 17, weight: .bold))
                Rectangle().frame(height: 8)
                HStack(alignment: .bottom) { Text("Calories").font(.system(size: 28, weight: .black)); Spacer(); Text("230").font(.system(size: 42, weight: .black)) }
                ForEach(lines, id: \.0) { l in HStack { Text(l.0); Spacer(); Text(l.1).bold() }.font(.system(size: 15)); Rectangle().frame(height: 0.5) }
            }
            .padding(12).frame(width: 300).foregroundStyle(.black).background(.white).border(.black).rotationEffect(.degrees(tilt)).blur(radius: blur)
            .padding(50).background(Color(white: 0.75))
            let r = ImageRenderer(content: view); r.scale = scale
            return r.uiImage!
        }
        let truth = Truth(kcal: 230, fat: 8, sodium: 160, carbs: 37, fiber: 4, sugar: 12, added: 10, protein: 3, grams: 55)
        for (name, tilt, blur, scale) in [("straight", 0.0, 0.0, 3.0), ("tilted", 6, 0, 3), ("tilted back", -9, 0, 3), ("soft", 2, 0.8, 3), ("small", 0, 0, 1.6)] {
            let page = await LabelPhoto.text(in: label(tilt: tilt, blur: blur, scale: scale))
            check(LabelParser.parse(page.rows, prose: page.prose), truth, name + "\n" + page.rows)
        }
        let side = UIImage(cgImage: label(tilt: 0, blur: 0, scale: 3).cgImage!, scale: 1, orientation: .right)
        let page = await LabelPhoto.text(in: side)
        check(LabelParser.parse(page.rows, prose: page.prose), truth, "sideways")
    }

    func testReadsABarcodeFromAPhoto() async {
        let f = CIFilter.code128BarcodeGenerator(); f.message = Data("PARCEL-99".utf8)
        let cg = CIContext().createCGImage(f.outputImage!.transformed(by: .init(scaleX: 4, y: 4)), from: f.outputImage!.extent.applying(.init(scaleX: 4, y: 4)))!
        let read = await LabelPhoto.barcode(in: UIImage(cgImage: cg))
        XCTAssertTrue(read == .notProduct || read == nil, "a parcel's code was taken for food: \(String(describing: read))")
    }

    // MARK: Database numbers

    func testFillsServingNumbersFromPer100() {
        let n = OFFNumbers.facts(["energy-kcal_100g": 400, "proteins_100g": 10, "carbohydrates_100g": 70, "fat_100g": 8, "salt_100g": 1], serving: "30 g", quantity: 30)
        XCTAssertEqual(n.facts.calories!, 120, accuracy: 0.01); XCTAssertEqual(n.facts.protein!, 3, accuracy: 0.01)
        XCTAssertEqual(n.facts.sodiumMg!, 120, accuracy: 0.01); XCTAssertEqual(n.grams, 30); XCTAssertEqual(n.facts.servingLabel, "per serving (30 g)")
        XCTAssertEqual(OFFNumbers.facts(["energy_100g": 2252], serving: nil, quantity: nil).facts.calories, 538)       // kilojoules only
        XCTAssertEqual(OFFNumbers.name(main: "Cheerios", english: "My Bff", code: "016000275287"), "Cheerios")
        XCTAssertEqual(OFFNumbers.name(main: "Pâte à tartiner", english: "Hazelnut spread", code: "3017620422003"), "Hazelnut spread")
        XCTAssertEqual(OFFNumbers.name(main: "", english: "Oats", code: "016000275287"), "Oats")
        XCTAssertNil(OFFNumbers.facts([:], serving: "62 g", quantity: 62).facts.calories)
    }

    private func facts(_ k: Double, _ p: Double, _ c: Double, _ f: Double, _ label: String = "per serving") -> NutritionFacts { NutritionFacts(calories: k, protein: p, carbs: c, fat: f, servingLabel: label) }

    func testComparesTwoDatabasesAndSaysWhenTheyDisagree() {
        func off(_ f: NutritionFacts, _ g: Double) -> FoodProduct { let p = FoodProduct(barcode: "049000028911", name: "Bar"); p.facts = f; p.servingGrams = g; return p }
        func usda(_ f: NutritionFacts, _ g: Double) -> (food: CatalogFood, ingredients: String) { (CatalogFood(id: "u", emoji: "", name: "Bar", serving: "1 bar", grams: g, facts: f), "oats") }
        let same = FoodLibrary.merge(off(facts(250, 4, 32, 12), 52.7), usda(facts(250, 4, 33, 12), 53), code: "049000028911")!
        XCTAssertEqual(same.trust.level, .good); XCTAssertEqual(same.facts.carbs, 32)
        let apart = FoodLibrary.merge(off(facts(250, 4, 32, 12), 52.7), usda(facts(190, 4, 22, 10), 53), code: "049000028911")!
        XCTAssertEqual(apart.trust.level, .look); XCTAssertEqual(apart.facts.calories, 190, "the maker's own label wins")
        let oreo = FoodLibrary.merge(off(facts(14.1, 0.2, 2.1, 0.6), 3), usda(facts(160, 1, 25, 7), 34), code: "044000032029")!
        XCTAssertEqual(oreo.facts.calories, 160, "a 3 g serving of cookies was believed"); XCTAssertEqual(oreo.servingGrams, 34)
        XCTAssertEqual(off(facts(14.1, 0.2, 2.1, 0.6), 3).trust.level, .look)
        XCTAssertEqual(off(facts(40, 0, 0, 4.5), 4.6).trust.level, .plain, "a teaspoon of oil really is that small")
        XCTAssertEqual(off(facts(0, 0, 0, 0), 355).trust.level, .plain, "diet soda has no calories")
        XCTAssertEqual(off(facts(539, 6.3, 57.5, 30.9, "per 100 g"), 100).trust.level, .look)
        XCTAssertNil(FoodLibrary.merge(nil, nil, code: "1"))
    }

    func testSavedProductsAreLookedUpAgainOnlyWhenNeeded() {
        let p = FoodProduct(barcode: "049000028911", name: "Bar"); p.facts = facts(250, 4, 32, 12); p.servingGrams = 52.7
        XCTAssertFalse(FoodLibrary.needsRefresh(p))
        p.firstScanned = Date().addingTimeInterval(-100 * 86400)
        XCTAssertTrue(FoodLibrary.needsRefresh(p)); XCTAssertFalse(FoodLibrary.needsRefresh(p, asked: Date()))
        p.source = ScanTrust.yours; p.facts.calories = 900
        XCTAssertFalse(FoodLibrary.needsRefresh(p), "your own numbers were about to be overwritten")
        p.facts.calories = nil
        XCTAssertTrue(FoodLibrary.needsRefresh(p))
    }

    // MARK: Photos of a plate

    func testPhotoPortionsHaveToMakeSense() {
        XCTAssertEqual(PhotoFood.stated("1 cup (195 g)"), 195); XCTAssertEqual(PhotoFood.stated("6 oz")!, 170, accuracy: 0.5)
        XCTAssertEqual(PhotoFood.stated("12 fl oz")!, 355, accuracy: 0.5); XCTAssertNil(PhotoFood.stated("1 bowl"))
        let odd = MealVision.detected(name: "Zanzibar stew", portion: "1 bowl", grams: 50, facts: facts(900, 40, 60, 50), confidence: 0.95)
        XCTAssertLessThan(odd.confidence, 0.55, "50 g can't hold 900 kcal")
        let clash = MealVision.detected(name: "Zanzibar stew", portion: "6 oz", grams: 60, facts: facts(250, 20, 10, 14), confidence: 0.95)
        XCTAssertEqual(clash.food.grams!, 170, accuracy: 0.5); XCTAssertLessThan(clash.confidence, 0.55)
        XCTAssertEqual(MealVision.detected(name: "Zanzibar stew", portion: "1 bowl", grams: 300, facts: facts(350, 20, 30, 16), confidence: 0.9).confidence, 0.9)
    }

    func testTypedNumbers() {
        XCTAssertEqual(TypedNumber.read("12,5"), 12.5); XCTAssertNil(TypedNumber.read("")); XCTAssertNil(TypedNumber.read("-3"))
        XCTAssertEqual(TypedNumber.show(52.7), "52.7"); XCTAssertEqual(TypedNumber.show(230), "230"); XCTAssertEqual(TypedNumber.show(nil), "")
        XCTAssertEqual(facts(230, 3, 37, 8).shortLine(1.5), "345 kcal · 5 P · 56 C · 12 F")
        XCTAssertEqual(NutritionFacts(calories: 100).shortLine(1), "100 kcal · – P · – C · – F")
    }
}
