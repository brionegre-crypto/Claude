import WidgetKit
import SwiftUI
import AppIntents
import RelevanceKit

/// Watch-face complications: your one thing, next event, and tasks left today.
@main
struct KeelWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        OneThingComplication()
        NextEventComplication()
        TasksLeftComplication()
        CountdownComplication()
        BodyComplication()
        WaterComplication()
        MedsCard()
        StrengthCard()
        RoutineCard()
        BedtimeCard()           // ten: the most one bundle can list directly
    }
}

private let accent = Color(red: 0.36, green: 0.42, blue: 0.98)

struct WatchEntry: TimelineEntry {
    let date: Date
    let payload: WatchPayload
    var nextEvent: WatchPayload.EventRow? { payload.events.first { $0.end > date } }
}

struct WatchProvider: TimelineProvider {
    let kind: String

    static func load() -> WatchPayload {
        guard let data = UserDefaults(suiteName: "group.com.briangreenejr.keel")?.data(forKey: "watch.payload"),
              let p = WatchCoding.decode(WatchPayload.self, data) else { return WatchPayload() }
        return p
    }

    func placeholder(in context: Context) -> WatchEntry {
        WatchEntry(date: Date(), payload: WatchPayload(nextThing: "Approve Q4 roadmap",
                                                       tasks: [.init(id: UUID(), title: "Call dentist", due: nil, hasTime: false, priority: 1)],
                                                       events: [.init(title: "Standup", start: Date().addingTimeInterval(1_800), end: Date().addingTimeInterval(3_600))]))
    }
    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : WatchEntry(date: Date(), payload: Self.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        let p = Self.load()
        var dates = (0..<8).map { Date().addingTimeInterval(Double($0) * 900) }
        // The strength card changes the moment your rest is over.
        if kind == "KeelWatchStrength", let r = WatchLiftNow.load()?.restEnds, r > Date() { dates = (dates + [r]).sorted() }
        completion(Timeline(entries: dates.map { WatchEntry(date: $0, payload: p) }, policy: .after(Date().addingTimeInterval(7_200))))
    }

    /// When this card matters, so the Smart Stack can bring it up. Switched off in Choose what shows on the Watch.
    func relevance() async -> WidgetRelevance<Void> {
        guard WatchCards.isOn(kind) else { return WidgetRelevance([]) }
        let p = Self.load(), lift = WatchLiftNow.load()
        let water = (p.water ?? .blank()).with(WatchTaps.load())
        var out = WatchCards.windows(kind, p, lift: lift, water: water).map { w in
            WidgetRelevanceAttribute<Void>(context: .date(range: w.from...w.to, kind: w.important ? .scheduled : .informational))
        }
        if kind == "KeelWatchStrength", lift != nil { out.insert(WidgetRelevanceAttribute<Void>(context: .fitness(.workoutActive)), at: 0) }
        if kind == "KeelWatchBody" { out.append(WidgetRelevanceAttribute<Void>(context: .sleep(.wakeup))) }
        if kind == "KeelWatchBedtime" { out.append(WidgetRelevanceAttribute<Void>(context: .sleep(.bedtime))) }
        return WidgetRelevance(out)
    }
}

struct OneThingComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchOneThing", provider: WatchProvider(kind: "KeelWatchOneThing")) { entry in
            OneThingFace(entry: entry).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Just One Thing")
        .description("Your best next step.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

struct OneThingFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryInline:
            Text(entry.payload.nextThing.map { "◆ \($0)" } ?? "Nothing urgent")
        default:
            if let end = entry.payload.focusEndsAt, end > entry.date {
                VStack(alignment: .leading, spacing: 1) {
                    Text("FOCUSING").font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                    Text(timerInterval: entry.date...end, countsDown: true).font(.title2.weight(.semibold)).monospacedDigit()
                }
            } else {
              VStack(alignment: .leading, spacing: 1) {
                Text("ONE THING").font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                Text(entry.payload.nextThing ?? "Nothing urgent").font(.headline).lineLimit(2)
              }
            }
        }
    }
}

struct NextEventComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchNextEvent", provider: WatchProvider(kind: "KeelWatchNextEvent")) { entry in
            NextEventFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://calendar"))
        }
        .configurationDisplayName("Next Event")
        .description("Countdown to what's next.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct NextEventFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if let e = entry.nextEvent {
            switch family {
            case .accessoryInline:
                Text("\(e.title) \(e.start, style: .relative)")
            case .accessoryCorner:
                Image(systemName: "calendar")
                    .widgetLabel { Text(e.start, style: .time) }
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.title).font(.headline).lineLimit(1)
                    Text(e.start, style: .time).font(.caption)
                    Text(e.start, style: .relative).font(.caption2).foregroundStyle(.secondary)
                }
            }
        } else {
            Text("No more events").font(.caption)
        }
    }
}

