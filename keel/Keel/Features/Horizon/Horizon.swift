import SwiftUI
import SwiftData
import EventKit

// MARK: - Horizon: Keel's signature look
//
// Every main screen opens on a living horizon: the sky follows the real time of day, a sun (or moon) arc shows how
// much daylight is left, and calm water sits below. What needs you is above the waterline; what can wait sits below it.

enum HorizonSky {
    /// Sky colors for this moment, following today's real dawn, sunrise, sunset and dusk where you are.
    static func colors(at d: Date = Date()) -> [Color] {
        let sun = SunClock.today(d)
        let dawnColors = [Color(red: 0.36, green: 0.42, blue: 0.70), Color(red: 0.96, green: 0.66, blue: 0.56), Color(red: 1.0, green: 0.85, blue: 0.66)]
        let dayColors = [Color(red: 0.30, green: 0.58, blue: 0.93), Color(red: 0.55, green: 0.76, blue: 0.97), Color(red: 0.86, green: 0.93, blue: 1.0)]
        let goldenColors = [Color(red: 0.34, green: 0.46, blue: 0.86), Color(red: 0.98, green: 0.62, blue: 0.40), Color(red: 1.0, green: 0.82, blue: 0.55)]
        let duskColors = [Color(red: 0.16, green: 0.18, blue: 0.42), Color(red: 0.55, green: 0.32, blue: 0.56), Color(red: 0.95, green: 0.52, blue: 0.45)]
        let nightColors = [Color(red: 0.04, green: 0.06, blue: 0.16), Color(red: 0.09, green: 0.12, blue: 0.28), Color(red: 0.17, green: 0.20, blue: 0.40)]
        if d < sun.dawn || d > sun.dusk { return nightColors }
        if d < sun.rise.addingTimeInterval(45 * 60) { return dawnColors }
        if d < sun.set.addingTimeInterval(-90 * 60) { return dayColors }
        if d < sun.set { return goldenColors }
        return duskColors
    }
    static func isNight(_ d: Date = Date()) -> Bool { let s = SunClock.today(d); return d < s.dawn || d > s.dusk }

    /// 0 at sunrise, 1 at sunset: where the sun is on its arc. Nil before sunrise and after sunset.
    static func dayFraction(_ d: Date = Date()) -> Double? {
        let s = SunClock.today(d)
        let f = d.timeIntervalSince(s.rise) / s.set.timeIntervalSince(s.rise)
        return (0...1).contains(f) ? f : nil
    }
    static func daylightLeft(_ d: Date = Date()) -> String {
        let s = SunClock.today(d)
        if d < s.rise { return "Sunrise at \(s.rise.formatted(date: .omitted, time: .shortened))" }
        let left = Int(s.set.timeIntervalSince(d) / 60)
        guard left > 0 else { return d < s.dusk ? "Sunset at \(s.set.formatted(date: .omitted, time: .shortened))" : "Night · time to rest" }
        let text = left >= 60 ? "\(left / 60)h \(left % 60 > 0 ? "\(left % 60)m " : "")of daylight left" : "\(left) min of daylight left"
        return text + " · sunset \(s.set.formatted(date: .omitted, time: .shortened))"
    }
}

/// A gentle moving swell for the water.
struct WaveShape: Shape {
    var phase: Double
    var amplitude: CGFloat = 4
    var animatableData: Double { get { phase } set { phase = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: r.midY))
        let steps = 40
        for i in 0...steps {
            let x = r.width * CGFloat(i) / CGFloat(steps)
            let y = r.midY + sin(Double(i) / Double(steps) * .pi * 4 + phase) * amplitude
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: r.width, y: r.maxY)); p.addLine(to: CGPoint(x: 0, y: r.maxY)); p.closeSubpath()
        return p
    }
}

