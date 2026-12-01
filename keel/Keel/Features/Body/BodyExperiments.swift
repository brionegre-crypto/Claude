import SwiftUI
import UserNotifications

// MARK: - Body Experiments
//
// Real self-trials, not correlations: you pick a question ("Does caffeine after 2 PM hurt my sleep?"), Keel assigns
// "do it" and "skip it" days at random and in balance, tells you each morning which day it is, asks each evening
// whether you stuck to it, and measures the result itself from Apple Health the next morning. At the end it runs
// a permutation test (the same idea scientists use when they can't assume a bell curve) and tells you, in plain
// words, whether the difference is likely real and how big it is.

struct BodyExperiment: Codable, Identifiable, Equatable {
    var id = UUID()
    var question: String
    var doIt: String                 // what you do on "A" days ("Caffeine after 2 PM is fine")
    var skipIt: String               // what you do on "B" days ("No caffeine after 2 PM")
    var outcome: Outcome
    var start: Date
    var days: Int
    var plan: [Bool]                 // true = A day, one per day, shuffled and balanced
    var kept: [String: Bool] = [:]   // "yyyy-MM-dd" → you stuck to the day's plan
    var ended = false

    enum Outcome: String, Codable, CaseIterable, Identifiable {
        case tide, sleepScore, sleepHours, deepSleep, hrv, restingHR
        var id: String { rawValue }
        var title: String {
            switch self {
            case .tide: "Next-morning Tide (recovery)"; case .sleepScore: "Sleep score (Anchor)"; case .sleepHours: "Hours asleep"
            case .deepSleep: "Deep sleep (minutes)"; case .hrv: "Overnight HRV"; case .restingHR: "Resting heart rate"
            }
        }
        var short: String {
            switch self { case .tide: "Tide"; case .sleepScore: "Anchor"; case .sleepHours: "sleep"; case .deepSleep: "deep sleep"; case .hrv: "HRV"; case .restingHR: "resting heart rate" }
        }
        var unit: String { switch self { case .sleepHours: "h"; case .deepSleep: "min"; case .hrv: "ms"; case .restingHR: "bpm"; default: "" } }
        /// For resting heart rate, lower is better.
        var higherIsBetter: Bool { self != .restingHR }
        func value(_ d: BodyDay) -> Double? {
            switch self {
            case .tide: d.tide.map(Double.init)
            case .sleepScore: d.anchor.map(Double.init)
            case .sleepHours: d.hasSleep ? d.asleep / 60 : nil
            case .deepSleep: d.hasSleep ? d.deep : nil
            case .hrv: d.hrv
            case .restingHR: d.rhr
            }
        }
    }

    static func key(_ d: Date) -> String { ISO8601DateFormatter.dateOnly.string(from: d) }
    func date(_ i: Int) -> Date { Calendar.current.date(byAdding: .day, value: i, to: Calendar.current.startOfDay(for: start)) ?? start }
    var dayIndex: Int { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: start), to: Calendar.current.startOfDay(for: Date())).day ?? 0 }
    var isRunning: Bool { !ended && dayIndex < days }
    var todayIsA: Bool? { (0..<plan.count).contains(dayIndex) ? plan[dayIndex] : nil }

    /// Each day's outcome is read the morning after (Apple Health files sleep under the day you wake up).
    func samples(_ bodyDays: [BodyDay]) -> (a: [Double], b: [Double]) {
        let cal = Calendar.current
        var a: [Double] = [], b: [Double] = []
        for i in 0..<min(days, max(0, dayIndex)) where kept[Self.key(date(i))] != false {
            guard let next = cal.date(byAdding: .day, value: 1, to: date(i)),
                  let d = bodyDays.first(where: { cal.isDate($0.day, inSameDayAs: next) }), let v = outcome.value(d) else { continue }
            if plan[i] { a.append(v) } else { b.append(v) }
        }
        return (a, b)
    }
}

/// The verdict: the difference, and how likely it is to be chance (two-sided permutation test).
struct ExperimentResult {
    let meanA: Double, meanB: Double, n: (Int, Int), p: Double
    var diff: Double { meanA - meanB }
    var enough: Bool { n.0 >= 4 && n.1 >= 4 }
    var confidence: Int { Int(((1 - p) * 100).rounded()) }

