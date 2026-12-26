import SwiftUI
import SwiftData

/// The cards that can go on Body's home page. The first group is what it starts with; the rest wait in Add a card.
enum BodyPageCard: String, CaseIterable, Identifiable {
    case move, food, illness, advice, stressNow, recoveryPlan, lifeEvents, energyBank, metrics, timeline, ask, stress, nap,
         workout, week, monthly, drivers, goals, drinks, experiments, weekPlan, recoveryTime
    case quickLog, dayStrip, dials, energyCheck, tools, pages
    case tideDetail, vitals, sleepNight, sleepPlanner, sleepMetrics, sleepConsistency, sleepSchedule, sleepDebt
    case buildWorkout, swellDetail, activity, zones, cardioLoad, muscularLoad, muscleRadar, energyLeft
    case meds, bioAge, paceOfAging, cycle, cycleCoach, moodBody, journal, explainer
    case caffeine, nutritionScore, adaptiveCalories, calorieRing, meals, fuel, netEnergy, micronutrients
    var id: String { rawValue }

    var title: String {
        switch self {
        case .move: "Today's one move"; case .food: "Food (Galley)"; case .illness: "Getting-sick warning"; case .advice: "Advice for today"
        case .stressNow: "Stress right now"; case .recoveryPlan: "Recovery plan"; case .lifeEvents: "Not a normal day"
        case .energyBank: "Energy bank"; case .metrics: "Your numbers"; case .timeline: "Today's timeline"; case .ask: "Ask about my body"
        case .stress: "Stress through the day"; case .nap: "Nap advisor"; case .workout: "Today's workout"; case .week: "This week"
        case .monthly: "Monthly report"; case .drivers: "What drives your recovery"; case .goals: "Body goals"; case .drinks: "Water & caffeine"; case .experiments: "Experiments"
        case .weekPlan: "This week's plan"; case .recoveryTime: "Recovery time"
        case .quickLog: "Quick log"; case .dayStrip: "Last 14 days"; case .dials: "Tide, Swell and Anchor"; case .energyCheck: "Energy check-in"; case .tools: "Every Body tool"; case .pages: "Look closer"
        case .tideDetail: "Recovery in detail"; case .vitals: "Vital signs"; case .sleepNight: "Last night's sleep"; case .sleepPlanner: "Tonight's sleep plan"
        case .sleepMetrics: "Sleep metrics"; case .sleepConsistency: "Sleep consistency"; case .sleepSchedule: "Sleep schedule"; case .sleepDebt: "Sleep debt"
        case .buildWorkout: "Build a workout"; case .swellDetail: "Effort in detail"; case .activity: "Steps and activity"; case .zones: "Heart-rate zones"
        case .cardioLoad: "Cardio load"; case .muscularLoad: "Muscle load"; case .muscleRadar: "Muscle balance"; case .energyLeft: "Energy left today"
        case .meds: "Medications"; case .bioAge: "Body age"; case .paceOfAging: "Pace of aging"; case .cycle: "Cycle"; case .cycleCoach: "Cycle advice"
        case .moodBody: "Mood and body"; case .journal: "Habit impact"; case .explainer: "How the scores work"
        case .caffeine: "Caffeine in your system"; case .nutritionScore: "Nutrition score"; case .adaptiveCalories: "Your real calorie burn"
        case .calorieRing: "Calorie ring"; case .meals: "Today's meals"; case .fuel: "Calories and macros"; case .netEnergy: "Eaten and burned"; case .micronutrients: "Vitamins and minerals"
        }
    }
    var icon: String {
        switch self {
        case .move: "scope"; case .food: "fork.knife"; case .illness: "allergens"; case .advice: "lightbulb"; case .stressNow: "waveform.path.ecg"
        case .recoveryPlan: "calendar.badge.checkmark"; case .lifeEvents: "airplane"; case .energyBank: "battery.75"; case .metrics: "square.grid.2x2"
        case .timeline: "clock"; case .ask: "questionmark.bubble"; case .stress: "chart.xyaxis.line"; case .nap: "bed.double"; case .workout: "figure.run"
        case .week: "calendar"; case .monthly: "calendar.badge.clock"; case .drivers: "arrow.triangle.branch"; case .goals: "target"; case .drinks: "drop.fill"; case .experiments: "flask.fill"
        case .weekPlan: "calendar.badge.checkmark"; case .recoveryTime: "clock.arrow.circlepath"
        case .quickLog: "plus.circle"; case .dayStrip: "calendar.day.timeline.left"; case .dials: "gauge.with.needle"; case .energyCheck: "bolt"; case .tools: "square.grid.3x3"; case .pages: "rectangle.stack"
        case .tideDetail: "water.waves"; case .vitals: "heart.text.square"; case .sleepNight, .sleepMetrics: "moon.zzz"; case .sleepPlanner: "bed.double"
        case .sleepConsistency, .sleepSchedule: "calendar"; case .sleepDebt: "hourglass"
        case .buildWorkout: "dumbbell"; case .swellDetail: "wind"; case .activity: "figure.walk"; case .zones: "heart.circle"; case .cardioLoad: "chart.line.uptrend.xyaxis"
        case .muscularLoad: "figure.strengthtraining.traditional"; case .muscleRadar: "figure.stand"; case .energyLeft: "battery.50"
        case .meds: "pills"; case .bioAge: "person.badge.clock"; case .paceOfAging: "speedometer"; case .cycle, .cycleCoach: "drop.circle"
        case .moodBody: "face.smiling"; case .journal: "checklist"; case .explainer: "info.circle"
        case .caffeine: "cup.and.saucer"; case .nutritionScore: "star.circle"; case .adaptiveCalories: "flame"; case .calorieRing: "circle.dashed"
        case .meals: "list.bullet"; case .fuel: "chart.bar"; case .netEnergy: "scalemass"; case .micronutrients: "leaf"
        }
    }

