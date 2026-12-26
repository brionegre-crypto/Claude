import WidgetKit
import SwiftUI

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
    }
}

private let accent = Color(red: 0.36, green: 0.42, blue: 0.98)

struct WatchEntry: TimelineEntry {
    let date: Date
    let payload: WatchPayload
    var nextEvent: WatchPayload.EventRow? { payload.events.first { $0.end > date } }
}

struct WatchProvider: TimelineProvider {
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
        let entries = (0..<8).map { WatchEntry(date: Date().addingTimeInterval(Double($0) * 900), payload: p) }
        completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(7_200))))
    }
}

struct OneThingComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchOneThing", provider: WatchProvider()) { entry in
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
            VStack(alignment: .leading, spacing: 1) {
                Text("ONE THING").font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                Text(entry.payload.nextThing ?? "Nothing urgent").font(.headline).lineLimit(2)
            }
        }
    }
}

struct NextEventComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelWatchNextEvent", provider: WatchProvider()) { entry in
            NextEventFace(entry: entry).containerBackground(for: .widget) { Color.clear }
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
        StaticConfiguration(kind: "KeelWatchTasksLeft", provider: WatchProvider()) { entry in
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
        StaticConfiguration(kind: "KeelWatchCountdown", provider: WatchProvider()) { entry in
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
        StaticConfiguration(kind: "KeelWatchBody", provider: WatchProvider()) { entry in
            BodyFace(entry: entry).containerBackground(for: .widget) { Color.clear }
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
        StaticConfiguration(kind: "KeelWatchWater", provider: WatchProvider()) { entry in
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
            VStack(alignment: .leading, spacing: 2) {
                Label("Water", systemImage: "drop.fill").font(.caption2.weight(.semibold)).foregroundStyle(ink)
                Text("\(w.text(w.total)) of \(w.text(w.goal))").font(.headline).monospacedDigit()
                Gauge(value: w.share) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity).tint(ink)
            }
        default:
            Gauge(value: w.share) { Image(systemName: "drop.fill") } currentValueLabel: { Text("\(Int((w.share * 100).rounded()))") }
                .gaugeStyle(.accessoryCircularCapacity).tint(ink)
        }
    }
}
