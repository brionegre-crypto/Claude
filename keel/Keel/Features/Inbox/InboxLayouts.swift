import SwiftUI
import SwiftData
import EventKit

// MARK: - Choices

/// The ways the inbox can be laid out. All mail (every account in one list, newest first) is what you get until you pick
/// something else. Split is the inbox as it's always been; the rest are new designs you can switch
/// to in Customise (Inbox → ⋯ → Customise this inbox). Each device remembers its own.
enum InboxLayout: String, CaseIterable, Identifiable {
    case allMail
    case clearDay, timeLeft, plainWords             // the designs that run through the whole app
    case split, frontPage, people, dayLine, board, messages, oneThing, widgets, writtenUp, fastLane, harbour
    var id: String { rawValue }
    static let standard = InboxLayout.allMail
    /// Drawn by InboxView's own list, with swipes, selecting and older mail.
    var isList: Bool { self == .allMail || self == .split }

    /// Once per device: everyone moves to All mail. iCloud's copy changes too, or the next sync would bring the old layout back.
    static let movedKey = "sync.allMail.v1"            // "sync." stays on this device: each one moves on its own
    static func moveToAllMail(_ d: UserDefaults = .standard, cloud: (String, String) -> Void = { NSUbiquitousKeyValueStore.default.set($1, forKey: $0) }) {
        guard !d.bool(forKey: movedKey) else { return }
        d.set(true, forKey: movedKey)
        d.set(allMail.rawValue, forKey: InboxDesign.layoutKey)
        cloud("s:" + InboxDesign.layoutKey, allMail.rawValue)
    }
    var design: KeelDesign? { KeelDesign(rawValue: rawValue) }

    var title: String {
        switch self {
        case .allMail: "All mail"
        case .clearDay, .timeLeft, .plainWords: design?.title ?? ""
        case .split: "Split Inbox"; case .frontPage: "Front Page"; case .people: "People First"; case .dayLine: "Day Line"
        case .board: "Board"; case .messages: "Messages"; case .oneThing: "Just This One"; case .widgets: "Widget Board"
        case .writtenUp: "Written Up"; case .fastLane: "Fast Lane"; case .harbour: "The Harbour"
        }
    }
    var detail: String {
        switch self {
        case .allMail: "Every account in one list, newest first"
        case .clearDay: "People who need you as cards, the rest folded into piles"
        case .timeLeft: "How many minutes it takes to answer everyone"
        case .plainWords: "Who needs you, written as a sentence"
        case .split: "Tabs, Needs you and the full list (the original)"
        case .frontPage: "Like a newspaper: a lead story, columns, and the rest in brief"
        case .people: "Faces first; tap a person for everything they sent"
        case .dayLine: "Mail on your day, next to your meetings"
        case .board: "Columns: Reply, Waiting on, Read later, Done. Drag to move"
        case .messages: "Email as chats, one row per person"
        case .oneThing: "One email on screen, the rest only as counts"
        case .widgets: "Tiles you choose and arrange"
        case .writtenUp: "Your new mail written up in three short paragraphs"
        case .fastLane: "Dense one-line rows and split tabs, keyboard first"
        case .harbour: "Nautical: ships in port, at anchor, on the horizon"
        }
    }
    var icon: String {
        switch self {
        case .allMail: "tray.2"
        case .clearDay, .timeLeft, .plainWords: design?.icon ?? "tray.full"
        case .split: "tray.full"; case .frontPage: "newspaper"; case .people: "person.2.circle"; case .dayLine: "clock.arrow.circlepath"
        case .board: "rectangle.split.3x1"; case .messages: "bubble.left.and.bubble.right"; case .oneThing: "1.circle"
        case .widgets: "square.grid.2x2"; case .writtenUp: "text.alignleft"; case .fastLane: "bolt.horizontal"; case .harbour: "ferry"
        }
    }
}

/// Pieces any layout can show. Switch each on or off and put them in your order.
enum InboxWidget: String, CaseIterable, Identifiable {
    case needsYou, brief, people, followUps, arriving, bills, toRead, calendar, toolCards, streak
    var id: String { rawValue }
    var title: String {
        switch self {
        case .needsYou: "Needs you"; case .brief: "Captain's brief"; case .people: "People waiting"; case .followUps: "Follow-ups due"
        case .arriving: "Arriving"; case .bills: "Bills"; case .toRead: "To read"; case .calendar: "Today's calendar"
        case .toolCards: "Tool cards"; case .streak: "Cleared this week"
        }
    }
    var icon: String {
        switch self {
        case .needsYou: "exclamationmark.bubble"; case .brief: "text.quote"; case .people: "person.crop.circle"; case .followUps: "arrowshape.turn.up.left"
        case .arriving: "shippingbox"; case .bills: "creditcard"; case .toRead: "newspaper"; case .calendar: "calendar"
        case .toolCards: "square.grid.2x2"; case .streak: "flame"
        }
    }
    /// Tiles that look best across the whole width.
    var wide: Bool { [.brief, .people, .calendar, .toolCards, .needsYou].contains(self) }
}

enum InboxDesign {
    private static var d: UserDefaults { .standard }
    /// iPhone, iPad and Mac each keep their own layout.
    static var deviceKey: String {
        #if targetEnvironment(macCatalyst)
        "mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone"
        #endif
    }
    static var layoutKey: String { "inbox.layout.\(deviceKey)" }
    static let widgetsKey = "inbox.widgets.v1"          // "needsYou,brief,-bills,…" (a minus = switched off)
    static let lookKey = "inbox.design.look"            // app | paper | night | clean
    static let densityKey = "inbox.design.density"      // roomy | standard | dense

    static let defaultWidgets: [InboxWidget: Bool] = [
        .needsYou: true, .brief: true, .people: true, .followUps: true, .arriving: true, .bills: true,
        .toRead: true, .calendar: true, .toolCards: false, .streak: true,
    ]

    /// Every widget, in your order, with whether it's on.
    static func widgets(_ raw: String) -> [(InboxWidget, Bool)] {
        var out: [(InboxWidget, Bool)] = []
        var seen = Set<InboxWidget>()
        for part in raw.split(separator: ",") {
            let off = part.hasPrefix("-")
            guard let w = InboxWidget(rawValue: String(off ? part.dropFirst() : part)), seen.insert(w).inserted else { continue }
            out.append((w, !off))
        }
        for w in InboxWidget.allCases where !seen.contains(w) { out.append((w, defaultWidgets[w] ?? true)) }
        return out
    }
    static func encode(_ list: [(InboxWidget, Bool)]) -> String {
        list.map { ($0.1 ? "" : "-") + $0.0.rawValue }.joined(separator: ",")
    }
}

// MARK: - The mail, sorted once for every layout

struct InboxPerson: Identifiable {
    let name: String
    let address: String
    var waiting: Int
    let latest: EmailMessage
    var id: String { address }
}

@MainActor
struct InboxMail {
    let threads: [EmailMessage]            // newest message of each conversation
    let needs: [EmailMessage]              // people waiting on you, pinned, VIPs
    let other: [EmailMessage]              // the rest that isn't newsletters or promos
    let toRead: [EmailMessage]             // newsletters
    let promos: [EmailMessage]
    let all: [EmailMessage]                // every message (for conversations)