struct HorizonHeader: View {
    let title: String
    var detail: String? = nil
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch PaletteCache.look {
        case .chart: ChartCourseHeader(title: title, detail: detail, compact: compact)
        case .logbook: LogbookHeader(title: title, detail: detail, compact: compact)
        case .helm, .lighthouse, .flags, .panel: ThemedScreenHeader(title: title, detail: detail ?? HorizonSky.daylightLeft(), compact: compact)
        default: skyHeader          // Living Tide and the classic looks: the sky and the sea
        }
    }

    private var skyHeader: some View {
        TimelineView(.periodic(from: .now, by: reduceMotion ? 3_600 : 60)) { ctx in
            let now = ctx.date
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: HorizonSky.colors(at: now), startPoint: .top, endPoint: .bottom)
                // Stars at night
                if HorizonSky.isNight(now) {
                    Canvas { c, size in
                        var rng = SeededRandom(seed: 7)
                        for _ in 0..<26 {
                            let pt = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height * 0.6)
                            c.fill(Path(ellipseIn: CGRect(x: pt.x, y: pt.y, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.7)))
                        }
                    }
                }
                sunArc(now)
                water
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(compact ? .title3.weight(.bold) : .title.weight(.bold)).foregroundStyle(.white)
                    Text(detail ?? HorizonSky.daylightLeft(now)).font(DS.Font.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.88))
                }
                .padding(.horizontal, 18).padding(.bottom, compact ? 22 : 30)
            }
        }
        .frame(height: compact ? 104 : 150)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail ?? HorizonSky.daylightLeft())")
    }

    private func sunArc(_ now: Date) -> some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let center = CGPoint(x: w * 0.5, y: h * (compact ? 0.92 : 0.86))
            let r = min(w * 0.36, h * 0.7)
            ZStack {
                Path { p in p.addArc(center: center, radius: r, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false) }
                    .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [3, 5]))
                if let f = HorizonSky.dayFraction(now) {
                    let a = Double.pi * (1 - f)
                    Circle().fill(RadialGradient(colors: [.white, Color(red: 1, green: 0.88, blue: 0.55)], center: .center, startRadius: 1, endRadius: 12))
                        .frame(width: 18, height: 18)
                        .shadow(color: .yellow.opacity(0.7), radius: 10)
                        .position(x: center.x + r * cos(a), y: center.y - r * sin(a))
                } else {
                    Image(systemName: "moon.fill").foregroundStyle(.white.opacity(0.9)).font(.callout)
                        .position(x: w * 0.8, y: h * 0.25)
                }
            }
        }
    }

    /// The water drifts by sliding a pre-drawn wave sideways (cheap for the GPU), instead of redrawing it every frame.
    private var water: some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                DriftingWave(width: g.size.width, height: compact ? 26 : 34, amplitude: 3, duration: 9, reverse: false)
                    .foregroundStyle(.white.opacity(0.10))
                DriftingWave(width: g.size.width, height: compact ? 20 : 26, amplitude: 4, duration: 6, reverse: true)
                    .foregroundStyle(LinearGradient(colors: [Color(red: 0.10, green: 0.30, blue: 0.48).opacity(0.75), Color(red: 0.05, green: 0.18, blue: 0.32).opacity(0.85)], startPoint: .top, endPoint: .bottom))
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(Double(state >> 33) / Double(1 << 31))
    }
}

/// The water: drawn once and still. (A forever-running animation kept the main thread busy on every screen.)
struct DriftingWave: View {
    let width: CGFloat
    let height: CGFloat
    let amplitude: CGFloat
    let duration: Double
    let reverse: Bool
    var body: some View {
        WaveShape(phase: reverse ? .pi / 2 : 0, amplitude: amplitude)
            .frame(width: max(1, width), height: height)      // a plain still shape: no offscreen render pass needed
    }
}

