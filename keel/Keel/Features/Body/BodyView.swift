import SwiftUI
import Charts

enum BodyStyle {
    static let tide = Color(red: 0.16, green: 0.62, blue: 0.80)      // sea blue
    static let swell = Color(red: 0.98, green: 0.52, blue: 0.36)     // breaking-wave coral
    static let anchor = Color(red: 0.42, green: 0.40, blue: 0.86)    // night indigo
    static func stressColor(_ v: Int?) -> Color {
        switch v { case 0: Color(red: 0.36, green: 0.75, blue: 0.62); case 1: .orange; case 2: .red; default: Color.gray.opacity(0.18) }
    }
}

/// A ring with a number in the middle.
struct ScoreRing: View {
    let title: String
    let value: Int?
    let max: Int
    let color: Color
    var suffix = ""
    var size: CGFloat = 92

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(color.opacity(0.16), lineWidth: size * 0.11)
                Circle().trim(from: 0, to: CGFloat(Swift.min(1, Double(value ?? 0) / Double(max))))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth(duration: 0.6), value: value)
                VStack(spacing: 0) {
                    Text(value.map { "\($0)" } ?? "–").font(.system(size: size * 0.28, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    if !suffix.isEmpty { Text(suffix).font(.system(size: size * 0.12, weight: .semibold)).foregroundStyle(.secondary) }
                }
            }
            .frame(width: size, height: size)
            Text(title).font(DS.Font.caption.weight(.semibold)).foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value.map { "\($0)\(suffix == "%" ? " percent" : "")" } ?? "no data")")
    }
}

// MARK: - Today card