    init(source: [EmailMessage], scores: [String: SenderScore], me: Set<String>) {
        all = source
        var seen = Set<String>()
        let newest = InboxView.newestFirst(source).filter { seen.insert($0.conversationKey).inserted }
        threads = newest
        var n: [EmailMessage] = [], o: [EmailMessage] = [], r: [EmailMessage] = [], p: [EmailMessage] = []
        for e in newest {
            let score = scores[e.from.lowercased()]
            if e.isPinned || score?.isVIP == true || Self.needsYou(e, me: me) { n.append(e); continue }
            switch InboxBrain.tab(e, score: score) {
            case .newsletters: r.append(e)
            case .promos: p.append(e)
            default: o.append(e)
            }
        }
        needs = n; other = o; toRead = r; promos = p
    }

    /// The same rule as "Clear my inbox": a real person, unread and recent, or mail that asks you something.
    static func needsYou(_ e: EmailMessage, me: Set<String>) -> Bool {
        guard !me.contains(e.from.lowercased()) else { return false }
        if MailNoise.needsYou(e, myAddresses: me) { return true }
        return !e.isRead && !MailNoise.isMachineSender(e) && AutoDrafts.isRealPerson(e)
            && e.receivedAt > Date().addingTimeInterval(-72 * 3600)
    }

    func conversation(_ e: EmailMessage) -> [EmailMessage] {
        guard !e.threadId.isEmpty else { return [e] }
        let c = all.filter { $0.threadId == e.threadId && $0.accountId == e.accountId }
        return c.isEmpty ? [e] : c
    }

    var unreadCount: Int { threads.filter { !$0.isRead }.count }

    /// People with mail here, people waiting on you first.
    var people: [InboxPerson] {
        var order: [String] = []
        var map: [String: InboxPerson] = [:]
        let needIds = Set(needs.map(\.id))
        for e in needs + other where AutoDrafts.isRealPerson(e) {
            let k = e.from.lowercased()
            if map[k] == nil { order.append(k); map[k] = InboxPerson(name: Self.name(e), address: k, waiting: 0, latest: e) }
            if needIds.contains(e.id) { map[k]?.waiting += 1 }
        }
        let list: [InboxPerson] = order.compactMap { map[$0] }
        return list.sorted { a, b in
            if (a.waiting > 0) != (b.waiting > 0) { return a.waiting > 0 }
            return a.latest.receivedAt > b.latest.receivedAt
        }
    }

    static func name(_ e: EmailMessage) -> String {
        let n = e.fromName.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? String(e.from.split(separator: "@").first ?? "") : n
    }
    static func firstName(_ e: EmailMessage) -> String { String(name(e).split(separator: " ").first ?? "") }
    static func initials(_ s: String) -> String {
        let parts = s.split(separator: " ").prefix(2)
        return parts.map { String($0.prefix(1)) }.joined().uppercased()
    }
    /// One line saying what it's about: the summary when there is one, otherwise the preview.
    static func gist(_ e: EmailMessage) -> String {
        if let s = e.aiSummary, !s.isEmpty { return s }
        let t = e.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? e.subject : t
    }
    static func color(_ s: String) -> Color {
        let palette: [Color] = [.indigo, .teal, .orange, .red, .purple, .green, .blue, .brown]
        return palette[abs(s.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }) % palette.count]
    }
}

// MARK: - Host

/// Shows the inbox in the layout you picked, with your widgets. The Split layout is InboxView's own list.
struct InboxLayoutHost: View {
    let layout: InboxLayout
    let mail: InboxMail
    let clearedThisWeek: Int
    let newSenders: Int
    let quickWins: Int
    var archive: (EmailMessage) -> Void
    var snooze: (EmailMessage) -> Void
    var task: (EmailMessage) -> Void
    var clearOneAtATime: () -> Void
    var customise: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(filter: #Predicate<FollowUp> { $0.resolvedAt == nil }, sort: \FollowUp.remindAt) private var followUps: [FollowUp]
    @Query(filter: #Predicate<Delivery> { !$0.isArchived }, sort: \Delivery.updatedAt, order: .reverse) private var deliveries: [Delivery]
    @Query(filter: #Predicate<Subscription> { !$0.isHidden }) private var money: [Subscription]
    @AppStorage(InboxDesign.widgetsKey) private var widgetsRaw = ""
    @AppStorage(InboxDesign.lookKey) private var look = "app"
    @AppStorage(InboxDesign.densityKey) private var density = "standard"
    @State private var opened: EmailMessage?
    @State private var pile: Pile?
    @State private var person: String?
    @State private var events: [EKEvent] = []

    struct Pile: Identifiable, Hashable { let id: String; let title: String; let ids: [String] }

    private var enabled: [InboxWidget] { InboxDesign.widgets(widgetsRaw).filter(\.1).map(\.0) }
    private var rowPad: CGFloat { density == "dense" ? 4 : density == "roomy" ? 12 : 8 }
    private var arriving: [Delivery] { deliveries.filter { $0.status != "delivered" } }
    private var bills: [Subscription] {
        let soon = Date().addingTimeInterval(21 * 86_400)
        return money.filter { $0.kind == "bill" && ($0.nextDate ?? .distantPast) > Date().addingTimeInterval(-86_400) && ($0.nextDate ?? .distantFuture) < soon }
            .sorted { ($0.nextDate ?? .distantFuture) < ($1.nextDate ?? .distantFuture) }
    }

    var body: some View {
        surfaced
            .navigationDestination(item: $opened) { e in
                let convo = mail.conversation(e)
                if convo.count > 1 { ThreadView(messages: convo) } else { EmailDetailView(email: e) }
            }
            .navigationDestination(item: $pile) { p in
                InboxPileView(title: p.title, emails: mail.all.filter { p.ids.contains($0.id) }, open: { opened = $0 },
                              archive: archive, snooze: snooze, task: task)
            }
            .navigationDestination(item: $person) { address in
                InboxPersonView(emails: mail.all.filter { $0.from.lowercased() == address }.sorted { $0.receivedAt < $1.receivedAt },
                                open: { opened = $0 }, archive: archive)
            }
            .task(id: layout) { loadEvents() }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in loadEvents() }
    }

    /// The page's color: a design's own, or the look you chose for the other layouts.
    @ViewBuilder private var surfaced: some View {
        if let d = layout.design {
            content.modifier(DesignPageBackground(design: d, page: .inbox))
        } else {
            content
                .scrollContentBackground(look == "app" ? .automatic : .hidden)
                .background(layoutBackground.ignoresSafeArea())
                .environment(\.colorScheme, look == "night" || layout == .harbour ? .dark : scheme)
        }
    }

    @Environment(\.colorScheme) private var scheme
    private var layoutBackground: Color {
        if layout == .harbour { return Color(red: 0.06, green: 0.11, blue: 0.15) }
        switch look {
        case "paper": return Color(red: 0.95, green: 0.93, blue: 0.89)
        case "night": return Color(red: 0.07, green: 0.09, blue: 0.12)
        case "clean": return scheme == .dark ? .black : .white
        default: return .clear
        }
    }

    private func loadEvents() {
        guard CalendarService.shared.hasCalendarAccess else { events = []; return }
        let start = Calendar.current.startOfDay(for: Date())
        events = CalendarService.shared.events(from: start, to: start.addingTimeInterval(86_400)).filter { !$0.isAllDay }
    }

    @ViewBuilder private var content: some View {
        switch layout {
        case .clearDay, .timeLeft, .plainWords:
            DesignedInbox(design: layout.design ?? .clearDay, mail: mail,
                          act: DesignedInbox.Do(open: { opened = $0 }, pile: { openPile($0, $1) }, archive: { archive($0) }, snooze: { snooze($0) },
                                                task: { task($0) }, clear: { clearOneAtATime() }, customise: { customise() }),
                          widgets: { AnyView(shelf(except: [])) })
        case .allMail, .split, .widgets: widgetBoard
        case .frontPage: frontPage
        case .people: peopleFirst
        case .dayLine: dayLine
        case .board: board
        case .messages: messages
        case .oneThing: oneThing
        case .writtenUp: writtenUp
        case .fastLane: fastLane
        case .harbour: harbour
        }
    }

    // MARK: Shared pieces

    private func openPile(_ title: String, _ list: [EmailMessage]) { pile = Pile(id: title, title: title, ids: list.flatMap { mail.conversation($0) }.map(\.id)) }

    @ViewBuilder private func actions(_ e: EmailMessage) -> some View {
        Button { opened = e } label: { Label("Open", systemImage: "envelope.open") }
        Button { archive(e) } label: { Label("Done", systemImage: "checkmark") }
        Button { snooze(e) } label: { Label("Later", systemImage: "clock") }
        Button { task(e) } label: { Label("Make a task", systemImage: "checklist") }
        Button { e.isPinned.toggle(); Haptics.tap() } label: { Label(e.isPinned ? "Unpin" : "Pin", systemImage: "pin") }
    }

    private func avatar(_ name: String, size: CGFloat = 34) -> some View {
        Text(InboxMail.initials(name)).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(InboxMail.color(name), in: Circle())
            .accessibilityHidden(true)
    }

    private func kicker(_ s: String, color: Color = DS.Palette.inkSoft) -> some View {
        Text(s.uppercased()).font(DS.Font.mono).tracking(1.1).foregroundStyle(color)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.elevated, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DS.Palette.ink.opacity(0.08)))
    }

