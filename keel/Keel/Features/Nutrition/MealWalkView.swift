import SwiftUI
import SwiftData

// Food → Meal planning: say what you'd like, answer the few things you didn't mention, pick your dishes, done.

@MainActor @Observable
final class MealWalk {
    enum Stage { case ask, ideas, building }

    var brief: MealBrief
    var queue: [MealAsk]
    var step = 0
    var stage: Stage
    var typed = ""
    var ideas: [String: [MealDish]] = [:]
    var picked: [String: [String]] = [:]          // dish ids per meal, in the order you tapped them
    var loading: Set<String> = []
    var progress = 0
    private var ideasFor: MealBrief?
    private var dietFor = true
    private var run = 0                            // which round of ideas is current; an older one is ignored

    init(prompt: String) {
        let r = MealReader.read(prompt, from: MealStudio.home)
        brief = r.brief
        let left = MealAsk.allCases.filter { !r.known.contains($0) }
        queue = left
        stage = left.isEmpty ? .ideas : .ask
    }

    var question: MealAsk? { queue.indices.contains(step) ? queue[step] : nil }

    /// Saves what's typed in the question's text box.
    private func keep() {
        let items = MealReader.list(typed)
        typed = ""
        guard let q = question, stage == .ask, !items.isEmpty else { return }
        switch q {
        case .tastes: brief.tastes = MealReader.unique(brief.tastes + items)
        case .avoid: brief.avoid = MealReader.unique(brief.avoid + items)
        case .have: brief.have = MealReader.unique(brief.have + items)
        default: break
        }
    }

    func add() { keep() }

    func next() {
        keep()
        if step + 1 < queue.count { step += 1 } else { showIdeas() }
    }

    func back() {
        keep()
        if stage == .ideas {
            guard !queue.isEmpty else { return }
            stage = .ask
            step = queue.count - 1
        } else if step > 0 { step -= 1 }
    }
    var canGoBack: Bool { stage == .ideas ? !queue.isEmpty : (stage == .ask && step > 0) }

    /// Tapping an answer opens its question again.
    func revisit(_ q: MealAsk) {
        keep()
        if let i = queue.firstIndex(of: q) { step = i }
        else {
            let all = MealAsk.allCases
            let mine = all.firstIndex(of: q) ?? 0
            let at = queue.firstIndex(where: { (all.firstIndex(of: $0) ?? 0) > mine }) ?? queue.count
            queue.insert(q, at: at)
            step = at
        }
        stage = .ask
    }

    func showIdeas() {
        keep()
        MealStudio.remember(brief)
        stage = .ideas
    }

    /// Ideas for every meal, asked for again only when an answer changed.
    func load() async {
        let diet = MealStudio.followDiet
        guard stage == .ideas, ideasFor != brief || dietFor != diet else { return }
        run += 1
        ideasFor = brief
        dietFor = diet
        ideas = [:]
        picked = [:]
        loading = []
        for meal in brief.orderedMeals where !Task.isCancelled { await more(meal, first: true) }
    }

    func more(_ meal: String, first: Bool = false, wish: String = "") async {
        guard !loading.contains(meal) else { return }
        loading.insert(meal)
        let round = run
        let need = brief.dishes(meal)
        let have = ideas[meal] ?? []
        let new = await MealStudio.ideas(brief, meal: meal, count: first ? min(10, need + 3) : 4, wish: wish, not: have.map(\.name))
        guard round == run else { return }                // an answer changed while this was out
        loading.remove(meal)
        if Task.isCancelled { ideasFor = nil; return }    // you went back: ask again next time
        ideas[meal] = first ? new : new + have            // what you just asked for goes on top
        if first { picked[meal] = Array(new.prefix(need).map(\.id)) }
    }

    func toggle(_ d: MealDish) {
        var p = picked[d.meal] ?? []
        if let i = p.firstIndex(of: d.id) { p.remove(at: i) } else { p.append(d.id) }
        picked[d.meal] = p
    }