    static func analyse(_ a: [Double], _ b: [Double]) -> ExperimentResult? {
        guard !a.isEmpty, !b.isEmpty else { return nil }
        let mA = a.reduce(0, +) / Double(a.count), mB = b.reduce(0, +) / Double(b.count)
        let observed = abs(mA - mB)
        let pooled = a + b
        var rng = SystemRandomNumberGenerator()
        var extreme = 0
        let runs = 4000
        for _ in 0..<runs {
            let s = pooled.shuffled(using: &rng)
            let x = s.prefix(a.count), y = s.dropFirst(a.count)
            if abs(x.reduce(0, +) / Double(x.count) - y.reduce(0, +) / Double(y.count)) >= observed - 1e-9 { extreme += 1 }
        }
        return ExperimentResult(meanA: mA, meanB: mB, n: (a.count, b.count), p: Double(extreme + 1) / Double(runs + 1))
    }
}

@MainActor @Observable
final class BodyExperiments {
    static let shared = BodyExperiments()
    private static let key = "body.experiments.v1"
    private(set) var all: [BodyExperiment] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let x = try? JSONDecoder().decode([BodyExperiment].self, from: d) { all = x }
    }
    private func save() { if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: Self.key) } }

    /// Ready-made questions people actually wonder about.
    static let ideas: [(q: String, a: String, b: String, o: BodyExperiment.Outcome)] = [
        ("Does caffeine after 2 PM hurt my sleep?", "Caffeine after 2 PM is fine", "No caffeine after 2 PM", .sleepScore),
        ("Do late dinners lower my recovery?", "Eat dinner after 8 PM", "Finish eating by 7 PM", .tide),
        ("Does alcohol lower my HRV?", "A drink or two is fine", "No alcohol", .hrv),
        ("Do screens in bed cost me sleep?", "Phone in bed is fine", "No screens in the last hour", .sleepHours),
        ("Does an evening walk help me sleep deeper?", "20-minute walk after dinner", "No evening walk", .deepSleep),
        ("Does magnesium help my sleep?", "Take magnesium at night", "No magnesium", .sleepScore),
        ("Does a hard evening workout hurt my recovery?", "Train after 6 PM", "Train before 6 PM or rest", .tide),
        ("Does a cold shower lower my resting heart rate?", "Cold shower", "Normal shower", .restingHR),
    ]

    @discardableResult
    func start(question: String, doIt: String, skipIt: String, outcome: BodyExperiment.Outcome, days: Int) -> BodyExperiment {
        // Balanced and shuffled: half the days each way, in an order you can't predict (so habits don't line up with it).
        let half = days / 2
        let plan = (Array(repeating: true, count: half) + Array(repeating: false, count: days - half)).shuffled()
        let e = BodyExperiment(question: question, doIt: doIt, skipIt: skipIt, outcome: outcome, start: Date(), days: days, plan: plan)
        all.insert(e, at: 0)
        save()
        scheduleMornings(e)
        return e
    }

    func setKept(_ e: BodyExperiment, _ kept: Bool, on day: Date = Date()) {
        guard let i = all.firstIndex(where: { $0.id == e.id }) else { return }
        all[i].kept[BodyExperiment.key(day)] = kept
        save()
    }

    func stop(_ e: BodyExperiment) {
        guard let i = all.firstIndex(where: { $0.id == e.id }) else { return }
        all[i].ended = true
        save()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: (0..<e.days).map { "exp.\(e.id).\($0)" })
    }

    func delete(_ e: BodyExperiment) { stop(e); all.removeAll { $0.id == e.id }; save() }

    /// A note each morning at 8: which kind of day it is.
    private func scheduleMornings(_ e: BodyExperiment) {
        let center = UNUserNotificationCenter.current()
        for i in 0..<e.days {
            var comps = Calendar.current.dateComponents([.year, .month, .day], from: e.date(i))
            comps.hour = 8; comps.minute = 0
            let c = UNMutableNotificationContent()
            c.title = "Experiment day \(i + 1) of \(e.days)"
            c.body = "Today: " + (e.plan[i] ? e.doIt : e.skipIt) + "."
            center.add(UNNotificationRequest(identifier: "exp.\(e.id).\(i)", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
    }
}

// MARK: - Screens

/// Body → Today card: today's assignment and the check-in, or an invitation to start one.
struct BodyExperimentsCard: View {
    @State private var store = BodyExperiments.shared
    @State private var opening = false

    /// A habit from your Body journal that shows up often enough (4+ of the last 14 days) to be worth testing.
    private var suggestion: (tag: String, days: Int, idea: (q: String, a: String, b: String, o: BodyExperiment.Outcome))? {
        let map: [String: Int] = ["Caffeine after 2 PM": 0, "Late meal": 1, "Alcohol": 2, "Screens in bed": 3]
        let journal = BodyEngine.shared.journal
        let cal = Calendar.current
        let keys = (0..<14).compactMap { cal.date(byAdding: .day, value: -$0, to: Date()) }.map { BodyMath.dayKey($0) }
        let tried = Set(store.all.map(\.question))
        var best: (String, Int)?
        for (tag, _) in map {
            let n = keys.filter { (journal[$0] ?? []).contains(tag) }.count
            if n >= 4, n <= 11, best.map({ n > $0.1 }) ?? true { best = (tag, n) }
        }
        guard let b = best, let i = map[b.0], !tried.contains(BodyExperiments.ideas[i].q) else { return nil }
        return (b.0, b.1, BodyExperiments.ideas[i])
    }
    var body: some View {
        let running = store.all.first { $0.isRunning }
        VStack(alignment: .leading, spacing: 8) {
                Button { opening = true } label: {
                    HStack {
                        Label("Experiments", systemImage: "flask.fill").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let e = running, let a = e.todayIsA {
                    Text(e.question).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    Text("Day \(e.dayIndex + 1) of \(e.days): \(a ? e.doIt : e.skipIt)").font(DS.Font.body.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                } else if let s = suggestion {
                    // Suggested from your own journal: something you do often enough to test.
                    Text("Keel noticed “\(s.tag.lowercased())” on \(s.days) of the last 14 days. Does it change your \(s.idea.o.short)? Test it fairly.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.leading)
                    Button("Start this test (3 weeks)") {
                        BodyExperiments.shared.start(question: s.idea.q, doIt: s.idea.a, skipIt: s.idea.b, outcome: s.idea.o, days: 20)
                        Haptics.success()
                    }
                    .buttonStyle(.borderedProminent).tint(DS.Palette.accent).font(DS.Font.caption.weight(.semibold))
                } else {
                    Text("Find out what really works for your body: Keel runs a fair test on you and tells you if the difference is real.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .bodyCard()
            .navigationDestination(isPresented: $opening) { BodyExperimentsView() }
    }
}

struct BodyExperimentsView: View {
    @State private var store = BodyExperiments.shared
    @State private var creating = false
    var body: some View {
        List {
            Section {
                Text("Pick a question. Keel splits the next weeks into “do it” and “skip it” days at random, reminds you each morning, and reads the result from Apple Health the next morning. At the end you get a verdict, and how sure it is.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                Button { creating = true } label: { Label("New experiment", systemImage: "plus.circle.fill") }
            }
            ForEach(store.all) { e in
                NavigationLink { LazyView(BodyExperimentDetail(id: e.id)) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(e.question).font(DS.Font.body)
                        Text(e.isRunning ? "Day \(e.dayIndex + 1) of \(e.days)" : "Finished").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                .swipeActions { Button("Delete", role: .destructive) { store.delete(e) } }
            }
        }
        .navigationTitle("Experiments")
        .sheet(isPresented: $creating) { NewExperimentSheet() }
    }
}

private struct NewExperimentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var doIt = ""
    @State private var skipIt = ""
    @State private var outcome: BodyExperiment.Outcome = .sleepScore
    @State private var days = 20

    var body: some View {
        NavigationStack {
            Form {
                Section("Ideas") {
                    ForEach(BodyExperiments.ideas, id: \.q) { i in
                        Button(i.q) { question = i.q; doIt = i.a; skipIt = i.b; outcome = i.o }
                    }
                }
                Section("Your question") {
                    TextField("e.g. Does reading before bed help me sleep?", text: $question, axis: .vertical)
                    TextField("“Do it” days", text: $doIt)
                    TextField("“Skip it” days", text: $skipIt)
                }
                Section {
                    Picker("Measure", selection: $outcome) { ForEach(BodyExperiment.Outcome.allCases) { Text($0.title).tag($0) } }
                    Picker("How long", selection: $days) { Text("2 weeks").tag(14); Text("3 weeks").tag(20); Text("4 weeks").tag(28) }
                } footer: { Text("Longer tests catch smaller effects. Wear your Apple Watch to bed so Keel can measure.") }
            }
            .navigationTitle("New experiment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        BodyExperiments.shared.start(question: question, doIt: doIt, skipIt: skipIt, outcome: outcome, days: days)
                        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
                        Haptics.success(); dismiss()
                    }
                    .disabled(question.isEmpty || doIt.isEmpty || skipIt.isEmpty)
                }
            }
        }
    }
}

struct BodyExperimentDetail: View {
    let id: UUID
    @State private var store = BodyExperiments.shared
    @State private var engine = BodyEngine.shared

    var body: some View {
        if let e = store.all.first(where: { $0.id == id }) {
            let s = e.samples(engine.days)
            let r = ExperimentResult.analyse(s.a, s.b)
            List {
                Section {
                    Text(e.question).font(DS.Font.title)
                    Label("Measuring: \(e.outcome.title)", systemImage: "waveform.path.ecg").font(DS.Font.caption)
                }
                if e.isRunning, let a = e.todayIsA {
                    Section("Today · day \(e.dayIndex + 1) of \(e.days)") {
                        Text(a ? e.doIt : e.skipIt).font(DS.Font.headline)
                        let k = e.kept[BodyExperiment.key(Date())]
                        HStack {
                            Button { store.setKept(e, true); Haptics.tap() } label: { Label("I stuck to it", systemImage: k == true ? "checkmark.circle.fill" : "checkmark.circle") }
                            Spacer()
                            Button { store.setKept(e, false); Haptics.tap() } label: { Label("I didn't", systemImage: k == false ? "xmark.circle.fill" : "xmark.circle") }
                        }
                        .buttonStyle(.borderless)
                        Text("Days you didn't stick to the plan are left out, so they can't muddy the answer.").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                Section("Result so far") {
                    if let r, r.enough {
                        bars(e, r)
                        Text(verdict(e, r)).font(DS.Font.body)
                    } else {
                        Text("Keel needs at least 4 measured days of each kind (\(s.a.count) and \(s.b.count) so far). Keep going.")
                            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
                if e.isRunning { Section { Button("Stop this experiment", role: .destructive) { store.stop(e) } } }
            }
            .navigationTitle("Experiment")
            .navigationBarTitleDisplayMode(.inline)
            .task { await engine.refresh() }
        }
    }

    private func fmt(_ v: Double, _ o: BodyExperiment.Outcome) -> String {
        o == .sleepHours ? String(format: "%.1f%@", v, o.unit) : "\(Int(v.rounded()))\(o.unit.isEmpty ? "" : " " + o.unit)"
    }

    private func bars(_ e: BodyExperiment, _ r: ExperimentResult) -> some View {
        let top = max(r.meanA, r.meanB, 1)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach([(e.doIt, r.meanA, r.n.0), (e.skipIt, r.meanB, r.n.1)], id: \.0) { label, v, n in
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(label).font(.caption); Spacer(); Text("\(fmt(v, e.outcome)) · \(n) days").font(.caption.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft) }
                    GeometryReader { g in Capsule().fill(DS.Palette.accent.opacity(0.75)).frame(width: max(6, g.size.width * v / top)) }.frame(height: 10)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func verdict(_ e: BodyExperiment, _ r: ExperimentResult) -> String {
        let better = e.outcome.higherIsBetter ? r.diff > 0 : r.diff < 0
        let winner = better ? e.doIt : e.skipIt
        let size = fmt(abs(r.diff), e.outcome)
        if r.p < 0.05 {
            return "Likely real (\(r.confidence)% confident): your \(e.outcome.short) is \(size) better with “\(winner)”."
        } else if r.p < 0.2 {
            return "A hint, not proof yet (\(r.confidence)% confident): “\(winner)” looks \(size) better. More days will settle it."
        }
        return "No clear difference so far (\(size) apart, which could easily be chance). For your body, this may not matter much."
    }
}