    /// Your widgets that this layout doesn't already show, in your order.
    @ViewBuilder private func shelf(except: Set<InboxWidget>) -> some View {
        let list = enabled.filter { !except.contains($0) }
        if !list.isEmpty {
            VStack(spacing: 10) { ForEach(list) { w in widget(w) } }
        }
    }

    private var briefText: String {
        var parts: [String] = []
        let n = mail.needs
        if !n.isEmpty {
            let names = n.prefix(3).map { InboxMail.firstName($0) }.filter { !$0.isEmpty }
            parts.append("\(n.count) waiting on you" + (names.isEmpty ? "" : " (\(names.joined(separator: ", ")))") + ".")
        }
        if !arriving.isEmpty { parts.append("\(arriving.count) deliver\(arriving.count == 1 ? "y" : "ies") on the way.") }
        if let b = bills.first, let due = b.nextDate { parts.append("\(b.name) \(b.currency)\(String(format: "%.2f", b.amount)) due \(due.formatted(.dateTime.weekday(.abbreviated).day())).") }
        if !mail.toRead.isEmpty { parts.append("\(mail.toRead.count) to read when you have time.") }
        return parts.isEmpty ? "Nothing waiting. Clear water." : parts.joined(separator: " ")
    }

    // MARK: Widgets

