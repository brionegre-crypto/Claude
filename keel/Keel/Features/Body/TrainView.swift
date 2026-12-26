import SwiftUI
import SwiftData
import Charts

// MARK: - Train: one ready workout, then one set at a time
//
// The home screen answers "what do I do today?" with a workout you can start straight away. During it you see a single
// set in big numbers, or the whole workout as a table; the switch at the top changes between them at any point.

// MARK: Working out what's next (no screen code, so it can be tested)

enum WorkoutFlow {
    struct Spot: Equatable { var exercise: Int; var set: Int }

    /// The next set to do: the rest of this exercise first, then the ones after it, then any you skipped earlier.
    static func next(_ s: StrengthSession, from exercise: Int = 0) -> Spot? {
        let n = s.exercises.count
        guard n > 0 else { return nil }
        let start = min(max(0, exercise), n - 1)
        for k in 0..<n {
            let e = (start + k) % n
            if let i = s.exercises[e].sets.firstIndex(where: { !$0.done }) { return Spot(exercise: e, set: i) }
        }
        return nil
    }

    static func counts(_ s: StrengthSession) -> (done: Int, total: Int) {
        let all = s.exercises.flatMap(\.sets)
        return (all.filter(\.done).count, all.count)
    }

    /// Ticks a set. The weight and reps you used carry to the sets still to come, so you only change them once.
    static func complete(_ s: inout StrengthSession, _ at: Spot) {
        guard s.exercises.indices.contains(at.exercise), s.exercises[at.exercise].sets.indices.contains(at.set) else { return }
        s.exercises[at.exercise].sets[at.set].done = true
        let did = s.exercises[at.exercise].sets[at.set]
        guard !did.warmup else { return }
        for i in s.exercises[at.exercise].sets.indices where i > at.set && !s.exercises[at.exercise].sets[i].done && !s.exercises[at.exercise].sets[i].warmup {
            s.exercises[at.exercise].sets[i].weight = did.weight
            s.exercises[at.exercise].sets[i].reps = did.reps
        }
    }

    /// Fewer exercises and one set less of each (never under two sets or two exercises).
    static func shorter(_ s: StrengthSession) -> StrengthSession {
        var out = s
        out.exercises = s.exercises.prefix(max(2, s.exercises.count - 1)).map { e in
            var e = e
            if e.sets.count > 2 { e.sets.removeLast() }
            return e
        }
        return out
    }

    /// About 15% less weight, rounded to plates you can load.
    static func lighter(_ s: StrengthSession, step: Double) -> StrengthSession {
        var out = s
        for e in out.exercises.indices {
            for i in out.exercises[e].sets.indices where out.exercises[e].sets[i].weight > 0 {
                out.exercises[e].sets[i].weight = max(step, (out.exercises[e].sets[i].weight * 0.85 / step).rounded(.down) * step)
            }
        }
        return out
    }

    /// Rough length: the sets themselves plus rest between them.
    static func minutes(_ s: StrengthSession, rest: Int) -> Int {
        let sets = s.exercises.reduce(0) { $0 + $1.sets.count }
        return max(5, Int((Double(sets * (rest + 45)) / 60 / 5).rounded()) * 5)
    }

    /// The same exercises, weights and reps, ready to do again.
    static func again(_ s: StrengthSession) -> StrengthSession {
        StrengthSession(name: s.name, exercises: s.exercises.map { e in
            let kept = e.sets.filter { $0.done && !$0.warmup }
            return LoggedExercise(exerciseId: e.exerciseId, sets: (kept.isEmpty ? e.sets : kept).map { LiftSet(reps: $0.reps, weight: $0.weight) })
        })
    }
}

/// The workout you're in, saved as you go, so a call, a crash or a flat battery doesn't lose it. Stays on this device.
enum WorkoutDraft {
    static let key = "kitlocal.workout"
    static var current: StrengthSession? {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(StrengthSession.self, from: d) else { return nil }
        // Half a day later it isn't the same workout any more.
        return s.start > Date().addingTimeInterval(-12 * 3600) ? s : nil
    }
    static func save(_ s: StrengthSession?) {
        defer { Task { @MainActor in LiftLink.push() } }            // your Watch follows
        guard let s, !s.exercises.isEmpty, let d = try? JSONEncoder().encode(s) else { UserDefaults.standard.removeObject(forKey: key); return }
        UserDefaults.standard.set(d, forKey: key)
    }

    /// A workout you never finished goes into your history with the sets you ticked, instead of vanishing when you start
    /// another one or half a day passes. `keeping` is the one that's still open.
    @MainActor static func settle(keeping: UUID? = nil) {
        guard let d = UserDefaults.standard.data(forKey: key), var s = try? JSONDecoder().decode(StrengthSession.self, from: d), s.id != keeping else { return }
        save(nil)
        guard s.setCount > 0, !StrengthStore.sessions.contains(where: { $0.id == s.id }) else { return }
        // When it ended isn't known: count the sets you did, not the hours since.
        if s.end == nil { s.end = min(Date(), s.start.addingTimeInterval(Double(max(5, s.setCount * 3)) * 60)) }
        StrengthStore.sessions = StrengthStore.sessions + [s]
    }
}

extension StrengthStore {
    /// Takes workouts out of your history, and out of Apple Health where Keel put them there.
    static func delete(_ ids: Set<UUID>) {
        sessions = sessions.filter { !ids.contains($0.id) }
        for id in ids { StrengthHealth.remove(id) }
    }

    /// Saves a finished workout everywhere it counts. Nil, or nothing ticked, saves nothing.
    static func finish(_ s: StrengthSession?) {
        WorkoutDraft.save(nil)
        if let s { record(s) }
    }

    /// Adds a finished workout to your history. One that's already there (finished on your Watch, then rated on your
    /// iPhone) is updated, not saved to Apple Health or shared a second time.
    static func record(_ s: StrengthSession) {
        guard s.setCount > 0 else { return }
        let known = sessions.contains { $0.id == s.id }
        sessions = sessions.filter { $0.id != s.id } + [s]
        guard !known else { return }
        if !LiftLink.isRecordedOnWatch(s.id) { StrengthHealth.save(s) }
        TeamTraining.post(s)                 // only to teams you chose to share workouts with
    }

    static func session(from r: StrengthRoutine) -> StrengthSession {
        StrengthSession(name: r.name, exercises: r.items.map { item in
            let sug = suggestion(item.exerciseId, targetReps: item.reps)
            let w = sug?.weight ?? last(item.exerciseId)?.sets.last?.weight ?? 0
            return LoggedExercise(exerciseId: item.exerciseId, sets: (0..<max(1, item.sets)).map { _ in LiftSet(reps: sug?.reps ?? item.reps, weight: w) })
        })
    }

    /// An exercise as you did it last time, or three sets to fill in.
    static func fresh(_ ex: Exercise) -> LoggedExercise {
        let before = last(ex.id)?.sets.filter { !$0.warmup } ?? []
        let reps = ex.minutes ? 20 : ex.timed ? 30 : 8
        let sets = before.isEmpty ? (0..<(ex.minutes ? 1 : 3)).map { _ in LiftSet(reps: reps, weight: 0) } : before.map { LiftSet(reps: $0.reps, weight: $0.weight) }
        return LoggedExercise(exerciseId: ex.id, sets: sets)
    }

