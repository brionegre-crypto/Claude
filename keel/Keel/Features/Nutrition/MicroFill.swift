import Foundation
import SwiftData

// MARK: - Vitamins and minerals for everyday foods
//
// Keel's built-in foods (eggs, chicken, rice…) carry calories and macros but no vitamins, so logging them left the
// Vitamins & minerals card at zero. After a food is logged, Keel looks up the closest USDA food and fills in its
// vitamins and minerals, scaled to what you ate (by weight when known, otherwise by calories). Each food is looked
// up once and remembered on this device, so it works offline afterwards and stays inside USDA's free limits.

@MainActor
enum MicroFill {
    private static let storeKey = "food.microfill.v2"      // v2: looked up again for the added vitamins and minerals
    private struct Per100: Codable { var kcal: Double; var micros: [String: Double]; var mg: Double?; var zn: Double?; var fe: Double? }
    private static var memo: [String: Per100?] = load()

    /// Fills in one entry if it has no vitamin data yet.
    static func fill(_ e: FoodEntry, grams: Double? = nil, ctx: ModelContext) async {
        guard !e.isDeleted, e.modelContext != nil else { return }      // undone before this began: touching it would crash
        guard e.facts.micros?.isEmpty ?? true, (e.facts.calories ?? 0) > 5 else { return }
        guard let per = await lookup(e.name) else { return }
        guard !e.isDeleted, e.modelContext != nil else { return }      // undone while the lookup was out
        let kcal = e.facts.calories ?? 0
        var k = kcal / max(per.kcal, 1)                       // hundreds of grams eaten, by calories
        if let g = grams, g > 0 {
            let byWeight = g / 100
            // Trust the weight unless the USDA match is clearly a different food (calories way off).
            let implied = per.kcal * byWeight
            if implied > kcal * 0.4 && implied < kcal * 2.5 { k = byWeight }
        }
        guard k > 0.05, k < 12 else { return }               // 5 g to 1.2 kg: anything else is a bad match
        var f = e.facts
        f.micros = per.micros.mapValues { ($0 * k * 100).rounded() / 100 }
        if f.magnesiumMg == nil, let v = per.mg { f.magnesiumMg = v * k }
        if f.zincMg == nil, let v = per.zn { f.zincMg = v * k }
        if f.ironMg == nil, let v = per.fe { f.ironMg = v * k }
        e.facts = f
        try? ctx.save()
    }

    /// Today's foods that are still missing vitamins (logged before this existed, or while offline).
    static func backfillToday(ctx: ModelContext) async {
        let start = Calendar.current.startOfDay(for: Date())
        let today = (try? ctx.fetch(FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.date >= start }))) ?? []
        for e in today where e.facts.micros?.isEmpty ?? true { await fill(e, ctx: ctx) }
    }

    private static func lookup(_ name: String) async -> Per100? {
        let key = clean(name)
        guard !key.isEmpty else { return nil }
        if let hit = memo[key] { return hit }
        let results = await FoodUSDA.search(key)
        let best = results.first { !($0.facts.micros ?? [:]).filter { !$0.key.hasPrefix("usda:") }.isEmpty && ($0.facts.calories ?? 0) > 0 }
        let per = best.map { b in
            Per100(kcal: b.facts.calories ?? 0, micros: (b.facts.micros ?? [:]).filter { !$0.key.hasPrefix("usda:") },
                   mg: b.facts.magnesiumMg, zn: b.facts.zincMg, fe: b.facts.ironMg)
        }
        // Remember misses too (so a food with no USDA match isn't searched again), but only when USDA answered.
        if per != nil || !results.isEmpty { memo[key] = per; save() }
        return per
    }

    /// "Grilled chicken breast" → "chicken breast grilled"; drops serving words and brand-ish noise.
    private static func clean(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: #"\(.*?\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z ]"#, with: " ", options: .regularExpression)
            .split(separator: " ").filter { $0.count > 1 && !["with", "and", "the", "of", "large", "medium", "small", "cup", "slice"].contains($0) }
            .prefix(5).joined(separator: " ")
    }

    private static func load() -> [String: Per100?] {
        guard let d = UserDefaults.standard.data(forKey: storeKey),
              let m = try? JSONDecoder().decode([String: Per100?].self, from: d) else { return [:] }
        return m
    }
    private static func save() {
        if memo.count > 2_000 { memo.removeAll() }
        if let d = try? JSONEncoder().encode(memo) { UserDefaults.standard.set(d, forKey: storeKey) }
    }
}
