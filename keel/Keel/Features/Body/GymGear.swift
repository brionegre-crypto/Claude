import Foundation

// What equipment you have, and what each exercise needs. Pure logic (no screens), so it can be tested on its own.

/// One thing you can train with.
enum Gear: String, Codable, CaseIterable, Identifiable {
    case dumbbells, barbell, rack, bench, ezBar, trapBar, plates, kettlebells, landmine
    case pullupBar, dipBars, rings, suspension, bands, box, stabilityBall, medicineBall, bosu, abWheel, parallettes
    case cable, smith, legPress, hackSquat, legExtension, legCurl, hipMachine, calfMachine, chestPress, pecDeck
    case shoulderPress, rowMachine, preacher, assistedPullup, hyperextension, gluteHam, otherMachines
    case sled, battleRopes, sandbag, strongman, climbingRope, heavyBag, tire
    case treadmill, bike, rower, skiErg, elliptical, stairs, pool, jumpRope

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dumbbells: return "Dumbbells"
        case .barbell: return "Barbell"
        case .rack: return "Squat rack"
        case .bench: return "Bench"
        case .ezBar: return "EZ curl bar"
        case .trapBar: return "Trap bar"
        case .plates: return "Weight plates"
        case .kettlebells: return "Kettlebells"
        case .landmine: return "Landmine or T-bar"
        case .pullupBar: return "Pull-up bar"
        case .dipBars: return "Dip bars"
        case .rings: return "Rings"
        case .suspension: return "Suspension trainer (TRX)"
        case .bands: return "Resistance bands"
        case .box: return "Box or step"
        case .stabilityBall: return "Stability ball"
        case .medicineBall: return "Medicine ball"
        case .bosu: return "Bosu ball"
        case .abWheel: return "Ab wheel"
        case .parallettes: return "Parallettes"
        case .cable: return "Cable machine"
        case .smith: return "Smith machine"
        case .legPress: return "Leg press"
        case .hackSquat: return "Hack squat"
        case .legExtension: return "Leg extension"
        case .legCurl: return "Leg curl"
        case .hipMachine: return "Hip abductor or adductor"
        case .calfMachine: return "Calf raise machine"
        case .chestPress: return "Chest press machine"
        case .pecDeck: return "Pec deck"
        case .shoulderPress: return "Shoulder press machine"
        case .rowMachine: return "Row or pulldown machine"
        case .preacher: return "Preacher bench"
        case .assistedPullup: return "Assisted pull-up and dip"
        case .hyperextension: return "Back extension bench"
        case .gluteHam: return "Glute-ham bench"
        case .otherMachines: return "Other weight machines"
        case .sled: return "Sled"
        case .battleRopes: return "Battle ropes"
        case .sandbag: return "Sandbag"
        case .strongman: return "Strongman (log, yoke, stones)"
        case .climbingRope: return "Climbing rope"
        case .heavyBag: return "Punching bag"
        case .tire: return "Tire and sledgehammer"
        case .treadmill: return "Treadmill"
        case .bike: return "Exercise bike"
        case .rower: return "Rowing machine"
        case .skiErg: return "Ski erg"
        case .elliptical: return "Elliptical"
        case .stairs: return "Stair climber"
        case .pool: return "Pool"
        case .jumpRope: return "Jump rope"
        }
    }

    enum Group: String, CaseIterable, Identifiable {
        case weights = "Free weights", small = "Bars, bands and balls", machines = "Machines", functional = "Functional", cardio = "Cardio"
        var id: String { rawValue }
        var items: [Gear] {
            switch self {
            case .weights: return [.dumbbells, .barbell, .rack, .bench, .ezBar, .trapBar, .plates, .kettlebells, .landmine]
            case .small: return [.pullupBar, .dipBars, .bands, .suspension, .rings, .box, .stabilityBall, .medicineBall, .bosu, .abWheel, .parallettes]
            case .machines: return [.cable, .smith, .legPress, .hackSquat, .legExtension, .legCurl, .hipMachine, .calfMachine, .chestPress, .pecDeck,
                                    .shoulderPress, .rowMachine, .preacher, .assistedPullup, .hyperextension, .gluteHam, .otherMachines]
            case .functional: return [.sled, .battleRopes, .sandbag, .strongman, .climbingRope, .heavyBag, .tire]
            case .cardio: return [.treadmill, .bike, .rower, .skiErg, .elliptical, .stairs, .pool, .jumpRope]
            }
        }
    }

    /// Words a gym's website (or a photo reader) uses for this, all lowercase.
    var words: [String] {
        switch self {
        case .dumbbells: return ["dumbbell", "free weights", "free-weights"]
        case .barbell: return ["barbell", "olympic lifting", "olympic weight", "powerlifting", "deadlift platform", "free weights", "free-weights"]
        case .rack: return ["squat rack", "power rack", "half rack", "power cage", "squat cage"]
        case .bench: return ["weight bench", "bench press", "adjustable bench", "flat bench", "incline bench", "free weights", "free-weights"]
        case .ezBar: return ["ez bar", "ez curl", "ez-bar", "curl bar"]
        case .trapBar: return ["trap bar", "hex bar"]
        case .plates: return ["bumper plate", "weight plates", "plate loaded", "plate-loaded"]
        case .kettlebells: return ["kettlebell"]
        case .landmine: return ["landmine", "t-bar"]
        case .pullupBar: return ["pull-up bar", "pull up bar", "pullup bar", "chin-up bar"]
        case .dipBars: return ["dip bar", "dip station", "power tower", "captain's chair"]
        case .rings: return ["gymnastic rings", "gymnastics rings"]
        case .suspension: return ["trx", "suspension train"]
        case .bands: return ["resistance band"]
        case .box: return ["plyo box", "plyometric box", "jump box", "aerobic step"]
        case .stabilityBall: return ["stability ball", "exercise ball", "swiss ball"]
        case .medicineBall: return ["medicine ball", "wall ball", "slam ball"]
        case .bosu: return ["bosu"]
        case .abWheel: return ["ab wheel", "ab roller"]
        case .parallettes: return ["parallette"]
        case .cable: return ["cable machine", "cable crossover", "cable tower", "functional trainer", "lat pulldown"]
        case .smith: return ["smith machine"]
        case .legPress: return ["leg press"]
        case .hackSquat: return ["hack squat"]
        case .legExtension: return ["leg extension"]
        case .legCurl: return ["leg curl", "hamstring curl"]
        case .hipMachine: return ["hip abduct", "hip adduct", "abductor", "adductor"]
        case .calfMachine: return ["calf raise", "calf machine"]
        case .chestPress: return ["chest press"]
        case .pecDeck: return ["pec deck", "pec fly", "chest fly"]
        case .shoulderPress: return ["shoulder press"]
        case .rowMachine: return ["seated row", "lat pulldown", "hammer strength", "high row", "low row"]
        case .preacher: return ["preacher"]
        case .assistedPullup: return ["assisted pull", "assisted dip", "assisted chin"]
        case .hyperextension: return ["back extension", "hyperextension", "roman chair"]
        case .gluteHam: return ["glute ham", "glute-ham", "ghd"]
        case .otherMachines: return ["strength machine", "weight machine", "circuit machine", "selectorized", "strength equipment", "resistance machine", "hammer strength", "life fitness", "matrix fitness"]
        case .sled: return ["prowler", "sled", "indoor turf", "turf area"]
        case .battleRopes: return ["battle rope"]
        case .sandbag: return ["sandbag"]
        case .strongman: return ["strongman", "atlas stone", "log press", "yoke"]
        case .climbingRope: return ["climbing rope", "rope climb"]
        case .heavyBag: return ["heavy bag", "punching bag", "boxing bag"]
        case .tire: return ["tire flip", "sledgehammer"]
        case .treadmill: return ["treadmill", "cardio equipment", "cardio machine"]
        case .bike: return ["stationary bike", "exercise bike", "spin bike", "indoor cycling", "peloton", "assault bike", "air bike", "cardio equipment", "cardio machine"]
        case .rower: return ["rowing machine", "rower", "concept2", "concept 2"]
        case .skiErg: return ["skierg", "ski erg"]
        case .elliptical: return ["elliptical", "cardio equipment", "cardio machine"]
        case .stairs: return ["stair climber", "stairmaster", "stair master", "stairclimber", "stair machine"]
        case .pool: return ["swimming pool", "lap pool", "indoor pool", "outdoor pool", "aquatic", "heated pool"]
        case .jumpRope: return ["jump rope", "skipping rope"]
        }
    }

    /// Everything named in a page or a list. Longest useful match only needs to appear once.
    static func found(in text: String) -> Set<Gear> {
        let t = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return Set(allCases.filter { g in g.words.contains(where: { startsWord($0, in: t) }) })
    }
}

