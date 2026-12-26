import SwiftUI
import WatchConnectivity
import WatchKit
import WidgetKit

@main
struct KeelWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @State private var store = WatchStore.shared
    var body: some Scene {
        WindowGroup {
            WatchRoot().environment(store)
        }
    }
}

private let accent = Color(red: 0.36, green: 0.42, blue: 0.98)
private let calm = Color(red: 0.27, green: 0.70, blue: 0.62)

/// Watch side of the iPhone link. Shows the last snapshot instantly, updates optimistically on taps.
@MainActor @Observable
final class WatchStore: NSObject, WCSessionDelegate {
    static let shared = WatchStore()
    var payload = WatchPayload()
    private(set) var taps = WatchTaps.load()

    /// Today's water: the iPhone's count and anything you've tapped since.
    var water: WatchWater { (payload.water ?? .blank()).with(taps) }

    func drink(_ kind: String, ml: Int, caffeine: Int = 0) {
        taps = WatchTaps.load()                                 // a card may have added one
        let before = water
        let row = WatchWater.Row(kind: kind, at: Date(), ml: ml, caffeine: caffeine)
        taps.added.append(row)
        saveTaps()
        let reached = before.total < before.goal && before.total + ml >= before.goal
        WKInterfaceDevice.current().play(reached ? .success : .click)
        send(.logDrink(row))
    }

    func undoDrink(_ id: UUID) {
        taps = WatchTaps.load()
        taps.added.removeAll { $0.id == id }
        taps.removed.append(id)
        saveTaps()
        WKInterfaceDevice.current().play(.click)
        send(.undoDrink(id))
    }

    /// Taps made on Smart Stack cards, sent now that the app is running.
    func flush() {
        taps = WatchTaps.load()
        guard WCSession.default.activationState == .activated else { return }
        for item in WatchOutbox.waiting() {
            deliver(["action": item.action, "id": item.id, "at": item.at])
            WatchOutbox.sent(item)
        }
    }

