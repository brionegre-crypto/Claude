import SwiftUI
import SwiftData

// MARK: - Theme days ("Monday · Bathroom day") and routines the Captain suggests
//
// A theme day is a routine that runs on chosen weekdays: on Today it's one stop ("Bathroom day · 5 steps"), not five
// tasks. It can follow one of your lists (its open items are the steps, and ticking a step completes the task), or
// have its own steps (written with the Captain). The Captain looks at your lists and repeating chores and suggests
// which could become a theme day or a routine; one tap sets it up.

@MainActor
enum ThemeDays {
    static func icon(for name: String) -> String {
        let s = name.lowercased()
        let map: [(String, String)] = [("bath", "shower.fill"), ("kitchen", "fork.knife"), ("living", "sofa.fill"), ("bed", "bed.double.fill"),
                                       ("laundry", "washer.fill"), ("yard", "leaf.fill"), ("garden", "leaf.fill"), ("lawn", "leaf.fill"),
                                       ("car", "car.fill"), ("shed", "hammer.fill"), ("garage", "hammer.fill"), ("errand", "cart.fill"),
                                       ("grocer", "cart.fill"), ("school", "backpack.fill"), ("kids", "figure.and.child.holdinghands"),
                                       ("work", "briefcase.fill"), ("office", "briefcase.fill"), ("money", "dollarsign.circle.fill"),
                                       ("bill", "dollarsign.circle.fill"), ("clean", "house.fill"), ("morning", "sunrise.fill"), ("evening", "moon.stars.fill")]
        return map.first { s.contains($0.0) }?.1 ?? "calendar"
    }

