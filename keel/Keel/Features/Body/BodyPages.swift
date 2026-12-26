import SwiftUI
import Charts
import HealthKit

// Body, a page for each part: recovery, effort, sleep, vital signs, stress, the last 7 days and right now. On an iPhone
// they come from Apple Health; a Mac has none, so (when you allow it) it shows the summary your iPhone worked out.

/// Where the numbers come from on this device.
@MainActor
struct BodyNow {
    let scores: BodyScores
    let more: WatchBody
    let fromPhone: Bool

    /// Your choice, synced: share the summary with your other devices. Off until you turn it on.
    static let shareKey = "body.share.on"
    static let sharedKey = "body.shared.more"

    static var live: Bool { BodyHealth.available && BodyEngine.shared.connected }

    static func current() -> BodyNow? {
        if live {
            guard let s = BodyScores.today(), let m = WatchBridge.bodyMore() else { return nil }
            return BodyNow(scores: s, more: m, fromPhone: false)
        }
        guard let s = BodyScores.fromYourIPhone(), let d = UserDefaults.standard.data(forKey: sharedKey), !d.isEmpty,
              let m = WatchCoding.decode(WatchBody.self, d), Calendar.current.isDateInToday(m.day) else { return nil }
        return BodyNow(scores: s, more: m, fromPhone: true)
    }

    /// iPhone: hands today's summary to settings sync, or clears it when sharing is off.
    static func share() {
        guard live, UIDevice.current.userInterfaceIdiom == .phone else { return }
        let d = UserDefaults.standard
        let old = d.data(forKey: sharedKey)
        guard d.bool(forKey: shareKey) else {
            if let old, !old.isEmpty { d.set(Data(), forKey: sharedKey) }
            return
        }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = .sortedKeys                       // the same numbers give the same bytes, so nothing syncs for nothing
        guard let m = WatchBridge.bodyMore(), let new = try? e.encode(m), new != old else { return }
        d.set(new, forKey: sharedKey)
    }
}

enum BodyPart: String, CaseIterable, Identifiable {
    case recovery = "Recovery", effort = "Effort", sleep = "Sleep", vitals = "Vital signs", stress = "Stress", week = "Last 7 days", now = "Right now",
         water = "Water", breathe = "Breathe", meds = "Meds"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .recovery: "water.waves"; case .effort: "flame.fill"; case .sleep: "bed.double.fill"; case .vitals: "waveform.path.ecg"; case .stress: "brain.head.profile"
        case .week: "chart.bar.fill"; case .now: "heart.fill"; case .water: "drop.fill"; case .breathe: "lungs.fill"; case .meds: "pills.fill"
        }
    }
    var color: Color {
        switch self {
        case .recovery: BodyStyle.tide; case .effort: BodyStyle.swell; case .sleep: BodyStyle.anchor; case .vitals: .pink; case .stress: .orange
        case .week: .teal; case .now: .red; case .water: .cyan; case .breathe: .mint; case .meds: .green
        }
    }
    static let hiddenKey = "body.pages.hidden"

    @MainActor func available(_ b: BodyNow?) -> Bool {
        switch self {
        case .water, .breathe, .meds: true
        case .now: BodyNow.live
        case .vitals: b?.more.vitals.isEmpty == false
        case .stress: b?.more.stress.contains(where: { $0 != nil }) == true
        case .week: (b?.more.week.count ?? 0) > 1
        case .recovery, .effort, .sleep: b != nil
        }
    }
    @MainActor func badge(_ b: BodyNow?) -> String {
        switch self {
        case .recovery: return b?.scores.tide.map { "Tide \($0)%" } ?? "Learning"
        case .effort: return b.map { "Swell \($0.scores.swell)" } ?? ""
        case .sleep: return b.map { $0.more.asleep > 0 ? WatchBody.time($0.more.asleep) : "No sleep yet" } ?? ""
        case .vitals:
            let odd = b?.more.vitals.filter { $0.flag != 0 }.count ?? 0
            return odd == 0 ? "All as usual" : "\(odd) to look at"
        case .stress: return BodyPart.word(b?.more.stress.compactMap { $0 }.last)
        case .week: return "Trends"
        case .now: return "Heart and steps"
        case .water: return Drinks.format(Drinks.waterToday)
        case .breathe: return "Slow down"
        case .meds: return "Doses"
        }
    }
    static func word(_ v: Int?) -> String {
        guard let v else { return "" }
        return v >= 2 ? "High" : v == 1 ? "Some" : "Calm"
    }
}

/// The way in, on Body's home page.
struct BodyPagesCard: View {
    @State private var engine = BodyEngine.shared
    @State private var tick = 0
    @AppStorage(BodyPart.hiddenKey) private var hidden = ""
    @AppStorage(BodyNow.sharedKey) private var arrived = Data()      // redraws when your iPhone's summary comes in