    private func saveTaps() {
        taps.save()
        WidgetCenter.shared.reloadTimelines(ofKind: "KeelWatchWater")
    }

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: "payload"), let p = WatchCoding.decode(WatchPayload.self, data) { payload = p }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func send(_ action: WatchAction) {
        guard let data = WatchCoding.encode(action) else { return }
        // An id, because a message can arrive and still report a failure, and is then sent again; and when you tapped,
        // because it may only reach the iPhone hours later.
        deliver(["action": data, "id": UUID().uuidString, "at": Date().timeIntervalSince1970])
    }

    private func deliver(_ packet: [String: Any]) {
        let session = WCSession.default
        if session.isReachable {
            session.sendMessage(packet, replyHandler: nil) { _ in session.transferUserInfo(packet) }
        } else {
            session.transferUserInfo(packet)          // delivered when the iPhone is next available
        }
    }

    func complete(_ task: WatchPayload.TaskRow) {
        payload.tasks.removeAll { $0.id == task.id }
        WKInterfaceDevice.current().play(.success)
        send(.completeTask(task.id))
    }

    func complete(_ habit: WatchPayload.HabitRow) {
        if let i = payload.habits.firstIndex(where: { $0.id == habit.id }) { payload.habits[i].doneToday = true }
        WKInterfaceDevice.current().play(.success)
        send(.completeHabit(habit.id))
    }

    func startFocus(_ minutes: Int) {
        payload.focusEndsAt = Date().addingTimeInterval(Double(minutes * 60))
        WKInterfaceDevice.current().play(.start)
        send(.startFocus(minutes))
    }

    func endFocus() {
        payload.focusEndsAt = nil
        WKInterfaceDevice.current().play(.stop)
        send(.endFocus)
    }

    func add(_ text: String) {
        WKInterfaceDevice.current().play(.click)
        send(.addTask(text))
    }

    func park(_ text: String) {
        WKInterfaceDevice.current().play(.click)
        send(.parkThought(text))
    }

    func moveTomorrow(_ task: WatchPayload.TaskRow) {
        payload.tasks.removeAll { $0.id == task.id }
        WKInterfaceDevice.current().play(.click)
        send(.moveTaskTomorrow(task.id))
    }

    func setEnergy(_ level: Int) {
        payload.energy = level
        WKInterfaceDevice.current().play(.click)
        send(.setEnergy(level))
    }

    func checkIn(_ mood: Int) {
        payload.checkedInMood = mood
        WKInterfaceDevice.current().play(.success)
        send(.checkIn(mood))
    }

    func resolve(_ s: WatchPayload.SuggestionRow, accept: Bool) {
        payload.suggestions?.removeAll { $0.id == s.id }
        WKInterfaceDevice.current().play(accept ? .success : .click)
        send(accept ? .acceptSuggestion(s.id) : .dismissSuggestion(s.id))
    }

    func takeMed(_ m: WatchPayload.MedRow) {
        if let i = payload.meds?.firstIndex(of: m) { payload.meds?[i].takenAt = Date() }
        WKInterfaceDevice.current().play(.success)
        send(.takeMed(m.id, m.slot))
    }

    func archive(_ mail: WatchPayload.MailRow) {
        payload.mail?.removeAll { $0.id == mail.id }
        WKInterfaceDevice.current().play(.success)
        send(.archiveMail(mail.id))
    }

    func contacted(_ person: WatchPayload.PersonRow) {
        payload.people?.removeAll { $0.id == person.id }
        send(.loggedContact(person.id))
    }

    func carryOver() {
        payload.tasks = []
        WKInterfaceDevice.current().play(.success)
        send(.carryOverToday)
    }

    /// Ask Keel: the iPhone answers with Apple Intelligence (needs the iPhone nearby).
    func ask(_ question: String) async -> String {
        guard WCSession.default.isReachable else { return "Your iPhone needs to be nearby to answer." }
        return await withCheckedContinuation { cont in
            WCSession.default.sendMessage(["ask": question], replyHandler: { reply in
                cont.resume(returning: reply["answer"] as? String ?? "No answer.")
            }, errorHandler: { _ in
                cont.resume(returning: "Couldn't reach your iPhone.")
            })
        }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in self.apply(context); self.flush(); WatchLifting.shared.settle() }
    }

    /// A strength set ticked on the iPhone.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let lift = message["lift"] as? Data else { return }
        Task { @MainActor in WatchLifting.shared.receive(lift) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.apply(applicationContext) }
    }

    private func apply(_ context: [String: Any]) {
        if let lift = context["lift"] as? Data { WatchLifting.shared.receive(lift) }
        flush()
        // The same day again (only the workout changed): nothing to redraw.
        guard let data = context["payload"] as? Data, data != UserDefaults.standard.data(forKey: "payload"),
              let p = WatchCoding.decode(WatchPayload.self, data) else { return }
        payload = p
        if let w = p.water { taps.settle(with: w); taps.save() }
        UserDefaults.standard.set(data, forKey: "payload")
        // Share with the watch-face complications and refresh them.
        UserDefaults(suiteName: "group.com.briangreenejr.keel")?.set(data, forKey: "watch.payload")
        WidgetCenter.shared.reloadAllTimelines()
        for c in WatchCards.all { WidgetCenter.shared.invalidateRelevance(ofKind: c.kind) }
    }
}

// MARK: - Screens

struct WatchRoot: View {
    @Environment(WatchStore.self) private var store

    @State private var opened: Place?              // from a complication or a Smart Stack card
    @Environment(\.scenePhase) private var phase
    private enum Place: String, Hashable { case water, strength, meds, routines, calendar, body }

