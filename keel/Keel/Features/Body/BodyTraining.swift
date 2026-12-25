import SwiftUI
import SwiftData
import Charts
import HealthKit
import AVFoundation

// MARK: - Training: personal records, muscular load, rucking, recovery time, training calendar and interval workouts

// MARK: Personal records

/// Your best on each exercise: estimated one-rep max, heaviest set, most reps and biggest set, with the day you did it.
struct ExerciseRecord: Identifiable, Equatable {
    let id: String                      // exercise id
    var oneRepMax: Double = 0
    var oneRepMaxOn = Date.distantPast
    var heaviest: Double = 0
    var heaviestReps = 0
    var mostReps = 0
    var bestSetVolume: Double = 0
    var times = 0                       // workouts that included it

    static func all(in sessions: [StrengthSession]) -> [ExerciseRecord] {
        var out: [String: ExerciseRecord] = [:]
        for s in sessions.sorted(by: { $0.start < $1.start }) {
            for e in s.exercises {
                let sets = e.sets.filter { $0.done && !$0.warmup }
                guard !sets.isEmpty else { continue }
                var r = out[e.exerciseId] ?? ExerciseRecord(id: e.exerciseId)
                r.times += 1
                for set in sets {
                    let est: Double = set.weight > 0 ? set.weight * (1 + Double(set.reps) / 30) : Double(set.reps)
                    if est > r.oneRepMax { r.oneRepMax = est; r.oneRepMaxOn = s.start }
                    if set.weight > r.heaviest { r.heaviest = set.weight; r.heaviestReps = set.reps }
                    r.mostReps = max(r.mostReps, set.reps)
                    r.bestSetVolume = max(r.bestSetVolume, set.weight * Double(set.reps))
                }
                out[e.exerciseId] = r
            }
        }
        return out.values.sorted { $0.oneRepMaxOn > $1.oneRepMaxOn }
    }
}

