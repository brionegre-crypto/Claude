import SwiftUI
import SwiftData
import AuthenticationServices
import UserNotifications
import Contacts
import EventKit

/// First run: a short tour, then about three minutes of setup that Keel does most of. Every step can be skipped.
struct OnboardingFlow: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("onboarding.done") private var done = false
    @Query private var accounts: [MailAccount]
    @State private var step = 0
    @State private var account = KeelAccount.shared
    @Environment(\.colorScheme) private var scheme
    @State private var showMail = false
    @State private var showMeds = false
    @State private var showHabits = false
    @State private var calendarAllowed = false
    @State private var notificationsAllowed = false
    @State private var todayStyle = "balanced"
    @State private var name = ""
    @State private var focusTime = ""
    @State private var aboutMe = ""

    @State private var healthOn = HealthService.shared.isAuthorizedHint
    @State private var blockingOn = ShutdownManager.shared.isAuthorized
    @State private var contactsOn = CNContactStore.authorizationStatus(for: .contacts) == .authorized
    @State private var notesImported = false
    @State private var showConnected = false
    @State private var showDiscover = false
    @State private var showClaudeConnector = false
    @State private var page = 0
    @State private var allowingAll = false

    /// tour · what setup involves · connect your apps · calendars · make it yours · Claude · done
    private let steps = 7
    /// Minutes of setup left at each step, shown so nobody is surprised by how long it takes.
    private let minutesLeft = [3, 3, 3, 2, 1, 1, 0]
    @State private var showImport = false
    @State private var claudeKey = ""
    @State private var keyTesting = false
    @State private var keyResult: String?
    @State private var keyOK = DirectAI.isConfigured
    @State private var tryTool: ToolRoute?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                ProgressView(value: Double(step + 1), total: Double(steps)).tint(DS.Palette.accent)
                if step >= 2 && step < steps - 1 {
                    Text("Setup \(step - 1) of 4 · \(minutesLeft[step] <= 1 ? "about a minute left" : "about \(minutesLeft[step]) minutes left")")
                        .font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).monospacedDigit()
                }
            }
            .padding()
            ScrollView {
                VStack(spacing: DS.Space.l) {
                    switch step {
                    case 0: explore
                    case 1: setupPlan
                    case 2: connect
                    case 3: calendars
                    case 4: you
                    case 5: ownClaude
                    default: finished
                    }
                }
                .padding(DS.Space.l)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: DS.Space.s) {
                Button { next() } label: {
                    Text(step == steps - 1 ? "Open Today" : step == 0 ? "Set up Keel" : step == 1 ? "Start" : "Continue")
                        .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                        .background(DS.Palette.accent, in: Capsule()).foregroundStyle(.white)
                }
                if step == 0 {
                    Button("Skip the tour") { next() }.font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                } else if step == 1 {
                    Button("Set up later") { finish() }.font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                } else if step < steps - 1 {
                    Button("Skip this step") { next() }.font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            .padding(.horizontal, DS.Space.l).padding(.bottom, DS.Space.m)
        }
        .background(DS.Palette.canvas)
        .sheet(isPresented: $showMail) { NavigationStack { MailAccountsSettings().toolbar { Button("Done") { showMail = false } } } }
        .sheet(isPresented: $showMeds) { NavigationStack { MedsView().toolbar { Button("Done") { showMeds = false } } } }
        .sheet(item: $tryTool) { ToolSheet(id: $0.id) }
        .sheet(isPresented: $showImport, onDismiss: { notesImported = true }) { NavigationStack { ImportView() } }
        .sheet(isPresented: $showClaudeConnector) { NavigationStack { UseKeelInClaudeView().toolbar { Button("Done") { showClaudeConnector = false } } } }
        .sheet(isPresented: $showConnected) { NavigationStack { ConnectedAppsView().toolbar { Button("Done") { showConnected = false } } } }
        .sheet(isPresented: $showDiscover) { NavigationStack { ScrollView { DiscoverList { tryTool = ToolRoute(id: $0) }.padding() }.navigationTitle("More to find").toolbar { Button("Done") { showDiscover = false } } } }
        .sheet(isPresented: $showHabits) { NavigationStack { HabitLibraryView().toolbar { Button("Done") { showHabits = false } } } }
    }

    private func hero(_ icon: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        VStack(spacing: DS.Space.m) {
            Image(systemName: icon).font(.system(size: 56, weight: .semibold)).foregroundStyle(color.gradient)
                .frame(width: 110, height: 110)
                .glassEffect(.regular.tint(color.opacity(0.2)), in: .rect(cornerRadius: 30))
            Text(title).font(DS.Font.hero).multilineTextAlignment(.center)
            Text(subtitle).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
        }
    }

    /// Before any setup: how long it takes and what's in it, so nothing comes as a surprise.
    private var setupPlan: some View {
        VStack(spacing: DS.Space.l) {
            hero("timer", .blue, "Setup takes about 3 minutes", "Keel does most of it. Skip anything and finish later in Settings.")
            VStack(spacing: DS.Space.s) {
                planRow("link", "Connect your apps", "1 min")
                planRow("calendar", "Pick your calendars", "30 sec")
                planRow("person.crop.circle", "Make it yours", "1 min")
                planRow("sparkles", "Add Claude (optional)", "30 sec")
            }
            if account.isSignedIn {
                Label(account.serverMessage ?? "Signed in with Apple.", systemImage: "checkmark.circle.fill")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
            } else {
                VStack(spacing: 6) {
                    SignInWithAppleButton(.signIn) { req in req.requestedScopes = [.fullName, .email] }
                        onCompletion: { result in Task { await account.handle(result); fillName() } }
                        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                        .frame(height: 48)
                    Text("Keeps your devices in sync. Optional.")
                        .font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        }
    }

    private func planRow(_ icon: String, _ title: String, _ time: String) -> some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(DS.Palette.accent).frame(width: 28)
            Text(title).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
            Spacer()
            Text(time).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).monospacedDigit()
        }
        .padding(DS.Space.m)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.chip))
    }

    /// Your first name from Sign in with Apple, so you don't have to type it.
    private func fillName() {
        if name.isEmpty, let first = account.name.split(separator: " ").first { name = String(first) }
    }

    private func bullet(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            Image(systemName: icon).font(.title3).foregroundStyle(DS.Palette.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Font.headline)
                Text(text).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }

    // MARK: Connect your apps: one list, each with why it helps, a live status and one tap to connect.

    private var connectedCount: Int {
        connectors.filter(\.on).count
    }

    private struct Connector: Identifiable {
        let id: String, icon: String, color: Color, title: String, why: String, on: Bool, action: String
    }

    private var connectors: [Connector] {
        var c: [Connector] = [
            Connector(id: "mail", icon: "envelope.fill", color: .blue, title: "Email",
                      why: "Keel sorts it and finds what needs you.",
                      on: !accounts.isEmpty, action: accounts.isEmpty ? "Connect" : "Add another"),
            Connector(id: "calendar", icon: "calendar", color: .red, title: "Calendar & Reminders",
                      why: "Your events and reminders, synced both ways.",
                      on: calendarAllowed, action: "Allow"),
            Connector(id: "notify", icon: "bell.badge.fill", color: .orange, title: "Notifications",
                      why: "Gentle nudges, only the ones you choose.",
                      on: notificationsAllowed, action: "Allow"),
            Connector(id: "notes", icon: "doc.richtext.fill", color: .teal, title: "Your notes",
                      why: "Bring in Notion, Obsidian, Apple Notes and more.",
                      on: notesImported, action: "Import"),
        ]
        if BodyHealth.available {
            c.append(Connector(id: "health", icon: "heart.fill", color: .pink, title: "Apple Health",
                               why: "Sleep, steps and workouts fill in on their own.",
                               on: healthOn, action: "Connect"))
        }
        #if !targetEnvironment(macCatalyst)
        c.append(Connector(id: "screentime", icon: "hourglass", color: .indigo, title: "Screen Time",
                           why: "Blocks distracting apps while you focus.",
                           on: blockingOn, action: "Allow"))
        #endif
        c.append(Connector(id: "contacts", icon: "person.crop.circle.fill", color: .gray, title: "Contacts",
                           why: "Birthdays and people to keep in touch with.",
                           on: contactsOn, action: "Allow"))
        return c
    }

    private var connect: some View {
        VStack(spacing: DS.Space.l) {
            hero("link.circle.fill", .blue, "Connect your apps", "One tap allows them all. Or pick one by one.")
            if connectedCount < connectors.count {
                Button { Task { await allowAll() } } label: {
                    Label(allowingAll ? "Asking…" : "Allow all", systemImage: "checkmark.circle").font(DS.Font.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(DS.Palette.accent)
                .disabled(allowingAll)
                .accessibilityIdentifier("onboarding.allowAll")
            }
            Text("\(connectedCount) of \(connectors.count) connected")
                .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                .accessibilityIdentifier("onboarding.connectedCount")
            VStack(spacing: DS.Space.s) {
                ForEach(connectors) { c in connectorRow(c) }
            }
            Button { showConnected = true } label: {
                Label("More apps", systemImage: "ellipsis.circle").font(DS.Font.caption)
            }
            .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
            Text("Stays on your devices. Change it any time in Settings.")
                .font(.caption2).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
        }
        .task {
            calendarAllowed = CalendarService.shared.hasCalendarAccess
            notificationsAllowed = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
        }
    }

    private func connectorRow(_ c: Connector) -> some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            Image(systemName: c.icon).font(.title3).foregroundStyle(c.color.gradient)
                .frame(width: 40, height: 40).background(c.color.opacity(0.14), in: .rect(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                Text(c.why).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).fixedSize(horizontal: false, vertical: true)
                if c.id == "mail" {
                    ForEach(accounts) { a in
                        Label(a.address, systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(DS.Palette.calm)
                    }
                }
            }
            Spacer(minLength: 0)
            if c.on && c.id != "mail" && c.id != "notes" {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(DS.Palette.calm)
                    .accessibilityLabel("\(c.title) connected")
            } else {
                Button(c.on && c.id == "notes" ? "More" : c.action) { Task { await connectNow(c.id) } }
                    .buttonStyle(.bordered).controlSize(.small).tint(DS.Palette.accent)
                    .accessibilityIdentifier("connect.\(c.id)")
            }
        }
        .padding(DS.Space.m)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.chip))
    }

    /// Asks for every permission in a row, so you tap once instead of seven times. Email and notes need you
    /// to pick an account or app, so they stay one tap each.
    private func allowAll() async {
        allowingAll = true; defer { allowingAll = false }
        for c in connectors where !c.on && c.id != "mail" && c.id != "notes" { await connectNow(c.id) }
        Haptics.success()
    }

    private func connectNow(_ id: String) async {
        switch id {
        case "mail": showMail = true
        case "notes": showImport = true
        case "calendar":
            await CalendarService.shared.requestAccess(); calendarAllowed = CalendarService.shared.hasCalendarAccess
        case "notify":
            notificationsAllowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case "health":
            await HealthService.shared.requestAccess()
            _ = await BodyHealth.requestAccess()
            healthOn = HealthService.shared.isAuthorizedHint
        case "screentime":
            await ShutdownManager.shared.authorize(); blockingOn = ShutdownManager.shared.isAuthorized
        case "contacts":
            _ = try? await CNContactStore().requestAccess(for: .contacts)
            contactsOn = CNContactStore.authorizationStatus(for: .contacts) == .authorized
        default: break
        }
        Haptics.tap()
    }

    // MARK: A swipeable tour of Keel, each part with what it's for and a "Try it".

    private struct Area { let icon: String, color: Color, title: String, what: String, tips: [String], tryID: String, tryLabel: String }

    private let areas: [Area] = [
        Area(icon: "sun.max.fill", color: .orange, title: "Today", what: "Your day as a few clear jobs and one next step.",
             tips: ["Too much? Tap “Too much today.”"], tryID: "plan", tryLabel: "Plan my day"),
        Area(icon: "checklist", color: .blue, title: "Tasks & routines", what: "Type a task in plain words. Keel adds the date, list and time.",
             tips: ["Repeated tasks become routines."], tryID: "routines", tryLabel: "See routines"),
        Area(icon: "doc.text.fill", color: .teal, title: "Notes", what: "Pages, links and meeting notes, all searchable.",
             tips: ["Ask your notes a question."], tryID: "capture", tryLabel: "Open Capture"),
        Area(icon: "envelope.fill", color: .blue, title: "Inbox", what: "Every account in one place, with replies drafted for you.",
             tips: ["What needs you comes first."], tryID: "quickReplies", tryLabel: "Quick replies"),
        Area(icon: "sparkles", color: .purple, title: "The Captain", what: "Ask for anything: plan your week, find a note, draft a message.",
             tips: ["Hold the mic and just talk."], tryID: "ask", tryLabel: "Ask the Captain"),
        Area(icon: "scope", color: .red, title: "Focus", what: "Timers and app blocking for deep work.",
             tips: ["See your sharpest hours."], tryID: "focusRoom", tryLabel: "Focus room"),
        Area(icon: "heart.fill", color: .pink, title: "Body", what: "Medications, water, food and sleep.",
             tips: ["Log a meal by describing it."], tryID: "drinks", tryLabel: "Water & caffeine"),
        Area(icon: "target", color: .green, title: "Goals", what: "Big goals turned into this week's steps.",
             tips: ["Plan the week in two minutes."], tryID: "goals", tryLabel: "Set a goal"),
        Area(icon: "wind", color: .mint, title: "When it's too much", what: "A one-minute reset and one tiny next step.",
             tips: ["Tap the lifebuoy on Today."], tryID: "sos", tryLabel: "Try a reset"),
    ]

    private var explore: some View {
        VStack(spacing: DS.Space.m) {
            Text("Welcome to Keel").font(DS.Font.hero)
            Text("Email, calendar, tasks and notes in one place. Swipe for a quick tour.")
                .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
            TabView(selection: $page) {
                ForEach(areas.indices, id: \.self) { i in areaCard(areas[i]).tag(i).padding(.horizontal, 2) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 320)
            HStack(spacing: 6) {
                ForEach(areas.indices, id: \.self) { i in
                    Circle().fill(i == page ? DS.Palette.accent : DS.Palette.inkSoft.opacity(0.3)).frame(width: 7, height: 7)
                }
            }
            .accessibilityElement().accessibilityLabel("Part \(page + 1) of \(areas.count)")
            HStack {
                Button { withAnimation { page = max(0, page - 1) } } label: { Label("Back", systemImage: "chevron.left") }.disabled(page == 0)
                Spacer()
                Button { withAnimation { page = min(areas.count - 1, page + 1) } } label: { Label("Next", systemImage: "chevron.right").labelStyle(.titleAndIcon) }
                    .disabled(page == areas.count - 1).accessibilityIdentifier("tour.next")
            }
            .font(DS.Font.caption).buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
            Button { showDiscover = true } label: { Label("More to find", systemImage: "square.grid.2x2") }
                .font(DS.Font.caption).buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
        }
    }

    private func areaCard(_ a: Area) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.m) {
                Image(systemName: a.icon).font(.system(size: 30, weight: .semibold)).foregroundStyle(a.color.gradient)
                    .frame(width: 60, height: 60).background(a.color.opacity(0.14), in: .rect(cornerRadius: 16))
                Text(a.title).font(DS.Font.title).foregroundStyle(DS.Palette.ink)
            }
            Text(a.what).font(DS.Font.body).foregroundStyle(DS.Palette.ink).fixedSize(horizontal: false, vertical: true)
            ForEach(a.tips, id: \.self) { t in
                Label { Text(t).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).fixedSize(horizontal: false, vertical: true) }
                    icon: { Image(systemName: "lightbulb.fill").foregroundStyle(a.color) }
            }
            Spacer(minLength: 0)
            Button { tryTool = ToolRoute(id: a.tryID) } label: {
                Label("Try it: \(a.tryLabel)", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).tint(a.color)
            .accessibilityIdentifier("tour.try.\(a.tryID)")
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.card))
    }

    /// Which calendars and reminder lists Keel uses. Shared ones can be turned off in one tap.
    private var calendars: some View {
        VStack(spacing: DS.Space.l) {
            hero("calendar", .red, "Pick your calendars", "Turn off any that aren't yours, like ones others share with you.")
            CalendarChoices(compact: true)
        }
    }

    private let todayStyles: [(id: String, title: String, what: String)] = [
        ("minimal", "Minimal", "Just your next step and who needs you."),
        ("balanced", "Balanced", "Plus your plan, meds and check-in."),
        ("everything", "Everything", "Every card Keel has."),
    ]

    private var you: some View {
        VStack(spacing: DS.Space.l) {
            hero("person.crop.circle.fill", .pink, "Make it yours", "All optional. Stays on this device.")
            VStack(alignment: .leading, spacing: DS.Space.s) {
                TextField("Your name", text: $name).textFieldStyle(.roundedBorder)
                Text("Today shows").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).padding(.top, 6)
                Picker("Today shows", selection: $todayStyle) {
                    ForEach(todayStyles, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented)
                Text(todayStyles.first { $0.id == todayStyle }?.what ?? "").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                Text("I focus best in the").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).padding(.top, 6)
                Picker("I focus best in the", selection: $focusTime) {
                    Text("Not sure").tag(""); Text("Morning").tag("morning"); Text("Afternoon").tag("afternoon"); Text("Evening").tag("evening")
                }
                .pickerStyle(.segmented)
                TextField("Anything else Keel should know?", text: $aboutMe, axis: .vertical)
                    .textFieldStyle(.roundedBorder).padding(.top, 6)
            }
            HStack {
                Button { showMeds = true } label: { Label("Add medications", systemImage: "pills") }.buttonStyle(.bordered)
                Button { showHabits = true } label: { Label("Pick a habit", systemImage: "link") }.buttonStyle(.bordered)
            }
            .font(DS.Font.caption)
        }
        .onAppear(perform: fillName)
    }

    private var ownClaude: some View {
        VStack(spacing: DS.Space.l) {
            hero("sparkles", .orange, "Add Claude", "Optional. Keel works free with Apple Intelligence; Claude makes it smarter.")
            Button { showClaudeConnector = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Use Keel inside your Claude app", systemImage: "arrow.left.arrow.right.circle.fill").font(DS.Font.headline)
                    Text("Nothing extra to pay.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DS.Space.m)
                .background(DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.chip))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.useInClaude")
            if keyOK {
                Label("Claude is connected", systemImage: "checkmark.circle.fill").font(DS.Font.headline).foregroundStyle(DS.Palette.calm)
            } else if KeelServer.serverClaude {
                Label("Claude is already set up through your Keel server", systemImage: "checkmark.circle.fill").font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
            } else {
                VStack(spacing: DS.Space.s) {
                    if let page = AIProvider.claude.keyPage {
                        Link(destination: page) {
                            Label("1. Get a key from Anthropic", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                    }
                    SecureField("2. Paste your key (starts with sk-ant-)", text: $claudeKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button { Task { await saveClaudeKey() } } label: {
                        Label(keyTesting ? "Checking…" : "3. Connect Claude", systemImage: "link").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(DS.Palette.accent)
                    .disabled(claudeKey.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 || keyTesting)
                    if let keyResult {
                        Text(keyResult).font(DS.Font.caption).foregroundStyle(.red).multilineTextAlignment(.center)
                    }
                    Text("Or use an API key (not a Claude Pro plan). Billed by Anthropic per use; stored only on this device.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
                }
            }
        }
    }

    private func saveClaudeKey() async {
        keyTesting = true; defer { keyTesting = false }
        let key = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = await DirectAI.test(.claude, key: key, model: AIProvider.claude.defaultModel) {
            keyResult = error
            Haptics.tap()
        } else {
            KeychainStore.save(key, for: AIProvider.claude.keychainKey)
            UserDefaults.standard.set(AIProvider.claude.rawValue, forKey: "ai.provider")
            claudeKey = ""
            keyResult = nil
            withAnimation(DS.spring) { keyOK = true }
            Haptics.success()
        }
    }

    private var finished: some View {
        VStack(spacing: DS.Space.l) {
            hero("checkmark.seal.fill", DS.Palette.calm, "You're all set", "Try these first:")
            VStack(alignment: .leading, spacing: DS.Space.m) {
                bullet("lifepreserver", "Too much?", "Tap the lifebuoy on Today.")
                bullet("brain.head.profile", "Brain dump", "Say it all; Keel sorts it.")
                bullet("square.grid.2x2", "Everything else", "Behind ⊞ on Today.")
            }
        }
    }

    private func next() {
        if step == 4 { applyTodayStyle(); saveAboutMe() }
        guard step < steps - 1 else { finish(); return }
        var to = step + 1
        // No calendar access: nothing to pick, so that step is skipped for you.
        if to == 3 && !CalendarService.shared.hasCalendarAccess && !CalendarService.shared.hasReminderAccess { to += 1 }
        // Claude already working: nothing to do there either.
        if to == 5 && (keyOK || KeelServer.serverClaude) { to += 1 }
        withAnimation(DS.spring) { step = to }
    }

    private func applyTodayStyle() {
        let keep: Set<TodayCard>
        switch todayStyle {
        case "minimal": keep = [.oneThing, .upNext, .needsYou, .meds]
        case "everything": keep = Set(TodayCard.allCases)
        default: keep = [.autopilot, .meds, .planRitual, .checkIn, .energy, .oneThing, .aiPlan, .upNext, .needsYou, .pinned, .dayReview, .weeklyReview]
        }
        UserDefaults.standard.set(TodayCard.allCases.filter { !keep.contains($0) }.map(\.rawValue).joined(separator: ","), forKey: TodayCard.hiddenKey)
    }

    private func saveAboutMe() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { KeelMemory.shared.add("Call me \(n)") }
        if !focusTime.isEmpty { KeelMemory.shared.add("I focus best in the \(focusTime)") }
        let extra = aboutMe.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { KeelMemory.shared.add(extra) }
    }

    private func finish() {
        applyTodayStyle()
        done = true
        UserDefaults.standard.set(Discover.version, forKey: Discover.seenKey)   // they just saw it in the tour
        Haptics.success()
        dismiss()
    }
}
