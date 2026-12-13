import HealthKit
import SwiftUI
import SwiftData
import EventKit
import UserNotifications
#if !targetEnvironment(macCatalyst)
import AlarmKit
#endif

// MARK: - Smart wake alarm

/// A real alarm (rings through Silent and Focus) at the wake time the sleep coach planned for you.
enum SmartWake {
    static let key = "body.wakeAlarm"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
    static let id = UUID(uuidString: "6B1D2C3E-5A1E-4000-8000-00000000A1A1")!

    @MainActor static func schedule(at wake: Date) async {
        #if !targetEnvironment(macCatalyst)
        try? AlarmManager.shared.cancel(id: id)
        guard on, wake > Date(), await TaskAlarms.authorize() else { return }
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: "Good morning"),
            stopButton: AlarmButton(text: "I'm up", textColor: .white, systemImageName: "sun.max.fill"))
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: KeelAlarmMetadata(taskId: "wake"),
                                         tintColor: BodyStyle.anchor)
        let config = AlarmManager.AlarmConfiguration<KeelAlarmMetadata>(
            countdownDuration: nil, schedule: .fixed(wake), attributes: attributes,
            stopIntent: nil, secondaryIntent: nil, sound: .default)
        _ = try? await AlarmManager.shared.schedule(id: id, configuration: config)
        #endif
    }

    @MainActor static func cancel() {
        #if !targetEnvironment(macCatalyst)
        try? AlarmManager.shared.cancel(id: id)
        #endif
    }
}

// MARK: - Caffeine & water

struct Drink: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: String
    var at: Date
    var caffeine: Int          // mg
    var water: Int             // ml
}

@MainActor
enum Drinks {
    static let key = "drinks.log", goalKey = "drinks.waterGoal"
    struct Preset { let kind: String; let label: String; let icon: String; let caffeine: Int; let water: Int }
    static let presets: [Preset] = [
        .init(kind: "water", label: "Water", icon: "drop.fill", caffeine: 0, water: 250),
        .init(kind: "coffee", label: "Coffee", icon: "cup.and.saucer.fill", caffeine: 95, water: 240),
        .init(kind: "espresso", label: "Espresso", icon: "cup.and.heat.waves.fill", caffeine: 65, water: 30),
        .init(kind: "tea", label: "Tea", icon: "mug.fill", caffeine: 45, water: 240),
        .init(kind: "energy", label: "Energy drink", icon: "bolt.fill", caffeine: 160, water: 250),
        .init(kind: "cola", label: "Cola", icon: "takeoutbag.and.cup.and.straw.fill", caffeine: 35, water: 330),
    ]

    /// Your everyday goal (Body → settings).
    static var baseGoal: Int { let g = UserDefaults.standard.integer(forKey: goalKey); return g > 0 ? g : 2_000 }
    static let adaptiveKey = "drinks.adaptive"
    static var adaptive: Bool { UserDefaults.standard.object(forKey: adaptiveKey) as? Bool ?? true }

    /// Today's goal: your base, plus more on a hot day, after a workout, or when you're sick (WaterMinder-style,
    /// from the weather and Apple Health Keel already has).
    static var goal: Int { baseGoal + extras.reduce(0) { $0 + $1.ml } }

