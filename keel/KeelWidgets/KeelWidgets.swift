import WidgetKit
import SwiftUI
#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import AppIntents

@main
struct KeelWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        NextEventWidget()
        CountdownWidget()
        TasksCheckWidget()
        HabitsCheckWidget()
        MedsWidget()
        MomentumWidget()
        GroceriesWidget()
        TonightWidget()
        LevelWidget()
        InboxWidget()
        NotesWidget()
        BodyWidget()
        VoyageWidget()
        #if !targetEnvironment(macCatalyst)
        DayLiveActivity()       // Live Activities and Control Center are iPhone-only
        FocusLiveActivity()
        MeetingLiveActivity()
        CaptureControl()
        FocusControl()
        StartNowControl()
        VoiceNoteControl()
        CaptainControl()
        #endif
    }
}

private let accent = Color(red: 0.36, green: 0.42, blue: 0.98)
private let focusColor = Color(red: 0.42, green: 0.36, blue: 0.95)

private extension Color {
    init(hex: String) {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x5B8DEF
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

// MARK: - Timeline

struct KeelEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var upcoming: [WidgetSnapshot.Event] { snapshot.events.filter { $0.end > date } }
}

struct KeelProvider: TimelineProvider {
    func placeholder(in context: Context) -> KeelEntry { KeelEntry(date: Date(), snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (KeelEntry) -> Void) {
        completion(KeelEntry(date: Date(), snapshot: context.isPreview ? .sample : (WidgetSnapshot.load() ?? .sample)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KeelEntry>) -> Void) {
        let snap = WidgetSnapshot.load() ?? WidgetSnapshot()
        // A fresh entry every 15 minutes so "next event" rolls forward even if Keel isn't opened,
        // plus one right at midnight so a new day never shows yesterday's ticks and counts.
        var times = (0..<8).map { Date().addingTimeInterval(Double($0) * 900) }
        if let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())),
           midnight < times.last! { times.append(midnight); times.sort() }
        let entries = times.map { KeelEntry(date: $0, snapshot: snap.forDay(of: $0)) }
        completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(7_200))))
    }
}