    var body: some View {
        NavigationStack {
            List {
                NowCard()
                    .listRowBackground(Color.clear)

                if let sp = store.payload.savePoint {
                    Label { Text("You were: \(sp)").font(.caption2).lineLimit(3) } icon: { Image(systemName: "bookmark.fill").foregroundStyle(accent) }
                }
                if let w = store.payload.focusWindow {
                    Label { Text("Best focus: \(w)").font(.caption2) } icon: { Image(systemName: "lightbulb").foregroundStyle(.indigo) }
                }
                if let s = store.payload.suggestions, !s.isEmpty {
                    link("Keel prepared \(s.count)", "lightbulb", accent, nil) { SuggestionsPage() }
                }

                if store.payload.checkedInMood == nil, WatchShow.shows("How are you?", hidden) { CheckInRow() }

                link("Body", "water.waves", BodyInk.tide, todayScores?.tide.map { "Tide \($0)%" }) { WatchBodyPage() }
                link("Water", "drop.fill", BodyInk.water, store.water.text(store.water.total)) { WaterPage() }
                link("Workout", "figure.run", .green, WatchWorkout.shared.state == .running ? "Live" : nil) { WorkoutPage(scores: todayScores) }
                link("Strength", "dumbbell.fill", BodyInk.swell, strengthBadge) { StrengthPage() }
                Section {
                    link("Today", "checklist", accent, "\(store.payload.tasks.count)") { TasksPage() }
                    link("Calendar", "calendar", .red, store.payload.events.first(where: { $0.end > Date() }).map { $0.start.formatted(date: .omitted, time: .shortened) }) { AgendaPage() }
                    link("Inbox", "tray.fill", .blue, (store.payload.mail?.count ?? 0) > 0 ? "\(store.payload.mail!.count)" : nil) { InboxPage() }
                    link("Habits", "link", .purple, "\(store.payload.habits.filter(\.doneToday).count)/\(store.payload.habits.count)") { HabitsPage() }
                    link("Focus", "moon.zzz.fill", .indigo, nil) { FocusPage() }
                }
                Section {
                    link("Ask Keel", "questionmark.bubble", .cyan, nil) { AskPage() }
                    link("Capture", "plus.circle.fill", calm, nil) { AddPage() }
                    link("Breathe", "lungs.fill", .mint, nil) { BreathePage() }
                    link("Smart alarm", "alarm.fill", .indigo, WatchSmartAlarm.shared.armedFor.map { $0.formatted(date: .omitted, time: .shortened) }) { SmartAlarmPage() }
                    if let r = store.payload.routines, !r.isEmpty { link("Routines", "list.number", .orange, nil) { RoutinesPage(routines: r) } }
                    if let d = store.payload.dopamine, !d.isEmpty { link("Need a boost?", "dice.fill", .orange, nil) { BoostPage(items: d) } }
                    if let f = store.payload.food, !f.isEmpty { link("Food", "fork.knife", .green, nil) { ListPage(title: "Food today", items: f) } }
                }
                if store.payload.calm != true {
                    Section {
                        if let p = store.payload.people, !p.isEmpty { link("Keep in touch", "person.2.fill", .pink, "\(p.count)") { PeoplePage() } }
                        if let p = store.payload.promises, !p.isEmpty { link("Promises", "hand.raised.fill", .orange, "\(p.count)") { ListPage(title: "Promises", items: p) } }
                        if let f = store.payload.followUps, !f.isEmpty { link("Awaiting reply", "bubble.left.and.exclamationmark.bubble.right", .teal, "\(f.count)") { ListPage(title: "Awaiting reply", items: f) } }
                        if let c = store.payload.countdowns, !c.isEmpty { link("Countdowns", "hourglass", .yellow, nil) { CountdownsPage() } }
                        if let p = store.payload.projects, !p.isEmpty { link("Projects", "folder.fill", .blue, "\(p.count)") { ProjectsPage() } }
                        if let m = store.payload.meds, !m.isEmpty {
                            link("Meds", "pills.fill", .mint, "\(m.filter { $0.takenAt != nil }.count)/\(m.count)") { MedsPage() }
                        }
                        if let s = store.payload.momentum { link("Momentum", "trophy.fill", .orange, "\(s)") { MomentumPage() } }
                        if let d = store.payload.deliveries, !d.isEmpty { link("Deliveries", "shippingbox.fill", .brown, "\(d.count)") { DeliveriesPage() } }
                        if let m = store.payload.subscriptionsMonthly, WatchShow.shows("Subscriptions", hidden) {
                            HStack {
                                Image(systemName: "creditcard.fill").foregroundStyle(.green).frame(width: 22)
                                Text("Subscriptions")
                                Spacer()
                                Text(m).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        if let m = store.payload.moodWeek, !m.isEmpty { link("Mood", "face.smiling", .yellow, nil) { MoodPage() } }
                        if let z = store.payload.worldClock, !z.isEmpty { link("World clock", "globe", .teal, nil) { WorldClockPage(zones: z) } }
                        link("Day in review", "moon.stars.fill", .indigo, nil) { DayReviewPage() }
                    }
                }
                NavigationLink { WatchShowPage() } label: { Label("Choose what shows", systemImage: "slider.horizontal.3").font(.caption) }
            }
            .navigationTitle("Keel")
            .navigationDestination(item: $opened) { place in destination(place) }
        }
        .onOpenURL { url in if let p = url.host().flatMap(Place.init(rawValue:)) { opened = p } }
        .onChange(of: phase) { _, now in if now == .active { store.flush() } }
    }

    @ViewBuilder private func destination(_ p: Place) -> some View {
        switch p {
        case .water: WaterPage()
        case .strength: StrengthPage()
        case .meds: MedsPage()
        case .routines: RoutinesPage(routines: store.payload.routines ?? [])
        case .calendar: AgendaPage()
        case .body: WatchBodyPage()
        }
    }

    /// Yesterday's scores would throw off today's Swell.
    private var todayScores: BodyScores? { store.payload.body.flatMap { Calendar.current.isDateInToday($0.day) ? $0 : nil } }

    private var strengthBadge: String? {
        if let l = WatchLifting.shared.current { return "\(l.done)/\(l.total)" }
        return WatchLifting.shared.onPhone != nil ? "On iPhone" : nil
    }

    @AppStorage(WatchShow.homeKey) private var hidden = ""

    @ViewBuilder private func link<D: View>(_ title: String, _ icon: String, _ color: Color, _ badge: String?, @ViewBuilder _ dest: () -> D) -> some View {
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

/// Top of the home screen: focus countdown, or your one thing and energy.
struct NowCard: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let end = store.payload.focusEndsAt, end > Date() {
                Label("Focusing", systemImage: "moon.zzz.fill").font(.caption).foregroundStyle(accent)
                Text(timerInterval: Date()...end, countsDown: true)
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
            } else {
                if let w = store.payload.weather {
                    HStack(spacing: 4) {
                        Image(systemName: w.symbol).symbolRenderingMode(.multicolor)
                        Text("\(w.temperature) · H \(w.high) L \(w.low)")
                        if let r = w.rainFrom { Text("☔︎ \(r.formatted(date: .omitted, time: .shortened))") }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
                if let trip = store.payload.nextTrip {
                    Label(trip, systemImage: "airplane").font(.caption2).foregroundStyle(accent).lineLimit(2)
                }
                if let b = store.payload.briefing, Calendar.current.component(.hour, from: Date()) < 11 {
                    Text(b).font(.caption2).foregroundStyle(.secondary).lineLimit(4)
                }
                Text("JUST ONE THING").font(.caption2.weight(.bold)).foregroundStyle(accent)
                Text(store.payload.nextThing ?? "Nothing urgent").font(.headline).lineLimit(3)
                if let step = store.payload.nextThingStep { Text("Start: \(step)").font(.caption2).foregroundStyle(.secondary) }
                HStack(spacing: 4) {
                    ForEach([(1, "battery.25"), (2, "battery.50"), (3, "battery.100.bolt")], id: \.0) { level, icon in
                        Button { store.setEnergy(level) } label: {
                            Image(systemName: icon).font(.caption)
                                .foregroundStyle(store.payload.energy == level ? accent : .secondary)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

struct CheckInRow: View {
    @Environment(WatchStore.self) private var store
    private let faces = ["😞", "😕", "😐", "🙂", "😄"]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("How are you?").font(.caption)
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { m in
                    Button(faces[m - 1]) { store.checkIn(m) }.buttonStyle(.plain).frame(maxWidth: .infinity)
                }
            }
            .font(.title3)
        }
    }
}

struct TasksPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            if store.payload.tasks.isEmpty { Text("All done for today 🎉").foregroundStyle(.secondary) }
            ForEach(store.payload.tasks) { t in
                Button { store.complete(t) } label: {
                    HStack {
                        Image(systemName: "circle").foregroundStyle(t.priority >= 3 ? .red : t.priority == 2 ? .orange : accent)
                        VStack(alignment: .leading) {
                            Text(t.title).lineLimit(2)
                            if let d = t.due, t.hasTime { Text(d, style: .time).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
                .swipeActions {
                    Button { store.moveTomorrow(t) } label: { Label("Tomorrow", systemImage: "sunrise") }.tint(.orange)
                }
            }
        }
        .navigationTitle("Today")
    }
}

struct AgendaPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            let upcoming = store.payload.events.filter { $0.end > Date() }
            if upcoming.isEmpty { Text("Nothing else today").foregroundStyle(.secondary) }
            ForEach(upcoming, id: \.self) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.headline).lineLimit(2)
                    Text("\(e.start.formatted(date: .omitted, time: .shortened)) – \(e.end.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let v = e.video { Label(v, systemImage: "video.fill").font(.caption2).foregroundStyle(.orange) }
                    if e.start > Date() {
                        Text(e.start, style: .relative).font(.caption2).foregroundStyle(accent)
                    } else {
                        // In progress: how long is left (time blindness aid)
                        HStack(spacing: 4) {
                            Text("Now ·")
                            Text(timerInterval: Date()...max(Date(), e.end), countsDown: true).monospacedDigit()
                            Text("left")
                        }
                        .font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
        }
        .navigationTitle("Calendar")
    }
}

struct InboxPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            let mail = store.payload.mail ?? []
            if let n = store.payload.unreadCount, n > 0 {
                Text("\(n) unread · \(mail.count) need you").font(.caption2).foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
            if mail.isEmpty { Text("Nothing important waiting").foregroundStyle(.secondary) }
            ForEach(mail) { m in
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.from).font(.headline).lineLimit(1)
                    Text(m.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                }
                .swipeActions {
                    Button { store.archive(m) } label: { Label("Done", systemImage: "checkmark") }.tint(calm)
                }
            }
        }
        .navigationTitle("Inbox")
    }
}

struct HabitsPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            if store.payload.habits.isEmpty { Text("No habit stacks yet").foregroundStyle(.secondary) }
            ForEach(store.payload.habits) { h in
                Button { if !h.doneToday { store.complete(h) } } label: {
                    HStack {
                        Image(systemName: h.doneToday ? "checkmark.circle.fill" : h.icon).foregroundStyle(h.doneToday ? calm : accent)
                        VStack(alignment: .leading) {
                            Text(h.name).strikethrough(h.doneToday)
                            Text(h.stack).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Habits")
    }
}

struct FocusPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let end = store.payload.focusEndsAt, end > Date() {
                    Text(timerInterval: Date()...end, countsDown: true)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                    Button("End focus", role: .destructive) { store.endFocus() }
                    ParkPage()
                } else {
                    ForEach([15, 25, 50, 90], id: \.self) { m in
                        Button("\(m) minutes") { store.startFocus(m) }.tint(accent)
                    }
                }
                if let mins = store.payload.focusMinutesWeek {
                    Text("This week: \(mins / 60)h \(mins % 60)m focused").font(.caption2).foregroundStyle(.secondary)
                }
                if let days = store.payload.focusDays, days.contains(where: { $0 > 0 }) {
                    let top = max(1, days.max() ?? 1)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(days.enumerated()), id: \.offset) { i, m in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(i == days.count - 1 ? accent : accent.opacity(0.5))
                                .frame(height: max(2, CGFloat(m) / CGFloat(top) * 36))
                        }
                    }
                    .frame(height: 38)
                }
            }
        }
        .navigationTitle("Focus")
    }
}

