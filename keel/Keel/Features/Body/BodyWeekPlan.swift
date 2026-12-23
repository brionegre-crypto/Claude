import SwiftUI
import Charts
import HealthKit

// MARK: - Weekly plan, sleep consistency, your own journal habits, which device counts, and ECGs

// MARK: Weekly plan

/// A few things to aim for each week. Progress fills in by itself from Apple Health, Strength and your journal.
struct WeekTarget: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case sleepNights, steadyBedtime, activeDays, workoutMinutes, strength, habit, avoid
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sleepNights: "Nights of enough sleep"
            case .steadyBedtime: "Nights in bed on time"
            case .activeDays: "Active days"
            case .workoutMinutes: "Workout minutes"
            case .strength: "Strength workouts"
            case .habit: "Do a habit"
            case .avoid: "Limit a habit"
            }
        }
        var icon: String {
            switch self {
            case .sleepNights: "bed.double.fill"
            case .steadyBedtime: "moon.zzz.fill"
            case .activeDays: "figure.run"
            case .workoutMinutes: "stopwatch.fill"
            case .strength: "dumbbell.fill"
            case .habit: "checkmark.circle.fill"
            case .avoid: "hand.raised.fill"
            }
        }
        var range: ClosedRange<Int> { self == .workoutMinutes ? 15...900 : self == .avoid ? 0...7 : 1...7 }
        var step: Int { self == .workoutMinutes ? 15 : 1 }
        var usual: Int { self == .workoutMinutes ? 150 : self == .strength ? 2 : self == .avoid ? 2 : self == .activeDays ? 4 : 5 }
    }
    var id = UUID()
    var kind: Kind
    var goal: Int
    var habit: String? = nil

    var title: String { habit ?? kind.title }

    static let key = "body.weekplan"
    static var all: [WeekTarget] { get { LocalLog.load(key) } set { LocalLog.save(newValue, key) } }
}

enum WeekPlan {
    struct Progress: Equatable { let done: Int; let goal: Int; let limit: Bool
        /// A limit is met while you're at or under it; anything else once you reach it.
        var met: Bool { limit ? done <= goal : done >= goal }
        var fraction: Double { goal == 0 ? (done == 0 ? 0 : 1) : min(1, Double(done) / Double(goal)) }
    }

    /// The week `weeksAgo` weeks back, by your calendar.
    static func week(_ weeksAgo: Int = 0, now: Date = Date(), calendar cal: Calendar = .current) -> DateInterval {
        let d = cal.date(byAdding: .weekOfYear, value: -weeksAgo, to: now) ?? now
        return cal.dateInterval(of: .weekOfYear, for: d) ?? DateInterval(start: d, duration: 7 * 86_400)
    }

    static func progress(_ t: WeekTarget, in week: DateInterval, days: [BodyDay], strengthStarts: [Date], journal: [String: [String]]) -> Progress {
        let mine = days.filter { $0.day >= week.start && $0.day < week.end }
        let done: Int
        switch t.kind {
        case .sleepNights: done = mine.filter { d in d.hasSleep && d.asleep / 60 >= (d.need ?? 8) * 0.9 }.count
        case .steadyBedtime:
            let usual = SleepConsistency.median(days.suffix(28).compactMap(\.bedtime).map(SleepConsistency.evening))
            done = usual.map { u in mine.compactMap(\.bedtime).filter { abs(SleepConsistency.evening($0) - u) <= 30 }.count } ?? 0
        case .activeDays: done = mine.filter { !$0.workouts.isEmpty || $0.swell >= 40 }.count
        case .workoutMinutes: done = mine.flatMap(\.workouts).reduce(0) { $0 + $1.minutes }
        case .strength:
            // Lifts logged in Keel, or strength workouts from your Watch: whichever counts more, so one isn't counted twice.
            let logged = strengthStarts.filter { $0 >= week.start && $0 < week.end }.count
            let watch = mine.flatMap(\.workouts).filter { $0.name.localizedCaseInsensitiveContains("strength") }.count
            done = max(logged, watch)
        case .habit, .avoid:
            var n = 0, d = week.start
            while d < week.end {
                if let h = t.habit, journal[BodyMath.dayKey(d)]?.contains(h) == true { n += 1 }
                d = Calendar.current.date(byAdding: .day, value: 1, to: d) ?? week.end
            }
            done = n
        }
        return Progress(done: done, goal: t.goal, limit: t.kind == .avoid)
    }
}

