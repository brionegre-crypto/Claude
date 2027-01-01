import Foundation
import SwiftData
import FoundationModels

/// Finds a product: your own library first (instant, offline), then Open Food Facts, a free open database.
/// Only the barcode number is sent. Every new product is saved, so your library grows with each scan.
@MainActor
enum FoodLibrary {
    enum Outcome {
        case found(FoodProduct, isNew: Bool)
        case notFound(String)          // barcode: scan the label to add it
        case noNumbers(FoodProduct)    // the product is known, but nobody has entered its nutrition: read the label
        case failed(String)
    }

    /// What to say about a code that isn't a product's, before anything is looked up.
    static func problem(_ read: ProductCode.Read) -> String? {
        switch read {
        case .product: nil
        case .misread: "That number doesn't add up to a real barcode, so a digit is off. Scan it again, or type every digit, the small ones at the ends too."
        case .storeWeighed: "That's a store's own price sticker, not a product code. Describe the food instead, with the weight on the sticker."
        case .notProduct: "That isn't a food barcode. Look for the striped one with numbers under it."
        }
    }

    static func lookup(barcode raw: String, upce: Bool = false, ctx: ModelContext) async -> Outcome {
        let read = ProductCode.read(raw, upce: upce)
        guard case .product(let code) = read else { return .failed(problem(read) ?? "") }
        let saved = existing(code, ctx: ctx)
        if let p = saved {
            p.scanCount += 1
            p.lastScanned = Date()
            if p.resultData == nil { p.recheck() }
            try? ctx.save()
            let asked = (UserDefaults.standard.dictionary(forKey: askedKey) as? [String: Date])?[code]
            if !needsRefresh(p, asked: asked) { return p.facts.calories == nil ? .noNumbers(p) : .found(p, isNew: false) }
        }
        let fresh: FoodProduct?
        do { fresh = try await fetch(code, patience: saved == nil ? nil : 4) } catch {
            if let p = saved { return p.facts.calories == nil ? .noNumbers(p) : .found(p, isNew: false) }
            return .failed("Couldn't reach the food database. Check your connection, or scan the label instead.")
        }
        if let p = saved {
            var asked = (UserDefaults.standard.dictionary(forKey: askedKey) as? [String: Date]) ?? [:]
            asked[code] = Date()
            UserDefaults.standard.set(asked.filter { $0.value.timeIntervalSinceNow > -90 * 86400 }, forKey: askedKey)
            if let n = fresh, n.facts.calories != nil {
                p.facts = n.facts; p.servingGrams = n.servingGrams; p.source = n.source
                if !n.ingredients.isEmpty { p.ingredients = n.ingredients; p.additives = n.additives; p.allergens = n.allergens }
                if !n.name.isEmpty { p.name = n.name }
                if p.imageURL == nil { p.imageURL = n.imageURL }
                p.recheck()
                try? ctx.save()
            }
            return p.facts.calories == nil ? .noNumbers(p) : .found(p, isNew: false)
        }
        guard let p = fresh else { return .notFound(code) }
        p.scanCount = 1
        p.recheck()
        ctx.insert(p)
        try? ctx.save()
        return p.facts.calories == nil ? .noNumbers(p) : .found(p, isNew: true)
    }

    private static let askedKey = "food.lookedUpAgain"

    /// Makers change recipes and people fix the database, so a saved product is looked up again when its numbers are
    /// missing or don't hold up, or it was first saved over three months ago. What you read or typed yourself stays.
    static func needsRefresh(_ p: FoodProduct, asked: Date? = nil, now: Date = Date()) -> Bool {
        if let asked, now.timeIntervalSince(asked) < (p.facts.calories == nil ? 3600 : 90 * 86400) { return false }
        if p.source == "Label scan" || p.source == ScanTrust.yours { return p.facts.calories == nil }
        if p.facts.calories == nil || FoodCheck.check(p.facts, grams: p.servingGrams).isSuspicious { return true }
        if p.facts.servingLabel == "per 100 g", let g = p.servingGrams, g != 100 { return true }      // saved by an older version, for the wrong amount
        return now.timeIntervalSince(p.firstScanned) > 90 * 86400
    }