struct TasksLeftComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchTasksLeft", provider: WatchProvider(kind: "KeelWatchTasksLeft")) { entry in
            TasksLeftFace(entry: entry).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Tasks Left")
        .description("How many tasks are left today.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

struct TasksLeftFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let left = entry.payload.tasks.count
        switch family {
        case .accessoryCorner:
            Image(systemName: "checklist").widgetLabel { Text("\(left) left") }
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text("\(left)").font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("left").font(.system(size: 9))
                }
            }
        }
    }
}

struct CountdownComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchCountdown", provider: WatchProvider(kind: "KeelWatchCountdown")) { entry in
            CountdownFace(entry: entry).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Countdown")
        .description("Days until your next big date.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct CountdownFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if let c = entry.payload.countdowns?.first(where: { $0.date >= Calendar.current.startOfDay(for: entry.date) }) {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: entry.date), to: Calendar.current.startOfDay(for: c.date)).day ?? 0
            switch family {
            case .accessoryInline: Text("\(c.emoji) \(days)d \(c.title)")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) { Text(c.emoji).font(.system(size: 12)); Text("\(days)").font(.system(size: 18, weight: .bold, design: .rounded)) }
                }
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(c.emoji) \(c.title)").font(.headline).lineLimit(1)
                    Text(days == 0 ? "Today!" : "\(days) days to go").font(.caption)
                }
            }
        } else {
            Text("No countdowns").font(.caption2)
        }
    }
}


/// Tide on your watch face (with Swell and Anchor in the bigger sizes).
struct BodyComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchBody", provider: WatchProvider(kind: "KeelWatchBody")) { entry in
            BodyFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://body"))
        }
        .configurationDisplayName("Tide")
        .description("How recovered you are, with today's effort and last night's sleep.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct BodyFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    private let tideColor = Color(red: 0.16, green: 0.62, blue: 0.80)
    var body: some View {
        let b = entry.payload.body.flatMap { Calendar.current.isDateInToday($0.day) ? $0 : nil }
        let tide = b?.tide
        switch family {
        case .accessoryInline:
            Text(tide.map { "Tide \($0)% · Swell \(b?.swell ?? 0)" } ?? "Tide –")
        case .accessoryCorner:
            Image(systemName: "water.waves").widgetLabel { Text(tide.map { "Tide \($0)%" } ?? "Tide") }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("Tide \(tide.map { "\($0)%" } ?? "–")").font(.headline).foregroundStyle(tideColor)
                Text("Swell \(b?.swell ?? 0) · Anchor \(b?.anchor.map { "\($0)" } ?? "–")").font(.caption2)
                if let bed = b?.bedtime { Text("Bed by \(bed.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary) }
            }
        default:
            Gauge(value: Double(tide ?? 0), in: 0...100) {
                Image(systemName: "water.waves")
            } currentValueLabel: {
                Text(tide.map { "\($0)" } ?? "–")
            }
            .gaugeStyle(.accessoryCircular)
            .tint(tideColor)
        }
    }
}

/// Today's water on your watch face. Tap it to log a drink.
struct WaterComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchWater", provider: WatchProvider(kind: "KeelWatchWater")) { entry in
            WaterFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://water"))
        }
        .configurationDisplayName("Water")
        .description("How much you've had today, and how much is left.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct WaterFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    private let ink = Color(red: 0.25, green: 0.72, blue: 0.95)
    var body: some View {
        let w = (entry.payload.water ?? .blank(now: entry.date)).with(WatchTaps.load(), now: entry.date)
        switch family {
        case .accessoryInline:
            Text("Water \(w.text(w.total)) of \(w.text(w.goal))")
        case .accessoryCorner:
            Image(systemName: "drop.fill").widgetLabel { Gauge(value: w.share) { Text("Water") }.tint(ink) }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Water", systemImage: "drop.fill").font(.caption2.weight(.semibold)).foregroundStyle(ink)
                    Text("\(w.text(w.total)) of \(w.text(w.goal))").font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Gauge(value: w.share) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity).tint(ink)
                }
                Button(intent: AddWaterIntent()) { Image(systemName: "plus").font(.headline) }
                    .buttonStyle(.bordered).buttonBorderShape(.circle).tint(ink)
                    .accessibilityLabel("Add \(w.sizes.first?.label ?? "a glass") of water")
            }
        default:
            Gauge(value: w.share) { Image(systemName: "drop.fill") } currentValueLabel: { Text("\(Int((w.share * 100).rounded()))") }
                .gaugeStyle(.accessoryCircularCapacity).tint(ink)
        }
    }
}

/// One glass, straight from the Smart Stack or watch face. The Watch counts it at once; the iPhone hears when Keel on
/// the Watch next runs.
struct AddWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a glass of water"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        let w = WatchProvider.load().water ?? .blank()
        let row = WatchWater.Row(kind: "water", at: Date(), ml: w.sizes.first?.ml ?? 240, caffeine: 0)
        var taps = WatchTaps.load()
        taps.added.append(row)
        taps.save()
        WatchOutbox.add(.logDrink(row))
        WidgetCenter.shared.reloadTimelines(ofKind: "KeelWatchWater")
        return .result()
    }
}