/// Is `word` in the text at the start of a word? ("rower" isn't in "grower", "ring " isn't in "hamstring ".)
func startsWord(_ word: String, in text: String) -> Bool {
    var from = text.startIndex
    while let r = text.range(of: word, range: from..<text.endIndex) {
        if r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter { return true }
        from = r.upperBound
    }
    return false
}

/// What an exercise needs. The library only says "Machine" or "Other", so the name settles which one.
enum GearNeeds {
    static func of(name: String, equipment: String) -> Set<Gear> {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains(where: { n.contains($0) }) }
        var out: Set<Gear> = []
        switch equipment {
        case "Barbell":
            out.insert(.barbell)
            if has("landmine", "t-bar", "long bar") { out.insert(.landmine) }
            if has("ez bar", "ez-bar") { out.remove(.barbell); out.insert(.ezBar) }
            if n.hasPrefix("smith") { out = [.smith] }
            if has("preacher") { out.insert(.preacher) }
            if has("bench", "skull crusher", "hip thrust", "incline", "decline", "seated", "lying", "pullover", "guillotine", "neck press", "jm press", "seal row", "board press"),
               !has("stiff") { out.insert(.bench) }
            let squat = has("squat") && !has("landmine", "zercher", "hack squat", "jefferson")
            if squat || has("bench press", "rack pull", "pin press", "guillotine", "board press", "off pins", "anderson") { out.insert(.rack) }
            if has("box squat", "step-up", "step up", "block") { out.insert(.box) }
            if has("band") { out.insert(.bands) }
            if has("bodyweight flyes") { out = [.ezBar] }
        case "Trap bar": out.insert(.trapBar)
        case "Plate": out.insert(.plates)
        case "Dumbbell":
            out.insert(.dumbbells)
            if has("preacher") { out.insert(.preacher) }
            else if has("bench", "incline", "decline", "fly", "concentration", "bulgarian", "hip thrust", "lying", "prone", "pullover", "supine", "tate"),
                    !has("rear delt fly", "reverse fly", "floor") { out.insert(.bench) }
            if has("step-up", "step up", "box") { out.insert(.box) }
        case "Kettlebell":
            out.insert(.kettlebells)
            if has("bench") { out.insert(.bench) }
        case "Band":
            out.insert(.bands)
            if has("pull-up", "pull up", "chin-up") { out.insert(.pullupBar) }
        case "Cable":
            out.insert(.cable)
            if has("preacher") { out.insert(.preacher) }
            if has("bench", "incline", "lying") { out.insert(.bench) }
            if has("bosu") { out.insert(.bosu) }
        case "Machine": out.insert(machine(n))
        case "Bodyweight": out = bodyweight(n)
        case "Cardio": if let g = cardio(n) { out.insert(g) }
        case "Mobility", "Yoga":
            if has("band"), !has("it band") { out.insert(.bands) }
            if has("dead hang", "bar hang", "handed hang") { out.insert(.pullupBar) }
        default: out = other(n)
        }
        return out
    }

    private static func machine(_ n: String) -> Gear {
        func has(_ words: String...) -> Bool { words.contains(where: { n.contains($0) }) }
        if has("smith") { return .smith }
        if has("sled") { return .sled }
        if has("assault bike", "air bike") { return .bike }
        if has("rowing machine") { return .rower }
        if has("captain") { return .dipBars }
        if has("assisted") { return .assistedPullup }
        if has("leg press", "calf press") { return .legPress }
        if has("hack squat") { return .hackSquat }
        if has("leg extension") { return .legExtension }
        if has("leg curl") { return .legCurl }
        if has("abduction", "adduction", "abductor", "adductor") { return .hipMachine }
        if has("calf") { return .calfMachine }
        if has("pec deck", "butterfly", "machine fly") { return .pecDeck }
        if has("shoulder press", "overhead press") { return .shoulderPress }
        if has("chest press", "bench press") { return .chestPress }
        if has("preacher") { return .preacher }
        if has("back extension", "hyperextension") { return .hyperextension }
        if has("glute ham", "glute-ham", "ghd") { return .gluteHam }
        if has("row", "pulldown") { return .rowMachine }
        return .otherMachines
    }

    private static func bodyweight(_ n: String) -> Set<Gear> {
        func has(_ words: String...) -> Bool { words.contains(where: { n.contains($0) }) }
        var out: Set<Gear> = []
        if has("no hyperextension bench") { return [] }
        if has("pull-up", "pullup", "pull up", "chin-up", "chin up", "chin/", "hanging", "toes to bar", "toes-to-bar", "muscle-up", "muscle up", "front lever", "back lever", "skin the cat", "dead hang", "inverted row", "australian") {
            out.insert(.pullupBar)
        }
        if n == "dip" || has("dips - ", "chest dip", "straight-bar dip", "parallel bar", "l-sit") && !has("pull-up") { out.insert(.dipBars) }
        if has("bench dip", "flat bench", "bench jump", "bench hop", "decline crunch", "decline oblique", "decline reverse", "decline sit") { out.insert(.bench) }
        if has("box", "step-up", "step up", "step-down", "depth jump") { out.insert(.box) }
        if has("ab wheel") { out.insert(.abWheel) }
        if has("back extension", "hyperextension") { out.insert(.hyperextension) }
        if has("glute-ham raise", "glute ham raise") && !has("floor") { out.insert(.gluteHam) }
        if has("rope climb") { out.insert(.climbingRope) }
        if has("dumbbell") { out.insert(.dumbbells) }
        if has("planche", "tuck planche") && has("parallette") { out.insert(.parallettes) }
        if has("ball") && !has("ball of") { out.insert(.stabilityBall) }
        return out
    }

    private static func cardio(_ n: String) -> Gear? {
        func has(_ words: String...) -> Bool { words.contains(where: { n.contains($0) }) }
        if has("treadmill", "assault runner") { return .treadmill }
        if has("on water", "stair sprint") { return nil }
        if has("bag work") { return .heavyBag }
        if has("step aerobics") { return .box }
        if has("bike", "spin", "recumbent", "cycling, stationary") { return .bike }
        if has("row") { return .rower }
        if has("ski erg", "skierg") { return .skiErg }
        if has("elliptical") { return .elliptical }
        if has("stairmaster", "stair climber", "stair machine", "step mill", "stepmill", "stair") { return .stairs }
        if has("swim", "pool", "aqua", "water") { return .pool }
        if has("jump rope", "rope jump", "double under", "double-under", "skipping") { return .jumpRope }
        if has("battle rope") { return .battleRopes }
        if has("sled") { return .sled }
        return nil
    }

    private static func other(_ n: String) -> Set<Gear> {
        func has(_ words: String...) -> Bool { words.contains(where: { n.contains($0) }) }
        var out: Set<Gear> = []
        if has("sled ", "prowler", "backward drag", "forward drag") { out.insert(.sled) }
        if has("battle rope", "battling rope") { out.insert(.battleRopes) }
        if has("rope climb", "london bridge") { out.insert(.climbingRope) }
        if has("jump rope") { out.insert(.jumpRope) }
        if has("sandbag") { out.insert(.sandbag) }
        if has("atlas", "yoke", "log ", "keg", "stone", "rickshaw", "car deadlift", "conan", "axle", "circus", "crucifix", "chain") { out.insert(.strongman) }
        if has("tire", "sledgehammer") { out.insert(.tire) }
        if has("heavy bag", "punching") { out.insert(.heavyBag) }
        if has("medicine", "wall ball", "slam ball", "ball slam", "chest throw", "overhead throw", "scoop throw", "chest push", "backward med") { out.insert(.medicineBall) }
        else if has("swiss", "stability ball", "exercise ball", "physioball", "weighted ball", "ball squeeze", "ball leg curl", "stir the pot", "downward facing balance") { out.insert(.stabilityBall) }
        if has("bosu", "balance board") { out.insert(.bosu) }
        if has("suspen", "trx", "with straps") { out.insert(.suspension) }
        if startsWord("ring", in: n) { out.insert(.rings) }
        if has("ab roller", "ab wheel") { out.insert(.abWheel) }
        if has("plate", "wrist roller", "otis-up") { out.insert(.plates) }
        if has("band") { out.insert(.bands) }
        if has("chin", "pull-up", "pull up", "muscle up", "muscle-up", "mid row") { out.insert(.pullupBar) }
        if has("donkey calf") { out.insert(.calfMachine) }
        if has("parallel bar", "weighted dip") { out.insert(.dipBars) }
        if has("bench dip", "bench sprint") { out.insert(.bench) }
        if has("drop push", "box", "depth jump", "platform", "depth leap") { out.insert(.box) }
        // "Weighted …" with nothing else named: something to hold.
        if has("weighted") && out.isEmpty { out.insert(.dumbbells) }
        if has("neck resistance") && out.isEmpty { out.insert(.plates) }
        return out
    }
}