    static func names(_ s: StrengthSession) -> String { s.exercises.compactMap { ExerciseLibrary.exercise($0.exerciseId)?.name }.joined(separator: ", ") }
}

// MARK: Today's workout

struct BuildWorkoutCard: View {
    let tide: Int?
    var extras: HealthExtras? = nil
    var finished: () -> Void = {}
    @AppStorage(WorkoutBuilder.goalKey) private var goalRaw = TrainingGoal.general.rawValue
    @AppStorage(WorkoutBuilder.kitKey) private var kitRaw = TrainingKit.gym.rawValue
    @AppStorage("strength.rest") private var rest = 90
    @State private var plan: WorkoutBuilder.Plan?
    @State private var routine: StrengthRoutine?
    @State private var variant = 0
    @State private var short = false
    @State private var light = false
    @State private var showWhy = false
    @State private var active: StrengthSession?
    /// Your own changes to today's workout (swaps, sets, order). Kept until you start it or ask for another one.
    @State private var edited: StrengthSession?
    @State private var editing = false
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let session {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Today, about \(WorkoutFlow.minutes(session, rest: rest)) min").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        Text(title(session)).font(DS.Font.title).foregroundStyle(DS.Palette.ink)
                    }
                    Spacer()
                    Menu {
                        Picker("Goal", selection: $goalRaw) { ForEach(TrainingGoal.allCases) { Text($0.label).tag($0.rawValue) } }
                        Button("Equipment and gyms", systemImage: "dumbbell") { choosing = true }
                    } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 32) }
                    .accessibilityLabel("Goal and equipment")
                }
                placeButton
                missingNote(session)
                VStack(spacing: 0) {
                    ForEach(session.exercises) { e in
                        if let ex = ExerciseLibrary.exercise(e.exerciseId) {
                            Divider()
                            HStack {
                                Text(ex.name).foregroundStyle(DS.Palette.ink)
                                Spacer()
                                Text(amount(e, ex)).font(DS.Font.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
                            }
                            .padding(.vertical, 9)
                        }
                    }
                }
                Button { active = session; Haptics.start() } label: {
                    Label("Start", systemImage: "play.fill").font(DS.Font.headline).foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(BodyStyle.swell)
                .accessibilityIdentifier("train.start")
                HStack(spacing: 8) {
                    Button { editing = true } label: { option("Edit", edited != nil) }.accessibilityLabel("Edit workout").accessibilityIdentifier("train.edit")
                    Menu {
                        Button("Another suggestion", systemImage: "arrow.triangle.2.circlepath") { routine = nil; edited = nil; variant += 1; rebuild() }
                        Section("My routines") { ForEach(StrengthStore.routines) { r in Button(r.name) { edited = nil; routine = r } } }
                    } label: { option("Swap", false) }.accessibilityLabel("Swap workout")
                    Button { short.toggle(); Haptics.tap() } label: { option("Shorter", short) }.accessibilityAddTraits(short ? .isSelected : [])
                    Button { light.toggle(); Haptics.tap() } label: { option("Lighter", light) }.accessibilityAddTraits(light ? .isSelected : [])
                }
                .buttonStyle(.plain)
                if routine == nil, let plan {
                    DisclosureGroup("Why this workout", isExpanded: $showWhy) {
                        VStack(alignment: .leading, spacing: 6) { ForEach(plan.why, id: \.self) { Text($0) } }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    }
                    .font(DS.Font.caption).tint(DS.Palette.inkSoft).foregroundStyle(DS.Palette.inkSoft)
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 180) }
        }
        .bodyCard()
        .onAppear(perform: rebuild)
        .onChange(of: goalRaw) { rebuild() }
        .onChange(of: kitRaw) { edited = nil; rebuild() }
        .onChange(of: tide) { rebuild() }
        .sheet(isPresented: $choosing, onDismiss: rebuild) { EquipmentSheet() }       // also when only a gym's list changed
        .sheet(isPresented: $editing) {
            if let session { NavigationStack { WorkoutPlanEditor(session: session, place: kitRaw) { s in edited = s; short = false; light = false } } }
        }
        .fullScreenCover(item: $active) { s in
            NavigationStack { ActiveWorkoutView(session: s) { done in StrengthStore.finish(done); active = nil; edited = nil; rebuild(); finished() } }
        }
    }

    private var session: StrengthSession? {
        guard var s = edited ?? routine.map({ StrengthStore.session(from: $0) }) ?? plan?.session else { return nil }
        if short { s = WorkoutFlow.shorter(s) }
        if light { s = WorkoutFlow.lighter(s, step: StrengthStore.increment) }
        s.start = Date()
        return s
    }

    private var placeButton: some View {
        Button { choosing = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(BodyStyle.swell)
                Text(TrainingPlace.label(kitRaw)).foregroundStyle(DS.Palette.ink)
                Spacer()
                Text("Change").foregroundStyle(DS.Palette.inkSoft)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            }
            .font(.callout).padding(.horizontal, 12).padding(.vertical, 10)
            .background(DS.Palette.ink.opacity(0.06), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Equipment: \(TrainingPlace.label(kitRaw)). Change").accessibilityIdentifier("train.equipment")
    }

    /// A routine (or your edit) that needs something you don't have here.
    @ViewBuilder private func missingNote(_ s: StrengthSession) -> some View {
        let gear = TrainingPlace.gear(kitRaw)
        let n = TrainingPlace.missing(in: s, gear: gear).count
        if n > 0 {
            HStack {
                Text(n == 1 ? "1 exercise needs equipment that isn't here" : "\(n) exercises need equipment that isn't here").foregroundStyle(.orange)
                Spacer()
                Button("Swap them") { edited = TrainingPlace.adapted(s, gear: gear); Haptics.success() }.buttonStyle(.bordered).controlSize(.small)
            }
            .font(DS.Font.caption)
        }
    }

    private func rebuild() {
        let cycle = extras.flatMap { BodyMath.cycle(periodDays: $0.periodDays) }.flatMap { CyclePhase.advice(day: $0.day, length: $0.length) }
        plan = WorkoutBuilder.build(tide: tide, goal: TrainingGoal(rawValue: goalRaw) ?? .general, kit: TrainingKit(rawValue: kitRaw) ?? .gym,
                                    fatigue: StrengthStore.fatigue(), weekSets: StrengthStore.setsPerMuscle(), cycle: cycle, variant: variant,
                                    gear: TrainingPlace.gear(kitRaw), place: TrainingPlace.label(kitRaw))
    }

    /// "Chest and shoulders" says more than "Today's workout".
    private func title(_ s: StrengthSession) -> String {
        if let edited, edited.name != "Today's workout" { return edited.name }
        if let routine { return routine.name }
        if plan?.name == "Recovery mobility" { return "Recovery mobility" }
        var seen: [String] = []
        for e in s.exercises {
            if let m = ExerciseLibrary.exercise(e.exerciseId)?.primary.first?.name, !seen.contains(m) { seen.append(m) }
        }
        guard let first = seen.first else { return s.name }
        return seen.count == 1 ? first : "\(first) and \(seen[1].lowercased())"
    }

    private func amount(_ e: LoggedExercise, _ ex: Exercise) -> String {
        let reps = e.sets.first?.reps ?? 0
        return ex.minutes ? "\(reps) min" : "\(e.sets.count) × \(reps)" + (ex.timed ? " s" : "")
    }

    private func option(_ t: String, _ on: Bool) -> some View {
        Text(t).font(DS.Font.caption).padding(.vertical, 9).frame(maxWidth: .infinity)
            .foregroundStyle(on ? Color.white : DS.Palette.ink)
            .background(on ? AnyShapeStyle(DS.Palette.calm) : AnyShapeStyle(DS.Palette.ink.opacity(0.07)), in: .rect(cornerRadius: 10))
    }
}