    /// "Clean The Bathroom" → "Bathroom day".
    static func themeName(for list: String) -> String {
        var s = list
        for p in ["Clean the ", "Clean The ", "clean the ", "Clean ", "Tidy the ", "Tidy "] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)) }
        let t = s.prefix(1).uppercased() + s.dropFirst()
        return t.lowercased().hasSuffix("day") ? t : t + " day"
    }

    static var themes: [Routine] { RoutineStore.all.filter(\.isTheme) }

    /// Weekdays (1 = Sunday) that already have a theme.
    static func busyDays() -> Set<Int> { Set(themes.flatMap { $0.days ?? [] }) }

    /// A free weekday, weekdays first, for a new theme.
    static func freeDay() -> Int {
        let busy = busyDays()
        return [2, 3, 4, 5, 6, 7, 1].first { !busy.contains($0) } ?? 7
    }

    struct Suggestion: Identifiable {
        enum Kind { case themeFromList(String), routineFromTasks(RoutineSuggestion) }
        let id: String
        let kind: Kind
        let title: String
        let detail: String
        let day: Int?
    }

    private static let choreWords = ["clean", "bathroom", "kitchen", "living", "bedroom", "laundry", "yard", "garden", "lawn", "car", "garage",
                                     "shed", "errand", "chore", "house", "home", "tidy", "dust", "vacuum", "mop", "trash", "dishes", "school", "kids"]

    /// Lists that look like a room or a chore round (3 or more open items), not yet a routine; plus repeating
    /// tasks that fit together as a routine (morning, evening, weekly reset).
    static func suggestions(ctx: ModelContext) -> [Suggestion] {
        let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        let linked = RoutineLists.linkedNames
        let byList = Dictionary(grouping: open.filter { !$0.isSomeday && !linked.contains($0.listName) && $0.listName != "Inbox" }, by: \.listName)
        var out: [Suggestion] = []
        var used = busyDays()
        for (list, items) in byList.sorted(by: { $0.value.count > $1.value.count }) where items.count >= 3 {
            let low = (list + " " + items.map(\.title).joined(separator: " ")).lowercased()
            let repeating = items.filter { $0.recurrence != nil }.count
            guard choreWords.contains(where: { low.contains($0) }) || repeating >= 3 else { continue }
            let day = [2, 3, 4, 5, 6, 7, 1].first { !used.contains($0) } ?? 7
            used.insert(day)
            out.append(Suggestion(id: "list:" + list, kind: .themeFromList(list), title: "Make \(Calendar.current.weekdaySymbols[day - 1]) your \(themeName(for: list))",
                                  detail: "Your “\(list)” list (\(items.count) items) becomes one stop on Today, every \(Calendar.current.weekdaySymbols[day - 1]).", day: day))
        }
        for r in RoutineFinder.suggest(from: open).prefix(3) {
            out.append(Suggestion(id: "routine:" + r.name, kind: .routineFromTasks(r), title: "Make a “\(r.name)” routine",
                                  detail: "\(r.steps.count) repeating tasks you already do together, as one routine.", day: nil))
        }
        return out
    }

    /// Turns a list into a theme day: its open items are the steps, kept in step with the list.
    static func makeTheme(list: String, day: Int, ctx: ModelContext) {
        var r = Routine(name: themeName(for: list), icon: icon(for: list), steps: [])
        r.sourceList = list
        r.days = [day]
        r.theme = true
        r.steps = RoutineLists.steps(for: r, ctx: ctx) ?? []
        var all = RoutineStore.all
        all.append(r)
        RoutineStore.all = all
        // The list's tasks no longer pile up on other days: they wait for their theme day.
        let next = nextDate(weekday: day)
        for t in RoutineLists.items(in: list, ctx: ctx) where (t.dueDate ?? .distantFuture) < next { t.dueDate = next; t.updatedAt = Date() }
        try? ctx.save()
        Haptics.success()
    }

    static func nextDate(weekday: Int, from now: Date = Date()) -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        for i in 0..<7 { let d = cal.date(byAdding: .day, value: i, to: today)!; if cal.component(.weekday, from: d) == weekday { return d } }
        return today
    }

    static func setDays(_ id: UUID, _ days: [Int]) {
        var all = RoutineStore.all
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].days = days.isEmpty ? nil : days.sorted()
        RoutineStore.all = all
    }

    static func remove(_ id: UUID) {
        RoutineStore.all = RoutineStore.all.filter { $0.id != id }
    }

    /// A theme day that passed with steps left: those tasks move to its next date instead of piling up as overdue.
    static func rollForward(ctx: ModelContext) {
        let today = Calendar.current.startOfDay(for: Date())
        var changed = false
        for r in themes {
            guard let list = r.sourceList, let day = r.days?.first else { continue }
            let next = r.runs(on: today) ? today : nextDate(weekday: day)
            for t in RoutineLists.items(in: list, ctx: ctx) where (t.dueDate ?? .distantFuture) < today {
                t.dueDate = next; t.updatedAt = Date(); changed = true
            }
        }
        if changed { try? ctx.save() }
    }

    /// Today's theme, for the line on Today ("Monday · Bathroom day").
    static var todays: [Routine] { themes.filter { $0.runs() } }
}

/// Today → ⊞ → Theme days: the week at a glance, the Captain's suggestions, and new themes.
struct ThemeDaysView: View {
    @Environment(\.modelContext) private var ctx
    @State private var suggestions: [ThemeDays.Suggestion] = []
    @State private var tick = 0
    @State private var newFromList = false
    @State private var editing: Routine?
    @AppStorage("kit.themedays") private var labelsRaw = ""          // the older weekday labels ("Monday: admin"), kept