    @ViewBuilder private func widget(_ w: InboxWidget) -> some View {
        switch w {
        case .needsYou:
            card {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { kicker("Needs you", color: Nautical.chartRed); Spacer(); Text("\(mail.needs.count)").font(.title2.weight(.bold)).foregroundStyle(Nautical.chartRed) }
                    if mail.needs.isEmpty { Text("No one's waiting on you.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(mail.needs.prefix(3)) { e in
                        Button { opened = e } label: {
                            HStack(spacing: 8) {
                                avatar(InboxMail.name(e), size: 24)
                                Text(InboxMail.name(e)).fontWeight(.semibold)
                                Text(e.subject).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                            }.font(.subheadline).foregroundStyle(DS.Palette.ink)
                        }.buttonStyle(.plain).contextMenu { actions(e) }
                    }
                    if mail.needs.count > 3 { Button("See all \(mail.needs.count)") { openPile("Needs you", mail.needs) }.font(.caption) }
                }
            }
        case .brief:
            card {
                VStack(alignment: .leading, spacing: 4) {
                    kicker("Captain's brief")
                    Text(briefText).font(.system(.callout, design: .serif)).foregroundStyle(DS.Palette.ink)
                }
            }
        case .people:
            card {
                VStack(alignment: .leading, spacing: 8) {
                    kicker("People waiting")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(mail.people.prefix(10)) { p in
                                Button { person = p.address } label: {
                                    VStack(spacing: 3) {
                                        avatar(p.name, size: 44).overlay(alignment: .topTrailing) {
                                            if p.waiting > 0 { Text("\(p.waiting)").font(.caption2.bold()).foregroundStyle(.white).padding(4).background(Nautical.chartRed, in: Circle()).offset(x: 4, y: -4) }
                                        }
                                        Text(p.name.split(separator: " ").first.map(String.init) ?? p.name).font(.caption2).foregroundStyle(DS.Palette.ink).lineLimit(1)
                                    }.opacity(p.waiting > 0 ? 1 : 0.55)
                                }.buttonStyle(.plain)
                            }
                            if mail.people.isEmpty { Text("No one yet.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                        }
                    }
                }
            }
        case .followUps:
            card {
                VStack(alignment: .leading, spacing: 6) {
                    kicker("Follow up")
                    if followUps.isEmpty { Text("Nothing you're waiting on.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(followUps.prefix(3)) { f in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.recipientName.isEmpty ? f.recipient : f.recipientName).font(.subheadline.weight(.semibold))
                                Text("\(f.subject) · \(f.sentAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                    if !followUps.isEmpty { NavigationLink { LazyView(FollowUpsView()) } label: { Text("Open follow-ups").font(.caption) } }
                }
            }
        case .arriving:
            card {
                VStack(alignment: .leading, spacing: 4) {
                    kicker("Arriving")
                    if arriving.isEmpty { Text("Nothing on the way.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(arriving.prefix(3)) { d in
                        HStack(spacing: 6) {
                            Image(systemName: "shippingbox").foregroundStyle(DS.Palette.warmth)
                            Text(d.title).lineLimit(1)
                            Spacer()
                            Text(d.expected.map { Calendar.current.isDateInToday($0) ? "Today" : $0.formatted(.dateTime.weekday(.abbreviated)) } ?? d.status.capitalized)
                                .foregroundStyle(DS.Palette.inkSoft)
                        }.font(.subheadline)
                    }
                    if !arriving.isEmpty { NavigationLink { LazyView(DeliveriesView()) } label: { Text("All deliveries").font(.caption) } }
                }
            }
        case .bills:
            card {
                VStack(alignment: .leading, spacing: 4) {
                    kicker("Bills")
                    if bills.isEmpty { Text("No bills due in the next three weeks.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(bills.prefix(3)) { b in
                        HStack {
                            Text(b.name).lineLimit(1)
                            Spacer()
                            Text("\(b.currency)\(String(format: "%.2f", b.amount))").fontWeight(.semibold)
                            if let due = b.nextDate { Text(due.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(DS.Palette.warmth) }
                        }.font(.subheadline)
                    }
                    if !bills.isEmpty { NavigationLink { LazyView(SubscriptionsView()) } label: { Text("Bills & money").font(.caption) } }
                }
            }
        case .toRead:
            Button { openPile("To read", mail.toRead) } label: {
                card {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            kicker("To read")
                            Text("\(mail.toRead.count) newsletter\(mail.toRead.count == 1 ? "" : "s")").font(.headline).foregroundStyle(DS.Palette.ink)
                            Text("About \(max(1, mail.toRead.reduce(0) { $0 + $1.bodyPlain.count } / 1200)) min").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(DS.Palette.inkSoft)
                    }
                }
            }.buttonStyle(.plain).disabled(mail.toRead.isEmpty)
        case .calendar:
            card {
                VStack(alignment: .leading, spacing: 4) {
                    kicker("Today's calendar")
                    let upcoming = events.filter { $0.endDate > Date() }.prefix(3)
                    if upcoming.isEmpty { Text(CalendarService.shared.hasCalendarAccess ? "Nothing else today." : "Allow Calendar access to see your day here.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(Array(upcoming), id: \.eventIdentifier) { ev in
                        HStack(spacing: 8) {
                            Text(ev.startDate.formatted(date: .omitted, time: .shortened)).font(DS.Font.mono).foregroundStyle(DS.Palette.meeting).frame(width: 64, alignment: .leading)
                            Text(ev.title ?? "Event").lineLimit(1)
                        }.font(.subheadline)
                    }
                }
            }
        case .toolCards:
            InboxToolCards(newSenders: newSenders, quickWins: quickWins, unread: mail.unreadCount, onClear: clearOneAtATime)
        case .streak:
            card {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        kicker("Cleared this week")
                        Text("\(clearedThisWeek)").font(.system(.largeTitle, design: .serif).bold())
                        Text("Inbox zero on \(Momentum.inboxZeroDays) day\(Momentum.inboxZeroDays == 1 ? "" : "s")").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    let total = clearedThisWeek + mail.threads.count
                    Gauge(value: Double(clearedThisWeek), in: 0...Double(max(1, total))) { EmptyView() }
                        .gaugeStyle(.accessoryCircularCapacity).tint(DS.Palette.calm)
                }
            }
        }
    }

    // MARK: 7 · Widget Board (also what Split falls back to here)

    private var widgetBoard: some View {
        ScrollView {
            let list = enabled
            let cols = sizeClass == .regular ? 3 : 2
            VStack(spacing: 10) {
                // Wide tiles get a row to themselves; small ones pair up.
                ForEach(rows(list, cols: cols), id: \.self) { row in
                    HStack(alignment: .top, spacing: 10) { ForEach(row) { w in widget(w).frame(maxWidth: .infinity) } }
                }
                if list.isEmpty { emptyWidgets }
                Button("Edit widgets", systemImage: "slider.horizontal.3", action: customise).font(.caption).padding(.top, 4)
            }
            .padding(14)
        }
    }

    private func rows(_ list: [InboxWidget], cols: Int) -> [[InboxWidget]] {
        var out: [[InboxWidget]] = [], cur: [InboxWidget] = []
        for w in list {
            if w.wide || sizeClass == .regular && w == .toolCards {
                if !cur.isEmpty { out.append(cur); cur = [] }
                out.append([w])
            } else {
                cur.append(w)
                if cur.count == cols { out.append(cur); cur = [] }
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    private var emptyWidgets: some View {
        ContentUnavailableView("No widgets on", systemImage: "square.grid.2x2", description: Text("Switch some on in Customise."))
    }

    // MARK: 1 · Front Page

    private var frontPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 2) {
                    Text("The Morning Post").font(.system(size: 30, weight: .bold, design: .serif))
                    Text("\(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased()) · \(mail.unreadCount) NEW · \(mail.needs.count) NEED YOU")
                        .font(DS.Font.mono).tracking(1).foregroundStyle(DS.Palette.inkSoft)
                }
                .frame(maxWidth: .infinity).padding(.bottom, 8)
                .overlay(alignment: .bottom) { VStack(spacing: 2) { Rectangle().frame(height: 1.5); Rectangle().frame(height: 0.75) }.foregroundStyle(DS.Palette.ink) }

                let lead = mail.needs.first ?? mail.threads.first(where: { !$0.isRead }) ?? mail.threads.first
                if let lead {
                    VStack(alignment: .leading, spacing: 6) {
                        kicker(mail.needs.first != nil ? "Lead story · needs your reply" : "Lead story", color: Nautical.chartRed)
                        Text(lead.subject.isEmpty ? InboxMail.name(lead) : "\(InboxMail.name(lead)): \(lead.subject)")
                            .font(.system(.title2, design: .serif).bold()).foregroundStyle(DS.Palette.ink)
                        Text(InboxMail.gist(lead)).font(.system(.callout, design: .serif)).foregroundStyle(DS.Palette.ink.opacity(0.85)).lineLimit(4)
                        HStack {
                            Button("Reply") { opened = lead }.buttonStyle(.borderedProminent)
                            Button("Make a task") { task(lead) }.buttonStyle(.bordered)
                            Button("Later") { snooze(lead) }.buttonStyle(.bordered)
                        }.font(.caption).padding(.top, 2)
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { Divider() }
                    .contextMenu { actions(lead) }
                }
                let stories = Array((mail.needs + mail.other).filter { $0.id != lead?.id }.prefix(sizeClass == .regular ? 6 : 4))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .top), count: sizeClass == .regular ? 3 : 2), spacing: 0) {
                    ForEach(stories) { e in
                        Button { opened = e } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                kicker(mail.needs.contains(where: { $0.id == e.id }) ? "People" : "Mail", color: mail.needs.contains(where: { $0.id == e.id }) ? Nautical.chartRed : DS.Palette.inkSoft)
                                Text(e.subject.isEmpty ? InboxMail.name(e) : e.subject).font(.system(.subheadline, design: .serif).weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(3)
                                Text("\(InboxMail.name(e)) · \(InboxMail.gist(e))").font(.system(.caption, design: .serif)).foregroundStyle(DS.Palette.inkSoft).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).padding(.trailing, 8)
                            .overlay(alignment: .bottom) { Divider() }
                        }.buttonStyle(.plain).contextMenu { actions(e) }
                    }
                }
                let rest = mail.threads.count - stories.count - (lead == nil ? 0 : 1)
                if rest > 0 {
                    Button { openPile("In brief", mail.toRead + mail.promos + mail.other.filter { e in !stories.contains(where: { $0.id == e.id }) && e.id != lead?.id }) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            kicker("In brief")
                            Text("\(mail.toRead.count) newsletter\(mail.toRead.count == 1 ? "" : "s"), \(mail.promos.count) offer\(mail.promos.count == 1 ? "" : "s") and \(max(0, rest - mail.toRead.count - mail.promos.count)) more. Tap to skim them.")
                                .font(.system(.footnote, design: .serif)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                    }.buttonStyle(.plain)
                }
                if mail.threads.isEmpty { clearWater }
                shelf(except: [.needsYou, .brief, .toRead]).padding(.top, 8)
            }
            .padding(.horizontal, 16).padding(.bottom, 20)
        }
    }

    private var clearWater: some View {
        ContentUnavailableView("Nothing new", systemImage: "checkmark.seal", description: Text("Your inbox is clear."))
    }

    // MARK: 2 · People First

    private var peopleFirst: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let people = Array(mail.people.prefix(sizeClass == .regular ? 12 : 8))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: sizeClass == .regular ? 6 : 4), spacing: 14) {
                    ForEach(people) { p in
                        Button { person = p.address } label: {
                            VStack(spacing: 4) {
                                avatar(p.name, size: 58).overlay(alignment: .topTrailing) {
                                    if p.waiting > 0 {
                                        Text("\(p.waiting)").font(.caption2.bold()).foregroundStyle(.white).padding(5)
                                            .background(Nautical.chartRed, in: Circle()).offset(x: 4, y: -2)
                                    }
                                }
                                Text(p.name.split(separator: " ").first.map(String.init) ?? p.name).font(.caption).foregroundStyle(DS.Palette.ink).lineLimit(1)
                            }.opacity(p.waiting > 0 ? 1 : 0.5)
                        }.buttonStyle(.plain)
                        .accessibilityLabel("\(p.name)\(p.waiting > 0 ? ", \(p.waiting) waiting" : "")")
                    }
                }
                if people.isEmpty { Text("No mail from people right now.").foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity) }
                HStack(spacing: 8) {
                    bundle("Updates", mail.other.filter { !AutoDrafts.isRealPerson($0) })
                    bundle("To read", mail.toRead)
                    bundle("Offers", mail.promos)
                }
                shelf(except: [.people, .needsYou])
            }
            .padding(16)
        }
    }

    private func bundle(_ title: String, _ list: [EmailMessage]) -> some View {
        Button { openPile(title, list) } label: {
            card {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(list.count)").font(.title3.bold()).foregroundStyle(DS.Palette.ink)
                    Text(title).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        }.buttonStyle(.plain).disabled(list.isEmpty)
    }

    // MARK: 3 · Day Line

    private enum DayItem: Identifiable {
        case mail(EmailMessage), event(EKEvent, [EmailMessage]), delivery(Delivery), now
        var id: String {
            switch self {
            case .mail(let e): "m" + e.id
            case .event(let ev, _): "e" + (ev.eventIdentifier ?? ev.title ?? "") + "\(ev.startDate.timeIntervalSince1970)"
            case .delivery(let d): "d" + d.id.uuidString
            case .now: "now"
            }
        }
        var time: Date {
            switch self {
            case .mail(let e): e.receivedAt
            case .event(let ev, _): ev.startDate
            case .delivery(let d): d.expected ?? Date()
            case .now: Date()
            }
        }
    }

    private var dayItems: (today: [DayItem], earlier: [EmailMessage]) {
        let start = Calendar.current.startOfDay(for: Date())
        let todays = (mail.needs + mail.other).filter { $0.receivedAt >= start }
        var attached = Set<String>()
        var items: [DayItem] = []
        for ev in events {
            let words = Set((ev.title ?? "").lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 3 })
            let related = (mail.needs + mail.other).filter { e in
                let first = InboxMail.firstName(e).lowercased()
                let subj = Set(e.subject.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
                return (!first.isEmpty && words.contains(first)) || !words.intersection(subj).isEmpty
            }.prefix(2)
            related.forEach { attached.insert($0.id) }
            items.append(.event(ev, Array(related)))
        }
        items += todays.filter { !attached.contains($0.id) }.map { .mail($0) }
        items += arriving.filter { $0.expected.map { Calendar.current.isDateInToday($0) } ?? ($0.status == "out") }.map { .delivery($0) }
        items.append(.now)
        let earlier = (mail.needs + mail.other + mail.toRead).filter { $0.receivedAt < start && !attached.contains($0.id) }
        return (items.sorted { $0.time < $1.time }, earlier)
    }

    private var dayLine: some View {
        let d = dayItems
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(d.today) { item in dayRow(item) }
                if !d.earlier.isEmpty {
                    Button { openPile("Before today", d.earlier) } label: {
                        Text("Before today: \(d.earlier.count) more email\(d.earlier.count == 1 ? "" : "s"). Tap to see them.")
                            .font(.footnote).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(DS.Palette.inkSoft.opacity(0.5)))
                    }.buttonStyle(.plain).padding(.top, 10)
                }
                shelf(except: [.calendar, .arriving]).padding(.top, 12)
            }
            .padding(16)
        }
    }

    @ViewBuilder private func dayRow(_ item: DayItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(item.time.formatted(date: .omitted, time: .shortened)).font(DS.Font.mono)
                .foregroundStyle({ if case .now = item { return Nautical.chartRed } else { return DS.Palette.inkSoft } }())
                .frame(width: 58, alignment: .trailing).padding(.top, 10)
            VStack(spacing: 0) {
                Circle().fill(dotColor(item)).frame(width: 10, height: 10).padding(.top, 13)
                Rectangle().fill(DS.Palette.ink.opacity(0.12)).frame(width: 2)
            }
            switch item {
            case .now:
                Rectangle().fill(Nautical.chartRed).frame(height: 2).padding(.top, 17)
            case .mail(let e):
                Button { opened = e } label: {
                    card {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(InboxMail.name(e)): \(e.subject)").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(2)
                            Text(mail.needs.contains(where: { $0.id == e.id }) ? "Needs your reply" : InboxMail.gist(e)).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                        }
                    }
                }.buttonStyle(.plain).contextMenu { actions(e) }.padding(.bottom, 8)
            case .event(let ev, let related):
                VStack(alignment: .leading, spacing: 4) {
                    Text(ev.title ?? "Event").font(.subheadline.weight(.semibold))
                    ForEach(related) { e in
                        Button { opened = e } label: {
                            Label("\(InboxMail.firstName(e)): \(e.subject)", systemImage: "envelope").font(.caption).lineLimit(1)
                        }.buttonStyle(.plain).contextMenu { actions(e) }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.meeting.opacity(0.14), in: .rect(cornerRadius: 14))
                .padding(.bottom, 8)
            case .delivery(let dlv):
                card { Label("\(dlv.title) arrives today", systemImage: "shippingbox").font(.subheadline) }.padding(.bottom, 8)
            }
        }
    }

    private func dotColor(_ item: DayItem) -> Color {
        switch item {
        case .now: Nautical.chartRed
        case .event: DS.Palette.meeting
        case .delivery: DS.Palette.warmth
        case .mail(let e): mail.needs.contains(where: { $0.id == e.id }) ? Nautical.chartRed : DS.Palette.ink.opacity(0.4)
        }
    }

    // MARK: 4 · Board

    private enum Column: String, CaseIterable { case reply = "Reply", waiting = "Waiting on", later = "Read later", done = "Done" }

    private var board: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(Column.allCases, id: \.self) { col in column(col) }
            }
            .padding(12)
        }
    }

    private func column(_ col: Column) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                kicker(col.rawValue, color: col == .reply ? Nautical.chartRed : DS.Palette.inkSoft)
                Spacer()
                Text("\(count(col))").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
            }
            ScrollView {
                VStack(spacing: 8) {
                    switch col {
                    case .reply: ForEach(mail.needs + mail.other.filter { AutoDrafts.isRealPerson($0) }) { boardCard($0) }
                    case .later: ForEach(mail.toRead + mail.other.filter { !AutoDrafts.isRealPerson($0) }) { boardCard($0) }
                    case .waiting:
                        ForEach(followUps) { f in
                            card {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.recipientName.isEmpty ? f.recipient : f.recipientName).font(.subheadline.weight(.semibold))
                                    Text(f.subject).font(.caption).lineLimit(2)
                                    Text("Sent \(f.sentAt.formatted(.relative(presentation: .named)))").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                                }
                            }
                        }
                    case .done:
                        VStack(spacing: 6) {
                            Image(systemName: "checkmark.circle").font(.title)
                            Text("Drop here to archive").font(.caption)
                            Text("\(clearedThisWeek) this week").font(.caption2)
                        }.foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: sizeClass == .regular ? 260 : 210)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DS.Palette.ink.opacity(0.05), in: .rect(cornerRadius: 14))
        .dropDestination(for: String.self) { ids, _ in
            for id in ids { if let e = mail.all.first(where: { $0.id == id }) { drop(e, on: col) } }
            return !ids.isEmpty
        }
    }

    private func count(_ col: Column) -> Int {
        switch col {
        case .reply: mail.needs.count + mail.other.filter { AutoDrafts.isRealPerson($0) }.count
        case .later: mail.toRead.count + mail.other.filter { !AutoDrafts.isRealPerson($0) }.count
        case .waiting: followUps.count
        case .done: clearedThisWeek
        }
    }

    private func boardCard(_ e: EmailMessage) -> some View {
        Button { opened = e } label: {
            card {
                VStack(alignment: .leading, spacing: 2) {
                    Text(InboxMail.name(e)).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                    Text(e.subject).font(.caption).foregroundStyle(DS.Palette.ink).lineLimit(2)
                    if let due = e.extractedDueDate { Text("DUE \(due.formatted(.dateTime.weekday(.abbreviated)).uppercased())").font(DS.Font.mono).foregroundStyle(DS.Palette.warmth) }
                }
            }
        }
        .buttonStyle(.plain)
        .draggable(e.id)
        .contextMenu { actions(e) }
    }

    private func drop(_ e: EmailMessage, on col: Column) {
        switch col {
        case .done: archive(e)
        case .later: snooze(e)
        case .reply: e.isPinned = true; Haptics.tap()
        case .waiting:
            // Waiting on someone: a follow-up reminder in three days, and it leaves the inbox.
            ctx.insert(FollowUp(accountId: e.accountId, recipient: e.from, recipientName: InboxMail.name(e), subject: e.subject,
                                sentAt: Date(), remindAt: Date().addingTimeInterval(3 * 86_400)))
            archive(e)
        }
    }

    // MARK: 5 · Messages

    private var messages: some View {
        let people = mail.people
        return List {
            if !people.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(people.filter { $0.waiting > 0 }.prefix(6)) { p in
                            Button { person = p.address } label: {
                                VStack(spacing: 3) { avatar(p.name, size: 52); Text(p.name.split(separator: " ").first.map(String.init) ?? "").font(.caption2).foregroundStyle(DS.Palette.ink) }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            ForEach(people) { p in
                let e = p.latest
                Button { person = p.address } label: {
                    HStack(alignment: .top, spacing: 10) {
                        avatar(p.name, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(p.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(e.receivedAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                            }
                            Text(InboxMail.gist(e)).font(.subheadline).foregroundStyle(e.isRead ? DS.Palette.inkSoft : DS.Palette.ink).lineLimit(2)
                            if let s = e.suggestedReply, !s.isEmpty, !e.isRead {
                                Text(s).font(.caption).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(DS.Palette.meeting.opacity(0.15), in: Capsule())
                            }
                        }
                    }.padding(.vertical, rowPad / 2)
                }
                .buttonStyle(.plain)
                .swipeActions { Button { archive(e) } label: { Label("Done", systemImage: "checkmark") }.tint(DS.Palette.calm) }
                .swipeActions(edge: .leading) { Button { snooze(e) } label: { Label("Later", systemImage: "clock") }.tint(DS.Palette.meeting) }
                .contextMenu { actions(e) }
            }
            Section {
                pileRow("Newsletters and updates", "newspaper", mail.toRead + mail.other.filter { !AutoDrafts.isRealPerson($0) })
                pileRow("Offers", "tag", mail.promos)
            }
            if !enabled.filter({ ![.people, .needsYou].contains($0) }).isEmpty {
                Section { shelf(except: [.people, .needsYou]) }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
    }

    private func pileRow(_ title: String, _ icon: String, _ list: [EmailMessage]) -> some View {
        Button { openPile(title, list) } label: {
            HStack { Label(title, systemImage: icon); Spacer(); Text("\(list.count)").foregroundStyle(DS.Palette.inkSoft); Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
        }.buttonStyle(.plain).disabled(list.isEmpty)
    }

    // MARK: 6 · Just This One

    private var oneThing: some View {
        let queue = mail.needs.isEmpty ? mail.threads.filter { !$0.isRead } : mail.needs
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let e = queue.first {
                    VStack(alignment: .leading, spacing: 10) {
                        kicker("\(InboxMail.name(e)) · \(e.receivedAt.formatted(date: .omitted, time: .shortened))\(mail.needs.isEmpty ? "" : " · needs your reply")", color: Nautical.chartRed)
                        Text(e.subject.isEmpty ? "(No subject)" : e.subject).font(.system(.title2, design: .serif).bold())
                        Text(InboxMail.gist(e)).font(.body).foregroundStyle(DS.Palette.ink.opacity(0.85)).lineLimit(6)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            bigButton("Reply", prominent: true) { opened = e }
                            bigButton("Make a task") { task(e); archive(e) }
                            bigButton("Later") { snooze(e) }
                            bigButton("Done") { archive(e) }
                        }
                    }
                    .padding(20)
                    .background(DS.Palette.elevated, in: .rect(cornerRadius: 24))
                    .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
                    .contextMenu { actions(e) }
                    if queue.count > 1 {
                        kicker("Then")
                        ForEach(queue.dropFirst().prefix(2)) { n in
                            HStack(spacing: 10) { avatar(InboxMail.name(n), size: 26); Text("\(InboxMail.name(n)) · \(n.subject)").lineLimit(1) }
                                .font(.subheadline).opacity(0.7)
                        }
                    }
                } else {
                    ContentUnavailableView("Nothing needs you", systemImage: "checkmark.seal", description: Text("Everything else can wait."))
                }
                HStack(spacing: 8) {
                    bundle("Updates", mail.other)
                    bundle("To read", mail.toRead)
                    bundle("Offers", mail.promos)
                }
                Text("Everything else waits quietly until you're done.").font(.caption).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity)
            }
            .padding(16)
        }
    }

    private func bigButton(_ title: String, prominent: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                .foregroundStyle(prominent ? DS.Palette.canvas : DS.Palette.ink)
                .background(prominent ? DS.Palette.ink : DS.Palette.ink.opacity(0.08), in: .rect(cornerRadius: 13))
        }.buttonStyle(.plain)
    }

    // MARK: 8 · Written Up

    private var writtenUp: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                kicker("\(mail.unreadCount) unread · written up from your mail")
                paragraph("Needs you", mail.needs, empty: "No one is waiting on you.")
                paragraph("Good to know", mail.other.filter { !$0.isRead }, empty: "Nothing else new.")
                VStack(alignment: .leading, spacing: 6) {
                    kicker("Good to know, found in mail")
                    Text(briefText).font(.system(.body, design: .serif))
                }
                paragraph("Skim later", mail.toRead + mail.promos, empty: "Nothing to skim.", short: true)
                shelf(except: [.brief, .needsYou, .toRead])
            }
            .padding(18)
        }
    }

    /// A paragraph of sentences, each one tappable to its email. Uses the Captain's summaries when there are any.
    private func paragraph(_ title: String, _ list: [EmailMessage], empty: String, short: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            kicker(title)
            if list.isEmpty { Text(empty).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft) }
            if short {
                Button { openPile(title, list) } label: {
                    Text(list.prefix(6).map { InboxMail.name($0) }.joined(separator: ", ") + (list.count > 6 ? " and \(list.count - 6) more." : "."))
                        .font(.system(.callout, design: .serif)).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.leading)
                }.buttonStyle(.plain).disabled(list.isEmpty)
            } else {
                ForEach(list.prefix(6)) { e in
                    Button { opened = e } label: {
                        (Text(InboxMail.name(e)).bold() + Text(": " + InboxMail.gist(e)))
                            .font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading).lineLimit(3)
                    }.buttonStyle(.plain).contextMenu { actions(e) }
                }
                if list.count > 6 { Button("And \(list.count - 6) more") { openPile(title, list) }.font(.caption) }
            }
        }
    }

    // MARK: 9 · Fast Lane

    @State private var lane = 0

    private var lanes: [(String, [EmailMessage])] {
        [("Important", mail.needs), ("Other", mail.other), ("News", mail.toRead + mail.promos)]
    }

    private var fastLane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ForEach(Array(lanes.enumerated()), id: \.offset) { i, l in
                    Button { lane = i } label: {
                        HStack(spacing: 3) {
                            Text(l.0).fontWeight(lane == i ? .semibold : .regular)
                            Text("\(l.1.count)").font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                        }
                        .padding(.bottom, 6)
                        .overlay(alignment: .bottom) { if lane == i { Rectangle().frame(height: 2) } }
                    }.buttonStyle(.plain).foregroundStyle(lane == i ? DS.Palette.ink : DS.Palette.inkSoft)
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                }
                Spacer()
            }
            .font(.subheadline).padding(.horizontal, 16).padding(.top, 6)
            Divider()
            let list = lanes[min(lane, lanes.count - 1)].1
            List {
                ForEach(list) { e in
                    Button { opened = e } label: {
                        HStack(spacing: 8) {
                            Circle().fill(e.isRead ? .clear : DS.Palette.accent).frame(width: 6, height: 6)
                            Text(InboxMail.name(e)).fontWeight(.semibold).frame(width: sizeClass == .regular ? 160 : 96, alignment: .leading).lineLimit(1)
                            (Text(e.subject) + Text(" — " + e.snippet).foregroundStyle(DS.Palette.inkSoft)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(e.receivedAt.formatted(Calendar.current.isDateInToday(e.receivedAt) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated)))
                                .font(DS.Font.mono).foregroundStyle(DS.Palette.inkSoft)
                        }
                        .font(.subheadline).padding(.vertical, rowPad / 2)
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button { archive(e) } label: { Label("Done", systemImage: "checkmark") }.tint(DS.Palette.calm) }
                    .swipeActions(edge: .leading) {
                        Button { snooze(e) } label: { Label("Later", systemImage: "clock") }.tint(DS.Palette.meeting)
                        Button { task(e) } label: { Label("Task", systemImage: "checklist") }.tint(DS.Palette.warmth)
                    }
                    .contextMenu { actions(e) }
                }
                if list.isEmpty { Text("Nothing here.").foregroundStyle(DS.Palette.inkSoft) }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 30)
            if sizeClass == .regular, let top = list.first {
                // Shortcuts act on the top email.
                HStack(spacing: 16) {
                    keyHint("E", "Done") { archive(top) }
                    keyHint("R", "Reply") { opened = top }
                    keyHint("H", "Later") { snooze(top) }
                    keyHint("T", "Task") { task(top) }
                }
                .font(.caption).padding(10).frame(maxWidth: .infinity)
                .background(.black.opacity(0.85), in: .rect(cornerRadius: 12)).foregroundStyle(.white)
                .padding(12)
            }
        }
    }

    private func keyHint(_ key: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(key).font(.system(.caption2, design: .monospaced).bold()).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.white.opacity(0.2), in: .rect(cornerRadius: 4))
                Text(title)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character(key.lowercased())), modifiers: [])
    }

    // MARK: 10 · The Harbour

    private var harbour: some View {
        let foam = Color(red: 0.91, green: 0.89, blue: 0.83)
        let mist = Color(red: 0.56, green: 0.63, blue: 0.70)
        return ScrollView {
            VStack(spacing: 10) {
                water("In port · needs you", count: mail.needs.count, mist: mist) {
                    if mail.needs.isEmpty { Text("No ships in port.").font(.subheadline).foregroundStyle(mist) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(mail.needs) { e in
                                Button { opened = e } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(InboxMail.name(e)).font(.caption.weight(.bold))
                                        Text(e.subject).font(.caption).lineLimit(2)
                                    }
                                    .foregroundStyle(Color(red: 0.09, green: 0.13, blue: 0.17))
                                    .padding(9).frame(width: 128, alignment: .leading)
                                    .background(e.isPinned ? Color(red: 0.91, green: 0.79, blue: 0.76) : foam,
                                                in: UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 20, bottomTrailingRadius: 20, topTrailingRadius: 10))
                                }.buttonStyle(.plain).contextMenu { actions(e) }
                            }
                        }
                    }
                }
                water("At anchor · waiting on others", count: followUps.count, mist: mist) {
                    chips(followUps.prefix(6).map { "⚓ \($0.recipientName.isEmpty ? $0.recipient : $0.recipientName) · \($0.subject)" }, empty: "Nothing at anchor.", mist: mist)
                }
                water("On the horizon · arriving", count: arriving.count + bills.count + events.count, mist: mist) {
                    chips(arriving.prefix(4).map { "📦 \($0.title)" } + bills.prefix(3).map { "💳 \($0.name)" }
                          + events.filter { $0.endDate > Date() }.prefix(3).map { "📅 \($0.title ?? "")" }, empty: "A clear horizon.", mist: mist)
                }
                water("Messages in bottles · to read", count: mail.toRead.count, mist: mist) {
                    Button { openPile("To read", mail.toRead) } label: {
                        chips(mail.toRead.prefix(6).map { InboxMail.name($0) }, empty: "No bottles washed up.", mist: mist)
                    }.buttonStyle(.plain)
                }
                water("Other traffic", count: mail.other.count + mail.promos.count, mist: mist) {
                    Button { openPile("Other traffic", mail.other + mail.promos) } label: {
                        chips(mail.other.prefix(5).map { InboxMail.name($0) }, empty: "Quiet waters.", mist: mist)
                    }.buttonStyle(.plain)
                }
                Text("\(clearedThisWeek) SHIPS SAILED THIS WEEK").font(DS.Font.mono).tracking(1.4).foregroundStyle(mist).padding(.top, 6)
                shelf(except: [.needsYou, .followUps, .arriving, .bills, .calendar, .toRead, .streak])
            }
            .padding(14)
        }
        .foregroundStyle(foam)
    }

    private func water<C: View>(_ title: String, count: Int, mist: Color, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(title.uppercased()).font(DS.Font.mono).tracking(1.3); Spacer(); Text("\(count)").font(DS.Font.mono) }.foregroundStyle(mist)
            c()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.16, blue: 0.23), Color(red: 0.11, green: 0.20, blue: 0.28)], startPoint: .top, endPoint: .bottom),
                    in: .rect(cornerRadius: 18))
    }

    private func chips(_ items: [String], empty: String, mist: Color) -> some View {
        Group {
            if items.isEmpty { Text(empty).font(.subheadline).foregroundStyle(mist) }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { ForEach(items, id: \.self) { chip($0, mist: mist) } }
                    VStack(alignment: .leading, spacing: 6) { ForEach(items, id: \.self) { chip($0, mist: mist) } }
                }
            }
        }
    }

    private func chip(_ s: String, mist: Color) -> some View {
        Text(s).font(.caption).lineLimit(1).padding(.horizontal, 9).padding(.vertical, 5)
            .overlay(Capsule().strokeBorder(mist.opacity(0.5)))
    }
}

