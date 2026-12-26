import SwiftUI
import SwiftData

// The plan you made: what's for each meal, recipes scaled to your table, and the shopping list.

struct MealPlanPage: View {
    @AppStorage(MealStudio.planKey) private var data = Data()
    @AppStorage(MealStudio.dinnerKey) private var dinner = 18 * 60 + 30
    @Environment(\.modelContext) private var ctx
    @State private var swapping: MealSlotPlan?
    @State private var saved: Note?
    @State private var planning = false
    @State private var deleting = false
    @State private var problem: String?
    @State private var changes: [String] = []
    @State private var prompt = ""

    var body: some View {
        List {
            if let p = MealStudio.decode(data) {
                days(p)
                people(p)
                shopping(p)
                more(p)
            } else {
                Section {
                    MealPromptField(text: $prompt) { planning = true }
                    Button("Plan meals", systemImage: "fork.knife") { planning = true }
                } footer: { Text("Say what you'd like, or just tap Plan meals and Keel asks.") }
            }
        }
        .navigationTitle("Meal plan")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $saved) { NoteEditor(note: $0) }
        .sheet(item: $swapping) { s in MealSwapSheet(slot: s) }
        .sheet(isPresented: $planning, onDismiss: {
            prompt = ""
            if !changes.isEmpty { problem = MealStudio.explain(changes) }       // shown once the sheet has really closed
            changes = []
        }) {
            MealWalkView(prompt: prompt) { changes = $0 }
        }
        .alert("Meal plan", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") { problem = nil } } message: { Text(problem ?? "") }
        .confirmationDialog("Delete this meal plan?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete plan", role: .destructive) { delete() }
        } message: { Text("Its dinners leave your calendar. Groceries already on your list stay.") }
    }

    private func change(_ f: (inout MealPlanDoc) -> Void) {
        guard var p = MealStudio.current else { return }
        f(&p)
        MealStudio.current = p.slots.isEmpty ? nil : p
    }

    private func delete() {
        if let p = MealStudio.current { MealStudio.clearCalendar(p) }
        MealStudio.current = nil
    }

    // MARK: Days

    @ViewBuilder private func days(_ p: MealPlanDoc) -> some View {
        ForEach(Array(Set(p.slots.map(\.day))).sorted(), id: \.self) { day in
            Section(p.date(day).formatted(.dateTime.weekday(.wide).month().day())) {
                ForEach(p.slots.filter { $0.day == day }) { s in
                    if let d = p.dish(s) { row(s, d, p) }
                }
            }
        }
    }

    private func row(_ s: MealSlotPlan, _ d: MealDish, _ p: MealPlanDoc) -> some View {
        NavigationLink { MealRecipeView(dish: d, servings: p.cooked(d.id), brief: p.brief) } label: {
            HStack(spacing: 10) {
                Image(systemName: s.eaten ? "checkmark.circle.fill" : MealIcon.of(s.meal))
                    .foregroundStyle(s.eaten ? DS.Palette.calm : DS.Palette.inkSoft).frame(width: 24)
                    .accessibilityLabel(s.eaten ? "\(s.meal), eaten" : s.meal)
                MealDishLabel(dish: d, note: s.again ? "Leftovers" : s.meal.capitalizedFirst)
            }
        }
        .swipeActions(edge: .leading) {
            if !s.eaten { Button("I ate this", systemImage: "checkmark") { MealStudio.ate(s, ctx: ctx) }.tint(.green) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", systemImage: "trash", role: .destructive) { change { $0.remove(s.id) } }
            Button("Swap", systemImage: "arrow.triangle.2.circlepath") { swapping = s }.tint(.blue)
        }
        .contextMenu {
            if !s.eaten { Button("I ate this", systemImage: "checkmark") { MealStudio.ate(s, ctx: ctx) } }
            Button("Swap for another dish", systemImage: "arrow.triangle.2.circlepath") { swapping = s }
            let others = p.slots.filter { $0.meal == s.meal && $0.day != s.day }
            if !others.isEmpty {
                Menu("Trade days with", systemImage: "arrow.left.arrow.right") {
                    ForEach(others) { o in
                        Button("\(p.date(o.day).formatted(.dateTime.weekday(.wide))): \(p.dish(o)?.name ?? "")") { change { $0.trade(s.id, o.id) } }
                    }
                }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { change { $0.remove(s.id) } }
        }
    }

    // MARK: People

    private func people(_ p: MealPlanDoc) -> some View {
        Section {
            Stepper("Adults: \(p.brief.adults)", value: Binding(get: { p.brief.adults }, set: { n in change { $0.brief.adults = n } }), in: (p.brief.kids > 0 ? 0 : 1)...30)
            Stepper("Children: \(p.brief.kids)", value: Binding(get: { p.brief.kids }, set: { n in change { $0.brief.kids = n } }), in: (p.brief.adults > 0 ? 0 : 1)...12)
        } header: { Text("Who's eating") } footer: { Text("Recipes and the shopping list change with it.") }
    }

    // MARK: Shopping

    @ViewBuilder private func shopping(_ p: MealPlanDoc) -> some View {
        let all = ShopMath.shopping(p)
        let need = all.filter { !$0.have }
        let have = all.filter(\.have)
        Section {
            ForEach(need) { s in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(.subheadline)
                        Text(s.aisle).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    Text(s.amount).font(.subheadline.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
                }
                .swipeActions { Button("Have it", systemImage: "checkmark") { change { $0.brief.have.append(s.name.lowercased()) } }.tint(.green) }
                .contextMenu { Button("I have this", systemImage: "checkmark") { change { $0.brief.have.append(s.name.lowercased()) } } }
            }
            Button("Add to my grocery list", systemImage: "cart.badge.plus") {
                let n = MealStudio.addGroceries(p, ctx: ctx)
                Haptics.success()
                UndoCenter.shared.notify(n == 0 ? "Your grocery list is up to date" : "Added \(n) to Groceries")
            }
            .disabled(need.isEmpty)
            NavigationLink { LazyView(MealPlanView()) } label: { Label("Open groceries", systemImage: "cart") }
        } header: { Text("To buy") } footer: { Text("Swipe an item you already have. After a change, add again: amounts update and nothing doubles.") }
        if !have.isEmpty {
            Section("Already have") {
                ForEach(have) { s in
                    HStack { Text(s.name); Spacer(); Text(s.amount).foregroundStyle(DS.Palette.inkSoft) }.font(.subheadline)
                }
            }
        }
    }

    // MARK: More

    @ViewBuilder private func more(_ p: MealPlanDoc) -> some View {
        Section {
            if p.slots.contains(where: { $0.meal == "dinner" }) {
                DatePicker("Dinner is at", selection: Binding(get: {
                    Calendar.current.date(bySettingHour: dinner / 60, minute: dinner % 60, second: 0, of: Date()) ?? Date()
                }, set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    dinner = (c.hour ?? 18) * 60 + (c.minute ?? 30)
                }), displayedComponents: .hourAndMinute)
                Button("Put dinners on my calendar", systemImage: "calendar.badge.plus") {
                    Task {
                        do {
                            let n = try await MealStudio.dinnersOnCalendar(p)
                            Haptics.success()
                            UndoCenter.shared.notify("\(n) \(n == 1 ? "dinner" : "dinners") on your Keel calendar")
                        } catch { problem = "Keel needs calendar access: Settings → Apps → Keel → Calendars → Full Access." }
                    }
                }
            }
            Button("Save as a note", systemImage: "note.text") { saved = MealStudio.saveNote(p, ctx: ctx); Haptics.success() }
            ShareLink(item: MealStudio.text(p)) { Label("Share plan and list", systemImage: "square.and.arrow.up") }
        }
        Section {
            MealPromptField(text: $prompt) { planning = true }
            Button("Plan something new", systemImage: "arrow.clockwise") { planning = true }
            Button("Delete this plan", systemImage: "trash", role: .destructive) { deleting = true }
        } footer: { Text("A new plan takes this one's place. Calories and protein are estimates per adult serving.") }
    }
}

