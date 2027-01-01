import Foundation

// The checking behind every scan that needs no camera and no network, so it can be tested on its own: is this really a
// product's barcode, what does this label say, do the numbers hold up, and do two databases agree.

// MARK: - Barcodes

/// A product barcode ends in a digit worked out from the others. A misread or mistyped number fails that sum, so Keel
/// says so instead of showing some other product.
enum ProductCode {
    enum Read: Equatable {
        case product(String)          // UPC-A (12), EAN-13 or EAN-8 digits
        case storeWeighed             // printed by the shop's scale: it holds a price, not a product
        case misread                  // the digits don't add up
        case notProduct               // a web link, a book, a parcel…
    }

    static func read(_ raw: String, upce: Bool = false) -> Read {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // QR and square codes on packs carry the product number after "01": a GS1 link or a GS1 element string.
        for pattern in [#"/01/([0-9]{8,14})(?![0-9])"#, #"^(?:\](?:d2|Q3|C1))?\(?01\)?([0-9]{14})(?=\D|$|1[0-7]|21|3)"#] where text.count > 14 {
            if let r = text.range(of: pattern, options: .regularExpression) {
                let digits = String(text[r]).replacingOccurrences(of: #"^(?:/01/|(?:\](?:d2|Q3|C1))?\(?01\)?)"#, with: "", options: .regularExpression)
                return read(digits)
            }
        }
        let code = text.filter { $0 != " " && $0 != "-" }
        guard !code.isEmpty, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return .notProduct }
        switch code.count {
        case 6 where upce: return expand("0" + code).map { settle($0) } ?? .misread
        case 8:
            // Short codes come in two kinds. Ones starting with 0 are squeezed UPCs (UPC-E): the database knows the full one.
            if upce || code.hasPrefix("0"), let full = expand(code), valid(full) { return settle(full) }
            return !upce && valid(code) ? .product(code) : .misread
        case 12, 13: return valid(code) ? settle(code) : .misread
        case 14:
            guard valid(code) else { return .misread }
            if code.hasPrefix("9") { return .storeWeighed }
            // The box a product ships in: the same number with one digit in front and its own check digit.
            let body = String(code.dropFirst().dropLast())
            return settle(body + String(checkDigit(body)))
        default: return code.count < 14 ? .misread : .notProduct
        }
    }

    private static func settle(_ code: String) -> Read {
        let c = code.count == 13 && code.hasPrefix("0") ? String(code.dropFirst()) : code
        if c.count == 12, c.hasPrefix("2") { return .storeWeighed }
        if c.count == 13, c.hasPrefix("2") { return .storeWeighed }
        if c.count == 13, c.hasPrefix("978") || c.hasPrefix("979") { return .notProduct }
        return .product(c)
    }