    var ready: Bool { loading.isEmpty && brief.orderedMeals.contains { !(picked[$0] ?? []).isEmpty } }
    var chosen: [MealDish] {
        brief.orderedMeals.flatMap { meal in (picked[meal] ?? []).compactMap { id in (ideas[meal] ?? []).first { $0.id == id } } }
    }

    func build() async -> [String] {
        stage = .building
        progress = 0
        let r = await MealStudio.complete(chosen, brief) { n in self.progress = n }
        guard !Task.isCancelled else { return [] }
        let start = Calendar.current.date(byAdding: .day, value: brief.startIn, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        guard !r.dishes.isEmpty else { stage = .ideas; return r.changed }
        MealStudio.current = MealPlanDoc(brief: brief, start: start, dishes: r.dishes, slots: MealWeek.slots(brief, picked: r.dishes))
        return r.changed
    }
}

struct MealWalkView: View {
    /// Runs once the plan is saved, with anything that had to change.
    let done: ([String]) -> Void
    @State private var walk: MealWalk
    @State private var work: Task<Void, Never>?
    @State private var wishes: [String: String] = [:]
    @AppStorage(MealStudio.dietKey) private var followDiet = true
    @Environment(\.dismiss) private var dismiss

    init(prompt: String, done: @escaping ([String]) -> Void) {
        self.done = done
        _walk = State(initialValue: MealWalk(prompt: prompt))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    switch walk.stage {
                    case .ask: asking
                    case .ideas: choosing
                    case .building: building
                    }
                }
                .padding(DS.Space.m)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { if walk.stage != .building { bar } }
            .navigationTitle("Plan meals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { work?.cancel(); dismiss() } } }
        }
        .task(id: walk.stage == .ideas) { await walk.load() }
        .interactiveDismissDisabled(walk.stage != .ask)
        .onDisappear { work?.cancel() }
    }

    // MARK: Questions

    @ViewBuilder private var asking: some View {
        if let q = walk.question {
            ProgressView(value: Double(walk.step + 1), total: Double(max(1, walk.queue.count)))
                .tint(DS.Palette.calm)
                .accessibilityLabel("Question \(walk.step + 1) of \(walk.queue.count)")
            Text(title(q)).font(.title2.weight(.bold)).foregroundStyle(DS.Palette.ink).fixedSize(horizontal: false, vertical: true)
            answer(q)
            answered(except: q)
        }
    }

    private func title(_ q: MealAsk) -> String {
        switch q {
        case .days: return "How many days should this cover?"
        case .meals: return "Which meals?"
        case .people: return "How many people are eating?"
        case .tastes: return "What sounds good?"
        case .avoid: return "Anything to leave out?"
        case .time: return "How long do you want to cook?"
        case .have: return "Anything to use up?"
        }
    }