struct MealPromptField: View {
    @Binding var text: String
    let go: () -> Void
    var body: some View {
        TextField("What do you feel like eating?", text: $text, axis: .vertical)
            .lineLimit(1...4)
            .submitLabel(.go)
            .onChange(of: text) {                              // Return starts it; a growing text box would add a line instead
                guard text.hasSuffix("\n") else { return }
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { go() }
            }
    }
}

// MARK: - One recipe

struct MealRecipeView: View {
    let dish: MealDish
    let servings: Double
    let brief: MealBrief
    @State private var done: Set<Int> = []

    var body: some View {
        List {
            Section { MealDishLabel(dish: dish) }
            Section("For \(ShopMath.fraction(servings)) \(servings == 1 ? "serving" : "servings")") {
                ForEach(Array(dish.items.enumerated()), id: \.offset) { _, i in
                    HStack { Text(i.name); Spacer(); Text(ShopMath.line(i, servings: servings)).foregroundStyle(DS.Palette.inkSoft) }.font(.subheadline)
                }
            }
            if !dish.steps.isEmpty {
                Section("Steps") {
                    ForEach(Array(dish.steps.enumerated()), id: \.offset) { n, s in
                        Button {
                            if done.contains(n) { done.remove(n) } else { done.insert(n) }
                            Haptics.tap()
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: done.contains(n) ? "checkmark.circle.fill" : "\(n + 1).circle").foregroundStyle(DS.Palette.calm)
                                Text(s).foregroundStyle(done.contains(n) ? DS.Palette.inkSoft : DS.Palette.ink).multilineTextAlignment(.leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !brief.avoid.isEmpty {
                Section { EmptyView() } footer: { Text("Checked for: \(brief.avoid.map { MealAvoid.title($0).lowercased() }.joined(separator: ", ")). For a serious allergy, still read the labels on what you buy.") }
            }
        }
        .navigationTitle(dish.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Swapping a dish

struct MealSwapSheet: View {
    let slot: MealSlotPlan
    @Environment(\.dismiss) private var dismiss
    @State private var ideas: [MealDish] = []
    @State private var loading = true
    @State private var wish = ""
    @State private var writing: String?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Something else, e.g. with shrimp", text: $wish).submitLabel(.search).onSubmit { Task { await load() } }
                        Button(wish.isEmpty ? "More" : "Ask") { Task { await load() } }.disabled(loading)
                    }
                }
                Section {
                    if loading { HStack(spacing: 10) { ProgressView(); Text("Finding dishes…").foregroundStyle(DS.Palette.inkSoft) } }
                    ForEach(ideas) { d in
                        Button { Task { await pick(d) } } label: {
                            HStack { MealDishLabel(dish: d); Spacer(minLength: 0); if writing == d.id { ProgressView().controlSize(.small) } }
                        }
                        .disabled(writing != nil)
                    }
                    if let problem { Text(problem).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
            }
            .navigationTitle("Swap \(slot.meal)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await load() }
    }

    private func load() async {
        guard let p = MealStudio.current else { return }
        loading = true
        let w = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = p.dishes.map(\.name) + ideas.map(\.name)
        let new = await MealStudio.ideas(p.brief, meal: slot.meal, count: 5, wish: w, not: shown)
        ideas = new + ideas
        problem = new.isEmpty ? "Nothing else fits what you leave out." : nil
        wish = ""
        loading = false
    }

    private func pick(_ d: MealDish) async {
        guard let p = MealStudio.current else { return }
        writing = d.id
        let r = await MealStudio.complete([d], p.brief)
        writing = nil
        guard r.changed.isEmpty, let full = r.dishes.first else {
            problem = "Couldn't write a recipe for \(d.name) that fits. Try another."
            ideas.removeAll { $0.id == d.id }
            return
        }
        guard var now = MealStudio.current, now.id == p.id else { return }        // the plan as it is now, not as it was
        now.swap(slot.id, for: full)
        MealStudio.current = now
        Haptics.success()
        dismiss()
    }
}

// MARK: - The section on Food's page

struct MealPlanSection: View {
    @AppStorage(MealStudio.shownKey) private var shown = true
    @AppStorage(MealStudio.planKey) private var data = Data()
    @Environment(\.modelContext) private var ctx
    @State private var text = ""
    @State private var ask: Ask?
    @State private var openPlan = false
    @State private var made: [String]?             // the walkthrough finished, with what it had to change
    @State private var problem: String?
    @State private var dictation = FoodDictation()

    private struct Ask: Identifiable { let id = UUID(); let prompt: String }
    private static let starters = ["Easy dinners this week", "Quick dinner tonight", "Cheap lunches for work", "Use what I have", "Breakfasts with protein"]

    var body: some View {
        if shown {
            content
                .onChange(of: dictation.text) { _, t in if dictation.listening { text = t } }
                .sheet(item: $ask, onDismiss: finished) { a in MealWalkView(prompt: a.prompt) { made = $0 } }
                .sheet(isPresented: $openPlan) {
                    NavigationStack {
                        MealPlanPage().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { openPlan = false } } }
                    }
                }
                .alert("Your plan is ready", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("See the plan") { problem = nil; openPlan = true }
                } message: { Text(problem ?? "") }
        }
    }

    /// The next thing opens only once the walkthrough has closed (opening it sooner sometimes lost it).
    private func finished() {
        guard let changed = made else { return }
        made = nil
        text = ""
        if changed.isEmpty { openPlan = true } else { problem = MealStudio.explain(changed) }
    }

    private var content: some View {
        let plan = live
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Meal planning", systemImage: "calendar").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                Spacer()
                Menu {
                    if plan != nil { Button("See the plan", systemImage: "list.bullet") { openPlan = true } }
                    Button("Hide meal planning", systemImage: "eye.slash") {
                        shown = false
                        UndoCenter.shared.offer("Hidden. Bring it back in Body settings.") { UserDefaults.standard.set(true, forKey: MealStudio.shownKey) }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 28).contentShape(Rectangle()) }
                    .foregroundStyle(DS.Palette.inkSoft)
                    .accessibilityLabel("Meal planning options")
            }
            if let plan { upNext(plan) }
            field
            if plan == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.starters, id: \.self) { s in
                            Button { start(s) } label: {
                                Text(s).font(.caption.weight(.medium)).foregroundStyle(DS.Palette.ink)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(DS.Palette.ink.opacity(0.06), in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .bodyCard()
    }

    /// The plan, until its last day is over.
    private var live: MealPlanDoc? {
        guard let p = MealStudio.decode(data), p.lastDay >= Calendar.current.startOfDay(for: Date()) else { return nil }
        return p
    }

    private var field: some View {
        HStack(spacing: 8) {
            MealPromptField(text: $text) { start(text) }
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button {
                    if dictation.listening { finishDictation() } else { Task { await dictation.start() } }
                } label: { Image(systemName: dictation.listening ? "stop.circle.fill" : "mic").font(.title3) }
                    .accessibilityLabel(dictation.listening ? "Stop" : "Say it")
            } else {
                if dictation.listening { Button { finishDictation() } label: { Image(systemName: "stop.circle.fill").font(.title3) }.accessibilityLabel("Stop") }
                Button { start(text) } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }.accessibilityLabel("Plan it")
            }
        }
        .buttonStyle(.plain).foregroundStyle(DS.Palette.ink)
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
        .background(DS.Palette.ink.opacity(0.06), in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func finishDictation() {
        let said = dictation.text
        dictation.stop()
        text = said
    }

    private func start(_ s: String) {
        dictation.stop()
        ask = Ask(prompt: s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Today from the plan

    @ViewBuilder private func upNext(_ p: MealPlanDoc) -> some View {
        let today = p.slots.filter { Calendar.current.isDateInToday(p.date($0.day)) }
        if today.isEmpty {
            if let s = p.slots.first(where: { p.date($0.day) > Date() }), let d = p.dish(s) {
                NavigationLink { LazyView(MealPlanPage()) } label: {
                    HStack {
                        Text("\(p.date(s.day).formatted(.dateTime.weekday(.wide))): \(d.name)").font(.subheadline).foregroundStyle(DS.Palette.ink).lineLimit(1)
                        Spacer(minLength: 0)
                        chevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        ForEach(today) { s in
            if let d = p.dish(s) {
                HStack(spacing: 10) {
                    Image(systemName: MealIcon.of(s.meal)).foregroundStyle(DS.Palette.inkSoft).frame(width: 24)
                    NavigationLink { MealRecipeView(dish: d, servings: p.cooked(d.id), brief: p.brief) } label: {
                        MealDishLabel(dish: d, note: s.again ? "Leftovers" : s.meal.capitalizedFirst)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    if s.eaten {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Palette.calm).accessibilityLabel("Eaten")
                    } else {
                        Button("Ate it") { MealStudio.ate(s, ctx: ctx) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        NavigationLink { LazyView(MealPlanPage()) } label: {
            HStack { Text("Plan, recipes and shopping list").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent); Spacer(minLength: 0); chevron }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var chevron: some View { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft) }
}