struct PersonalRecordsView: View {
    @State private var records: [ExerciseRecord] = []
    @State private var search = ""

    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView("No records yet", systemImage: "trophy", description: Text("Log a strength workout and your bests show up here."))
            }
            ForEach(shown, id: \.0.id) { r, ex in
                NavigationLink { LazyView(ExerciseHistoryView(exercise: ex)) } label: { row(r, ex) }
            }
        }
        .searchable(text: $search, prompt: "Find an exercise")
        .navigationTitle("Personal records")
        .onAppear { records = ExerciseRecord.all(in: StrengthStore.sessions) }
    }

    private var shown: [(ExerciseRecord, Exercise)] {
        records.compactMap { r -> (ExerciseRecord, Exercise)? in
            guard let ex = ExerciseLibrary.exercise(r.id) else { return nil }
            return search.isEmpty || ex.name.localizedCaseInsensitiveContains(search) ? (r, ex) : nil
        }
    }

    private func row(_ r: ExerciseRecord, _ ex: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(ex.name).font(.headline)
                Spacer()
                Text(r.oneRepMaxOn.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            }
            if r.heaviest > 0 {
                Text("Estimated 1-rep max \(StrengthStore.format(r.oneRepMax.rounded()))").font(.callout).foregroundStyle(BodyStyle.swell)
                Text("Heaviest \(StrengthStore.format(r.heaviest)) × \(r.heaviestReps) · biggest set \(StrengthStore.format(r.bestSetVolume)) · \(r.times) workout\(r.times == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Text("Best set \(ex.amount(r.mostReps))").font(.callout).foregroundStyle(BodyStyle.swell)
                Text("\(r.times) workout\(r.times == 1 ? "" : "s")").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: Rucking and muscular load

/// A walk with weight on your back. Heart rate alone misses what the pack does to your legs and back.
struct Ruck: Codable, Hashable, Identifiable {
    var id = UUID()
    var at: Date
    var minutes: Int
    var packKg: Double
    var km: Double?

    static let key = "body.rucks"
    static var all: [Ruck] { LocalLog.load(key) }
    static func add(_ r: Ruck) { LocalLog.save(Array((all + [r]).suffix(400)), key) }
    static func remove(_ id: UUID) { LocalLog.save(all.filter { $0.id != id }, key) }

    /// In hard-set units, so it adds up with lifting: an hour with 10 kg counts like 4 hard sets.
    var hardSets: Double { Double(minutes) / 60 * packKg / 10 * 4 }
}

@MainActor
enum MuscularLoad {
    struct Week: Identifiable, Equatable { let start: Date; var sets: Double; var id: Date { start } }

    /// Hard sets in a workout, each weighted by how hard it was (RPE 8 counts as 1).
    static func hardSets(_ s: StrengthSession) -> Double {
        s.workingSets.filter { ExerciseLibrary.exercise($0.0.exerciseId)?.isLoad ?? true }.reduce(0.0) { $0 + Double($1.1.rpe ?? 8) / 8 }
    }

    static func weeks(_ count: Int = 8, sessions: [StrengthSession], rucks: [Ruck], now: Date = Date()) -> [Week] {
        let cal = Calendar.current
        guard let this = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<count).reversed().compactMap { back -> Week? in
            guard let start = cal.date(byAdding: .weekOfYear, value: -back, to: this),
                  let end = cal.date(byAdding: .weekOfYear, value: 1, to: start) else { return nil }
            let lifted = sessions.filter { $0.start >= start && $0.start < end }.reduce(0.0) { $0 + hardSets($1) }
            let carried = rucks.filter { $0.at >= start && $0.at < end }.reduce(0.0) { $0 + $1.hardSets }
            return Week(start: start, sets: lifted + carried)
        }
    }

    /// This week against the average of the weeks before it that had any training.
    static func verdict(_ w: [Week]) -> String {
        guard let now = w.last else { return "" }
        let past = w.dropLast().map(\.sets).filter { $0 > 0 }
        guard past.count >= 2 else { return "Log a few weeks of strength work and Keel compares each week with your usual." }
        let usual = past.reduce(0, +) / Double(past.count)
        let r = now.sets / usual
        if r > 1.5 { return "Well above your usual \(Int(usual.rounded())). Give those muscles an easy day." }
        if r > 1.1 { return "Building on your usual \(Int(usual.rounded()))." }
        if r >= 0.7 { return "In line with your usual \(Int(usual.rounded()))." }
        return "Below your usual \(Int(usual.rounded())) so far this week."
    }
}

struct MuscularLoadCard: View {
    @State private var weeks: [MuscularLoad.Week] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Muscular load", systemImage: "dumbbell.fill").font(DS.Font.headline).foregroundStyle(BodyStyle.swell)
                Spacer()
                Text("\(Int((weeks.last?.sets ?? 0).rounded()))").font(.title3.weight(.bold)).monospacedDigit()
            }
            if weeks.contains(where: { $0.sets > 0 }) {
                Chart(weeks) { w in
                    BarMark(x: .value("Week", w.start, unit: .weekOfYear), y: .value("Hard sets", w.sets), width: .ratio(0.6))
                        .foregroundStyle(BodyStyle.swell.opacity(w.id == weeks.last?.id ? 1 : 0.45)).cornerRadius(4)
                }
                .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .frame(height: 120)
            }
            Text(MuscularLoad.verdict(weeks)).font(DS.Font.caption)
            Text("Hard sets a week from lifting, plus walks with a pack.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            NavigationLink { LazyView(RuckView()) } label: { Label("Log a ruck", systemImage: "backpack.fill").font(DS.Font.caption.weight(.semibold)) }
        }
        .bodyCard()
        .onAppear { weeks = MuscularLoad.weeks(sessions: StrengthStore.sessions, rucks: Ruck.all) }
    }
}

struct RuckView: View {
    @State private var rucks: [Ruck] = []
    @State private var minutes = 45
    @State private var pack: Double = 0
    @State private var at = Date()
    private var pounds: Bool { StrengthStore.unit == "lb" }