// MARK: - A pile of mail (tap a count)

struct InboxPileView: View {
    let title: String
    let emails: [EmailMessage]
    var open: (EmailMessage) -> Void
    var archive: (EmailMessage) -> Void
    var snooze: (EmailMessage) -> Void
    var task: (EmailMessage) -> Void

    var body: some View {
        let live = InboxView.newestFirst(emails.filter { !$0.isArchived })
        List {
            ForEach(live) { e in
                Button { open(e) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(InboxMail.name(e)).font(.subheadline.weight(e.isRead ? .regular : .semibold))
                            Spacer()
                            Text(e.receivedAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Text(e.subject).font(.subheadline).lineLimit(1)
                        Text(InboxMail.gist(e)).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                    }
                }
                .buttonStyle(.plain)
                .swipeActions { Button { archive(e) } label: { Label("Done", systemImage: "checkmark") }.tint(DS.Palette.calm) }
                .swipeActions(edge: .leading) {
                    Button { snooze(e) } label: { Label("Later", systemImage: "clock") }.tint(DS.Palette.meeting)
                    Button { task(e) } label: { Label("Task", systemImage: "checklist") }.tint(DS.Palette.warmth)
                }
            }
            if live.isEmpty { Text("All clear.").foregroundStyle(DS.Palette.inkSoft) }
        }
        .navigationTitle(title)
        .toolbar {
            if !live.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Archive All") { live.forEach(archive) }
                }
            }
        }
    }
}