    var body: some View {
        let _ = (tick, arrived, engine.days.count)
        let now = BodyNow.current()
        let parts = BodyPart.allCases.filter { $0.available(now) && BodyRows.shows($0.rawValue, hidden) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Look closer").font(DS.Font.headline)
                Spacer()
                Menu {
                    ForEach(BodyPart.allCases) { p in Toggle(p.rawValue, systemImage: p.icon, isOn: BodyRows.binding(p.rawValue, $hidden)) }
                } label: { Label("Choose what shows", systemImage: "slider.horizontal.3").labelStyle(.iconOnly) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(parts) { p in
                    NavigationLink { LazyView(BodyPartView(part: p)) } label: { tile(p, now) }.buttonStyle(.plain)
                }
            }
            BodyShareRow(have: now != nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: WaterHealth.changed)) { _ in tick += 1 }
    }

    private func tile(_ p: BodyPart, _ b: BodyNow?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: p.icon).font(.title3).foregroundStyle(p.color).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.rawValue).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                Text(p.badge(b)).font(.caption2).foregroundStyle(DS.Palette.inkSoft).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
        }
        .padding(12)
        .background { PremiumSurface(radius: 16) }
        .accessibilityElement(children: .combine)
    }
}

/// Sharing with your Mac and iPad: asked once, on either side, and changed any time in Body's settings.
struct BodyShareRow: View {
    let have: Bool
    @AppStorage(BodyNow.shareKey) private var on = false
    @AppStorage("body.share.asked") private var asked = false

