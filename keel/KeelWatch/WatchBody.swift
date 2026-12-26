import SwiftUI
import HealthKit
import WatchKit
import Charts

// Body on your wrist: today's three scores, then a page for each part. The scores come from the iPhone; "Right now" is
// read on the Watch itself.

struct WatchBodyPage: View {
    @Environment(WatchStore.self) private var store
    @AppStorage(WatchShow.bodyKey) private var hidden = ""

    var body: some View {
        let s = store.payload.body, m = store.payload.bodyMore
        List {
            if let s { dials(s).listRowBackground(Color.clear) } else {
                Text("Open Keel on your iPhone → Body once to connect Apple Health. Your scores then show here.").font(.caption2).foregroundStyle(.secondary)
            }
            if let s, !Calendar.current.isDateInToday(s.day) { Text("From \(s.day.formatted(.dateTime.weekday(.wide))). Today's arrives from your iPhone.").font(.caption2).foregroundStyle(.secondary) }
            if let a = m?.advice, !a.isEmpty { Text(a).font(.caption2) }
            row("Right now", "heart.fill", .red, nil) { RightNowPage() }
            if let s, let m {
                row("Recovery", "water.waves", BodyInk.tide, s.tide.map { "\($0)%" }) { RecoveryPage(scores: s, more: m) }
                row("Effort", "flame.fill", BodyInk.swell, "\(s.swell)") { EffortPage(scores: s, more: m) }
                row("Sleep", "bed.double.fill", BodyInk.anchor, m.asleep > 0 ? WatchBody.time(m.asleep) : nil) { SleepPage(scores: s, more: m) }
                if !m.vitals.isEmpty { row("Vital signs", "waveform.path.ecg", .pink, m.vitals.contains { $0.flag != 0 } ? "Look" : "Normal") { VitalsPage(vitals: m.vitals) } }
                if m.stress.contains(where: { $0 != nil }) { row("Stress", "brain.head.profile", .orange, StressPage.word(m.stress.compactMap { $0 }.last)) { StressPage(stress: m.stress) } }
                if m.week.count > 1 { row("Last 7 days", "chart.bar.fill", .teal, nil) { BodyWeekPage(week: m.week) } }
                if let e = m.energyLeft, WatchShow.shows("Energy left", hidden) {
                    Gauge(value: Double(e), in: 0...100) { Text("Energy left").font(.caption) } currentValueLabel: { Text("\(e)") }.tint(e >= 50 ? .green : e >= 25 ? .yellow : .orange)
                }
                if let p = m.pick { row("Today's workout", p.icon, .green, "\(p.minutes) min") { PickPage(pick: p, scores: s) } }
            }
            row("Water", "drop.fill", BodyInk.water, store.water.text(store.water.total)) { WaterPage() }
            row("Breathe", "lungs.fill", .mint, nil) { BreathePage() }
            if let d = store.payload.meds, !d.isEmpty { row("Meds", "pills.fill", .mint, "\(d.filter { $0.takenAt != nil }.count)/\(d.count)") { MedsPage() } }
            row("Smart alarm", "alarm.fill", .indigo, nil) { SmartAlarmPage() }
            if s?.calibrating == true { Text("Learning your normal: wear your watch to bed.").font(.caption2).foregroundStyle(.secondary) }
        }
        .navigationTitle("Body")
    }

    private func dials(_ s: BodyScores) -> some View {
        HStack(spacing: 4) {
            dial("Tide", s.tide, BodyInk.tide)
            dial("Swell", s.swell, BodyInk.swell)
            dial("Anchor", s.anchor, BodyInk.anchor)
        }
    }
    private func dial(_ name: String, _ v: Int?, _ c: Color) -> some View {
        VStack(spacing: 3) {
            Gauge(value: Double(min(100, v ?? 0)), in: 0...100) { EmptyView() } currentValueLabel: { Text(v.map { "\($0)" } ?? "–") }
                .gaugeStyle(.accessoryCircularCapacity).tint(c)
            Text(name).font(.caption2).foregroundStyle(c)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name) \(v.map { "\($0)" } ?? "not known yet")")
    }