// MARK: - One person, as a conversation

struct InboxPersonView: View {
    let emails: [EmailMessage]
    var open: (EmailMessage) -> Void
    var archive: (EmailMessage) -> Void
    @Query private var accounts: [MailAccount]

    var body: some View {
        let mine = Set(accounts.map { $0.address.lowercased() })
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(emails) { e in
                    let fromMe = mine.contains(e.from.lowercased())
                    Button { open(e) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            if !e.subject.isEmpty { Text(e.subject).font(.caption.weight(.semibold)).opacity(0.8) }
                            Text(InboxMail.gist(e)).font(.subheadline).multilineTextAlignment(.leading).lineLimit(8)
                            Text(e.receivedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).opacity(0.6)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .foregroundStyle(fromMe ? .white : DS.Palette.ink)
                        .background(fromMe ? DS.Palette.meeting : DS.Palette.ink.opacity(0.08), in: .rect(cornerRadius: 16))
                        .frame(maxWidth: 320, alignment: fromMe ? .trailing : .leading)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: fromMe ? .trailing : .leading)
                    .contextMenu { Button("Done", systemImage: "checkmark") { archive(e) } }
                }
            }
            .padding(14)
        }
        .defaultScrollAnchor(.bottom)
        .navigationTitle(emails.last.map(InboxMail.name) ?? "Conversation")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Customise

