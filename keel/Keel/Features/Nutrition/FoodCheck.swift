import Foundation

// MARK: - Every food's numbers checked (Cronometer hand-checks entries; Keel checks every one, automatically)
//
// A label's calories should match its protein, carbs and fat (4, 4 and 9 kcal per gram, give or take fibre and
// alcohol), sugar can't be more than carbs, and a serving can't weigh less than what's in it. Foods that fail are
// marked and sink below the ones that pass; a barcode whose open-database entry fails uses the maker's USDA label.

enum FoodCheck {
    enum Verdict: Equatable {
        case checked                 // the numbers add up
        case unchecked               // not enough numbers to tell
        case suspicious(String)      // why
        var isSuspicious: Bool { if case .suspicious = self { return true }; return false }
    }

    static func check(_ f: NutritionFacts, grams: Double? = nil) -> Verdict {
        let values = [f.calories, f.protein, f.carbs, f.fat, f.fiber, f.sugar].compactMap { $0 }
        if values.contains(where: { $0 < 0 }) { return .suspicious("A value is below zero") }
        guard let kcal = f.calories, let p = f.protein, let c = f.carbs, let fat = f.fat else { return .unchecked }
        if let s = f.sugar, s > c + 1 { return .suspicious("More sugar than carbs") }
        if let g = grams, g > 0, p + c + fat > g * 1.05 { return .suspicious("More protein, carbs and fat than the serving weighs") }
        let est = 4 * p + 4 * c + 9 * fat
        // Fibre counts about 2 kcal/g, not 4 (US labels include it in carbs); allow for that and for rounding.
        let low = est - 2 * (f.fiber ?? 0) - 10, high = est + 10
        if kcal == 0 && est > 20 { return .suspicious("Calories missing") }
        if est == 0 && kcal > 20 { return .suspicious("Calories but no protein, carbs or fat") }
        let lo = low * 0.75, hi = high * 1.25 + 7 * 5        // up to ~5 g of alcohol or sugar alcohols unlisted
        if kcal < lo || kcal > hi { return .suspicious("Calories don't match protein, carbs and fat (expected about \(Int(est.rounded())))") }
        return .checked
    }
}
