import SwiftUI
import SwiftData

// MARK: - Harbor: Today as a home base
//
// Tiles for what matters right now: your next step with Start, Top 3, the next event, people waiting on you,
// body (water and meds), your shared space's messages and quick actions. You pick which tiles show and their
// order (Edit Today). The classic Today, with the theme's chart and cards, is one switch away.

enum HomeStyle {
    static let key = "home.style"            // "harbor" (default) or "classic"
    static var isHarbor: Bool { (UserDefaults.standard.string(forKey: key) ?? "harbor") == "harbor" }
}

enum HarborTile: String, CaseIterable, Identifiable {
    case next, day, top3, event, waiting, body, space, actions, cards
    var id: String { rawValue }
    static let key = "home.harbor.tiles"
    static let defaults: [HarborTile] = [.next, .day, .top3, .event, .waiting, .body, .space, .actions]

    var title: String {
        switch self {
        case .next: "Next step"; case .day: "Your day: timeline (routines, meetings, tasks)"; case .top3: "Top 3"; case .event: "Next event"; case .waiting: "Waiting on you"
        case .body: "Body: water and meds"; case .space: "Shared space messages"; case .actions: "Quick actions"
        case .cards: "My Today cards (from the classic Today)"
        }
    }
    var icon: String {
        switch self {
        case .next: "play.circle.fill"; case .day: "rectangle.stack"; case .top3: "3.circle.fill"; case .event: "calendar"; case .waiting: "person.crop.circle.badge.exclamationmark"
        case .body: "drop.fill"; case .space: "bubble.left.and.bubble.right.fill"; case .actions: "square.grid.2x2.fill"; case .cards: "rectangle.stack.fill"
        }
    }
    /// Half-width tiles pair up side by side.
    var half: Bool { [.top3, .event, .waiting, .body].contains(self) }

    /// The day timeline arrived after you'd chosen your tiles: put it under Next step once (remove it in Edit Today).
    static func addDayOnce() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "home.harbor.day.added") else { return }
        d.set(true, forKey: "home.harbor.day.added")
        guard let raw = d.string(forKey: key), !raw.isEmpty, !Arrange.byHand(raw), !raw.contains("day") else { return }
        var list = raw.split(separator: ",").map(String.init)
        list.insert("day", at: list.firstIndex(of: "next").map { $0 + 1 } ?? 0)
        d.set(list.joined(separator: ","), forKey: key)
    }

    /// The parts this page can have besides cards: the greeting and every tile.
    static let pieces: [ArrangePiece] = [ArrangePiece(id: "hello", title: "Date, greeting and progress", icon: "hand.wave")]
        + allCases.map { ArrangePiece(id: $0.rawValue, title: $0.title, icon: $0.icon, half: $0.half) }

    /// The page as it was before cards could go anywhere: the overload check, the greeting, then your tiles.
    @MainActor static func start(_ raw: String) -> [String] {
        let check = HomeModules.current(UserDefaults.standard.string(forKey: HomeModules.key) ?? "").contains(.dayCheck) ? [PageCard(.dayCheck).id] : []
        let tiles = raw.isEmpty || Arrange.byHand(raw) ? defaults.map(\.rawValue) : raw.split(separator: ",").map(String.init)
        return check + ["hello"] + tiles
    }
    @MainActor static func ids(_ raw: String) -> [String] {
        let known = Set(pieces.map(\.id))
        return Arrange.decode(Arrange.byHand(raw) ? raw : "", defaults: start(raw)) { known.contains($0) || PageCard($0).exists }
    }
}

struct HarborHome: View {
    let day: HomeDay
    var startFocus: (TaskItem?) -> Void
    var brainDump: () -> Void
    var splitInto: [String] = []
    @AppStorage(HarborTile.key) private var raw = ""
    @AppStorage(HomeModules.key) private var modulesRaw = ""

    var body: some View {
        ArrangePage(key: HarborTile.key, defaults: HarborTile.start(raw), own: HarborTile.pieces, splitInto: splitInto, spacing: 12, onlyByHand: true) { id in
            if let t = HarborTile(rawValue: id) { tile(t) } else { header }
        }
    }