/// Inbox → ⋯ → Customise this inbox (and Settings → Customize Keel → Inbox layout).
struct InboxDesignSettings: View {
    var showMailLinks = false                       // on the Inbox's own settings (its gear): mail settings too
    @AppStorage(InboxDesign.layoutKey) private var layoutRaw = InboxLayout.standard.rawValue
    @AppStorage(InboxDesign.widgetsKey) private var widgetsRaw = ""
    @AppStorage(InboxDesign.lookKey) private var look = "app"
    @AppStorage(InboxDesign.densityKey) private var density = "standard"
    @AppStorage("inbox.toolCards") private var showToolCards = true
    @AppStorage("inbox.header.show") private var showHeader = true
    @AppStorage(ChartCourseHeader.courseKey) private var courseLine = true
    @State private var list: [(InboxWidget, Bool)] = []

    var body: some View {
        List {
            KeelDesignSection()
            if let d = InboxLayout(rawValue: layoutRaw)?.design { EditPageRow(page: .inbox, design: d) }
            Section {
                ForEach(InboxLayout.allCases) { l in
                    Button { layoutRaw = l.rawValue; Haptics.tap() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: l.icon).font(.title3).frame(width: 30).foregroundStyle(DS.Palette.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(l.title).foregroundStyle(DS.Palette.ink)
                                Text(l.detail).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                            }
                            Spacer()
                            if layoutRaw == l.rawValue { Image(systemName: "checkmark").foregroundStyle(DS.Palette.accent).fontWeight(.semibold) }
                        }
                    }
                }
            } header: { Text("Layout") } footer: { Text("This \(InboxDesign.deviceKey == "phone" ? "iPhone" : InboxDesign.deviceKey == "pad" ? "iPad" : "Mac") keeps its own layout.") }