    var body: some View {
        Form {
            Section {
                KitIntro(icon: "backpack.fill", color: BodyStyle.swell, text: "Walking with a loaded pack works your legs, back and core as well as your heart. Log the weight and the time, and it counts toward your muscular load.")
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section("Log a ruck") {
                DatePicker("When", selection: $at, in: ...Date())
                Stepper("\(minutes) min", value: $minutes, in: 5...600, step: 5)
                Stepper("Pack: \(StrengthStore.format(pack))", value: $pack, in: 0...(pounds ? 150 : 70), step: pounds ? 5 : 2.5)
                Button("Save") {
                    Ruck.add(Ruck(at: at, minutes: minutes, packKg: pounds ? pack * 0.45359237 : pack))
                    rucks = Ruck.all; at = Date(); Haptics.success()
                }
                .disabled(pack <= 0)
            }
            if !rucks.isEmpty {
                Section("Your rucks") {
                    ForEach(recent) { r in
                        LabeledContent(r.at.formatted(date: .abbreviated, time: .shortened)) {
                            Text("\(r.minutes) min · \(StrengthStore.format(pounds ? (r.packKg / 0.45359237).rounded() : r.packKg))").monospacedDigit()
                        }
                    }
                    .onDelete { idx in
                        let ids = idx.map { recent[$0].id }
                        ids.forEach(Ruck.remove)
                        rucks = Ruck.all
                    }
                }
            }
        }
        .navigationTitle("Rucking")
        .onAppear { rucks = Ruck.all; if pack == 0 { pack = pounds ? 20 : 10 } }
    }

    private var recent: [Ruck] { rucks.sorted { $0.at > $1.at } }
}

// MARK: Recovery time

/// About how long until your last hard sessions have worn off: harder sessions take longer, and a low Tide slows it down.
@MainActor
enum RecoveryTime {
    /// Hours a session of this strain (0–100) takes: about 12 h for an easy one, a day for a solid one, up to 3 days for a race.
    static func hours(strain: Int, tide: Int?) -> Double {
        let load = -180 * log(1 - Double(min(97, max(0, strain))) / 100)
        let t = tide ?? 50
        let pace = t >= 67 ? 0.85 : t >= 34 ? 1.0 : 1.3
        return min(72, load * 0.15 * pace)
    }