// MARK: - Today widget ("Just One Thing" + what's next)

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelToday", provider: KeelProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [accent.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://today"))
        }
        .configurationDisplayName("Just One Thing")
        .description("Your single best next step, and what's coming up.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(entry.snapshot.nextThing.map { "◆ \($0)" } ?? "Nothing urgent")
        case .accessoryCircular:
            let total = max(1, entry.snapshot.tasksLeftToday + entry.snapshot.tasksDoneToday)
            Gauge(value: Double(entry.snapshot.tasksDoneToday), in: 0...Double(total)) {
                Image(systemName: "checkmark")
            } currentValueLabel: {
                Text("\(entry.snapshot.tasksLeftToday)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("ONE THING").font(.caption2.weight(.semibold))
                Text(entry.snapshot.nextThing ?? "Nothing urgent").font(.headline).lineLimit(2)
            }
        case .systemMedium:
            HStack(alignment: .top, spacing: 14) {
                oneThing
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("UP NEXT").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    if entry.upcoming.isEmpty { Text("Clear calendar").font(.caption).foregroundStyle(.secondary) }
                    ForEach(entry.upcoming.prefix(3), id: \.self) { e in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(hex: e.colorHex)).frame(width: 3, height: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(e.title).font(.caption.weight(.semibold)).lineLimit(1)
                                Text(e.start, style: .time).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            oneThing
        }
    }

    private var oneThing: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("JUST ONE THING").font(.caption2.weight(.bold)).foregroundStyle(accent)
            Text(entry.snapshot.nextThing ?? "Nothing urgent. Enjoy the space.")
                .font(.system(.headline, design: .rounded)).lineLimit(3)
            if let step = entry.snapshot.nextThingStep {
                Text("Start: \(step)").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Text("\(entry.snapshot.tasksLeftToday) left today").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Next event widget

struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelNextEvent", provider: KeelProvider()) { entry in
            NextEventView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(NextEventView.joinLink(entry) ?? URL(string: "com.keel.app://calendar"))
        }
        .configurationDisplayName("Next Event")
        .description("A countdown to what's next, so time doesn't sneak up on you.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct NextEventView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    /// Within 15 minutes of a video meeting, tapping the widget joins the call.
    static func joinLink(_ entry: KeelEntry) -> URL? {
        guard let e = entry.upcoming.first, let link = e.joinURL, e.start.timeIntervalSince(entry.date) < 900,
              let q = link.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "com.keel.app://join?url=\(q)")
    }

    var body: some View {
        if let e = entry.upcoming.first {
            switch family {
            case .accessoryInline:
                Text("\(e.title) \(e.start, style: .relative)")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.title).font(.headline).lineLimit(1)
                    Text(e.start, style: .time).font(.caption)
                    Text(e.start, style: .relative).font(.caption2)
                }
            default:
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEXT").font(.caption2.weight(.bold)).foregroundStyle(Color(hex: e.colorHex))
                    Text(e.title).font(.system(.headline, design: .rounded)).lineLimit(3)
                    Spacer(minLength: 0)
                    Text(e.start, style: .relative).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(Color(hex: e.colorHex))
                    if Self.joinLink(entry) != nil {
                        Label("Tap to join", systemImage: "video.fill").font(.caption.weight(.semibold)).foregroundStyle(Color(hex: e.colorHex))
                    } else {
                        Text(e.start, style: .time).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Nothing else on your calendar today").font(.caption).foregroundStyle(.secondary)
        }
    }
}

#if !targetEnvironment(macCatalyst)
// MARK: - Focus Live Activity (Lock Screen + Dynamic Island)

struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "moon.zzz.fill").font(.title2).foregroundStyle(focusColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Focusing").font(.headline)
                    if let t = context.state.taskTitle { Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Text(timerInterval: Date()...max(Date(), context.state.endsAt), countsDown: true)
                    .font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 110)
            }
            .padding()
            .overlay(alignment: .bottom) { FocusMusicStrip(state: context.state).padding(.horizontal).padding(.bottom, 6) }
            .padding(.bottom, context.state.music == nil ? 0 : 30)
            .activityBackgroundTint(Color.black.opacity(0.6))
            .widgetURL(URL(string: "com.keel.app://focus"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Focus", systemImage: "moon.zzz.fill").foregroundStyle(focusColor)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: Date()...max(Date(), context.state.endsAt), countsDown: true)
                        .monospacedDigit().frame(maxWidth: 70)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        Text(context.state.taskTitle ?? "Deep work. Everything else can wait.").font(.caption).lineLimit(1)
                        FocusMusicStrip(state: context.state)
                    }
                }
            } compactLeading: {
                Image(systemName: "moon.zzz.fill").foregroundStyle(focusColor)
            } compactTrailing: {
                Text(timerInterval: Date()...max(Date(), context.state.endsAt), countsDown: true)
                    .monospacedDigit().frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "moon.zzz.fill").foregroundStyle(focusColor)
            }
            .widgetURL(URL(string: "com.keel.app://focus"))
        }
    }
}