    var body: some View {
        let _ = tick
        let cal = Calendar.current
        List {
            Section {
                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                    let mine = ThemeDays.themes.filter { $0.days?.contains(d) == true }
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cal.weekdaySymbols[d - 1]).font(DS.Font.body.weight(cal.component(.weekday, from: Date()) == d ? .bold : .regular))
                            TextField("Focus", text: Binding(get: { label(d) }, set: { setLabel(d, $0) })).font(.caption).foregroundStyle(.purple)
                        }
                        .frame(width: 110, alignment: .leading)
                        if mine.isEmpty { Text("—").foregroundStyle(DS.Palette.inkSoft) }
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(mine) { r in
                                Button { editing = r } label: { Label("\(r.name) · \(r.steps.count) steps", systemImage: r.icon) }.buttonStyle(.plain)
                            }
                        }
                        Spacer()
                    }
                }
            } header: { Text("Your week") } footer: { Text("On its day, a theme shows on Today as one stop you open and tick through. Missed it? What's left waits for next week; nothing piles up as overdue.") }

            if !suggestions.isEmpty {
                Section("The Captain suggests") {
                    ForEach(suggestions) { s in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(s.title).font(DS.Font.headline)
                            Text(s.detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                            Button("Set it up") { apply(s) }.buttonStyle(.borderedProminent).tint(DS.Palette.accent).font(DS.Font.caption.weight(.semibold))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section("Add a theme day") {
                Button("From one of my lists", systemImage: "list.bullet") { newFromList = true }
                NavigationLink { LazyView(ChecklistMakerView()) } label: { Label("Write the steps with the Captain", systemImage: "steeringwheel") }
            }
        }
        .navigationTitle("Theme days")
        .task(id: tick) { suggestions = ThemeDays.suggestions(ctx: ctx) }
        .sheet(isPresented: $newFromList) { ThemeFromListSheet { tick += 1 } }
        .sheet(item: $editing) { r in ThemeEditSheet(routine: r) { tick += 1 } }
    }

    /// A short focus word for the day ("Admin", "Creative"), from the older Theme days tool.
    private func labels() -> [String] {
        var parts = labelsRaw.components(separatedBy: "\u{1F}")
        while parts.count < 7 { parts.append("") }
        return Array(parts.prefix(7))
    }
    private func label(_ weekday: Int) -> String { labels()[weekday - 1] }
    private func setLabel(_ weekday: Int, _ v: String) { var p = labels(); p[weekday - 1] = v; labelsRaw = p.joined(separator: "\u{1F}") }

    private func apply(_ s: ThemeDays.Suggestion) {
        switch s.kind {
        case .themeFromList(let list): ThemeDays.makeTheme(list: list, day: s.day ?? ThemeDays.freeDay(), ctx: ctx)
        case .routineFromTasks(let r): _ = RoutineFinder.create(r, onCalendar: false, removeTasks: true, tasks: (try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? [], ctx: ctx)
        }
        tick += 1
    }
}

private struct ThemeFromListSheet: View {
    var onDone: () -> Void
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var list = ""
    @State private var day = ThemeDays.freeDay()

    var body: some View {
        NavigationStack {
            Form {
                Picker("List", selection: $list) {
                    Text("Choose…").tag("")
                    ForEach(RoutineLists.available(ctx), id: \.self) { Text($0).tag($0) }
                }
                Picker("Every", selection: $day) { ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) } }
                if !list.isEmpty { Text("On Today: “\(ThemeDays.themeName(for: list))”, with the list's items as its steps.").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
            }
            .navigationTitle("New theme day").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { ThemeDays.makeTheme(list: list, day: day, ctx: ctx); onDone(); dismiss() }.disabled(list.isEmpty) }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ThemeEditSheet: View {
    let routine: Routine
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var days: Set<Int> = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Days") {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                        Toggle(Calendar.current.weekdaySymbols[d - 1], isOn: Binding(get: { days.contains(d) }, set: { if $0 { days.insert(d) } else { days.remove(d) } }))
                    }
                }
                Section("Steps") { ForEach(routine.steps) { Label($0.title, systemImage: "square") } }
                Section {
                    Button("Print this checklist", systemImage: "printer") { ChecklistPrint.present(title: routine.name, items: routine.steps.map(\.title)) }
                    Button("Remove theme day", role: .destructive) { ThemeDays.remove(routine.id); onDone(); dismiss() }
                }
            }
            .navigationTitle(routine.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { ThemeDays.setDays(routine.id, Array(days)); onDone(); dismiss() }.disabled(days.isEmpty) }
            }
            .onAppear { days = Set(routine.days ?? []) }
        }
    }
}
