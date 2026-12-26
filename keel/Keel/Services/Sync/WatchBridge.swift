import Foundation
import SwiftData
import WatchConnectivity

/// iPhone side of the Apple Watch link: sends a snapshot of your day, applies taps made on the watch.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func push(_ ctx: ModelContext) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled else { return }
        let cal = Calendar.current
        let endOfDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let open = ((try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? []).filter { !$0.isDone }
        let dueToday = open.filter { ($0.dueDate ?? .distantFuture) < endOfDay }
            .sorted { ($0.dueDate ?? .distantFuture, -$0.priority.rawValue) < ($1.dueDate ?? .distantFuture, -$1.priority.rawValue) }
        let energy = EnergyLevel(rawValue: UserDefaults.standard.integer(forKey: "energy")) ?? .medium
        let next = ADHDCoach.nextThing(tasks: open, energy: energy)

        let stacks = (try? ctx.fetch(FetchDescriptor<HabitStack>())) ?? []
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>())) ?? []
        let today = cal.startOfDay(for: Date())
        let logs = RecentData.habitLogs(ctx).filter { $0.day == today }
        let habitRows: [WatchPayload.HabitRow] = stacks.filter(\.isActive).flatMap { s in
            habits.filter { $0.stackId == s.id }.sorted { $0.orderInStack < $1.orderInStack }.map { h in
                WatchPayload.HabitRow(id: h.id, name: h.name, icon: h.icon, stack: s.name, doneToday: logs.contains { $0.habitId == h.id })
            }
        }

        let events = CalendarService.shared.events(from: Date(), to: endOfDay).filter { !$0.isAllDay }.prefix(5)
            .map { WatchPayload.EventRow(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate,
                                         video: MeetingLink.find($0).flatMap(MeetingLink.service)) }

        var payload = WatchPayload(
            nextThing: next?.title, nextThingStep: next?.microSteps.first { !$0.done }?.text,
            tasks: dueToday.filter { t in !(t.blockedById.map { b in dueToday.contains { $0.id == b } } ?? false) }.prefix(20).map { .init(id: $0.id, title: $0.title, due: $0.dueDate, hasTime: $0.hasDueTime, priority: $0.priority.rawValue) },
            habits: habitRows, events: Array(events), focusEndsAt: ShutdownManager.shared.endsAt)

        // Everything else the watch shows
        payload.energy = energy.rawValue
        payload.checkedInMood = RecentData.checkIns(ctx).first { cal.isDateInToday($0.day) }?.mood
        payload.mail = RecentData.unread(ctx)
            .filter { !$0.isRead && !$0.isArchived && ($0.category == .important || $0.category == .actionable) && !MailNoise.isAutomated($0) }
            .prefix(8)
            .map { .init(id: $0.id, from: $0.fromName.isEmpty ? $0.from : $0.fromName, subject: $0.subject, summary: $0.aiSummary ?? $0.snippet) }
        payload.promises = ((try? ctx.fetch(FetchDescriptor<Commitment>())) ?? [])
            .filter { $0.status == .open && !$0.likelyKept && $0.effectiveDue < endOfDay }
            .map { "\($0.promise) · \($0.displayName)" }
        payload.followUps = ((try? ctx.fetch(FetchDescriptor<FollowUp>())) ?? []).filter(\.isDue)
            .map { $0.recipientName.isEmpty ? $0.recipient : $0.recipientName }
        payload.people = ((try? ctx.fetch(FetchDescriptor<Person>())) ?? []).filter(\.isDue)
            .map { .init(id: $0.id, name: $0.name, phone: $0.phone, lastContact: $0.lastContact) }
        payload.countdowns = ((try? ctx.fetch(FetchDescriptor<Countdown>(sortBy: [SortDescriptor(\.date)]))) ?? [])
            .filter { $0.daysLeft >= 0 }.prefix(6).map { .init(title: $0.title, emoji: $0.emoji, date: $0.date) }
        let allTasks = (try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? []
        payload.doneToday = allTasks.filter { ($0.completedAt.map { cal.isDateInToday($0) } ?? false) || ($0.lastCompletedOccurrence.map { cal.isDateInToday($0) } ?? false) }.count
        payload.projects = ((try? ctx.fetch(FetchDescriptor<Project>())) ?? []).filter { !$0.isArchived }.map { p in
            let pt = allTasks.filter { $0.projectId == p.id }
            return .init(name: p.name, emoji: p.emoji, done: pt.filter(\.isDone).count, total: pt.count)
        }
        let weekStart = cal.date(byAdding: .day, value: -6, to: today)!
        let weekFocus = RecentData.focus(ctx, since: cal.date(byAdding: .day, value: -1, to: weekStart) ?? weekStart)
        payload.focusMinutesWeek = weekFocus
            .filter { ($0.endedAt ?? .distantPast) >= weekStart }
            .reduce(0) { $0 + Int((($1.endedAt ?? $1.startedAt).timeIntervalSince($1.startedAt)) / 60) }
        let sessions = weekFocus.filter { $0.endedAt != nil }
        payload.focusDays = (0..<7).reversed().map { i in
            let d = cal.date(byAdding: .day, value: -i, to: today)!
            return sessions.filter { cal.isDate($0.startedAt, inSameDayAs: d) }
                .reduce(0) { $0 + Int((($1.endedAt ?? $1.startedAt).timeIntervalSince($1.startedAt)) / 60) }
        }
        payload.moodWeek = RecentData.checkIns(ctx, since: weekStart)
            .filter { $0.day >= weekStart }.sorted { $0.day < $1.day }
            .map { .init(day: $0.day, mood: $0.mood, energy: $0.energy) }
        let doses = RecentData.doses(ctx)
        payload.meds = ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive).flatMap { m in
            m.times.sorted().map { slot in
                WatchPayload.MedRow(id: m.id, name: m.name, slot: slot, takenAt: MedEngine.taken(m, slot: slot, doses: doses)?.takenAt)
            }
        }
        payload.momentum = Momentum.today(ctx: ctx).total
        payload.achievementsUnlocked = Momentum.achievements(ctx: ctx).filter(\.unlocked).count
        payload.scheduledMail = ((try? ctx.fetch(FetchDescriptor<ScheduledMail>())) ?? []).count
        payload.briefing = Briefing.latest
        payload.routines = RoutineStore.all
        if let sp = SavePoints.latest, Date().timeIntervalSince(sp.createdAt) < 12 * 3600 {
            payload.savePoint = sp.title + (sp.next.map { " · Next: \($0)" } ?? "")
        }
        let meds = (try? ctx.fetch(FetchDescriptor<Medication>())) ?? []
        if meds.contains(where: { FocusForecast.timing(for: $0).profile != .none }) {
            let todayCheckIn = RecentData.checkIns(ctx).first(where: { cal.isDateInToday($0.day) })
            let doses = (try? ctx.fetch(FetchDescriptor<MedDose>())) ?? []
            let sessions = (try? ctx.fetch(FetchDescriptor<FocusSession>(sortBy: [SortDescriptor(\.startedAt)]))) ?? []
            let f = FocusForecast.build(meds: meds, doses: doses, sleepHours: todayCheckIn?.sleepHours, sessions: sessions)
            payload.focusWindow = f.peaks.first { $0.end > Date() }?.label
        }
        payload.food = Self.foodLines(ctx: ctx)
        payload.body = BodyScores.today()
        payload.water = Self.water()
        payload.bodyMore = Self.bodyMore()
        payload.suggestions = Autopilot.pending(ctx: ctx).prefix(8).map {
            .init(id: $0.id, title: $0.title, detail: $0.kind == "reply" ? String($0.payload.prefix(240)) : $0.detail, accept: $0.acceptLabel, icon: $0.icon)
        }
        payload.dopamine = DopamineItem.all.filter { $0.course == "starter" || $0.course == "main" }.map(\.title)
        let doneDays = Set(allTasks.compactMap(\.completedAt).map { cal.startOfDay(for: $0) })
        payload.weekDone = allTasks.filter { ($0.completedAt ?? .distantPast) >= weekStart }.count
        var streakDay = doneDays.contains(today) ? today : cal.date(byAdding: .day, value: -1, to: today)!
        var streak = 0
        while doneDays.contains(streakDay) { streak += 1; streakDay = cal.date(byAdding: .day, value: -1, to: streakDay)! }
        payload.doneStreak = streak
        payload.worldClock = (UserDefaults.standard.string(forKey: "worldclock.zones") ?? "")
            .split(separator: ",").map(String.init).filter { !$0.isEmpty }
        payload.calm = UserDefaults.standard.bool(forKey: Prefs.calm)
        payload.deliveries = ((try? ctx.fetch(FetchDescriptor<Delivery>())) ?? [])
            .filter { !$0.isArchived && $0.status != "delivered" }.prefix(6)
            .map { d in
                let label = d.status == "out" ? "Out for delivery" :
                    d.expected.map { Calendar.current.isDateInToday($0) ? "Arriving today" : "Arriving \($0.formatted(.dateTime.weekday(.abbreviated)))" } ?? "Shipped"
                return .init(title: d.title, carrier: d.carrier, status: label)
            }
        if let r = ((try? ctx.fetch(FetchDescriptor<Reservation>(sortBy: [SortDescriptor(\.start)]))) ?? [])
            .first(where: { !$0.isHidden && $0.start > Date().addingTimeInterval(-3600) && $0.start < Date().addingTimeInterval(7 * 86_400) }) {
            payload.nextTrip = [r.title, r.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()), r.confirmation.isEmpty ? nil : r.confirmation]
                .compactMap { $0 }.joined(separator: " · ")
        }
        payload.unreadCount = (try? ctx.fetchCount(FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isRead && !$0.isArchived }))) ?? 0
        let subs = ((try? ctx.fetch(FetchDescriptor<Subscription>())) ?? []).filter { !$0.isHidden && $0.kind == "subscription" }
        if !subs.isEmpty {
            payload.subscriptionsMonthly = String(format: "%@%.0f/mo", subs[0].currency, subs.reduce(0) { $0 + $1.monthlyCost })
        }
        if let w = KeelWeather.shared.today {
            payload.weather = .init(temperature: w.temperature, symbol: w.symbol, condition: w.condition,
                                    high: w.high, low: w.low, rainFrom: w.rainStartsAt)
        }
        if let data = WatchCoding.encode(payload) {
            lastPayload = data
            var context: [String: Any] = ["payload": data]
            if let lift = WatchCoding.encode(LiftLink.board(rebuild: true)) { context["lift"] = lift }
            try? WCSession.default.updateApplicationContext(context)
        }
    }

    @MainActor private var lastPayload: Data?

    /// Just the strength workout, so ticking a set shows on your wrist straight away instead of with the next snapshot.
    @MainActor
    func pushLift() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled, let data = WatchCoding.encode(LiftLink.board()) else { return }
        if WCSession.default.isReachable { WCSession.default.sendMessage(["lift": data], replyHandler: nil, errorHandler: nil) }
        if let lastPayload { try? WCSession.default.updateApplicationContext(["payload": lastPayload, "lift": data]) }
        else { WatchPushQueue.schedule(KeelStore.container.mainContext) }
    }

    private static let seenKey = "kitlocal.watch.seen"
    @MainActor
    private func handle(_ data: Data, id: String?, at: Double?) {
        guard let action = WatchCoding.decode(WatchAction.self, data) else { return }
        if let id {                                              // the same tap delivered twice added the task twice
            var seen = UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? []
            guard !seen.contains(id) else { return }
            seen.append(id)
            UserDefaults.standard.set(Array(seen.suffix(60)), forKey: Self.seenKey)
        }
        apply(action, at: at.map { Date(timeIntervalSince1970: $0) } ?? Date())
    }

    /// Runs an action from Apple Watch or an interactive widget.
    @MainActor
    func apply(_ action: WatchAction, at when: Date = Date()) {
        let ctx = KeelStore.container.mainContext
        let late = Date().timeIntervalSince(when)                // how long ago you tapped (the iPhone may have been out of reach)
        switch action {
        case .completeTask(let id):
            if let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first {
                TaskActions.setDone(t, true)
            }
        case .addTask(let text):
            QuickAdd.create(text, in: ctx)
        case .completeHabit(let id):
            if let h = try? ctx.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })).first {
                let last = ((try? ctx.fetch(FetchDescriptor<HabitLog>())) ?? []).filter { $0.habitId == id }.map(\.day).max()
                HabitEngine.complete(h, lastCompletedDay: last, ctx: ctx)
            }
        case .startFocus(let minutes):
            let left = minutes - Int(late / 60)                  // never starts blocking apps for a session that's over
            if left > 0 { ctx.insert(ShutdownManager.shared.start(minutes: left, level: .soft, task: nil)) }
        case .endFocus:
            if late < 300 { ShutdownManager.shared.end(early: true) }          // not a session you started since
        case .moveTaskTomorrow(let id):
            if let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first {
                TaskActions.reschedule(t, to: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!)
            }
        case .setEnergy(let level):
            guard Calendar.current.isDateInToday(when) else { break }
            UserDefaults.standard.set(level, forKey: "energy")
            UserDefaults.standard.set(LocalDay.string(Date()), forKey: "energy.day")
        case .checkIn(let mood):
            let day = Calendar.current.startOfDay(for: when)
            if ((try? ctx.fetch(FetchDescriptor<CheckIn>())) ?? []).first(where: { $0.day == day }) == nil {
                ctx.insert(CheckIn(day: day, mood: mood))
            }
        case .archiveMail(let id):
            if let e = try? ctx.fetch(FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.id == id })).first {
                e.isArchived = true
                if let a = ((try? ctx.fetch(FetchDescriptor<MailAccount>())) ?? []).first(where: { $0.id == e.accountId }) {
                    let pid = e.providerMessageId
                    Task { try? await MailProviderFactory.make(for: a).archive(pid) }
                }
            }
        case .loggedContact(let id):
            if let p = try? ctx.fetch(FetchDescriptor<Person>(predicate: #Predicate { $0.id == id })).first { p.lastContact = max(p.lastContact ?? .distantPast, when) }
        case .parkThought(let text):
            let t = TaskItem(title: text)
            t.fromParkingLot = true
            ctx.insert(t)
        case .acceptSuggestion(let id):
            if let s = try? ctx.fetch(FetchDescriptor<Suggestion>(predicate: #Predicate { $0.id == id })).first {
                Task { @MainActor in _ = await Autopilot.accept(s, ctx: ctx); self.push(ctx) }
            }
        case .dismissSuggestion(let id):
            if let s = try? ctx.fetch(FetchDescriptor<Suggestion>(predicate: #Predicate { $0.id == id })).first { Autopilot.dismiss(s) }
        case .addEvent(let text):
            if (try? QuickEvent.create(text)) == nil { QuickAdd.create(text, in: ctx) }   // no time understood: keep it as a task
        case .capture(let text):
            Task { @MainActor in _ = CaptureInbox.add(title: String(text.prefix(60)), blocks: [NoteBlock(kind: .text, text: text)], ctx: ctx) }
        case .brainDump(let text):
            Task { @MainActor in
                let items = await BrainDumpSorter.sort(text)
                BrainDumpSorter.save(items, ctx: ctx)
                WidgetSync.updateNow(ctx)
            }
        case .loggedBreath(let seconds, let at):
            DailyLog.logBreath(seconds: seconds, at: at, source: "Apple Watch")
        case .loggedRoutine(let name, let steps, let minutes, let at):
            DailyLog.logRoutine(name, steps: steps, minutes: minutes, at: at, source: "Apple Watch")
        case .logDrink(let row):
            Drinks.addFromWatch(row)
        case .undoDrink(let id):
            Drinks.undo(id)
        case .liftEdit(let edit):
            LiftLink.receive(edit)
            pushLift()
            return                                               // only the workout changed: no need to rebuild the day
        case .liftJoined(let id):
            LiftLink.recordedOnWatch(id)
            return
        case .finishLift(let lift, let recorded):
            LiftLink.finish(lift, recorded: recorded)
        case .takeMed(let id, let slot):
            if let m = try? ctx.fetch(FetchDescriptor<Medication>(predicate: #Predicate { $0.id == id })).first {
                MedEngine.take(m, slot: slot, when: when, ctx: ctx)
            }
        case .carryOverToday:
            let cal = Calendar.current
            let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
            for t in ((try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? []) where !t.isDone && (t.dueDate ?? .distantFuture) < end {
                TaskActions.reschedule(t, to: end)
            }
        }
        try? ctx.save()
        push(ctx)
        WidgetSync.updateNow(ctx)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.push(KeelStore.container.mainContext) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }

    /// "Ask Keel" from the watch: answered on the iPhone with Apple Intelligence, reply sent back.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let question = message["ask"] as? String {
            Task { @MainActor in
                let answer = await KeelAssistant.shared.ask(question)
                replyHandler(["answer": answer])
            }
        } else if let data = message["action"] as? Data {
            let id = message["id"] as? String, at = message["at"] as? Double
            Task { @MainActor in self.handle(data, id: id, at: at) }
            replyHandler([:])
        } else {
            replyHandler([:])
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message["action"] as? Data else { return }
        let id = message["id"] as? String, at = message["at"] as? Double
        Task { @MainActor in self.handle(data, id: id, at: at) }
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo["action"] as? Data else { return }
        let id = userInfo["id"] as? String, at = userInfo["at"] as? Double
        Task { @MainActor in self.handle(data, id: id, at: at) }
    }
}

extension WatchBridge {
    /// "Protein 64 / 120 g", "🟢 3 · 🟡 1 · 🔴 0", "Oily fish 1/2 this week", then today's meals.
    static func foodLines(ctx: ModelContext) -> [String]? {
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let week = (try? ctx.fetch(FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.date >= weekStart }, sortBy: [SortDescriptor(\.date)]))) ?? []
        let today = week.filter { Calendar.current.isDateInToday($0.date) }
        guard !week.isEmpty else { return nil }
        let protein = today.reduce(0.0) { $0 + ($1.facts.protein ?? 0) }
        let goal = NutritionGoals.protein(weightKg: nil)
        var lines = ["Protein \(Int(protein)) / \(Int(goal)) g"]
        if !today.isEmpty {
            let g = today.filter { $0.verdict == .green }.count, y = today.filter { $0.verdict == .yellow }.count, r = today.filter { $0.verdict == .red }.count
            lines.append("🟢 \(g) · 🟡 \(y) · 🔴 \(r)")
        }
        lines.append("🐟 Oily fish \(week.filter { $0.tags.contains("oilyfish") }.count)/2 this week")
        lines.append(today.contains { $0.tags.contains("pumpkin") } ? "✓ Pumpkin seeds today" : "Pumpkin seeds: not yet today")
        lines += today.suffix(6).map { "\($0.verdict.emoji) \($0.name)" }
        return lines
    }
}


/// Bundles Apple Watch updates: building the watch's snapshot reads tasks, mail and habits, so doing it on every
/// small change made taps feel heavy. Now it happens once, a moment after things settle (at most every 10 seconds).
@MainActor
enum WatchPushQueue {
    private static var pending: Task<Void, Never>?
    private static var last = Date.distantPast

    static func schedule(_ ctx: ModelContext) {
        pending?.cancel()
        let wait = max(1.5, 10 - Date().timeIntervalSince(last))
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            last = Date()
            WatchBridge.shared.push(ctx)
        }
    }
}
