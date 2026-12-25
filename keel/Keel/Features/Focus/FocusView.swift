import SwiftUI
import SwiftData
#if !targetEnvironment(macCatalyst)
import FamilyControls
#endif
import UserNotifications

/// Deep work with escalating Shutdown, a visual time ring, optional body-double mode,
/// and the end-of-day Shutdown Ritual.
struct FocusView: View {
    var preselected: TaskItem? = nil
    var bodyDouble: Bool = false

    @Environment(\.modelContext) private var ctx
    @Environment(ShutdownManager.self) private var shutdown
    @Environment(\.dismiss) private var dismissFocus
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var tasks: [TaskItem]
    @State private var minutes: Int = { let m = UserDefaults.standard.integer(forKey: "focus.defaultMinutes"); return m > 0 ? m : 25 }()
    @State private var level: ShutdownManager.Level = ShutdownManager.Level(rawValue: Custom.focusLevel) ?? .soft
    @State private var showPicker = false
    @State private var showRitual = false
    @State private var confirmQuit = false
    @State private var coolDownLeft = 0
    @State private var now = Date()
    @AppStorage("focus.rounds") private var roundsOn = false
    @AppStorage("focus.sound") private var sound = "off"
    @State private var round = 1
    @State private var breakEndsAt: Date?
    @State private var reflection: ReflectionAsk?
    struct ReflectionAsk: Identifiable { let id = UUID(); let sessionId: UUID; let minutes: Int; let early: Bool }
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @AppStorage(KeelDesign.focusKey) private var faceRaw = FocusFace.standard.rawValue
    @Environment(\.colorScheme) private var scheme
    private var face: KeelDesign? { (FocusFace(rawValue: faceRaw) ?? .standard).design }