/// The line between what needs you now and what can wait.
struct Waterline: View {
    var label = "Can wait"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 4) {
            WaveLine(phase: 0).stroke(DS.Palette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(height: 10)          // still, so long lists never redraw it
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).textCase(.uppercase)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

struct WaveLine: Shape {
    var phase: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0...60 {
            let x = r.width * CGFloat(i) / 60
            let y = r.midY + sin(Double(i) / 60 * .pi * 8 + phase) * 3
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }
}

/// A soft ripple from the checkbox when something gets done.
struct RippleOnDone: ViewModifier {
    let done: Bool
    @State private var ripple = false
    func body(content: Content) -> some View {
        content
            .background {
                Circle().stroke(DS.Palette.calm.opacity(ripple ? 0 : 0.55), lineWidth: 2)
                    .scaleEffect(ripple ? 2.6 : 0.6)
                    .allowsHitTesting(false)
            }
            .onChange(of: done) { _, now in
                guard now else { return }
                ripple = false
                withAnimation(.easeOut(duration: 0.7)) { ripple = true }
            }
    }
}

// MARK: - Today: The Voyage

struct VoyageStop: Identifiable {
    enum Kind { case port, waypoint, water, anchor }
    let id: String
    let kind: Kind
    let time: Date
    let title: String
    var detail: String = ""
    var task: TaskItem?
    var gapEnd: Date?
    var routineId: UUID?
    var jobTasks: [TaskItem]? = nil         // a job: tasks that belong together, shown as one stop
}

/// Your day as a route: now at the bow, meetings as ports, timed tasks as waypoints, free time as open water, bedtime as the anchor.
struct VoyageView: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]      // no animation: syncs don't re-animate the route
    @AppStorage("energy") private var energyRaw = 2
    @AppStorage("voyage.bedtime") private var bedtime = 22 * 60 + 30
    @State private var addingInto: VoyageStop?
    @State private var newTask = ""

    private func stops(next: TaskItem?, live: [TaskItem]) -> [VoyageStop] {
        let cal = Calendar.current, now = Date()
        let anchor = cal.date(bySettingHour: bedtime / 60, minute: bedtime % 60, second: 0, of: now) ?? now.addingTimeInterval(4 * 3600)
        var out: [VoyageStop] = []
        for e in CalendarService.shared.todaysEvents() where !e.isAllDay && e.endDate > now && e.startDate < anchor {
            guard CalendarRoles.busy(e) else { continue }
            let listed = CalendarRoles.shows(e)                        // shared/others' events: just "Busy"
            out.append(VoyageStop(id: "e" + (e.calendarItemIdentifier) + "\(e.startDate.timeIntervalSince1970)", kind: .port, time: e.startDate,
                                  title: listed ? (e.title ?? "Event") : "Busy", detail: "\(e.startDate.formatted(date: .omitted, time: .shortened))–\(e.endDate.formatted(date: .omitted, time: .shortened))", gapEnd: e.endDate))
        }
        // Each timed routine is one stop ("Morning routine · 2 of 6 done"), and no routine's steps also show as tasks.
        let all = RoutineProgress.shared.todays
        let stepTitles = Set(all.flatMap { r in r.steps.map { NoteText.fold($0.title) } })
        for r in all where r.startMinute != nil {
            let m = r.startMinute ?? 0
            guard let start = cal.date(bySettingHour: max(0, m) / 60, minute: max(0, m) % 60, second: 0, of: now) else { continue }
            let end = start.addingTimeInterval(Double(r.totalMinutes * 60))
            // Routines stay on today's route: one not yet done moves along with you once its time has passed,
            // and a finished one keeps its tick (tap again to undo) without taking up time.
            guard start < anchor else { continue }
            let finished = RoutineProgress.shared.isComplete(r)
            let pastDue = end <= now
            let at = pastDue && !finished ? now.addingTimeInterval(-60) : start
            let busyUntil = finished ? at : pastDue ? now.addingTimeInterval(Double(RoutineProgress.shared.minutesLeft(r) * 60)) : end
            out.append(VoyageStop(id: "r" + r.id.uuidString, kind: .waypoint, time: at, title: r.isTheme ? r.name : "\(r.name) routine", gapEnd: busyUntil, routineId: r.id))
        }
        let timed = live.filter { t in
            guard t.hasDueTime, t.id != next?.id, !stepTitles.contains(NoteText.fold(t.title)), let d = t.dueDate else { return false }
            return cal.isDateInToday(d) && d >= now.addingTimeInterval(-3600) && d < anchor
        }.sorted { ($0.dueDate ?? now) < ($1.dueDate ?? now) }
        // Tasks that belong together ride as one stop ("Get ready for work · 4 steps").
        for item in DayJobs.group(timed) {
            switch item {
            case .single(let t):
                out.append(VoyageStop(id: "t" + t.id.uuidString, kind: .waypoint, time: t.dueDate ?? now, title: t.title, task: t))
            case .job(let name, let ts):
                let start = ts.compactMap(\.dueDate).min() ?? now
                let mins = ts.reduce(0) { $0 + ADHDCoach.minutes($1) }
                out.append(VoyageStop(id: "j" + name, kind: .waypoint, time: start, title: name, detail: "\(ts.count) steps · ~\(mins) min",
                                      gapEnd: start.addingTimeInterval(Double(mins * 60)), jobTasks: ts))
            }
        }
        out.sort { $0.time < $1.time }
        // Open water: free stretches of 45 minutes or more.
        var withWater: [VoyageStop] = []
        var cursor = now
        for s in out {
            if s.time.timeIntervalSince(cursor) >= 45 * 60 && (UserDefaults.standard.object(forKey: "custom.today.openWater") as? Bool ?? true) {
                withWater.append(VoyageStop(id: "w\(cursor.timeIntervalSince1970)", kind: .water, time: cursor, title: Self.span(cursor, s.time), gapEnd: s.time))
            }
            withWater.append(s)
            cursor = max(cursor, s.gapEnd ?? s.time.addingTimeInterval(15 * 60))
        }
        if anchor.timeIntervalSince(cursor) >= 45 * 60 {
            withWater.append(VoyageStop(id: "w\(cursor.timeIntervalSince1970)", kind: .water, time: cursor, title: Self.span(cursor, anchor), gapEnd: anchor))
        }
        withWater.append(VoyageStop(id: "anchor", kind: .anchor, time: anchor, title: "Drop anchor", detail: "Bedtime \(anchor.formatted(date: .omitted, time: .shortened))"))
        return withWater
    }

    static func span(_ a: Date, _ b: Date) -> String {
        let m = Int(b.timeIntervalSince(a) / 60)
        return "Open water · " + (m >= 60 ? "\(m / 60)h\(m % 60 >= 15 ? " \(m % 60)m" : "")" : "\(m) min")
    }

    var body: some View {
        // Worked out once per redraw (it was twice), skipping anything just deleted by a sync.
        let live = open.filter { !$0.isDeleted && $0.modelContext != nil }
        let next = ADHDCoach.nextThing(tasks: live, energy: EnergyLevel(rawValue: energyRaw) ?? .medium)
        VStack(alignment: .leading, spacing: 0) {
            bow(next)
            untimedRoutines
            ForEach(stops(next: next, live: live)) { s in stopRow(s) }
        }
        .padding(DS.Space.m)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 22, style: .continuous))
        .transaction { $0.animation = nil }          // stops rows sliding over each other when the route changes
        .task { RoutineLists.refresh(ctx) }          // routines linked to a Reminders list follow it
        .sheet(item: $addingInto) { s in
            NavigationStack {
                Form {
                    TextField("What do you want to get done?", text: $newTask)
                    Text("It goes into the open water at \(s.time.formatted(date: .omitted, time: .shortened)).").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .navigationTitle("Use this time").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { addingInto = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            let start = max(s.time, Date()).addingTimeInterval(5 * 60)
                            _ = QuickAdd.create(newTask, in: ctx, defaultDue: start)
                            newTask = ""; addingInto = nil; Haptics.success()
                        }
                        .disabled(newTask.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .presentationDetents([.height(240)])
        }
    }

    /// Routines without a set time ride along just below the bow: one line each, ticked off whenever you do them.
    @ViewBuilder private var untimedRoutines: some View {
        let list = RoutineProgress.shared.todays.filter { $0.startMinute == nil && !$0.steps.isEmpty }
        if !list.isEmpty {
            ForEach(list) { r in
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        Rectangle().fill(DS.Palette.accent.opacity(0.35)).frame(width: 2)
                        marker(.waypoint).padding(.top, 8).frame(maxHeight: .infinity, alignment: .top)
                    }
                    .frame(width: 30)
                    RoutineStopRow(routine: r).padding(.vertical, 6)
                }
            }
        }
    }

    /// The bow: your one next step, right now.
    private func bow(_ next: TaskItem?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text("⛵").font(.title2)
                Rectangle().fill(DS.Palette.accent.opacity(0.35)).frame(width: 2).frame(maxHeight: .infinity)
            }
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                Text("NOW").font(.caption2.weight(.bold)).foregroundStyle(DS.Palette.accent)
                if let t = next {
                    Text(t.title).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                    if let step = t.microSteps.first(where: { !$0.done })?.text { Text("First: \(step)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
                    HStack {
                        Button { NowTimer.start(t, ctx: ctx); try? ctx.save() } label: { Label("Start", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                        Button("Later") {
                            t.dueDate = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
                            t.updatedAt = Date(); Haptics.tap()
                            try? ctx.save()
                        }
                        .buttonStyle(.bordered)
                        Button { TaskActions.setDone(t, true) } label: { Label("Done", systemImage: "checkmark") }
                            .buttonStyle(.bordered).tint(DS.Palette.calm)
                            .accessibilityLabel("Mark \(t.title) done")
                    }
                    .font(DS.Font.caption.weight(.semibold))
                } else {
                    Text(Custom.name("Clear sailing. Nothing waiting.", plain: "All clear. Nothing waiting.")).font(.title3.weight(.semibold))
                }
            }
            .padding(.bottom, 14)
        }
        .accessibilityElement(children: .contain)
    }

    private func stopRow(_ s: VoyageStop) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Rectangle().fill(DS.Palette.accent.opacity(0.35)).frame(width: 2)
                marker(s.kind)
            }
            .frame(width: 30)
            Group {
                switch s.kind {
                case .water:
                    Button { addingInto = s } label: {
                        HStack {
                            Text("≈ \(s.title) ≈").font(DS.Font.caption.weight(.medium)).foregroundStyle(Color(red: 0.2, green: 0.5, blue: 0.75))
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(DS.Palette.inkSoft)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Add something to do in this free time")
                case .anchor:
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title).font(DS.Font.body.weight(.medium))
                        Text(s.detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                default:
                    if let rid = s.routineId, let r = RoutineProgress.shared.routines.first(where: { $0.id == rid }) {
                        RoutineStopRow(routine: r)
                    } else if let ts = s.jobTasks {
                        DisclosureGroup {
                            ForEach(ts.filter { !$0.isDeleted }) { t in
                                HStack {
                                    Button { _ = TaskActions.setDone(t, true); try? ctx.save() } label: { Image(systemName: "circle").foregroundStyle(DS.Palette.inkSoft) }
                                        .buttonStyle(.plain).accessibilityLabel("Mark \(t.title) done")
                                    Text(t.title).font(DS.Font.body).lineLimit(2)
                                    Spacer()
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.title).font(DS.Font.body.weight(.medium))
                                Text("\(s.time.formatted(date: .omitted, time: .shortened)) · \(s.detail)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                        .tint(DS.Palette.ink)
                    } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).font(DS.Font.body.weight(s.kind == .port ? .semibold : .regular)).lineLimit(2)
                            Text(s.detail.isEmpty ? s.time.formatted(date: .omitted, time: .shortened) : s.detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        if let rid = s.routineId {
                            Button { RoutineLaunch.shared.start(rid) } label: { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(DS.Palette.accent) }
                                .buttonStyle(.plain).accessibilityLabel("Start \(s.title)")
                        }
                        if let t = s.task, !t.isDeleted { Button { TaskActions.setDone(t, true) } label: { Image(systemName: "circle").font(.title3).foregroundStyle(DS.Palette.inkSoft) }.buttonStyle(.plain).accessibilityLabel("Mark \(t.title) done") }
                    }
                    }
                }
            }
            .padding(.vertical, s.kind == .water ? 10 : 8)
        }
    }

    @ViewBuilder private func marker(_ k: VoyageStop.Kind) -> some View {
        switch k {
        case .port: Circle().fill(DS.Palette.meeting).frame(width: 14, height: 14).overlay(Circle().stroke(DS.Palette.canvas, lineWidth: 3))
        case .waypoint: Image(systemName: "diamond.fill").font(.caption2).foregroundStyle(DS.Palette.warmth).background(DS.Palette.elevated)
        case .water: Image(systemName: "water.waves").font(.caption2).foregroundStyle(Color(red: 0.2, green: 0.5, blue: 0.75)).background(DS.Palette.elevated)
        case .anchor: Text("⚓").font(.callout).background(DS.Palette.elevated)
        }
    }
}


