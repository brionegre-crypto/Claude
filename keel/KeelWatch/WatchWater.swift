import SwiftUI
import WatchKit
import Charts
import WidgetKit

// Water on your wrist: how much you've had, one tap to add a glass, other drinks, and undo. Taps count straight away,
// and reach the iPhone (and Apple Health) when it's next in range.

enum BodyInk {
    static let tide = Color(red: 0.16, green: 0.62, blue: 0.80)
    static let swell = Color(red: 0.98, green: 0.52, blue: 0.36)
    static let anchor = Color(red: 0.55, green: 0.53, blue: 0.96)
    static let water = Color(red: 0.25, green: 0.72, blue: 0.95)
}

struct WaterPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        let w = store.water
        List {
            top(w).listRowBackground(Color.clear)
            Section {
                ForEach(w.sizes.prefix(3), id: \.self) { s in
                    Button { store.drink("water", ml: s.ml) } label: { Label(s.label, systemImage: "plus") }.tint(BodyInk.water)
                        .accessibilityLabel("Add \(s.label) of water")
                }
                NavigationLink { WaterAmountPage() } label: { Label("Another amount", systemImage: "digitalcrown.horizontal.arrow.clockwise") }
                if !w.kinds.isEmpty { NavigationLink { OtherDrinksPage() } label: { Label("Coffee, tea and more", systemImage: "cup.and.saucer") } }
            }
            if w.caffeine > 0 || w.cutoff != nil {
                Section("Caffeine") {
                    LabeledContent("Today", value: "\(w.caffeine) mg")
                    if let c = w.cutoff { Text(Date() < c ? "Last one by \(c.formatted(date: .omitted, time: .shortened)) for a good night." : "Past tonight's cut-off. Decaf from here.").font(.caption2).foregroundStyle(.secondary) }
                }
            }
            if !w.drinks.isEmpty || w.otherML > 0 {
                Section("Today") {
                    ForEach(w.drinks.reversed()) { d in
                        HStack {
                            Text(name(d, w))
                            Spacer()
                            Text(d.at.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                        }
                        .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { store.undoDrink(d.id) } }
                    }
                    if w.otherML > 0 { LabeledContent(w.sources.isEmpty ? "Other apps" : w.sources.joined(separator: ", "), value: w.text(w.otherML)) }
                    if let last = w.drinks.last { Button("Undo last", systemImage: "arrow.uturn.backward") { store.undoDrink(last.id) } }
                }
            }
            if w.week.contains(where: { $0 > 0 }) { Section("Last 7 days") { WaterWeek(water: w) } }
            if !w.reasons.isEmpty { Section("Why today's goal is higher") { ForEach(w.reasons, id: \.self) { Text($0).font(.caption2) } } }
        }
        .navigationTitle("Water")
    }

    private func top(_ w: WatchWater) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(BodyInk.water.opacity(0.22), lineWidth: 11)
                Circle().trim(from: 0, to: w.share).stroke(BodyInk.water, style: StrokeStyle(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(w.text(w.total)).font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    Text("of \(w.text(w.goal))").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 118, height: 118)
            .animation(.snappy, value: w.total)
            Text(w.left == 0 ? "Goal reached" : "\(w.text(w.left)) to go").font(.caption).foregroundStyle(w.left == 0 ? BodyInk.water : .secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Water: \(w.text(w.total)) of \(w.text(w.goal))")
    }

    private func name(_ d: WatchWater.Row, _ w: WatchWater) -> String {
        d.kind == "water" ? w.text(d.ml) : w.kinds.first(where: { $0.kind == d.kind })?.label ?? d.kind.capitalized
    }
}

/// Turn the Digital Crown to the amount you drank.
struct WaterAmountPage: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("watch.water.amount") private var last = 0.0
    @State private var amount = 0.0

    var body: some View {
        let ounces = store.water.ounces
        let unit = ounces ? "oz" : "ml"
        VStack(spacing: 8) {
            Text("\(Int(amount)) \(unit)").font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().foregroundStyle(BodyInk.water)
                .focusable()
                .digitalCrownRotation($amount, from: ounces ? 1 : 50, through: ounces ? 64 : 2_000, by: ounces ? 1 : 25, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            Text("Turn the crown").font(.caption2).foregroundStyle(.secondary)
            Button("Add") {
                last = amount
                store.drink("water", ml: ounces ? Int((amount * 29.5735).rounded()) : Int(amount))
                dismiss()
            }
            .buttonStyle(.borderedProminent).tint(BodyInk.water)
        }
        .navigationTitle("Amount")
        .onAppear { amount = last > 0 ? last : ounces ? 12 : 350 }
    }
}