    /// Only makes sense once Apple Health is connected on this device.
    var needsHealth: Bool {
        switch self {
        case .food, .ask, .experiments, .lifeEvents, .quickLog, .energyCheck, .tools, .pages, .drinks, .buildWorkout, .muscularLoad, .meds, .moodBody, .explainer,
             .caffeine, .nutritionScore, .adaptiveCalories, .calorieRing, .meals, .fuel, .micronutrients: false
        default: true
        }
    }

    enum Group: String, CaseIterable, Identifiable {
        case main = "Main", recovery = "Recovery", sleep = "Sleep", training = "Training", food = "Food and drink", health = "Health and habits"
        var id: String { rawValue }
        var cards: [BodyPageCard] {
            switch self {
            case .main: [.quickLog, .dials, .pages, .dayStrip, .energyCheck, .metrics, .timeline, .week, .advice, .move, .ask, .tools]
            case .recovery: [.tideDetail, .recoveryPlan, .recoveryTime, .energyBank, .energyLeft, .drivers, .stressNow, .stress, .illness, .vitals]
            case .sleep: [.sleepNight, .sleepPlanner, .sleepMetrics, .sleepConsistency, .sleepSchedule, .sleepDebt, .nap]
            case .training: [.buildWorkout, .workout, .weekPlan, .swellDetail, .activity, .zones, .cardioLoad, .muscularLoad, .muscleRadar]
            case .food: [.food, .drinks, .caffeine, .calorieRing, .fuel, .meals, .netEnergy, .nutritionScore, .adaptiveCalories, .micronutrients]
            case .health: [.meds, .bioAge, .paceOfAging, .cycle, .cycleCoach, .moodBody, .journal, .goals, .experiments, .lifeEvents, .monthly, .explainer]
            }
        }
    }

    static let orderKey = "body.today.order", hiddenKey = "body.today.hidden"      // how it was saved before cards could go anywhere
}

/// One thing on Body's home page: a card, a single number ("metric:hrv") or a shortcut to any Keel tool ("tool:breathe").
struct BodyItem: Identifiable, Hashable {
    let id: String
    init(id: String) { self.id = id }
    init(_ c: BodyPageCard) { id = c.rawValue }

    static let key = "body.today.items"

    var card: BodyPageCard? { BodyPageCard(rawValue: id) }
    var metric: BodyMetric? { id.hasPrefix("metric:") ? BodyMetric(rawValue: String(id.dropFirst(7))) : nil }
    @MainActor var tool: HubTool? { id.hasPrefix("tool:") ? HubCatalog.tool(String(id.dropFirst(5))) : nil }
    var isTile: Bool { id.hasPrefix("metric:") || id.hasPrefix("tool:") }
    var needsHealth: Bool { card?.needsHealth ?? id.hasPrefix("metric:") }
    @MainActor var title: String { card?.title ?? metric?.name ?? tool?.title ?? "Card" }
    @MainActor var icon: String { card?.icon ?? metric?.icon ?? tool?.icon ?? "square" }

    /// A card on its own, or small tiles next to each other sharing a grid.
    struct Row: Identifiable {
        var items: [BodyItem]
        var id: String { items.first?.id ?? "" }
        var isTiles: Bool { items.first?.isTile == true }
    }
    static func rows(_ list: [BodyItem], grouped: Bool) -> [Row] {
        var out: [Row] = []
        for i in list {
            if grouped, i.isTile, let last = out.last, last.isTiles { out[out.count - 1].items.append(i) } else { out.append(Row(items: [i])) }
        }
        return out
    }

    static func current(_ raw: String) -> [BodyItem] {
        if raw.isEmpty { return start }
        var seen = Set<String>()
        // A card from a newer Keel on another device is skipped here, not shown as a blank.
        return raw.split(separator: ",").map { BodyItem(id: String($0)) }.filter { ($0.card != nil || $0.isTile) && seen.insert($0.id).inserted }
    }
    /// Look closer is new: a page you'd already arranged gets it once, under the scores. Take it off and it stays off.
    static let offeredKey = "body.pages.offered"
    static func offering(_ raw: String) -> String? {
        guard !raw.isEmpty, raw != "-" else { return nil }
        var list = current(raw)
        guard !list.contains(BodyItem(.pages)) else { return nil }
        let at = list.firstIndex(of: BodyItem(.dials)).map { $0 + 1 } ?? 0
        list.insert(BodyItem(.pages), at: at)
        return encode(list)
    }
    /// "-" is a page you emptied, which isn't the same as one you never changed.
    static func encode(_ list: [BodyItem]) -> String { list.isEmpty ? "-" : list.map(\.id).joined(separator: ",") }

