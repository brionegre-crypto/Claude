import SwiftUI
import Charts

/// Water and caffeine on their own screen: today against your goal, one-tap sizes, any amount, other drinks, today's list
/// with a way to remove any of them, the last 7 days, and reminders. The same on iPhone, iPad and Mac (two columns when wide).
struct WaterView: View {
    @State private var water = WatchBridge.water()
    @State private var width: CGFloat = 0
    @State private var showSettings = false
    @State private var tick = 0
    @AppStorage(WaterPart.hiddenKey) private var hidden = ""
    @AppStorage(Drinks.goalKey) private var goal = 2_000

    var body: some View {
        ScrollView {
            Group {
                if width > 760 {
                    HStack(alignment: .top, spacing: DS.Space.m) {
                        VStack(spacing: DS.Space.m) { ring; amount; drinks }
                        VStack(spacing: DS.Space.m) { today; week; caffeine }
                    }
                } else {
                    VStack(spacing: DS.Space.m) { ring; amount; drinks; today; week; caffeine }
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: 1_080)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .premiumBackground(.cyan)
        .navigationTitle("Water & caffeine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Water settings", systemImage: "gearshape") { showSettings = true }
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: { reload() }) { WaterSettingsSheet() }
        .onReceive(NotificationCenter.default.publisher(for: WaterHealth.changed)) { _ in reload() }
        .onChange(of: goal) { reload() }
        .task { await WaterHealth.refresh(); reload() }
    }

    private func reload() { withAnimation(.snappy) { water = WatchBridge.water(); tick += 1 } }
    private func shows(_ p: WaterPart) -> Bool { BodyRows.shows(p.rawValue, hidden) }

    // MARK: Parts

    private var ring: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(.cyan.opacity(0.16), lineWidth: 20)
                Circle().trim(from: 0, to: water.share).stroke(Color.cyan.gradient, style: StrokeStyle(lineWidth: 20, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text(Drinks.format(water.total)).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    Text("of \(Drinks.format(water.goal))").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .frame(width: 190, height: 190)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Water: \(Drinks.format(water.total)) of \(Drinks.format(water.goal))")
            Text(water.left == 0 ? "Goal reached" : "\(Drinks.format(water.left)) to go").font(DS.Font.headline).foregroundStyle(water.left == 0 ? .cyan : DS.Palette.ink)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(water.sizes, id: \.self) { s in
                    Button { Drinks.addWater(ml: s.ml) } label: {
                        Label(s.label, systemImage: "plus").font(DS.Font.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.bordered).tint(.cyan)
                    .accessibilityLabel("Add \(s.label) of water")
                }
            }
            ForEach(water.reasons, id: \.self) { Text($0).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            health
        }
        .frame(maxWidth: .infinity)
        .bodyCard()
    }

    @ViewBuilder private var health: some View {
        let _ = tick
        if WaterHealth.canConnect {
            Button("Count water from Apple Health", systemImage: "heart.fill") {
                Task { await WaterHealth.refresh(ask: true); Drinks.scheduleWaterNudge(); reload() }
            }
            .buttonStyle(.bordered).tint(.cyan)
            Text("Adds water from your Apple Watch, smart bottle and other apps, and saves yours there.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
        } else if WaterHealth.lastChecked != nil, water.sources.isEmpty {
            Text("No water from other apps today. Using HidrateSpark? Turn on Apple Health → Water in its settings, and in iPhone Settings → Health → Data Access → Keel, allow Water.")
                .font(.caption2).foregroundStyle(DS.Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var amount: some View {
        if shows(.amount) { WaterAmountCard(ounces: water.ounces) }
    }

    @ViewBuilder private var drinks: some View {
        if shows(.drinks) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Other drinks", systemImage: "cup.and.saucer.fill").font(DS.Font.headline).foregroundStyle(.brown)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(Drinks.presets.filter { $0.kind != "water" }, id: \.kind) { p in
                        Button { Drinks.add(p) } label: {
                            VStack(spacing: 4) {
                                Image(systemName: p.icon).font(.title3).foregroundStyle(.brown)
                                Text(p.label).font(.caption.weight(.medium)).foregroundStyle(DS.Palette.ink)
                                Text("\(p.caffeine) mg").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                            }
                            .frame(maxWidth: .infinity, minHeight: 72)
                            .background(DS.Palette.canvas, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Log \(p.label), \(p.caffeine) milligrams of caffeine")
                    }
                }
            }
            .bodyCard()
        }
    }

    @ViewBuilder private var today: some View {
        if shows(.today) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Today", systemImage: "list.bullet").font(DS.Font.headline).foregroundStyle(.cyan)
                    Spacer()
                    if !water.drinks.isEmpty { Button("Undo last", systemImage: "arrow.uturn.backward") { Drinks.undoLast() }.font(DS.Font.caption) }
                }
                if water.drinks.isEmpty && water.otherML == 0 { Text("Nothing yet. Tap a size to log your first.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
                ForEach(water.drinks.reversed()) { d in
                    HStack(spacing: 10) {
                        Image(systemName: Drinks.presets.first(where: { $0.kind == d.kind })?.icon ?? "drop.fill").foregroundStyle(d.kind == "water" ? .cyan : .brown).frame(width: 24)
                        Text(d.kind == "water" ? "Water" : Drinks.presets.first(where: { $0.kind == d.kind })?.label ?? d.kind.capitalized)
                        Spacer(minLength: 4)
                        Text(detail(d)).foregroundStyle(DS.Palette.inkSoft).monospacedDigit()
                        Button("Remove", systemImage: "xmark.circle.fill") { Drinks.undo(d.id) }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .font(DS.Font.caption)
                }
                if water.otherML > 0 {
                    HStack {
                        Image(systemName: "heart.fill").foregroundStyle(.red).frame(width: 24)
                        Text(water.sources.isEmpty ? "Other apps" : water.sources.joined(separator: ", "))
                        Spacer()
                        Text(Drinks.format(water.otherML)).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .font(DS.Font.caption)
                }
            }
            .bodyCard()
        }
    }
    private func detail(_ d: WatchWater.Row) -> String {
        let at = d.at.formatted(date: .omitted, time: .shortened)
        return d.caffeine > 0 ? "\(Drinks.format(d.ml)), \(d.caffeine) mg, \(at)" : "\(Drinks.format(d.ml)), \(at)"
    }

    @ViewBuilder private var week: some View {
        if shows(.week) {
            let bars = BodyBar.week(water.week, ending: water.day)
            let logged = water.week.filter { $0 > 0 }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Last 7 days", systemImage: "chart.bar.fill").font(DS.Font.headline).foregroundStyle(.cyan)
                    Spacer()
                    if !logged.isEmpty { Text("average \(Drinks.format(logged.reduce(0, +) / logged.count))").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
                Chart {
                    ForEach(bars) { b in
                        BarMark(x: .value("Day", b.id, unit: .day), y: .value("Water", b.value)).foregroundStyle(Color.cyan).cornerRadius(5)
                    }
                    RuleMark(y: .value("Goal", water.baseGoal)).foregroundStyle(DS.Palette.inkSoft).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) } }
                .frame(height: 130)
                Text("Drinks logged in Keel. The dashed line is your everyday goal.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            }
            .bodyCard()
        }
    }

    @ViewBuilder private var caffeine: some View {
        if shows(.caffeine) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Caffeine today", systemImage: "cup.and.saucer.fill").font(DS.Font.headline).foregroundStyle(.brown)
                    Spacer()
                    Text("\(water.caffeine) mg").font(DS.Font.headline).monospacedDigit().foregroundStyle(water.caffeine > 400 ? .red : DS.Palette.ink)
                }
                if let c = water.cutoff {
                    Text(Date() < c ? "Last one by \(c.formatted(date: .omitted, time: .shortened)) to sleep well." : "Past your caffeine cut-off for tonight. Water or decaf from here.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .bodyCard()
            CaffeineCurveCard()
        }
    }
}

/// The parts of the Water screen you can switch off.
enum WaterPart: String, CaseIterable, Identifiable {
    case amount = "Any amount", drinks = "Other drinks", today = "Today's list", week = "Last 7 days", caffeine = "Caffeine"
    var id: String { rawValue }
    static let hiddenKey = "water.page.hidden"
}

private struct WaterAmountCard: View {
    let ounces: Bool
    @AppStorage("drinks.amount") private var saved = 0
    @State private var amount = 0.0
    var body: some View {
        let range: ClosedRange<Double> = ounces ? 1...64 : 50...2_000
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Any amount", systemImage: "slider.horizontal.3").font(DS.Font.headline).foregroundStyle(.cyan)
                Spacer()
                Text(ounces ? "\(Int(amount)) fl oz" : "\(Int(amount)) ml").font(DS.Font.headline).monospacedDigit()
            }
            HStack(spacing: 12) {
                Slider(value: $amount, in: range, step: ounces ? 1 : 25).tint(.cyan).accessibilityLabel("Amount of water")
                Button("Add") {
                    let ml = ounces ? Int((amount * 29.5735).rounded()) : Int(amount)
                    saved = ml
                    Drinks.addWater(ml: ml)
                }
                .buttonStyle(.borderedProminent).tint(.cyan)
            }
        }
        .bodyCard()
        .onAppear {
            let ml = Double(saved > 0 ? saved : 355)
            let start = ounces ? (ml / 29.5735).rounded() : (ml / 25).rounded() * 25
            amount = min(range.upperBound, max(range.lowerBound, start))
        }
    }
}

private struct WaterSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WaterPart.hiddenKey) private var hidden = ""
    @AppStorage(Drinks.goalKey) private var goal = 2_000
    @AppStorage(Drinks.adaptiveKey) private var adaptive = true
    @AppStorage("drinks.nudge") private var nudge = true
    var body: some View {
        NavigationStack {
            Form {
                Section("Goal and reminders") {
                    Stepper("Everyday goal: \(Drinks.format(goal))", value: $goal, in: 1_000...4_000, step: 250)
                    Toggle("Raise it on hot days, after workouts and when I'm sick", isOn: $adaptive)
                    Toggle("Remind me to drink water", isOn: $nudge)
                    NavigationLink("Reminder times and more") { BodyScoreSettingsView() }
                }
                Section("What shows on this screen") {
                    ForEach(WaterPart.allCases) { p in Toggle(p.rawValue, isOn: BodyRows.binding(p.rawValue, $hidden)) }
                }
            }
            .navigationTitle("Water settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: goal) { Drinks.scheduleWaterNudge() }
        .onChange(of: nudge) { Drinks.scheduleWaterNudge() }
    }
}

/// Rows switched off by name, saved as one comma-separated setting.
enum BodyRows {
    static func shows(_ row: String, _ hidden: String) -> Bool { !hidden.split(separator: ",").contains(where: { $0 == row }) }
    static func setting(_ row: String, on: Bool, _ hidden: String) -> String {
        let rest = hidden.split(separator: ",").map(String.init).filter { $0 != row }
        return (on ? rest : rest + [row]).joined(separator: ",")
    }
    static func binding(_ row: String, _ raw: Binding<String>) -> Binding<Bool> {
        Binding(get: { shows(row, raw.wrappedValue) }, set: { raw.wrappedValue = setting(row, on: $0, raw.wrappedValue) })
    }
}

/// One day's bar.
struct BodyBar: Identifiable, Hashable {
    let id: Date
    let value: Int
    static func week(_ values: [Int], ending day: Date) -> [BodyBar] {
        values.enumerated().map { i, v in BodyBar(id: Calendar.current.date(byAdding: .day, value: i - values.count + 1, to: day) ?? day, value: v) }
    }
}
