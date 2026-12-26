import SwiftUI
import SwiftData
import EventKit
import FoundationModels

// Meal planning's brain. Your request and answers go to Apple Intelligence (or your own AI if you picked one), which
// suggests dishes and writes their recipes. Without any AI, Keel's own dish book answers. Everything that comes back
// is checked against what you avoid before you see it.

@MainActor
enum MealStudio {
    static let planKey = "mealplan.current", homeKey = "mealplan.home", shownKey = "mealplan.onFood"
    static let dietKey = "mealplan.followDiet", dinnerKey = "mealplan.dinnerMinute"

    static func decode(_ d: Data?) -> MealPlanDoc? { d.flatMap { try? JSONDecoder().decode(MealPlanDoc.self, from: $0) } }
    static var current: MealPlanDoc? {
        get { decode(UserDefaults.standard.data(forKey: planKey)) }
        set {
            if let newValue { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: planKey) }
            else { UserDefaults.standard.removeObject(forKey: planKey) }
        }
    }
    /// Who you cook for, what you avoid and how long you like to cook, from last time.
    static var home: MealBrief {
        UserDefaults.standard.data(forKey: homeKey).flatMap { try? JSONDecoder().decode(MealBrief.self, from: $0) } ?? MealBrief()
    }
    static func remember(_ b: MealBrief) {
        var h = MealBrief()
        h.adults = b.adults; h.kids = b.kids; h.avoid = b.avoid; h.minutes = b.minutes
        UserDefaults.standard.set(try? JSONEncoder().encode(h), forKey: homeKey)
    }

    static var followDiet: Bool { UserDefaults.standard.object(forKey: dietKey) as? Bool ?? true }
    static var dietNames: [String] { (PersonalDiets.builtInOn ? ["ADHD brain diet"] : []) + PersonalDiets.active.map(\.name) }

    /// Your diets rule this out (when you asked to follow them).
    private static func offDiet(_ d: MealDish) -> Bool {
        guard followDiet, !dietNames.isEmpty else { return false }
        return DietChecker.check(name: d.name, ingredientsText: d.items.map(\.name).joined(separator: ", "), facts: nil).verdict == .red
    }

    // MARK: Ideas

    @Generable struct IdeaOut {
        @Guide(description: "The dish's name, short") var name: String
        @Guide(description: "Why it fits their request, at most 8 words") var why: String
        @Guide(description: "Every ingredient that matters for allergies and shopping", .maximumCount(9)) var ingredients: [String]
        @Guide(description: "Minutes from start to table") var minutes: Int
        @Guide(description: "Calories for one adult serving") var calories: Int
        @Guide(description: "Grams of protein for one adult serving") var protein: Int
    }
    @Generable struct IdeasOut { @Guide(description: "Different dishes, best first", .maximumCount(10)) var ideas: [IdeaOut] }

    private struct IdeaJSON: Decodable { var name: String; var why: String; var ingredients: [String]; var minutes: Int; var calories: Int; var protein: Int }
    private struct IdeasJSON: Decodable { var ideas: [IdeaJSON] }

    private static let ideasSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["ideas"],
        "properties": ["ideas": ["type": "array", "items": [
            "type": "object", "additionalProperties": false, "required": ["name", "why", "ingredients", "minutes", "calories", "protein"],
            "properties": ["name": ["type": "string"], "why": ["type": "string"], "ingredients": ["type": "array", "items": ["type": "string"]],
                           "minutes": ["type": "integer"], "calories": ["type": "integer"], "protein": ["type": "integer"]] as [String: Any],
        ] as [String: Any]] as [String: Any]],
    ]

    private static func rules(_ b: MealBrief) -> String {
        var avoid = b.avoid
        if followDiet {
            avoid += PersonalDiets.active.flatMap(\.avoid)
            if PersonalDiets.builtInOn { avoid += ["pork", "shellfish", "soy", "refined sugar", "artificial colors and sweeteners"] }
        }
        let a = MealReader.unique(avoid).prefix(40).joined(separator: ", ")
        return "You help someone plan home-cooked meals. Suggest real dishes with ingredients from an ordinary supermarket."
            + (a.isEmpty ? "" : " Someone may be allergic: never use any of these, not even inside a sauce, broth or bread: \(a).")
    }

    static func describe(_ b: MealBrief, meal: String) -> String {
        var s = ["Meal: \(meal) for \(b.days == 1 ? "one day" : "\(b.days) days")."]
        s.append("Eating: \(b.adults) adult\(b.adults == 1 ? "" : "s")" + (b.kids > 0 ? " and \(b.kids) child\(b.kids == 1 ? "" : "ren") (include dishes children like)." : "."))
        if !b.prompt.isEmpty { s.append("Their request, in their words: “\(b.prompt.prefix(600))”") }
        if !b.tastes.isEmpty { s.append("In the mood for: \(b.tastes.joined(separator: ", ")).") }
        if b.minutes > 0 { s.append("At most \(b.minutes) minutes from start to table.") }
        if let d = b.dollars { s.append("The whole shop should cost about $\(d).") }
        if b.budget == "low" { s.append("Keep it cheap: basic ingredients, few of them.") }
        if b.budget == "treat" { s.append("Something a little special is welcome.") }
        if !b.have.isEmpty { s.append("Use up what they have: \(b.have.joined(separator: ", ")).") }
        if b.leftovers { s.append("They want leftovers that reheat well.") }
        return s.joined(separator: "\n")
    }

    /// Dishes to choose from for one meal. Never empty unless nothing at all fits what you avoid.
    static func ideas(_ b: MealBrief, meal: String, count: Int, wish: String = "", not shown: [String] = []) async -> [MealDish] {
        let user = describe(b, meal: meal)
            + (wish.isEmpty ? "" : "\nNow they ask for: “\(wish.prefix(200))”")
            + (shown.isEmpty ? "" : "\nAlready suggested, so choose others: \(shown.suffix(30).joined(separator: ", ")).")
            + "\nSuggest \(count) different \(meal) dishes."
        let seen = Set(shown.map { $0.lowercased() })
        var out: [MealDish] = []
        for i in await askIdeas(user, rules: rules(b)) {
            let name = i.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let words = ([name, i.why] + i.ingredients).joined(separator: ", ")
            guard !name.isEmpty, !seen.contains(name.lowercased()), !out.contains(where: { $0.name.lowercased() == name.lowercased() }),
                  MealAvoid.hit(b.avoid, in: words) == nil else { continue }
            var d = MealDish(name: name.capitalizedFirst, meal: meal)
            d.why = i.why; d.minutes = min(600, max(1, i.minutes)); d.kcal = min(2_500, max(0, i.calories)); d.protein = min(200, max(0, i.protein))
            // Only for checking your diets: the recipe, with amounts, comes once you pick it.
            let rough = MealDish(name: name, meal: meal, items: i.ingredients.map { MealDish.Item(name: $0, qty: 1, unit: "") })
            if offDiet(rough) { continue }
            out.append(d)
        }
        if out.count < count {
            let names = seen.union(out.map { $0.name.lowercased() })
            out += MealBook.suggest(b, meal: meal, count: count - out.count, wish: wish, not: names, leaveOut: { offDiet($0) })
        }
        if out.isEmpty {
            // Your diets rule out everything left: still offer dishes free of what you avoid, and say so.
            out = MealBook.suggest(b, meal: meal, count: count, wish: wish, not: seen).map { d in var x = d; x.why = "Not on your diet plan"; return x }
        }
        return Array(out.prefix(count))
    }

    private static func askIdeas(_ user: String, rules: String) async -> [IdeaJSON] {
        func phone() async -> [IdeaJSON]? {
            guard AIRouter.shared.onDeviceAvailable else { return nil }
            let r = try? await LanguageModelSession(instructions: rules).respond(to: user, generating: IdeasOut.self).content
            return r?.ideas.map { IdeaJSON(name: $0.name, why: $0.why, ingredients: $0.ingredients, minutes: $0.minutes, calories: $0.calories, protein: $0.protein) }
        }
        func cloud() async -> [IdeaJSON]? {
            guard AIRouter.shared.cloudEnabled else { return nil }
            return try? await AIRouter.shared.cloud.call(task: "meal_ideas", system: rules, user: user, schema: ideasSchema, as: IdeasJSON.self).ideas
        }
        if AIRouter.shared.preferCloud {
            if let r = await cloud(), !r.isEmpty { return r }
            return await phone() ?? []
        }
        if let r = await phone(), !r.isEmpty { return r }
        return await cloud() ?? []
    }

    // MARK: Recipes

    @Generable struct ItemOut {
        @Guide(description: "Ingredient name only, e.g. 'Chicken breast'") var name: String
        @Guide(description: "How much for four servings, as a number") var amount: Double
        @Guide(description: "cup, tbsp, tsp, oz, lb, can, clove, bunch, or 'whole' for things you count") var unit: String
    }
    @Generable struct RecipeOut {
        @Guide(description: "Every ingredient with its amount for four servings", .maximumCount(14)) var ingredients: [ItemOut]
        @Guide(description: "Short cooking steps in order", .maximumCount(7)) var steps: [String]
    }
    private struct ItemJSON: Decodable { var name: String; var amount: Double; var unit: String }
    private struct RecipeJSON: Decodable { var ingredients: [ItemJSON]; var steps: [String] }

    private static let recipeSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["ingredients", "steps"],
        "properties": [
            "ingredients": ["type": "array", "items": [
                "type": "object", "additionalProperties": false, "required": ["name", "amount", "unit"],
                "properties": ["name": ["type": "string"], "amount": ["type": "number"], "unit": ["type": "string"]] as [String: Any],
            ] as [String: Any]] as [String: Any],
            "steps": ["type": "array", "items": ["type": "string"]] as [String: Any],
        ] as [String: Any],
    ]

    private static func recipe(_ d: MealDish, _ b: MealBrief) async -> RecipeJSON? {
        let user = "Write the recipe for “\(d.name)” (\(d.meal), about \(d.minutes) minutes). Give amounts for four servings. "
            + "Units: cup, tbsp, tsp, oz, lb, can, clove, bunch, head, slice, or whole for things you count. At most 14 ingredients and 7 short steps. Give safe cooking temperatures for meat, poultry and fish."
        let system = rules(b)
        func phone() async -> RecipeJSON? {
            guard AIRouter.shared.onDeviceAvailable else { return nil }
            guard let r = try? await LanguageModelSession(instructions: system).respond(to: user, generating: RecipeOut.self).content else { return nil }
            return RecipeJSON(ingredients: r.ingredients.map { ItemJSON(name: $0.name, amount: $0.amount, unit: $0.unit) }, steps: r.steps)
        }
        func cloud() async -> RecipeJSON? {
            guard AIRouter.shared.cloudEnabled else { return nil }
            return try? await AIRouter.shared.cloud.call(task: "meal_recipe", system: system, user: user, schema: recipeSchema, as: RecipeJSON.self)
        }
        func fine(_ r: RecipeJSON?) -> Bool {
            guard let r, !r.ingredients.isEmpty else { return false }
            return MealAvoid.hit(b.avoid, in: r.ingredients.map(\.name).joined(separator: ", ")) == nil
        }
        // The other AI gets a try when the first one fails or slips in something you avoid.
        let first = AIRouter.shared.preferCloud ? await cloud() : await phone()
        if fine(first) { return first }
        let second = AIRouter.shared.preferCloud ? await phone() : await cloud()
        return fine(second) ? second : nil
    }

    /// Fills in recipes. A dish whose recipe can't be had, or isn't free of what you avoid, gives way to one from the dish book.
    static func complete(_ picked: [MealDish], _ b: MealBrief, progress: (Int) -> Void = { _ in }) async -> (dishes: [MealDish], changed: [String]) {
        var out: [MealDish] = [], changed: [String] = []
        for (n, d) in picked.enumerated() {
            progress(n)
            if !d.items.isEmpty { out.append(d); continue }
            if let r = await recipe(d, b) {
                var x = d
                x.items = r.ingredients.compactMap { i in
                    let name = i.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return nil }
                    return MealDish.Item(name: name.capitalizedFirst, qty: min(500, max(0, i.amount)) / 4, unit: i.unit)
                }
                x.steps = r.steps.filter { !$0.isEmpty }
                out.append(x)
                continue
            }
            let used = Set((picked + out).map { $0.name.lowercased() })
            var spare = MealBook.suggest(b, meal: d.meal, count: 1, not: used, leaveOut: { offDiet($0) }).first
            if spare == nil { spare = MealBook.suggest(b, meal: d.meal, count: 1, not: used).first }
            if let spare { out.append(spare); changed.append("\(d.name) → \(spare.name)") } else { changed.append("\(d.name) left out") }
        }
        return (out, changed)
    }

    static func explain(_ changed: [String]) -> String {
        "Changed because a recipe couldn't be written, or had something you leave out:\n" + changed.joined(separator: "\n")
    }

    // MARK: Using the plan

    /// Logs one serving of a planned meal and marks it eaten, with Undo.
    static func ate(_ slot: MealSlotPlan, ctx: ModelContext) {
        guard var p = current, let i = p.slots.firstIndex(where: { $0.id == slot.id && $0.dish == slot.dish }), !p.slots[i].eaten, let d = p.dish(p.slots[i]) else { return }
        p.slots[i].eaten = true
        current = p
        var f = NutritionFacts()
        if d.kcal > 0 { f.calories = Double(d.kcal) }
        if d.protein > 0 { f.protein = Double(d.protein) }
        let words = d.items.map(\.name).joined(separator: ", ")
        let v = DietChecker.check(name: d.name, ingredientsText: words, facts: f).verdict
        let e = NutritionLog.logMeal(name: d.name, ingredients: words, facts: f, verdict: v, meal: d.meal, ctx: ctx)
        let plan = p.id, id = slot.id
        UndoCenter.shared.offer("Logged \(d.name)") {
            NutritionLog.delete(e, ctx: ctx)
            guard var now = current, now.id == plan, let j = now.slots.firstIndex(where: { $0.id == id }) else { return }
            now.slots[j].eaten = false
            current = now
        }
    }

    /// Puts what you need on the Groceries list. Doing it again after a change updates amounts and drops what the plan no longer needs.
    static func addGroceries(_ p: MealPlanDoc, ctx: ModelContext) -> Int {
        let mark = "~mealplan:" + p.id
        let list = MealPlanner.groceryList
        let all = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.listName == list }))) ?? []
        let mine = all.filter { $0.tags.contains(mark) }
        let others = Set(all.filter { !$0.isDone && !$0.tags.contains(mark) && !$0.title.contains("(") }.map { ShopMath.key($0.title) })
        let need = ShopMath.shopping(p).filter { !$0.have }
        var added = 0
        for s in need {
            let k = ShopMath.key(s.name)
            if let t = mine.first(where: { ShopMath.key($0.title) == k }) {
                if !t.isDone && t.title != s.title { t.title = s.title }
                continue
            }
            if others.contains(k) { continue }                     // you already wrote it down yourself
            let t = TaskItem(title: s.title)
            t.listName = list
            t.tags = ["~aisle:" + s.aisle, mark]
            ctx.insert(t)
            added += 1
        }
        let keep = Set(need.map { ShopMath.key($0.name) })
        TaskActions.deleteForever(mine.filter { !$0.isDone && !keep.contains(ShopMath.key($0.title)) }, ctx: ctx)
        try? ctx.save()
        return added
    }

    static func saveNote(_ p: MealPlanDoc, ctx: ModelContext) -> Note {
        let n = Note(title: "Meal plan · \(p.start.formatted(.dateTime.month().day()))", blocks: [])
        n.icon = "🥗"
        n.folder = NotePath.make("Personal", "Meal plans")
        for day in Array(Set(p.slots.map(\.day))).sorted() {
            n.blocks.append(NoteBlock(kind: .heading3, text: p.date(day).formatted(.dateTime.weekday(.wide).month().day())))
            for s in p.slots where s.day == day {
                guard let d = p.dish(s) else { continue }
                n.blocks.append(NoteBlock(kind: .bullet, text: "\(s.meal.capitalizedFirst): \(d.name)\(s.again ? " (leftovers)" : "")"))
            }
        }
        for d in p.dishes {
            n.blocks.append(NoteBlock(kind: .heading2, text: d.name))
            for i in d.items { n.blocks.append(NoteBlock(kind: .bullet, text: "\(ShopMath.line(i, servings: p.cooked(d.id))) \(i.name)")) }
            for s in d.steps { n.blocks.append(NoteBlock(kind: .numbered, text: s)) }
        }
        ctx.insert(n)
        try? ctx.save()
        return n
    }

    static func text(_ p: MealPlanDoc) -> String {
        var out: [String] = []
        for day in Array(Set(p.slots.map(\.day))).sorted() {
            out.append(p.date(day).formatted(.dateTime.weekday(.wide).month().day()))
            for s in p.slots where s.day == day { out.append("  \(s.meal.capitalizedFirst): \(p.dish(s)?.name ?? "")\(s.again ? " (leftovers)" : "")") }
        }
        out.append("")
        out.append("To buy")
        for s in ShopMath.shopping(p) where !s.have { out.append("  " + s.title) }
        return out.joined(separator: "\n")
    }

    /// Dinners on your Keel calendar, ready when you like to eat. Doing it again moves them instead of doubling them.
    static func dinnersOnCalendar(_ p: MealPlanDoc) async throws -> Int {
        let svc = CalendarService.shared
        await svc.requestAccess()
        guard svc.hasCalendarAccess else { throw CalendarService.CalendarError.readOnly }
        let cal = try svc.keelCalendar()
        let mark = "keel-meal:" + p.id
        clearCalendar(p)
        let eat = UserDefaults.standard.object(forKey: dinnerKey) as? Int ?? 18 * 60 + 30
        var n = 0
        for s in p.slots where s.meal == "dinner" {
            guard let d = p.dish(s), let at = Calendar.current.date(bySettingHour: eat / 60, minute: eat % 60, second: 0, of: p.date(s.day)) else { continue }
            let e = EKEvent(eventStore: svc.store)
            e.calendar = cal
            e.title = "Dinner: \(d.name)"
            e.startDate = at.addingTimeInterval(-Double(s.again ? 10 : min(60, d.minutes)) * 60)
            e.endDate = at.addingTimeInterval(30 * 60)
            e.notes = mark
            try svc.store.save(e, span: .thisEvent, commit: false)
            n += 1
        }
        try svc.store.commit()
        svc.invalidateEvents()
        return n
    }

    static func clearCalendar(_ p: MealPlanDoc) {
        let svc = CalendarService.shared
        guard svc.hasCalendarAccess, let cal = svc.allCalendars.first(where: { $0.title == "Keel" }) else { return }
        let mark = "keel-meal:" + p.id
        let near = svc.store.predicateForEvents(withStart: p.start.addingTimeInterval(-86_400), end: p.start.addingTimeInterval(20 * 86_400), calendars: [cal])
        for e in svc.store.events(matching: near) where e.notes == mark { try? svc.store.remove(e, span: .thisEvent, commit: false) }
        try? svc.store.commit()
        svc.invalidateEvents()
    }
}