    /// Before you change anything: the scores and quick log first, then the cards as you had them, then the check-in and tools.
    static var start: [BodyItem] {
        let d = UserDefaults.standard
        let first: [BodyPageCard] = [.move, .food, .illness, .advice, .experiments, .stressNow, .recoveryPlan, .lifeEvents, .energyBank, .metrics, .timeline, .ask, .stress, .nap,
                                     .workout, .week, .monthly, .drivers, .goals, .drinks, .weekPlan, .recoveryTime]
        let order = (d.string(forKey: BodyPageCard.orderKey) ?? "").split(separator: ",").compactMap { BodyPageCard(rawValue: String($0)) }.filter { first.contains($0) }
        let hidden = d.string(forKey: BodyPageCard.hiddenKey).map { Set($0.split(separator: ",").map(String.init)) } ?? ["drinks"]     // the quick log covers water
        let middle = (order + first.filter { !order.contains($0) }).filter { !hidden.contains($0.rawValue) }
        return ([.quickLog, .dayStrip, .dials, .pages] + middle + [.energyCheck, .tools]).map { BodyItem($0) }
    }
}

/// The food cards, with today's food.
struct BodyFoodCard: View {
    let kind: BodyPageCard
    @Query private var today: [FoodEntry]
    @State private var health: NutritionFacts?
    @State private var weight: Double?

    init(kind: BodyPageCard) {
        self.kind = kind
        let start = Calendar.current.startOfDay(for: Date())
        _today = Query(filter: #Predicate<FoodEntry> { $0.date >= start }, sort: \FoodEntry.date, order: .reverse)
    }

    var body: some View {
        let totals = today.reduce(NutritionFacts()) { $0 + $1.facts }
        let eaten = health ?? totals
        let protein = NutritionGoals.protein(weightKg: weight)
        VStack(alignment: .leading, spacing: 10) {
            switch kind {
            case .calorieRing: CalorieRingCard(eaten: eaten, proteinGoal: protein)
            case .fuel: FuelGauges(eaten: eaten, proteinGoal: protein)
            case .meals: MealTimeline(today: today)
            case .netEnergy: NetEnergyCard(eaten: eaten.calories ?? 0)
            default: MicronutrientsCard(keel: totals)
            }
        }
        .task {
            weight = await NutritionHealth.weightKg()
            health = await NutritionHealth.todayTotals()
        }
    }
}

/// Add a card to Body: its own cards first, then single numbers and shortcuts.
struct BodyCardGallery: View {
    let used: [BodyItem]
    let add: ([BodyItem]) -> Void

    var body: some View {
        CardGallery(groups: groups, used: Set(used.map(\.id))) { ids in add(ids.map { BodyItem(id: $0) }) }
    }
    private var groups: [CardGallery.Group] {
        var out = BodyPageCard.Group.allCases.map { g in CardGallery.Group(g.rawValue, items: g.cards.map { CardGallery.Item(id: $0.rawValue, title: $0.title, icon: $0.icon) }) }
        out.append(CardGallery.Group("Single numbers", BodyMetric.allCases.map { PageCard("metric:" + $0.rawValue) }))
        out.append(CardGallery.Group("Shortcuts to any tool", PageCard.tools))
        return out
    }
}

/// The page as a list, for bigger changes: drag to reorder, swipe or tap minus to remove, add more.
struct BodyPageCardsEditor: View {
    @AppStorage(BodyItem.key) private var raw = ""
    @State private var adding = false
    var body: some View {
        let items = BodyItem.current(raw)
        List {
            Section {
                ForEach(items) { i in Label(i.title, systemImage: i.icon) }
                    .onMove { from, to in var l = items; l.move(fromOffsets: from, toOffset: to); raw = BodyItem.encode(l) }
                    .onDelete { idx in var l = items; l.remove(atOffsets: idx); raw = BodyItem.encode(l) }
            } footer: { Text("Drag to reorder. Every card can move or go, including your scores and the quick log.") }
            Section { Button("Add cards", systemImage: "plus") { adding = true } }
            Section { Button("Reset to Keel's order", role: .destructive) { reset() } }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Body home page")
        .sheet(isPresented: $adding) { BodyCardGallery(used: items) { raw = BodyItem.encode(items + $0) } }
    }
    private func reset() {
        UserDefaults.standard.removeObject(forKey: BodyPageCard.orderKey)
        UserDefaults.standard.removeObject(forKey: BodyPageCard.hiddenKey)
        raw = ""
    }
}