    static var extras: [(reason: String, ml: Int)] {
        guard adaptive else { return [] }
        var out: [(String, Int)] = []
        let key = BodyMath.dayKey(Date())
        let high = KeelWeather.shared.today?.highC ?? (UserDefaults.standard.object(forKey: "weather.highC." + key) as? Double)
        if let h = high {
            let ml = h >= 32 ? 750 : h >= 27 ? 500 : h >= 24 ? 250 : 0
            if ml > 0 {
                let t = Measurement(value: h, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
                out.append(("Hot day (high \(t))", ml))
            }
        }
        let today = Calendar.current.startOfDay(for: Date())
        let minutes = BodyEngine.shared.days.flatMap(\.workouts).filter { $0.start >= today }.reduce(0) { $0 + $1.minutes }
        if minutes >= 15 { out.append(("\(minutes) min of exercise", min(1_000, (minutes * 12 / 50) * 50))) }
        if RestMode.isOn && RestMode.reason == .sick { out.append(("Sick: extra fluids", 500)) }
        return out
    }
    static var all: [Drink] {
        get { LocalLog.load(key) }
        set {
            let keep = newValue.filter { $0.at > Date().addingTimeInterval(-14 * 86_400) }
            UserDefaults.standard.set(try? JSONEncoder().encode(keep), forKey: key)
        }
    }
    static var today: [Drink] { all.filter { Calendar.current.isDateInToday($0.at) }.sorted { $0.at < $1.at } }
    static var caffeineToday: Int { today.reduce(0) { $0 + $1.caffeine } }
    /// Water today: what you logged in Keel, plus what your Apple Watch and other apps saved to Apple Health.
    static var waterToday: Int { today.reduce(0) { $0 + $1.water } + WaterHealth.otherAppsToday }

    /// fl oz where people use them (US), ml elsewhere.
    static var usesOunces: Bool { Locale.current.measurementSystem == .us }
    static func format(_ ml: Int) -> String {
        usesOunces ? "\(Int((Double(ml) / 29.5735).rounded())) fl oz" : (ml >= 1000 ? String(format: "%.1f L", Double(ml) / 1000) : "\(ml) ml")
    }
    /// The sizes you can log (hold the water button).
    static var waterSizes: [(label: String, ml: Int)] {
        usesOunces ? [("8 oz glass", 237), ("12 oz", 355), ("16.9 oz bottle", 500), ("24 oz", 710), ("32 oz", 946)]
                   : [("Glass 250 ml", 250), ("330 ml", 330), ("Bottle 500 ml", 500), ("750 ml", 750), ("1 L", 1000)]
    }

    /// Water of any size (the glass, a bottle…), saved to Apple Health too.
    static func addWater(ml: Int) {
        let d = Drink(kind: "water", at: Date(), caffeine: 0, water: ml)
        all = all + [d]
        Haptics.tap()
        scheduleWaterNudge()
        Task { await WaterHealth.save(d); await WaterHealth.refresh() }   // the first drink asks for Health, then counts other apps
    }

    /// "Log a glass" on a reminder: Keel runs only briefly in the background, so the Apple Health save and the
    /// re-planned reminders finish before it goes back to sleep (they used to be cut off, so reminders kept coming).
    static func addWaterNow(ml: Int) async {
        let d = Drink(kind: "water", at: Date(), caffeine: 0, water: ml)
        all = all + [d]
        await WaterHealth.save(d)
        await WaterHealth.refresh()
        await planWaterNudges()
        NotificationCenter.default.post(name: WaterHealth.changed, object: nil)
    }

    /// Drinks removed here (undo), so another device's copy of the log doesn't bring them back.
    static let removedKey = "drinks.removed"
    static var removed: [String] {
        get { UserDefaults.standard.stringArray(forKey: removedKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: removedKey) }
    }
    /// Another device's log arrived: keep every drink from both (it used to replace this device's, losing drinks).
    static func merge(remote: Data) -> Data? {
        guard let theirs = try? JSONDecoder().decode([Drink].self, from: remote) else { return nil }
        let gone = Set(removed)
        var byId: [UUID: Drink] = [:]
        for d in all + theirs where !gone.contains(d.id.uuidString) { byId[d.id] = d }
        return try? JSONEncoder().encode(byId.values.filter { $0.at > Date().addingTimeInterval(-14 * 86_400) }.sorted { $0.at < $1.at })
    }

    /// Caffeine lasts: stop about 8 hours before tonight's bedtime.
    static func cutoff(bedtime: Date) -> Date { bedtime.addingTimeInterval(-8 * 3600) }

    static func add(_ p: Preset) {
        if p.kind == "water" { addWater(ml: usesOunces ? 237 : p.water); return }
        let d = Drink(kind: p.kind, at: Date(), caffeine: p.caffeine, water: p.water)
        all = all + [d]
        Task { await WaterHealth.save(d) }
        if p.caffeine > 0, Calendar.current.component(.hour, from: Date()) >= 14 {
            let k = BodyMath.dayKey(Date())
            if !(BodyEngine.shared.journal[k] ?? []).contains("Caffeine after 2 PM") { BodyEngine.shared.toggle("Caffeine after 2 PM", on: Date()) }
        }
        Haptics.tap()
        scheduleWaterNudge()
    }
    static func undoLast() {
        guard let last = today.last else { return }
        removed = removed + [last.id.uuidString]
        all = all.filter { $0.id != last.id }
        Task { await WaterHealth.remove(last.id) }
        scheduleWaterNudge()
    }

    // MARK: Water reminders

    static let waterCategory = "WATER", waterLogAction = "WATER_LOG"
    static let nudgeEveryKey = "drinks.nudge.every", nudgeStartKey = "drinks.nudge.start", nudgeEndKey = "drinks.nudge.end"
    static var nudgeEvery: Int { let v = UserDefaults.standard.integer(forKey: nudgeEveryKey); return v > 0 ? v : 2 }      // hours
    static var nudgeStart: Int { let v = UserDefaults.standard.integer(forKey: nudgeStartKey); return v > 0 ? v : 9 }      // 9 AM
    static var nudgeEnd: Int { let v = UserDefaults.standard.integer(forKey: nudgeEndKey); return v > 0 ? v : 19 }         // 7 PM

    /// The whole day's water reminders, planned ahead (today's remaining ones and tomorrow's), so they come even when
    /// Keel isn't opened. A reminder you're already on pace for is skipped, and the plan is redone whenever water is
    /// logged here, on your Apple Watch, or by your HidrateSpark or another app through Apple Health.
    /// (It used to plan one reminder at a time and only when Keel was open, so most never came.)
    static func scheduleWaterNudge(now: Date = Date()) {
        Task { await planWaterNudges(now: now) }
    }

    static func planWaterNudges(now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let on = UserDefaults.standard.object(forKey: "drinks.nudge") as? Bool ?? true
        let water = waterToday, goalToday = goal, goalTomorrow = baseGoal
        let every = max(1, nudgeEvery), first = min(nudgeStart, 22), last = max(first, min(nudgeEnd, 23))
        do {
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("drinks.water") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard on else { return }
            let cal = Calendar.current
            for dayOffset in 0...1 {
                let goal = dayOffset == 0 ? goalToday : goalTomorrow
                if dayOffset == 0 && water >= goal { continue }                       // today's goal reached: no more today
                guard let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
                for h in stride(from: first, through: last, by: every) {
                    guard let at = cal.date(bySettingHour: h, minute: 0, second: 0, of: day), at > now.addingTimeInterval(60) else { continue }
                    // How much you'd want by then, spread evenly across the reminder hours.
                    let share = Double(h - first + every) / Double(last - first + every)
                    let pace = Int(Double(goal) * min(1, share))
                    if dayOffset == 0 && water >= pace { continue }                    // already on pace for this one
                    let c = UNMutableNotificationContent()
                    c.title = "Time for some water"
                    c.body = dayOffset == 0
                        ? "\(format(water)) so far. Aim for about \(format(pace)) by \(at.formatted(date: .omitted, time: .shortened))."
                        : "Aim for about \(format(pace)) by \(at.formatted(date: .omitted, time: .shortened)). Tap Log a glass when you've had one."
                    c.sound = .default
                    c.categoryIdentifier = waterCategory
                    c.userInfo = ["water": true]
                    c.threadIdentifier = "water"
                    try? await center.addKeel(UNNotificationRequest(identifier: "drinks.water.\(dayOffset).\(h)", content: c,
                        trigger: UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)))
                }
            }
        }
    }