struct AskPage: View {
    @Environment(WatchStore.self) private var store
    @State private var question = ""
    @State private var answer: String?
    @State private var thinking = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Ask Keel…", text: $question).onSubmit { Task { await ask() } }
                if thinking { ProgressView() }
                if let answer { Text(answer).font(.body) }
                if answer == nil && !thinking {
                    ForEach(["What's next?", "Did I take my meds?", "Where's my package?", "When's my next trip?", "How was my week?"], id: \.self) { q in
                        Button(q) { question = q; Task { await ask() } }.font(.caption2)
                    }
                    Text("Or tap above and speak.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Ask Keel")
    }
    private func ask() async {
        guard !question.isEmpty else { return }
        thinking = true
        answer = await store.ask(question)
        thinking = false
        WKInterfaceDevice.current().play(.notification)
    }
}

struct PeoplePage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            ForEach(store.payload.people ?? []) { p in
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(.headline)
                    if let last = p.lastContact { Text("Last: \(last.formatted(.relative(presentation: .named)))").font(.caption2).foregroundStyle(.secondary) }
                    let digits = p.phone.filter { $0.isNumber || $0 == "+" }
                    HStack {
                        if !digits.isEmpty {
                            Button { open("tel:\(digits)", p) } label: { Image(systemName: "phone.fill") }.tint(calm)
                            Button { open("sms:\(digits)", p) } label: { Image(systemName: "message.fill") }.tint(accent)
                        }
                        Button { store.contacted(p) } label: { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .navigationTitle("Keep in touch")
    }
    private func open(_ s: String, _ p: WatchPayload.PersonRow) {
        if let url = URL(string: s) { WKApplication.shared().openSystemURL(url) }
        store.contacted(p)
    }
}

struct CountdownsPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            ForEach(store.payload.countdowns ?? [], id: \.self) { c in
                let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: c.date)).day ?? 0
                HStack {
                    Text(c.emoji)
                    Text(c.title).lineLimit(2)
                    Spacer()
                    Text(days == 0 ? "Today" : "\(days)d").font(.headline).foregroundStyle(accent)
                }
            }
        }
        .navigationTitle("Countdowns")
    }
}