    var body: some View {
        if on {
            if !have && !BodyNow.live {
                Text("Your recovery, sleep and vital signs show here once Keel opens on your iPhone today.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        } else if !BodyNow.live || !asked {
            VStack(alignment: .leading, spacing: 8) {
                Text(BodyNow.live ? "See these pages on your Mac too?" : "See your recovery, sleep and vital signs here too?").font(DS.Font.caption.weight(.semibold))
                Text("Your iPhone's daily summary (sleep, heart, breathing, stress and workouts) syncs to your other devices through your own iCloud.")
                    .font(.caption2).foregroundStyle(DS.Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Turn on") { on = true; asked = true; BodyNow.share(); SettingsSync.shared.flush(always: true) }.buttonStyle(.borderedProminent).tint(BodyStyle.tide)
                    if BodyNow.live { Button("Not now") { asked = true }.buttonStyle(.bordered) }
                }
                .font(DS.Font.caption)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background { PremiumSurface(radius: 16) }
        }
    }
}

struct BodyPartView: View {
    let part: BodyPart
    var body: some View {
        switch part {
        case .water: WaterView()
        case .breathe: BreatheView()
        case .meds: MedsView()
        default: BodyDetailPage(part: part)
        }
    }
}

// MARK: - The pages

struct BodyDetailPage: View {
    let part: BodyPart
    @State private var engine = BodyEngine.shared
    @State private var extras = HealthExtras.last ?? HealthExtras()
    @State private var width: CGFloat = 0
    @AppStorage(BodyNow.sharedKey) private var arrived = Data()
    @AppStorage(BodyPrefs.needKey) private var need = 8.0

    var body: some View {
        let _ = (arrived, engine.days.count)
        let now = BodyNow.current()
        ScrollView {
            Group {
                if width > 760 {
                    HStack(alignment: .top, spacing: DS.Space.m) {
                        VStack(spacing: DS.Space.m) { summary(now) }
                        if BodyNow.live && part != .now { VStack(spacing: DS.Space.m) { deeper } }
                    }
                } else {
                    VStack(spacing: DS.Space.m) { summary(now); if BodyNow.live { deeper } }
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: 1_080)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .premiumBackground(part.color)
        .navigationTitle(part.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await engine.refresh()
            if BodyNow.live { extras = await HealthExtras.cached() }
        }
    }

    @ViewBuilder private func summary(_ now: BodyNow?) -> some View {
        if part == .now {
            RightNowCard()
        } else if let b = now {
            switch part {
            case .recovery: recovery(b)
            case .effort: effort(b)
            case .sleep: sleep(b)
            case .vitals: BodyVitalsCard(vitals: b.more.vitals)
            case .stress: BodyStressCard(stress: b.more.stress)
            default: BodyWeekCharts(week: b.more.week)
            }
            if b.fromPhone { Text("From your iPhone").font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
        } else {
            Text("Nothing for today yet. Open Keel on your iPhone to bring in this morning's numbers.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).bodyCard()
        }
    }

    /// iPhone only: the fuller cards that read Apple Health themselves.
    @ViewBuilder private var deeper: some View {
        switch part {
        case .recovery:
            RecoveryPlanCard(tide: engine.today?.tide)
            EnergyBankCard(day: engine.today, days: engine.days)
            RecoveryDriversCard(days: engine.days)
        case .effort:
            ActivityTodayCard(x: extras)
            ZonesCard(minutes: extras.zoneMinutes)
            CardioLoadCard(days: engine.days)
        case .sleep:
            SleepPlannerCard(days: engine.days)
            SleepConsistencyCard(days: engine.days)
            SleepDebtCard(days: engine.days, base: need)
        case .stress:
            StressNowCard(rhr: BodyDash.average(.rhr, days: engine.days, count: 30), hrvNormal: BodyDash.average(.hrv, days: engine.days, count: 30))
        case .vitals: IllnessWarningCard(days: engine.days)
        case .week: BodyWeekCard(days: engine.days)
        default: EmptyView()
        }
    }

    private func big(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(part.color)
            Text(label).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
        }
        .accessibilityElement(children: .combine)
    }
    private func line(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).foregroundStyle(DS.Palette.inkSoft).monospacedDigit() }.font(DS.Font.body)
    }

    @ViewBuilder private func recovery(_ b: BodyNow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            big(b.scores.tide.map { "\($0)%" } ?? "–", "Tide: how recovered you are")
            Text(b.more.advice).font(DS.Font.body)
            ForEach(b.more.notes, id: \.self) { n in Label(n, systemImage: "circle.fill").labelStyle(.titleOnly).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            if let e = b.more.energyLeft { ProgressView(value: Double(e), total: 100) { line("Energy left today", "\(e)%") }.tint(part.color) }
            if let bed = b.scores.bedtime { line("Bed by", bed.formatted(date: .omitted, time: .shortened)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bodyCard()
    }

    @ViewBuilder private func effort(_ b: BodyNow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            big("\(b.scores.swell)", "Swell: how hard your body worked today")
            line("Today's range", "\(b.scores.swellLow) to \(b.scores.swellHigh)")
            if !b.more.load.isEmpty { VStack(alignment: .leading, spacing: 2) { Text("Training load").font(DS.Font.body); Text(b.more.load).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bodyCard()
        if !b.more.workouts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Workouts today").font(DS.Font.headline)
                ForEach(b.more.workouts, id: \.self) { w in line(w.name, w.kcal.map { "\(w.minutes) min, \($0) kcal" } ?? "\(w.minutes) min") }
            }
            .bodyCard()
        }
        if let p = b.more.pick {
            VStack(alignment: .leading, spacing: 8) {
                Label(p.title, systemImage: p.icon).font(DS.Font.headline).foregroundStyle(.green)
                Text(p.detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                NavigationLink { LazyView(StrengthHomeView()) } label: { Label("Open Train", systemImage: "dumbbell.fill") }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .bodyCard()
        }
    }

    @ViewBuilder private func sleep(_ b: BodyNow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            big(b.more.asleep > 0 ? WatchBody.time(b.more.asleep) : "–", b.scores.anchor.map { "Anchor \($0): last night" } ?? "Last night")
            if let a = b.more.fell, let w = b.more.woke { line("In bed", "\(a.formatted(date: .omitted, time: .shortened)) – \(w.formatted(date: .omitted, time: .shortened))") }
            if b.more.deep + b.more.rem + b.more.core > 0 {
                stage("Deep", b.more.deep, b.more, .indigo)
                stage("REM", b.more.rem, b.more, .cyan)
                stage("Core", b.more.core, b.more, .blue)
                stage("Awake", b.more.awake, b.more, .orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bodyCard()
        VStack(alignment: .leading, spacing: 8) {
            Text("Tonight").font(DS.Font.headline)
            line("You need", WatchBody.time(b.more.needTonight))
            if let bed = b.scores.bedtime { line("Bed by", bed.formatted(date: .omitted, time: .shortened)) }
            if b.more.debt >= 30 { line("Short this week", WatchBody.time(b.more.debt)) }
            NavigationLink { LazyView(SleepSoundsView()) } label: { Label("Sleep sounds", systemImage: "moon.zzz.fill") }.buttonStyle(.bordered)
        }
        .bodyCard()
    }
    private func stage(_ name: String, _ minutes: Int, _ m: WatchBody, _ c: Color) -> some View {
        ProgressView(value: Double(minutes), total: Double(max(1, m.asleep + m.awake, minutes))) { line(name, WatchBody.time(minutes)) }.tint(c)
    }
}

struct BodyVitalsCard: View {
    let vitals: [WatchBody.Vital]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(vitals, id: \.name) { v in
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.name).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1).minimumScaleFactor(0.8)
                    Text(v.value).font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                    Text(v.usual.map { "Your usual: \($0)" } ?? "Learning your usual").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    Label(v.flag > 0 ? "Higher than usual" : v.flag < 0 ? "Lower than usual" : "As usual", systemImage: v.flag > 0 ? "arrow.up" : v.flag < 0 ? "arrow.down" : "checkmark")
                        .font(.caption2.weight(.semibold)).foregroundStyle(v.flag == 0 ? .green : .orange)
                        .opacity(v.usual == nil ? 0 : 1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { PremiumSurface(radius: 16) }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct BodyStressCard: View {
    let stress: [Int?]
    var body: some View {
        let last = stress.compactMap { $0 }.last
        VStack(alignment: .leading, spacing: 12) {
            Text(BodyPart.word(last)).font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(BodyStyle.stressColor(last))
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(stress.enumerated()), id: \.offset) { i, v in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(BodyStyle.stressColor(v)).frame(height: v.map { CGFloat(30 + $0 * 35) } ?? 8)
                        Text("\((i + 8 - 1) % 12 + 1)").font(.caption2).foregroundStyle(DS.Palette.inkSoft).opacity(i % 2 == 0 ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 122, alignment: .bottom)
            .accessibilityHidden(true)
            Text("Each hour from 8 AM: green is calm, orange some, red high. It's your heart rate above resting while you're not working out.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            NavigationLink { LazyView(BreatheView()) } label: { Label("Breathe", systemImage: "lungs.fill") }.buttonStyle(.bordered).tint(.mint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bodyCard()
    }
}

struct BodyWeekCharts: View {
    let week: [WatchBody.Day]
    var body: some View {
        chart("Tide", BodyStyle.tide, week.compactMap { d in d.tide.map { BodyBar(id: d.day, value: $0) } })
        chart("Swell", BodyStyle.swell, week.map { BodyBar(id: $0.day, value: $0.swell) })
        chart("Anchor", BodyStyle.anchor, week.compactMap { d in d.anchor.map { BodyBar(id: d.day, value: $0) } })
    }
    private func chart(_ name: String, _ color: Color, _ bars: [BodyBar]) -> some View {
        let mean = bars.isEmpty ? 0 : bars.reduce(0) { $0 + $1.value } / bars.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name).font(DS.Font.headline).foregroundStyle(color)
                Spacer()
                Text("average \(mean)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Chart(bars) { b in
                BarMark(x: .value("Day", b.id, unit: .day), y: .value(name, b.value)).foregroundStyle(color).cornerRadius(5)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) } }
            .frame(height: 120)
        }
        .bodyCard()
    }
}

/// Heart rate, steps, calories, exercise and distance so far today, kept fresh while it's on screen.
struct RightNowCard: View {
    @State private var bpm: Int?
    @State private var at: Date?
    @State private var steps = 0
    @State private var kcal = 0
    @State private var minutes = 0
    @State private var meters = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "heart.fill").foregroundStyle(.red)
                Text(bpm.map { "\($0)" } ?? "–").font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                Text("bpm").foregroundStyle(DS.Palette.inkSoft)
                Spacer()
                if let at { Text(at, format: .relative(presentation: .named)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            }
            .accessibilityElement(children: .combine)
            line("Steps", steps.formatted())
            line("Move", "\(kcal) kcal")
            line("Exercise", "\(minutes) min")
            line("Distance", Locale.current.measurementSystem == .us ? String(format: "%.2f mi", meters / 1609.344) : String(format: "%.2f km", meters / 1000))
        }
        .bodyCard()
        .task {
            if BodyHealth.available {                              // shows Apple's sheet only for the ones it hasn't asked about
                try? await BodyHealth.store.requestAuthorization(toShare: [], read: [HKQuantityType(.heartRate), HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned),
                                                                                     HKQuantityType(.appleExerciseTime), HKQuantityType(.distanceWalkingRunning)])
            }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
    private func line(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).foregroundStyle(DS.Palette.inkSoft).monospacedDigit() }.font(DS.Font.body)
    }
    private func load() async {
        guard BodyHealth.available else { return }
        let last = await StressNowCard.samples(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), since: Date().addingTimeInterval(-6 * 3600)).last
        if let last { bpm = Int(last.1.rounded()); at = last.0 }
        steps = Int(await StressNowCard.sumToday(.stepCount, unit: .count()) ?? 0)
        kcal = Int(await StressNowCard.sumToday(.activeEnergyBurned, unit: .kilocalorie()) ?? 0)
        minutes = Int(await StressNowCard.sumToday(.appleExerciseTime, unit: .minute()) ?? 0)
        meters = await StressNowCard.sumToday(.distanceWalkingRunning, unit: .meter()) ?? 0
    }
}