    /// Open Food Facts and, for US products, the maker's own label from USDA, compared with each other.
    private static func fetch(_ code: String, patience: Double?) async throws -> FoodProduct? {
        // USDA's shared demo key allows a handful of lookups an hour: with only that, they're kept for scans that need one.
        let label: Task<(food: CatalogFood, ingredients: String)?, Never>? = ProductCode.isNorthAmerican(code) && FoodUSDA.hasOwnKey ? Task { await FoodUSDA.product(barcode: code) } : nil
        defer { label?.cancel() }
        var offline = false
        var off: FoodProduct?
        do { off = try await OpenFoodFacts.fetch(code, timeout: patience ?? 12) } catch { offline = true }
        let offBad = off.map { $0.facts.calories == nil || FoodCheck.check($0.facts, grams: $0.servingGrams).isSuspicious
            || ScanTrust.tinyServing($0.facts, grams: $0.servingGrams) || $0.facts.servingLabel == "per 100 g" } ?? true
        // A second opinion is worth a moment's wait when the first answer looks fine, and longer when it doesn't.
        var usda: (food: CatalogFood, ingredients: String)?
        if let label {
            let watch = Task { try? await Task.sleep(for: .seconds(offBad ? patience ?? 9 : 2)); label.cancel() }
            usda = await label.value
            watch.cancel()
        } else if offBad { usda = await FoodUSDA.product(barcode: code) }
        if off == nil, usda == nil {
            if offline { throw URLError(.notConnectedToInternet) }
            return nil
        }
        return merge(off, usda, code: code)
    }

    /// One product from up to two answers. The open database is edited by anyone; the USDA one is sent in by the maker,
    /// so the maker's wins whenever the two disagree or the open one doesn't hold up.
    static func merge(_ off: FoodProduct?, _ usda: (food: CatalogFood, ingredients: String)?, code: String) -> FoodProduct? {
        guard let u = usda, u.food.facts.calories != nil else { return off }
        let p = off ?? FoodProduct(barcode: code, name: u.food.name)
        if p.name.isEmpty { p.name = u.food.name }
        if p.brand.isEmpty { p.brand = u.food.brand.replacingOccurrences(of: " · maker's label", with: "") }
        if p.ingredients.isEmpty { p.ingredients = u.ingredients }
        let uBad = FoodCheck.check(u.food.facts, grams: u.food.grams).isSuspicious
        guard let off, off.facts.calories != nil else {
            p.facts = u.food.facts; p.servingGrams = u.food.grams
            p.source = off == nil ? "Maker's label (USDA)" : "Open Food Facts + USDA"
            return p
        }
        let offBad = FoodCheck.check(off.facts, grams: off.servingGrams).isSuspicious
        let same = ScanTrust.sameNumbers(off.facts, off.servingGrams, u.food.facts, u.food.grams)
        let noServing = off.facts.servingLabel == "per 100 g" || ScanTrust.tinyServing(off.facts, grams: off.servingGrams)
        if !uBad, offBad || same == false || noServing {
            p.facts = u.food.facts; p.servingGrams = u.food.grams
        }
        p.source = "Open Food Facts + USDA" + (same == true ? ", " + ScanTrust.agree : same == false && !offBad && !uBad ? ", " + ScanTrust.differ : "")
        return p
    }

    static func existing(_ code: String, ctx: ModelContext) -> FoodProduct? {
        // Barcodes are stored as digits; readers and databases add or drop leading zeros.
        let variants = ProductCode.variants(code)
        var d = FetchDescriptor<FoodProduct>(predicate: #Predicate { variants.contains($0.barcode) })
        d.fetchLimit = 1
        return (try? ctx.fetch(d))?.first
    }

    /// Adds (or fills in) a product from a photographed or pasted label. Every number comes from the printed text; Apple
    /// Intelligence only tidies the words, and fills a gap when the number it gives is really printed there.
    static func fromLabel(_ text: String, prose: String? = nil, barcode: String?, name: String, ctx: ModelContext) async -> FoodProduct {
        var parsed = LabelParser.parse(text, prose: prose)
        var title = name
        if let l = await FoodAI.readLabel(prose ?? text) {
            if title.isEmpty { title = l.name }
            if parsed.ingredients.isEmpty { parsed.ingredients = l.ingredients }
            func fill(_ v: inout Double?, _ x: Int) { if v == nil, x > 0, LabelParser.prints(Double(x), in: text) { v = Double(x) } }
            var f = parsed.facts
            fill(&f.calories, l.calories); fill(&f.protein, l.protein); fill(&f.carbs, l.carbs); fill(&f.fat, l.fat)
            // A filled gap has to agree with the rest of the label, or the gap stays open for you to see.
            if !FoodCheck.check(f, grams: parsed.grams).isSuspicious { parsed.facts = f }
        }
        let p: FoodProduct
        if let b = barcode, let found = existing(b, ctx: ctx) { p = found }
        else {
            p = FoodProduct(barcode: barcode ?? "label-\(UUID().uuidString.prefix(8))", name: title)
            ctx.insert(p)
        }
        if !name.isEmpty || p.name.isEmpty { p.name = title }
        if !parsed.ingredients.isEmpty { p.ingredients = parsed.ingredients }
        if !parsed.allergens.isEmpty { p.allergens = parsed.allergens }
        if parsed.missing.count < 4 { p.facts = parsed.facts; p.servingGrams = parsed.grams; p.source = "Label scan" }
        p.scanCount += 1
        p.lastScanned = Date()
        p.recheck()
        try? ctx.save()
        return p
    }
}

// MARK: - Open Food Facts

@MainActor
enum OpenFoodFacts {
    private struct Response: Decodable {
        var status: Int?
        var product: Product?
    }
    private struct Product: Decodable {
        var product_name: String?
        var product_name_en: String?
        var brands: String?
        var ingredients_text: String?
        var ingredients_text_en: String?
        var categories_tags: [String]?
        var additives_tags: [String]?
        var allergens_tags: [String]?
        var image_front_small_url: String?
        var serving_size: String?
        var serving_quantity: Flexible?          // a number for some products, text for others
        var nutriments: [String: Flexible]?
    }
    /// The database mixes numbers and strings.
    private struct Flexible: Decodable {
        var value: Double?
        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if let v = try? c.decode(Double.self) { value = v }
            else if let s = try? c.decode(String.self) { value = Double(s) }
        }
    }