// MARK: Home

struct StrengthHomeView: View {
    @State private var sessions: [StrengthSession] = []
    @State private var routines: [StrengthRoutine] = []
    @State private var active: StrengthSession?
    @State private var draft: StrengthSession?
    @State private var engine = BodyEngine.shared
    @AppStorage(StrengthStore.unitKey) private var unit = Locale.current.measurementSystem == .metric ? "kg" : "lb"
    @AppStorage("strength.saveToHealth") private var saveHealth = true
    @Query(filter: #Predicate<TaskItem> { $0.listName == "Health" && !$0.isDone }) private var planned: [TaskItem]

    var body: some View {
        List {
            if let draft {
                Section {
                    Button { active = draft; self.draft = nil } label: {
                        Label("Carry on with \(draft.name)", systemImage: "play.circle.fill").font(DS.Font.headline)
                    }
                    Button("Throw it away", role: .destructive) { WorkoutDraft.save(nil); self.draft = nil }
                } footer: { Text("You left this workout at \(draft.start.formatted(date: .omitted, time: .shortened)). Your sets are saved.") }
            }
            Section { BuildWorkoutCard(tide: engine.today?.tide, finished: load) }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section("This week") {
                NavigationLink { LazyView(TrainingCalendarView()) } label: { week }
                if let r = latestRecord { NavigationLink { LazyView(PersonalRecordsView()) } label: { r } }
            }
            let notes = StrengthCoach.plateaus(in: sessions) + [StrengthCoach.deload(days: engine.days, sessions: sessions)].compactMap { $0 }
            if !notes.isEmpty {
                Section("Coach notes") { ForEach(notes, id: \.self) { Label($0, systemImage: "lightbulb.fill").font(.callout) } }
            }
            Section("Start something else") {
                ForEach(routines) { r in
                    Button { start(StrengthStore.session(from: r)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name).foregroundStyle(DS.Palette.ink)
                            Text(r.items.compactMap { ExerciseLibrary.exercise($0.exerciseId)?.name }.joined(separator: ", "))
                                .font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                        }
                    }
                }
                .onDelete { idx in routines.remove(atOffsets: idx); StrengthStore.routines = routines }
                Button("Empty workout", systemImage: "plus") { start(StrengthSession(name: "Workout")) }
                NavigationLink { LazyView(IntervalsView()) } label: { Label("Intervals", systemImage: "stopwatch.fill") }
                NavigationLink { LazyView(RuckView()) } label: { Label("Rucking", systemImage: "backpack.fill") }
            }
            Section("Recent") {
                if sessions.isEmpty { Text("No workouts yet.").foregroundStyle(DS.Palette.inkSoft) }
                ForEach(sessions.prefix(5)) { s in
                    NavigationLink { LazyView(StrengthSessionView(session: s)) } label: { WorkoutRow(session: s) }
                        .swipeActions(edge: .leading) { Button("Again", systemImage: "arrow.counterclockwise") { start(WorkoutFlow.again(s)) }.tint(DS.Palette.calm) }
                        .contextMenu { Button("Do it again", systemImage: "arrow.counterclockwise") { start(WorkoutFlow.again(s)) } }
                }
                .onDelete(perform: remove)
                if sessions.count > 5 { NavigationLink("All workouts") { LazyView(TrainHistoryView()) } }
            }
            Section {
                NavigationLink { LazyView(StrengthStatsView()) } label: { Label("Muscles and best lifts", systemImage: "chart.bar.fill") }
                NavigationLink { LazyView(MuscleFreshnessView()) } label: { Label("Muscle freshness", systemImage: "figure.stand") }
                NavigationLink { LazyView(PersonalRecordsView()) } label: { Label("Personal records", systemImage: "trophy.fill") }
            }
            Section {
                NavigationLink { LazyView(EquipmentView()) } label: { Label("Equipment and gyms", systemImage: "mappin.and.ellipse") }
                Picker("Units", selection: $unit) { Text("kg").tag("kg"); Text("lb").tag("lb") }.pickerStyle(.segmented)
                Toggle("Save workouts to Apple Health", isOn: $saveHealth)
            } footer: { Text("Turn this off if you also record strength workouts on your Apple Watch, so they aren't counted twice. Workouts logged with Strength sets in Keel on your Watch are only saved once either way.") }
        }
        .navigationTitle("Train")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink { LazyView(TrainingCalendarView()) } label: { Image(systemName: "calendar") }.accessibilityLabel("Training calendar")
            }
        }
        .onAppear(perform: load)
        .fullScreenCover(item: $active) { s in
            NavigationStack { ActiveWorkoutView(session: s) { done in StrengthStore.finish(done); active = nil; load() } }
        }
    }

    private func start(_ s: StrengthSession) { active = s; Haptics.start() }
    private func load() {
        sessions = StrengthStore.sessions.sorted { $0.start > $1.start }
        routines = StrengthStore.routines
        draft = WorkoutDraft.current
        if draft == nil, UserDefaults.standard.data(forKey: WorkoutDraft.key) != nil {
            WorkoutDraft.settle()
            sessions = StrengthStore.sessions.sorted { $0.start > $1.start }
        }
    }
    private func remove(_ idx: IndexSet) {
        StrengthStore.delete(Set(idx.map { sessions[$0].id }))
        load()
    }

    private var week: some View {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? cal.startOfDay(for: Date())
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let trained = Set(sessions.prefix(30).map { cal.startOfDay(for: $0.start) } + engine.days.suffix(8).filter { !$0.workouts.isEmpty }.map { cal.startOfDay(for: $0.day) })
        let ahead = Set(planned.compactMap(\.dueDate).map { cal.startOfDay(for: $0) })
        return HStack {
            ForEach(days, id: \.self) { d in
                let did = trained.contains(d), plan = ahead.contains(d)
                VStack(spacing: 6) {
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    ZStack {
                        Circle().fill(did ? DS.Palette.calm : plan ? DS.Palette.ink.opacity(0.1) : .clear)
                        Circle().strokeBorder(cal.isDateInToday(d) ? BodyStyle.swell : DS.Palette.ink.opacity(did ? 0 : 0.18), lineWidth: cal.isDateInToday(d) ? 2 : 1)
                        if did { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white) }
                    }
                    .frame(width: 28, height: 28)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(d.formatted(.dateTime.weekday(.wide)) + (did ? ", trained" : plan ? ", workout planned" : ""))
            }
        }
        .padding(.vertical, 4)
    }

    private var latestRecord: Label<Text, Image>? {
        guard let s = sessions.first, let p = StrengthStore.records(in: s).first else { return nil }
        let value = p.exercise.bodyweight ? p.exercise.amount(Int(p.value)) : StrengthStore.format(p.value) + " estimated max"
        return Label("New best: \(p.exercise.name), \(value)", systemImage: "trophy.fill")
    }
}