    @ViewBuilder private func row<D: View>(_ title: String, _ icon: String, _ color: Color, _ badge: String?, @ViewBuilder _ dest: () -> D) -> some View {
        if WatchShow.shows(title, hidden) {
            NavigationLink { dest() } label: {
                HStack {
                    Image(systemName: icon).foregroundStyle(color).frame(width: 22)
                    Text(title)
                    Spacer()
                    if let badge { Text(badge).font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

// MARK: - Recovery, effort, sleep

struct RecoveryPage: View {
    let scores: BodyScores
    let more: WatchBody
    var body: some View {
        List {
            BigScore(value: scores.tide.map { "\($0)%" } ?? "–", label: "Tide: how recovered you are", color: BodyInk.tide)
            ForEach(more.notes, id: \.self) { Text($0).font(.caption) }
            if let bed = scores.bedtime { Label("Bed by \(bed.formatted(date: .omitted, time: .shortened))", systemImage: "bed.double.fill").font(.caption) }
            if !scores.calmHours.isEmpty { Label("Usually calmest: \(hours)", systemImage: "leaf").font(.caption) }
        }
        .navigationTitle("Recovery")
    }
    private var hours: String {
        scores.calmHours.prefix(3).map { h in
            (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(.dateTime.hour())
        }.joined(separator: ", ")
    }
}

struct EffortPage: View {
    let scores: BodyScores
    let more: WatchBody
    var body: some View {
        List {
            BigScore(value: "\(scores.swell)", label: "Swell: today's effort", color: BodyInk.swell)
            Text(scores.swell < scores.swellLow ? "Aim for \(scores.swellLow) to \(scores.swellHigh)." : scores.swell <= scores.swellHigh ? "Right in today's range, \(scores.swellLow) to \(scores.swellHigh)." : "Past today's \(scores.swellHigh). Take it easy from here.").font(.caption)
            if !more.load.isEmpty { LabeledContent("Training load") { Text(more.load).font(.caption2) } }
            if !more.workouts.isEmpty {
                Section("Workouts today") {
                    ForEach(more.workouts, id: \.self) { w in
                        VStack(alignment: .leading) {
                            Text(w.name)
                            Text(["\(w.minutes) min", w.kcal.map { "\($0) kcal" }, w.start.formatted(date: .omitted, time: .shortened)].compactMap { $0 }.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            NavigationLink { WorkoutPage(scores: scores) } label: { Label("Start a workout", systemImage: "figure.run") }
        }
        .navigationTitle("Effort")
    }
}

struct SleepPage: View {
    let scores: BodyScores
    let more: WatchBody
    var body: some View {
        List {
            BigScore(value: more.asleep > 0 ? WatchBody.time(more.asleep) : "–", label: scores.anchor.map { "Anchor \($0): last night" } ?? "Last night", color: BodyInk.anchor)
            if let a = more.fell, let b = more.woke { LabeledContent("In bed", value: "\(a.formatted(date: .omitted, time: .shortened)) – \(b.formatted(date: .omitted, time: .shortened))").font(.caption) }
            if more.deep + more.rem + more.core > 0 {
                stage("Deep", more.deep, .indigo); stage("REM", more.rem, .cyan); stage("Core", more.core, .blue); stage("Awake", more.awake, .orange)
            }
            Section("Tonight") {
                if more.needTonight > 0 { LabeledContent("You need", value: WatchBody.time(more.needTonight)) }
                if let bed = scores.bedtime { LabeledContent("Bed by", value: bed.formatted(date: .omitted, time: .shortened)) }
                if more.debt >= 30 { LabeledContent("Short this week", value: WatchBody.time(more.debt)) }
                NavigationLink { SmartAlarmPage() } label: { Label("Smart alarm", systemImage: "alarm.fill") }
            }
        }
        .navigationTitle("Sleep")
    }
    private func stage(_ name: String, _ m: Int, _ c: Color) -> some View {
        Gauge(value: Double(m), in: 0...Double(max(1, more.asleep + more.awake))) { HStack { Text(name); Spacer(); Text(WatchBody.time(m)).monospacedDigit() }.font(.caption) }.tint(c)
    }
}

private struct BigScore: View {
    let value: String
    let label: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .listRowBackground(Color.clear).accessibilityElement(children: .combine)
    }
}

// MARK: - Vital signs, stress, the week

struct VitalsPage: View {
    let vitals: [WatchBody.Vital]
    var body: some View {
        List(vitals, id: \.name) { v in
            VStack(alignment: .leading, spacing: 1) {
                Text(v.name).font(.caption2).foregroundStyle(.secondary)
                HStack {
                    Text(v.value).font(.headline).monospacedDigit()
                    Spacer()
                    if v.flag != 0 { Label(v.flag > 0 ? "Higher" : "Lower", systemImage: v.flag > 0 ? "arrow.up" : "arrow.down").font(.caption2).foregroundStyle(.orange) }
                }
                if let u = v.usual { Text("Your usual: \(u)").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Vital signs")
    }
}

struct StressPage: View {
    let stress: [Int?]
    static func word(_ v: Int?) -> String? { v.map { $0 >= 2 ? "High" : $0 == 1 ? "Some" : "Calm" } }

    var body: some View {
        let last = stress.compactMap { $0 }.last
        List {
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.word(last) ?? "–").font(.title2.bold()).foregroundStyle(color(last))
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(stress.enumerated()), id: \.offset) { _, v in
                        RoundedRectangle(cornerRadius: 2).fill(color(v)).frame(height: v.map { CGFloat(14 + $0 * 18) } ?? 5)
                    }
                }
                .frame(height: 52, alignment: .bottom).accessibilityHidden(true)
                Text("Each hour since 8 AM").font(.caption2).foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            if last == 2 { Text("Your heart rate has been up without exercise. A minute of slow breathing helps.").font(.caption2) }
            NavigationLink { BreathePage() } label: { Label("Breathe", systemImage: "lungs.fill") }
        }
        .navigationTitle("Stress")
    }
    private func color(_ v: Int?) -> Color {
        guard let v else { return .gray.opacity(0.4) }
        return v >= 2 ? .red : v == 1 ? .orange : .green
    }
}

struct BodyWeekPage: View {
    private struct Bar: Identifiable { let id: Date; let value: Int }
    let week: [WatchBody.Day]
    var body: some View {
        List {
            chart("Tide", BodyInk.tide) { $0.tide }
            chart("Swell", BodyInk.swell) { $0.swell }
            chart("Anchor", BodyInk.anchor) { $0.anchor }
            let nights = week.map(\.asleep).filter { $0 >= 60 }
            if !nights.isEmpty { LabeledContent("Average sleep", value: WatchBody.time(nights.reduce(0, +) / nights.count)) }
        }
        .navigationTitle("Last 7 days")
    }
    private func chart(_ name: String, _ color: Color, _ get: (WatchBody.Day) -> Int?) -> some View {
        let points = week.compactMap { d in get(d).map { Bar(id: d.day, value: $0) } }
        let mean = points.isEmpty ? 0 : points.reduce(0) { $0 + $1.value } / points.count
        return VStack(alignment: .leading, spacing: 4) {
            HStack { Text(name).foregroundStyle(color); Spacer(); Text("average \(mean)").font(.caption2).foregroundStyle(.secondary) }
            Chart(points) { p in
                BarMark(x: .value("Day", p.id, unit: .day), y: .value(name, p.value)).foregroundStyle(color).cornerRadius(3)
            }
            .chartYScale(domain: 0...100).chartYAxis(.hidden)
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true) } }
            .frame(height: 64)
        }
    }
}

struct PickPage: View {
    let pick: WatchBody.Pick
    let scores: BodyScores
    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 4) {
                Label(pick.title, systemImage: pick.icon).font(.headline).foregroundStyle(.green)
                Text(pick.detail).font(.caption)
            }
            NavigationLink { WorkoutPage(scores: scores) } label: { Label("Start a workout", systemImage: "figure.run") }
        }
        .navigationTitle("Today's workout")
    }
}

// MARK: - Right now (read on the Watch)

@MainActor @Observable
final class WatchNow {
    private(set) var bpm: Int?
    private(set) var bpmAt: Date?
    private(set) var steps = 0          // one per line: @Observable can't watch several declared together
    private(set) var kcal = 0
    private(set) var minutes = 0
    private(set) var meters = 0.0
    private(set) var problem: String?
    private let store = HKHealthStore()

    func ask() async {
        guard HKHealthStore.isHealthDataAvailable() else { problem = "Apple Health isn't available."; return }
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned),
                                       HKQuantityType(.appleExerciseTime), HKQuantityType(.distanceWalkingRunning)]
        do { try await store.requestAuthorization(toShare: [], read: read) } catch { problem = "Couldn't ask Apple Health." }
    }

    func refresh() async {
        let start = Calendar.current.startOfDay(for: Date())
        let p = HKQuery.predicateForSamples(withStart: start, end: nil)
        steps = Int(await sum(.stepCount, .count(), p))
        kcal = Int(await sum(.activeEnergyBurned, .kilocalorie(), p))
        minutes = Int(await sum(.appleExerciseTime, .minute(), p))
        meters = await sum(.distanceWalkingRunning, .meter(), p)
        let q = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: p)],
                                        sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        if let s = (try? await q.result(for: store))?.first {
            bpm = Int(s.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
            bpmAt = s.endDate
        }
    }
    private func sum(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ p: NSPredicate) async -> Double {
        let q = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: p), options: .cumulativeSum)
        let r = try? await q.result(for: store)
        return r?.sumQuantity()?.doubleValue(for: unit) ?? 0
    }
}

struct RightNowPage: View {
    @State private var now = WatchNow()
    var body: some View {
        List {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "heart.fill").foregroundStyle(.red)
                Text(now.bpm.map { "\($0)" } ?? "–").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                VStack(alignment: .leading) {
                    Text("bpm").font(.caption)
                    if let at = now.bpmAt { Text(at, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            .listRowBackground(Color.clear).accessibilityElement(children: .combine)
            LabeledContent("Steps", value: now.steps.formatted())
            LabeledContent("Move", value: "\(now.kcal) kcal")
            LabeledContent("Exercise", value: "\(now.minutes) min")
            LabeledContent("Distance", value: LiveWorkoutPage.distance(now.meters))
            if let p = now.problem { Text(p).font(.caption2).foregroundStyle(.orange) }
            if now.bpm == nil && now.steps == 0 { Text("Nothing here? On your iPhone: Settings → Health → Data Access → Keel.").font(.caption2).foregroundStyle(.secondary) }
        }
        .navigationTitle("Right now")
        .task {
            await now.ask()
            while !Task.isCancelled {
                await now.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}