    /// "Log a glass" on a water reminder: logged without opening Keel (and saved to Apple Health).
    static var waterCategoryDefinition: UNNotificationCategory {
        let glass = waterSizes.first?.label ?? "a glass"
        return UNNotificationCategory(identifier: waterCategory,
                                      actions: [UNNotificationAction(identifier: waterLogAction, title: "Log \(glass.lowercased()) 💧", options: [])],
                                      intentIdentifiers: [])
    }
}

struct DrinksCard: View {
    @State private var tick = 0
    @AppStorage(Drinks.goalKey) private var baseGoal = 2_000
    var body: some View {
        let _ = (tick, baseGoal)
        let goal = Drinks.goal
        let tn = BodyMath.tonight(BodyEngine.shared.days, base: BodyPrefs.sleepNeed)
        let cutoff = Drinks.cutoff(bedtime: tn.bedtime)
        let caffeine = Drinks.caffeineToday, water = Drinks.waterToday
        VStack(alignment: .leading, spacing: 10) {
            Label("Caffeine & water", systemImage: "cup.and.saucer.fill").font(DS.Font.headline).foregroundStyle(.brown)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Drinks.presets, id: \.kind) { p in
                        Button { Drinks.add(p); tick += 1 } label: {
                            VStack(spacing: 4) {
                                Image(systemName: p.icon).font(.title3)
                                Text(p.label).font(.caption2)
                            }
                            .frame(width: 70, height: 58)
                            .background(DS.Palette.canvas, in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Log \(p.label)")
                    }
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Water").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    ProgressView(value: min(1, Double(water) / Double(max(1, goal)))).tint(.cyan)
                    Text("\(Drinks.format(water)) of \(Drinks.format(goal))").font(.caption2).monospacedDigit()
                    ForEach(Drinks.extras, id: \.reason) { x in
                        Text("+\(Drinks.format(x.ml)) · \(x.reason)").font(.caption2).foregroundStyle(.cyan)
                    }
                    if !WaterHealth.otherSources.isEmpty {
                        Text("Includes " + WaterHealth.otherSources.joined(separator: ", ")).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    } else if WaterHealth.lastChecked != nil {
                        Text("No water from other apps today. Using HidrateSpark? Turn on Apple Health → Water in its settings, and in iPhone Settings → Health → Data Access → Keel, allow Water.")
                            .font(.caption2).foregroundStyle(DS.Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Caffeine").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    Text("\(caffeine) mg").font(DS.Font.headline).monospacedDigit().foregroundStyle(caffeine > 400 ? .red : DS.Palette.ink)
                }
            }
            Text(Date() < cutoff
                 ? "Last caffeine by \(cutoff.formatted(date: .omitted, time: .shortened)) to sleep well by \(tn.bedtime.formatted(date: .omitted, time: .shortened))."
                 : "Past your caffeine cut-off for tonight. Water or decaf from here.")
                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            if !Drinks.today.isEmpty {
                Button("Undo last", systemImage: "arrow.uturn.backward") { Drinks.undoLast(); tick += 1 }.font(.caption)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: WaterHealth.changed)) { _ in tick += 1 }
        .task { await WaterHealth.refresh(); tick += 1 }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PremiumSurface() }
    }
}