struct BodyTodayCard: View {
    @State private var engine = BodyEngine.shared
    var body: some View {
        NavigationLink { LazyView(BodyView()) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Body", systemImage: "water.waves").font(DS.Font.headline)
                    Spacer()
                    if engine.loading { ProgressView().controlSize(.small) }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                if !BodyHealth.available {
                    if let s = BodyScores.fromYourIPhone() {
                        HStack(spacing: 0) {
                            ScoreRing(title: "Tide", value: s.tide, max: 100, color: BodyStyle.tide, suffix: "%", size: 64).frame(maxWidth: .infinity)
                            ScoreRing(title: "Swell", value: s.swell, max: 100, color: BodyStyle.swell, size: 64).frame(maxWidth: .infinity)
                            ScoreRing(title: "Anchor", value: s.anchor, max: 100, color: BodyStyle.anchor, size: 64).frame(maxWidth: .infinity)
                        }
                        Text("From your iPhone. " + BodyEngine.advice(s.tide)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                    } else {
                        Text("Body tracking uses Apple Health on your iPhone. Today's scores show here once your iPhone has them.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                } else if !engine.connected {
                    Text("See how recovered you are, how hard your body worked and how well you slept. Tap to connect Apple Health.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                } else {
                    let t = engine.today
                    HStack(spacing: 0) {
                        ScoreRing(title: "Tide", value: t?.tide, max: 100, color: BodyStyle.tide, suffix: "%", size: 64).frame(maxWidth: .infinity)
                        ScoreRing(title: "Swell", value: t?.swell, max: 100, color: BodyStyle.swell, size: 64).frame(maxWidth: .infinity)
                        ScoreRing(title: "Anchor", value: t?.anchor, max: 100, color: BodyStyle.anchor, size: 64).frame(maxWidth: .infinity)
                    }
                    Text(BodyEngine.advice(t?.tide)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                }
            }
            .padding(DS.Space.m)
            .background { PremiumSurface() }
        }
        .buttonStyle(.plain)
        .task { await engine.refresh() }
    }
}

// MARK: - Body screen

struct BodyView: View {
    @State private var engine = BodyEngine.shared
    @State private var journalTick = 0
    @AppStorage(BodyPrefs.needKey) private var need = 8.0
    @AppStorage(BodyPrefs.morningKey) private var morning = true
    @State private var extras = HealthExtras.last ?? HealthExtras()       // last numbers at once, no pop-in
    @AppStorage("body.page") private var pageRaw = BodyPage.today.rawValue
    @State private var selectedDay: Date?
    @AppStorage(BodyItem.key) private var itemsRaw = ""
    @State private var arranging = false
    @State private var addingCard = false
    @State private var insertAt: Int?
    @State private var logDose = false
    @State private var logDest: BodyLogDest?

    enum BodyLogDest: Hashable { case symptoms, bp, sore, prn, fasting }

    /// The page shown: a hidden page falls back to the first visible one (Customize → Body).
    private var page: Binding<BodyPage> {
        Binding(get: {
            let p = BodyPage(rawValue: pageRaw) ?? .today
            return Custom.bodyHidden.contains(p.rawValue) ? (BodyPage.visible.first ?? .today) : p
        }, set: { pageRaw = $0.rawValue })
    }
    private var live: Bool { BodyHealth.available && engine.connected }
    private var isToday: Bool { selectedDay == nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DS.Space.m, pinnedViews: [.sectionHeaders]) {
                if !BodyHealth.available { iPhoneScores }
                Section {
                    Group {
                        switch page.wrappedValue {
                        case .today: todayPage
                        case .food: BodyFoodPage()
                        case .sleep: sleepPage
                        case .effort: effortPage
                        case .health: healthPage
                        case .habits: habitsPage
                        }
                    }
                    .transition(.opacity)            // a quick fade (sliding a whole page of cards cost frames)
                } header: {
                    BodyPageBar(page: page)
                }
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.bottom, DS.Space.l)
            .animation(.easeOut(duration: 0.16), value: pageRaw)
        }
        .scrollEdgeEffectStyle(.hard, for: .top)          // cards stop cleanly under the page tabs (they ghosted under the title)
        .premiumBackground(BodyStyle.tide)
        .navigationTitle(ChartNames.title("body", fallback: "Body"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { logMenu }
            ToolbarItem(placement: .topBarTrailing) { PageSettingsButton(page: .body) }      // tap: Body's settings; hold: all of Keel's
        }
        .sheet(isPresented: $logDose) { LogDoseSheet() }
        .sheet(isPresented: $addingCard) {
            BodyCardGallery(used: BodyItem.current(itemsRaw)) { new in
                var list = BodyItem.current(itemsRaw)
                list.insert(contentsOf: new, at: min(insertAt ?? list.count, list.count))
                save(list)
            }
        }
        .onChange(of: pageRaw) { arranging = false }
        .navigationDestination(item: $logDest) { d in
            switch d {
            case .symptoms: SymptomsView()
            case .bp: BloodPressureView()
            case .sore: BodyMapView()
            case .prn: PRNView()
            case .fasting: FastingView()
            }
        }
        .refreshable { await engine.refresh(force: true); if engine.connected { extras = await HealthExtras.cached(force: true) } }
        .task {
            if !Custom.bodyStartApplied, let start = UserDefaults.standard.string(forKey: Custom.bodyStartKey), !start.isEmpty, BodyPage(rawValue: start) != nil {
                Custom.bodyStartApplied = true; pageRaw = start             // once per launch, so switching tabs keeps your place
            }
            if !UserDefaults.standard.bool(forKey: BodyItem.offeredKey) {
                UserDefaults.standard.set(true, forKey: BodyItem.offeredKey)
                if let with = BodyItem.offering(itemsRaw) { itemsRaw = with }
            }
            await engine.refresh()
            if engine.connected {
                let x = await HealthExtras.cached()
                if HealthExtras.changed(extras, x) { extras = x }          // redraw only when something changed
            }
        }
    }

    /// One menu for everything you might log, plus jumping between pages.
    private var logMenu: some View {
        Menu {
            Section("Log") {
                Button("Medication dose", systemImage: "pills.fill") { logDose = true }
                Button("As-needed medicine", systemImage: "cross.case.fill") { logDest = .prn }
                Button("Symptom", systemImage: "thermometer.medium") { logDest = .symptoms }
                Button("Blood pressure", systemImage: "heart.text.square.fill") { logDest = .bp }
                Button("Sore spot", systemImage: "figure.stand") { logDest = .sore }
                Button("Fast", systemImage: "timer") { logDest = .fasting }
            }
            if page.wrappedValue == .today {
                Section("This page") {
                    Button("Add a card", systemImage: "plus.rectangle.on.rectangle") { insertAt = nil; addingCard = true }
                    Button("Edit page", systemImage: "arrow.up.arrow.down") { withAnimation(DS.spring) { arranging = true } }
                }
            }
            Section("Go to") {
                ForEach(BodyPage.visible) { p in
                    Button(p.rawValue, systemImage: p.icon) { withAnimation(.smooth) { pageRaw = p.rawValue } }
                }
                NavigationLink { LazyView(BodyCustomizeView()) } label: { Label("Customize Body…", systemImage: "slider.horizontal.3") }
            }
            if live {
                Button("Refresh from Apple Health", systemImage: "arrow.clockwise") {
                    Task { await engine.refresh(force: true); extras = await HealthExtras.cached(force: true) }
                }
            }
        } label: {
            Label("Log", systemImage: "plus.circle.fill").symbolRenderingMode(.hierarchical)
        }
        .accessibilityLabel("Log or go to")
    }

    @ViewBuilder private var iPhoneScores: some View {
        // On Mac and iPad: today's scores from your iPhone.
        if let sc = BodyScores.fromYourIPhone() {
            HStack(spacing: 0) {
                ScoreRing(title: "Tide", value: sc.tide, max: 100, color: BodyStyle.tide, suffix: "%").frame(maxWidth: .infinity)
                ScoreRing(title: "Swell", value: sc.swell, max: 100, color: BodyStyle.swell).frame(maxWidth: .infinity)
                ScoreRing(title: "Anchor", value: sc.anchor, max: 100, color: BodyStyle.anchor).frame(maxWidth: .infinity)
            }
            Text("From your iPhone. " + BodyEngine.advice(sc.tide)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
        } else {
            Text("Recovery, effort and sleep scores come from Apple Health on your iPhone and show here once it has them.")
                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    /// Your cards, in your order. Nothing is fixed: the scores, quick log and tools are cards like the rest.
    @ViewBuilder private var todayPage: some View {
        let all = BodyItem.current(itemsRaw)
        let shown = all.filter { item in live || !item.needsHealth }
        let statusAfter = live ? "dials" : "quickLog"
        if arranging { arrangeBar }
        if !shown.contains(where: { $0.id == statusAfter }) { bodyStatus }
        ForEach(BodyItem.rows(shown, grouped: !arranging)) { row in
            if arranging, let item = row.items.first { arranged(item, in: shown) } else { rowView(row) }
            if row.items.contains(where: { $0.id == statusAfter }) { bodyStatus }
        }
        if itemsRaw.isEmpty && !live { DrinksCard() }
        if !arranging { pageButtons }
    }

    /// Loading, "learning your normal", or the card that connects Apple Health.
    @ViewBuilder private var bodyStatus: some View {
        if live {
            if engine.loading { ProgressView("Reading Apple Health…").font(DS.Font.caption).frame(maxWidth: .infinity) }
            if t?.calibrating ?? true {
                Label("Learning your normal: Tide gets accurate after about 5 nights with your Apple Watch.", systemImage: "hourglass")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            if !engine.loading, engine.days.suffix(3).allSatisfy({ !$0.hasSleep && $0.hrv == nil && $0.swell == 0 }) { noDataCard }
        } else if BodyHealth.available { connectCard }
    }

    private var pageButtons: some View {
        HStack(spacing: 10) {
            Button { insertAt = nil; addingCard = true } label: { Label("Add a card", systemImage: "plus").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("body.addCard")
            Button { withAnimation(DS.spring) { arranging = true }; Haptics.tap() } label: { Label("Edit page", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("body.editPage")
        }
        .buttonStyle(.bordered).controlSize(.large).font(DS.Font.caption)
    }

    private var arrangeBar: some View {
        HStack {
            Text("Move, add or remove any card").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            Spacer()
            Button("Add") { insertAt = 0; addingCard = true }.buttonStyle(.bordered)
            Button("Done") { withAnimation(DS.spring) { arranging = false }; Haptics.success() }.buttonStyle(.borderedProminent).tint(BodyStyle.tide)
        }
    }

    private func arranged(_ item: BodyItem, in shown: [BodyItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardArrangeBar(title: item.title, icon: item.icon,
                           up: shown.first == item ? nil : { shift(item, -1, shown) }, down: shown.last == item ? nil : { shift(item, 1, shown) },
                           add: { insertAt = (BodyItem.current(itemsRaw).firstIndex(of: item) ?? 0) + 1; addingCard = true },
                           remove: { save(BodyItem.current(itemsRaw).filter { $0 != item }) })
            rowView(BodyItem.Row(items: [item])).allowsHitTesting(false).frame(maxHeight: 200, alignment: .top).clipped()
        }
        .cardArrangeFrame()
        .draggable("body:" + item.id) { Label(item.title, systemImage: item.icon).padding(12).background(.regularMaterial, in: Capsule()) }
        .dropDestination(for: String.self) { ids, _ in dropped(ids, on: item) }
    }

    private func save(_ list: [BodyItem]) { withAnimation(DS.spring) { itemsRaw = BodyItem.encode(list) }; Haptics.tap() }
    /// Swaps with the neighbour you can see (cards that need Apple Health may be out of sight in between).
    private func shift(_ item: BodyItem, _ by: Int, _ shown: [BodyItem]) {
        var list = BodyItem.current(itemsRaw)
        guard let i = shown.firstIndex(of: item), shown.indices.contains(i + by),
              let from = list.firstIndex(of: item), let to = list.firstIndex(of: shown[i + by]) else { return }
        list.remove(at: from)
        list.insert(item, at: to)
        save(list)
    }
    private func dropped(_ ids: [String], on item: BodyItem) -> Bool {
        guard let id = ids.first, id.hasPrefix("body:") else { return false }
        let moving = BodyItem(id: String(id.dropFirst(5)))
        var list = BodyItem.current(itemsRaw)
        guard moving != item, let from = list.firstIndex(of: moving), let to = list.firstIndex(of: item) else { return false }
        list.remove(at: from)
        list.insert(moving, at: to)
        save(list)
        return true
    }

    @ViewBuilder private func rowView(_ row: BodyItem.Row) -> some View {
        if row.isTiles {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(row.items) { i in
                    if let m = i.metric {
                        NavigationLink { LazyView(BodyMetricDetailView(metric: m)) } label: { BodyMetricTile(metric: m, day: t, days: engine.days) }.buttonStyle(.plain)
                    } else if let tool = i.tool {
                        NavigationLink { LazyView(tool.dest()) } label: { linkTile(tool.title, tool.icon, BodyStyle.tide) }.buttonStyle(.plain)
                    }
                }
            }
        } else if let c = row.items.first?.card { todayCard(c) }
    }

    @ViewBuilder private func todayCard(_ c: BodyPageCard) -> some View {
        switch c {
        case .move: if PaletteCache.look == .chart && isToday { ConditionWaypoint(text: BodyEngine.advice(t?.tide)) }
        case .food: if isToday { GalleyCard { withAnimation(DS.spring) { page.wrappedValue = .food } } }
        case .illness: if isToday { IllnessWarningCard(days: engine.days).metricInfo("illness") }
        case .advice: if isToday { adviceCard }
        case .stressNow: if isToday { StressNowCard(rhr: BodyDash.average(.rhr, days: engine.days, count: 30), hrvNormal: BodyDash.average(.hrv, days: engine.days, count: 30)) }
        case .recoveryPlan: if isToday { RecoveryPlanCard(tide: t?.tide) }
        case .lifeEvents: if isToday { LifeEventsCard(day: Date()) }
        case .energyBank: EnergyBankCard(day: t, days: engine.days)
        case .metrics: BodyMetricsGrid(day: t, days: engine.days)
        case .timeline: BodyTimelineCard(day: t, date: t?.day ?? Date())
        case .ask:
            NavigationLink { LazyView(AskBodyView()) } label: {
                Label("Ask about my body", systemImage: "questionmark.bubble").font(DS.Font.headline).frame(maxWidth: .infinity, alignment: .leading).bodyCard()
            }
            .buttonStyle(.plain)
        case .stress: stressCard
        case .nap: if isToday { NapAdvisorCard(tide: t?.tide).metricInfo("sleepDebt") }
        case .workout: if isToday { WorkoutPickCard(tide: t?.tide, swell: t?.swell ?? 0) }
        case .week: BodyWeekCard(days: engine.days)
        case .monthly: NavigationLink { LazyView(MonthlyBodyReportView()) } label: { linkTile("Monthly report", "calendar.badge.clock", BodyStyle.tide) }.buttonStyle(.plain)
        case .drivers: RecoveryDriversCard(days: engine.days).metricInfo("tide")
        case .goals: BodyGoalsCard(days: engine.days)
        case .drinks: DrinksCard()
        case .experiments: BodyExperimentsCard()
        case .weekPlan: if isToday { WeekPlanCard(days: engine.days) }
        case .recoveryTime: if isToday { RecoveryTimeCard(days: engine.days, tide: t?.tide) }
        case .quickLog: BodyQuickLog(open: { logDest = $0 }, dose: { logDose = true })     // one tap for the things you log most
        case .dayStrip: BodyDayStrip(days: engine.days, selected: $selectedDay)
        case .dials: BodyDials(day: t, days: engine.days)          // Tide · Swell · Anchor, one big dial at a time
        case .energyCheck: EnergyCheckCard()
        case .tools: HealthTilesSection(extras: extras)          // every Body tool, one tap away
        case .pages: BodyPagesCard()                             // recovery, effort, sleep, vital signs, water… each on its own page
        default: moreCard(c)
        }
    }

    /// Everything else you can add, from the other Body pages and the food page. In two halves for the compiler.
    @ViewBuilder private func moreCard(_ c: BodyPageCard) -> some View {
        switch c {
        case .tideDetail: tideCard
        case .vitals: vitalsCard
        case .sleepNight: anchorCard
        case .sleepPlanner: SleepPlannerCard(days: engine.days)
        case .sleepMetrics: BodyMetricsGrid(day: t, days: engine.days, metrics: [.sleep, .efficiency, .deep, .rem], title: "Sleep metrics")
        case .sleepConsistency: SleepConsistencyCard(days: engine.days)
        case .sleepSchedule: SleepScheduleCard(days: engine.days)
        case .sleepDebt: SleepDebtCard(days: engine.days, base: need).metricInfo("sleepDebt")
        case .buildWorkout: BuildWorkoutCard(tide: live ? t?.tide : nil, extras: extras)
        case .swellDetail: swellCard
        case .activity: ActivityTodayCard(x: extras).metricInfo("activity")
        case .zones: ZonesCard(minutes: extras.zoneMinutes).metricInfo("zones")
        case .cardioLoad: CardioLoadCard(days: engine.days).metricInfo("cardioLoad")
        case .muscularLoad: MuscularLoadCard()
        case .muscleRadar: MuscleRadarCard(days: engine.days)
        case .energyLeft: EnergyLeftCard(day: t)
        default: healthCard(c)
        }
    }

    @ViewBuilder private func healthCard(_ c: BodyPageCard) -> some View {
        switch c {
        case .meds: BodyMedsCard()
        case .bioAge: BioAgeCard().metricInfo("bioAge")
        case .paceOfAging: PaceOfAgingCard()
        case .cycle: CycleCard(x: extras).metricInfo("cycle")
        case .cycleCoach: CycleCoachCard(x: extras)
        case .moodBody: MoodBodyCard()
        case .journal: journalCard
        case .explainer: explainer
        case .caffeine: CaffeineCurveCard()
        case .nutritionScore: NutritionScoreCard().metricInfo("nutritionScore")
        case .adaptiveCalories: AdaptiveCaloriesCard()
        case .calorieRing, .meals, .fuel, .netEnergy, .micronutrients: BodyFoodCard(kind: c)
        default: EmptyView()
        }
    }

    @ViewBuilder private var sleepPage: some View {
        if live {
            BodyDayStrip(days: engine.days, selected: $selectedDay)
            anchorCard
            if isToday { SleepPlannerCard(days: engine.days) }   // when to wind down, lights out, and the wake alarm
            BodyMetricsGrid(day: t, days: engine.days, metrics: [.sleep, .efficiency, .deep, .rem], title: "Sleep metrics")
            SleepConsistencyCard(days: engine.days)
            SleepScheduleCard(days: engine.days)
            SleepDebtCard(days: engine.days, base: need).metricInfo("sleepDebt")
            tideCard
        } else if BodyHealth.available {
            BodyNeedsHealthCard(what: "your sleep stages, schedule and sleep debt") { Task { await engine.connect() } }
        }
        NavigationLink { LazyView(SleepSoundsView()) } label: {
            Label("Sleep sounds", systemImage: "moon.zzz.fill").font(DS.Font.headline).frame(maxWidth: .infinity, alignment: .leading).bodyCard()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var effortPage: some View {
        if live {
            BodyDayStrip(days: engine.days, selected: $selectedDay)
            if isToday { BuildWorkoutCard(tide: t?.tide, extras: extras) }
            swellCard
            if isToday {
                ActivityTodayCard(x: extras).metricInfo("activity")
                if extras.zoneMinutes.reduce(0, +) > 0 { ZonesCard(minutes: extras.zoneMinutes).metricInfo("zones") }
                WorkoutPickCard(tide: t?.tide, swell: t?.swell ?? 0)
            }
            if isToday { RecoveryTimeCard(days: engine.days, tide: t?.tide) }
            CardioLoadCard(days: engine.days).metricInfo("cardioLoad")
            MuscularLoadCard()
            MuscleRadarCard(days: engine.days)
            BodyMetricsGrid(day: t, days: engine.days, metrics: [.vo2, .rhr], title: "Fitness")
        } else if BodyHealth.available {
            BodyNeedsHealthCard(what: "your effort, heart-rate zones and workouts") { Task { await engine.connect() } }
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            NavigationLink { LazyView(TrainingPlanView()) } label: { linkTile("Training plan", "calendar.badge.clock", BodyStyle.swell) }
            NavigationLink { LazyView(StrengthHomeView()) } label: { linkTile("Train", "dumbbell.fill", BodyStyle.swell) }
            NavigationLink { LazyView(TrainingCalendarView()) } label: { linkTile("Training calendar", "calendar", BodyStyle.swell) }
            NavigationLink { LazyView(PersonalRecordsView()) } label: { linkTile("Personal records", "trophy.fill", .orange) }
            NavigationLink { LazyView(IntervalsView()) } label: { linkTile("Intervals", "stopwatch.fill", BodyStyle.swell) }
            NavigationLink { LazyView(BodyMapView()) } label: { linkTile("Recovery map", "figure.stand", .green) }
            NavigationLink { LazyView(CardioChartsView()) } label: { linkTile("Cardio", "heart.circle.fill", .pink) }
            NavigationLink { LazyView(WorkoutHistoryView()) } label: { linkTile("Workouts", "figure.run", BodyStyle.swell) }
            NavigationLink { LazyView(BodyTrendsView()) } label: { linkTile("90-day trends", "chart.xyaxis.line", .purple) }
            NavigationLink { LazyView(HealthMetricsView()) } label: { linkTile("All Health metrics", "heart.text.clipboard", .red) }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var healthPage: some View {
        BodyMedsCard()
        if BodyHealth.available { BioAgeCard().metricInfo("bioAge") }
        if BodyHealth.available { PaceOfAgingCard() }
        NutritionScoreCard().metricInfo("nutritionScore")
        HStack(spacing: 10) {
            NavigationLink { LazyView(HealthRecordsView()) } label: { linkTile("Health records", "cross.vial.fill", .red) }
            NavigationLink { LazyView(BiologyView()) } label: { linkTile("Biology", "drop.fill", .red) }
        }
        .buttonStyle(.plain)
        if live {
            vitalsCard
            CycleCard(x: extras).metricInfo("cycle")
            CycleCoachCard(x: extras)                           // training and sleep advice for this phase
        }
        NavigationLink { LazyView(MonthlyBodyReportView()) } label: { linkTile("Monthly report", "calendar.badge.clock", BodyStyle.tide) }
            .buttonStyle(.plain)
        HealthTilesSection(extras: extras)
        DrinksCard()
        MoodBodyCard()
    }

    @ViewBuilder private var habitsPage: some View {
        if live {
            journalCard
            NavigationLink { LazyView(JournalImpactView()) } label: { linkTile("What moves your Tide: full report", "chart.bar.xaxis", .green) }
                .buttonStyle(.plain)
            settingsCard
            explainer
        } else if BodyHealth.available {
            BodyNeedsHealthCard(what: "which habits raise or lower your recovery") { Task { await engine.connect() } }
        }
        EnergyCheckCard()
    }

    private func linkTile(_ title: String, _ icon: String, _ color: Color) -> some View {
        HStack {
            // Fixed icon width and one line of text, so titles line up and every tile in the grid is the same height.
            Image(systemName: icon).foregroundStyle(color).frame(width: 24)
            Text(title).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
        }
        .padding(14)
        .background { PremiumSurface(radius: 16) }
    }

    /// The day you're looking at: today unless you picked an earlier day in the strip.
    private var t: BodyDay? {
        guard let d = selectedDay else { return engine.today }
        return engine.days.first { Calendar.current.isDate($0.day, inSameDayAs: d) } ?? engine.today
    }
    private var recent: [BodyDay] { Array(engine.days.suffix(30)) }

    private func card<C: View>(_ title: String, _ icon: String, _ color: Color, guide: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon).font(DS.Font.headline).foregroundStyle(color)
                Spacer(minLength: 0)
                if let guide { MetricInfoButton(id: guide) }      // what it means, how it's tracked, how to improve it
            }
            content()
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PremiumSurface() }
    }

    /// Connected, but Health is giving Keel nothing: usually permissions were left off.
    private var noDataCard: some View {
        card("No Health data yet", "exclamationmark.heart", .orange) {
            Text("Keel can't see any sleep, heart or workout data for the last few days. In the Health app, tap your picture → Apps → Keel and turn on every category. Wearing an Apple Watch (also to bed) gives Keel what it needs.")
                .font(DS.Font.caption)
            Button("Open the Health app") { if let u = URL(string: "x-apple-health://") { UIApplication.shared.open(u) } }
                .font(DS.Font.caption)
        }
    }

    private var connectCard: some View {
        card("Body", "water.waves", BodyStyle.tide) {
            Text("Keel reads Apple Health to show three scores each day, all worked out privately on this iPhone:")
            VStack(alignment: .leading, spacing: 6) {
                Label("Tide: how recovered you are", systemImage: "water.waves").foregroundStyle(BodyStyle.tide)
                Label("Swell: how hard your body worked", systemImage: "wind").foregroundStyle(BodyStyle.swell)
                Label("Anchor: how well you slept", systemImage: "moon.zzz.fill").foregroundStyle(BodyStyle.anchor)
            }
            .font(DS.Font.caption.weight(.semibold))
            Text("Wearing an Apple Watch (also to bed) makes them much more accurate.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            Button { Task { await engine.connect() } } label: { Label("Connect Apple Health", systemImage: "heart.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(BodyStyle.tide)
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                ScoreRing(title: "Tide", value: t?.tide, max: 100, color: BodyStyle.tide, suffix: "%").frame(maxWidth: .infinity)
                ScoreRing(title: "Swell", value: t?.swell, max: 100, color: BodyStyle.swell).frame(maxWidth: .infinity)
                ScoreRing(title: "Anchor", value: t?.anchor, max: 100, color: BodyStyle.anchor).frame(maxWidth: .infinity)
            }
            if engine.loading { ProgressView("Reading Apple Health…").font(DS.Font.caption) }
            if t?.calibrating ?? true {
                Label("Learning your normal: Tide gets accurate after about 5 nights with your Apple Watch.", systemImage: "hourglass")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .padding(.vertical, 6)
    }

    private var adviceCard: some View {
        let target = BodyMath.swellTarget(t?.tide)
        let swell = t?.swell ?? 0
        return card("Today", "sun.horizon.fill", DS.Palette.accent) {
            Text(BodyEngine.advice(t?.tide))
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(BodyStyle.swell.opacity(0.12))
                        Capsule().fill(BodyStyle.swell.opacity(0.25))
                            .frame(width: g.size.width * CGFloat(target.upperBound - target.lowerBound) / 100)
                            .offset(x: g.size.width * CGFloat(target.lowerBound) / 100)
                        Capsule().fill(BodyStyle.swell.gradient).frame(width: max(6, g.size.width * CGFloat(swell) / 100))
                    }
                }
                .frame(height: 10)
                Text(swell < target.lowerBound ? "Swell \(swell) of \(target.lowerBound)–\(target.upperBound): about \(max(10, (target.lowerBound - swell) * 2)) minutes of brisk walking or \(max(5, (target.lowerBound - swell))) of a harder workout gets you there."
                     : swell > target.upperBound ? "Swell \(swell): you've done plenty. Ease off and recover."
                     : "Swell \(swell): right in your target range.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    private var tideCard: some View {
        card("Tide · recovery", "water.waves", BodyStyle.tide, guide: "tide") {
            if let notes = t?.tideNotes, !notes.isEmpty {
                ForEach(notes, id: \.self) { Text("• \($0)").font(DS.Font.caption) }
            } else {
                Text("No overnight heart data yet. Wear your Apple Watch to bed.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            trend(\.tide, color: BodyStyle.tide, max: 100)
        }
    }

    private var anchorCard: some View {
        let tn = BodyMath.tonight(engine.days, base: need)
        return card("Anchor · sleep", "moon.zzz.fill", BodyStyle.anchor, guide: "anchor") {
            if let d = t, d.hasSleep {
                HStack(alignment: .firstTextBaseline) {
                    Text(hm(d.asleep)).font(.title2.weight(.bold)).monospacedDigit()
                    Text("of \(hm((d.need ?? need) * 60)) you needed").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                if d.deep + d.rem + d.core > 0 {
                    GeometryReader { g in
                        let total = max(1, d.deep + d.rem + d.core + d.awake)
                        HStack(spacing: 2) {
                            stage(g.size.width * d.deep / total, Color(red: 0.25, green: 0.25, blue: 0.70))
                            stage(g.size.width * d.core / total, BodyStyle.anchor.opacity(0.7))
                            stage(g.size.width * d.rem / total, Color(red: 0.55, green: 0.70, blue: 1))
                            stage(g.size.width * d.awake / total, Color.orange.opacity(0.6))
                        }
                    }
                    .frame(height: 12)
                    Text("Deep \(hm(d.deep)) · Core \(hm(d.core)) · REM \(hm(d.rem)) · Awake \(hm(d.awake))")
                        .font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                }
                if let b = d.bedtime, let w = d.wake {
                    Text("Asleep \(b.formatted(date: .omitted, time: .shortened)) – \(w.formatted(date: .omitted, time: .shortened))")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            } else {
                Text("No sleep recorded for last night.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Divider()
            Label {
                Text("Tonight: about \(hm(tn.need * 60)). Lights out by **\(tn.bedtime.formatted(date: .omitted, time: .shortened))** to wake at \(tn.wake.formatted(date: .omitted, time: .shortened)).")
                    .font(DS.Font.caption)
            } icon: { Image(systemName: "bed.double.fill").foregroundStyle(BodyStyle.anchor) }
            trend(\.anchor, color: BodyStyle.anchor, max: 100)
        }
    }

    private func stage(_ w: CGFloat, _ c: Color) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(c).frame(width: max(0, w - 2))
    }

    private var swellCard: some View {
        card("Swell · effort", "wind", BodyStyle.swell, guide: "swell") {
            if let w = t?.workouts, !w.isEmpty {
                ForEach(w) { x in
                    HStack {
                        Text(x.name).font(DS.Font.body.weight(.medium))
                        Text("\(x.minutes) min" + (x.kcal.map { " · \($0) kcal" } ?? "")).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        Spacer()
                        Text("Swell \(x.swell)").font(DS.Font.caption.weight(.semibold)).foregroundStyle(BodyStyle.swell)
                    }
                }
            } else {
                Text("No workouts today. Everyday movement still counts toward Swell.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            trendInt(\.swell, color: BodyStyle.swell)
        }
    }

    private var stressCard: some View {
        card("Stress through the day", "waveform.path.ecg", .orange, guide: "stress") {
            if let s = t?.stress, s.contains(where: { $0 != nil }) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(s.enumerated()), id: \.offset) { i, v in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 3).fill(BodyStyle.stressColor(v)).frame(height: CGFloat(14 + (v ?? 0) * 14))
                            if i % 3 == 0 { Text(hourLabel(8 + i)).font(.system(size: 8)).foregroundStyle(DS.Palette.inkSoft) } else { Text(" ").font(.system(size: 8)) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 50, alignment: .bottom)
                let high = s.compactMap { $0 }.filter { $0 == 2 }.count
                Text(high == 0 ? "A calm day so far." : "\(high) hour\(high == 1 ? "" : "s") of high stress. A 2-minute breather can help (Compass → Breathe).")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Text("Shows when you wear your Apple Watch during the day.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    private var vitalsCard: some View {
        card("Vital signs", "heart.text.square.fill", .pink, guide: "illness") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                vital("Heart rate variability", t?.hrv.map { "\(Int($0)) ms" }, normal(\.hrv), higherIsBetter: true, value: t?.hrv)
                vital("Resting heart rate", t?.rhr.map { "\(Int($0)) bpm" }, normal(\.rhr), higherIsBetter: false, value: t?.rhr)
                vital("Breathing rate", t?.resp.map { String(format: "%.1f /min", $0) }, normal(\.resp), higherIsBetter: nil, value: t?.resp)
                vital("Blood oxygen", t?.spo2.map { String(format: "%.0f%%", $0) }, normal(\.spo2), higherIsBetter: true, value: t?.spo2)
                vital("Wrist temperature", t?.temp.map { String(format: "%+.1f°C", $0) }, nil, higherIsBetter: nil, value: t?.temp)
                vital("Cardio fitness (VO₂ max)", t?.vo2.map { String(format: "%.1f", $0) }, nil, higherIsBetter: true, value: t?.vo2)
            }
        }
    }

    /// Your usual range: average ± one standard deviation over the last 30 days.
    private func normal(_ kp: KeyPath<BodyDay, Double?>) -> ClosedRange<Double>? {
        let v = engine.days.dropLast().suffix(30).compactMap { $0[keyPath: kp] }
        guard v.count >= 5 else { return nil }
        let m = v.reduce(0, +) / Double(v.count)
        let sd = sqrt(v.reduce(0) { $0 + pow($1 - m, 2) } / Double(v.count - 1))
        return (m - sd)...(m + sd)
    }

    private func vital(_ name: String, _ shown: String?, _ range: ClosedRange<Double>?, higherIsBetter: Bool?, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
            Text(shown ?? "–").font(DS.Font.headline).monospacedDigit()
            if let r = range, let v = value {
                let out = v < r.lowerBound || v > r.upperBound
                Text(out ? (v > r.upperBound ? "Above your normal" : "Below your normal") : "Normal for you")
                    .font(.caption2).foregroundStyle(out ? .orange : .green)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var journalCard: some View {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        let logged = Set(engine.journal[BodyMath.dayKey(yesterday)] ?? [])
        let impact = BodyMath.habitImpact(journal: engine.journal, days: engine.days)
        _ = journalTick
        return card("Habit impact", "checklist", .green) {
            Text("What did you do yesterday? Keel learns which habits raise or lower your Tide the next morning.")
                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            FlowLayout(spacing: 8) {
                ForEach(JournalTags.shown, id: \.self) { tag in
                    let on = logged.contains(tag)
                    Button { engine.toggle(tag, on: yesterday); journalTick += 1; Haptics.tap() } label: {
                        Text(tag).font(DS.Font.caption).padding(.horizontal, 10).padding(.vertical, 6)
                            .background(on ? Color.green.opacity(0.22) : DS.Palette.canvas, in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? Color.green : Color.gray.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            NavigationLink { LazyView(JournalTagsView()) } label: { Label("Add your own habits", systemImage: "plus.circle").font(DS.Font.caption) }
            if impact.isEmpty {
                Text("Log a few days (at least 3 with and 3 without a habit) to see its effect.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            } else {
                ForEach(impact.prefix(6), id: \.tag) { i in
                    HStack {
                        Text(i.tag).font(DS.Font.caption)
                        Spacer()
                        Text("\(i.delta > 0 ? "+" : "")\(i.delta)% Tide").font(DS.Font.caption.weight(.semibold))
                            .foregroundStyle(i.delta > 0 ? .green : i.delta < 0 ? .red : DS.Palette.inkSoft)
                    }
                }
            }
        }
    }

    private var settingsCard: some View {
        card("Settings", "slider.horizontal.3", DS.Palette.inkSoft) { BodySettingsRows() }
            .font(DS.Font.caption)
    }

    private var explainer: some View {
        DisclosureGroup("How the scores work") {
            VStack(alignment: .leading, spacing: 8) {
                Text("**Tide (0–100%)** compares last night's heart rate variability and resting heart rate with your own normal over the last 30 days, then adds how well you slept. Faster breathing or a raised wrist temperature overnight lowers it, since they can be early signs of illness or stress.")
                Text("**Swell (0–100)** counts time spent in each heart-rate zone today, weighting harder zones more. It rises quickly at first and levels off, so going from 80 to 90 takes much more than going from 10 to 20.")
                Text("**Anchor (0–100)** is your sleep: how much you got compared with what you needed (55 points), how much of your time in bed you were asleep (15), deep and REM sleep (15), and how close your bedtime was to your usual one (15).")
                Text("**Sleep need** is your base (\(need.formatted(.number.precision(.fractionLength(0...2)))) h) plus a little after a hard day, plus a third of any sleep debt from the last few nights.")
                Text("Everything is worked out on this iPhone from Apple Health. Keel doesn't send any of it anywhere. These scores are for everyday wellbeing, not medical advice.")
                NavigationLink { MetricGuideIndex() } label: {
                    Label("Every metric explained: how it's tracked, what's typical, how to improve it", systemImage: "book.pages")
                        .font(DS.Font.caption.weight(.semibold))
                }
            }
            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).padding(.top, 6)
        }
        .padding(DS.Space.m)
        .background { PremiumSurface() }
    }

    // MARK: Charts

    private func trend(_ kp: KeyPath<BodyDay, Int?>, color: Color, max: Int) -> some View {
        Chart(recent) { d in
            if let v = d[keyPath: kp] {
                LineMark(x: .value("Day", d.day, unit: .day), y: .value("Score", v)).foregroundStyle(color).interpolationMethod(.catmullRom)
                PointMark(x: .value("Day", d.day, unit: .day), y: .value("Score", v)).foregroundStyle(color).symbolSize(14)
            }
        }
        .chartYScale(domain: 0...max)
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
        .frame(height: 110)
        .accessibilityLabel("Last 30 days")
    }

    private func trendInt(_ kp: KeyPath<BodyDay, Int>, color: Color) -> some View {
        Chart(Array(engine.days.suffix(14))) { d in
            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Swell", d[keyPath: kp])).foregroundStyle(color.gradient).cornerRadius(3)
        }
        .chartYScale(domain: 0...100)
        .frame(height: 90)
        .accessibilityLabel("Last 14 days")
    }

    private func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }
    private func hourLabel(_ h: Int) -> String { h == 12 ? "12p" : h > 12 ? "\(h - 12)p" : "\(h)a" }
}


/// One tap for what you log most: water, coffee, how you feel, a symptom, as-needed medicine, blood pressure.
struct BodyQuickLog: View {
    var open: (BodyView.BodyLogDest) -> Void
    var dose: () -> Void
    @State private var tick = 0
    var body: some View {
        let water = Drinks.waterToday          // the same total as the water card: Keel plus your Watch and other apps
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Tap: a glass. Hold: another size, or undo.
                chip("Water", "drop.fill", .cyan, detail: Drinks.format(water) + " / " + Drinks.format(Drinks.goal)) { Drinks.addWater(ml: Drinks.waterSizes[0].ml); tick += 1; Haptics.success() }
                    .contextMenu {
                        ForEach(Drinks.waterSizes, id: \.ml) { s in Button(s.label, systemImage: "drop") { Drinks.addWater(ml: s.ml); tick += 1 } }
                        Button("Undo last drink", systemImage: "arrow.uturn.backward", role: .destructive) { Drinks.undoLast(); tick += 1 }
                    }
                chip("Coffee", "cup.and.saucer.fill", .brown) { if let p = Drinks.presets.first(where: { $0.kind == "coffee" }) { Drinks.add(p); tick += 1; Haptics.success() } }
                chip("Meds", "pills.fill", .mint) { dose() }
                chip("Symptom", "thermometer.medium", .orange) { open(.symptoms) }
                chip("As needed", "cross.case.fill", .pink) { open(.prn) }
                chip("Blood pressure", "heart.text.square.fill", .red) { open(.bp) }
                chip("Sore spot", "figure.stand", .purple) { open(.sore) }
            }
            .padding(.vertical, 2)
        }
        .id(tick)
        .task { await WaterHealth.refresh(); tick += 1 }   // asks for Health only when you log a drink
        .onReceive(NotificationCenter.default.publisher(for: WaterHealth.changed)) { _ in tick += 1 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick log")
    }

    private func chip(_ title: String, _ icon: String, _ color: Color, detail: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                if let detail { Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(DS.Palette.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.Palette.ink.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

/// Your sleep need, heart rate, alarms and water, used on Body's Habits page and in Body settings.
struct BodySettingsRows: View {
    @State private var engine = BodyEngine.shared
    @AppStorage(BodyPrefs.needKey) private var need = 8.0
    @AppStorage(BodyPrefs.maxHRKey) private var maxHR = 0
    @AppStorage(BodyPrefs.morningKey) private var morning = true
    @AppStorage(BodyNow.shareKey) private var share = false
    @AppStorage(BodyPrefs.windDownKey) private var windDown = true
    @AppStorage(SmartWake.key) private var wakeAlarm = false
    @AppStorage(Drinks.goalKey) private var waterGoal = 2_000
    @AppStorage(Drinks.adaptiveKey) private var waterAdaptive = true
    @AppStorage(Drinks.nudgeEveryKey) private var nudgeEvery = 2
    @AppStorage(Drinks.nudgeStartKey) private var nudgeStart = 9
    @AppStorage(Drinks.nudgeEndKey) private var nudgeEnd = 19
    @AppStorage("drinks.nudge") private var waterNudge = true
    static func hourLabel(_ h: Int) -> String {
        (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
    }

    @ViewBuilder var body: some View {
        NavigationLink { LazyView(BodySourceView()) } label: { Label("Which device counts", systemImage: "applewatch").font(DS.Font.body) }
        Stepper("Sleep you need: \(need.formatted(.number.precision(.fractionLength(0...2)))) h", value: $need, in: 6...10, step: 0.25)
            .onChange(of: need) { Task { await engine.refresh(force: true) } }
        Stepper(maxHR == 0 ? "Max heart rate: automatic" : "Max heart rate: \(maxHR)", value: $maxHR, in: 0...220, step: 1)
            .onChange(of: maxHR) { if maxHR > 0 && maxHR < 120 { maxHR = 120 } }
        Toggle("Show my Body pages on my Mac and iPad", isOn: $share)
            .onChange(of: share) { BodyNow.share() }
        Toggle("Morning readiness alert", isOn: $morning)
        Toggle("Wind-down reminder before bed", isOn: $windDown)
            .onChange(of: windDown) { engine.scheduleWindDown() }
        Toggle("Wake me with an alarm at my planned time", isOn: $wakeAlarm)
            .onChange(of: wakeAlarm) {
                Task { if wakeAlarm { await SmartWake.schedule(at: BodyMath.tonight(engine.days, base: need).wake) } else { SmartWake.cancel() } }
            }
        Stepper("Everyday water goal: \(Drinks.format(waterGoal))", value: $waterGoal, in: 1_000...4_000, step: 250)
        Toggle("Raise it on hot days, after workouts and when I'm sick", isOn: $waterAdaptive)
        Toggle("Remind me to drink water", isOn: $waterNudge)
            .onChange(of: waterNudge) { Drinks.scheduleWaterNudge() }
        if waterNudge {
            Picker("How often", selection: $nudgeEvery) { Text("Every hour").tag(1); Text("Every 2 hours").tag(2); Text("Every 3 hours").tag(3) }
                .onChange(of: nudgeEvery) { Drinks.scheduleWaterNudge() }
            Picker("From", selection: $nudgeStart) { ForEach(6...12, id: \.self) { h in Text(Self.hourLabel(h)).tag(h) } }
                .onChange(of: nudgeStart) { Drinks.scheduleWaterNudge() }
            Picker("Until", selection: $nudgeEnd) { ForEach(15...22, id: \.self) { h in Text(Self.hourLabel(h)).tag(h) } }
                .onChange(of: nudgeEnd) { Drinks.scheduleWaterNudge() }
            Text("Reminders skip times you're already on pace for, and stop once you reach your goal. Each has a Log a glass button.").foregroundStyle(DS.Palette.inkSoft)
        }
    }
}

struct BodyScoreSettingsView: View {
    var body: some View {
        Form { BodySettingsRows() }.navigationTitle("Sleep, heart rate and water")
    }
}