/// The song and play/pause/skip, when Apple Music is playing during focus.
private struct FocusMusicStrip: View {
    let state: FocusActivityAttributes.ContentState
    var body: some View {
        if let song = state.music {
            HStack(spacing: 10) {
                Image(systemName: "music.note").font(.caption).foregroundStyle(focusColor)
                Text(song).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button(intent: FocusMusicPlayPauseIntent()) { Image(systemName: state.musicPlaying == true ? "pause.fill" : "play.fill") }
                    .buttonStyle(.plain).accessibilityLabel(state.musicPlaying == true ? "Pause music" : "Play music")
                Button(intent: FocusMusicNextIntent()) { Image(systemName: "forward.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Next song")
            }
            .font(.callout)
        }
    }
}

// MARK: - Meeting Live Activity: time left, Join, recording dot

private let meetingColor = Color(red: 0.95, green: 0.55, blue: 0.25)

struct MeetingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeetingActivityAttributes.self) { context in
            let s = context.state
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: s.recording ? "record.circle" : "person.2.fill")
                        .font(.title3).foregroundStyle(s.recording ? .red : meetingColor)
                        .symbolEffect(.pulse, isActive: s.recording)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.title).font(.headline).lineLimit(1)
                        Text(s.recording ? "Recording · Keel is taking notes" : context.attributes.isAdHoc ? "Paused · tap to resume" : (Date() < s.start ? "Starts \(s.start.formatted(date: .omitted, time: .shortened))" : "In progress"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        if s.recording, let since = s.since {
                            Text(timerInterval: since...since.addingTimeInterval(24 * 3600), countsDown: false)
                                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                                .multilineTextAlignment(.trailing).frame(maxWidth: 96).foregroundStyle(.red)
                            Text("recorded").font(.caption2).foregroundStyle(.secondary)
                        } else if !context.attributes.isAdHoc {
                            Text(timerInterval: Date()...max(Date(), s.end), countsDown: true)
                                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                                .multilineTextAlignment(.trailing).frame(maxWidth: 96)
                            Text("left").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if !context.attributes.isAdHoc {
                    ProgressView(timerInterval: s.start...max(s.start.addingTimeInterval(60), s.end), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(meetingColor)
                }
                HStack(spacing: 8) {
                    if let join = context.attributes.joinDeepLink {
                        Link(destination: join) {
                            Label("Join \(context.attributes.service ?? "call")", systemImage: "video.fill")
                                .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(meetingColor, in: Capsule()).foregroundStyle(.white)
                        }
                    }
                    if !s.recording, let rec = URL(string: "com.keel.app://record") {
                        Link(destination: rec) {
                            Label(context.attributes.isAdHoc ? "Resume recording" : "Record notes", systemImage: "mic.fill")
                                .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(.white.opacity(0.15), in: Capsule())
                        }
                    }
                }
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.6))
            .widgetURL(URL(string: s.recording || context.attributes.isAdHoc ? "com.keel.app://record" : "com.keel.app://calendar"))
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.title, systemImage: s.recording ? "record.circle" : "person.2.fill")
                        .font(.caption).lineLimit(1).foregroundStyle(s.recording ? .red : meetingColor)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if s.recording, let since = s.since {
                        Text(timerInterval: since...since.addingTimeInterval(24 * 3600), countsDown: false)
                            .monospacedDigit().frame(maxWidth: 70).foregroundStyle(.red)
                    } else {
                        Text(timerInterval: Date()...max(Date(), s.end), countsDown: true)
                            .monospacedDigit().frame(maxWidth: 70)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if let join = context.attributes.joinDeepLink {
                            Link(destination: join) { Label("Join", systemImage: "video.fill").font(.caption.weight(.semibold)) }
                        }
                        Spacer()
                        if !s.recording, let rec = URL(string: "com.keel.app://record") {
                            Link(destination: rec) { Label("Record notes", systemImage: "mic.fill").font(.caption.weight(.semibold)) }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: s.recording ? "record.circle" : "person.2.fill").foregroundStyle(s.recording ? .red : meetingColor)
            } compactTrailing: {
                if s.recording, let since = s.since {
                    Text(timerInterval: since...since.addingTimeInterval(24 * 3600), countsDown: false)
                        .monospacedDigit().frame(maxWidth: 44).foregroundStyle(.red)
                } else {
                    Text(timerInterval: Date()...max(Date(), s.end), countsDown: true)
                        .monospacedDigit().frame(maxWidth: 44)
                }
            } minimal: {
                Image(systemName: s.recording ? "record.circle" : "person.2.fill").foregroundStyle(s.recording ? .red : meetingColor)
            }
            .widgetURL(URL(string: s.recording || context.attributes.isAdHoc ? "com.keel.app://record" : "com.keel.app://calendar"))
        }
    }
}

// MARK: - Control Center / Lock Screen / Action button controls

struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KeelCapture") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "com.keel.app://capture")!)) {
                Label("Capture", systemImage: "plus.circle")
            }
        }
        .displayName("Keel Capture")
        .description("Jot down a task in one tap.")
    }
}

struct FocusControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KeelFocus") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "com.keel.app://focus")!)) {
                Label("Focus", systemImage: "moon.zzz.fill")
            }
        }
        .displayName("Keel Focus")
        .description("Start a focus session.")
    }
}

#endif