// MARK: - Chart Table header: today's passage plotted on chart paper

struct ChartCourseHeader: View {
    static let courseKey = "header.courseLine"      // the day's course drawn under the title (Inbox settings, Today settings)
    let title: String
    var detail: String?
    var compact = false
    @AppStorage(ChartCourseHeader.courseKey) private var showCourse = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { ctx in
            let now = ctx.date
            let cal = Calendar.current
            let start = cal.date(bySettingHour: 7, minute: 0, second: 0, of: now) ?? now
            let end = cal.date(bySettingHour: 23, minute: 0, second: 0, of: now) ?? now
            let sailed = min(1, max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start)))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(DS.Palette.elevated)
                ChartContours(ink: DS.Palette.ink.opacity(0.08), grid: DS.Palette.inkSoft.opacity(0.07))
                    .clipShape(.rect(cornerRadius: 20, style: .continuous))
                // The day's course: dotted ahead, solid chart-red behind you, a fix where you are now. It keeps to its own
                // strip under the words (it used to cross "16 need you · 754 can wait").
                if showCourse { GeometryReader { g in
                    let w = g.size.width, h = g.size.height
                    let band = compact ? 22.0 : 30.0                       // height of the strip at the bottom
                    let top = h - band - 6
                    let course = Path { p in
                        p.move(to: CGPoint(x: 16, y: top + band * 0.85))
                        p.addCurve(to: CGPoint(x: w - 16, y: top + band * 0.2), control1: CGPoint(x: w * 0.35, y: top), control2: CGPoint(x: w * 0.6, y: top + band))
                    }
                    course.stroke(DS.Palette.ink.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
                    course.trimmedPath(from: 0, to: sailed).stroke(Color(red: 0.75, green: 0.22, blue: 0.17), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    if let fix = course.trimmedPath(from: 0, to: max(0.001, sailed)).currentPoint {
                        Circle().fill(Color(red: 0.75, green: 0.22, blue: 0.17)).frame(width: 9, height: 9).position(fix)
                        Circle().stroke(Color(red: 0.75, green: 0.22, blue: 0.17).opacity(0.35), lineWidth: 1).frame(width: 20, height: 20).position(fix)
                    }
                } }
                VStack(alignment: .leading, spacing: 3) {
                    Text(now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).uppercased() + " · " + now.formatted(date: .omitted, time: .shortened)
                         + " · DAY \(cal.ordinality(of: .day, in: .year, for: now) ?? 0)")
                        .font(DS.Font.mono).tracking(0.8).foregroundStyle(DS.Palette.inkSoft)
                    Text(title).font(.system(compact ? .title2 : .title, design: .serif, weight: .semibold)).foregroundStyle(DS.Palette.ink)
                    Text(detail ?? HorizonSky.daylightLeft(now)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .padding(.horizontal, 16).padding(.top, 12)
            }
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(DS.Palette.ink.opacity(0.16), lineWidth: 0.6))
        }
        .frame(height: showCourse ? (compact ? 128 : 168) : (compact ? 100 : 130))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail ?? HorizonSky.daylightLeft())")
    }
}