// MARK: - Today's workout pick

enum WorkoutPick {
    struct Pick { let title: String; let detail: String; let minutes: Int; let icon: String }

    static func pick(tide: Int?, swell: Int) -> Pick {
        let target = BodyMath.swellTarget(tide)
        if swell > target.upperBound {
            return Pick(title: "You've done enough today", detail: "Swell is already above your target. Stretch, walk and rest so tomorrow's Tide stays high.", minutes: 15, icon: "figure.cooldown")
        }
        guard let t = tide else {
            return Pick(title: "Easy movement", detail: "A brisk walk or light ride, 20–30 minutes. Keel will tailor this once it knows your Tide.", minutes: 30, icon: "figure.walk")
        }
        if t >= 67 { return Pick(title: "Push day", detail: "Intervals, a hard run or heavy strength work, 40–60 minutes. Your body is ready for it.", minutes: 50, icon: "figure.run") }
        if t >= 34 { return Pick(title: "Steady day", detail: "Moderate cardio or strength, 30–45 minutes, at a pace where you could still talk.", minutes: 40, icon: "figure.strengthtraining.traditional") }
        return Pick(title: "Recovery day", detail: "Rest, or something gentle: a walk, stretching or yoga, 20–30 minutes.", minutes: 25, icon: "figure.yoga")
    }

    /// Puts it in your first free slot today that's long enough (before 8 PM).
    @MainActor static func block(_ p: Pick) -> Date? {
        let svc = CalendarService.shared
        guard let slot = svc.freeSlots(minMinutes: p.minutes + 10, from: Date().addingTimeInterval(15 * 60), until: 20).first else { return nil }
        let e = EKEvent(eventStore: svc.store)
        e.calendar = svc.store.defaultCalendarForNewEvents
        e.title = "\(p.title)"
        e.startDate = slot.start
        e.endDate = slot.start.addingTimeInterval(Double(p.minutes * 60))
        e.notes = p.detail
        guard (try? svc.store.save(e, span: .thisEvent)) != nil else { return nil }
        svc.invalidateEvents()
        return slot.start
    }
}

