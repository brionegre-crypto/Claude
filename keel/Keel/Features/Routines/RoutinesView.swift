import SwiftUI
import SwiftData
import UserNotifications

/// Routines are kept on this iPhone (and copied to Apple Watch).
@MainActor
enum RoutineStore {
    static let key = "routines.v1"

    static var all: [Routine] {
        get {
            if let d = UserDefaults.standard.data(forKey: key), let r = try? JSONDecoder().decode([Routine].self, from: d) { return r }
            return defaults
        }
        set {
            let before = all
            let gone = Set(before.map(\.id)).subtracting(newValue.map(\.id))
            RoutineTrash.keep(before.filter { gone.contains($0.id) })
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: key) }
            RoutineProgress.shared.reload()                     // the Voyage shows the change at once
            Task { @MainActor in RoutineAlarms.cancel(gone); RoutineAlarms.refresh(); RoutinePopUps.refresh() }      // alarms and pop-ups follow your routine times
        }
    }

    static let defaults: [Routine] = [
        Routine(name: "Morning", icon: "sunrise.fill", steps: [
            .init(title: "Water and meds", minutes: 2), .init(title: "Shower", minutes: 10),
            .init(title: "Get dressed", minutes: 5), .init(title: "Breakfast", minutes: 10),
            .init(title: "Brush teeth", minutes: 3), .init(title: "Look at today's plan", minutes: 3, optional: true),
        ]),
        Routine(name: "Leaving the house", icon: "door.left.hand.open", steps: [
            .init(title: "Shoes and jacket", minutes: 3), .init(title: "Keys, wallet, phone", minutes: 1),
            .init(title: "Bag packed?", minutes: 2), .init(title: "Lights and stove off", minutes: 1),
        ], finishBy: 8 * 60 + 30),
        Routine(name: "Evening wind-down", icon: "moon.stars.fill", steps: [
            .init(title: "Tidy one surface", minutes: 5, optional: true), .init(title: "Set out tomorrow's clothes", minutes: 3),
            .init(title: "Phone on charger, away from bed", minutes: 1), .init(title: "Brush teeth", minutes: 3),
            .init(title: "Read or stretch", minutes: 15, optional: true),
        ]),
    ]
}

/// Every deleted routine, however it was deleted, for 30 days (Routines → Recently deleted).
struct DeletedRoutine: Codable, Identifiable {
    var id = UUID()
    var routine: Routine
    var deletedAt = Date()
}

@MainActor
enum RoutineTrash {
    static let key = "routines.deleted"
    /// Newest first; one that's back in your routines (Undo) isn't listed.
    static var all: [DeletedRoutine] {
        let saved: [DeletedRoutine] = LocalLog.load(key)
        let here = Set(RoutineStore.all.map(\.id))
        return saved.filter { Date().timeIntervalSince($0.deletedAt) < 30 * 86_400 && !here.contains($0.routine.id) }
            .sorted { $0.deletedAt > $1.deletedAt }
    }
    static func keep(_ gone: [Routine]) {
        guard !gone.isEmpty else { return }
        let ids = Set(gone.map(\.id))
        let rest = all.filter { !ids.contains($0.routine.id) }
        LocalLog.save(Array((gone.map { DeletedRoutine(routine: $0) } + rest).prefix(100)), key)
    }
    static func restore(_ r: Routine) {
        var list = RoutineStore.all
        guard !list.contains(where: { $0.id == r.id }) else { return }
        list.append(r)
        RoutineStore.all = list
        LocalLog.save(all, key)
    }
}

struct RoutinesView: View {
    @State private var showDeleted = false
    @State private var routines = RoutineStore.all
    @State private var editing: Routine?
    @State private var playing: Routine?

    @Environment(\.modelContext) private var ctx
    @State private var pickingList = false
    @State private var pendingEdit: Routine?         // opened once the list picker has closed (one sheet at a time)
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var openTasks: [TaskItem]
    @State private var fitCounts: [UUID: Int] = [:]  // loose tasks that look like they belong in each routine
    @State private var fitting: Routine?             // the "Add to …" sheet
    @State private var justSaved: Routine?           // offer fitting tasks once the editor closes
    @State private var justLinked: UUID?             // a list just turned into a routine counts as new
    @AppStorage(AutoRoutines.key) private var autoFold = true

