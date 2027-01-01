import SwiftUI

/// Any card that can go on Today, a Compass page or one of the three designs, by id:
/// "card:needsYou" a Today card, "body:drinks" a Body card, "metric:hrv" one number, "tool:breathe" a shortcut.
struct PageCard: Identifiable, Hashable {
    let id: String
    init(_ id: String) { self.id = id }
    init(_ m: HomeModule) { id = "card:" + m.rawValue }

    var module: HomeModule? { id.hasPrefix("card:") ? HomeModule(rawValue: String(id.dropFirst(5))) : nil }
    var body: BodyPageCard? {
        guard id.hasPrefix("body:"), let c = BodyPageCard(rawValue: String(id.dropFirst(5))), PageCard.bodyCards.contains(c) else { return nil }
        return c
    }
    var metric: BodyMetric? { id.hasPrefix("metric:") ? BodyMetric(rawValue: String(id.dropFirst(7))) : nil }
    @MainActor var tool: HubTool? { id.hasPrefix("tool:") ? HubCatalog.tool(String(id.dropFirst(5))) : nil }

    @MainActor var exists: Bool { module != nil || body != nil || metric != nil || tool != nil }
    @MainActor var title: String { module?.title ?? body?.title ?? metric?.name ?? tool?.title ?? "Card" }
    @MainActor var icon: String { module?.icon ?? body?.icon ?? metric?.icon ?? tool?.icon ?? "square" }
    /// Half-width, side by side with the one next to it.
    var small: Bool { id.hasPrefix("tool:") || id.hasPrefix("metric:") }

    /// The Body cards that work on any page.
    static let bodyCards: [BodyPageCard] = [.drinks, .energyCheck, .stressNow, .energyBank, .week, .sleepPlanner, .sleepDebt, .sleepConsistency, .nap,
                                            .caffeine, .calorieRing, .fuel, .meals, .nutritionScore, .micronutrients, .meds, .muscularLoad, .goals, .moodBody, .bioAge, .experiments]

    /// Every tool once (some live both on their own and inside a combined one).
    @MainActor static var tools: [PageCard] {
        var seen = Set<String>()
        return HubCatalog.everyTool.filter { seen.insert($0.id).inserted }.map { PageCard("tool:" + $0.id) }
    }

    /// Everything you can add, in groups. The last group catches any Today card not named in the others.
    @MainActor static var groups: [CardGallery.Group] {
        let named: [(String, [HomeModule])] = [
            ("Your day", [.calmDay, .voyage, .nextThing, .upNext, .todayPlan, .planRitual, .dayCheck, .routine, .energy, .intention, .progress, .tomorrow, .dayReview]),
            ("Tasks and goals", [.pinnedTasks, .weekGoals, .avoided, .promises, .countdown, .weeklyReview]),
            ("People and mail", [.needsYou, .pinnedEmails, .followUps, .keepInTouch, .nextPeople, .teams, .deliveries, .trips, .clashes, .shared]),
            ("The Captain", [.captainReplan, .captainNudge, .captainWeekly, .autopilot]),
            ("Mood and focus", [.checkIn, .forecast, .affirmation, .body, .meds]),
        ]
        let used = Set(named.flatMap(\.1))
        var out = named.map { CardGallery.Group($0.0, $0.1.map { PageCard($0) }) }
        out.append(CardGallery.Group("More", HomeModule.allCases.filter { !used.contains($0) }.map { PageCard($0) }))
        out.append(CardGallery.Group("Body and food", bodyCards.map { PageCard("body:" + $0.rawValue) }))
        out.append(CardGallery.Group("Single numbers", BodyMetric.allCases.map { PageCard("metric:" + $0.rawValue) }))
        out.append(CardGallery.Group("Shortcuts to any tool", tools))
        return out
    }
    /// A page's own parts first, then everything else, each listed once.
    /// The ones most people want, with what each does, above everything else. Each is listed once.
    @MainActor static func popularFirst(_ own: [CardGallery.Item]) -> [CardGallery.Group] {
        let why: [(String, String)] = [
            ("care", "Tap for a glass of water or a dose"), ("card:needsYou", "Mail waiting on a reply from you"),
            ("doneToday", "What you've finished"), ("card:weekGoals", "The few things this week is for"),
            ("card:pinnedTasks", "Today's tasks you pinned"), ("card:checkIn", "How you feel, in one tap"),
            ("card:body", "Sleep, strain and energy"), ("card:tomorrow", "What's first tomorrow"),
        ]
        let all = own + groups.flatMap(\.items)
        let top = why.compactMap { id, note in all.first { $0.id == id }.map { CardGallery.Item(id: $0.id, title: $0.title, icon: $0.icon, note: note) } }
        let used = Set(top.map(\.id))
        return [CardGallery.Group("Most people start with", items: top)]
            + ([CardGallery.Group("Today blocks", items: own)] + groups).map { g in CardGallery.Group(g.title, items: g.items.filter { !used.contains($0.id) }) }
    }