    private var header: some View {
        // A job (a list that folds together, like Coming Home) counts once, not once per step.
        let total = day.doneToday + DayJobs.group(day.waypoints.compactMap(\.task)).count
        let name = SharedLists.myName.split(separator: " ").first.map(String.init) ?? ""
        let hello = name.isEmpty || name == UIDevice.current.name ? day.partOfDay : "\(day.partOfDay), \(name)"
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.now.formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased())
                    .font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(DS.Palette.inkSoft)
                Text(hello).font(DS.Font.hero).foregroundStyle(DS.Palette.ink).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer()
            if total > 0 {
                ZStack {
                    Circle().stroke(DS.Palette.inkSoft.opacity(0.2), lineWidth: 5)
                    Circle().trim(from: 0, to: CGFloat(day.doneToday) / CGFloat(total))
                        .stroke(DS.Palette.calm, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text("\(day.doneToday)/\(total)").font(.caption.weight(.semibold)).monospacedDigit()
                }
                .frame(width: 48, height: 48)
                .accessibilityElement().accessibilityLabel("\(day.doneToday) of \(total) done today")
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func tile(_ t: HarborTile) -> some View {
        switch t {
        case .next: HarborNextTile(day: day, startFocus: startFocus, brainDump: brainDump)
        case .day: CalmDaySection(day: day)
        case .top3: HarborTop3Tile()
        case .event: HarborEventTile(day: day)
        case .waiting: HarborWaitingTile()
        case .body: HarborBodyTile()
        case .space: HarborSpaceTile()
        case .actions: HarborActions(startFocus: { startFocus(nil) }, brainDump: brainDump)
        case .cards: HomeModule.stack(HomeModules.current(modulesRaw).filter { $0 != .dayCheck })
        }
    }
}

/// The look every Harbor tile shares.
private struct HarborCard<Content: View>: View {
    var tint: Color = DS.Palette.elevated
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(tint, in: .rect(cornerRadius: 18))
    }
}

private struct TileLabel: View {
    let text: String
    var color: Color = DS.Palette.inkSoft
    var body: some View { Text(text).font(.caption.weight(.semibold)).foregroundStyle(color) }
}

struct HarborNextTile: View {
    let day: HomeDay
    var startFocus: (TaskItem?) -> Void
    var brainDump: () -> Void
    @Environment(\.modelContext) private var ctx
    @State private var confirmDelete: TaskItem?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let t = day.nextTask {
                NavigationLink { LazyView(TaskDetailView(task: t)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NEXT STEP · \(ADHDCoach.minutes(t)) MIN").font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(Nautical.brass)
                        Text(t.title).font(.system(.title3, design: .serif)).foregroundStyle(.white).lineLimit(3).multilineTextAlignment(.leading)
                        if let s = t.microSteps.first(where: { !$0.done }) {
                            Text("First: \(s.text)").font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                Button { startFocus(t) } label: {
                    Text("Start").font(.headline).padding(.horizontal, 18).frame(height: 44)
                        .background(Nautical.brass, in: .rect(cornerRadius: 14)).foregroundStyle(Color(red: 0.12, green: 0.17, blue: 0.27))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("harbor.start")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NOTHING PRESSING").font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(Nautical.brass)
                    Text("Clear water. Empty your head?").font(.system(.title3, design: .serif)).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: brainDump) {
                    Text("Brain dump").font(.headline).padding(.horizontal, 14).frame(height: 44)
                        .background(Nautical.brass, in: .rect(cornerRadius: 14)).foregroundStyle(Color(red: 0.12, green: 0.17, blue: 0.27))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color(red: 0.12, green: 0.23, blue: 0.41), in: .rect(cornerRadius: 20))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 20))
        // Press and hold: the quick moves, so you can clear the next step without opening it.
        .contextMenu {
            if let t = day.nextTask {
                Button("Done", systemImage: "checkmark.circle") {
                    withAnimation(.easeOut(duration: 0.28)) { _ = TaskActions.setDone(t, true) }
                }
                Button(t.recurrence != nil ? "Skip this time" : "Not now", systemImage: "forward") {
                    Haptics.tap()
                    withAnimation(.easeOut(duration: 0.28)) { TaskActions.skip(t) }
                }
                Button("Start Focus", systemImage: "timer") { startFocus(t) }
                Menu("Move", systemImage: "calendar") {
                    Button("Tomorrow", systemImage: "sunrise") { move(t, days: 1) }
                    Button("Next Week", systemImage: "calendar.badge.clock") { move(t, days: 7) }
                    Button("Someday", systemImage: "moon.zzz") {
                        Haptics.tap()
                        withAnimation(.easeOut(duration: 0.28)) { t.isSomeday = true; t.dueDate = nil; t.updatedAt = Date() }
                        try? ctx.save()
                    }
                }
                Button("Won't Do", systemImage: "xmark.circle") {
                    Haptics.tap()
                    withAnimation(.easeOut(duration: 0.28)) { TaskMeta.setWontDo(t, true) }
                    try? ctx.save()
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = t }
            }
        }
        .confirmationDialog("Delete this task?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: confirmDelete) { t in
            if t.recurrence != nil {
                Button("Skip just this time") { TaskActions.skip(t) }
            }
            Button(t.recurrence != nil ? "Delete it and every repeat" : "Delete", role: .destructive) {
                withAnimation(.easeOut(duration: 0.28)) { TaskActions.delete(t, ctx: ctx) }
                try? ctx.save()
            }
        } message: { t in
            Text(t.recurrence != nil ? "“\(t.title)” repeats. Deleting removes it for good (it stays in Recently Deleted for 30 days)." : "It stays in Recently Deleted for 30 days.")
        }
    }

    private func move(_ t: TaskItem, days: Int) {
        Haptics.tap()
        let day = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: Date()))!
        withAnimation(.easeOut(duration: 0.28)) { TaskActions.reschedule(t, to: day) }
        try? ctx.save()
    }
}

