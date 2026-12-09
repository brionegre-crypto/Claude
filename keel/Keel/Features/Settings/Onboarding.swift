import SwiftUI
import SwiftData
import AuthenticationServices
import UserNotifications
import Contacts
import EventKit

/// First run: a few minutes that leave Keel set up for you. Every step can be skipped.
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

    /// welcome · connect your apps · tour of Keel · Today style · about you · Claude · done
    private let steps = 7
    @State private var showImport = false
    @State private var claudeKey = ""
    @State private var keyTesting = false
    @State private var keyResult: String?
    @State private var keyOK = DirectAI.isConfigured
    @State private var tryTool: ToolRoute?

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(step + 1), total: Double(steps)).tint(DS.Palette.accent).padding()
            ScrollView {
                VStack(spacing: DS.Space.l) {
                    switch step {
                    case 0: welcome
                    case 1: connect
                    case 2: explore
                    case 3: today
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
                    Text(step == steps - 1 ? "Open Today" : "Continue")
                        .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                        .background(DS.Palette.accent, in: Capsule()).foregroundStyle(.white)
                }
                if step > 0 && step < steps - 1 {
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

    private var welcome: some View {
        VStack(spacing: DS.Space.l) {
            HorizonHeader(title: "Welcome to Keel", detail: "Your second brain, on calm water")
            Text("Email, calendar, tasks, notes and habits in one calm place, built for busy brains. The sky above every screen follows your day; what needs you sits above the waterline.")
                .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: DS.Space.m) {
                bullet("1.circle.fill", "One thing at a time", "Today shows your single best next step, not a wall of everything.")
                bullet("sparkles", "Keel does the prep", "Replies drafted, your day balanced, inbox sorted. You approve with a tap.")
                bullet("lock.shield.fill", "Private by design", "AI runs on your iPhone with Apple Intelligence. Your notes, tasks and mail stay on your devices and in your own iCloud.")
            }
            // One tap: your devices stay in sync through your iCloud, and Keel's server gives you your own private
            // space. Claude help comes from your own key (the Claude step). Optional; Skip works too.
            if account.isSignedIn {
                Label(account.serverMessage ?? "Signed in with Apple.", systemImage: "checkmark.circle.fill")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.calm).multilineTextAlignment(.leading)
            } else {
                VStack(spacing: 6) {
                    SignInWithAppleButton(.signIn) { req in req.requestedScopes = [.fullName, .email] }
                        onCompletion: { result in Task { await account.handle(result) } }
                        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                        .frame(height: 48)
                    Text("Gives you your own private Keel space and keeps your devices in sync. You can skip and do it later in Settings → Account.")
                        .font(.caption2).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
                }
            }
        }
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
                      why: "Gmail, Outlook, iCloud, Yahoo or any account. Keel sorts it and finds what needs you.",
                      on: !accounts.isEmpty, action: accounts.isEmpty ? "Connect" : "Add another"),
            Connector(id: "calendar", icon: "calendar", color: .red, title: "Calendar & Reminders",
                      why: "Every calendar on this device, and Apple Reminders synced both ways.",
                      on: calendarAllowed, action: "Allow"),
            Connector(id: "notify", icon: "bell.badge.fill", color: .orange, title: "Notifications",
                      why: "Nudges for tasks, medications, water and focus. Never more than you choose.",
                      on: notificationsAllowed, action: "Allow"),
            Connector(id: "notes", icon: "doc.richtext.fill", color: .teal, title: "Your notes",
                      why: "Bring in Notion, Obsidian, Evernote, Google Keep, Apple Notes or Bear, with folders and links.",
                      on: notesImported, action: "Import"),
        ]
        if BodyHealth.available {
            c.append(Connector(id: "health", icon: "heart.fill", color: .pink, title: "Apple Health",
                               why: "Sleep sets your energy for the day; water, steps and workouts fill in Body by themselves.",
                               on: healthOn, action: "Connect"))
        }
        #if !targetEnvironment(macCatalyst)
        c.append(Connector(id: "screentime", icon: "hourglass", color: .indigo, title: "Screen Time",
                           why: "Lets Focus block the apps that pull you away, only while you're focusing.",
                           on: blockingOn, action: "Allow"))
        #endif
        c.append(Connector(id: "contacts", icon: "person.crop.circle.fill", color: .gray, title: "Contacts",
                           why: "Birthdays become countdowns, and Keep in touch knows who matters.",
                           on: contactsOn, action: "Allow"))
        return c
    }

    private var connect: some View {
        VStack(spacing: DS.Space.l) {
            hero("link.circle.fill", .blue, "Connect your apps", "Each one makes Keel more useful. Connect what you like now; the rest can wait.")
            Text("\(connectedCount) of \(connectors.count) connected")
                .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                .accessibilityIdentifier("onboarding.connectedCount")
            VStack(spacing: DS.Space.s) {
                ForEach(connectors) { c in connectorRow(c) }
            }
            Button { showConnected = true } label: {
                Label("More: Photos, Messages, Siri and Shortcuts", systemImage: "ellipsis.circle").font(DS.Font.caption)
            }
            .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
            Text("Everything here stays on your devices. Change any of it later in Settings → Connected Apps.")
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
        Area(icon: "sun.max.fill", color: .orange, title: "Today", what: "Your day as a few clear jobs and one next step, not a wall of everything.",
             tips: ["The sky follows your day; what needs you sits above the waterline.", "Feeling overloaded? \"Too much today\" moves what can wait."],
             tryID: "plan", tryLabel: "Plan my day"),
        Area(icon: "checklist", color: .blue, title: "Tasks & routines", what: "Capture anything in plain words; Keel adds the date, list and time it really takes.",
             tips: ["Hold a task to start it now with a Lock Screen timer.", "Turn repeated tasks into a routine that runs itself."],
             tryID: "routines", tryLabel: "See routines"),
        Area(icon: "doc.text.fill", color: .teal, title: "Notes & second brain", what: "Pages, links, databases and meeting notes, all searchable and connected.",
             tips: ["Type [[ to link a page; backlinks show up by themselves.", "Ask your notes a question and get an answer with sources."],
             tryID: "capture", tryLabel: "Open Capture"),
        Area(icon: "envelope.fill", color: .blue, title: "Inbox", what: "Every account in one inbox, sorted, with replies drafted for you to approve.",
             tips: ["What needs you rises to the top; newsletters and noise wait below.", "Clear five emails in a minute with Quick replies."],
             tryID: "quickReplies", tryLabel: "Quick replies"),
        Area(icon: "sparkles", color: .purple, title: "The Captain", what: "Ask for anything: plan the week, change your calendar, find a note, draft a message.",
             tips: ["Hold the mic and just talk; Keel turns it into tasks and events.", "It can do things for you, and always asks first."],
             tryID: "ask", tryLabel: "Ask the Captain"),
        Area(icon: "scope", color: .red, title: "Focus", what: "Timers, a focus room with company, and blocking of the apps that pull you away.",
             tips: ["Focus forecast shows your sharpest hours.", "Soft focus hides the inbox; hard focus blocks apps."],
             tryID: "focusRoom", tryLabel: "Focus room"),
        Area(icon: "heart.fill", color: .pink, title: "Body & health", what: "Medications, water, food, sleep and training, with Apple Health filling in the rest.",
             tips: ["Log a meal by describing it or scanning it.", "Water reminders adjust to what you've already had."],
             tryID: "drinks", tryLabel: "Water & caffeine"),
        Area(icon: "target", color: .green, title: "Goals", what: "Weekly, monthly and yearly goals that turn into this week's steps.",
             tips: ["Plan the week on Sunday in two minutes.", "Reviews show how far you've come."],
             tryID: "goals", tryLabel: "Set a goal"),
        Area(icon: "wind", color: .mint, title: "When it's too much", what: "A one-minute reset, breathing, and one tiny step to get going again.",
             tips: ["Tap the lifebuoy on Today any time.", "The Dopamine menu has easy wins when you're low."],
             tryID: "sos", tryLabel: "Try a reset"),
    ]

    private var explore: some View {
        VStack(spacing: DS.Space.m) {
            Text("A quick tour").font(DS.Font.hero)
            Text("Swipe through the parts of Keel. Tap Try it to open one; close it to come back here.")
                .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
            TabView(selection: $page) {
                ForEach(areas.indices, id: \.self) { i in areaCard(areas[i]).tag(i).padding(.horizontal, 2) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 390)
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
            Button { showDiscover = true } label: { Label("More to find: vault, errands, shared lists and more", systemImage: "square.grid.2x2") }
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

    private var today: some View {
        VStack(spacing: DS.Space.l) {
            hero("sun.max.fill", .orange, "How should Today feel?", "You can change this any time from Customize Today.")
            ForEach([("minimal", "Minimal", "Just one thing, up next and who needs you."),
                     ("balanced", "Balanced", "Plus your plan, meds, check-in and what Keel prepared."),
                     ("everything", "Everything", "Every card: packages, trips, promises, people and more.")], id: \.0) { option in
                Button { todayStyle = option.0; Haptics.tap() } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.1).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                            Text(option.2).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Image(systemName: todayStyle == option.0 ? "checkmark.circle.fill" : "circle").foregroundStyle(DS.Palette.accent)
                    }
                    .padding(DS.Space.m)
                    .background(DS.Palette.elevated, in: .rect(cornerRadius: DS.Radius.chip))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var you: some View {
        VStack(spacing: DS.Space.l) {
            hero("brain.fill", .pink, "Teach Keel about you", "Optional. It makes plans, drafts and answers feel like yours. Stays on this iPhone.")
            VStack(spacing: DS.Space.s) {
                TextField("What should Keel call you?", text: $name).textFieldStyle(.roundedBorder)
                Picker("I focus best in the", selection: $focusTime) {
                    Text("Not sure").tag(""); Text("Morning").tag("morning"); Text("Afternoon").tag("afternoon"); Text("Evening").tag("evening")
                }
                .pickerStyle(.segmented)
                TextField("Anything else? (e.g. I work from home, my kids are Leo and Mia)", text: $aboutMe, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Button { showMeds = true } label: { Label("Add medications", systemImage: "pills") }.buttonStyle(.bordered)
                Button { showHabits = true } label: { Label("Pick a habit", systemImage: "link") }.buttonStyle(.bordered)
            }
            .font(DS.Font.caption)
        }
    }

    private var ownClaude: some View {
        VStack(spacing: DS.Space.l) {
            hero("sparkles", .orange, "Connect your Claude", "Keel's Claude help (the Captain, smarter plans, drafts and meeting notes) runs on your own Claude key. Without one, Keel uses the free Apple Intelligence on this device.")
            VStack(alignment: .leading, spacing: DS.Space.m) {
                bullet("iphone", "Free without a key", "Apple Intelligence runs on your device. Nothing to set up, nothing to pay.")
                bullet("key.fill", "Your key, your bill", "With a Claude API key, requests go straight from your device to Anthropic, which bills you per use. Most people spend a few dollars a month.")
                bullet("exclamationmark.circle", "Not the same as Claude Pro", "A Claude Pro or Max chat subscription can't be connected to other apps. You need an API key from the Anthropic Console, with a payment method added there.")
            }
            Button { showClaudeConnector = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Already pay for Claude? Use Keel inside your Claude app", systemImage: "arrow.left.arrow.right.circle.fill").font(DS.Font.headline)
                    Text("Add Keel as a connector in Claude (Pro, Max or free). No key, nothing extra to pay.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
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
                    Text("The key is stored only in this device's Keychain. Change or remove it any time in Settings → AI & Privacy.")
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
            hero("checkmark.seal.fill", DS.Palette.calm, "You're all set", "A few things to try first:")
            VStack(alignment: .leading, spacing: DS.Space.m) {
                bullet("lifepreserver", "Feeling overwhelmed?", "Tap the lifebuoy on Today for a one-minute reset.")
                bullet("brain.head.profile", "Brain dump", "Get everything out of your head; Keel sorts it into tasks, events and notes.")
                bullet("square.grid.2x2", "Everything", "Every feature lives behind ⊞ on Today. How Keel works explains them all.")
            }
        }
    }

    private func next() {
        if step == 3 { applyTodayStyle() }
        if step == 4 { saveAboutMe() }
        if step < steps - 1 { withAnimation(DS.spring) { step += 1 } } else { finish() }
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
        done = true
        UserDefaults.standard.set(Discover.version, forKey: Discover.seenKey)   // they just saw it in the tour
        Haptics.success()
        dismiss()
    }
}