            Section {
                ForEach(list.map { $0.0 }) { w in
                    Toggle(isOn: Binding(get: { list.first(where: { $0.0 == w })?.1 ?? false },
                                         set: { on in if let i = list.firstIndex(where: { $0.0 == w }) { list[i].1 = on; save() } })) {
                        Label(w.title, systemImage: w.icon)
                    }
                }
                .onMove { from, to in list.move(fromOffsets: from, toOffset: to); save() }
            } header: { Text("Widgets · tap Edit to reorder") } footer: {
                Text("Every layout uses these. The Split Inbox shows Tool cards (below); the other layouts show the rest.")
            }

            Section {
                Toggle("Header (date, title, what needs you)", isOn: $showHeader)
                if showHeader { Toggle("Course line under the title", isOn: $courseLine) }
                Toggle("Tool cards under Needs you", isOn: $showToolCards)
            } header: { Text("Split Inbox") } footer: { Text("The course line is the Chart Table's red route through the day. It shows on the other pages' headers too.") }

            Section("Look") {
                Picker("Look", selection: $look) {
                    Text("App look").tag("app"); Text("Paper").tag("paper"); Text("Night").tag("night"); Text("Clean").tag("clean")
                }.pickerStyle(.segmented)
                Picker("Rows", selection: $density) {
                    Text("Roomy").tag("roomy"); Text("Standard").tag("standard"); Text("Dense").tag("dense")
                }.pickerStyle(.segmented)
            }

            if showMailLinks {
                Section("Mail") {
                    NavigationLink { LazyView(MailSettings()) } label: { Label("Accounts, sync, signatures and sending", systemImage: "envelope") }
                    NavigationLink { LazyView(InboxTabsSettings()) } label: { Label("Inbox tabs", systemImage: "rectangle.split.3x1") }
                }
            }

            Section {
                Button("Reset to the original inbox", role: .destructive) {
                    layoutRaw = InboxLayout.split.rawValue; widgetsRaw = ""; look = "app"; density = "standard"
                    list = InboxDesign.widgets("")
                }
            }
        }
        .toolbar { ToolbarItem(placement: .primaryAction) { EditButton() } }      // Edit shows the handles to reorder widgets
        .navigationTitle(PageSettingsKind.inbox.title)
        .onAppear { list = InboxDesign.widgets(widgetsRaw) }
    }

    private func save() { widgetsRaw = InboxDesign.encode(list) }
}