struct WeekPlanCard: View {
    let days: [BodyDay]
    @State private var targets: [WeekTarget] = []
    var body: some View {
        NavigationLink { LazyView(WeekPlanView()) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Label("This week's plan", systemImage: "calendar.badge.checkmark").font(DS.Font.headline).foregroundStyle(BodyStyle.tide)
                if targets.isEmpty {
                    Text("Pick a few things to aim for, like five nights of enough sleep. Keel keeps count for you.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                } else {
                    ForEach(targets) { t in WeekTargetRow(target: t, progress: WeekPlanView.progress(t, weeksAgo: 0, days: days)) }
                }
            }
            .bodyCard()
        }
        .buttonStyle(.plain)
        .onAppear { targets = WeekTarget.all }
    }
}

struct WeekTargetRow: View {
    let target: WeekTarget
    let progress: WeekPlan.Progress
    var body: some View {
        let color: Color = progress.limit ? (progress.met ? DS.Palette.calm : .orange) : (progress.met ? DS.Palette.calm : BodyStyle.tide)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(target.title, systemImage: target.kind.icon).font(DS.Font.body).foregroundStyle(DS.Palette.ink)
                Spacer()
                Text(progress.limit ? "\(progress.done), limit \(progress.goal)" : "\(progress.done) of \(progress.goal)")
                    .font(DS.Font.caption).monospacedDigit().foregroundStyle(DS.Palette.inkSoft)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.18))
                    Capsule().fill(color).frame(width: g.size.width * progress.fraction)
                }
            }
            .frame(height: 6).accessibilityHidden(true)
        }
    }
}

struct WeekPlanView: View {
    @State private var engine = BodyEngine.shared
    @State private var targets: [WeekTarget] = []
    @State private var adding = false

    @MainActor static func progress(_ t: WeekTarget, weeksAgo: Int, days: [BodyDay]) -> WeekPlan.Progress {
        WeekPlan.progress(t, in: WeekPlan.week(weeksAgo), days: days, strengthStarts: StrengthStore.sessions.map(\.start), journal: BodyEngine.shared.journal)
    }

    var body: some View {
        List {
            Section {
                ForEach($targets) { $t in
                    VStack(alignment: .leading, spacing: 8) {
                        WeekTargetRow(target: t, progress: Self.progress(t, weeksAgo: 0, days: engine.days))
                        Stepper("Goal: \(t.goal)", value: $t.goal, in: t.kind.range, step: t.kind.step).font(.caption)
                    }
                }
                .onDelete { targets.remove(atOffsets: $0) }
                Button("Add a goal", systemImage: "plus") { adding = true }
            } header: { Text("This week") } footer: {
                Text("Your goals carry over each week. Two or three is plenty.")
            }
            if targets.isEmpty {
                Section("A good start") {
                    Button("Sleep, move and lift", systemImage: "flag.checkered") {
                        targets = [WeekTarget(kind: .sleepNights, goal: 5), WeekTarget(kind: .workoutMinutes, goal: 150), WeekTarget(kind: .strength, goal: 2)]
                        Haptics.success()
                    }
                }
            } else {
                Section("Last week") {
                    ForEach(targets) { t in WeekTargetRow(target: t, progress: Self.progress(t, weeksAgo: 1, days: engine.days)) }
                }
            }
        }
        .navigationTitle("Weekly plan")
        .onAppear { targets = WeekTarget.all }
        .onChange(of: targets) { _, t in WeekTarget.all = t }
        .sheet(isPresented: $adding) { WeekTargetAdder { targets.append($0) } }
    }
}

private struct WeekTargetAdder: View {
    var add: (WeekTarget) -> Void
    @State private var kind = WeekTarget.Kind.sleepNights
    @State private var goal = WeekTarget.Kind.sleepNights.usual
    @State private var habit = JournalTags.shown.first ?? "Meditated"
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker("Goal", selection: $kind) { ForEach(WeekTarget.Kind.allCases) { k in Label(k.title, systemImage: k.icon).tag(k) } }
                    .pickerStyle(.inline).onChange(of: kind) { _, k in goal = k.usual }
                if kind == .habit || kind == .avoid {
                    Picker("Habit", selection: $habit) { ForEach(JournalTags.shown, id: \.self) { Text($0) } }
                }
                Stepper(kind == .avoid ? "At most \(goal) day\(goal == 1 ? "" : "s")" : "\(goal) a week", value: $goal, in: kind.range, step: kind.step)
            }
            .navigationTitle("Add a goal").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add(WeekTarget(kind: kind, goal: goal, habit: kind == .habit || kind == .avoid ? habit : nil)); dismiss() }
                }
            }
        }
    }
}