    @MainActor static func gallery(_ title: String, _ own: [CardGallery.Item]) -> [CardGallery.Group] {
        let mine = Set(own.map(\.id))
        return [CardGallery.Group(title, items: own)] + groups.map { g in CardGallery.Group(g.title, items: g.items.filter { !mine.contains($0.id) }) }
    }
}

struct PageCardView: View {
    let card: PageCard
    var body: some View {
        if let m = card.module { m.view }
        else if let b = card.body { PageBodyCard(card: b) }
        else if let m = card.metric { PageMetricTile(metric: m) }
        else if let t = card.tool { PageToolTile(tool: t) }
    }
}

private struct PageToolTile: View {
    let tool: HubTool
    var body: some View {
        NavigationLink { LazyView(tool.page()) } label: {
            HStack(spacing: 10) {
                Image(systemName: tool.icon).foregroundStyle(HubCatalog.colorById[tool.id] ?? DS.Palette.accent).frame(width: 24)
                Text(tool.title).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity)
            .background { PremiumSurface(radius: 16) }
        }
        .buttonStyle(.plain)
    }
}

private struct PageMetricTile: View {
    let metric: BodyMetric
    @State private var engine = BodyEngine.shared
    var body: some View {
        NavigationLink { LazyView(BodyMetricDetailView(metric: metric)) } label: { BodyMetricTile(metric: metric, day: engine.today, days: engine.days) }
            .buttonStyle(.plain)
    }
}

private struct PageBodyCard: View {
    let card: BodyPageCard
    @State private var engine = BodyEngine.shared
    var body: some View {
        switch card {
        case .drinks: DrinksCard()
        case .energyCheck: EnergyCheckCard()
        case .stressNow: StressNowCard(rhr: BodyDash.average(.rhr, days: engine.days, count: 30), hrvNormal: BodyDash.average(.hrv, days: engine.days, count: 30))
        case .energyBank: EnergyBankCard(day: engine.today, days: engine.days)
        case .week: BodyWeekCard(days: engine.days)
        case .sleepPlanner: SleepPlannerCard(days: engine.days)
        case .sleepDebt: SleepDebtCard(days: engine.days, base: BodyPrefs.sleepNeed)
        case .sleepConsistency: SleepConsistencyCard(days: engine.days)
        case .nap: NapAdvisorCard(tide: engine.today?.tide)
        default: other
        }
    }
    @ViewBuilder private var other: some View {
        switch card {
        case .caffeine: CaffeineCurveCard()
        case .nutritionScore: NutritionScoreCard()
        case .meds: BodyMedsCard()
        case .muscularLoad: MuscularLoadCard()
        case .goals: BodyGoalsCard(days: engine.days)
        case .moodBody: MoodBodyCard()
        case .bioAge: BioAgeCard()
        case .experiments: BodyExperimentsCard()
        default: BodyFoodCard(kind: card)
        }
    }
}

/// Add cards: pick as many as you like, search them, and they go where you asked.
struct CardGallery: View {
    struct Item: Identifiable, Hashable { let id: String; let title: String; let icon: String; var note: String? = nil }
    struct Group: Identifiable {
        let title: String
        let items: [Item]
        var id: String { title }
        init(_ title: String, items: [Item]) { self.title = title; self.items = items }
        @MainActor init(_ title: String, _ cards: [PageCard]) { self.init(title, items: cards.map { Item(id: $0.id, title: $0.title, icon: $0.icon) }) }
    }
    let groups: [Group]
    let used: Set<String>
    let add: ([String]) -> Void
    @State private var picked: [String] = []
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { ForEach(groups) { g in section(g) } }
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cards")
                .navigationTitle("Add cards").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button(picked.isEmpty ? "Add" : "Add \(picked.count)") { add(picked); dismiss() }.disabled(picked.isEmpty) }
                }
        }
    }

    @ViewBuilder private func section(_ g: Group) -> some View {
        let free = g.items.filter { i in !used.contains(i.id) && (search.isEmpty || i.title.localizedCaseInsensitiveContains(search)) }
        if !free.isEmpty {
            Section { ForEach(free) { i in row(i) } } header: { Text(g.title) } footer: {
                if g.id == groups.first?.id { Text("A card stays out of the way until it has something to show.") }
            }
        }
    }
    private func row(_ i: Item) -> some View {
        let chosen = picked.contains(i.id)
        return Button { if chosen { picked.removeAll { $0 == i.id } } else { picked.append(i.id) }; Haptics.tap() } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.title)
                        if let note = i.note { Text(note).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
                    }
                } icon: { Image(systemName: i.icon) }.foregroundStyle(DS.Palette.ink)
                Spacer()
                Image(systemName: chosen ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(chosen ? DS.Palette.calm : DS.Palette.accent)
            }
        }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