    static func checkDigit(_ body: String) -> Int {
        let sum = body.reversed().enumerated().reduce(0) { $0 + ($1.element.wholeNumberValue ?? 0) * ($1.offset % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10
    }
    static func valid(_ code: String) -> Bool {
        guard code.count >= 8, let last = code.last?.wholeNumberValue else { return false }
        return checkDigit(String(code.dropLast())) == last
    }

    /// UPC-E back to its full UPC-A. Takes the number system and six digits, with or without the check digit.
    static func expand(_ code: String) -> String? {
        let d = code.map(String.init)
        guard d.count == 7 || d.count == 8, d[0] == "0" || d[0] == "1" else { return nil }
        let x = Array(d[1...6]), body: String
        switch x[5] {
        case "0", "1", "2": body = x[0] + x[1] + x[5] + "0000" + x[2] + x[3] + x[4]
        case "3": body = x[0] + x[1] + x[2] + "00000" + x[3] + x[4]
        case "4": body = x[0] + x[1] + x[2] + x[3] + "00000" + x[4]
        default: body = x[0...4].joined() + "0000" + x[5]
        }
        let eleven = d[0] + body
        return eleven + (d.count == 8 ? d[7] : String(checkDigit(eleven)))
    }

    /// Every way the same number may already be saved: databases and readers add or drop leading zeros.
    static func variants(_ code: String) -> [String] {
        let bare = String(code.drop { $0 == "0" })
        let padded = [8, 12, 13, 14].filter { $0 >= bare.count }.map { String(repeating: "0", count: $0 - bare.count) + bare }
        return Array(Set([code, "0" + code, bare] + padded))
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let x = a.filter(\.isNumber).drop { $0 == "0" }, y = b.filter(\.isNumber).drop { $0 == "0" }
        return !x.isEmpty && x == y
    }

    /// US and Canadian products, the ones USDA has makers' labels for.
    static func isNorthAmerican(_ code: String) -> Bool { code.drop { $0 == "0" }.count <= 12 && code.count >= 12 }
}

// MARK: - Open Food Facts numbers

enum OFFNumbers {
    /// The main name is the one most people see and fix. On a US pack it's in English already, and the separate "English"
    /// one is sometimes a joke nobody noticed (Cheerios came back as "My Bff").
    static func name(main: String?, english: String?, code: String) -> String {
        (ProductCode.isNorthAmerican(code) ? [main, english] : [english, main]).compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    /// The numbers for one serving, and what that serving weighs. A value missing for the serving is worked out from the
    /// one per 100 g, and energy given only in kilojoules is turned into calories.
    static func facts(_ n: [String: Double], serving: String?, quantity: Double?) -> (facts: NutritionFacts, grams: Double, isServing: Bool) {
        let q = quantity.flatMap { $0 > 0 ? $0 : nil }
        func value(_ key: String) -> Double? {
            guard let q else { return n[key + "_100g"] }
            return n[key + "_serving"] ?? n[key + "_100g"].map { $0 * q / 100 }
        }
        var f = NutritionFacts()
        f.calories = value("energy-kcal") ?? (value("energy-kj") ?? value("energy")).map { ($0 / 4.184).rounded() }
        f.protein = value("proteins")
        f.carbs = value("carbohydrates")
        f.fat = value("fat")
        f.fiber = value("fiber")
        f.sugar = value("sugars")
        f.addedSugar = value("added-sugars")
        f.sodiumMg = (value("sodium") ?? value("salt").map { $0 / 2.5 }).map { $0 * 1000 }
        f.caffeineMg = value("caffeine").map { $0 * 1000 }
        f.magnesiumMg = value("magnesium").map { $0 * 1000 }
        f.zincMg = value("zinc").map { $0 * 1000 }
        f.ironMg = value("iron").map { $0 * 1000 }
        let label = MicroNutrient.fromLabel(value)                  // every vitamin and mineral printed on the label
        if !label.isEmpty { f.micros = label }
        let size = serving.flatMap { $0.isEmpty ? nil : $0 }
        f.servingLabel = q != nil ? "per serving" + (size.map { " (\($0))" } ?? "") : "per 100 g"
        return (f, q ?? 100, q != nil)
    }
}

// MARK: - Can these numbers be trusted?

enum ScanTrust {
    static let agree = "databases agree", differ = "databases disagree", yours = "You"

    enum Level { case good, plain, look }
    struct Note: Equatable { var level: Level; var text: String }

    /// Two sources describe the same product when calories and macros match for the same weight, give or take label rounding.
    /// Nil when there isn't enough to compare.
    static func sameNumbers(_ a: NutritionFacts, _ aGrams: Double?, _ b: NutritionFacts, _ bGrams: Double?) -> Bool? {
        guard let x = aGrams, let y = bGrams, x > 0, y > 0, let ka = a.calories, let kb = b.calories else { return nil }
        // Labels round to 10 kcal and 1 g a serving, which is a lot on a small one.
        func close(_ p: Double?, _ q: Double?, slack: Double) -> Bool {
            guard let p, let q else { return true }
            let u = p / x * 100, v = q / y * 100
            return abs(u - v) <= max(slack / min(x, y) * 100, 0.12 * max(u, v))
        }
        return close(ka, kb, slack: 10) && close(a.protein, b.protein, slack: 1) && close(a.carbs, b.carbs, slack: 1.5) && close(a.fat, b.fat, slack: 1)
    }

    /// A serving far too small to be what anyone eats of a real food ("Oreo: 3 g"). Oils, sweeteners and spices are that small.
    static func tinyServing(_ f: NutritionFacts, grams: Double?) -> Bool {
        guard let g = grams, g > 0, g < 5, let k = f.calories, k >= 10 else { return false }
        return (f.fat ?? 0) < g * 0.8
    }

    static func note(facts f: NutritionFacts, grams: Double?, source: String) -> Note {
        if f.calories == nil { return Note(level: .look, text: "No calories for this one. Read the label to add them.") }
        if source == yours { return Note(level: .good, text: "Numbers you checked yourself.") }
        if case .suspicious(let why) = FoodCheck.check(f, grams: grams) { return Note(level: .look, text: "Compare with the pack: \(why.prefix(1).lowercased() + why.dropFirst()).") }
        if tinyServing(f, grams: grams) { return Note(level: .look, text: "The serving is listed as only \(grams!.formatted()) g. Check it against the pack.") }
        if source.contains(differ) { return Note(level: .look, text: "Two food databases disagree on this one. Compare with the pack.") }
        if f.servingLabel == "per 100 g" { return Note(level: .look, text: "No serving size listed, so these are for 100 g. Set the grams you had.") }
        let missing = [("protein", f.protein), ("carbs", f.carbs), ("fat", f.fat)].filter { $0.1 == nil }.map(\.0)
        if !missing.isEmpty { return Note(level: .look, text: "Missing \(missing.joined(separator: " and ")). Check the pack.") }
        if source.contains(agree) { return Note(level: .good, text: "Two food databases agree on these numbers.") }
        return Note(level: .plain, text: source == "Label scan" ? "Read from the label, and the numbers add up." : "The numbers add up.")
    }
}

// MARK: - Reading a label photo

/// Reads a nutrition panel and ingredients list from the camera's text. Each value is taken only from the words between its
/// own name and the next one, never from a % Daily Value, and the usual misreadings (O for 0, 9 for g) are put right when
/// the label's own numbers prove them wrong.
enum LabelParser {
    struct Parsed {
        var ingredients = ""
        var allergens: [String] = []
        var facts = NutritionFacts()
        var grams: Double?
        /// Of calories, protein, carbs and fat, the ones that couldn't be read.
        var missing: [String] {
            [("calories", facts.calories), ("protein", facts.protein), ("carbs", facts.carbs), ("fat", facts.fat)].filter { $0.1 == nil }.map(\.0)
        }
        /// Higher is a better read: more of the main numbers, and ones that add up.
        var quality: Int { (4 - missing.count) * 2 + (FoodCheck.check(facts, grams: grams) == .checked ? 3 : 0) }
    }

    private enum Key: CaseIterable {
        case fromFat, calories, energy, satFat, otherFat, totalFat, plainFat, cholesterol, sodium, salt, carbs, otherFiber, fiber
        case sugarAlcohol, addedSugar, sugar, protein, caffeine, iron, magnesium, zinc, stop

        var pattern: String {
            switch self {
            case .fromFat: #"calories\s+from\s+fat"#
            case .calories: #"\bcalories\b(?!\s*(?:a|per)\s+(?:day|gram))"#
            case .energy: #"\benergy\b"#
            case .satFat: #"\bsat(?:urated|\.)?\s*fat|\bsaturate[sd]\b"#
            case .otherFat: #"\btrans\b(?:\s*fat)?|\b(?:poly|mono)-?unsaturate[sd]?(?:\s*fat)?"#
            case .totalFat: #"\btotal\s+fat\b"#
            case .plainFat: #"\bfat\b"#
            case .cholesterol: #"\bcholest(?:erol|\.)"#
            case .sodium: #"\bsodium\b"#
            case .salt: #"\bsalt\b"#
            case .carbs: #"\btot(?:al|\.)?\s*carb(?:ohydrates?|s|\.)?|\bcarbohydrates?\b"#
            case .otherFiber: #"\b(?:in)?soluble\s+fib(?:er|re)"#
            case .fiber: #"\b(?:dietary\s+)?fib(?:er|re)\b"#
            case .sugarAlcohol: #"\bsugar\s+alcohols?|\b(?:erythritol|xylitol|allulose)\b"#
            case .addedSugar: #"\badded\s+sugars?\b"#
            case .sugar: #"\b(?:total\s+)?sugars\b|\btotal\s+sugar\b"#
            case .protein: #"\bprotein\b"#
            case .caffeine: #"\bcaffeine\b"#
            case .iron: #"\biron\b"#
            case .magnesium: #"\bmagnesium\b"#
            case .zinc: #"\bzinc\b"#
            case .stop: #"\b(?:dv|vitamin\s+\w+|calcium|potassium|niacin|riboflavin|thiamin|phosphorus|folate|ingredients|servings?\s+(?:size|per)|amount\s+per|not\s+a\s+significant|calories\s+(?:a\s+day|per\s+gram)|percent\s+daily)\b|\*\s*(?:the\s*)?%"#
            }
        }
    }

    private struct Number { var value: Double; var unit: String; var less: Bool }
    private struct Field { var value: Double; var percent: Double?; var hasUnit: Bool }

    static func parse(_ raw: String, prose: String? = nil) -> Parsed {
        var out = Parsed()
        let list = flat(prose ?? raw)
        out.ingredients = ingredients(list)
        out.allergens = allergens(list)

        let text = flat(tidy(raw))
        // Where each name sits; a longer name wins over a shorter one inside it ("saturated fat" over "fat").
        var marks: [(key: Key, range: Range<String.Index>)] = []
        for k in Key.allCases {
            var from = text.startIndex
            while let r = text.range(of: k.pattern, options: [.regularExpression, .caseInsensitive], range: from..<text.endIndex), !r.isEmpty {
                if !marks.contains(where: { $0.range.overlaps(r) }) { marks.append((k, r)) }
                from = r.upperBound
            }
        }
        marks.sort { $0.range.lowerBound < $1.range.lowerBound }
        func parts(_ k: Key) -> [String] {
            marks.indices.filter { marks[$0].key == k }.map { i in
                String(text[marks[i].range.upperBound..<(i + 1 < marks.count ? marks[i + 1].range.lowerBound : text.endIndex)].prefix(60))
            }
        }
        /// Grams (or milligrams) for a name: a number with its unit first, a bare one only when no unit was read anywhere.
        func field(_ k: Key, mg: Bool = false, bare: Bool = true) -> Field? {
            let all = parts(k).map(numbers)
            func convert(_ n: Number) -> Double {
                var v = n.value
                if mg, n.unit == "g" { v *= 1000 }
                if !mg, n.unit == "mg" { v /= 1000 }
                return n.less ? v / 2 : v
            }
            for ns in all {
                if let n = ns.first(where: { ["g", "mg"].contains($0.unit) }) {
                    return Field(value: convert(n), percent: ns.first { $0.unit == "%" }?.value, hasUnit: true)
                }
            }
            guard bare else { return nil }
            for ns in all {
                if let n = ns.first, n.unit.isEmpty { return Field(value: convert(n), percent: ns.first { $0.unit == "%" }?.value, hasUnit: false) }
            }
            return nil
        }

        var fat = field(.totalFat) ?? field(.plainFat, bare: false)
        var carbs = field(.carbs), protein = field(.protein), fiber = field(.fiber), sugar = field(.sugar)
        // "Includes 10g Added Sugars 20%": the grams come before the name, and what follows is a percentage.
        var added: Field?
        if let s = first(#"(?:incl\w*\.?|includes)\s*(<?\s*[0-9]+(?:\.[0-9]+)?)\s*[gq9]?\s*(?:of\s+)?added\s+sugars?"#, in: text) {
            added = numbers(s).first.map { Field(value: $0.less ? $0.value / 2 : $0.value, percent: parts(.addedSugar).first.map(numbers)?.first { $0.unit == "%" }?.value, hasUnit: false) }
        } else {
            added = field(.addedSugar, bare: false)
                ?? first(#"([0-9]+(?:\.[0-9]+)?\s*g)\s*added\s+sugars?"#, in: text).flatMap { numbers($0).first }.map { Field(value: $0.value, percent: nil, hasUnit: true) }
        }

        // A "g" often reads as a 9 ("8g" → "89"). The percentage printed next to it says which it was.
        fat = proved(fat, daily: [78, 65]); carbs = proved(carbs, daily: [275, 300]); fiber = proved(fiber, daily: [28, 25])
        protein = proved(protein, daily: [50]); added = proved(added, daily: [50])

        var f = out.facts
        let energy = parts(.energy).map(numbers)
        f.calories = parts(.calories).lazy.compactMap { part in numbers(part).first { ["", "kcal"].contains($0.unit) && $0.value <= 2500 }?.value }.first
            ?? energy.lazy.compactMap { $0.first { $0.unit == "kcal" }?.value }.first
            ?? energy.lazy.compactMap { $0.first { $0.unit == "kj" }.map { ($0.value / 4.184).rounded() } }.first
        // The big calorie number sometimes lands on a line of its own, away from its name.
        if f.calories == nil, let fa = fat?.value, let c = carbs?.value, let p = protein?.value, text.range(of: "calories", options: .caseInsensitive) != nil {
            let alone = tidy(raw).split(separator: "\n").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 >= 0 && $0 <= 2500 }
            f.calories = alone.first { k in
                FoodCheck.check(NutritionFacts(calories: k, protein: p, carbs: c, fat: fa, fiber: fiber?.value)) == .checked && abs(4 * p + 4 * c + 9 * fa - k) <= max(25, k * 0.2)
            }
        }
        // Still open: numbers read without a unit that end in 9. Keep whichever reading makes the calories come out.
        if let k = f.calories, let a = fat, let b = carbs, let c = protein {
            func options(_ x: Field) -> [Double] { !x.hasUnit && x.value >= 9 && x.value.truncatingRemainder(dividingBy: 10) == 9 ? [x.value, (x.value / 10).rounded(.down)] : [x.value] }
            func off(_ t: (Double, Double, Double)) -> Double { abs(9 * t.0 + 4 * t.1 + 4 * t.2 - k) }
            var best = (a.value, b.value, c.value)
            for x in options(a) { for y in options(b) { for z in options(c) where off((x, y, z)) < off(best) - 5 { best = (x, y, z) } } }
            fat?.value = best.0; carbs?.value = best.1; protein?.value = best.2
        }
        func within(_ x: Field?, _ limit: Double?) -> Double? {
            guard let x else { return nil }
            guard let limit, x.value > limit + 1 else { return x.value }
            let less = (x.value / 10).rounded(.down)
            return !x.hasUnit && x.value.truncatingRemainder(dividingBy: 10) == 9 && less <= limit ? less : nil       // can't be right: better no number
        }
        f.fat = fat?.value; f.carbs = carbs?.value; f.protein = protein?.value
        f.fiber = within(fiber, f.carbs)
        f.sugar = within(sugar, f.carbs)
        sugar = nil
        f.addedSugar = within(added, f.sugar ?? f.carbs)
        f.sodiumMg = field(.sodium, mg: true)?.value ?? field(.salt, bare: false).map { ($0.value * 400).rounded() }
        f.caffeineMg = field(.caffeine, mg: true, bare: false)?.value
        f.ironMg = field(.iron, mg: true, bare: false)?.value
        f.magnesiumMg = field(.magnesium, mg: true, bare: false)?.value
        f.zincMg = field(.zinc, mg: true, bare: false)?.value

        let size = serving(text)
        if let s = size.text { f.servingLabel = "per serving (\(s))"; out.grams = size.grams }
        else if text.range(of: #"\bper\s*100\s*(?:g|ml)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { f.servingLabel = "per 100 g"; out.grams = 100 }
        out.facts = f
        return out
    }

    /// True when this very number is printed somewhere in the text: an AI's reading is only used when it is.
    static func prints(_ v: Double, in raw: String) -> Bool {
        let s = v == v.rounded() ? String(Int(v)) : String(v)
        return tidy(raw).range(of: "(?<![0-9.])" + NSRegularExpression.escapedPattern(for: s) + "(?![0-9]|\\.[0-9])", options: .regularExpression) != nil
    }

    // MARK: Pieces

    private static func flat(_ s: String) -> String { s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }

    /// The camera's usual slips put right: O and l inside numbers, decimal commas, thousands commas.
    private static func tidy(_ s: String) -> String {
        var t = s
        // The "% Daily Value" heading isn't the calories' own percentage.
        for (p, r) in [(#"(?i)%\s*(?:daily(?:\s+value)?|dv)\b"#, " dv "), (#"(?<![A-Za-z0-9])[OoQ](?=\s?(?:m?g|%)(?![A-Za-z]))"#, "0"), (#"(?<=[0-9])[Oo](?=[0-9]|\s?(?:m?g|%)(?![A-Za-z]))"#, "0"),
                       (#"(?<![A-Za-z0-9])[lI|](?=[0-9]{0,3}\s?(?:m?g|%)(?![A-Za-z]))"#, "1"), (#"(?<=[0-9])q(?![A-Za-z])"#, "g"),
                       (#"(?<=[1-9]),(?=[0-9]{3}(?![0-9]))"#, ""), (#"(?<=[0-9]),(?=[0-9])"#, ".")] {
            t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        return t
    }

    private static func numbers(_ s: String) -> [Number] {
        let ns = s as NSString
        return finder.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let v = Double(ns.substring(with: m.range(at: 2))) else { return nil }
            let unit = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3)).lowercased()
            return Number(value: v, unit: unit, less: m.range(at: 1).location != NSNotFound)
        }
    }
    private static let finder = try! NSRegularExpression(pattern: #"(<|less\s+than)?\s*([0-9]+(?:\.[0-9]+)?)\s*(mcg|µg|mg|kcal|kj|g|%)?(?![A-Za-z])"#, options: .caseInsensitive)

    private static func first(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    private static func proved(_ x: Field?, daily: [Double]) -> Field? {
        guard let x, !x.hasUnit, let pct = x.percent, x.value >= 9, x.value.truncatingRemainder(dividingBy: 10) == 9 else { return x }
        func off(_ v: Double) -> Double { daily.map { abs(v / $0 * 100 - pct) }.min() ?? 0 }
        let less = (x.value / 10).rounded(.down)
        return off(less) <= 2.5 && off(x.value) > 2.5 ? Field(value: less, percent: pct, hasUnit: true) : x
    }

    private static func serving(_ text: String) -> (text: String?, grams: Double?) {
        guard var s = first(#"serving\s*size\s*:?\s*(.{2,60}?)(?=\s*(?:amount|calories|servings|nutrition|total|\*|$))"#, in: text)?.trimmingCharacters(in: .whitespaces),
              s.contains(where: \.isNumber) else { return (nil, nil) }
        // "(55g)" read as "(559)".
        s = s.replacingOccurrences(of: #"\(([0-9]{1,3})9\)"#, with: "($1g)", options: .regularExpression)
        let grams = first(#"([0-9]+(?:\.[0-9]+)?)\s*(?:g|grams|ml)(?![A-Za-z])"#, in: s).flatMap(Double.init)
        return (s, grams.flatMap { $0 > 0 ? $0 : nil })
    }

    /// The whole list, including what follows "Contains 2% or less of", which is where soy, dyes and sweeteners often sit.
    private static func ingredients(_ text: String) -> String {
        guard let r = text.range(of: #"\bingredients?\b\s*:?"#, options: [.regularExpression, .caseInsensitive]) else { return "" }
        var rest = String(text[r.upperBound...])
        for stop in [#"\bcontains\b\s*:?\s*(?!\s*:?\s*(?:less|under|one|two|[0-9<]))"#, #"\ballergen"#, #"\bdistributed\s+by"#, #"\bmanufactured"#, #"\bnutrition\s+facts"#,
                     #"\bmay\s+contain"#, #"\bkeep\s+(?:refrigerated|frozen)"#, #"\bserving\s+size"#, #"\bstore\s+in\b"#] {
            if let s = rest.range(of: stop, options: [.regularExpression, .caseInsensitive]) { rest = String(rest[..<s.lowerBound]) }
        }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:")))
    }

    /// "Contains: milk, soy" as the food database writes it.
    private static func allergens(_ text: String) -> [String] {
        guard let s = first(#"\bcontains\b\s*:?\s*(?!\s*:?\s*(?:less|under|one|two|[0-9<]))([^.]{3,120})"#, in: text)?.lowercased() else { return [] }
        let tags = [("milk", "en:milk"), ("egg", "en:eggs"), ("soy", "en:soybeans"), ("wheat", "en:gluten"), ("peanut", "en:peanuts"), ("tree nut", "en:nuts"),
                    ("almond", "en:nuts"), ("cashew", "en:nuts"), ("walnut", "en:nuts"), ("pecan", "en:nuts"), ("hazelnut", "en:nuts"), ("pistachio", "en:nuts"),
                    ("sesame", "en:sesame-seeds"), ("shellfish", "en:crustaceans"), ("shrimp", "en:crustaceans"), ("crab", "en:crustaceans"), ("fish", "en:fish")]
        var out: [String] = []
        for (word, tag) in tags where s.range(of: "\\b" + word, options: .regularExpression) != nil && !out.contains(tag) { out.append(tag) }
        return out
    }
}