    /// The page behind a running timer in one of the three designs.
    @ViewBuilder private var backdrop: some View {
        if shutdown.active != nil, let face {
            let look = DesignLook(face, dark: DesignNight.isDark(PagePrefs(), face, system: scheme == .dark))
            (face == .clearDay ? look.pale : look.page).ignoresSafeArea()
        } else {
            LinearGradient(colors: [DS.Palette.focus.opacity(shutdown.active == nil ? 0.05 : 0.22), .clear],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
    }

    var body: some View {
        ScrollView {                                     // scrolls instead of spilling under the toolbar on short windows (Mac)
            VStack(spacing: DS.Space.l) {
                if let session = shutdown.active { running(session) }
                else if let end = breakEndsAt { breakView(end) }
                else { setup }
            }
            .padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { backdrop }
            .navigationTitle(shutdown.active == nil ? "Focus" : "")
            .navigationBarTitleDisplayMode(.inline)          // a large title sat on top of the stats strip
            .scrollEdgeEffectStyle(.hard, for: .top)         // a solid edge under the title, so rows don't show through the buttons (Mac)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showRitual = true } label: { Label("Shutdown ritual", systemImage: "moon.stars") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Design", selection: $faceRaw) {
                            ForEach(FocusFace.allCases) { f in Label(f.title, systemImage: f.icon).tag(f.rawValue) }
                        }
                    } label: { Label("Timer design", systemImage: "paintpalette") }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if shutdown.active == nil {
                        NavigationLink { LazyView(FocusRoomView(task: preselected)) } label: { Label("Focus Room", systemImage: "person.2.wave.2") }
                    }
                }
            }
            .sheet(isPresented: $showRitual) { ShutdownRitualView() }
            .sheet(item: $reflection, onDismiss: { if shutdown.active == nil && breakEndsAt == nil { close() } }) { r in
                FocusReflectionSheet(sessionId: r.sessionId, minutes: r.minutes, early: r.early)
            }
            // A running session can't be swiped away half-done; end it (or let it finish) and the screen closes itself.
            .interactiveDismissDisabled(shutdown.active != nil)
            // However the session ends (End early, the timer, completing the task, an arrival routine), Focus closes
            // instead of staying up on the setup screen. A reflection or a break between rounds shows first.
            .onChange(of: shutdown.active?.id) { old, new in
                if old != nil && new == nil && reflection == nil && breakEndsAt == nil { close() }
            }
            #if !targetEnvironment(macCatalyst)
            .familyActivityPicker(isPresented: $showPicker, selection: Binding(get: { shutdown.selection }, set: { shutdown.selection = $0 }))
            #endif
            // Only a running timer needs the clock: redrawing the whole setup screen every second made it sluggish.
            .onReceive(tick) { t in
                if shutdown.active != nil || breakEndsAt != nil { now = t }
                if coolDownLeft > 0 { coolDownLeft -= 1 }
            }
    }

    private var setup: some View {
        VStack(spacing: DS.Space.l) {
            FocusStatsStrip()
            Toggle(isOn: $roundsOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Focus rounds").font(DS.Font.headline)
                    Text("Short breaks between rounds, a longer one every 4th").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .tint(DS.Palette.focus)
            // Label on the left, choice on the right (a bare menu picker showed only "Off", floating in the middle).
            HStack {
                Label("Focus sound", systemImage: "waveform").font(DS.Font.body)
                Spacer()
                Picker("Focus sound", selection: $sound) {
                    ForEach(FocusSound.Kind.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.menu).labelsHidden()
            }
            .onChange(of: sound) { _, new in
                if shutdown.active != nil { FocusSound.shared.play(FocusSound.Kind(rawValue: new) ?? .off) }
            }
            BoostStrengthPicker(sound: sound)
            FocusMusicPicker()
            if let t = preselected {
                Text(t.title).font(DS.Font.title).multilineTextAlignment(.center)
                if bodyDouble { Label("Body-double mode: Keel checks in with you every 10 min", systemImage: "person.2.wave.2").font(DS.Font.caption) }
            }
            Text("\(minutes)").font(DS.Font.timer)
            Text("minutes").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            HStack {
                ForEach([15, 25, 50, 90], id: \.self) { m in
                    Button("\(m)") { withAnimation(DS.spring) { minutes = m }; Haptics.tap() }
                        .buttonStyle(.bordered).tint(minutes == m ? DS.Palette.focus : .gray)
                }
            }
            VStack(spacing: DS.Space.s) {
                ForEach(ShutdownManager.Level.allCases) { l in
                    Button { level = l; Haptics.tap() } label: {
                        HStack {
                            Image(systemName: level == l ? "largecircle.fill.circle" : "circle")
                            VStack(alignment: .leading) { Text(l.title).font(DS.Font.headline); Text(l.detail).font(DS.Font.caption) }
                            Spacer()
                        }
                        .padding(DS.Space.m)
                        .background(level == l ? DS.Palette.focus.opacity(0.1) : DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.chip))
                    }.buttonStyle(.plain)
                }
                if level != .soft {
                    if let reason = shutdown.blockingUnavailableReason {
                        Label(reason, systemImage: "info.circle")
                            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    } else {
                        if !shutdown.hasBlockList {
                            Label("Pick the apps to block first, or Shield has nothing to block.", systemImage: "exclamationmark.triangle")
                                .font(DS.Font.caption).foregroundStyle(.orange)
                        }
                        Button(shutdown.hasBlockList ? "Change blocked apps" : "Choose apps to block") {
                            Task {
                                if !shutdown.isAuthorized { await shutdown.authorize() }
                                if shutdown.isAuthorized { showPicker = true }
                            }
                        }.font(DS.Font.caption)
                    }
                }
            }
            if level == .locked {
                Toggle(isOn: Binding(get: { UserDefaults.standard.bool(forKey: "focus.commit") }, set: { UserDefaults.standard.set($0, forKey: "focus.commit") })) {
                    Label("Commit: no ending early", systemImage: "lock.fill")
                }
                .font(DS.Font.caption)
            }
            NavigationLink { ScheduledBlocksView() } label: {
                Label("Scheduled blocks: apps blocked at set times, every week", systemImage: "calendar.badge.clock").font(DS.Font.caption)
            }
            NavigationLink { PauseSetupView() } label: {
                Label("Keel Pause: breathe before distracting apps open", systemImage: "wind").font(DS.Font.caption)
            }
            Button {
                // Without Screen Time permission, Shield/Locked still run as Soft focus plus the cool-down.
                withAnimation(DS.spring) { ctx.insert(shutdown.start(minutes: minutes, level: level, task: preselected)) }
            } label: {
                Text("Begin").font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                    .background(DS.Palette.focus, in: Capsule()).foregroundStyle(.white)
            }
        }
    }

    @ViewBuilder private func running(_ s: FocusSession) -> some View {
        if let face {
            let t = tasks.first(where: { $0.id == s.taskId })
            VStack(spacing: DS.Space.l) {
                DoingIt(design: face, task: t, left: shutdown.secondsLeft(at: now), total: Double(s.plannedMinutes * 60),
                        paused: shutdown.pausedAt != nil, locked: shutdown.level == .locked,
                        finish: { complete(t) },
                        pause: { if shutdown.pausedAt == nil { shutdown.pause() } else { shutdown.resume(task: t?.title) } },
                        more: { shutdown.extend(minutes: 5, task: t?.title) }) {
                    if shutdown.secondsLeft(at: now) > 0 { ending }
                }
                FocusMusicControls()
                ParkingLotField()
            }
            .frame(maxWidth: 620)
        } else {
            ring(s)
        }
    }

    /// Done: ends the timer as finished, then ticks the task off.
    private func complete(_ t: TaskItem?) {
        finish(early: false)
        if let t { _ = TaskActions.setDone(t, true); try? ctx.save() }
    }

    private func ring(_ s: FocusSession) -> some View {
        let total = Double(s.plannedMinutes * 60)
        let left = shutdown.secondsLeft(at: now)
        return VStack(spacing: DS.Space.xl) {
            if let t = tasks.first(where: { $0.id == s.taskId }) {
                Text(t.title).font(DS.Font.title).multilineTextAlignment(.center)
                if let step = t.microSteps.first(where: { !$0.done }) { Text("Now: \(step.text)").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft) }
            }
            ZStack {
                TimeRing(progress: left / total).frame(width: 260, height: 260)
                Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))).font(DS.Font.timer)
            }
            FocusMusicControls()
            ParkingLotField()
            if left == 0 {
                Button("I'm done — log it") { finish(early: false) }.buttonStyle(.borderedProminent).tint(DS.Palette.calm)
            } else {
                if shutdown.level != .locked {
                    HStack {
                        Button(shutdown.pausedAt == nil ? "Pause" : "Carry on") {
                            if shutdown.pausedAt == nil { shutdown.pause() } else { shutdown.resume(task: tasks.first(where: { $0.id == s.taskId })?.title) }
                        }
                        Button("+5 min") { shutdown.extend(minutes: 5, task: tasks.first(where: { $0.id == s.taskId })?.title) }
                    }
                    .buttonStyle(.bordered)
                }
                ending
            }
        }
    }

    /// The way out before time: nothing in Commit, a minute's breath in Locked, one tap otherwise.
    @ViewBuilder private var ending: some View {
            if shutdown.level == .locked && UserDefaults.standard.bool(forKey: "focus.commit") {
                // Commit mode (like Opal's Deep Focus): no way to end early from Keel.
                Label("Committed until \((shutdown.endsAt ?? Date()).formatted(date: .omitted, time: .shortened)). You've got this.", systemImage: "lock.fill")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            } else if shutdown.level == .locked {
                Button(coolDownLeft > 0 ? "Breathe… \(coolDownLeft)s" : (confirmQuit ? "End anyway" : "End early")) {
                    if confirmQuit && coolDownLeft == 0 { finish(early: true) } else if !confirmQuit { confirmQuit = true; coolDownLeft = 60 }
                }.disabled(coolDownLeft > 0)
            } else {
                Button(face == .plainWords ? "Stop here" : "End early") { finish(early: true) }.foregroundStyle(DS.Palette.inkSoft)
            }
    }

    /// Closes Focus: the sheet opened from anywhere in Keel, or the screen it was pushed from.
    private func close() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))          // the haptic and the end land first
            if AppRouter.shared.showFocus { AppRouter.shared.showFocus = false } else { dismissFocus() }
        }
    }

    private func finish(early: Bool) {
        let stopped = shutdown.pausedAt ?? Date()          // paused time doesn't count
        if let s = shutdown.active, FocusReflections.asks {
            let m = Int(stopped.timeIntervalSince(s.startedAt) / 60)
            if m >= 3 { reflection = ReflectionAsk(sessionId: s.id, minutes: m, early: early) }
        }
        if let s = shutdown.active, let t = tasks.first(where: { $0.id == s.taskId }) {
            ADHDCoach.recordActual(t, minutes: Int(stopped.timeIntervalSince(s.startedAt) / 60))
        }
        shutdown.end(early: early)
        confirmQuit = false
        early ? Haptics.tap() : Haptics.milestone()
        if roundsOn && !early {
            let breakMinutes = round % Custom.longEvery == 0 ? Custom.longBreak : Custom.shortBreak     // Customize → Focus
            breakEndsAt = Date().addingTimeInterval(Double(breakMinutes * 60))
            scheduleBreakEnd(minutes: breakMinutes)
        } else if early {
            round = 1
        }
    }

    private func breakView(_ end: Date) -> some View {
        let left = max(0, end.timeIntervalSince(now))
        let total = Double((round % 4 == 0 ? 15 : 5) * 60)
        return VStack(spacing: DS.Space.xl) {
            Text(round % 4 == 0 ? "Long break" : "Break").font(DS.Font.title)
            Text("Round \(round) done. Stand up, water, look out a window.").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                .multilineTextAlignment(.center)
            ZStack {
                TimeRing(progress: left / total, color: DS.Palette.calm).frame(width: 220, height: 220)
                Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))).font(DS.Font.timer)
            }
            Button {
                breakEndsAt = nil
                round += 1
                ctx.insert(shutdown.start(minutes: minutes, level: level, task: preselected))
            } label: {
                Text(left > 0 ? "Skip break · start round \(round + 1)" : "Start round \(round + 1)")
                    .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                    .background(DS.Palette.focus, in: Capsule()).foregroundStyle(.white)
            }
            Button("Done for now") { breakEndsAt = nil; round = 1 }.foregroundStyle(DS.Palette.inkSoft)
        }
    }

    private func scheduleBreakEnd(minutes: Int) {
        let c = UNMutableNotificationContent()
        c.title = "Break's over"
        c.body = "Ready for round \(round + 1)? Open Keel to start."
        c.sound = .default
        UNUserNotificationCenter.current().addKeel(UNNotificationRequest(
            identifier: "focus.break", content: c,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: Double(minutes * 60), repeats: false)))
    }
}