    var body: some View {
        List {
            RoutineSuggestionsSection(onLinked: { linked in routines = RoutineStore.all; justLinked = linked.id; editing = linked },
                                      onPickList: { pickingList = true })
            Section {
                ForEach(routines) { r in
                    HStack(spacing: DS.Space.m) {
                        Image(systemName: r.icon).font(.title2).foregroundStyle(DS.Palette.accent).frame(width: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name).font(DS.Font.headline)
                            Text("\(r.steps.count) \(r.isChecklist ? "items" : "steps") · \(r.totalMinutes) min" + (r.finishBy.map { " · done by \(Self.clock($0))" } ?? "")
                                 + (r.sourceList.map { " · from “\($0)”" } ?? ""))
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                            if let n = fitCounts[r.id], n > 0 {
                                Button { fitting = r } label: {
                                    Label("\(n) task\(n == 1 ? "" : "s") fit\(n == 1 ? "s" : "")", systemImage: "checklist")
                                        .font(DS.Font.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(DS.Palette.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("\(n) tasks fit \(r.name)")
                            }
                        }
                        Spacer()
                        Button { playing = r } label: {
                            Image(systemName: r.isChecklist ? "checklist" : "play.fill").padding(10).background(DS.Palette.accent, in: Circle()).foregroundStyle(.white)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Start \(r.name)")
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = r }
                    .contextMenu {
                        Button("Start", systemImage: "play") { playing = r }
                        Button("Edit", systemImage: "pencil") { editing = r }
                        TeamShareButton { .routine(r) }
                        Button("Delete", systemImage: "trash", role: .destructive) { routines.removeAll { $0.id == r.id }; RoutineStore.all = routines }
                    }
                }
                .onDelete { routines.remove(atOffsets: $0); RoutineStore.all = routines }
                .onMove { routines.move(fromOffsets: $0, toOffset: $1); RoutineStore.all = routines }
            } footer: {
                Text("Each step has its own timer. Set a “done by” time and Keel warns you if you're running late, and suggests what to skip.")
            }
            Section {
                Button { editing = Routine(name: "", icon: "list.bullet", steps: [.init(title: "", minutes: 5)]) } label: {
                    Label("New Routine", systemImage: "plus")
                }
            }
            let deleted = RoutineTrash.all
            if !deleted.isEmpty {
                Section {
                    DisclosureGroup("Recently deleted (\(deleted.count))", isExpanded: $showDeleted) {
                        ForEach(deleted) { d in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.routine.name).lineLimit(2)
                                    Text("Deleted \(d.deletedAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                                }
                                Spacer()
                                Button("Restore") { RoutineTrash.restore(d.routine); routines = RoutineStore.all; Haptics.success() }.buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                } footer: { Text("Kept for 30 days.") }
            }
            Section {
                Toggle(isOn: $autoFold) { Label("Fold routines for me", systemImage: "rectangle.stack") }
            } footer: {
                Text("When 3 or more repeating tasks sit back to back (each within about 20 minutes of the last), Keel folds them into one routine so Today shows a single card. You get Undo each time. One-off tasks and deadlines never fold.")
            }
        }
        .navigationTitle("Routines")
        .toolbar { EditButton() }
        .sheet(item: $editing, onDismiss: {
            // Just made or linked a routine: if loose tasks look like they belong in it, offer them (you approve each).
            if let r = justSaved { justSaved = nil; if !RoutineFit.candidates(for: r, from: openTasks).isEmpty { fitting = r } }
        }) { r in
            RoutineEditor(routine: r) { saved in
                let isNew = !routines.contains { $0.id == saved.id } || saved.id == justLinked
                if let i = routines.firstIndex(where: { $0.id == saved.id }) { routines[i] = saved } else { routines.append(saved) }
                RoutineStore.all = routines
                if isNew { justSaved = saved; justLinked = nil }
            }
        }
        .sheet(item: $fitting, onDismiss: { routines = RoutineStore.all; countFits() }) { r in RoutineFitSheet(routine: r) }
        .fullScreenCover(item: $playing) { r in RoutinePlayer(routine: r) }
        .onChange(of: RoutineProgress.shared.routines) { _, new in if routines != new { routines = new } }   // changed elsewhere (another device, Claude)
        .task { RoutineLists.refresh(ctx); routines = RoutineStore.all; countFits() }
        .sheet(isPresented: $pickingList, onDismiss: { if let r = pendingEdit { pendingEdit = nil; editing = r } }) {
            RoutineListPicker { list in let r = RoutineLists.link(list, ctx: ctx); routines = RoutineStore.all; justLinked = r.id; pendingEdit = r }
        }     // linked lists may have changed in Reminders
    }

    private func countFits() {
        fitCounts = Dictionary(uniqueKeysWithValues: routines.map { ($0.id, RoutineFit.candidates(for: $0, from: openTasks).count) })
    }

    static func clock(_ minutes: Int) -> String {
        let d = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return d.formatted(date: .omitted, time: .shortened)
    }
}

struct RoutineEditor: View {
    @State var routine: Routine
    let save: (Routine) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var addingTasks = false
    private let icons = ["sunrise.fill", "moon.stars.fill", "door.left.hand.open", "figure.walk", "fork.knife", "bed.double.fill",
                         "backpack.fill", "house.fill", "briefcase.fill", "dumbbell.fill", "list.bullet", "lightbulb"]

    private var finishOn: Binding<Bool> {
        Binding(get: { routine.finishBy != nil }, set: { routine.finishBy = $0 ? 8 * 60 + 30 : nil })
    }
    private var finishTime: Binding<Date> {
        Binding(get: {
            let m = routine.finishBy ?? 510
            return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            routine.finishBy = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }

    private var startOn: Binding<Bool> {
        Binding(get: { routine.startAt != nil }, set: { routine.startAt = $0 ? 7 * 60 : nil })
    }
    private var startTime: Binding<Date> {
        Binding(get: {
            let m = routine.startAt ?? 420
            return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            routine.startAt = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Starts at a set time", isOn: startOn)
                    if routine.startAt != nil { DatePicker("Start", selection: startTime, displayedComponents: .hourAndMinute) }
                    if routine.startMinute != nil {
                        Toggle("Pop-up with the list", isOn: Binding(get: { routine.popUp ?? false }, set: { routine.popUp = $0; if $0 { routine.alarm = false } }))
                        Toggle("Full-screen alarm to start", isOn: Binding(get: { routine.alarm ?? false }, set: { routine.alarm = $0; if $0 { routine.popUp = false } }))
                    }
                } footer: { Text("Every routine shows on Today's Voyage as one line you can tick off (open it for the steps left). Timed ones sit at their time and can pop up with the list (on your iPhone and Apple Watch), or ring like an alarm clock when it's time to begin.") }
                Section {
                    Picker("How it runs", selection: Binding(get: { routine.isChecklist }, set: { routine.checklist = $0 ? true : nil })) {
                        Text("Tick list").tag(true)
                        Text("Step by step").tag(false)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(routine.isChecklist ? "Everything on one screen, like your Leaving-home list: tap what's done, in any order."
                                             : "One step at a time with its own timer, and a warning if you're running late.")
                }
                Section {
                    TextField("Name, e.g. Morning", text: $routine.name)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(icons, id: \.self) { i in
                                Button { routine.icon = i } label: {
                                    Image(systemName: i).frame(width: 36, height: 36)
                                        .background(routine.icon == i ? DS.Palette.accent.opacity(0.2) : .clear, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(i)
                            }
                        }
                    }
                }
                Section {
                    Toggle("Finish By a Set Time", isOn: finishOn)
                    if routine.finishBy != nil {
                        DatePicker("Done by", selection: finishTime, displayedComponents: .hourAndMinute)
                    }
                } footer: { Text("Keel warns you while it's running if you're behind.") }
                if let list = routine.sourceList {
                    Section {
                        Label("Steps come from your “\(list)” list", systemImage: "checklist")
                        Button("Stop following the list (keep these steps)", systemImage: "link.badge.plus") { routine = RoutineLists.unlink(routine) }
                    } footer: { Text("Add or rename steps in Reminders and the routine follows. Removing a step here takes it out of the routine; the reminder stays.") }
                }
                Section {
                    ForEach($routine.steps) { $step in
                        VStack(alignment: .leading, spacing: 4) {
                            if routine.sourceList != nil { Text(step.title) } else { TextField("Step", text: $step.title) }
                            HStack {
                                Stepper("\(step.minutes) min", value: $step.minutes, in: 1...120)
                                Toggle("Skippable", isOn: $step.optional).labelsHidden()
                                    .accessibilityLabel("Skippable when late")
                                Text("Skippable").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                    }
                    .onDelete { offsets in
                        if routine.sourceList != nil {      // linked: remember it's out, or the next refresh brings it back
                            routine.skipTitles = (routine.skipTitles ?? []) + offsets.map { NoteText.fold(routine.steps[$0].title) }
                        }
                        routine.steps.remove(atOffsets: offsets)
                    }
                    .onMove { routine.steps.move(fromOffsets: $0, toOffset: $1) }
                    if routine.sourceList == nil {
                        Button { routine.steps.append(.init(title: "", minutes: 5)) } label: { Label("Add Step", systemImage: "plus") }
                    }
                    if RoutineStore.all.contains(where: { $0.id == routine.id }) {
                        Button { addingTasks = true } label: { Label("Add from your tasks…", systemImage: "checklist") }
                    }
                } header: { Text("Steps · \(routine.totalMinutes) min total") }
            }
            .navigationTitle(routine.name.isEmpty ? "New Routine" : routine.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $addingTasks) {
                // Saves what's on screen first, so the tasks land in this version of the routine; then shows the new steps.
                RoutineFitSheet(routine: routine, preselect: false) {
                    if let fresh = RoutineStore.all.first(where: { $0.id == routine.id }) { routine.steps = fresh.steps; routine.skipTitles = fresh.skipTitles }
                }
                .onAppear { save(routine) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        routine.steps.removeAll { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }
                        save(routine); dismiss()
                    }
                    .disabled(routine.name.isEmpty || routine.steps.allSatisfy { $0.title.isEmpty })
                }
            }
        }
    }
}

/// Plays a routine one step at a time: a big timer for this step, a bar for the whole routine,
/// and a gentle "running late" warning with what to skip.
struct RoutinePlayer: View {
    let routine: Routine
    @Environment(\.dismiss) private var dismiss
    @State private var steps: [Routine.Step] = []
    @State private var index = 0
    @State private var stepStarted = Date()
    @State private var extra = 0                // minutes added to this step
    @State private var now = Date()
    @State private var buzzed = false
    @State private var begun = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var current: Routine.Step? { index < steps.count ? steps[index] : nil }
    private var stepLength: Double { Double(((current?.minutes ?? 0) + extra) * 60) }
    private var left: Double { max(0, stepLength - now.timeIntervalSince(stepStarted)) }
    private var live: Routine { var r = routine; r.steps = steps; if index < r.steps.count { r.steps[index].minutes += extra }; return r }
    private var slack: Int? { live.slack(at: index, stepStarted: stepStarted, now: now) }

    var body: some View {
        if routine.isChecklist { RoutineChecklistView(routine: routine) } else { stepPlayer }
    }

    private var stepPlayer: some View {
        NavigationStack {
            VStack(spacing: DS.Space.l) {
                HStack(spacing: 4) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                        Capsule().fill(i < index ? DS.Palette.calm : i == index ? DS.Palette.accent : DS.Palette.inkSoft.opacity(0.2))
                            .frame(maxWidth: .infinity).frame(height: 6)
                            .layoutPriority(Double(s.minutes))
                    }
                }
                .accessibilityElement().accessibilityLabel("Step \(min(index + 1, steps.count)) of \(steps.count)")

                if let late = slack, late > 0, current != nil {
                    lateBanner(late)
                } else if let spare = slack, current != nil {
                    Label("On track · \(-spare) min to spare", systemImage: "checkmark.circle").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
                }

                Spacer()
                if let step = current {
                    Text("Step \(index + 1) of \(steps.count)").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    Text(step.title).font(DS.Font.hero).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                    ZStack {
                        TimeRing(progress: stepLength > 0 ? left / stepLength : 0, color: left == 0 ? DS.Palette.warmth : DS.Palette.accent)
                            .frame(width: 230, height: 230)
                        VStack {
                            Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))).font(DS.Font.timer)
                            if left == 0 { Text("Time's up, finish when you can").font(DS.Font.caption).foregroundStyle(DS.Palette.warmth) }
                        }
                    }
                    if index + 1 < steps.count {
                        Text("Next: \(steps[index + 1].title)").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    Button { next() } label: {
                        Label(index + 1 == steps.count ? "Finish" : "Done, next step", systemImage: "checkmark")
                            .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                            .background(DS.Palette.accent, in: Capsule()).foregroundStyle(.white)
                    }
                    HStack(spacing: DS.Space.l) {
                        Button("+1 min") { extra += 1; buzzed = false; scheduleStepEnd() }
                        Button("Skip") { next(skipped: true) }
                    }
                    .buttonStyle(.bordered)
                } else {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 72)).foregroundStyle(DS.Palette.calm)
                        .symbolEffect(.bounce, value: index)
                    Text("\(routine.name) done").font(DS.Font.hero)
                    if let f = routine.finishBy {
                        Text(Date() <= (Calendar.current.date(bySettingHour: f / 60, minute: f % 60, second: 0, of: Date()) ?? Date())
                             ? "And on time. Nicely done." : "You got through it. That's what counts.")
                            .foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    Button("Close") { dismiss() }.buttonStyle(.borderedProminent).tint(DS.Palette.calm)
                }
            }
            .padding()
            .navigationTitle(routine.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Stop") { cancelStepEnd(); dismiss() } } }
        }
        .onAppear {
            ScheduledBlocks.routine(running: true)           // block your chosen apps while the routine runs (if on)
            steps = routine.steps
            stepStarted = Date()
            scheduleStepEnd()
            UIApplication.shared.isIdleTimerDisabled = true      // keep the screen on while you follow along
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; cancelStepEnd(); ScheduledBlocks.routine(running: false) }
        .onReceive(tick) { t in
            now = t
            if current != nil, left == 0, !buzzed { buzzed = true; Haptics.milestone() }
        }
    }

    private func lateBanner(_ late: Int) -> some View {
        let skippable = steps.dropFirst(index + 1).filter(\.optional)
        return VStack(alignment: .leading, spacing: 6) {
            Label("Running \(late) min late", systemImage: "exclamationmark.triangle.fill").font(DS.Font.headline).foregroundStyle(.white)
            if let s = skippable.first {
                Button { steps.removeAll { $0.id == s.id }; Haptics.tap() } label: {
                    Text("Skip “\(s.title)” to save \(s.minutes) min").font(DS.Font.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5).background(.white.opacity(0.25), in: Capsule())
                }
                .foregroundStyle(.white)
            } else {
                Text("Keep it quick, nothing left to skip.").font(DS.Font.caption).foregroundStyle(.white.opacity(0.9))
            }
        }
        .padding(DS.Space.m).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.85), in: .rect(cornerRadius: DS.Radius.card))
    }

    private func next(skipped: Bool = false) {
        skipped ? Haptics.tap() : Haptics.success()
        if !skipped, let step = current { RoutineProgress.shared.markFromPlayer(step, routineId: routine.id) }   // ticked on the Voyage too
        withAnimation(DS.spring) { index += 1 }
        stepStarted = Date(); extra = 0; buzzed = false
        if current == nil {
            cancelStepEnd()
            DailyLog.logRoutine(routine.name, steps: steps.count, minutes: max(1, Int(Date().timeIntervalSince(begun) / 60)))
        } else { scheduleStepEnd() }
    }

    /// If you leave Keel, a notification says when this step's time is up.
    private func scheduleStepEnd() {
        cancelStepEnd()
        guard let step = current, left > 1 else { return }
        let c = UNMutableNotificationContent()
        c.title = "\(routine.name): time for the next step"
        c.body = index + 1 < steps.count ? "“\(step.title)” is up. Next: \(steps[index + 1].title)." : "Last step: “\(step.title)” is up."
        KeelAlerts.urgent(c)
        UNUserNotificationCenter.current().addKeel(UNNotificationRequest(identifier: "routine.step", content: c,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }

    private func cancelStepEnd() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["routine.step"])
    }
}