    /// When you'll be ready to go hard again, or nil if you already are.
    static func readyAt(days: [BodyDay], sessions: [StrengthSession], tide: Int?, now: Date = Date()) -> Date? {
        let since = now.addingTimeInterval(-96 * 3600)
        let cardio: [Date] = days.suffix(5).flatMap(\.workouts).filter { $0.start > since }.map { w in
            w.start.addingTimeInterval(Double(w.minutes) * 60 + hours(strain: w.swell, tide: tide) * 3600)
        }
        let lifting: [Date] = sessions.filter { $0.start > since }.map { s in
            (s.end ?? s.start).addingTimeInterval(hours(strain: StrengthStore.strain(s), tide: tide) * 3600)
        }
        guard let last = (cardio + lifting).max(), last > now.addingTimeInterval(1800) else { return nil }
        return last
    }
}

struct RecoveryTimeCard: View {
    let days: [BodyDay]
    let tide: Int?
    var body: some View {
        let ready = RecoveryTime.readyAt(days: days, sessions: StrengthStore.sessions, tide: tide)
        VStack(alignment: .leading, spacing: 6) {
            Label("Recovery time", systemImage: "clock.arrow.circlepath").font(DS.Font.headline).foregroundStyle(BodyStyle.tide)
            if let ready {
                Text("\(max(1, Int((ready.timeIntervalSinceNow / 3600).rounded()))) h").font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                Text("Ready for another hard session around \(ready.formatted(.dateTime.weekday(.wide).hour())). Easy movement is fine before then.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Text("Ready").font(.system(.largeTitle, design: .rounded, weight: .semibold))
                Text("Nothing hard is still wearing off.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Text("An estimate from how hard your last sessions were and today's Tide.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
        }
        .bodyCard()
    }
}

// MARK: Training calendar

/// A month of training: how hard each day was, what you did, and what's planned.
struct TrainingCalendarView: View {
    @State private var month = Date()
    @State private var picked = Calendar.current.startOfDay(for: Date())
    @State private var sessions: [StrengthSession] = []
    @State private var rucks: [Ruck] = []
    @State private var engine = BodyEngine.shared
    @Query(filter: #Predicate<TaskItem> { $0.listName == "Health" && !$0.isDone }) private var planned: [TaskItem]

    var body: some View {
        let cal = Calendar.current
        let byDay = Dictionary(engine.days.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { _, b in b })
        List {
            Section {
                HStack {
                    Button("Earlier month", systemImage: "chevron.left") { move(-1) }
                    Spacer()
                    Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
                    Spacer()
                    Button("Later month", systemImage: "chevron.right") { move(1) }
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(Array(weekdays.enumerated()), id: \.offset) { _, s in Text(s).font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                        if let d { cell(d, day: byDay[d]) } else { Color.clear.frame(height: 44) }
                    }
                }
                Text("Darker days had more Swell. A dot means a workout, a ring means one is planned.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            }
            Section(picked.formatted(date: .complete, time: .omitted)) { details(byDay[picked]) }
        }
        .navigationTitle("Training calendar")
        .onAppear { sessions = StrengthStore.sessions; rucks = Ruck.all }
    }

    private var weekdays: [String] {
        let cal = Calendar.current, s = cal.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { s[($0 + cal.firstWeekday - 1) % 7] }
    }

    /// The month's days, with blanks so the first lands under its weekday.
    private var cells: [Date?] { Self.cells(for: month) }
    static func cells(for month: Date, calendar cal: Calendar = .current) -> [Date?] {
        guard let span = cal.dateInterval(of: .month, for: month), let n = cal.range(of: .day, in: .month, for: month)?.count else { return [] }
        let lead = (cal.component(.weekday, from: span.start) - cal.firstWeekday + 7) % 7
        let days: [Date?] = (0..<n).map { cal.date(byAdding: .day, value: $0, to: span.start) }
        return Array(repeating: nil, count: lead) + days
    }

    private func move(_ n: Int) {
        guard let m = Calendar.current.date(byAdding: .month, value: n, to: month) else { return }
        month = m; Haptics.tap()
    }

    private func lifts(_ d: Date) -> [StrengthSession] { sessions.filter { Calendar.current.isDate($0.start, inSameDayAs: d) } }
    private func plans(_ d: Date) -> [TaskItem] {
        planned.filter { t in t.dueDate.map { Calendar.current.isDate($0, inSameDayAs: d) } ?? false }
    }

    private func cell(_ d: Date, day: BodyDay?) -> some View {
        let trained = !(day?.workouts.isEmpty ?? true) || !lifts(d).isEmpty || rucks.contains { Calendar.current.isDate($0.at, inSameDayAs: d) }
        let isPlanned = !plans(d).isEmpty
        let swell = Double(day?.swell ?? 0) / 100
        return Button { picked = d; Haptics.tap() } label: {
            VStack(spacing: 3) {
                Text("\(Calendar.current.component(.day, from: d))").font(.callout).monospacedDigit().foregroundStyle(DS.Palette.ink)
                Circle().fill(trained ? BodyStyle.swell : .clear).frame(width: 6, height: 6)
                    .overlay { if isPlanned && !trained { Circle().strokeBorder(BodyStyle.swell, lineWidth: 1.5) } }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(BodyStyle.swell.opacity(swell * 0.45), in: .rect(cornerRadius: 8, style: .continuous))
            .overlay { if d == picked { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.Palette.ink, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(date: .long, time: .omitted) + (trained ? ", trained" : "") + (isPlanned ? ", workout planned" : ""))
    }

    @ViewBuilder private func details(_ day: BodyDay?) -> some View {
        let lifted = lifts(picked), walked = rucks.filter { Calendar.current.isDate($0.at, inSameDayAs: picked) }, next = plans(picked)
        if let day, day.swell > 0 { LabeledContent("Swell", value: "\(day.swell)") }
        ForEach(day?.workouts ?? []) { w in
            LabeledContent { Text("Swell \(w.swell)").monospacedDigit() } label: {
                Text(w.name)
                Text("\(w.start.formatted(date: .omitted, time: .shortened)) · \(w.minutes) min")
            }
        }
        ForEach(lifted) { s in
            NavigationLink { LazyView(StrengthSessionView(session: s)) } label: {
                LabeledContent { Text("Strain \(StrengthStore.strain(s))").monospacedDigit() } label: {
                    Text(s.name)
                    Text("\(s.minutes) min · \(s.setCount) sets")
                }
            }
        }
        ForEach(walked) { r in LabeledContent("Ruck", value: "\(r.minutes) min") }
        ForEach(next) { t in Label(t.title, systemImage: "calendar").foregroundStyle(DS.Palette.inkSoft) }
        if (day?.workouts.isEmpty ?? true) && lifted.isEmpty && walked.isEmpty && next.isEmpty {
            Text("Nothing recorded.").foregroundStyle(DS.Palette.inkSoft)
        }
    }
}

// MARK: One strength workout, with your notes

struct StrengthSessionView: View {
    @State var session: StrengthSession
    @State private var note = ""

    var body: some View {
        List {
            Section {
                LabeledContent("When", value: session.start.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Time", value: "\(session.minutes) min")
                LabeledContent("Volume", value: StrengthStore.format(session.volume))
                LabeledContent("Muscular strain", value: "\(StrengthStore.strain(session)) / 100")
            }
            WorkoutReflection(feeling: Binding(get: { session.feeling }, set: { session.feeling = $0; save() }), note: $note)
            ForEach(session.exercises) { e in
                Section(ExerciseLibrary.exercise(e.exerciseId)?.name ?? "Exercise") {
                    ForEach(e.sets.filter(\.done)) { s in
                        HStack {
                            Text(s.weight > 0 ? "\(StrengthStore.format(s.weight)) × \(s.reps)" : (ExerciseLibrary.exercise(e.exerciseId)?.amount(s.reps) ?? "\(s.reps)")).monospacedDigit()
                            Spacer()
                            if s.warmup { Text("Warm-up").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                            if let r = s.rpe { Text("RPE \(r)").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                        }
                    }
                    if !e.note.isEmpty { Text(e.note).font(.callout).foregroundStyle(DS.Palette.inkSoft) }
                }
            }
        }
        .navigationTitle(session.name)
        .onAppear { note = session.note ?? "" }
        .onDisappear { if note != (session.note ?? "") { session.note = note.isEmpty ? nil : note; save() } }
    }

    private func save() {
        var all = StrengthStore.sessions
        guard let i = all.firstIndex(where: { $0.id == session.id }) else { return }
        all[i] = session
        StrengthStore.sessions = all
    }
}

/// How a workout felt, and anything worth remembering next time.
struct WorkoutReflection: View {
    @Binding var feeling: Int?
    @Binding var note: String
    private let faces = ["😞", "😕", "😐", "🙂", "😄"]
    private let words = ["Awful", "Rough", "Okay", "Good", "Great"]
    var body: some View {
        Section("How it went") {
            HStack {
                ForEach(1...5, id: \.self) { n in
                    Button { feeling = feeling == n ? nil : n; Haptics.tap() } label: {
                        Text(faces[n - 1]).font(.title2).padding(6)
                            .background(feeling == n ? BodyStyle.swell.opacity(0.25) : .clear, in: Circle())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(words[n - 1])
                    .accessibilityAddTraits(feeling == n ? .isSelected : [])
                }
            }
            TextField("Notes for next time", text: $note, axis: .vertical).lineLimit(1...6)
        }
    }
}

// MARK: Interval workouts

struct IntervalPlan: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var about = ""
    var warmup = 300                    // seconds
    var work = 30
    var rest = 30
    var rounds = 8
    var cooldown = 180

    struct Phase: Equatable { enum Kind: String { case warmup = "Warm up", work = "Work", rest = "Recover", cooldown = "Cool down" }
        let kind: Kind; let round: Int; let start: Int; let seconds: Int; var end: Int { start + seconds } }

    /// Warm-up, then work and rest in turn (no rest after the last round), then the cool-down.
    var phases: [Phase] {
        var out: [Phase] = [], t = 0
        func add(_ k: Phase.Kind, _ round: Int, _ s: Int) { guard s > 0 else { return }; out.append(Phase(kind: k, round: round, start: t, seconds: s)); t += s }
        add(.warmup, 0, warmup)
        for r in 1...max(1, rounds) {
            add(.work, r, work)
            if r < rounds { add(.rest, r, rest) }
        }
        add(.cooldown, 0, cooldown)
        return out
    }
    var total: Int { phases.last?.end ?? 0 }
    func phase(at second: Int) -> Phase? { phases.first(where: { second >= $0.start && second < $0.end }) }

    static let builtIn: [IntervalPlan] = [
        .init(id: "zone2", name: "Zone 2 steady", about: "Easy enough to hold a conversation.", warmup: 300, work: 2400, rest: 0, rounds: 1, cooldown: 300),
        .init(id: "4x4", name: "4 × 4 minutes", about: "Hard, but you could finish the last one.", warmup: 600, work: 240, rest: 180, rounds: 4, cooldown: 300),
        .init(id: "30-30", name: "30 / 30", about: "Fast for 30 seconds, easy for 30.", warmup: 600, work: 30, rest: 30, rounds: 12, cooldown: 300),
        .init(id: "10x1", name: "10 × 1 minute", about: "A hard minute, then an easy one.", warmup: 300, work: 60, rest: 60, rounds: 10, cooldown: 300),
        .init(id: "tabata", name: "Tabata", about: "20 seconds all out, 10 seconds off.", warmup: 300, work: 20, rest: 10, rounds: 8, cooldown: 180),
        .init(id: "sprints", name: "Hill sprints", about: "Short and steep. Walk down to recover.", warmup: 600, work: 12, rest: 90, rounds: 8, cooldown: 300),
        .init(id: "tempo", name: "Tempo", about: "Comfortably hard, two blocks.", warmup: 600, work: 600, rest: 120, rounds: 2, cooldown: 300),
        .init(id: "walkrun", name: "Walk and run", about: "A gentle way into running.", warmup: 300, work: 60, rest: 90, rounds: 8, cooldown: 300),
    ]
    static let key = "body.intervals"
    static var mine: [IntervalPlan] { get { LocalLog.load(key) } set { LocalLog.save(newValue, key) } }
}

struct IntervalsView: View {
    @State private var mine: [IntervalPlan] = []
    @State private var running: IntervalPlan?
    @State private var editing: IntervalPlan?

    var body: some View {
        List {
            Section {
                KitIntro(icon: "figure.run", color: BodyStyle.swell, text: "Cardio workouts with the timing done for you. Keel says and taps each change, so you can keep your eyes up.")
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section("Ready to go") { ForEach(IntervalPlan.builtIn) { p in row(p) } }
            Section("Yours") {
                ForEach(mine) { p in
                    row(p).swipeActions(edge: .leading) { Button("Edit") { editing = p }.tint(.blue) }
                }
                .onDelete { mine.remove(atOffsets: $0); IntervalPlan.mine = mine }
                Button("Make your own", systemImage: "plus") { editing = IntervalPlan(name: "My intervals") }
            }
        }
        .navigationTitle("Intervals")
        .onAppear { mine = IntervalPlan.mine }
        .fullScreenCover(item: $running) { p in IntervalRunView(plan: p) }
        .sheet(item: $editing) { p in
            IntervalEditor(plan: p) { saved in
                if let i = mine.firstIndex(where: { $0.id == saved.id }) { mine[i] = saved } else { mine.append(saved) }
                IntervalPlan.mine = mine
            }
        }
    }

    private func row(_ p: IntervalPlan) -> some View {
        Button { running = p } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).foregroundStyle(DS.Palette.ink)
                    if !p.about.isEmpty { Text(p.about).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
                Spacer()
                Text(Kit.minutes(p.total / 60)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(BodyStyle.swell)
            }
        }
    }
}

struct IntervalEditor: View {
    @State var plan: IntervalPlan
    var save: (IntervalPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $plan.name)
                Section {
                    stepper("Warm up", $plan.warmup, 0...1800, 60)
                    stepper("Work", $plan.work, 5...3600, plan.work < 60 ? 5 : 30)
                    stepper("Recover", $plan.rest, 0...900, plan.rest < 60 ? 5 : 15)
                    Stepper("Rounds: \(plan.rounds)", value: $plan.rounds, in: 1...40)
                    stepper("Cool down", $plan.cooldown, 0...1800, 60)
                } footer: { Text("\(Kit.clock(plan.total)) in all") }
            }
            .navigationTitle("Your intervals").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(plan); dismiss() }.disabled(plan.name.isEmpty) }
            }
        }
    }
    private func stepper(_ t: String, _ v: Binding<Int>, _ r: ClosedRange<Int>, _ step: Int) -> some View {
        Stepper("\(t): \(Kit.clock(v.wrappedValue))", value: v, in: r, step: step)
    }
}

/// Your music comes back up once the voice has finished.
final class VoiceHush: NSObject, AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in if !s.isSpeaking { VoiceHush.release() } }
    }
    @MainActor static func release() {
        let session = AVAudioSession.sharedInstance()
        if FocusSound.shared.playing == .off { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        else { try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers]) }       // Keel's own sound carries on
    }
}

struct IntervalRunView: View {
    let plan: IntervalPlan
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var began = Date()
    @State private var resumed: Date? = Date()       // nil while paused
    @State private var before = 0.0                  // seconds done before the last resume
    @State private var said = -1
    @State private var finished = false
    @State private var saved = false
    @State private var synth = AVSpeechSynthesizer()
    @State private var hush = VoiceHush()
    @State private var ended: Date?
    @AppStorage("body.intervals.voice") private var voice = true

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 0.5)) { tl in
                let s = Int(elapsed(tl.date))
                content(s).onChange(of: s) { _, now in tick(now) }
            }
            .padding()
            .navigationTitle(plan.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(finished ? "Done" : "End") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(voice ? "Turn voice off" : "Turn voice on", systemImage: voice ? "speaker.wave.2.fill" : "speaker.slash.fill") { voice.toggle() }
                }
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; synth.delegate = hush; tick(0) }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; Kit.cancel(alertIds); synth.stopSpeaking(at: .immediate); VoiceHush.release() }
        .onChange(of: scene) { _, p in
            // Off screen, notifications call the changes instead.
            if p == .background { scheduleAlerts() } else if p == .active { Kit.cancel(alertIds) }
        }
    }

    @ViewBuilder private func content(_ s: Int) -> some View {
        if finished {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(DS.Palette.calm)
                Text("Done").font(.largeTitle.weight(.semibold))
                Text(Kit.clock(plan.total)).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
                if BodyHealth.available {
                    Button(saved ? "Saved to Apple Health" : "Save to Apple Health", systemImage: saved ? "checkmark" : "heart.fill") {
                        saved = true
                        StrengthHealth.saveWorkout(plan.work >= 600 ? .mixedCardio : .highIntensityIntervalTraining, start: began, end: ended ?? Date(), kcalPerMinute: 8)
                    }
                    .buttonStyle(.bordered).disabled(saved)
                    Text("Skip this if your Apple Watch recorded it.").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let p = plan.phase(at: s) {
            VStack(spacing: 18) {
                Spacer()
                Text(p.kind.rawValue).font(.title.weight(.semibold)).foregroundStyle(color(p.kind))
                if p.round > 0 { Text("Round \(p.round) of \(plan.rounds)").foregroundStyle(DS.Palette.inkSoft) }
                ZStack {
                    Circle().stroke(color(p.kind).opacity(0.18), lineWidth: 14)
                    Circle().trim(from: 0, to: Double(p.end - s) / Double(p.seconds)).stroke(color(p.kind), style: StrokeStyle(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(Kit.clock(p.end - s)).font(.system(size: 64, weight: .semibold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5)
                }
                .frame(maxWidth: 280).aspectRatio(1, contentMode: .fit)
                Text(next(after: p)).foregroundStyle(DS.Palette.inkSoft)
                Spacer()
                HStack(spacing: 28) {
                    Button(resumed == nil ? "Resume" : "Pause", systemImage: resumed == nil ? "play.fill" : "pause.fill") { togglePause() }
                        .buttonStyle(.borderedProminent).tint(BodyStyle.swell)
                    Button("Skip", systemImage: "forward.fill") { jump(to: p.end) }.buttonStyle(.bordered)
                }
                .controlSize(.large)
                Text("\(Kit.clock(plan.total - s)) left").font(.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func color(_ k: IntervalPlan.Phase.Kind) -> Color { k == .work ? BodyStyle.swell : k == .rest ? BodyStyle.tide : BodyStyle.anchor }
    private func next(after p: IntervalPlan.Phase) -> String {
        guard let n = plan.phase(at: p.end) else { return "Last one" }
        return "Next: \(n.kind.rawValue.lowercased()), \(Kit.clock(n.seconds))"
    }

    private func elapsed(_ now: Date) -> Double { before + (resumed.map { now.timeIntervalSince($0) } ?? 0) }
    private func togglePause() {
        if let r = resumed { before += Date().timeIntervalSince(r); resumed = nil } else { resumed = Date() }
        Haptics.tap()
    }
    private func jump(to s: Int) { before = Double(s); if resumed != nil { resumed = Date() }; tick(s) }

    private func tick(_ s: Int) {
        guard !finished else { return }
        if s >= plan.total {
            // When it finished, not when you came back to look at it.
            let now = Date()
            ended = max(began, now.addingTimeInterval(Double(plan.total) - max(Double(plan.total), elapsed(now))))
            finished = true; resumed = nil; before = Double(plan.total); Haptics.milestone(); say("Done. Nice work.")
            return
        }
        guard let p = plan.phase(at: s), p.start != said else { return }
        said = p.start
        Haptics.start()
        say(p.kind == .work && plan.rounds > 1 ? "Round \(p.round). Go." : p.kind.rawValue)
    }

    private func say(_ t: String) {
        guard voice, scene != .background else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        let u = AVSpeechUtterance(string: t)
        u.voice = MeditationPlayer.voice
        synth.speak(u)
    }

    private var alertIds: [String] { (0..<40).map { "interval.\($0)" } }
    private func scheduleAlerts() {
        guard resumed != nil, !finished else { return }
        let now = Date(), s = elapsed(now)
        for (i, p) in plan.phases.filter({ Double($0.start) > s }).prefix(39).enumerated() {
            Kit.notify("interval.\(i)", title: p.kind.rawValue, body: p.round > 0 ? "Round \(p.round) of \(plan.rounds), \(Kit.clock(p.seconds))" : Kit.clock(p.seconds),
                       at: now.addingTimeInterval(Double(p.start) - s))
        }
        Kit.notify("interval.39", title: "Done", body: "\(plan.name) finished.", at: now.addingTimeInterval(Double(plan.total) - s))
    }
}
