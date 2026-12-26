import Foundation

/// Dishes Keel knows by heart, so planning works with no AI and no internet. Amounts are for four; calories and protein
/// are rough, per serving. name | meals (b l d s) | minutes | cost 1-3 | kcal | protein | tags | ingredients | steps
enum MealBook {
    static let all: [MealDish] = raw.split(separator: "\n").flatMap { line -> [MealDish] in
        let c = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard c.count == 9 else { return [] }
        let items = c[7].split(separator: ";").compactMap { part -> MealDish.Item? in
            let p = part.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2 else { return nil }
            let q = p[1].split(separator: " ", maxSplits: 1).map(String.init)
            guard let n = Double(q[0]) else { return nil }
            return MealDish.Item(name: p[0], qty: n / 4, unit: q.count > 1 ? q[1] : "")
        }
        let tags = c[6].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return c[1].compactMap { m -> MealDish? in
            guard let meal = ["b": "breakfast", "l": "lunch", "d": "dinner", "s": "snack"][String(m)] else { return nil }
            return MealDish(id: "book:\(m):" + c[0].lowercased(), name: c[0], meal: meal, minutes: Int(c[2]) ?? 30, kcal: Int(c[4]) ?? 0, protein: Int(c[5]) ?? 0, tags: tags,
                            cost: Int(c[3]) ?? 2, items: items, steps: c[8].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) })
        }
    }

    /// The best fits for what you asked, never one with something you avoid. `leaveOut` drops ones your diets rule out.
    static func suggest(_ b: MealBrief, meal: String, count: Int, wish: String = "", not shown: Set<String> = [], leaveOut: (MealDish) -> Bool = { _ in false }) -> [MealDish] {
        let wishes = MealReader.read(wish).brief.tastes + MealReader.list(wish.replacingOccurrences(of: "something", with: "").replacingOccurrences(of: "with", with: ","))
        let fits = all.filter { $0.meal == meal && !shown.contains($0.name.lowercased()) && MealAvoid.hit(b.avoid, in: $0.text) == nil && !leaveOut($0) }
        let quick = b.minutes == 0 ? fits : fits.filter { $0.minutes <= b.minutes }
        let pool = quick.count >= count ? quick : quick + fits.filter { d in !quick.contains(d) }.sorted { $0.minutes < $1.minutes }
        func score(_ d: MealDish) -> Int {
            let text = (d.tags + [d.name] + d.items.map(\.name)).joined(separator: " ").lowercased()
            var s = 0
            for w in wishes where text.contains(ShopMath.single(w)) { s += 12 }
            for t in b.tastes where text.contains(ShopMath.single(t)) { s += 5 }
            for h in b.have where text.contains(ShopMath.single(h)) { s += 4 }
            if b.kids > 0 && d.tags.contains("kid friendly") { s += 3 }
            if b.budget == "low" { s += (2 - d.cost) * 3 }
            if b.budget == "treat" { s += (d.cost - 2) * 3 }
            if b.minutes > 0 && d.minutes > b.minutes { s -= 20 }
            return s
        }
        let ranked = pool.map { ($0, score($0)) }.sorted { ($0.1, $1.0.name) > ($1.1, $0.0.name) }.map(\.0)
        // Not three chicken dishes in a row: the same main food waits its turn.
        var out: [MealDish] = [], later: [MealDish] = [], mains: [String: Int] = [:]
        for d in ranked {
            let main = d.items.first.map { ShopMath.key($0.name).components(separatedBy: " ").first ?? "" } ?? ""
            if mains[main, default: 0] >= max(1, count / 3) && wishes.isEmpty { later.append(d) } else { mains[main, default: 0] += 1; out.append(d) }
        }
        return Array((out + later).prefix(count)).map { d in var x = d; x.why = why(d, b); return x }
    }

    private static func why(_ d: MealDish, _ b: MealBrief) -> String {
        let text = (d.tags + [d.name] + d.items.map(\.name)).joined(separator: " ").lowercased()
        let mine = b.have.filter { text.contains(ShopMath.single($0)) }
        if !mine.isEmpty { return "Uses your \(mine.prefix(2).joined(separator: " and "))" }
        if let t = d.tags.first(where: { b.tastes.contains($0) }) { return t.prefix(1).uppercased() + t.dropFirst() }
        return d.tags.prefix(2).joined(separator: ", ").capitalizedFirst
    }

    private static let raw = """
    Sheet-pan chicken fajitas|d|30|2|480|38|mexican,one pan,kid friendly,spicy|Chicken breast:1.5 lb;Bell peppers:3;Onions:1;Olive oil:2 tbsp;Chili powder:1 tbsp;Cumin:1 tsp;Limes:1;Corn tortillas:12;Avocados:1|Heat the oven to 425°F;Slice the chicken, peppers and onion into strips;Toss on a sheet pan with the oil, chili powder and cumin;Roast 18 to 20 minutes, until the chicken reaches 165°F;Squeeze over the lime and serve in warm tortillas with avocado
    Turkey chili|ld|40|1|420|36|american,comfort food,high protein,one pan,beans|Ground turkey:1.25 lb;Onions:1;Bell peppers:1;Canned kidney beans:2 can;Crushed tomatoes:1 can;Chili powder:2 tbsp;Cumin:2 tsp;Olive oil:1 tbsp|Brown the turkey in the oil with the chopped onion and pepper;Stir in the spices for a minute;Add the tomatoes and drained beans;Simmer 25 minutes, then taste for salt
    Baked salmon, potatoes and green beans|d|35|3|520|36|fish,salmon,healthy,one pan|Salmon fillets:1.5 lb;Baby potatoes:1.5 lb;Green beans:12 oz;Olive oil:3 tbsp;Lemons:1;Garlic:3 clove|Heat the oven to 425°F;Halve the potatoes, toss with half the oil and roast 15 minutes;Add the beans, garlic, salmon and the rest of the oil;Roast 12 minutes more, until the salmon flakes;Squeeze over the lemon
    Chicken and broccoli rice bowls|ld|30|1|510|40|chicken,rice,healthy,kid friendly,high protein|Chicken breast:1.5 lb;Broccoli:2 head;White rice:1.5 cup;Olive oil:2 tbsp;Garlic:3 clove;Honey:1 tbsp;Lemons:1|Cook the rice;Cut the chicken small and brown it in the oil, 7 minutes;Add the garlic and broccoli with a splash of water, cover 4 minutes;Stir in the honey and lemon juice, and spoon over the rice
    Spaghetti with meat sauce|d|35|1|610|34|italian,pasta,beef,kid friendly,comfort food|Ground beef:1 lb;Spaghetti:12 oz;Crushed tomatoes:1 can;Onions:1;Garlic:3 clove;Olive oil:1 tbsp;Dried oregano:1 tsp;Parmesan:0.5 cup|Brown the beef with the chopped onion and garlic;Add the tomatoes and oregano and simmer 20 minutes;Cook the spaghetti;Toss together and top with parmesan
    Black bean tacos|ld|20|1|430|16|mexican,beans,tacos,kid friendly,light|Canned black beans:2 can;Corn tortillas:12;Avocados:2;Red cabbage:0.25 head;Limes:1;Cumin:2 tsp;Olive oil:1 tbsp;Salsa:0.5 cup|Warm the drained beans in the oil with the cumin, mashing a few;Heat the tortillas;Slice the cabbage thin and toss with lime;Fill with beans, cabbage, avocado and salsa
    Lemon garlic chicken thighs with carrots|d|45|1|490|35|chicken,comfort food,one pan,southern|Chicken thighs:2 lb;Carrots:1 lb;Baby potatoes:1 lb;Garlic:5 clove;Lemons:1;Olive oil:2 tbsp;Dried thyme:1 tsp|Heat the oven to 425°F;Toss the vegetables with half the oil and spread on a pan;Rub the chicken with the garlic, thyme, lemon and the rest of the oil and set on top;Roast 35 minutes, until the chicken reaches 165°F
    Beef and vegetable stir fry|d|25|2|520|34|chinese,beef,stir fry,rice|Flank steak:1.25 lb;Broccoli:1 head;Bell peppers:2;White rice:1.5 cup;Soy sauce:0.25 cup;Garlic:3 clove;Fresh ginger:1 tbsp;Honey:1 tbsp;Vegetable oil:2 tbsp|Cook the rice;Slice the steak thin and sear it in half the oil, 2 minutes, then set aside;Cook the vegetables in the rest of the oil, 4 minutes;Add the garlic, ginger, soy sauce and honey;Return the beef, toss and serve over rice
    Chickpea coconut curry|ld|30|1|520|15|indian,curry,beans,comfort food,spicy|Canned chickpeas:2 can;Coconut milk:1 can;Diced tomatoes:1 can;Onions:1;Garlic:3 clove;Curry powder:2 tbsp;Baby spinach:5 oz;White rice:1.5 cup;Vegetable oil:1 tbsp|Cook the rice;Soften the chopped onion in the oil, 5 minutes, and add the garlic and curry powder;Add the tomatoes, coconut milk and drained chickpeas and simmer 15 minutes;Stir in the spinach and serve over rice
    Greek chicken bowls|ld|30|2|540|42|greek,mediterranean,chicken,healthy,high protein|Chicken breast:1.5 lb;Quinoa:1 cup;Cucumbers:1;Cherry tomatoes:2 cup;Red onions:0.5;Feta:0.5 cup;Greek yogurt:0.75 cup;Lemons:1;Olive oil:3 tbsp;Dried oregano:2 tsp|Cook the quinoa;Rub the chicken with half the oil, the oregano and lemon and cook 6 minutes a side, to 165°F;Chop the vegetables and toss with the rest of the oil;Slice the chicken over the quinoa and vegetables, with feta and yogurt
    Turkey burgers with sweet potato wedges|d|35|2|560|36|american,grill,turkey,kid friendly|Ground turkey:1.25 lb;Sweet potatoes:2 lb;Burger buns:4;Lettuce:1 head;Tomatoes:1;Olive oil:2 tbsp;Garlic powder:1 tsp;Smoked paprika:1 tsp|Heat the oven to 425°F, toss the sweet potato wedges in the oil and paprika and roast 28 minutes;Mix the turkey with the garlic powder and shape four patties;Cook 5 minutes a side, to 165°F;Build the burgers with lettuce and tomato
    Lentil soup|ld|45|1|370|20|soup,beans,mediterranean,comfort food,healthy|Brown lentils:1.5 cup;Carrots:3;Celery:3 stalk;Onions:1;Garlic:4 clove;Diced tomatoes:1 can;Vegetable broth:6 cup;Olive oil:2 tbsp;Cumin:2 tsp;Lemons:1|Soften the chopped carrots, celery and onion in the oil, 8 minutes;Add the garlic and cumin for a minute;Add the lentils, tomatoes and broth and simmer 30 minutes;Finish with lemon
    Slow cooker pulled chicken|d|240|1|440|40|slow cooker,southern,kid friendly,chicken|Chicken thighs:2 lb;Onions:1;Tomato sauce:1 can;Apple cider vinegar:0.25 cup;Honey:2 tbsp;Smoked paprika:1 tbsp;Garlic powder:2 tsp;Sweet potatoes:4|Put everything but the sweet potatoes in the slow cooker;Cook on high for 4 hours;Shred the chicken into the sauce;Serve over baked sweet potatoes
    Fish tacos with slaw|d|25|2|430|32|mexican,fish,tacos,light|Cod fillets:1.5 lb;Corn tortillas:12;Red cabbage:0.5 head;Limes:2;Greek yogurt:0.5 cup;Chili powder:2 tsp;Olive oil:2 tbsp;Cilantro:1 bunch|Slice the cabbage thin and toss with the juice of one lime;Rub the fish with the chili powder and cook in the oil 3 minutes a side;Mix the yogurt with the other lime;Fill the tortillas with fish, slaw, sauce and cilantro
    Vegetable fried rice with egg|ld|20|1|430|15|chinese,rice,eggs,stir fry,kid friendly|Cooked rice:5 cup;Eggs:5;Frozen peas and carrots:2 cup;Green onions:5;Garlic:3 clove;Soy sauce:3 tbsp;Vegetable oil:3 tbsp|Scramble the eggs in a third of the oil and set aside;Fry the rice in the rest of the oil until it crackles, 4 minutes;Add the vegetables and garlic, 3 minutes;Stir in the soy sauce, eggs and green onions
    Stuffed bell peppers|d|50|1|430|30|american,beef,rice,comfort food,low carb|Ground beef:1 lb;Bell peppers:6;Cooked rice:2 cup;Diced tomatoes:1 can;Onions:1;Mozzarella:1 cup;Dried oregano:1 tsp|Heat the oven to 375°F and halve the peppers;Brown the beef with the onion and stir in the rice, tomatoes and oregano;Fill the peppers and top with the cheese;Bake 30 minutes
    Tomato basil white bean pasta|ld|25|1|520|20|italian,pasta,beans,light|Penne:12 oz;Canned white beans:1 can;Cherry tomatoes:4 cup;Garlic:4 clove;Baby spinach:5 oz;Olive oil:3 tbsp;Basil:1 bunch|Cook the penne and save a cup of its water;Cook the tomatoes and garlic in the oil until they burst, 8 minutes;Add the beans, spinach, pasta and a splash of the water;Finish with basil
    Steak, mushrooms and asparagus|d|25|3|560|44|american,beef,low carb,high protein,grill|Sirloin steak:2 lb;Asparagus:1.5 lb;Mushrooms:8 oz;Garlic:3 clove;Olive oil:3 tbsp;Lemons:1|Bring the steak to room temperature and salt it;Sear 4 minutes a side in a hot pan, then rest 5 minutes;Cook the mushrooms and garlic in the pan;Roast or grill the asparagus with the rest of the oil, 8 minutes, and finish with lemon
    Chicken tortilla soup|ld|35|1|400|33|mexican,soup,chicken,spicy,comfort food|Chicken breast:1.25 lb;Canned black beans:1 can;Diced tomatoes:1 can;Frozen corn:1.5 cup;Chicken broth:6 cup;Onions:1;Chili powder:1 tbsp;Corn tortillas:6;Avocados:1;Limes:1;Olive oil:1 tbsp|Soften the onion in the oil with the chili powder;Add the broth, tomatoes and chicken and simmer 18 minutes;Shred the chicken and return it with the beans and corn;Top with toasted tortilla strips, avocado and lime
    Jerk chicken with rice and beans|d|45|2|580|40|caribbean,chicken,spicy,rice,beans|Chicken thighs:2 lb;Jerk seasoning:3 tbsp;White rice:1.5 cup;Canned kidney beans:1 can;Coconut milk:1 can;Green onions:4;Limes:1;Vegetable oil:1 tbsp|Rub the chicken with the oil, jerk seasoning and lime;Roast at 425°F for 35 minutes, to 165°F;Simmer the rice with the coconut milk, beans and a cup of water, covered, 18 minutes;Serve with green onions
    Shrimp and garlic zucchini pasta|d|25|3|470|34|italian,shrimp,pasta,light|Shrimp:1.5 lb;Spaghetti:10 oz;Zucchini:2;Garlic:5 clove;Olive oil:3 tbsp;Lemons:1;Parsley:1 bunch|Cook the spaghetti;Cook the sliced zucchini in half the oil, 5 minutes;Add the rest of the oil, the garlic and shrimp, 4 minutes, until pink;Toss with the pasta, lemon and parsley
    Tofu and green bean curry|d|30|2|460|20|thai,curry,spicy|Firm tofu:14 oz;Green beans:12 oz;Coconut milk:1 can;Red curry paste:3 tbsp;Bell peppers:1;White rice:1.5 cup;Limes:1;Vegetable oil:2 tbsp|Cook the rice;Brown the cubed tofu in the oil;Stir in the curry paste, then the coconut milk;Add the vegetables, simmer 8 minutes and finish with lime
    Mediterranean baked cod|d|30|3|380|35|mediterranean,fish,healthy,low carb,one pan|Cod fillets:1.75 lb;Cherry tomatoes:3 cup;Olives:0.5 cup;Zucchini:2;Garlic:4 clove;Olive oil:3 tbsp;Lemons:1;Parsley:1 bunch|Heat the oven to 400°F;Toss the tomatoes, zucchini, olives and garlic with the oil and roast 12 minutes;Set the cod on top and bake 12 minutes, until it flakes;Finish with lemon and parsley
    Collard greens, black-eyed peas and rice|d|40|1|440|17|soul food,southern,beans,comfort food|Canned black-eyed peas:2 can;Collard greens:2 bunch;White rice:1.5 cup;Onions:1;Garlic:4 clove;Vegetable broth:2 cup;Apple cider vinegar:2 tbsp;Smoked paprika:2 tsp;Olive oil:2 tbsp|Cook the rice;Soften the onion and garlic in the oil with the paprika;Add the sliced greens and broth and cook, covered, 25 minutes;Stir in the peas and vinegar and serve over rice
    Loaded baked sweet potatoes|ld|50|1|420|14|american,beans,comfort food,healthy|Sweet potatoes:4;Canned black beans:2 can;Frozen corn:1 cup;Avocados:1;Salsa:0.75 cup;Limes:1;Cumin:1 tsp|Bake the sweet potatoes at 425°F for 45 minutes;Warm the beans and corn with the cumin;Split the potatoes and fill them;Top with avocado, salsa and lime
    Chicken salad lettuce wraps|l|15|2|330|34|light,low carb,high protein,american|Cooked chicken:1.25 lb;Greek yogurt:0.5 cup;Celery:3 stalk;Grapes:1 cup;Lettuce:1 head;Lemons:1|Chop the chicken, celery and grapes;Mix with the yogurt and lemon;Spoon into lettuce leaves
    Tuna and white bean salad|l|10|1|360|32|fish,mediterranean,light,high protein,beans|Canned tuna:3 can;Canned white beans:2 can;Red onions:0.5;Cherry tomatoes:2 cup;Parsley:1 bunch;Olive oil:3 tbsp;Lemons:1|Drain the tuna and beans;Chop the onion, tomatoes and parsley;Toss everything with the oil and lemon
    Turkey avocado wraps|l|10|2|450|30|american,turkey,kid friendly,light|Sliced turkey:1 lb;Flour tortillas:4;Avocados:2;Lettuce:0.5 head;Tomatoes:2;Mustard:2 tbsp|Mash the avocado onto the tortillas;Layer the turkey, lettuce, tomato and mustard;Roll tight and cut in half
    Quinoa chickpea salad|l|20|1|430|16|mediterranean,healthy,beans,light,salad|Quinoa:1.25 cup;Canned chickpeas:2 can;Cucumbers:1;Bell peppers:1;Parsley:1 bunch;Lemons:2;Olive oil:4 tbsp|Cook the quinoa and let it cool;Chop the vegetables and parsley;Toss with the chickpeas, lemon and oil
    Hummus veggie plates with pita|ls|10|1|400|13|mediterranean,light,kid friendly|Hummus:1.5 cup;Pita bread:4;Cucumbers:1;Carrots:4;Cherry tomatoes:2 cup;Olives:0.5 cup|Warm the pita;Cut the vegetables;Serve with the hummus and olives
    Veggie omelets|bd|15|1|340|23|eggs,low carb,high protein,american|Eggs:10;Bell peppers:1;Baby spinach:4 oz;Onions:0.5;Olive oil:2 tbsp;Cheddar:0.5 cup|Soften the chopped onion and pepper in half the oil, then the spinach;Beat the eggs and cook a quarter at a time in the rest of the oil;Fill with the vegetables and cheese and fold
    Overnight oats with berries|b|10|1|380|17|healthy,kid friendly,light|Rolled oats:2 cup;Milk:2 cup;Greek yogurt:1 cup;Chia seeds:4 tbsp;Frozen berries:2 cup;Honey:2 tbsp|Mix the oats, milk, yogurt and chia in jars;Chill overnight;Top with the berries and honey
    Oatmeal with banana and walnuts|b|10|1|390|11|healthy,comfort food|Rolled oats:2 cup;Bananas:3;Walnuts:0.5 cup;Cinnamon:1 tsp;Oat milk:3 cup|Simmer the oats in the oat milk, 5 minutes;Stir in the cinnamon;Top with sliced banana and walnuts
    Avocado toast with eggs|b|12|2|410|19|eggs,american,light|Eggs:8;Whole grain bread:4 slice;Avocados:2;Lemons:0.5;Cherry tomatoes:1 cup|Toast the bread;Mash the avocado with lemon and spread it;Fry or boil the eggs and set on top with the tomatoes
    Breakfast burritos|b|25|1|520|27|mexican,eggs,beans,kid friendly,high protein|Eggs:8;Canned black beans:1 can;Flour tortillas:4;Cheddar:1 cup;Salsa:0.5 cup;Baby potatoes:0.5 lb;Olive oil:2 tbsp|Dice the potatoes small and fry in the oil until crisp, 12 minutes;Add the beans, then scramble in the eggs;Fill the tortillas with everything and the cheese and salsa;Wrap and freeze any extra
    Greek yogurt parfaits|bs|5|1|300|21|light,high protein,kid friendly|Greek yogurt:4 cup;Granola:1 cup;Fresh berries:2 cup;Honey:2 tbsp|Layer the yogurt, berries and granola;Drizzle with honey
    Sweet potato and black bean hash|b|30|1|360|12|southern,beans,comfort food,one pan|Sweet potatoes:1.5 lb;Canned black beans:1 can;Onions:1;Bell peppers:1;Smoked paprika:2 tsp;Olive oil:3 tbsp;Avocados:1|Dice the sweet potatoes and fry in the oil, covered, 12 minutes;Add the onion, pepper and paprika, 8 minutes;Stir in the beans and top with avocado
    Banana peanut butter smoothies|bs|5|1|380|14|light,kid friendly|Bananas:4;Peanut butter:0.5 cup;Oat milk:4 cup;Rolled oats:0.5 cup;Baby spinach:2 oz|Blend everything until smooth
    Apple slices with almond butter|s|5|1|240|6|light,healthy,kid friendly|Apples:4;Almond butter:0.5 cup;Cinnamon:0.5 tsp|Slice the apples;Serve with the almond butter and a dusting of cinnamon
    Roasted chickpeas|s|35|1|190|8|light,healthy,beans|Canned chickpeas:2 can;Olive oil:2 tbsp;Smoked paprika:1 tsp|Dry the chickpeas well;Toss with the oil and paprika;Roast at 400°F for 30 minutes
    Guacamole and carrots|s|10|1|210|3|mexican,light,low carb|Avocados:3;Limes:1;Red onions:0.25;Cilantro:0.5 bunch;Carrots:1 lb|Mash the avocado with the lime, onion and cilantro;Serve with carrot sticks
    Trail mix|s|5|1|260|8|healthy|Almonds:0.75 cup;Pumpkin seeds:0.5 cup;Raisins:0.5 cup|Mix and divide into small bags
    """
}