/// A place you train, with what it has.
struct Gym: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var gear: [String]
    var address: String?
    var latitude: Double?
    var longitude: Double?
    var website: String?
    var kind: String?           // GymKind, when known
    var outdoor: Bool?
    var placeName: String?      // its name on the map, if you called it something else
    var shared: Bool?           // your list is in Keel's shared gym list

    var items: Set<Gear> {
        get { Set(gear.compactMap { Gear(rawValue: $0) }) }
        set { gear = Gear.allCases.filter { newValue.contains($0) }.map(\.rawValue) }
    }
}

/// A sensible starting list for a kind of gym, before you check it against the real one.
enum GymKind: String, CaseIterable, Identifiable {
    case big, budget, strength, functional, hotel, home, yoga, boxing
    var id: String { rawValue }
    var label: String {
        switch self {
        case .big: return "Large gym"
        case .budget: return "Budget gym"
        case .strength: return "Barbell or powerlifting gym"
        case .functional: return "CrossFit or functional gym"
        case .hotel: return "Hotel or apartment gym"
        case .home: return "Home gym"
        case .yoga: return "Yoga or Pilates studio"
        case .boxing: return "Boxing gym"
        }
    }
    var gear: Set<Gear> {
        switch self {
        case .big:
            return Set(Gear.allCases).subtracting([.strongman, .climbingRope, .heavyBag, .tire, .pool, .rings, .parallettes, .sandbag])
        case .budget:
            // No free barbells or squat racks: a Smith machine instead.
            return [.dumbbells, .bench, .ezBar, .smith, .cable, .legPress, .legExtension, .legCurl, .hipMachine, .calfMachine, .chestPress, .pecDeck, .shoulderPress,
                    .rowMachine, .preacher, .assistedPullup, .hyperextension, .otherMachines, .pullupBar, .dipBars, .stabilityBall, .bands, .box,
                    .treadmill, .bike, .elliptical, .stairs, .rower]
        case .strength:
            return [.barbell, .rack, .bench, .ezBar, .trapBar, .plates, .dumbbells, .kettlebells, .landmine, .pullupBar, .dipBars, .bands, .box, .cable,
                    .hyperextension, .gluteHam, .sled, .rower, .bike]
        case .functional:
            return [.barbell, .rack, .bench, .plates, .dumbbells, .kettlebells, .pullupBar, .dipBars, .rings, .bands, .box, .medicineBall, .abWheel, .parallettes, .gluteHam,
                    .sled, .sandbag, .climbingRope, .rower, .bike, .skiErg, .jumpRope, .landmine]
        case .hotel: return [.dumbbells, .bench, .stabilityBall, .cable, .treadmill, .bike, .elliptical]
        case .home: return [.dumbbells, .bench, .bands, .kettlebells]
        case .yoga: return [.bands, .stabilityBall, .kettlebells]
        case .boxing: return [.heavyBag, .jumpRope, .medicineBall, .dumbbells, .kettlebells, .pullupBar, .battleRopes, .tire]
        }
    }