struct WorkoutPickCard: View {
    let tide: Int?
    let swell: Int
    @State private var message: String?
    var body: some View {
        let p = WorkoutPick.pick(tide: tide, swell: swell)
        VStack(alignment: .leading, spacing: 8) {
            Label("Today's workout", systemImage: p.icon).font(DS.Font.headline).foregroundStyle(BodyStyle.swell)
            Text(p.title).font(DS.Font.body.weight(.semibold))
            Text(p.detail).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            Button {
                if let at = WorkoutPick.block(p) { message = "Added at \(at.formatted(date: .omitted, time: .shortened))."; Haptics.success() }
                else { message = "No free \(p.minutes)-minute slot left today." }
            } label: { Label("Put it on my calendar", systemImage: "calendar.badge.plus") }
                .buttonStyle(.bordered).font(DS.Font.caption)
            if let c = BodyMapData.caution() { Label(c, systemImage: "figure.stand").font(.caption).foregroundStyle(.orange) }
            if let message { Text(message).font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PremiumSurface() }
    }
}

// MARK: - Mood × body

extension BodyMath {
    /// Plain-language links between your mood, focus, sleep and Tide (only when there's enough to say something).
    static func moodInsights(moods: [(day: Date, mood: Int)], focus: [(day: Date, finished: Bool)], days: [BodyDay]) -> [String] {
        let cal = Calendar.current
        var byDay: [Date: BodyDay] = [:]
        for d in days { byDay[cal.startOfDay(for: d.day)] = d }
        func avg(_ v: [Int]) -> Double { Double(v.reduce(0, +)) / Double(max(1, v.count)) }
        var out: [String] = []

        let short = moods.filter { m in byDay[cal.startOfDay(for: m.day)].map { $0.hasSleep && $0.asleep < 360 } ?? false }.map(\.mood)
        let rested = moods.filter { m in byDay[cal.startOfDay(for: m.day)].map { $0.asleep >= 420 } ?? false }.map(\.mood)
        if short.count >= 3, rested.count >= 3 {
            let diff = avg(rested) - avg(short)
            if abs(diff) >= 0.3 {
                out.append(String(format: "After nights under 6 hours your mood is %.1f points %@ (%.1f vs %.1f after 7+ hours).",
                                  abs(diff), diff > 0 ? "lower" : "higher", avg(short), avg(rested)))
            }
        }
        let high = moods.filter { m in (byDay[cal.startOfDay(for: m.day)]?.tide ?? 0) >= 67 }.map(\.mood)
        let low = moods.filter { m in (byDay[cal.startOfDay(for: m.day)]?.tide ?? 100) < 34 }.map(\.mood)
        if high.count >= 3, low.count >= 3 {
            out.append(String(format: "On high-Tide days your mood averages %.1f; on low-Tide days %.1f.", avg(high), avg(low)))
        }
        let fHigh = focus.filter { f in (byDay[cal.startOfDay(for: f.day)]?.tide ?? 0) >= 67 }
        let fLow = focus.filter { f in (byDay[cal.startOfDay(for: f.day)]?.tide ?? 100) < 34 }
        if fHigh.count >= 4, fLow.count >= 4 {
            let a = Double(fHigh.filter(\.finished).count) / Double(fHigh.count) * 100
            let b = Double(fLow.filter(\.finished).count) / Double(fLow.count) * 100
            out.append(String(format: "You finish %.0f%% of focus sessions on high-Tide days and %.0f%% on low-Tide days.", a, b))
        }
        return out
    }
}

struct MoodBodyCard: View {
    // Only what it uses: the newest 90 check-ins and 300 sessions (it loaded the whole history).
    @Query(Limits.checkIns(90)) private var checkIns: [CheckIn]
    @Query(Limits.sessions(300)) private var sessions: [FocusSession]
    var body: some View {
        let insights = BodyMath.moodInsights(
            moods: checkIns.prefix(90).filter { $0.mood > 0 }.map { (day: $0.day, mood: $0.mood) },
            focus: sessions.prefix(300).filter { $0.endedAt != nil }.map { (day: $0.startedAt, finished: !$0.brokeEarly) },
            days: BodyEngine.shared.days)
        VStack(alignment: .leading, spacing: 8) {
            Label("Mood & focus", systemImage: "face.smiling").font(DS.Font.headline).foregroundStyle(.yellow)
            if insights.isEmpty {
                Text("Do your mood check-ins and focus sessions for a couple of weeks; Keel will show how your sleep and Tide affect them.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else {
                ForEach(insights, id: \.self) { Text("• \($0)").font(DS.Font.caption) }
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PremiumSurface() }
    }
}


/// Water and caffeine in Apple Health: Keel saves what you log there, and counts water other apps saved (your
/// Apple Watch, a smart bottle, another tracker) so the total matches Health.
@MainActor
enum WaterHealth {
    private static let store = HKHealthStore()
    private static let water = HKQuantityType(.dietaryWater), caffeine = HKQuantityType(.dietaryCaffeine)
    /// Water other apps logged today (ml). Refreshed when Body opens.
    static var otherAppsToday = 0

    /// Asks once for saving water and caffeine and for READING water (so HidrateSpark, your Apple Watch and other
    /// apps count). Asking only when saving was undecided meant phones that had answered before never got the
    /// reading question, and water from other apps stayed at zero.
    private static func authorize() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let d = UserDefaults.standard
        if store.authorizationStatus(for: water) == .notDetermined || !d.bool(forKey: "water.health.asked.v3") {
            try? await store.requestAuthorization(toShare: [water, caffeine], read: [water, caffeine])
            d.set(true, forKey: "water.health.asked.v3")
        }
        return store.authorizationStatus(for: water) == .sharingAuthorized
    }

    /// Names of the other apps that logged water today (e.g. "HidrateSpark"), for the water card.
    static var otherSources: [String] = []

    static func save(_ d: Drink) async {
        guard await authorize() else { return }
        let meta: [String: Any] = [HKMetadataKeyExternalUUID: d.id.uuidString]
        var samples: [HKQuantitySample] = []
        if d.water > 0 { samples.append(HKQuantitySample(type: water, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: Double(d.water)), start: d.at, end: d.at, metadata: meta)) }
        if d.caffeine > 0, store.authorizationStatus(for: caffeine) == .sharingAuthorized {
            samples.append(HKQuantitySample(type: caffeine, quantity: HKQuantity(unit: .gramUnit(with: .milli), doubleValue: Double(d.caffeine)), start: d.at, end: d.at, metadata: meta))
        }
        if !samples.isEmpty { try? await store.save(samples) }
    }