struct HarborTop3Tile: View {
    @State private var day = KitTop3Day(day: Kit.dayKey(), items: [], done: [])

    var body: some View {
        HarborCard {
            TileLabel(text: "Top 3")
            let picked = day.items.enumerated().filter { !$0.element.isEmpty }
            if picked.isEmpty {
                NavigationLink { LazyView(KitTop3View()) } label: {
                    Text("Pick the 3 that would make today a win").font(.subheadline).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            } else {
                ForEach(picked, id: \.offset) { i, text in
                    Button { toggle(i) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: day.done[safe: i] == true ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(day.done[safe: i] == true ? DS.Palette.calm : DS.Palette.inkSoft)
                            Text(text).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                .strikethrough(day.done[safe: i] == true).foregroundStyle(day.done[safe: i] == true ? DS.Palette.inkSoft : DS.Palette.ink)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        day = Kit.load(KitTop3.key, as: KitTop3Day.self).first { $0.day == Kit.dayKey() } ?? KitTop3Day(day: Kit.dayKey(), items: [], done: [])
    }

    private func toggle(_ i: Int) {
        while day.done.count <= i { day.done.append(false) }
        day.done[i].toggle()
        var all = Kit.load(KitTop3.key, as: KitTop3Day.self).filter { $0.day != day.day }
        all.append(day)
        Kit.save(all, KitTop3.key)
        Haptics.tap()
    }
}

struct HarborEventTile: View {
    let day: HomeDay
    var body: some View {
        HarborCard(tint: DS.Palette.meeting.opacity(0.16)) {
            TileLabel(text: "Next event", color: DS.Palette.ink)
            if let e = day.events.first, let t = e.time {
                Text(t.formatted(date: .omitted, time: .shortened)).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(DS.Palette.ink)
                Text(e.title).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(DS.Palette.ink)
                Text(until(t) + (e.place.map { " · \($0)" } ?? "")).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
            } else {
                Text("Nothing else on the calendar today").font(.subheadline).foregroundStyle(DS.Palette.ink)
            }
        }
        .onTapGesture { AppRouter.shared.tab = .calendar }
    }
    private func until(_ t: Date) -> String {
        let m = Int(t.timeIntervalSince(day.now) / 60)
        if m <= 0 { return "Now" }
        return m < 60 ? "In \(m) min" : "In \(m / 60) h \(m % 60 == 0 ? "" : "\(m % 60) min")".trimmingCharacters(in: .whitespaces)
    }
}

/// People waiting on you: only the last 8 days of unarchived mail (as Needs you), counted once per change.
struct HarborWaitingTile: View {
    @Query private var emails: [EmailMessage]
    @Query private var accounts: [MailAccount]
    @State private var memo: (key: String, count: Int, top: String?)?

    init() {
        let since = Date().addingTimeInterval(-8 * 86_400)
        _emails = Query(filter: #Predicate<EmailMessage> { !$0.isArchived && $0.receivedAt > since }, sort: \EmailMessage.receivedAt, order: .reverse)
    }

    private var key: String { "\(emails.count)|\(emails.first?.id ?? "")|\(accounts.count)" }

    var body: some View {
        let m = memo?.key == key ? memo : nil
        HarborCard {
            TileLabel(text: "Waiting on you")
            Text("\(m?.count ?? 0)").font(.title.weight(.semibold)).monospacedDigit().foregroundStyle(DS.Palette.ink)
            Text((m?.count ?? 0) == 1 ? "person needs a reply" : (m?.count ?? 0) == 0 ? "Nobody's waiting" : "people need a reply")
                .font(.caption).foregroundStyle(DS.Palette.inkSoft)
            if let top = m?.top { Text(top).font(.caption.weight(.medium)).lineLimit(1).foregroundStyle(DS.Palette.ink) }
        }
        .onTapGesture { AppRouter.shared.tab = .inbox }
        .task(id: key) {
            let mine = Set(accounts.map { $0.address.lowercased() })
            let waiting = emails.filter { MailNoise.needsYou($0, myAddresses: mine) }
            memo = (key, waiting.count, waiting.max { $0.priorityScore < $1.priorityScore }?.fromName)
        }
    }
}

struct HarborBodyTile: View {
    @Query(filter: #Predicate<Medication> { $0.isActive }) private var meds: [Medication]
    @Query private var doses: [MedDose]
    @State private var water = Drinks.waterToday
    @State private var goal = Drinks.goal

    init() {
        let start = Calendar.current.startOfDay(for: Date())
        _doses = Query(filter: #Predicate<MedDose> { $0.takenAt >= start })
    }

    private var nextMed: String? {
        let nowMin = Calendar.current.component(.hour, from: Date()) * 60 + Calendar.current.component(.minute, from: Date())
        let due = meds.flatMap { m in m.times.filter { MedEngine.taken(m, slot: $0, doses: doses) == nil }.map { $0 } }.sorted()
        guard let first = due.first(where: { $0 >= nowMin - 60 }) ?? due.first else { return meds.isEmpty ? nil : "All taken" }
        return MedEngine.timeLabel(first)
    }

    var body: some View {
        HarborCard {
            TileLabel(text: "Body")
            HStack { Text("Water").font(.subheadline); Spacer(); Text("\(Drinks.format(water))").font(.subheadline.weight(.semibold)).monospacedDigit() }
            ProgressView(value: Double(min(water, goal)), total: Double(max(goal, 1))).tint(DS.Palette.meeting)
            if let next = nextMed {
                HStack { Text("Meds").font(.subheadline); Spacer(); Text(next).font(.subheadline.weight(.semibold)) }
            }
        }
        .foregroundStyle(DS.Palette.ink)
        .onReceive(NotificationCenter.default.publisher(for: WaterHealth.changed)) { _ in water = Drinks.waterToday; goal = Drinks.goal }
        .onAppear { water = Drinks.waterToday; goal = Drinks.goal }
    }
}

/// Your shared space's newest message, and how many you haven't seen.
struct HarborSpaceTile: View {
    @State private var latest: ChatMessage?
    @State private var unseen = 0
    private var space: SpaceRef? { Spaces.all.first }
    /// The team chat with something new, or the one used last.
    private var chat: (team: Team, channel: TeamChannel)? {
        var best: (team: Team, channel: TeamChannel)?
        var top = -1.0
        for t in TeamStore.shared.open {
            for c in t.channels ?? [] {
                let score = (c.last?.at ?? 0) + (c.unread > 0 ? 1e15 : 0)
                if score > top { best = (team: t, channel: c); top = score }
            }
        }
        return best
    }

    private func teamTile(_ t: Team, _ c: TeamChannel) -> some View {
        let name = t.isDM ? t.name : "\(t.name) #\(c.name)"
        return NavigationLink { LazyView(TeamChatView(team: t.id, channel: c.id)) } label: {
            HarborCard {
                HStack {
                    TileLabel(text: c.unread > 0 ? "\(name), \(c.unread) new" : name)
                    Spacer()
                    Text("Open chat").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                }
                if let m = c.last {
                    HStack(alignment: .top, spacing: 10) {
                        TeamBadge(name: m.by, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.text).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(DS.Palette.ink)
                            Text("\(m.by), \(Date(timeIntervalSince1970: m.at / 1000).formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                    }
                } else {
                    Text("Message your team, or share a task or a note.").font(.subheadline).foregroundStyle(DS.Palette.ink)
                }
            }
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        if let chat {
            teamTile(chat.team, chat.channel)
        } else if let space {
            NavigationLink { LazyView(SpaceChatView(space: space)) } label: {
                HarborCard {
                    HStack {
                        TileLabel(text: unseen > 0 ? "\(space.name) · \(unseen) new" : space.name)
                        Spacer()
                        Text("Open chat").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                    }
                    if let m = latest {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: m.item == nil ? "bubble.left.fill" : "checkmark.circle").foregroundStyle(DS.Palette.calm)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.item?.title ?? m.text).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(DS.Palette.ink)
                                Text("\(m.by) · \(m.date.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                    } else {
                        Text("Message the people in this space, or send them a task.").font(.subheadline).foregroundStyle(DS.Palette.ink)
                    }
                }
            }
            .buttonStyle(.plain)
            .task {
                // Checked when Today opens and every 30 seconds while it's showing.
                while !Task.isCancelled {
                    if let page = try? await SpaceChatAPI.load(space.id, after: 0) {
                        latest = page.messages.last
                        let seen = SpaceChatAPI.seen(space.id)
                        unseen = page.messages.filter { $0.id > seen && $0.by != SharedLists.myName }.count
                    }
                    try? await Task.sleep(for: .seconds(30))
                }
            }
        } else {
            NavigationLink { LazyView(SpacesView()) } label: {
                HarborCard {
                    TileLabel(text: "Shared space")
                    Text("Start a family or team space to message each other and send tasks and notes.").font(.subheadline).foregroundStyle(DS.Palette.ink)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

struct HarborActions: View {
    var startFocus: () -> Void
    var brainDump: () -> Void
    @State private var poured = false

    var body: some View {
        HStack(spacing: 8) {
            action("Brain dump", "text.alignleft", brainDump)
            action("Focus", "scope", startFocus)
            action(poured ? "Logged" : "Water", poured ? "checkmark" : "drop.fill") {
                Drinks.addWater(ml: Drinks.waterSizes.first?.ml ?? 250)
                NotificationCenter.default.post(name: WaterHealth.changed, object: nil)
                Haptics.success()
                poured = true
                Task { try? await Task.sleep(for: .seconds(2)); poured = false }
            }
            action("Captain", "steeringwheel") { AppRouter.shared.showCaptain = true }
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3).foregroundStyle(DS.Palette.accent)
                Text(title).font(.caption2.weight(.medium)).foregroundStyle(DS.Palette.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(DS.Palette.elevated, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("harbor.action.\(title)")
    }
}

/// Edit Today for Harbor: which tiles show and in what order, or go back to the classic Today.
struct HarborTilesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HarborTile.key) private var raw = ""
    @AppStorage(HomeStyle.key) private var style = "harbor"
    @State private var chosen: [String] = []
    @State private var adding = false
    @AppStorage(HomeHero.styleKey) private var dayStyle = CalmStyle.watches.rawValue

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(chosen, id: \.self) { id in label(id) }
                        .onMove { chosen.move(fromOffsets: $0, toOffset: $1); save() }
                        .onDelete { chosen.remove(atOffsets: $0); save() }
                } header: { Text("On the page") } footer: { Text("Drag to reorder; swipe to remove. Small tiles sit side by side in pairs.") }
                Section { Button("Add any card or tool", systemImage: "plus") { adding = true } }
                let missing = HarborTile.pieces.filter { !chosen.contains($0.id) }
                if !missing.isEmpty {
                    Section("Add a tile") {
                        ForEach(missing) { t in
                            Button { chosen.append(t.id); save() } label: { Label(t.title, systemImage: t.icon) }
                        }
                    }
                }
                Section {
                    CalmStylePicker()
                } header: { Text("Your day") } footer: { Text(CalmStyle.from(dayStyle).blurb) }
                Section {
                    Toggle("Use the classic Today", isOn: Binding(get: { style == "classic" }, set: { style = $0 ? "classic" : "harbor" }))
                } footer: { Text("The classic Today shows your theme's chart and the cards you chose before.") }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $adding) { CardGallery(groups: PageCard.groups, used: Set(chosen)) { chosen += $0; save() } }
            .onAppear { chosen = HarborTile.ids(raw) }
        }
    }

    private func save() { raw = Arrange.encode(chosen) }
    private func label(_ id: String) -> some View {
        let p = HarborTile.pieces.first(where: { $0.id == id })
        return Label(p?.title ?? PageCard(id).title, systemImage: p?.icon ?? PageCard(id).icon)
    }
}