    /// A best guess from the gym's name. Only a starting point: every item can be changed.
    static func guess(_ name: String) -> GymKind {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains(where: { n.contains($0) }) }
        if has("planet fitness", "crunch", "blink fitness", "puregym", "the gym group", "youfit") { return .budget }
        if has("crossfit", "f45", "orangetheory", "functional", "hyrox", "burn boot camp", "barry's") { return .functional }
        if has("barbell", "powerlifting", "iron", "strength") { return .strength }
        if has("boxing", "mma", "kickbox", "jiu", "9round", "ufc gym", "rumble") { return .boxing }
        if has("yoga", "pilates", "barre", "solidcore") { return .yoga }
        if has("hotel", "inn", "suites", "apartment", "resort") && !has("fitness inn") { return .hotel }
        if has("home", "garage") { return .home }
        return .big
    }
}

/// Changes to a workout before you start it, kept as plain functions so they can be tested.
enum WorkoutEdit {
    /// The closest exercise that works the same main muscle with what you have. Skips ones already in the workout.
    static func swapScore(primary: [String], secondary: [String], of p: [String], _ s: [String]) -> Int {
        guard let main = p.first, primary.contains(main) else { return 0 }
        var score = primary.first == main ? 10 : 5
        score += Set(primary).intersection(p).count * 2
        score += Set(secondary).intersection(s).count
        return score
    }
}