struct ListPage: View {
    let title: String
    let items: [String]
    var body: some View {
        List { ForEach(items, id: \.self) { Text($0).font(.caption) } }.navigationTitle(title)
    }
}

struct DayReviewPage: View {
    @Environment(WatchStore.self) private var store
    @State private var carried = false
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("\(store.payload.doneToday ?? 0)").font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(calm)
                Text("done today").font(.caption).foregroundStyle(.secondary)
                if !store.payload.tasks.isEmpty {
                    Button(carried ? "Moved to tomorrow" : "Move \(store.payload.tasks.count) left to tomorrow") {
                        store.carryOver(); carried = true
                    }
                    .disabled(carried)
                }
                Text("Work is done. You're allowed to rest.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .navigationTitle("Day in review")
    }
}

struct AddPage: View {
    @Environment(WatchStore.self) private var store
    @State private var text = ""
    @State private var added = false
    @State private var dump = ""
    @State private var dumped = false
    @State private var event = ""
    @State private var eventSent = false
    @State private var capture = ""
    @State private var captured = false

    var body: some View {
        ScrollView { VStack(spacing: 10) {
            TextField("Capture a thought…", text: $capture).onSubmit(sendCapture)   // dictation: it lands in the capture inbox
            if captured { Label("In your capture inbox", systemImage: "tray.and.arrow.down.fill").foregroundStyle(calm).font(.caption) }
            Divider()
            TextField("Add a task…", text: $text).onSubmit(add)    // dictation or Scribble
            Button("Add", action: add).tint(accent).disabled(text.isEmpty)
            if added { Label("Added", systemImage: "checkmark.circle.fill").foregroundStyle(calm).font(.caption) }
            Text("Try “Call mom tomorrow 5pm”").font(.caption2).foregroundStyle(.secondary)
            Divider()
            TextField("New event…", text: $event).onSubmit(sendEvent)
            if eventSent { Label("Added to Calendar", systemImage: "calendar.badge.checkmark").foregroundStyle(calm).font(.caption) }
            Text("Try “Lunch with Sam Friday 1pm”").font(.caption2).foregroundStyle(.secondary)
            Divider()
            TextField("Brain dump…", text: $dump).onSubmit(sendDump)
            if dumped { Label("Sorting on iPhone", systemImage: "brain.head.profile").foregroundStyle(calm).font(.caption) }
            Text("Ramble everything. Keel splits it into tasks, events and notes.").font(.caption2).foregroundStyle(.secondary)
        } }
        .navigationTitle("Capture")
    }