private struct WorkoutRow: View {
    let session: StrengthSession
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(session.name).font(DS.Font.headline)
                Spacer()
                Text("Strain \(StrengthStore.strain(session))").font(DS.Font.caption).foregroundStyle(BodyStyle.swell)
            }
            Text("\(session.start.formatted(date: .abbreviated, time: .shortened)) · \(session.minutes) min · \(session.setCount) sets").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            if let n = session.note, !n.isEmpty { Text(n).font(.caption).lineLimit(2) }
        }
    }
}

struct TrainHistoryView: View {
    @State private var sessions: [StrengthSession] = []
    var body: some View {
        List {
            ForEach(sessions) { s in
                NavigationLink { LazyView(StrengthSessionView(session: s)) } label: { WorkoutRow(session: s) }
                    .contextMenu { TeamShareButton { .workout(s) } }
            }
                .onDelete { idx in
                    StrengthStore.delete(Set(idx.map { sessions[$0].id }))
                    sessions.remove(atOffsets: idx)
                }
        }
        .navigationTitle("All workouts")
        .onAppear { sessions = StrengthStore.sessions.sorted { $0.start > $1.start } }
    }
}

/// Hard sets for each muscle this week, and your best lifts.
struct StrengthStatsView: View {
    var body: some View {
        let sessions = StrengthStore.sessions
        let sets = StrengthStore.setsPerMuscle(in: sessions)
        let best = StrengthStore.bests(in: sessions).sorted { $0.value > $1.value }.prefix(12)
        List {
            Section {
                if sets.isEmpty {
                    Text("Log a workout to see hard sets per muscle. Around 10 to 20 a week for each muscle suits most people.").foregroundStyle(DS.Palette.inkSoft)
                } else {
                    Chart(Muscle.allCases.filter { (sets[$0] ?? 0) > 0 }) { m in
                        BarMark(x: .value("Sets", sets[m] ?? 0), y: .value("Muscle", m.name))
                            .foregroundStyle((sets[m] ?? 0) >= 10 ? DS.Palette.calm : BodyStyle.swell).cornerRadius(4)
                    }
                    .chartXAxis { AxisMarks(values: [0, 10, 20]) }
                    .frame(height: CGFloat(max(3, sets.count)) * 26)
                }
            } header: { Text("Hard sets this week") } footer: { Text("Green means 10 or more.") }
            if !best.isEmpty {
                Section("Best lifts (estimated 1-rep max)") {
                    ForEach(Array(best), id: \.key) { id, value in
                        if let ex = ExerciseLibrary.exercise(id) {
                            NavigationLink { LazyView(ExerciseHistoryView(exercise: ex)) } label: {
                                LabeledContent(ex.name, value: ex.bodyweight ? ex.amount(Int(value)) : StrengthStore.format(value))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Muscles and best lifts")
    }
}

// MARK: During the workout

struct ActiveWorkoutView: View {
    @State var session: StrengthSession
    var done: (StrengthSession?) -> Void
    /// Your choice is remembered: false shows one set at a time, true the whole workout as a table.
    @AppStorage("strength.table") private var table = false
    @AppStorage("strength.rest") private var restSeconds = 90
    @State private var spot = WorkoutFlow.Spot(exercise: 0, set: 0)
    @State private var restEnds: Date?
    @State private var adding = false
    @State private var swapping: LoggedExercise?
    @State private var howTo: Exercise?
    @State private var plates: PlateWeight?
    @State private var summary = false
    @State private var leaving = false
    @Environment(\.scenePhase) private var phase
    private struct PlateWeight: Identifiable { let id: Double }

    // In two halves: one long chain is more than the compiler will work through.
    private var page: some View {
        let n = WorkoutFlow.counts(session)
        return ScrollView {
            VStack(spacing: 14) {
                Picker("View", selection: $table) { Text("One at a time").tag(false); Text("Table").tag(true) }
                    .pickerStyle(.segmented).accessibilityIdentifier("workout.view")
                HStack(spacing: 10) {
                    TimelineView(.periodic(from: session.start, by: 1)) { tl in
                        Text(Kit.clock(max(0, Int(tl.date.timeIntervalSince(session.start)))))
                    }
                    ProgressView(value: Double(n.done), total: Double(max(1, n.total))).tint(BodyStyle.swell)
                    Text("\(n.done) of \(n.total) sets")
                }
                .font(DS.Font.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
                if session.exercises.isEmpty { empty } else if table { tableView } else { focusView }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.Palette.canvas)
        .safeAreaInset(edge: .bottom) { if restEnds != nil { restBar } }
        .navigationTitle(session.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Exit") { if n.done == 0 { leave() } else { leaving = true } } }
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Add exercises", systemImage: "plus") { adding = true }
                    Picker("Rest between sets", selection: $restSeconds) {
                        ForEach(Array(stride(from: 30, through: 300, by: 15)), id: \.self) { s in Text(s < 60 ? "\(s) s" : Kit.clock(s)).tag(s) }
                    }
                    .pickerStyle(.menu)
                }
            }
            ToolbarItem(placement: .confirmationAction) { Button("Finish") { finish() }.fontWeight(.semibold).accessibilityIdentifier("workout.finish") }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
    }

    var body: some View {
        sheets.sheet(item: $swapping) { e in
            SwapExerciseView(exerciseId: e.exerciseId, used: Set(session.exercises.map(\.exerciseId))) { ex in swap(e, for: ex); swapping = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: LiftLink.changed)) { _ in followWatch() }
        .onReceive(NotificationCenter.default.publisher(for: LiftLink.ended)) { note in
            guard let id = note.object as? UUID, id == session.id, !summary else { return }
            stopRest()
            if let saved = StrengthStore.sessions.first(where: { $0.id == id }) { session = saved }
            summary = true
        }
        .onChange(of: phase) { _, now in if now == .active { followWatch() } }
    }

    /// Sets ticked on your Watch, or while Keel was in the background.
    private func followWatch() {
        guard let saved = WorkoutDraft.current, saved.id == session.id, saved != session else { return }
        withAnimation(DS.spring) {
            session = saved
            if currentIsDone { spot = WorkoutFlow.next(saved, from: spot.exercise) ?? spot }
        }
    }

    private var sheets: some View {
        page
        .confirmationDialog("Leave this workout?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Save it and finish") { finish() }
            Button("Throw it away", role: .destructive) { leave() }
        }
        .onAppear { WorkoutDraft.settle(keeping: session.id); spot = WorkoutFlow.next(session) ?? spot; WorkoutDraft.save(session) }
        .onChange(of: session) { _, s in WorkoutDraft.save(s) }
        .task(id: restEnds) {
            guard let end = restEnds else { return }
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            Haptics.milestone()
            withAnimation(DS.spring) { restEnds = nil }
        }
        .sheet(item: $howTo) { ex in
            NavigationStack { ExerciseHistoryView(exercise: ex).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { howTo = nil } } } }
        }
        .sheet(item: $plates) { w in
            NavigationStack { PlateCalculatorView(weight: w.id, unit: StrengthStore.unit).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { plates = nil } } } }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $adding) {
            ExercisePicker(already: session.exercises.map(\.exerciseId)) { picked in
                let first = session.exercises.count
                session.exercises += picked.map(StrengthStore.fresh)
                if !picked.isEmpty, WorkoutFlow.counts(session).done == 0 || currentIsDone { spot = WorkoutFlow.next(session, from: first) ?? spot }
                adding = false
            }
        }
        .sheet(isPresented: $summary) { WorkoutSummary(session: $session) { summary = false; done(session) } }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No exercises yet", systemImage: "dumbbell")
        } actions: { Button("Add exercises") { adding = true }.buttonStyle(.borderedProminent).tint(BodyStyle.swell) }
        .padding(.top, 60)
    }

    // MARK: One at a time

    private var currentIsDone: Bool { currentSet?.done ?? true }
    private var currentExercise: LoggedExercise? { session.exercises.indices.contains(spot.exercise) ? session.exercises[spot.exercise] : nil }
    private var currentSet: LiftSet? {
        guard let e = currentExercise, e.sets.indices.contains(spot.set) else { return nil }
        return e.sets[spot.set]
    }

    @ViewBuilder private var focusView: some View {
        if let e = currentExercise, let ex = ExerciseLibrary.exercise(e.exerciseId) {
            VStack(spacing: 4) {
                HStack {
                    Button("Previous exercise", systemImage: "chevron.left") { go(-1) }.disabled(spot.exercise == 0)
                    Text(ex.name).font(DS.Font.title).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    Button("Next exercise", systemImage: "chevron.right") { go(1) }.disabled(spot.exercise >= session.exercises.count - 1)
                }
                .labelStyle(.iconOnly)
                Text(subtitle(e, ex)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(Array(e.sets.enumerated()), id: \.element.id) { i, s in setChip(i, s, e) } }.frame(maxWidth: .infinity)
            }
            HowToCard(exercise: ex) { howTo = ex }
            if let s = currentSet {
                if !ex.bodyweight {
                    BigNumber(value: binding(e.id, s.id, \.weight), unit: StrengthStore.unit, step: StrengthStore.increment, decimals: true)
                        .id("weight-\(s.id)")          // a new set starts clean: what you typed for the last one doesn't stay on screen
                }
                BigNumber(value: reps(e.id, s.id), unit: ex.minutes ? "minutes" : ex.timed ? "seconds" : "reps", step: ex.timed ? 5 : 1, decimals: false)
                    .id("reps-\(s.id)")
                if s.done {
                    Button { if let next = WorkoutFlow.next(session, from: spot.exercise) { spot = next } else { finish() } } label: {
                        bigLabel(WorkoutFlow.next(session) == nil ? "Finish workout" : "Next set", "arrow.right")
                    }
                    .buttonStyle(.borderedProminent).tint(BodyStyle.swell)
                    Button("Not done yet") { update(e.id, s.id) { $0.done = false } }.font(DS.Font.caption)
                } else {
                    Button { complete() } label: { bigLabel("Set done", "checkmark") }
                        .buttonStyle(.borderedProminent).tint(BodyStyle.swell).accessibilityIdentifier("workout.setDone")
                }
            }
            if let sug = StrengthStore.suggestion(e.exerciseId, targetReps: e.sets.first?.reps ?? 8) {
                Text(sug.why).font(DS.Font.caption).foregroundStyle(DS.Palette.calm).multilineTextAlignment(.center)
            }
            if let up = upNext { Text("Next: \(up)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            HStack {
                Button("Add set", systemImage: "plus") { addSet(e.id) }
                Spacer()
                exerciseMenu(e, ex) { Label("More", systemImage: "ellipsis") }
            }
            .font(DS.Font.caption)
            TextField("Note", text: note(e.id), axis: .vertical).font(.callout).padding(12).background(DS.Palette.elevated, in: .rect(cornerRadius: 12))
        } else if let e = currentExercise { unknown(e) }
    }

    /// An exercise this device doesn't have (one of someone else's own, or one you deleted).
    private func unknown(_ e: LoggedExercise) -> some View {
        VStack(spacing: 12) {
            Text(e.exerciseId.replacingOccurrences(of: "custom-", with: "").replacingOccurrences(of: "-", with: " ").capitalized).font(DS.Font.title)
            Text("This exercise isn't in your library on this device.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            HStack {
                Button("Remove it", role: .destructive) { removeExercise(e.id) }
                if session.exercises.count > 1 && !table { Button("Next exercise") { go(spot.exercise == session.exercises.count - 1 ? -spot.exercise : 1) } }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity).bodyCard()
    }

    private func bigLabel(_ t: String, _ icon: String) -> some View {
        Label(t, systemImage: icon).font(.title3.weight(.semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 10)
    }

    private func subtitle(_ e: LoggedExercise, _ ex: Exercise) -> String {
        let set = currentSet?.warmup == true ? "Warm-up" : "Set \(spot.set + 1) of \(e.sets.count)"
        guard let l = lastTime(ex, spot.set) else { return set }
        return "\(set) · last time \(l)"
    }

    /// What you did for this set last time, "135 × 8".
    private func lastTime(_ ex: Exercise, _ i: Int) -> String? {
        let before = StrengthStore.last(ex.id)?.sets.filter { $0.done && !$0.warmup } ?? []
        guard let s = before.indices.contains(i) ? before[i] : before.last else { return nil }
        return ex.bodyweight ? "\(s.reps)" : "\(s.weight.formatted()) × \(s.reps)"
    }

    private var upNext: String? {
        guard let e = currentExercise, spot.set == e.sets.count - 1 else { return nil }
        let later = session.exercises.dropFirst(spot.exercise + 1).first(where: { x in x.sets.contains(where: { !$0.done }) })
        return later.flatMap { ExerciseLibrary.exercise($0.exerciseId)?.name }
    }

    private func setChip(_ i: Int, _ s: LiftSet, _ e: LoggedExercise) -> some View {
        let on = i == spot.set
        return Button { spot.set = i; Haptics.tap() } label: {
            Group { if s.done { Image(systemName: "checkmark") } else { Text(s.warmup ? "W" : "\(i + 1)") } }
                .font(.callout.weight(.semibold)).frame(width: 40, height: 40)
                .foregroundStyle(s.done ? Color.white : DS.Palette.ink)
                .background(s.done ? DS.Palette.calm : DS.Palette.elevated, in: Circle())
                .overlay { if on { Circle().strokeBorder(DS.Palette.ink, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel((s.warmup ? "Warm-up" : "Set \(i + 1)") + (s.done ? ", done" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func go(_ by: Int) {
        let e = spot.exercise + by
        guard session.exercises.indices.contains(e) else { return }
        let i = session.exercises[e].sets.firstIndex(where: { !$0.done }) ?? 0
        withAnimation(DS.spring) { spot = .init(exercise: e, set: i) }
        Haptics.tap()
    }

    private func complete() {
        WorkoutFlow.complete(&session, spot)
        Haptics.done()
        guard let next = WorkoutFlow.next(session, from: spot.exercise) else { stopRest(); return }
        withAnimation(DS.spring) { spot = next }
        startRest()
    }

    // MARK: Table

    @ViewBuilder private var tableView: some View {
        ForEach(session.exercises) { e in
            if let ex = ExerciseLibrary.exercise(e.exerciseId) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(ex.name).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                        Spacer()
                        Button("How to do \(ex.name)", systemImage: "info.circle") { howTo = ex }.labelStyle(.iconOnly).frame(width: 40, height: 32)
                        exerciseMenu(e, ex) { Image(systemName: "ellipsis").frame(width: 40, height: 32) }.accessibilityLabel("More for \(ex.name)")
                    }
                    HStack(spacing: 8) {
                        Text("Set").frame(width: 32, alignment: .leading)
                        Text("Last time").frame(maxWidth: .infinity, alignment: .leading)
                        if !ex.bodyweight { Text(StrengthStore.unit).frame(width: 72) }
                        Text(ex.minutes ? "Min" : ex.timed ? "Sec" : "Reps").frame(width: 58)
                        Color.clear.frame(width: 40, height: 1)
                    }
                    .font(.caption2).foregroundStyle(DS.Palette.inkSoft).accessibilityHidden(true)
                    ForEach(Array(e.sets.enumerated()), id: \.element.id) { i, s in row(i, s, e, ex) }
                    Button("Add set", systemImage: "plus") { addSet(e.id) }.font(DS.Font.caption).frame(maxWidth: .infinity).padding(.top, 2)
                    if !e.note.isEmpty { TextField("Note", text: note(e.id), axis: .vertical).font(.caption) }
                }
                .bodyCard()
            } else { unknown(e) }
        }
        Button("Add exercises", systemImage: "plus") { adding = true }.buttonStyle(.bordered).controlSize(.large)
    }

    private func row(_ i: Int, _ s: LiftSet, _ e: LoggedExercise, _ ex: Exercise) -> some View {
        HStack(spacing: 8) {
            Menu {
                Button(s.warmup ? "Count as a working set" : "Mark as warm-up", systemImage: "flame") { update(e.id, s.id) { $0.warmup.toggle() } }
                effort(e, s)
                Button("Delete set", systemImage: "trash", role: .destructive) { removeSet(e.id, s.id) }
            } label: {
                Text(s.warmup ? "W" : "\(i + 1)").font(.callout.weight(.semibold)).foregroundStyle(s.warmup ? .orange : DS.Palette.ink)
                    .frame(width: 32, height: 36).background(DS.Palette.ink.opacity(0.06), in: .rect(cornerRadius: 8))
            }
            .accessibilityLabel(s.warmup ? "Warm-up options" : "Set \(i + 1) options")
            Text((lastTime(ex, i) ?? "–") + (s.rpe.map { " · RPE \($0)" } ?? "")).font(.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
            if !ex.bodyweight { box(NumberField(name: "Weight, set \(i + 1)", value: binding(e.id, s.id, \.weight), decimals: true), 72, s.done) }
            box(NumberField(name: "Reps, set \(i + 1)", value: reps(e.id, s.id), decimals: false), 58, s.done)
            Button { tick(e, s, i) } label: {
                Image(systemName: s.done ? "checkmark.square.fill" : "square").font(.title2).foregroundStyle(s.done ? DS.Palette.calm : DS.Palette.inkSoft).frame(width: 40, height: 40)
            }
            .buttonStyle(.plain).accessibilityLabel(s.done ? "Set \(i + 1) done" : "Mark set \(i + 1) done")
        }
    }

    private func box(_ f: NumberField, _ width: CGFloat, _ done: Bool) -> some View {
        f.font(.callout.weight(.semibold)).multilineTextAlignment(.center).frame(width: width, height: 36)
            .background(done ? DS.Palette.calm.opacity(0.18) : DS.Palette.ink.opacity(0.06), in: .rect(cornerRadius: 8))
    }

    private func tick(_ e: LoggedExercise, _ s: LiftSet, _ i: Int) {
        if s.done { update(e.id, s.id) { $0.done = false }; Haptics.tap(); return }
        guard let x = session.exercises.firstIndex(where: { $0.id == e.id }) else { return }
        WorkoutFlow.complete(&session, .init(exercise: x, set: i))
        Haptics.done()
        if let next = WorkoutFlow.next(session, from: x) { spot = next; startRest() } else { stopRest() }
    }

    // MARK: Shared pieces

    @ViewBuilder private func effort(_ e: LoggedExercise, _ s: LiftSet) -> some View {
        Menu("How hard was it?") {
            ForEach(6...10, id: \.self) { r in
                Button { update(e.id, s.id) { $0.rpe = r } } label: {
                    Label(r == 10 ? "10, nothing left" : "\(r), \(10 - r) more in the tank", systemImage: s.rpe == r ? "checkmark" : "")
                }
            }
        }
    }

    private func exerciseMenu<L: View>(_ e: LoggedExercise, _ ex: Exercise, @ViewBuilder label: () -> L) -> some View {
        let top = e.sets.map(\.weight).max() ?? 0
        return Menu {
            if !table, let s = currentSet {
                effort(e, s)
                Button(s.warmup ? "Count as a working set" : "Mark as warm-up", systemImage: "flame") { update(e.id, s.id) { $0.warmup.toggle() } }
                Button("Delete this set", systemImage: "minus.circle", role: .destructive) { removeSet(e.id, s.id) }
            }
            if !ex.bodyweight, top > PlateMath.bar(StrengthStore.unit), !e.sets.contains(where: \.warmup) {
                Button("Add warm-up sets", systemImage: "flame") { addWarmups(e.id, top) }
            }
            if ["Barbell", "Trap bar"].contains(ex.equipment) {
                Button("Which plates?", systemImage: "circle.circle") { plates = PlateWeight(id: max(top, PlateMath.bar(StrengthStore.unit))) }
            }
            if table, e.note.isEmpty { Button("Add a note", systemImage: "note.text") { note(e.id).wrappedValue = " " } }
            Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath") { swapping = e }
            Button("Do later", systemImage: "arrow.down.to.line") { later(e.id) }.disabled(session.exercises.last?.id == e.id)
            Button("Remove exercise", systemImage: "trash", role: .destructive) { removeExercise(e.id) }
        } label: { label() }
    }

    private func update(_ e: UUID, _ s: UUID, _ change: (inout LiftSet) -> Void) {
        guard let x = session.exercises.firstIndex(where: { $0.id == e }), let i = session.exercises[x].sets.firstIndex(where: { $0.id == s }) else { return }
        change(&session.exercises[x].sets[i])
    }
    private func find(_ e: UUID, _ s: UUID) -> LiftSet? { session.exercises.first(where: { $0.id == e })?.sets.first(where: { $0.id == s }) }
    // By id, not position: a field still open when its set is deleted then writes nowhere instead of crashing.
    private func binding(_ e: UUID, _ s: UUID, _ path: WritableKeyPath<LiftSet, Double>) -> Binding<Double> {
        Binding(get: { find(e, s)?[keyPath: path] ?? 0 }, set: { v in update(e, s) { $0[keyPath: path] = min(2000, max(0, v)) } })
    }
    private func reps(_ e: UUID, _ s: UUID) -> Binding<Double> {
        Binding(get: { Double(find(e, s)?.reps ?? 0) }, set: { v in update(e, s) { $0.reps = Int(min(9999, max(0, v))) } })
    }
    private func note(_ e: UUID) -> Binding<String> {
        Binding(get: { session.exercises.first(where: { $0.id == e })?.note ?? "" },
                set: { v in if let x = session.exercises.firstIndex(where: { $0.id == e }) { session.exercises[x].note = v } })
    }

    /// Sets you've done stay under the old exercise; the ones left move to the new one.
    private func swap(_ old: LoggedExercise, for ex: Exercise) {
        guard let x = session.exercises.firstIndex(where: { $0.id == old.id }) else { return }
        let now = session.exercises[x]
        let finished = now.sets.filter(\.done)
        if finished.isEmpty {
            session.exercises[x] = TrainingPlace.swapped(now, for: ex)
            spot = .init(exercise: x, set: 0)
        } else {
            var rest = now
            rest.sets = now.sets.filter { !$0.done }
            if rest.sets.isEmpty { rest.sets = [now.sets[now.sets.count - 1]] }
            session.exercises[x].sets = finished
            session.exercises.insert(TrainingPlace.swapped(rest, for: ex), at: x + 1)
            spot = .init(exercise: x + 1, set: 0)
        }
    }

    private func addSet(_ e: UUID) {
        guard let x = session.exercises.firstIndex(where: { $0.id == e }) else { return }
        let last = session.exercises[x].sets.last
        session.exercises[x].sets.append(LiftSet(reps: last?.reps ?? 8, weight: last?.weight ?? 0))
        if currentIsDone { spot = .init(exercise: x, set: session.exercises[x].sets.count - 1) }
        Haptics.tap()
    }
    private func addWarmups(_ e: UUID, _ top: Double) {
        guard let x = session.exercises.firstIndex(where: { $0.id == e }) else { return }
        session.exercises[x].sets.insert(contentsOf: PlateMath.warmups(to: top, unit: StrengthStore.unit, step: StrengthStore.increment), at: 0)
        if spot.exercise == x { spot.set = 0 }
    }
    private func removeSet(_ e: UUID, _ s: UUID) {
        guard let x = session.exercises.firstIndex(where: { $0.id == e }) else { return }
        session.exercises[x].sets.removeAll { $0.id == s }
        if session.exercises[x].sets.isEmpty { session.exercises.remove(at: x) }
        settle()
    }
    private func removeExercise(_ e: UUID) { session.exercises.removeAll { $0.id == e }; settle() }
    private func later(_ e: UUID) {
        guard let x = session.exercises.firstIndex(where: { $0.id == e }) else { return }
        let moved = session.exercises.remove(at: x)
        session.exercises.append(moved)
        settle()
    }
    /// After something is removed or moved, land on a set that exists.
    private func settle() { spot = WorkoutFlow.next(session, from: spot.exercise) ?? .init(exercise: max(0, min(spot.exercise, session.exercises.count - 1)), set: 0) }

    // MARK: Rest and finishing

    private var restBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer")
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                Text("Rest \(Kit.clock(max(0, Int((restEnds?.timeIntervalSince(tl.date) ?? 0).rounded(.up)))))").font(DS.Font.headline).monospacedDigit()
            }
            Spacer()
            Button("+15 s") { if let r = restEnds { restEnds = r.addingTimeInterval(15); scheduleRest() } }
            Button("Skip") { stopRest() }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, DS.Space.m).padding(.vertical, 10)
        .background(.bar)
    }

    private func startRest() { withAnimation(DS.spring) { restEnds = Date().addingTimeInterval(Double(restSeconds)) }; scheduleRest() }
    private func stopRest() { withAnimation(DS.spring) { restEnds = nil }; LiftLink.restEnds = nil; LiftLink.push(); Kit.cancel(["strength.rest"]) }
    private func scheduleRest() {
        LiftLink.restEnds = restEnds; LiftLink.push()
        Kit.cancel(["strength.rest"])
        if let restEnds { Kit.notify("strength.rest", title: "Rest over", body: "Time for your next set.", at: restEnds) }
    }
    private func leave() { stopRest(); done(nil) }
    private func finish() {
        stopRest()
        for i in session.exercises.indices { session.exercises[i].note = session.exercises[i].note.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard session.setCount > 0 else { done(nil); return }
        session.end = Date()
        summary = true
        Haptics.milestone()
    }
}

/// The first instruction, with the rest a tap away.
private struct HowToCard: View {
    let exercise: Exercise
    var open: () -> Void
    @State private var first: String?
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: exercise.category == "Strength" ? "dumbbell.fill" : "figure.cooldown").font(.title2).foregroundStyle(BodyStyle.swell).frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("How to do it").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    Text(first ?? "Works \(exercise.primary.map { $0.name.lowercased() }.joined(separator: ", "))").font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            .bodyCard()
        }
        .buttonStyle(.plain)
        .task(id: exercise.id) { first = await ExerciseSteps.shared.steps(for: exercise.id).first }
    }
}

/// A number you can hit mid-set: big plus and minus, or tap it to type.
private struct BigNumber: View {
    @Binding var value: Double
    let unit: String
    let step: Double
    let decimals: Bool
    var body: some View {
        HStack {
            button("minus", "Less") { value = max(0, value - step) }
            VStack(spacing: 0) {
                NumberField(name: unit, value: $value, decimals: decimals)
                    .font(.system(size: 52, weight: .semibold, design: PaletteCache.look.display)).multilineTextAlignment(.center)
                Text(unit).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).accessibilityHidden(true)
            }
            button("plus", "More") { value += step }
        }
        .bodyCard()
    }
    private func button(_ icon: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button { act(); Haptics.tap() } label: {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink).frame(width: 56, height: 56).background(DS.Palette.ink.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel("\(label) \(unit)")
    }
}

/// Clears when you tap it, so typing replaces the number; leaving it empty keeps what was there.
struct NumberField: View {
    let name: String
    @Binding var value: Double
    let decimals: Bool
    @State private var text = ""
    @FocusState private var on: Bool
    var body: some View {
        TextField(name, text: $text, prompt: Text(value.formatted()))
            .keyboardType(decimals ? .decimalPad : .numberPad).monospacedDigit().focused($on)
            .onAppear { text = show(value) }
            .onChange(of: text) { _, t in if on, let v = Double(t.replacingOccurrences(of: ",", with: ".")) { value = v } }
            .onChange(of: value) { _, v in if !on || Double(text.replacingOccurrences(of: ",", with: ".")) != v { text = show(v) } }
            .onChange(of: on) { _, now in text = now ? "" : show(value) }
            .accessibilityLabel(name).accessibilityValue(value.formatted())
    }
    private func show(_ v: Double) -> String { v.formatted(.number.grouping(.never)) }
}

// MARK: Finishing

struct WorkoutSummary: View {
    @Binding var session: StrengthSession
    var close: () -> Void
    @State private var routineName = ""
    @State private var saved = false

    var body: some View {
        let records = StrengthStore.records(in: session)
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 6) {
                        Text("\(max(1, session.minutes)) min").font(DS.Font.hero)
                        Text("\(session.setCount) sets" + (session.volume > 0 ? ", \(StrengthStore.format(session.volume)) lifted" : "")).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
                if !records.isEmpty {
                    Section("New bests") {
                        ForEach(records) { p in
                            Label {
                                Text(p.exercise.name)
                                Text(p.exercise.bodyweight ? p.exercise.amount(Int(p.value)) : "\(StrengthStore.format(p.value)) estimated 1-rep max")
                            } icon: { Image(systemName: "trophy.fill").foregroundStyle(.orange) }
                        }
                    }
                }
                WorkoutReflection(feeling: $session.feeling, note: Binding(get: { session.note ?? "" }, set: { session.note = $0.isEmpty ? nil : $0 }))
                Section {
                    LabeledContent("Muscular strain", value: "\(StrengthStore.strain(session)) of 100")
                    if let ready = RecoveryTime.readyAt(days: BodyEngine.shared.days, sessions: StrengthStore.sessions + [session], tide: BodyEngine.shared.today?.tide) {
                        LabeledContent("Ready to go hard again", value: ready.formatted(.dateTime.weekday(.wide).hour()))
                    }
                }
                Section {
                    TeamShareButton(title: "Share this workout") { .workout(session) }
                    if saved { Label("Saved to your routines", systemImage: "checkmark") } else {
                        HStack {
                            TextField("Save as a routine", text: $routineName)
                            Button("Save", action: saveRoutine).disabled(routineName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            }
            .navigationTitle("Workout done").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close).fontWeight(.semibold).accessibilityIdentifier("workout.close") } }
        }
        .interactiveDismissDisabled()
    }

    private func saveRoutine() {
        let items = session.exercises.map { e in
            StrengthRoutine.Item(exerciseId: e.exerciseId, sets: max(1, e.sets.filter { !$0.warmup }.count), reps: e.sets.last?.reps ?? 8)
        }
        StrengthStore.routines = StrengthStore.routines + [StrengthRoutine(name: routineName, items: items)]
        saved = true; Haptics.success()
    }

    /// The workout in plain words: what you did, nothing about your body.
    @MainActor static func text(_ s: StrengthSession) -> String {
        var lines = ["\(s.name), \(max(1, s.minutes)) min"]
        for e in s.exercises {
            let sets = e.sets.filter { $0.done && !$0.warmup }
            guard !sets.isEmpty, let ex = ExerciseLibrary.exercise(e.exerciseId) else { continue }
            lines.append("\(ex.name): " + sets.map { ex.bodyweight ? ex.amount($0.reps) : "\(StrengthStore.format($0.weight)) × \($0.reps)" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: Adding exercises

struct ExercisePicker: View {
    var already: [String] = []
    var pick: ([Exercise]) -> Void
    private enum Source: String, CaseIterable { case forYou = "For you", recent = "Recent", all = "All" }
    @State private var source = Source.forYou
    @State private var search = ""
    @State private var muscle: Muscle?
    @State private var kind = "Any"
    @State private var equipment = "Any"
    @State private var picked: [Exercise] = []
    @State private var info: Exercise?
    @State private var results: [Exercise] = []
    @State private var choosing = false
    @AppStorage(WorkoutBuilder.kitKey) private var place = TrainingKit.gym.rawValue
    @AppStorage("strength.picker.here") private var onlyHere = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $source) { ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Section {
                    Picker("Muscle", selection: $muscle) { Text("Any").tag(Muscle?.none); ForEach(Muscle.allCases) { Text($0.name).tag(Muscle?.some($0)) } }
                    Picker("Equipment", selection: $equipment) {
                        ForEach(["Any", "Bodyweight", "Dumbbell", "Barbell", "Kettlebell", "Cable", "Machine", "Band", "Other"], id: \.self) { Text($0) }
                    }
                    if place != TrainingKit.gym.rawValue { Toggle("Only what I can do here", isOn: $onlyHere) }
                    Button { choosing = true } label: { LabeledContent("Training at", value: TrainingPlace.label(place)) }
                    Picker("Kind", selection: $kind) { ForEach(["Any", "Strength", "Cardio", "Mobility", "Yoga"], id: \.self) { Text($0) } }
                }
                Section {
                    if results.isEmpty { Text(source == .recent ? "Exercises you've done show here." : "Nothing matches.").foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(results) { ex in row(ex) }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(ExerciseLibrary.all.count.formatted()) exercises")
            .navigationTitle("Add exercises").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $info) { ExerciseHistoryView(exercise: $0) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(picked.isEmpty ? "Add" : "Add \(picked.count)") { pick(picked) }.disabled(picked.isEmpty) }
            }
            .sheet(isPresented: $choosing, onDismiss: { results = find() }) { EquipmentSheet() }
            .task(id: [search, source.rawValue, muscle?.rawValue ?? "", kind, equipment, place, onlyHere ? "here" : ""]) {
                if !search.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }      // one search per pause, not per letter
                guard !Task.isCancelled else { return }
                results = find()
            }
        }
    }

    private func row(_ ex: Exercise) -> some View {
        let on = picked.contains(ex)
        return HStack {
            Button { if on { picked.removeAll { $0 == ex } } else { picked.append(ex) }; Haptics.tap() } label: {
                HStack(spacing: 12) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? DS.Palette.calm : DS.Palette.inkSoft)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ex.name).foregroundStyle(DS.Palette.ink)
                        Text(ex.primary.map(\.name).joined(separator: ", ") + ", " + ex.equipment.lowercased()).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            Button("How to do \(ex.name)", systemImage: "info.circle") { info = ex }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }

    private func find() -> [Exercise] {
        // Every word you type has to match, in any order. Typing always searches everything.
        let words = search.split(separator: " ").map(String.init)
        let pool: [Exercise] = !words.isEmpty || source == .all ? ExerciseLibrary.all + StrengthStore.custom : source == .recent ? recent : suggested
        let gear = onlyHere ? TrainingPlace.gear(place) : nil
        return pool.filter { ex in
            if !TrainingPlace.fits(ex, gear) { return false }
            if kind != "Any", ex.category != kind { return false }
            if equipment != "Any", ex.equipment != equipment { return false }
            if let m = muscle, !ex.primary.contains(m), !ex.secondary.contains(m) { return false }
            let text = ex.name + " " + ex.equipment
            return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }

    private var recent: [Exercise] {
        var seen = Set<String>()
        return StrengthStore.sessions.sorted { $0.start > $1.start }.prefix(40).flatMap(\.exercises).filter { seen.insert($0.exerciseId).inserted }.compactMap { ExerciseLibrary.exercise($0.exerciseId) }
    }

    /// Works the same muscles as what's in the workout, ones you've done before first. An empty workout gets the classics.
    private var suggested: [Exercise] {
        let mine = Set(already)
        let working = Set(already.compactMap { ExerciseLibrary.exercise($0) }.flatMap(\.primary))
        let pool = ExerciseLibrary.core.filter { ex in ex.isLoad && !mine.contains(ex.id) && (muscle != nil || working.isEmpty || ex.primary.first.map { working.contains($0) } == true) }
        let known = pool.filter { StrengthStore.last($0.id) != nil }, ids = Set(known.map(\.id))
        return Array((known + pool.filter { !ids.contains($0.id) }).prefix(muscle == nil && equipment == "Any" && kind == "Any" ? 40 : 400))
    }
}