    static func remove(_ id: UUID) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let pred = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString])
        for t in [water, caffeine] where store.authorizationStatus(for: t) == .sharingAuthorized {
            _ = try? await store.deleteObjects(of: t, predicate: pred)
        }
    }

    /// Today's water from other apps (not Keel's own entries, which are already counted).
    /// `ask`: allowed to show the Health permission sheet (only from Body or when you log a drink, never at launch).
    static func refresh(ask: Bool = false) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if ask { _ = await authorize() } else if !UserDefaults.standard.bool(forKey: "water.health.asked.v3") { return }
        let start = Calendar.current.startOfDay(for: Date())
        let pred = HKQuery.predicateForSamples(withStart: start, end: Date().addingTimeInterval(60))
        let desc = HKSampleQueryDescriptor(predicates: [.quantitySample(type: water, predicate: pred)], sortDescriptors: [])
        guard let found = try? await desc.result(for: store) else { return }
        // Skip only the drinks this iPhone already counts (matched by their id). Skipping everything "from Keel" also
        // dropped water logged with Keel on your Apple Watch or another device: water that never showed up here.
        let local = Set(await MainActor.run { Drinks.today.map(\.id.uuidString) })
        let others = found.filter { s in !((s.metadata?[HKMetadataKeyExternalUUID] as? String).map(local.contains) ?? false) }
        let total = Int(others.reduce(0) { $0 + $1.quantity.doubleValue(for: .literUnit(with: .milli)) })
        let names = Array(Set(others.map { $0.sourceRevision.source.name })).sorted()
        lastChecked = Date()
        if total != otherAppsToday || names != otherSources {
            otherAppsToday = total
            otherSources = names
            await MainActor.run { NotificationCenter.default.post(name: changed, object: nil) }     // water cards redraw
        }
    }

    /// Posted when water from Apple Health changes, so every water card shows it at once.
    static let changed = Notification.Name("keel.water.changed")
    static var lastChecked: Date?
    private static var observer: HKObserverQuery?

    /// While Keel runs, Apple Health tells it the moment new water arrives (your HidrateSpark syncing, a glass on
    /// your Apple Watch): the total updates and the day's reminders re-plan, without reopening Keel.
    static func startObserving() {
        guard observer == nil, HKHealthStore.isHealthDataAvailable(), UserDefaults.standard.bool(forKey: "water.health.asked.v3") else { return }
        let q = HKObserverQuery(sampleType: water, predicate: nil) { _, done, _ in
            Task { @MainActor in
                await WaterHealth.refresh()
                Drinks.scheduleWaterNudge()
                done()
            }
        }
        observer = q
        store.execute(q)
    }
}