    private func sendEvent() {
        guard !event.isEmpty else { return }
        store.send(.addEvent(event))
        WKInterfaceDevice.current().play(.success)
        event = ""
        eventSent = true
    }

    private func sendCapture() {
        guard !capture.isEmpty else { return }
        store.send(.capture(capture))
        WKInterfaceDevice.current().play(.success)
        capture = ""
        captured = true
    }

    private func sendDump() {
        guard !dump.isEmpty else { return }
        store.send(.brainDump(dump))
        WKInterfaceDevice.current().play(.success)
        dump = ""
        dumped = true
    }

    private func add() {
        guard !text.isEmpty else { return }
        store.add(text)
        text = ""
        added = true
    }
}

struct ProjectsPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            ForEach(store.payload.projects ?? [], id: \.self) { p in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(p.emoji) \(p.name)").lineLimit(2)
                    ProgressView(value: p.total == 0 ? 0 : Double(p.done) / Double(p.total)).tint(calm)
                    Text("\(p.done)/\(p.total) done").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Projects")
    }
}

/// During focus on the watch: park a distracting thought without stopping.
struct ParkPage: View {
    @Environment(WatchStore.self) private var store
    @State private var text = ""
    @State private var parked = 0
    var body: some View {
        VStack(spacing: 4) {
            TextField("Park a thought…", text: $text).onSubmit {
                guard !text.isEmpty else { return }
                store.park(text); text = ""; parked += 1
            }
            if parked > 0 { Text("\(parked) parked for later").font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

/// The last 7 check-ins from the iPhone mood journal.
struct MoodPage: View {
    @Environment(WatchStore.self) private var store
    private let faces = ["😞", "😕", "😐", "🙂", "😄"]
    var body: some View {
        List {
            ForEach(store.payload.moodWeek ?? [], id: \.day) { d in
                HStack {
                    Text(faces[max(0, min(4, d.mood - 1))]).font(.title3)
                    Text(d.day.formatted(.dateTime.weekday(.abbreviated).day()))
                    Spacer()
                    if let e = d.energy { Image(systemName: ["battery.25", "battery.50", "battery.100"][max(0, min(2, e - 1))]).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Mood")
    }
}

/// Today's doses: tap to log as taken (also clears the iPhone reminder).
struct MedsPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            ForEach(store.payload.meds ?? [], id: \.self) { m in
                Button { if m.takenAt == nil { store.takeMed(m) } } label: {
                    HStack {
                        Image(systemName: m.takenAt == nil ? "pills" : "checkmark.circle.fill")
                            .foregroundStyle(m.takenAt == nil ? accent : calm)
                        VStack(alignment: .leading) {
                            Text(m.name)
                            Text(m.takenAt.map { "Taken \($0.formatted(date: .omitted, time: .shortened))" } ?? "Due \(slotLabel(m.slot))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Meds")
    }
    private func slotLabel(_ s: Int) -> String {
        (Calendar.current.date(bySettingHour: s / 60, minute: s % 60, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
    }
}

struct MomentumPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        ScrollView { VStack(spacing: 8) {
            Gauge(value: Double(store.payload.momentum ?? 0), in: 0...100) {
                Text("Momentum")
            } currentValueLabel: { Text("\(store.payload.momentum ?? 0)") }
                .gaugeStyle(.accessoryCircularCapacity).tint(accent).scaleEffect(1.4).padding()
            Text("Momentum only goes up today.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let a = store.payload.achievementsUnlocked { Label("\(a) achievements", systemImage: "trophy.fill").font(.caption) }
            if let w = store.payload.weekDone { Label("\(w) done this week", systemImage: "checkmark.circle").font(.caption) }
            if let s = store.payload.doneStreak, s > 1 { Label("\(s)-day streak", systemImage: "flame.fill").font(.caption).foregroundStyle(.orange) }
        } }
        .navigationTitle("Momentum")
    }
}

struct DeliveriesPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            ForEach(store.payload.deliveries ?? [], id: \.self) { d in
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.title).font(.caption).lineLimit(2)
                    Text("\(d.carrier) · \(d.status)").font(.caption2).foregroundStyle(d.status.contains("today") || d.status.contains("Out") ? accent : .secondary)
                }
            }
        }
        .navigationTitle("Deliveries")
    }
}

struct WorldClockPage: View {
    let zones: [String]
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            List(zones, id: \.self) { id in
                if let z = TimeZone(identifier: id) {
                    HStack {
                        Text(id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id).font(.caption)
                        Spacer()
                        Text(ctx.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: z))).monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle("World Clock")
    }
}

/// One minute of box breathing with a tap on the wrist at each change, for overwhelming moments.
struct BreathePage: View {
    @Environment(WatchStore.self) private var store
    @State private var expanded = false
    @State private var phase = "Ready"
    @State private var round = 0
    @State private var startedAt = Date()
    @State private var logged = false

    /// Every session (even a short one) goes into today's log on the iPhone.
    private func logSession() {
        guard !logged else { return }
        let seconds = Int(Date().timeIntervalSince(startedAt))
        guard seconds >= 20 else { return }
        logged = true
        store.send(.loggedBreath(seconds, startedAt))
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(calm.opacity(0.2))
                Circle().fill(calm.opacity(0.6)).scaleEffect(expanded ? 1 : 0.4)
                Text(phase).font(.headline)
            }
            .frame(width: 120, height: 120)
            Text(round > 0 ? "Round \(round) of 4" : "In 4 · hold 4 · out 4 · hold 4").font(.caption2).foregroundStyle(.secondary)
        }
        .navigationTitle("Breathe")
        .onDisappear { logSession() }
        .task {
            startedAt = Date()
            for r in 1...4 {
                round = r
                phase = "In"; WKInterfaceDevice.current().play(.start)
                withAnimation(.easeInOut(duration: 4)) { expanded = true }
                try? await Task.sleep(for: .seconds(4))
                phase = "Hold"; WKInterfaceDevice.current().play(.click)
                try? await Task.sleep(for: .seconds(4))
                phase = "Out"; WKInterfaceDevice.current().play(.stop)
                withAnimation(.easeInOut(duration: 4)) { expanded = false }
                try? await Task.sleep(for: .seconds(4))
                phase = "Hold"; WKInterfaceDevice.current().play(.click)
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { return }
            }
            phase = "Done"; WKInterfaceDevice.current().play(.success)
            logSession()
        }
    }
}

/// A random healthy boost from the iPhone dopamine menu.
struct BoostPage: View {
    let items: [String]
    @State private var pick: String?
    var body: some View {
        VStack(spacing: 10) {
            Text(pick ?? "Bored or stuck?").font(.headline).multilineTextAlignment(.center)
            Button(pick == nil ? "Pick one for me" : "Another") {
                pick = items.randomElement(); WKInterfaceDevice.current().play(.click)
            }
            .tint(accent)
        }
        .navigationTitle("Boost")
        .onAppear { pick = items.randomElement() }
    }
}

/// Autopilot on the wrist: approve or dismiss what Keel prepared.
struct SuggestionsPage: View {
    @Environment(WatchStore.self) private var store
    var body: some View {
        List {
            ForEach(store.payload.suggestions ?? []) { s in
                VStack(alignment: .leading, spacing: 6) {
                    Label(s.title, systemImage: s.icon).font(.caption.weight(.semibold))
                    Text(s.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(5)
                    HStack {
                        Button(s.accept) { store.resolve(s, accept: true) }.tint(accent)
                        Button { store.resolve(s, accept: false) } label: { Image(systemName: "xmark") }
                    }
                    .font(.caption2)
                }
                .padding(.vertical, 2)
            }
        }
        .navigationTitle("Autopilot")
    }
}

// MARK: - Routines (step timers on the wrist)

struct RoutinesPage: View {
    let routines: [Routine]
    var body: some View {
        List(routines) { r in
            NavigationLink {
                if r.isChecklist { RoutineWatchChecklist(routine: r) } else { RoutineWatchPlayer(routine: r) }
            } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text(r.name).font(.headline)
                        Text(r.isChecklist ? "\(r.steps.count) items · tick list" : "\(r.steps.count) steps · \(r.totalMinutes) min").font(.caption2).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: r.icon).foregroundStyle(.orange) }
            }
        }
        .navigationTitle("Routines")
    }
}

/// A tick-list routine on the wrist: every item at once, tap what's done (like Leaving home).
struct RoutineWatchChecklist: View {
    let routine: Routine
    @Environment(WatchStore.self) private var store
    @State private var done = Set<UUID>()
    @State private var begun = Date()

    var body: some View {
        List {
            ForEach(routine.steps) { step in
                Button {
                    if done.contains(step.id) { done.remove(step.id) } else {
                        done.insert(step.id)
                        if done.count == routine.steps.count {
                            WKInterfaceDevice.current().play(.success)
                            store.send(.loggedRoutine(routine.name, routine.steps.count, max(1, Int(Date().timeIntervalSince(begun) / 60)), Date()))
                        } else { WKInterfaceDevice.current().play(.click) }
                    }
                } label: {
                    Label(step.title, systemImage: done.contains(step.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(done.contains(step.id) ? .green : .primary)
                }
            }
            if done.count == routine.steps.count && !routine.steps.isEmpty {
                Label("All set. Go!", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.headline)
            }
        }
        .navigationTitle(routine.name)
    }
}

struct RoutineWatchPlayer: View {
    let routine: Routine
    @Environment(WatchStore.self) private var store
    @State private var begun = Date()
    @State private var steps: [Routine.Step] = []
    @State private var index = 0
    @State private var started = Date()
    @State private var buzzed = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let step = index < steps.count ? steps[index] : nil
            let left = max(0, Double((step?.minutes ?? 0) * 60) - tl.date.timeIntervalSince(started))
            ScrollView {
                VStack(spacing: 6) {
                    if let step {
                        let live = Routine(name: routine.name, icon: routine.icon, steps: steps, finishBy: routine.finishBy)
                        if let late = live.slack(at: index, stepStarted: started, now: tl.date), late > 0 {
                            Text("\(late) min late").font(.caption2.weight(.bold)).foregroundStyle(.red)
                        }
                        Text("\(index + 1)/\(steps.count)").font(.caption2).foregroundStyle(.secondary)
                        Text(step.title).font(.headline).multilineTextAlignment(.center)
                        Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
                            .font(.system(.title, design: .rounded).monospacedDigit())
                            .foregroundStyle(left == 0 ? .orange : .primary)
                        Button(index + 1 == steps.count ? "Finish" : "Next") {
                            WKInterfaceDevice.current().play(.success)
                            index += 1; started = Date(); buzzed = false
                            if index == steps.count {
                                store.send(.loggedRoutine(routine.name, steps.count, Int(Date().timeIntervalSince(begun) / 60), Date()))
                            }
                        }
                        .tint(.orange)
                        if let skip = steps.dropFirst(index + 1).first(where: \.optional) {
                            Button("Skip “\(skip.title)”") { steps.removeAll { $0.id == skip.id } }.font(.caption2)
                        }
                    } else {
                        Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                        Text("\(routine.name) done").font(.headline)
                    }
                }
            }
            .onChange(of: left == 0) { _, up in
                if up && !buzzed && step != nil { buzzed = true; WKInterfaceDevice.current().play(.notification) }
            }
        }
        .navigationTitle(routine.name)
        .onAppear { if steps.isEmpty { steps = routine.steps; started = Date() } }
    }
}