// MARK: Sleep consistency

/// How steady your bedtime and wake time are: 100 is the same every night, 0 is two hours or more off on average.
enum SleepConsistency {
    struct Result: Equatable { let score: Int; let bedSpread: Int; let wakeSpread: Int; let nights: Int }

    /// Minutes since 6 PM, so 11 PM and 1 AM sit next to each other.
    static func evening(_ d: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return Double(((c.hour ?? 0) * 60 + (c.minute ?? 0) - 18 * 60 + 1440) % 1440)
    }

    static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func result(_ days: [BodyDay], nights: Int = 14) -> Result? {
        let recent = days.suffix(nights).filter { $0.hasSleep && $0.bedtime != nil && $0.wake != nil }
        guard recent.count >= 4 else { return nil }
        func spread(_ v: [Double]) -> Double {
            guard let m = median(v) else { return 0 }
            return v.reduce(0) { $0 + abs($1 - m) } / Double(v.count)
        }
        let bed = spread(recent.compactMap(\.bedtime).map(evening)), wake = spread(recent.compactMap(\.wake).map(evening))
        let score = 100 * (1 - min(1, (bed + wake) / 2 / 120))
        return Result(score: Int(score.rounded()), bedSpread: Int(bed.rounded()), wakeSpread: Int(wake.rounded()), nights: recent.count)
    }
}

struct SleepConsistencyCard: View {
    let days: [BodyDay]
    private struct Night: Identifiable { let day: Date; let from: Double; let to: Double; var id: Date { day } }

    var body: some View {
        let r = SleepConsistency.result(days)
        let nights: [Night] = days.suffix(14).compactMap { d in
            guard let b = d.bedtime, let w = d.wake, d.hasSleep else { return nil }
            let from = SleepConsistency.evening(b)
            return Night(day: d.day, from: from, to: from + w.timeIntervalSince(b) / 60)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Sleep consistency", systemImage: "moon.stars.fill").font(DS.Font.headline).foregroundStyle(BodyStyle.anchor)
                Spacer()
                if let r { Text("\(r.score)%").font(.title3.weight(.bold)).monospacedDigit() }
            }
            if let r {
                Chart(nights) { n in
                    BarMark(x: .value("Night", n.day, unit: .day), yStart: .value("Asleep", n.from), yEnd: .value("Awake", n.to), width: .ratio(0.55))
                        .foregroundStyle(BodyStyle.anchor).cornerRadius(4)
                }
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartYAxis { AxisMarks(values: .stride(by: 180)) { v in AxisGridLine(); AxisValueLabel { Text(Self.clock(v.as(Double.self) ?? 0)) } } }
                .frame(height: 140)
                Text("Over \(r.nights) nights, you fell asleep within \(r.bedSpread) min of your usual time and woke within \(r.wakeSpread) min, on average.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                Text("Shows after four nights with your Apple Watch.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .bodyCard()
    }

    static func clock(_ minutesAfterSix: Double) -> String {
        let m = (Int(minutesAfterSix) + 18 * 60) % 1440
        let d = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        return d.formatted(.dateTime.hour())
    }
}

// MARK: Your own journal habits

enum JournalTags {
    static let customKey = "body.journal.custom", hiddenKey = "body.journal.hidden"
    static var custom: [String] {
        get { UserDefaults.standard.stringArray(forKey: customKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: customKey) }
    }
    static var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: hiddenKey) }
    }
    /// Yours first, then Keel's, without the ones you turned off.
    static var shown: [String] {
        let off = hidden
        return (custom + BodyEngine.builtInJournalTags).filter { !off.contains($0) }
    }
    /// Adds one, unless it's blank or already there. Returns false if nothing was added.
    @discardableResult static func add(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if let known = (custom + BodyEngine.builtInJournalTags).first(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
            guard hidden.contains(known) else { return false }
            hidden.remove(known); return true
        }
        custom.insert(String(t.prefix(40)), at: 0)
        return true
    }
}