    @ViewBuilder private func answer(_ q: MealAsk) -> some View {
        switch q {
        case .days: daysAnswer
        case .meals:
            VStack(spacing: 8) {
                ForEach(MealBrief.order, id: \.self) { m in
                    row(m.capitalizedFirst, icon(m), on: walk.brief.meals.contains(m)) {
                        if walk.brief.meals.contains(m) {
                            if walk.brief.meals.count > 1 { walk.brief.meals.removeAll { $0 == m } }
                        } else { walk.brief.meals.append(m) }
                    }
                }
            }
        case .people:
            VStack(spacing: 14) {
                Stepper("Adults: \(walk.brief.adults)", value: $walk.brief.adults, in: 0...30)
                    .onChange(of: walk.brief.adults) { if walk.brief.adults == 0 && walk.brief.kids == 0 { walk.brief.adults = 1 } }
                Divider()
                Stepper("Children: \(walk.brief.kids)", value: $walk.brief.kids, in: 0...12)
                    .onChange(of: walk.brief.kids) { if walk.brief.adults == 0 && walk.brief.kids == 0 { walk.brief.adults = 1 } }
            }
            .bodyCard()
            hint("Amounts are worked out for you. A child counts as half a serving.")
        case .tastes:
            chips(["mexican", "italian", "chinese", "indian", "greek", "southern", "caribbean", "american", "chicken", "beef", "fish", "beans", "pasta", "soup", "tacos", "one pan", "slow cooker", "comfort food", "light", "high protein", "kid friendly"], $walk.brief.tastes)
            field("Something else, e.g. burgers")
            hint("Pick any, or skip and Keel surprises you.")
        case .avoid:
            chips(MealAvoid.common, $walk.brief.avoid)
            field("Something else, e.g. cilantro")
            if !MealStudio.dietNames.isEmpty {
                Toggle(isOn: $followDiet) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Follow my diet").font(.subheadline.weight(.semibold))
                        Text(MealStudio.dietNames.joined(separator: ", ")).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                .bodyCard()
            }
            hint("Keel checks every dish and recipe for these. For a serious allergy, still read the label on what you buy.")
        case .time:
            FlowLayout(spacing: 8) {
                ForEach([0, 15, 30, 45, 60], id: \.self) { m in
                    chip(m == 0 ? "Any time" : "Up to \(m) min", on: walk.brief.minutes == m) { walk.brief.minutes = m }
                }
            }
            Text("And the budget?").font(.headline).foregroundStyle(DS.Palette.ink)
            FlowLayout(spacing: 8) {
                chip("Keep it cheap", on: walk.brief.budget == "low") { walk.brief.budget = "low" }
                chip("Normal", on: walk.brief.budget == "any") { walk.brief.budget = "any" }
                chip("Treat us", on: walk.brief.budget == "treat") { walk.brief.budget = "treat" }
            }
        case .have:
            if !walk.brief.have.isEmpty { chips([], $walk.brief.have) }
            field("e.g. chicken, rice, half a cabbage")
            Toggle("Cook once, eat the leftovers the next day", isOn: $walk.brief.leftovers).font(.subheadline).bodyCard()
            hint("What you have is used first and stays off the shopping list.")
        }
    }