    static func fetch(_ code: String, timeout: Double = 12) async throws -> FoodProduct? {
        let fields = "product_name,product_name_en,brands,ingredients_text,ingredients_text_en,categories_tags,additives_tags,allergens_tags,image_front_small_url,serving_size,serving_quantity,nutriments"
        guard let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=\(fields)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Keel/1.0 (iOS food scanner)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = timeout
        let (data, resp) = try await URLSession.shared.data(for: req)
        if (resp as? HTTPURLResponse)?.statusCode == 404 { return nil }
        let r = try JSONDecoder().decode(Response.self, from: data)
        guard r.status == 1, let p = r.product else { return nil }

        let name = OFFNumbers.name(main: p.product_name, english: p.product_name_en, code: code)
        let product = FoodProduct(barcode: code, name: name)
        do {
            product.brand = (p.brands ?? "").components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
            product.ingredients = [p.ingredients_text_en, p.ingredients_text].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            product.categories = p.categories_tags ?? []
            product.additives = p.additives_tags ?? []
            product.allergens = p.allergens_tags ?? []
            product.imageURL = p.image_front_small_url
            let n = OFFNumbers.facts((p.nutriments ?? [:]).compactMapValues(\.value), serving: p.serving_size, quantity: p.serving_quantity?.value)
            product.servingGrams = n.grams
            product.facts = n.facts
        }
        return product
    }
}

// MARK: - Describing a meal (no barcode)

@MainActor
enum MealEstimator {
    @Generable
    struct Estimate {
        @Guide(description: "A short name for the meal") var name: String
        @Guide(description: "Main ingredients, comma separated, including oils, sauces and sweeteners if likely") var ingredients: String
        @Guide(description: "Estimated calories for the whole portion") var calories: Int
        @Guide(description: "Grams of protein") var protein: Int
        @Guide(description: "Grams of carbohydrate") var carbs: Int
        @Guide(description: "Grams of fat") var fat: Int
        @Guide(description: "Grams of fiber") var fiber: Int
        @Guide(description: "Grams of added sugar") var addedSugar: Int
        @Guide(description: "Milligrams of sodium") var sodiumMg: Int
    }

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Rough numbers from a description, on device. Returns nil without Apple Intelligence.
    static func estimate(_ text: String) async -> (name: String, ingredients: String, facts: NutritionFacts)? {
        guard isAvailable else { return nil }
        let session = LanguageModelSession(instructions: "You estimate nutrition for a described meal. Use typical US portions unless amounts are given. Be realistic, not optimistic.")
        guard let e = try? await session.respond(to: "Meal: \(text)", generating: Estimate.self).content else { return nil }
        var f = NutritionFacts()
        f.calories = Double(e.calories); f.protein = Double(e.protein); f.carbs = Double(e.carbs); f.fat = Double(e.fat)
        f.fiber = Double(e.fiber); f.addedSugar = Double(e.addedSugar); f.sodiumMg = Double(e.sodiumMg)
        f.servingLabel = "estimate"
        return (e.name, e.ingredients, f)
    }
}