struct OtherDrinksPage: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List(store.water.kinds, id: \.kind) { k in
            Button { store.drink(k.kind, ml: k.ml, caffeine: k.caffeine); dismiss() } label: {
                HStack {
                    Image(systemName: k.icon).frame(width: 24)
                    Text(k.label)
                    Spacer()
                    Text("\(k.caffeine) mg").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Drinks")
    }
}

private struct WaterWeek: View {
    let water: WatchWater
    var body: some View {
        let cal = Calendar.current
        Chart {
            ForEach(Array(water.week.enumerated()), id: \.offset) { i, ml in
                let day = cal.date(byAdding: .day, value: i - water.week.count + 1, to: water.day) ?? water.day
                BarMark(x: .value("Day", day, unit: .day), y: .value("Water", ml)).foregroundStyle(BodyInk.water).cornerRadius(3)
            }
            RuleMark(y: .value("Goal", water.baseGoal)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true) } }
        .frame(height: 80)
        .accessibilityLabel("Water logged in Keel over the last 7 days")
    }
}

// MARK: - What shows on the Watch

/// Rows you've switched off, kept on the Watch.
enum WatchShow {
    static let homeKey = "watch.hidden.home", bodyKey = "watch.hidden.body"
    static let home = ["How are you?", "Body", "Water", "Workout", "Strength", "Today", "Calendar", "Inbox", "Habits", "Focus", "Ask Keel", "Capture", "Breathe", "Smart alarm", "Routines",
                       "Need a boost?", "Food", "Keep in touch", "Promises", "Awaiting reply", "Countdowns", "Projects", "Meds", "Momentum", "Deliveries", "Subscriptions", "Mood",
                       "World clock", "Day in review"]
    static let body = ["Right now", "Recovery", "Effort", "Sleep", "Vital signs", "Stress", "Last 7 days", "Energy left", "Today's workout", "Water", "Breathe", "Meds", "Smart alarm"]

    static func shows(_ row: String, _ hidden: String) -> Bool { !hidden.split(separator: ",").contains(where: { $0 == row }) }
    static func setting(_ row: String, on: Bool, _ hidden: String) -> String {
        let rest = hidden.split(separator: ",").map(String.init).filter { $0 != row }
        return (on ? rest : rest + [row]).joined(separator: ",")
    }
}

struct WatchShowPage: View {
    @AppStorage(WatchShow.homeKey) private var home = ""
    @AppStorage(WatchShow.bodyKey) private var bodyRows = ""
    @AppStorage(WatchCards.offKey, store: UserDefaults(suiteName: BodyScores.group)) private var cards = ""
    var body: some View {
        List {
            Section("First screen") { ForEach(WatchShow.home, id: \.self) { toggle($0, $home) } }
            Section("Body") { ForEach(WatchShow.body, id: \.self) { toggle($0, $bodyRows) } }
            Section {
                ForEach(WatchCards.all, id: \.kind) { c in
                    Toggle(c.name, isOn: Binding(get: { WatchShow.shows(c.kind, cards) }, set: { on in
                        cards = WatchShow.setting(c.kind, on: on, cards)
                        WidgetCenter.shared.invalidateRelevance(ofKind: c.kind)
                    }))
                }
            } header: { Text("Smart Stack") } footer: { Text("Cards that may move up your Smart Stack when they matter. Your Watch decides which to show.") }
        }
        .navigationTitle("What shows")
    }
    private func toggle(_ row: String, _ raw: Binding<String>) -> some View {
        Toggle(row, isOn: Binding(get: { WatchShow.shows(row, raw.wrappedValue) }, set: { raw.wrappedValue = WatchShow.setting(row, on: $0, raw.wrappedValue) }))
    }
}