    private var daysAnswer: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlowLayout(spacing: 8) {
                ForEach([1, 2, 3, 5, 7], id: \.self) { n in
                    chip(n == 1 ? "1 day" : n == 7 ? "A week" : "\(n) days", on: walk.brief.days == n) { walk.brief.days = n }
                }
            }
            Stepper("\(walk.brief.days) \(walk.brief.days == 1 ? "day" : "days")", value: $walk.brief.days, in: 1...14)
            Picker("Starting", selection: $walk.brief.startIn) {
                ForEach(0..<8, id: \.self) { n in Text(dayName(n)).tag(n) }
            }
        }
        .bodyCard()
    }

    private func dayName(_ n: Int) -> String {
        if n == 0 { return "Today" }
        if n == 1 { return "Tomorrow" }
        let d = Calendar.current.date(byAdding: .day, value: n, to: Date()) ?? Date()
        return d.formatted(.dateTime.weekday(.wide).month().day())
    }

    /// What Keel already knows, so nothing is a surprise. Tap one to change it.
    private func answered(except q: MealAsk?) -> some View {
        let b = walk.brief
        var list: [Answer] = []
        list.append(Answer(id: .days, text: (b.days == 1 ? "1 day" : "\(b.days) days") + ", from \(dayName(b.startIn).lowercasedToday)"))
        list.append(Answer(id: .meals, text: b.orderedMeals.joined(separator: ", ").capitalizedFirst))
        list.append(Answer(id: .people, text: b.kids > 0 ? "\(b.adults) + \(b.kids) kids" : b.adults == 1 ? "1 person" : "\(b.adults) people"))
        if !b.tastes.isEmpty { list.append(Answer(id: .tastes, text: b.tastes.prefix(3).joined(separator: ", ").capitalizedFirst)) }
        if !b.avoid.isEmpty { list.append(Answer(id: .avoid, text: "No " + b.avoid.prefix(4).map { MealAvoid.title($0).lowercased() }.joined(separator: ", "))) }
        if b.minutes > 0 { list.append(Answer(id: .time, text: "Up to \(b.minutes) min")) }
        if !b.have.isEmpty { list.append(Answer(id: .have, text: "Use " + b.have.prefix(3).joined(separator: ", "))) }
        let known = list.filter { a in
            guard a.id != q else { return false }
            guard walk.stage == .ask, let i = walk.queue.firstIndex(of: a.id) else { return true }
            return i < walk.step                                        // still to be asked: not an answer yet
        }
        return FlowLayout(spacing: 6) {
            ForEach(known) { a in
                Button { walk.revisit(a.id) } label: {
                    HStack(spacing: 4) { Text(a.text).lineLimit(1); Image(systemName: "pencil").font(.caption2) }
                        .font(.caption.weight(.medium)).foregroundStyle(DS.Palette.inkSoft)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(DS.Palette.ink.opacity(0.06), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Changes this answer")
            }
        }
    }
    private struct Answer: Identifiable { let id: MealAsk; let text: String }

    // MARK: Picking dishes

    @ViewBuilder private var choosing: some View {
        Text("Pick what you want to eat").font(.title2.weight(.bold)).foregroundStyle(DS.Palette.ink)
        answered(except: nil)
        ForEach(walk.brief.orderedMeals, id: \.self) { meal in
            let list = walk.ideas[meal] ?? []
            let need = walk.brief.dishes(meal)
            let n = (walk.picked[meal] ?? []).count
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(meal.capitalizedFirst, systemImage: icon(meal)).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    Spacer()
                    Text(pickNote(n, need: need, days: walk.brief.days)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                if list.isEmpty && walk.loading.contains(meal) {
                    HStack(spacing: 10) { ProgressView(); Text("Finding dishes…").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else if list.isEmpty && !walk.loading.isEmpty {
                    Text("Next up").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                } else if list.isEmpty {
                    Text("Nothing fits everything you leave out. Ask for something below, or change an answer above.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                }
                ForEach(list) { d in idea(d) }
                if !list.isEmpty || walk.loading.isEmpty { askMore(meal) }
            }
            .bodyCard()
        }
    }

    private func pickNote(_ n: Int, need: Int, days: Int) -> String {
        if n == 0 { return "Pick \(need)" }
        if n < days && n < need { return "\(n) picked, they'll repeat" }
        return "\(n) picked"
    }

    private func idea(_ d: MealDish) -> some View {
        let on = (walk.picked[d.meal] ?? []).contains(d.id)
        return Button { walk.toggle(d); Haptics.tap() } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? DS.Palette.calm : DS.Palette.inkSoft)
                MealDishLabel(dish: d)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func askMore(_ meal: String) -> some View {
        let busy = walk.loading.contains(meal)
        let wish = wishes[meal] ?? ""
        return HStack(spacing: 8) {
            TextField("Something else, e.g. with shrimp", text: Binding(get: { wishes[meal] ?? "" }, set: { wishes[meal] = $0 }))
                .submitLabel(.search)
                .onSubmit { more(meal) }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(DS.Palette.ink.opacity(0.06), in: .capsule)
            Button { more(meal) } label: {
                if busy { ProgressView().controlSize(.small) } else { Text(wish.isEmpty ? "More ideas" : "Ask").font(.subheadline.weight(.semibold)) }
            }
            .disabled(busy)
        }
    }

    private func more(_ meal: String) {
        let wish = (wishes[meal] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        wishes[meal] = ""
        Task { await walk.more(meal, wish: wish) }
    }

    // MARK: Building

    private var building: some View {
        let list = walk.chosen
        return VStack(spacing: 14) {
            ProgressView()
            Text("Writing recipes and your shopping list").font(.headline).foregroundStyle(DS.Palette.ink)
            if list.indices.contains(walk.progress) {
                Text(list[walk.progress].name).font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                Text("\(walk.progress + 1) of \(list.count)").font(.caption.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 280)
    }

    // MARK: Bottom bar

    private var bar: some View {
        HStack(spacing: 12) {
            if walk.canGoBack { Button("Back") { withAnimation(DS.spring) { walk.back() } }.buttonStyle(.bordered) }
            Spacer(minLength: 0)
            if walk.stage == .ask {
                if walk.step + 1 < walk.queue.count { Button("Skip to dishes") { withAnimation(DS.spring) { walk.showIdeas() } }.font(.subheadline) }
                Button(walk.step + 1 < walk.queue.count ? "Next" : "Show dishes") { withAnimation(DS.spring) { walk.next() } }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Make my plan") {
                    work = Task {
                        let changed = await walk.build()
                        guard !Task.isCancelled else { return }
                        if walk.stage == .building { Haptics.success(); done(changed); dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!walk.ready)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, DS.Space.m).padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: Pieces

    private func icon(_ meal: String) -> String { MealIcon.of(meal) }

    private func hint(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(DS.Palette.inkSoft) }

    private func row(_ title: String, _ icon: String, on: Bool, tap: @escaping () -> Void) -> some View {
        Button { tap(); Haptics.tap() } label: {
            HStack {
                Label(title, systemImage: icon).font(.body.weight(.medium)).foregroundStyle(DS.Palette.ink)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? DS.Palette.calm : DS.Palette.inkSoft)
            }
            .bodyCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func chip(_ title: String, on: Bool, tap: @escaping () -> Void) -> some View {
        Button { tap(); Haptics.tap() } label: {
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                .foregroundStyle(on ? Color.white : DS.Palette.ink)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(on ? AnyShapeStyle(DS.Palette.accent) : AnyShapeStyle(DS.Palette.ink.opacity(0.07)), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The usual answers plus anything of yours, tap to turn on or off.
    private func chips(_ usual: [String], _ set: Binding<[String]>) -> some View {
        let mine = set.wrappedValue.filter { !usual.contains($0) }
        return FlowLayout(spacing: 8) {
            ForEach(mine + usual, id: \.self) { w in
                chip(MealAvoid.title(w), on: set.wrappedValue.contains(w)) {
                    if set.wrappedValue.contains(w) { set.wrappedValue.removeAll { $0 == w } } else { set.wrappedValue.append(w) }
                }
            }
        }
    }

    private func field(_ prompt: String) -> some View {
        HStack {
            TextField(prompt, text: $walk.typed).submitLabel(.done).onSubmit { walk.add() }
            if !walk.typed.isEmpty { Button("Add") { walk.add() }.font(.subheadline.weight(.semibold)) }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(DS.Palette.ink.opacity(0.06), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

enum MealIcon {
    static func of(_ meal: String) -> String {
        switch meal {
        case "breakfast": return "sunrise.fill"
        case "lunch": return "sun.max.fill"
        case "dinner": return "moon.stars.fill"
        default: return "carrot.fill"
        }
    }
}

struct MealDishLabel: View {
    let dish: MealDish
    var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(dish.name).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading)
            Text(details).font(.caption).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.leading)
        }
    }
    private var details: String {
        var p: [String] = []
        if !note.isEmpty { p.append(note) } else if !dish.why.isEmpty { p.append(dish.why) }
        p.append(dish.minutes >= 90 ? "\(ShopMath.fraction(Double(dish.minutes) / 60)) h" : "\(dish.minutes) min")
        if dish.kcal > 0 { p.append("about \(dish.kcal) kcal") }
        if dish.protein > 0 { p.append("\(dish.protein) g protein") }
        return p.joined(separator: " · ")
    }
}

private extension String {
    /// "from today", "from Saturday, Jan 3"
    var lowercasedToday: String { self == "Today" || self == "Tomorrow" ? lowercased() : self }
}