// MARK: - Logbook header

struct LogbookHeader: View {
    let title: String
    var detail: String?
    var compact = false
    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 6) {
            Text("SHIP'S LOG · NO. \(Calendar.current.ordinality(of: .day, in: .year, for: now) ?? 0)").font(DS.Font.mono).tracking(1).foregroundStyle(DS.Palette.inkSoft)
            Text(title).font(.system(compact ? .title2 : .largeTitle, design: .serif, weight: .regular)).foregroundStyle(DS.Palette.ink)
            Rectangle().fill(DS.Palette.ink).frame(height: 1)
            Text(detail ?? HorizonSky.daylightLeft(now)).font(.system(.subheadline, design: .serif).italic()).foregroundStyle(DS.Palette.inkSoft)
        }
        .padding(.horizontal, 6).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}


/// Screen headers for the Helm, Lighthouse, Signal Flags and Instrument Panel themes.
struct ThemedScreenHeader: View {
    let title: String
    let detail: String
    var compact = false

    var body: some View {
        let now = Date()
        switch PaletteCache.look {
        case .helm:
            VStack(alignment: .leading, spacing: 6) {
                Text(now.formatted(.dateTime.weekday(.wide)).uppercased() + " · HEADING").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(Nautical.brass)
                Text(title).font(.system(compact ? .title2 : .title, design: .serif, weight: .semibold)).foregroundStyle(DS.Palette.ink)
                Text(detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(RadialGradient(colors: [Color(red: 0.14, green: 0.29, blue: 0.45), Color(red: 0.05, green: 0.1, blue: 0.17)], center: .topLeading, startRadius: 0, endRadius: 320),
                        in: .rect(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Nautical.brass.opacity(0.45), lineWidth: 1))
        case .lighthouse:
            VStack(alignment: .leading, spacing: 6) {
                Text(now.formatted(date: .omitted, time: .shortened).uppercased()).font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(Nautical.amber)
                Text(title).font(.system(compact ? .title2 : .title, design: .serif)).foregroundStyle(DS.Palette.ink)
                Text(detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    Color(white: 0.04)
                    AngularGradient(colors: [.clear, Nautical.amber.opacity(0.22), .clear], center: .topLeading, startAngle: .degrees(15), endAngle: .degrees(60)).blur(radius: 10)
                }
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
            }
        case .flags:
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: compact ? 30 : 38, weight: .heavy)).tracking(-0.5).foregroundStyle(DS.Palette.ink)
                HStack(spacing: 4) {
                    Nautical.signalBlue.frame(height: 6); Nautical.signalYellow.frame(height: 6); Nautical.signalRed.frame(height: 6)
                }
                .clipShape(Capsule())
                Text(detail).font(.subheadline.weight(.medium)).foregroundStyle(DS.Palette.inkSoft)
            }
            .padding(.vertical, 6)
        default:          // Instrument Panel
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BRIDGE · " + now.formatted(date: .omitted, time: .shortened)).font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(DS.Palette.inkSoft)
                    Text(title).font(.system(compact ? .title2 : .title, design: .serif, weight: .semibold)).foregroundStyle(DS.Palette.ink)
                    Text(detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
                if let t = BodyEngine.shared.today?.tide {
                    BridgeGauge(label: "TIDE", value: t, color: BodyStyle.tide).scaleEffect(0.55).frame(width: 82, height: 82)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background { PremiumSurface(radius: 22) }
        }
    }
}