/// Cal Newport-style end-of-day shutdown, automated: close every loop so your brain can let go.
struct ShutdownRitualView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @Query(DreadTodayCard.recentMail) private var inbox: [EmailMessage]         // last 60 days, not the whole mailbox
    @State private var step = 0
    @State private var win = ""

    private let steps = ["Capture", "Inbox", "Tomorrow", "Win", "Done"]

    var body: some View {
        NavigationStack {
            VStack(spacing: DS.Space.l) {
                ProgressView(value: Double(step), total: Double(steps.count - 1)).tint(DS.Palette.focus)
                Group {
                    switch step {
                    case 0: card("Anything still in your head?", "Dump it now so it's not keeping you up.") { BrainDumpView() }
                    case 1: card("\(inbox.filter { $0.category == .important }.count) emails need replies",
                                 "Keel will draft them overnight. Nothing goes out without you.") { EmptyView() }
                    case 2: card("Tomorrow's first thing", "Moved \(open.filter { ($0.dueDate ?? .distantFuture) < Date() }.count) unfinished tasks to tomorrow. No guilt.") { EmptyView() }
                            .onAppear { ADHDCoach.resetDay(tasks: open) }
                    case 3: card("One win from today?", "Even small. Especially small.") { TextField("I…", text: $win).textFieldStyle(.roundedBorder) }
                    default:
                        VStack(spacing: DS.Space.m) {
                            Image(systemName: "moon.stars.fill").font(.system(size: 64)).foregroundStyle(DS.Palette.focus).symbolEffect(.pulse)
                            Text("Shutdown complete").font(DS.Font.hero)
                            Text("Work is closed. You're allowed to rest.").foregroundStyle(DS.Palette.inkSoft)
                        }.onAppear { Haptics.milestone() }
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                Spacer()
                Button(step == steps.count - 1 ? "Close" : "Next") {
                    if step == steps.count - 1 { dismiss() } else { withAnimation(DS.spring) { step += 1 } }
                }.buttonStyle(.borderedProminent).tint(DS.Palette.focus)
            }
            .padding()
            .navigationTitle(steps[step])
        }
    }

    private func card<C: View>(_ title: String, _ subtitle: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text(title).font(DS.Font.title)
            Text(subtitle).foregroundStyle(DS.Palette.inkSoft)
            content()
        }
    }
}

/// Shown under the sound picker when a Boost sound is chosen: how strong its pulse is.
struct BoostStrengthPicker: View {
    let sound: String
    @AppStorage(FocusSound.Strength.key) private var strength = 1

    var body: some View {
        if FocusSound.Kind(rawValue: sound)?.isBoost ?? false {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Boost strength", selection: $strength) {
                    ForEach(FocusSound.Strength.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: strength) { _, _ in FocusSound.shared.applyStrength() }
                Text("Boost pulses 16 times a second under the music. Pick the strength that feels right, or choose brown noise for something steadier.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }
}
