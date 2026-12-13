import SwiftUI
import SwiftData
import UserNotifications

/// A 3-minute morning ritual: deal with yesterday's leftovers, pick today's tasks,
/// check them against the time you actually have, then put them on your calendar.
struct PlanRitualView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var tasks: [TaskItem]
    @State private var step = 0
    @State private var picked: Set<UUID> = []
    @State private var blocked: AutoScheduler.Result?
    @State private var prune: [TaskPrune.Suggestion] = []
    @State private var confirmDeleteAll = false
    @State private var showSettings = false
    @AppStorage("plan.endHour") private var endHour = 18

    private let cal = Calendar.current
    private var startOfToday: Date { cal.startOfDay(for: Date()) }
    private var endOfToday: Date { cal.date(byAdding: .day, value: 1, to: startOfToday)! }
    private var open: [TaskItem] { tasks.filter { !$0.isDone && !$0.isSomeday } }
    private var leftovers: [TaskItem] { open.filter { ($0.dueDate ?? .distantFuture) < startOfToday } }
    private var candidates: [TaskItem] {
        let week = cal.date(byAdding: .day, value: 7, to: endOfToday)!
        return open.filter { ($0.dueDate ?? .distantPast) < week || $0.dueDate == nil }
            .sorted { ($0.dueDate ?? .distantFuture, -$0.priority.rawValue) < ($1.dueDate ?? .distantFuture, -$1.priority.rawValue) }
    }
    private var plannedMinutes: Int { open.filter { picked.contains($0.id) }.reduce(0) { $0 + ADHDCoach.calibratedMinutes($1) } }
    private var freeMinutes: Int {
        Int(CalendarService.shared.freeSlots(minMinutes: 15, from: Date(), until: endHour).reduce(0) { $0 + $1.duration } / 60)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step + 1), total: 5).tint(DS.Palette.accent).padding(.horizontal)
                Group {
                    switch step {
                    case 0: clearOutStep
                    case 1: leftoversStep
                    case 2: pickStep
                    case 3: capacityStep
                    default: blockStep
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .navigationTitle(["Clear out", "Yesterday", "Today", "Reality check", "Lock it in"][step])
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Morning planner settings", systemImage: "gearshape") { showSettings = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if step < 4 { Button("Next") { withAnimation(DS.spring) { step += step == 0 && leftovers.isEmpty ? 2 : 1 } } }
                    else { Button("Done") { finish() } }
                }
            }
            .sheet(isPresented: $showSettings) { MorningPlanSettings() }
            .onAppear {
                MorningPlan.markShown()                  // it really opened: don't open it again by itself today
                // Worked out once, so the list doesn't reshuffle while you decide.
                prune = TaskPrune.suggestions(in: open)
                step = !prune.isEmpty ? 0 : (leftovers.isEmpty ? 2 : 1)
                picked = Set(open.filter { ($0.dueDate ?? .distantFuture) < endOfToday && ($0.dueDate ?? .distantPast) >= startOfToday }.map(\.id))
            }
        }
    }

    // 0. Clear out: tasks that are probably dead weight. Less on the list = easier to start.
    private var clearOutStep: some View {
        List {
            Section { } footer: {
                Text("A shorter list is easier to start. These look like they've stopped mattering. Delete what's dead, keep what isn't. Deleted tasks stay in Recently Deleted for 30 days.")
            }
            ForEach(prune) { s in
                if let t = open.first(where: { $0.id == s.id }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t.title).font(DS.Font.headline)
                        Label(s.reason, systemImage: s.icon).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        HStack {
                            Button("Delete", role: .destructive) { drop(s) { TaskActions.delete(t, ctx: ctx) } }
                            Button("Someday") { drop(s) { t.isSomeday = true; t.dueDate = nil; t.updatedAt = Date() } }
                            Button("Keep") { drop(s) { TaskPrune.keep(t) } }
                        }
                        .font(DS.Font.caption).buttonStyle(.bordered)
                    }
                }
            }
            if prune.isEmpty {
                Text("Nothing left to clear ✨").foregroundStyle(DS.Palette.calm)
            } else {
                Section {
                    Button("Delete all \(prune.count)", systemImage: "trash", role: .destructive) { confirmDeleteAll = true }
                }
            }
        }
        .confirmationDialog("Delete \(prune.count) tasks?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete \(prune.count)", role: .destructive) {
                let ids = Set(prune.map(\.id))
                withAnimation(DS.spring) {
                    for t in open where ids.contains(t.id) { TaskActions.delete(t, ctx: ctx) }
                    prune = []
                }
                try? ctx.save()
                Haptics.success()
            }
        } message: { Text("They stay in Recently Deleted for 30 days if you change your mind.") }
    }

    private func drop(_ s: TaskPrune.Suggestion, _ action: () -> Void) {
        withAnimation(DS.spring) {
            action()
            prune.removeAll { $0.id == s.id }
        }
        Haptics.tap()
    }

    // 1. Leftovers: decide, don't drag.
    private var leftoversStep: some View {
        List {
            Section { } footer: { Text("These slipped. No guilt: pick one move for each.") }
            ForEach(leftovers) { t in
                VStack(alignment: .leading, spacing: 6) {
                    Text(t.title).font(DS.Font.headline)
                    HStack {
                        Button("Today") { move(t, days: 0); picked.insert(t.id) }
                        Button("Tomorrow") { move(t, days: 1) }
                        Button("Someday") { t.isSomeday = true; t.dueDate = nil }
                        Button("Done") { TaskActions.setDone(t, true) }
                    }
                    .font(DS.Font.caption).buttonStyle(.bordered)
                }
            }
            if leftovers.isEmpty { Text("All handled ✨").foregroundStyle(DS.Palette.calm) }
        }
    }

    // 2. Pick: what would make today a good day?
    private var pickStep: some View {
        List {
            Section { } footer: { Text("Tick what you'll do today. Fewer is better: 3 to 5 things is a great day.") }
            ForEach(candidates.prefix(40)) { t in
                Button {
                    if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) }
                    Haptics.tap()
                } label: {
                    HStack {
                        Image(systemName: picked.contains(t.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(picked.contains(t.id) ? DS.Palette.accent : .secondary)
                        VStack(alignment: .leading) {
                            Text(t.title).foregroundStyle(DS.Palette.ink)
                            Text("~\(ADHDCoach.calibratedMinutes(t)) min" + (t.dueDate.map { " · due \($0.formatted(.dateTime.weekday(.abbreviated)))" } ?? ""))
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                    }
                }
            }
        }
    }

    // 3. Capacity: time blindness, made visible.
    private var capacityStep: some View {
        List {
            Section {
                let ratio = Double(plannedMinutes) / Double(max(freeMinutes, 1))
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(hm(plannedMinutes)) planned · \(hm(freeMinutes)) free until \(endHour > 12 ? endHour - 12 : endHour) \(endHour >= 12 ? "PM" : "AM")")
                        .font(DS.Font.headline)
                    ProgressView(value: min(ratio, 1)).tint(ratio > 1 ? DS.Palette.warmth : ratio > 0.8 ? .yellow : DS.Palette.calm)
                    Text(ratio > 1 ? "That's more than you have. Untick something below, it'll still be there tomorrow."
                         : ratio > 0.8 ? "Tight but doable. Leave room for surprises." : "Realistic. Nice.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Stepper("Work until \(endHour > 12 ? endHour - 12 : endHour) \(endHour >= 12 ? "PM" : "AM")", value: $endHour, in: 12...23)
            } footer: { Text("Estimates use how long things really take you, not how long you hope.") }
            Section("Today") {
                ForEach(open.filter { picked.contains($0.id) }) { t in
                    HStack {
                        Text(t.title)
                        Spacer()
                        Text("\(ADHDCoach.calibratedMinutes(t))m").foregroundStyle(DS.Palette.inkSoft)
                    }
                    .swipeActions { Button("Not today") { picked.remove(t.id) }.tint(DS.Palette.warmth) }
                }
            }
        }
    }

    // 4. Lock it in: time blocks on the calendar.
    private var blockStep: some View {
        VStack(spacing: DS.Space.l) {
            Image(systemName: "calendar.badge.clock").font(.system(size: 48)).foregroundStyle(DS.Palette.accent).padding(.top, 40)
            Text("Put these on your calendar?").font(DS.Font.title)
            Text("Keel fits them into your free gaps, hardest first while you're fresh, with breaks between.")
                .multilineTextAlignment(.center).foregroundStyle(DS.Palette.inkSoft).padding(.horizontal)
            if let r = blocked {
                Label("\(r.scheduled) blocked" + (r.unscheduled.isEmpty ? "" : " · \(r.unscheduled.count) didn't fit"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(DS.Palette.calm)
            } else {
                Button("Time-block my day") { applyPicks(); blocked = AutoScheduler.scheduleToday(tasks: open.filter { picked.contains($0.id) }, endHour: endHour) }
                    .buttonStyle(.borderedProminent).tint(DS.Palette.accent).controlSize(.large)
                Button("Skip, just make the list") { finish() }
            }
        }
        .padding()
    }

    private func move(_ t: TaskItem, days: Int) {
        TaskActions.reschedule(t, to: cal.date(byAdding: .day, value: days, to: startOfToday)!)
    }

    /// Picked tasks become due today; unpicked ones that were due today move to tomorrow.
    private func applyPicks() {
        for t in open {
            let dueToday = t.dueDate.map { $0 >= startOfToday && $0 < endOfToday } ?? false
            if picked.contains(t.id) && !dueToday && !t.hasDueTime { TaskActions.reschedule(t, to: startOfToday) }
            if !picked.contains(t.id) && dueToday && !t.hasDueTime { TaskActions.reschedule(t, to: cal.date(byAdding: .day, value: 1, to: startOfToday)!) }
        }
    }

    private func finish() {
        if blocked == nil { applyPicks() }
        UserDefaults.standard.set(startOfToday.timeIntervalSince1970, forKey: "plan.lastDay")
        MorningPlan.scheduleReminders()          // today's reminder is no longer needed
        try? ctx.save()
        Haptics.success()
        dismiss()
    }

    private func hm(_ m: Int) -> String { m >= 60 ? "\(m / 60)h\(m % 60 == 0 ? "" : " \(m % 60)m")" : "\(m)m" }
}

/// Morning prompt on Today until you've planned.
struct PlanRitualPrompt: View {
    @State private var show = false
    @AppStorage("plan.lastDay") private var lastDay: Double = 0

    var body: some View {
        if lastDay < Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 {
            Button { show = true } label: {
                GlassCard(tint: DS.Palette.accent) {
                    HStack {
                        Image(systemName: "list.bullet.clipboard").font(.title2).foregroundStyle(DS.Palette.accent)
                        VStack(alignment: .leading) {
                            Text("Plan your day").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                            Text("3 minutes: leftovers, picks, a reality check.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(DS.Palette.inkSoft)
                    }
                }
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $show) { PlanRitualView() }
        }
    }
}

// MARK: - Every morning

/// The planner opens by itself the first time you open Keel each morning, and a reminder nudges you
/// if you haven't opened Keel yet. Executive function help: the day starts with a plan, not a pile.
@MainActor
enum MorningPlan {
    static let autoKey = "plan.auto"
    static let notifyKey = "plan.notify"
    static let hourKey = "plan.notifyHour"
    static let minuteKey = "plan.notifyMinute"
    private static let shownKey = "plan.autoShown"

    static var autoOpen: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    static var notify: Bool { UserDefaults.standard.object(forKey: notifyKey) as? Bool ?? true }
    static var hour: Int { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 8 }
    static var minute: Int { UserDefaults.standard.object(forKey: minuteKey) as? Int ?? 0 }

    private static var today: Double { Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 }
    static var plannedToday: Bool { UserDefaults.standard.double(forKey: "plan.lastDay") >= today }

    static func markShown() { UserDefaults.standard.set(today, forKey: shownKey) }
    private static var due: Bool {
        let h = Calendar.current.component(.hour, from: Date())
        return autoOpen && !plannedToday && (4..<14).contains(h) && UserDefaults.standard.double(forKey: shownKey) < today
    }
    private static var trying = false

    /// Opens the planner once per morning (4 AM to 2 PM), unless you've planned already or turned it off.
    /// Counts as shown only once it's really on screen: something else opening at the same moment (What's new after
    /// an update, a shared link) used to swallow it for the whole day. So it keeps trying for a couple of minutes.
    static func openIfDue() {
        guard due, !trying else { return }
        trying = true
        Task { @MainActor in
            defer { trying = false }
            for _ in 0..<30 {
                guard due, UIApplication.shared.applicationState == .active else { return }
                let r = AppRouter.shared
                if !r.showPlan, !r.showFocus, !r.showCapture, !r.showSettings, r.pendingImport == nil {
                    r.showPlan = true
                    try? await Task.sleep(for: .seconds(2))
                    if !due { return }                   // it opened
                    r.showPlan = false                   // something else was on screen: try again shortly
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    /// One reminder a day for the next week, skipping today if it's already planned or the time has passed.
    static func scheduleReminders() {
        let center = UNUserNotificationCenter.current()
        let ids = (0..<8).map { "plan.morning.\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard notify else { return }
        let cal = Calendar.current
        for d in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: d, to: cal.startOfDay(for: Date())),
                  let at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day), at > Date() else { continue }
            if d == 0 && plannedToday { continue }
            let c = UNMutableNotificationContent()
            c.title = "Plan your day"
            c.body = "3 minutes: clear out, pick 3 to 5 things, check them against your time."
            c.sound = .default
            c.interruptionLevel = .timeSensitive
            c.userInfo = ["deeplink": "com.keel.app://plan"]
            let trigger = UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: at), repeats: false)
            center.add(UNNotificationRequest(identifier: ids[d], content: c, trigger: trigger))
        }
    }
}

struct MorningPlanSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(MorningPlan.autoKey) private var autoOpen = true
    @AppStorage(MorningPlan.notifyKey) private var notify = true
    @AppStorage(MorningPlan.hourKey) private var hour = 8
    @AppStorage(MorningPlan.minuteKey) private var minute = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Open the planner each morning", isOn: $autoOpen)
                    Toggle("Morning reminder", isOn: $notify)
                    if notify {
                        DatePicker("Remind me at", selection: Binding(
                            get: { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date() },
                            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); hour = c.hour ?? 8; minute = c.minute ?? 0 }),
                                   displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("The first time you open Keel each morning, the planner opens by itself. The reminder only comes on days you haven't planned yet.")
                }
            }
            .navigationTitle("Morning Planner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: notify) { MorningPlan.scheduleReminders() }
            .onChange(of: hour) { MorningPlan.scheduleReminders() }
            .onChange(of: minute) { MorningPlan.scheduleReminders() }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Tasks to let go of

/// Finds tasks that are probably dead weight: duplicates, ones that keep getting pushed, long-overdue ones,
/// and old undated ones nobody has touched. Never suggests pinned, repeating, goal, arrival or waiting-on tasks.
@MainActor
enum TaskPrune {
    struct Suggestion: Identifiable, Hashable {
        let id: UUID
        let reason: String
        let icon: String
        let score: Double
    }

    private static let keptKey = "prune.kept.v1"

    /// "Keep" hides a task from these suggestions for 30 days.
    static func keep(_ t: TaskItem) {
        var kept = UserDefaults.standard.dictionary(forKey: keptKey) as? [String: Double] ?? [:]
        let cutoff = Date().addingTimeInterval(-30 * 86_400).timeIntervalSince1970
        kept = kept.filter { $0.value > cutoff }
        kept[t.id.uuidString] = Date().timeIntervalSince1970
        UserDefaults.standard.set(kept, forKey: keptKey)
    }

    static func suggestions(in open: [TaskItem], limit: Int = 12) -> [Suggestion] {
        let now = Date()
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let kept = UserDefaults.standard.dictionary(forKey: keptKey) as? [String: Double] ?? [:]
        let keptCutoff = now.addingTimeInterval(-30 * 86_400).timeIntervalSince1970
        func days(_ d: Date) -> Int { max(0, cal.dateComponents([.day], from: d, to: now).day ?? 0) }
        func norm(_ s: String) -> String {
            s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        }

        let candidates = open.filter { t in
            !t.isPinned && t.recurrence == nil && t.goalId == nil && !t.isWaitingOn
                && !t.tags.contains { $0.hasPrefix("~arrival:") }
                && (kept[t.id.uuidString] ?? 0) < keptCutoff
        }

        // Duplicates: keep the oldest, suggest the rest.
        var firstSeen: [String: TaskItem] = [:]
        var dupes: Set<UUID> = []
        var earlier: [Set<String>] = []        // near-duplicates: "Send budget" and "Send budget update by Friday"
        for t in open.sorted(by: { $0.createdAt < $1.createdAt }) {
            let k = norm(t.title)
            guard k.count >= 3 else { continue }
            if firstSeen[k] != nil { dupes.insert(t.id); continue }
            firstSeen[k] = t
            let words = Set(k.split(separator: " ").map(String.init))
            if words.count >= 4, earlier.contains(where: { e in
                Double(e.intersection(words).count) / Double(e.union(words).count) >= 0.6
            }) { dupes.insert(t.id) }
            if words.count >= 4 { earlier.append(words) }
        }

        var out: [Suggestion] = []
        for t in candidates {
            if dupes.contains(t.id) {
                out.append(.init(id: t.id, reason: "Same as (or nearly the same as) another open task", icon: "doc.on.doc", score: 100))
                continue
            }
            if t.timesRescheduled >= 4 {
                out.append(.init(id: t.id, reason: "Moved \(t.timesRescheduled) times. If it mattered, would it keep slipping?",
                                 icon: "arrow.uturn.forward", score: 60 + Double(t.timesRescheduled)))
                continue
            }
            if let due = t.dueDate, due < cal.date(byAdding: .day, value: -14, to: today)!, t.priority != .high {
                let n = days(due)
                out.append(.init(id: t.id, reason: "Overdue \(n >= 60 ? "\(n / 30) months" : "\(n) days") and nothing broke",
                                 icon: "calendar.badge.exclamationmark", score: 40 + Double(min(n, 120)) / 4))
                continue
            }
            if t.dueDate == nil, t.priority.rawValue <= TaskPriority.low.rawValue,
               days(t.createdAt) >= 45, days(t.updatedAt) >= 30 {
                let w = days(t.updatedAt) / 7
                out.append(.init(id: t.id, reason: "No date, untouched for \(w) weeks", icon: "moon.zzz", score: 20 + Double(min(w, 52))))
            }
        }
        return Array(out.sorted { $0.score > $1.score }.prefix(limit))
    }
}