// MARK: - Smart Stack cards

/// The dose that's due, or the next one today. Tap to mark it taken.
struct MedsCard: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchMeds", provider: WatchProvider(kind: "KeelWatchMeds")) { entry in
            MedsFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://meds"))
        }
        .configurationDisplayName("Meds")
        .description("The dose that's due, or the next one today.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

struct MedsFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let m = WatchCards.nextMed(entry.payload, now: entry.date)
        let at = m.flatMap { Calendar.current.date(bySettingHour: $0.slot / 60 % 24, minute: $0.slot % 60, second: 0, of: entry.date) }
        if family == .accessoryInline {
            Text(m.map { "\($0.name) \(at?.formatted(date: .omitted, time: .shortened) ?? "")" } ?? "No meds due").privacySensitive()
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Label("Meds", systemImage: "pills.fill").font(.caption2.weight(.semibold)).foregroundStyle(.mint)
                if let m, let at {
                    Text(m.name).font(.headline).lineLimit(1).privacySensitive()
                    Text(at <= entry.date ? "Due since \(at.formatted(date: .omitted, time: .shortened))" : "At \(at.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text((entry.payload.meds ?? []).isEmpty ? "None set up" : "All done today").font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The set you're on, or your rest counting down.
struct StrengthCard: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchStrength", provider: WatchProvider(kind: "KeelWatchStrength")) { entry in
            StrengthFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://strength"))
        }
        .configurationDisplayName("Strength")
        .description("Your next set and rest timer during a workout.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

struct StrengthFace: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family
    private let ink = Color(red: 0.98, green: 0.52, blue: 0.36)
    var body: some View {
        let now = WatchLiftNow.load(now: entry.date)
        let spot = now.flatMap { $0.lift.next(from: $0.move) }
        if family == .accessoryInline {
            Text(now.map { "\($0.lift.name) \($0.lift.done)/\($0.lift.total)" } ?? "Strength")
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Label(now?.lift.name ?? "Strength", systemImage: "dumbbell.fill").font(.caption2.weight(.semibold)).foregroundStyle(ink).lineLimit(1)
                if let now, let spot {
                    let m = now.lift.moves[spot.move]
                    if let r = now.restEnds, r > entry.date {
                        Text(timerInterval: entry.date...r, countsDown: true).font(.title3.weight(.semibold)).monospacedDigit()
                        Text("Next: \(m.name)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text(m.name).font(.headline).lineLimit(1)
                        Text("Set \(spot.set + 1) of \(m.sets.count) · \(now.lift.text(m.sets[spot.set], in: m))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                } else {
                    Text(now == nil ? "Start a workout" : "All sets done").font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct RoutineCard: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchRoutine", provider: WatchProvider(kind: "KeelWatchRoutine")) { entry in
            RoutineFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://routines"))
        }
        .configurationDisplayName("Routine")
        .description("The routine that's on now, or the next one today.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct RoutineFace: View {
    let entry: WatchEntry
    var body: some View {
        let r = WatchCards.nextRoutine(entry.payload, now: entry.date)
        let start = r?.startMinute.flatMap { Calendar.current.date(bySettingHour: $0 / 60 % 24, minute: $0 % 60, second: 0, of: entry.date) }
        VStack(alignment: .leading, spacing: 1) {
            Label("Routine", systemImage: "list.number").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
            if let r, let start {
                Text(r.name).font(.headline).lineLimit(1)
                Text((start <= entry.date ? "Now" : start.formatted(date: .omitted, time: .shortened)) + " · \(r.steps.count) steps\(r.isChecklist ? "" : ", \(r.totalMinutes) min")")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text("None left today").font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BedtimeCard: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchBedtime", provider: WatchProvider(kind: "KeelWatchBedtime")) { entry in
            BedtimeFace(entry: entry).containerBackground(for: .widget) { Color.clear }.widgetURL(URL(string: "keelwatch://body"))
        }
        .configurationDisplayName("Bedtime")
        .description("When to be in bed tonight, and how much sleep you need.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct BedtimeFace: View {
    let entry: WatchEntry
    var body: some View {
        let b = entry.payload.body.flatMap { Calendar.current.isDate($0.day, inSameDayAs: entry.date) ? $0 : nil }
        VStack(alignment: .leading, spacing: 1) {
            Label("Bedtime", systemImage: "bed.double.fill").font(.caption2.weight(.semibold)).foregroundStyle(Color(red: 0.55, green: 0.53, blue: 0.96))
            if let bed = b?.bedtime {
                Text("Bed by \(bed.formatted(date: .omitted, time: .shortened))").font(.headline).lineLimit(1)
                if let need = entry.payload.bodyMore?.needTonight, need > 0 { Text("You need \(WatchBody.time(need)) tonight").font(.caption2).foregroundStyle(.secondary) }
            } else {
                Text("Shows once Body knows your sleep").font(.caption).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