struct JournalTagsView: View {
    @State private var new = ""
    @State private var custom: [String] = []
    @State private var hidden: Set<String> = []
    var body: some View {
        List {
            Section("Your habits") {
                HStack {
                    TextField("Something you want to track", text: $new).onSubmit(add)
                    Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(custom, id: \.self) { Text($0) }
                    .onDelete { custom.remove(atOffsets: $0); JournalTags.custom = custom }
            }
            Section {
                ForEach(BodyEngine.builtInJournalTags, id: \.self) { tag in
                    Toggle(tag, isOn: Binding(get: { !hidden.contains(tag) }, set: { on in
                        if on { hidden.remove(tag) } else { hidden.insert(tag) }
                        JournalTags.hidden = hidden
                    }))
                }
            } header: { Text("Keel's list") } footer: { Text("Turning one off hides it. Days you already logged stay.") }
        }
        .navigationTitle("Journal habits")
        .onAppear { custom = JournalTags.custom; hidden = JournalTags.hidden }
    }
    private func add() {
        guard JournalTags.add(new) else { return }
        new = ""; custom = JournalTags.custom; hidden = JournalTags.hidden; Haptics.success()
    }
}

// MARK: Which device counts

extension BodyRaw {
    /// Two devices worn at once (say a Watch and a ring) both write to Health. On any day the preferred one recorded
    /// something, only its samples count; on other days everything does, so nothing goes missing.
    func preferring(_ name: String?) -> BodyRaw {
        guard let name, !name.isEmpty else { return self }
        let cal = Calendar.current
        func only(_ q: [Q]) -> [Q] {
            let has = Set(q.filter { $0.source == name }.map { cal.startOfDay(for: $0.start) })
            return has.isEmpty ? q : q.filter { $0.source == name || !has.contains(cal.startOfDay(for: $0.start)) }
        }
        var r = self
        r.hr = only(hr); r.hrv = only(hrv); r.rhr = only(rhr); r.resp = only(resp); r.spo2 = only(spo2); r.temp = only(temp); r.vo2 = only(vo2)
        let nights = Set(sleep.filter { $0.name == name }.map { BodyMath.sleepDay(forEnd: $0.end) })
        if !nights.isEmpty { r.sleep = sleep.filter { $0.name == name || !nights.contains(BodyMath.sleepDay(forEnd: $0.end)) } }
        let mine = workouts.filter { $0.source == name }
        r.workouts = workouts.filter { w in w.source == name || !mine.contains { $0.start < w.end && w.start < $0.end } }
        return r
    }
}

struct BodySourceView: View {
    @AppStorage(BodyPrefs.sourceKey) private var source = ""
    @State private var names: [String] = []
    @State private var loaded = false
    var body: some View {
        List {
            Section {
                Picker("Use first", selection: $source) {
                    Text("Automatic").tag("")
                    ForEach(choices, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("Which device counts") } footer: {
                Text(names.isEmpty && loaded ? "No devices have saved heart rate or sleep to Apple Health yet."
                     : "If you wear more than one, pick the one you trust most. On days it recorded something, Keel uses it alone for your scores. Other days use whatever you wore.")
            }
        }
        .navigationTitle("Your devices")
        .task { names = await Self.sources(); loaded = true }
        .onChange(of: source) { Task { await BodyEngine.shared.reread() } }
    }
    private var choices: [String] { source.isEmpty || names.contains(source) ? names : [source] + names }

    static func sources() async -> [String] {
        guard BodyHealth.available else { return [] }
        var all = Set<String>()
        let types: [HKSampleType] = [HKQuantityType(.heartRate), HKCategoryType(.sleepAnalysis)]
        for t in types {
            let found: Set<String> = await withCheckedContinuation { cont in
                BodyHealth.store.execute(HKSourceQuery(sampleType: t, samplePredicate: nil) { _, s, _ in cont.resume(returning: Set((s ?? []).map(\.name))) })
            }
            all.formUnion(found)
        }
        return all.sorted()
    }
}

// MARK: ECGs

/// The ECGs you've taken on Apple Watch, with Apple's own reading of each. Keel shows them and never interprets them.
struct ECGView: View {
    @State private var ecgs: [HKElectrocardiogram] = []
    @State private var loaded = false
    @AppStorage("health.metrics.asked.ecg") private var asked = false

    var body: some View {
        List {
            if !BodyHealth.available {
                Text("ECGs show on your iPhone, where Apple Health keeps them.").foregroundStyle(DS.Palette.inkSoft)
            } else if !asked {
                Section {
                    Button("Show my ECGs", systemImage: "waveform.path.ecg") { Task { await allow() } }
                } footer: { Text("Keel asks Apple Health to read your ECGs. They stay on this iPhone.") }
            } else if ecgs.isEmpty && loaded {
                ContentUnavailableView("No ECGs", systemImage: "waveform.path.ecg", description: Text("Take one with the ECG app on your Apple Watch. If you have some already, check that Keel can read them in Settings → Health → Data Access."))
            }
            ForEach(ecgs, id: \.uuid) { e in
                NavigationLink { LazyView(ECGDetailView(ecg: e)) } label: {
                    LabeledContent {
                        if let b = Self.bpm(e) { Text("\(b) bpm").monospacedDigit() }
                    } label: {
                        Text(Self.name(e.classification))
                        Text(e.startDate.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            if !ecgs.isEmpty {
                Text("The result is Apple Watch's, not Keel's. An ECG can't detect a heart attack. If you feel unwell, get medical help.").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .navigationTitle("ECG")
        .task { if asked { await load() } }
    }

    private func allow() async {
        try? await BodyHealth.store.requestAuthorization(toShare: [], read: [HKObjectType.electrocardiogramType()])
        asked = true
        await load()
    }

    private func load() async {
        ecgs = await withCheckedContinuation { cont in
            BodyHealth.store.execute(HKSampleQuery(sampleType: HKObjectType.electrocardiogramType(), predicate: nil, limit: 200,
                                                   sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, s, _ in
                cont.resume(returning: (s as? [HKElectrocardiogram]) ?? [])
            })
        }
        loaded = true
    }

    static func bpm(_ e: HKElectrocardiogram) -> Int? {
        e.averageHeartRate.map { Int($0.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded()) }
    }

    static func name(_ c: HKElectrocardiogram.Classification) -> String {
        switch c {
        case .sinusRhythm: "Sinus rhythm"
        case .atrialFibrillation: "Atrial fibrillation"
        case .inconclusiveLowHeartRate: "Inconclusive: low heart rate"
        case .inconclusiveHighHeartRate: "Inconclusive: high heart rate"
        case .inconclusivePoorReading: "Poor recording"
        case .inconclusiveOther: "Inconclusive"
        default: "Not classified"
        }
    }
}

private final class VoltageBox: @unchecked Sendable { var values: [Double] = [] }

struct ECGDetailView: View {
    let ecg: HKElectrocardiogram
    @State private var volts: [Double] = []        // millivolts

    var body: some View {
        List {
            Section {
                LabeledContent("Result", value: ECGView.name(ecg.classification))
                if let b = ECGView.bpm(ecg) { LabeledContent("Average heart rate", value: "\(b) bpm") }
                LabeledContent("Taken", value: ecg.startDate.formatted(date: .long, time: .shortened))
            }
            Section("Recording") {
                if volts.isEmpty { ProgressView().frame(maxWidth: .infinity, minHeight: 160) } else {
                    ScrollView(.horizontal) { trace.frame(width: 90 * seconds, height: 180) }
                        .accessibilityLabel("ECG trace, \(Int(seconds)) seconds")
                }
            }
        }
        .navigationTitle("ECG")
        .task { volts = await Self.read(ecg) }
    }

    private var seconds: Double { max(1, ecg.endDate.timeIntervalSince(ecg.startDate)) }

    private var trace: some View {
        Canvas { ctx, size in
            var grid = Path()
            for x in stride(from: 0.0, through: size.width, by: 18) { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: 0.0, through: size.height, by: 18) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
            ctx.stroke(grid, with: .color(.red.opacity(0.12)), lineWidth: 0.5)
            var p = Path()
            let dx = size.width / Double(max(1, volts.count - 1)), mid = size.height * 0.6
            for (i, v) in volts.enumerated() {
                let pt = CGPoint(x: Double(i) * dx, y: mid - v * 60)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(.red), lineWidth: 1.4)
        }
    }

    /// The recording, thinned to every 4th point: 128 a second is plenty on screen.
    static func read(_ ecg: HKElectrocardiogram) async -> [Double] {
        await withCheckedContinuation { cont in
            let box = VoltageBox()
            let q = HKElectrocardiogramQuery(ecg) { _, result in
                switch result {
                case .measurement(let m):
                    if let v = m.quantity(for: .appleWatchSimilarToLeadI) { box.values.append(v.doubleValue(for: .voltUnit(with: .milli))) }
                case .done, .error:
                    cont.resume(returning: box.values.enumerated().filter { $0.offset % 4 == 0 }.map(\.element))
                @unknown default: break
                }
            }
            BodyHealth.store.execute(q)
        }
    }
}