#if !targetEnvironment(macCatalyst)
struct VoiceNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KeelVoiceNote") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "com.keel.app://voice")!)) { Label("Voice Note", systemImage: "mic.fill") }
        }
        .displayName("Keel Voice Note")
        .description("Talk and it becomes a tidy note.")
    }
}

/// The Captain from anywhere: Control Center, the Lock Screen, or the Action button.
struct CaptainControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KeelCaptain") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "com.keel.app://captain")!)) { Label("The Captain", systemImage: "steeringwheel") }
        }
        .displayName("Ask the Captain")
        .description("Your plan, your next step, or anything on your mind, from anywhere.")
    }
}

struct StartNowControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "KeelStartNow") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "com.keel.app://nownext")!)) {
                Label("Start Now", systemImage: "timer")
            }
        }
        .displayName("Start Next Task")
        .description("Starts your next task with a countdown.")
    }
}
#endif

// MARK: - Countdown widget

struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelCountdown", provider: KeelProvider()) { entry in
            CountdownView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [accent.opacity(0.2), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://today"))
        }
        .configurationDisplayName("Countdown")
        .description("Days until the next big date.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct CountdownView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if let c = entry.snapshot.countdowns?.first(where: { $0.date >= Calendar.current.startOfDay(for: entry.date) }) {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: entry.date), to: Calendar.current.startOfDay(for: c.date)).day ?? 0
            switch family {
            case .accessoryInline:
                Text("\(c.emoji) \(days)d · \(c.title)")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(c.emoji) \(c.title)").font(.headline).lineLimit(1)
                    Text(days == 0 ? "Today!" : "\(days) days").font(.caption)
                }
            default:
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.emoji).font(.title)
                    Spacer(minLength: 0)
                    Text(days == 0 ? "Today!" : "\(days)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(accent)
                    if days > 0 { Text(days == 1 ? "day to go" : "days to go").font(.caption).foregroundStyle(.secondary) }
                    Text(c.title).font(.caption.weight(.semibold)).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Add a countdown in Keel").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Interactive: check off tasks and habits right on the Home Screen

struct TasksCheckWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelTasksCheck", provider: KeelProvider()) { entry in
            TasksCheckView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 0.80).opacity(0.16), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://tasks"))
        }
        .configurationDisplayName("Today's Tasks")
        .description("Tap the circle to complete a task without opening Keel.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TasksCheckView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let limit = family == .systemLarge ? 8 : 4
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("TODAY").font(.caption2.weight(.bold)).foregroundStyle(accent)
                Spacer()
                Text("\(entry.snapshot.tasksDoneToday) done · \(entry.snapshot.tasksLeftToday) left").font(.caption2).foregroundStyle(.secondary)
            }
            if entry.snapshot.tasks.isEmpty {
                Spacer()
                Text("All clear for today ✨").font(.headline).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(entry.snapshot.tasks.prefix(limit), id: \.self) { t in
                    HStack(spacing: 8) {
                        if let id = t.id {
                            Button(intent: WidgetCompleteTaskIntent(id: id)) {
                                Image(systemName: "circle").font(.title3).foregroundStyle(priorityColor(t.priority))
                            }
                            .buttonStyle(.plain)
                        }
                        Text(t.title).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 0)
                        if let d = t.due, Calendar.current.dateComponents([.hour, .minute], from: d) != DateComponents(hour: 0, minute: 0) {
                            Text(d, style: .time).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func priorityColor(_ p: Int) -> Color {
        switch p { case 3: .red; case 2: .orange; case 1: .blue; default: .secondary }
    }
}

struct HabitsCheckWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelHabitsCheck", provider: KeelProvider()) { entry in
            HabitsCheckView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [accent.opacity(0.15), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://today"))
        }
        .configurationDisplayName("Habits")
        .description("Tap a habit to mark it done for today.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct HabitsCheckView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let habits = entry.snapshot.habits ?? []
        let cols = family == .systemSmall ? 2 : 4
        VStack(alignment: .leading, spacing: 6) {
            Text("HABITS · \(habits.filter(\.done).count)/\(habits.count)").font(.caption2.weight(.bold)).foregroundStyle(accent)
            if habits.isEmpty {
                Spacer()
                Text("Add a habit stack in Keel").font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: cols), spacing: 6) {
                    ForEach(habits.prefix(cols * 2), id: \.self) { h in
                        Button(intent: WidgetCompleteHabitIntent(id: h.id)) {
                            VStack(spacing: 2) {
                                Image(systemName: h.done ? "checkmark.circle.fill" : h.icon)
                                    .font(.title3).foregroundStyle(h.done ? Color.green : accent)
                                Text(h.name).font(.system(size: 9)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(h.done)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Lock Screen: next med dose and momentum

struct MedsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelMeds", provider: KeelProvider()) { entry in
            MedsWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "com.keel.app://today"))
        }
        .configurationDisplayName("Medication")
        .description("Your next dose, right on the Lock Screen.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .systemSmall])
    }
}

struct MedsWidgetView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        switch family {
        case .accessoryInline:
            if let n = s.nextMed, let at = s.nextMedAt { Text("💊 \(n) \(at, style: .time)") } else { Text("💊 All taken today") }
        case .accessoryCircular:
            VStack(spacing: 0) {
                Image(systemName: "pills.fill")
                Text(s.medsLeftToday.map { $0 == 0 ? "✓" : "\($0)" } ?? "–").font(.headline)
            }
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("NEXT DOSE", systemImage: "pills.fill").font(.caption2.weight(.semibold))
                if let n = s.nextMed, let at = s.nextMedAt {
                    Text(n).font(.headline).lineLimit(1)
                    Text(at, style: .time).font(.caption)
                } else {
                    Text(s.medsLeftToday == nil ? "No meds added" : "All taken today ✓").font(.headline)
                }
                if family == .systemSmall { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MomentumWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelMomentum", provider: KeelProvider()) { entry in
            let m = entry.snapshot.momentum ?? 0
            Gauge(value: Double(m), in: 0...100) { Image(systemName: "bolt.fill") } currentValueLabel: { Text("\(m)") }
                .gaugeStyle(.accessoryCircularCapacity)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(URL(string: "com.keel.app://today"))
        }
        .configurationDisplayName("Momentum")
        .description("Today's momentum score. It only goes up.")
        .supportedFamilies([.accessoryCircular])
    }
}


// MARK: - Groceries (tap to check off)

struct GroceriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelGroceries", provider: KeelProvider()) { entry in
            GroceriesView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 0.80).opacity(0.16), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://groceries"))
        }
        .configurationDisplayName("Groceries")
        .description("Your grocery list. Tap the circle to check something off in the store.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct GroceriesView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let items = entry.snapshot.groceries ?? []
        let limit = family == .systemLarge ? 12 : (family == .systemMedium ? 4 : 4)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("GROCERIES", systemImage: "cart.fill").font(.caption2.weight(.bold)).foregroundStyle(.green)
                Spacer()
                if !items.isEmpty { Text("\(items.count)").font(.caption2).foregroundStyle(.secondary) }
            }
            if items.isEmpty {
                Spacer()
                Text("List is empty").font(.headline).frame(maxWidth: .infinity)
                Text("Say “Add milk to groceries in Keel”").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Spacer()
            } else {
                let cols = family == .systemMedium ? 2 : 1
                let shown = Array(items.prefix(family == .systemMedium ? 8 : limit))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: cols), alignment: .leading, spacing: 5) {
                    ForEach(shown, id: \.self) { t in
                        HStack(spacing: 6) {
                            if let id = t.id {
                                Button(intent: WidgetCompleteTaskIntent(id: id)) {
                                    Image(systemName: "circle").foregroundStyle(.green)
                                }
                                .buttonStyle(.plain)
                            }
                            Text(t.title).font(.subheadline).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Tonight & deadlines

struct TonightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelTonight", provider: KeelProvider()) { entry in
            TonightView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color.indigo.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://tasks"))
        }
        .configurationDisplayName("Tonight & Deadlines")
        .description("What you saved for this evening, and the deadlines coming up.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TonightView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let evening = entry.snapshot.evening ?? []
        let deadlines = entry.snapshot.deadlines ?? []
        HStack(alignment: .top, spacing: 12) {
            if family == .systemMedium || deadlines.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("TONIGHT", systemImage: "moon.stars.fill").font(.caption2.weight(.bold)).foregroundStyle(.indigo)
                    if evening.isEmpty {
                        Text("Nothing saved for tonight").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(evening.prefix(4), id: \.self) { t in
                            HStack(spacing: 6) {
                                if let id = t.id {
                                    Button(intent: WidgetCompleteTaskIntent(id: id)) { Image(systemName: "circle").foregroundStyle(.indigo) }.buttonStyle(.plain)
                                }
                                Text(t.title).font(.subheadline).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !deadlines.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("DEADLINES", systemImage: "flag.fill").font(.caption2.weight(.bold)).foregroundStyle(.red)
                    ForEach(deadlines.prefix(4), id: \.self) { t in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(t.title).font(.subheadline).lineLimit(1)
                            if let d = t.due { Text(daysLeft(d)).font(.caption2).foregroundStyle(daysUntil(d) <= 1 ? .red : .secondary) }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func daysUntil(_ d: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
    }
    private func daysLeft(_ d: Date) -> String {
        switch daysUntil(d) {
        case ..<0: "Overdue"
        case 0: "Today"
        case 1: "Tomorrow"
        case let n: "In \(n) days"
        }
    }
}

// MARK: - Level & coins

struct LevelWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelLevel", provider: KeelProvider()) { entry in
            LevelView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color.orange.opacity(0.2), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://tool/rewards"))
        }
        .configurationDisplayName("Level & Coins")
        .description("Your Keel level, progress to the next one, and coins to spend on rewards.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct LevelView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let level = entry.snapshot.level ?? 1
        let progress = entry.snapshot.levelProgress ?? 0
        if family == .accessoryCircular {
            Gauge(value: progress) { Text("Lv") } currentValueLabel: { Text("\(level)") }
                .gaugeStyle(.accessoryCircularCapacity)
        } else {
            VStack(spacing: 6) {
                ZStack {
                    Circle().stroke(Color.orange.opacity(0.2), lineWidth: 8)
                    Circle().trim(from: 0, to: progress).stroke(Color.orange, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("LEVEL").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        Text("\(level)").font(.title.weight(.bold)).monospacedDigit()
                    }
                }
                .frame(width: 84, height: 84)
                Label("\(entry.snapshot.coins ?? 0) coins", systemImage: "circle.hexagongrid.fill").font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
        }
    }
}


// MARK: - Inbox (newest unread, archive in place)

struct InboxWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelInbox", provider: KeelProvider()) { entry in
            InboxWidgetView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 0.80).opacity(0.16), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://inbox"))
        }
        .configurationDisplayName("Inbox")
        .description("Your newest unread email from every account. Archive without opening Keel.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct InboxWidgetView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let mail = entry.snapshot.mail ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("INBOX", systemImage: "tray.fill").font(.caption2.weight(.bold)).foregroundStyle(accent)
                Spacer()
                if !mail.isEmpty { Text("\(mail.count)\(mail.count >= 6 ? "+" : "") new").font(.caption2).foregroundStyle(.secondary) }
            }
            if mail.isEmpty {
                Spacer()
                Text("Inbox zero ✨").font(.headline).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(mail.prefix(family == .systemLarge ? 6 : family == .systemMedium ? 3 : 2), id: \.self) { m in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.from).font(.caption.weight(.semibold)).lineLimit(1)
                            Text(m.subject).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if family != .systemSmall {
                            Button(intent: WidgetArchiveMailIntent(id: m.id)) {
                                Image(systemName: "archivebox").font(.caption).padding(5).background(.quaternary, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Archive")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Favorite notes

struct NotesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelNotes", provider: KeelProvider()) { entry in
            NotesWidgetView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 0.80).opacity(0.16), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://notes"))
        }
        .configurationDisplayName("Favorite Notes")
        .description("The pages you starred, one tap away.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NotesWidgetView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let notes = entry.snapshot.notes ?? []
        VStack(alignment: .leading, spacing: 6) {
            Label("NOTES", systemImage: "star.fill").font(.caption2.weight(.bold)).foregroundStyle(.orange)
            if notes.isEmpty {
                Spacer()
                Text("Star a page to keep it here").font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else if family == .systemSmall, let n = notes.first {
                Link(destination: URL(string: "com.keel.app://note/\(n.id.uuidString)")!) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(n.icon) \(n.title)").font(.headline).lineLimit(2)
                        Text(n.preview).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                    }
                }
                Spacer(minLength: 0)
            } else {
                ForEach(notes.prefix(4), id: \.self) { n in
                    Link(destination: URL(string: "com.keel.app://note/\(n.id.uuidString)")!) {
                        HStack(spacing: 6) {
                            Text(n.icon)
                            Text(n.title).font(.subheadline).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}


// MARK: - Body: Tide, Swell, Anchor

struct BodyEntry: TimelineEntry {
    let date: Date
    let scores: BodyScores?
}

struct BodyProvider: TimelineProvider {
    func placeholder(in context: Context) -> BodyEntry {
        BodyEntry(date: Date(), scores: BodyScores(day: Date(), tide: 72, swell: 38, anchor: 84, asleepMinutes: 455,
                                                   bedtime: Date().addingTimeInterval(4 * 3600), calibrating: false))
    }
    func getSnapshot(in context: Context, completion: @escaping (BodyEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : BodyEntry(date: Date(), scores: BodyScores.today()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<BodyEntry>) -> Void) {
        completion(Timeline(entries: [BodyEntry(date: Date(), scores: BodyScores.today())], policy: .after(Date().addingTimeInterval(1_800))))
    }
}

struct BodyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelBody", provider: BodyProvider()) { entry in
            BodyWidgetView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 0.80).opacity(0.16), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://tool/body"))
        }
        .configurationDisplayName("Body")
        .description("Tide (how recovered you are), Swell (effort today) and Anchor (last night's sleep).")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct BodyWidgetView: View {
    let entry: BodyEntry
    @Environment(\.widgetFamily) private var family
    private let tideC = Color(red: 0.16, green: 0.62, blue: 0.80)
    private let swellC = Color(red: 0.98, green: 0.52, blue: 0.36)
    private let anchorC = Color(red: 0.42, green: 0.40, blue: 0.86)

    var body: some View {
        let s = entry.scores
        switch family {
        case .accessoryInline:
            Text(s?.tide.map { "Tide \($0)% · Swell \(s?.swell ?? 0)" } ?? "Open Keel for Tide")
        case .accessoryCircular:
            Gauge(value: Double(s?.tide ?? 0), in: 0...100) { Image(systemName: "water.waves") } currentValueLabel: { Text(s?.tide.map { "\($0)" } ?? "–") }
                .gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("Tide \(s?.tide.map { "\($0)%" } ?? "–")").font(.headline)
                Text("Swell \(s?.swell ?? 0) · Anchor \(s?.anchor.map { "\($0)" } ?? "–")").font(.caption)
                if let bed = s?.bedtime { Text("Bed by \(bed.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary) }
            }
        case .systemMedium:
            HStack(spacing: 10) {
                ring("Tide", s?.tide, tideC, "%")
                ring("Swell", s.map { $0.swell }, swellC, "")
                ring("Anchor", s?.anchor, anchorC, "")
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                Label("Body", systemImage: "water.waves").font(.caption.weight(.semibold)).foregroundStyle(tideC)
                Text(s?.tide.map { "\($0)%" } ?? "–").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(tideC)
                Text("Tide").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("Swell \(s?.swell ?? 0) · Anchor \(s?.anchor.map { "\($0)" } ?? "–")").font(.caption2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func ring(_ name: String, _ v: Int?, _ c: Color, _ suffix: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(c.opacity(0.18), lineWidth: 8)
                Circle().trim(from: 0, to: CGFloat(min(100, v ?? 0)) / 100).stroke(c, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(v.map { "\($0)\(suffix)" } ?? "–").font(.system(size: 15, weight: .bold, design: .rounded))
            }
            .frame(width: 66, height: 66)
            Text(name).font(.caption2.weight(.semibold)).foregroundStyle(c)
        }
        .frame(maxWidth: .infinity)
    }
}


// MARK: - Voyage: your day as a route

struct VoyageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KeelVoyage", provider: KeelProvider()) { entry in
            VoyageWidgetView(entry: entry)
                .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.30, green: 0.58, blue: 0.93).opacity(0.18), .clear], startPoint: .top, endPoint: .bottom) }
                .widgetURL(URL(string: "com.keel.app://today"))
        }
        .configurationDisplayName("Voyage")
        .description("Your day as a route: now, meetings, open water and bedtime.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct VoyageWidgetView: View {
    let entry: KeelEntry
    @Environment(\.widgetFamily) private var family

    struct Stop: Hashable { let icon: String; let title: String; let time: Date; let tint: Color }

    private var stops: [Stop] {
        let now = entry.date
        let cal = Calendar.current
        var out: [Stop] = []
        for e in entry.snapshot.events where e.end > now && cal.isDate(e.start, inSameDayAs: now) {
            out.append(Stop(icon: "circle.fill", title: e.title, time: e.start, tint: Color(hex: e.colorHex)))
        }
        for t in entry.snapshot.tasks {
            if let d = t.due, d > now, cal.isDate(d, inSameDayAs: now), cal.component(.hour, from: d) + cal.component(.minute, from: d) > 0 {
                out.append(Stop(icon: "diamond.fill", title: t.title, time: d, tint: .orange))
            }
        }
        out.sort { $0.time < $1.time }
        // Open water: a free stretch of 45 minutes or more before the next stop.
        var withWater: [Stop] = []
        var cursor = now
        for s in out {
            if s.time.timeIntervalSince(cursor) >= 45 * 60 {
                withWater.append(Stop(icon: "water.waves", title: "Open water", time: cursor, tint: Color(red: 0.2, green: 0.5, blue: 0.75)))
            }
            withWater.append(s)
            cursor = max(cursor, s.time.addingTimeInterval(30 * 60))
        }
        if let bed = BodyScores.today()?.bedtime, bed > now { withWater.append(Stop(icon: "moon.zzz.fill", title: "Drop anchor", time: bed, tint: .indigo)) }
        return Array(withWater.prefix(family == .systemLarge ? 8 : 4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("⛵ Now").font(.caption.weight(.bold)).foregroundStyle(Color(red: 0.30, green: 0.58, blue: 0.93))
                Text(entry.snapshot.nextThing ?? "Clear sailing").font(.caption.weight(.semibold)).lineLimit(1)
            }
            if stops.isEmpty {
                Text("Nothing else today. Open water.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(stops, id: \.self) { s in
                HStack(spacing: 8) {
                    Image(systemName: s.icon).font(.system(size: 9)).foregroundStyle(s.tint).frame(width: 12)
                    Text(s.title).font(.caption).lineLimit(1)
                    Spacer()
                    Text(s.time, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

#if !targetEnvironment(macCatalyst)
// MARK: - My day on the Lock Screen

struct DayLiveActivity: Widget {
    private let sea = Color(red: 0.30, green: 0.58, blue: 0.93)
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DayActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "water.waves").font(.title2).foregroundStyle(sea)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.nowTitle).font(.headline).lineLimit(1)
                    if let n = context.state.nextTitle, let at = context.state.nextAt {
                        Text("Next: \(n) · \(at.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if let ends = context.state.nowEnds, ends > Date() {
                    Text(timerInterval: Date()...ends, countsDown: true)
                        .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                        .multilineTextAlignment(.trailing).frame(maxWidth: 90)
                }
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.55))
            .widgetURL(URL(string: "com.keel.app://today"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label(context.state.nowTitle, systemImage: "water.waves").foregroundStyle(sea).lineLimit(1) }
                DynamicIslandExpandedRegion(.trailing) {
                    if let ends = context.state.nowEnds, ends > Date() { Text(timerInterval: Date()...ends, countsDown: true).monospacedDigit().frame(maxWidth: 70) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let n = context.state.nextTitle { Text("Next: \(n)").font(.caption).lineLimit(1) }
                }
            } compactLeading: {
                Image(systemName: "water.waves").foregroundStyle(sea)
            } compactTrailing: {
                if let ends = context.state.nowEnds, ends > Date() { Text(timerInterval: Date()...ends, countsDown: true).monospacedDigit().frame(maxWidth: 44) }
            } minimal: {
                Image(systemName: "water.waves").foregroundStyle(sea)
            }
            .widgetURL(URL(string: "com.keel.app://today"))
        }
    }
}
#endif
