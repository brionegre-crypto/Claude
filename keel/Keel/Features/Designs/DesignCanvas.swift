import SwiftUI
import PhotosUI

// A page made of blocks. Hold its title (or tap Edit page) to move, resize, restyle, add and remove them. Any block can
// go on any of the three designs, and it takes on that design's colors and type. Any card or tool in Keel can go between them.

enum DesignBlock: String, CaseIterable, Identifiable {
    // Today
    case now, timeline, anytime, countdown, fits, after, sentence, rest, care, doneToday, cards
    // Tasks
    case quick, sitDown, earlier, haveTime, three, whenTime, upcoming, waiting, someday, finished
    // Inbox
    case needs, piles, clearTime, letters, goodToKnow, widgets
    var id: String { rawValue }

    var page: DesignPage {
        switch self {
        case .now, .timeline, .anytime, .countdown, .fits, .after, .sentence, .rest, .care, .doneToday, .cards: .today
        case .quick, .sitDown, .earlier, .haveTime, .three, .whenTime, .upcoming, .waiting, .someday, .finished: .tasks
        case .needs, .piles, .clearTime, .letters, .goodToKnow, .widgets: .inbox
        }
    }
    var title: String {
        switch self {
        case .now: "Now"; case .timeline: "Your day"; case .anytime: "Any time today"; case .countdown: "Time until the next thing"
        case .fits: "Fits before then"; case .after: "After that"; case .sentence: "What to do, in a sentence"; case .rest: "Rest of today"
        case .care: "Look after yourself"; case .doneToday: "Done today"; case .cards: "Your Today cards"
        case .quick: "Quick, 10 min or less"; case .sitDown: "Needs a proper sit-down"; case .earlier: "From earlier"
        case .haveTime: "I have some time"; case .three: "Three that matter"; case .whenTime: "When you have time"
        case .upcoming: "Coming up"; case .waiting: "Waiting on someone"; case .someday: "Someday"; case .finished: "Finished today"
        case .needs: "People who need you"; case .piles: "The rest, in piles"; case .clearTime: "Time to clear it"
        case .letters: "Who needs you, in a sentence"; case .goodToKnow: "Good to know"; case .widgets: "Your inbox widgets"
        }
    }
    var icon: String {
        switch self {
        case .now: "play.circle"; case .timeline: "calendar.day.timeline.left"; case .anytime: "tray"; case .countdown: "hourglass"
        case .fits: "chart.bar.xaxis"; case .after: "arrow.turn.down.right"; case .sentence: "text.quote"; case .rest: "list.bullet"
        case .care: "heart"; case .doneToday, .finished: "checkmark.circle"; case .cards: "rectangle.stack"
        case .quick: "hare"; case .sitDown: "chair"; case .earlier: "clock.arrow.circlepath"; case .haveTime: "timer"
        case .three: "3.circle"; case .whenTime: "leaf"; case .upcoming: "calendar"; case .waiting: "person.badge.clock"; case .someday: "moon.zzz"
        case .needs: "person.wave.2"; case .piles: "square.stack.3d.up"; case .clearTime: "hourglass"; case .letters: "text.bubble"
        case .goodToKnow: "info.circle"; case .widgets: "square.grid.2x2"
        }
    }
    /// The page's main thing: it goes first on a wide screen, and says what it is without a heading.
    var main: Bool { [.now, .timeline, .countdown, .sentence, .needs, .clearTime, .letters, .haveTime, .three, .quick, .sitDown].contains(self) }
    var plainStart: Bool { [.now, .timeline, .countdown, .sentence, .clearTime, .letters, .haveTime, .cards].contains(self) }
    /// Whose rows are tasks (so tap, hold and "how many" apply).
    var hasTasks: Bool {
        page == .tasks || [.now, .timeline, .anytime, .fits, .after, .rest, .sentence].contains(self)
    }

    static func defaults(_ d: KeelDesign, _ p: DesignPage) -> [BlockPrefs] {
        let list: [DesignBlock]
        switch (p, d) {
        case (.today, .clearDay): list = [.now, .timeline, .anytime, .care, .doneToday, .cards]
        case (.today, .timeLeft): list = [.countdown, .fits, .after, .care, .cards]
        case (.today, .plainWords): list = [.sentence, .rest, .care, .cards]
        case (.tasks, .clearDay): list = [.quick, .sitDown, .earlier, .upcoming, .waiting, .finished]
        case (.tasks, .timeLeft): list = [.haveTime, .earlier, .upcoming, .waiting]
        case (.tasks, .plainWords): list = [.three, .earlier, .whenTime, .upcoming, .waiting]
        case (.inbox, .clearDay): list = [.needs, .piles]
        case (.inbox, .timeLeft): list = [.clearTime, .piles]
        case (.inbox, .plainWords): list = [.letters, .goodToKnow]
        }
        return list.map { BlockPrefs($0.rawValue) }
    }
}

/// One thing on a page: a block made for it, or any card in Keel ("card:needsYou", "tool:breathe").
struct CanvasBlock: Identifiable {
    let id: String
    let block: DesignBlock?

    @MainActor init?(_ id: String, on page: DesignPage) {
        self.id = id
        block = DesignBlock(rawValue: id)
        guard block?.page == page || (block == nil && PageCard(id).exists) else { return nil }
    }
    @MainActor var title: String { block?.title ?? PageCard(id).title }
    @MainActor var icon: String { block?.icon ?? PageCard(id).icon }
    var main: Bool { block?.main == true }
    var plainStart: Bool { block?.plainStart ?? true }          // cards bring their own heading
    var hasTasks: Bool { block?.hasTasks == true }
}

// MARK: - Editing

/// Which page is being edited, and every step so far (for Undo). Menus and settings start it from anywhere.
@MainActor @Observable final class DesignEditor {
    static let shared = DesignEditor()
    var page: DesignPage?
    var history: [String] = []
    func begin(_ p: DesignPage) { history = []; withAnimation(DS.spring) { page = p }; Haptics.milestone() }
    func end() { withAnimation(DS.spring) { page = nil }; history = []; Haptics.success() }
}

private struct DesignLookKey: EnvironmentKey { static let defaultValue = DesignLook(.clearDay, dark: false) }
extension EnvironmentValues {
    var designLook: DesignLook {
        get { self[DesignLookKey.self] }
        set { self[DesignLookKey.self] = newValue }
    }
}

struct DesignCanvas<Content: View>: View {
    let page: DesignPage
    let design: KeelDesign
    let heading: String
    let summary: String
    /// Cards that go first until you place things yourself, and what "Your Today cards" splits into.
    let lead: [String]
    let splitInto: [String]
    let isEmpty: (DesignBlock) -> Bool
    let content: (DesignBlock) -> Content

    @AppStorage private var raw: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editor = DesignEditor.shared
    @State private var adding = false
    @State private var styling = false
    @State private var changing: CanvasBlock?
    @State private var insertAt: Int?

    init(page: DesignPage, design: KeelDesign, heading: String, summary: String, lead: [String] = [], splitInto: [String] = [], isEmpty: @escaping (DesignBlock) -> Bool,
         @ViewBuilder content: @escaping (DesignBlock) -> Content) {
        self.page = page
        self.design = design
        self.heading = heading
        self.summary = summary
        self.lead = lead
        self.splitInto = splitInto
        self.isEmpty = isEmpty
        self.content = content
        _raw = AppStorage(wrappedValue: "", page.prefsKey(design))
    }

    private var editing: Bool { editor.page == page }

    var body: some View {
        let prefs = PagePrefs.decode(raw)
        let look = pageLook(prefs)
        VStack(alignment: .leading, spacing: gap(prefs)) {
            header(prefs, look)
            if editing { editBar(look) }
            blocks(prefs, look)
            if !editing, page == .today {
                Button { insertAt = nil; adding = true } label: {
                    Label("Add to Today", systemImage: "plus").font(look.font(.body, .semibold)).foregroundStyle(look.ink)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(look.soft.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.add")
            }
            if !editing {
                Button { editor.begin(page) } label: { Label("Edit page", systemImage: "slider.horizontal.3") }
                    .font(look.font(.footnote, .medium)).foregroundStyle(look.soft)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.plain)
            }
        }
        .environment(\.designLook, look)
        .animation(look.still ? nil : DS.spring, value: raw)
        .sheet(isPresented: $adding) { gallery(prefs) }
        .sheet(isPresented: $styling) { PageStyleSheet(page: page, design: design, raw: $raw, change: change) }
        .sheet(item: $changing) { b in
            BlockStyleSheet(block: b, prefs: block(b.id)) { new in replace(b.id, with: new) }
        }
        .onDisappear { if editing { editor.end() } }
    }

    private func pageLook(_ p: PagePrefs) -> DesignLook {
        var l = DesignLook(design, dark: scheme == .dark).with(p)       // the page's background already settled light or dark
        if reduceMotion { l.still = true }
        return l
    }
    private func gap(_ p: PagePrefs) -> CGFloat { switch p.spacing ?? 1 { case 0: 10; case 2: 28; default: 18 } }

    // MARK: Header

    @ViewBuilder private func header(_ p: PagePrefs, _ look: DesignLook) -> some View {
        let name = (p.heading ?? "").trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 2) {
            if p.hideDate != true {
                Text(name.isEmpty ? heading : name).font(look.font(design == .clearDay ? .largeTitle : .headline, .bold)).foregroundStyle(look.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            if p.hideSummary != true, !summary.isEmpty { Text(summary).font(look.font(.subheadline)).foregroundStyle(look.soft) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.45) { if !editing { editor.begin(page) } }
        .accessibilityAction(named: "Edit page") { editor.begin(page) }
    }

    private func editBar(_ look: DesignLook) -> some View {
        HStack(spacing: 8) {
            Button { undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(editor.history.isEmpty)
            Button { insertAt = 0; adding = true } label: { Label("Add", systemImage: "plus") }
            Button { styling = true } label: { Label("Page", systemImage: "paintpalette") }
            Spacer(minLength: 0)
            Button { editor.end() } label: { Text("Done").fontWeight(.semibold) }.buttonStyle(.borderedProminent)
        }
        .buttonStyle(.bordered)
        .font(.footnote)
        .lineLimit(1)
        .tint(look.design == .timeLeft ? DS.Palette.accent : look.accent)
    }

    // MARK: Blocks

    private func current(_ p: PagePrefs) -> [BlockPrefs] {
        let list = p.blocks ?? DesignBlock.defaults(design, page)
        guard p.placed != true else { return list }
        return lead.filter { id in !list.contains { $0.kind == id } }.map { BlockPrefs($0) } + list
    }
    private func gallery(_ p: PagePrefs) -> some View {
        let own = DesignBlock.allCases.filter { $0.page == page }.map { CardGallery.Item(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        let used = Set(current(p).map(\.kind))
        guard page == .today else { return CardGallery(groups: [CardGallery.Group("\(page.title) blocks", items: own)] + PageCard.groups, used: used) { add($0) } }
        return CardGallery(groups: PageCard.popularFirst(own), used: used) { ids in
            let old = raw, wasEditing = editing
            add(ids)
            guard !wasEditing, raw != old else { return }
            editor.history = []
            UndoCenter.shared.offer(ids.count == 1 ? "Added to Today" : "Added \(ids.count) to Today", undo: { raw = old })
        }
    }

    private func shown(_ p: PagePrefs) -> [BlockPrefs] {
        let now = Date()
        return current(p).filter { b in
            guard let k = CanvasBlock(b.kind, on: page) else { return false }
            if editing { return true }
            guard b.shows(at: now) else { return false }
            guard let own = k.block else { return true }
            return !(isEmpty(own) && b.hideEmpty != false)
        }
    }

    @ViewBuilder private func blocks(_ p: PagePrefs, _ look: DesignLook) -> some View {
        let list = shown(p)
        let two = p.columns == 2 || (p.columns ?? 0 == 0 && sizeClass == .regular)
        let left = list.filter { onLeft($0) }
        let right = list.filter { !onLeft($0) }
        if two && !editing && !left.isEmpty && !right.isEmpty {
            HStack(alignment: .top, spacing: 22) {
                column(left, p, look)
                column(right, p, look)
            }
        } else {
            column(list, p, look)
        }
    }

    private func onLeft(_ b: BlockPrefs) -> Bool {
        if let side = b.side { return side == "left" }
        return DesignBlock(rawValue: b.kind)?.main == true
    }

    private func column(_ list: [BlockPrefs], _ p: PagePrefs, _ look: DesignLook) -> some View {
        VStack(alignment: .leading, spacing: gap(p)) {
            ForEach(PagePrefs.rows(list), id: \.first?.kind) { row in
                if !editing, row.count == 1, let b = row.first, b == BlockPrefs(b.kind), DesignBlock(rawValue: b.kind) == nil {
                    PageCardView(card: PageCard(b.kind)).contextMenu { cardMenu(b.kind) }          // straight on the page: a card with nothing to say takes no room
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(row) { b in
                            if let k = CanvasBlock(b.kind, on: page) { framed(k, b, look) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func inside(_ k: CanvasBlock) -> some View {
        if let own = k.block { content(own) } else { PageCardView(card: PageCard(k.id)) }
    }

    @ViewBuilder private func framed(_ k: CanvasBlock, _ b: BlockPrefs, _ look: DesignLook) -> some View {
        if editing {
            VStack(alignment: .leading, spacing: 8) {
                tools(k, b, look)
                if k.block == .cards, !splitInto.isEmpty {
                    Button("Split into separate cards", systemImage: "square.split.1x2") { splitCards() }
                        .font(.footnote.weight(.semibold)).buttonStyle(.bordered).tint(DS.Palette.accent)
                }
                BlockFrame(block: k, prefs: b, base: look, preview: true) { inside(k) }
                    .allowsHitTesting(false)
                    .frame(maxHeight: 220, alignment: .top)
                    .clipped()
            }
            .padding(10)
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(look.soft.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
            .contentShape(Rectangle())
            .draggable("block:" + b.kind) { Label(k.title, systemImage: k.icon).padding(12).background(.regularMaterial, in: Capsule()) }
            .dropDestination(for: String.self) { ids, _ in drop(ids, before: b.kind) }
        } else {
            BlockFrame(block: k, prefs: b, base: look, preview: false, menu: { AnyView(cardMenu(b.kind)) }) { inside(k) }
        }
    }

    /// Holding a block's heading, or anywhere on a card.
    @ViewBuilder private func cardMenu(_ kind: String) -> some View {
        if let k = CanvasBlock(kind, on: page) {
            CardMenu(title: k.title, up: step(kind, -1), down: step(kind, 1), hide: { quick("Card hidden") { l in l.removeAll { $0.kind == kind } } },
                     look: { changing = k }, edit: { editor.begin(page) })
        }
    }
    private func step(_ kind: String, _ by: Int) -> (() -> Void)? {
        let p = PagePrefs.decode(raw), all = current(p).map(\.kind)
        var list = shown(p)
        let left = list.filter { onLeft($0) }
        let two = p.columns == 2 || (p.columns ?? 0 == 0 && sizeClass == .regular)
        if two, !left.isEmpty, left.count < list.count {
            let mine = left.contains { $0.kind == kind }
            list = list.filter { onLeft($0) == mine }
        }
        guard let order = HoldOrder.moved(all, kind, by: by, among: list.map(\.kind)) else { return nil }
        return { quick("Card moved") { l in l.sort { (order.firstIndex(of: $0.kind) ?? 0) < (order.firstIndex(of: $1.kind) ?? 0) } } }
    }
    private func quick(_ said: String, _ edit: (inout [BlockPrefs]) -> Void) {
        let old = raw
        editBlocks(edit)
        Haptics.tap()
        UndoCenter.shared.offer(said, undo: { raw = old })
    }

    private func tools(_ k: CanvasBlock, _ b: BlockPrefs, _ look: DesignLook) -> some View {
        HStack(spacing: 2) {
            Image(systemName: "line.3.horizontal").foregroundStyle(look.soft).accessibilityHidden(true)
            Text(k.title).font(.footnote.weight(.semibold)).foregroundStyle(look.ink).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            tool("arrow.up", "Move up") { move(b.kind, -1) }
            tool("arrow.down", "Move down") { move(b.kind, 1) }
            tool(b.half == true ? "rectangle" : "rectangle.split.2x1", b.half == true ? "Full width" : "Half width") {
                var n = b; n.half = b.half == true ? nil : true; replace(b.kind, with: n)
            }
            tool("plus", "Add a card under \(k.title)") { insertAt = (current(PagePrefs.decode(raw)).firstIndex(where: { $0.kind == b.kind }) ?? 0) + 1; adding = true }
            tool("slider.horizontal.3", "Change \(k.title)") { changing = k }
            tool("xmark", "Remove \(k.title)") { remove(b.kind) }
        }
    }

    private func tool(_ icon: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button { act(); Haptics.tap() } label: { Image(systemName: icon).font(.footnote.weight(.semibold)).frame(width: 30, height: 38).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(DS.Palette.accent).accessibilityLabel(label)
    }

    // MARK: Changes (each one can be undone, back to where you started)

    private func change(_ edit: (inout PagePrefs) -> Void) {
        var p = PagePrefs.decode(raw)
        edit(&p)
        let new = p == PagePrefs() ? "" : p.encoded
        guard new != raw else { return }
        editor.history.append(raw)
        raw = new
    }
    private func undo() { if let last = editor.history.popLast() { raw = last; Haptics.tap() } }
    private func editBlocks(_ edit: (inout [BlockPrefs]) -> Void) {
        change { p in
            var list = current(p)
            edit(&list)
            p.blocks = list
            p.placed = true
        }
    }
    private func block(_ kind: String) -> BlockPrefs {
        let list = current(PagePrefs.decode(raw))
        return list.first(where: { $0.kind == kind }) ?? BlockPrefs(kind)
    }
    private func replace(_ kind: String, with new: BlockPrefs) {
        editBlocks { list in
            if let i = list.firstIndex(where: { $0.kind == kind }) { list[i] = new }
        }
    }
    private func remove(_ kind: String) { editBlocks { list in list.removeAll { $0.kind == kind } } }
    private func add(_ ids: [String]) {
        editBlocks { list in list.insert(contentsOf: ids.map { BlockPrefs($0) }, at: min(insertAt ?? list.count, list.count)) }
    }
    private func splitCards() {
        editBlocks { list in
            guard let i = list.firstIndex(where: { $0.kind == DesignBlock.cards.rawValue }) else { return }
            let had = Set(list.map(\.kind))
            list.replaceSubrange(i...i, with: splitInto.filter { !had.contains($0) }.map { BlockPrefs($0) })
        }
    }
    private func move(_ kind: String, _ by: Int) {
        editBlocks { list in
            guard let i = list.firstIndex(where: { $0.kind == kind }), list.indices.contains(i + by) else { return }
            list.swapAt(i, i + by)
        }
    }
    private func drop(_ ids: [String], before kind: String) -> Bool {
        guard let id = ids.first, id.hasPrefix("block:") else { return false }
        let moving = String(id.dropFirst(6))
        guard moving != kind else { return false }
        editBlocks { list in
            guard let from = list.firstIndex(where: { $0.kind == moving }), let to = list.firstIndex(where: { $0.kind == kind }) else { return }
            let b = list.remove(at: from)
            list.insert(b, at: min(to, list.count))
        }
        return true
    }
}

/// A block's heading, surface, color, text size and lock around its content.
struct BlockFrame<Content: View>: View {
    let block: CanvasBlock
    let prefs: BlockPrefs
    let base: DesignLook
    let preview: Bool
    var menu: (() -> AnyView)?
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var type
    @State private var unlocked = false

    private var name: String? {
        if prefs.hideTitle == true { return nil }
        if let t = prefs.title?.trimmingCharacters(in: .whitespaces), !t.isEmpty { return t }
        return block.plainStart ? nil : block.title
    }

    var body: some View {
        let look = base.with(prefs)
        VStack(alignment: .leading, spacing: 10) {
            if let name {
                HStack(spacing: 6) {
                    if prefs.hideIcon != true && base.design != .plainWords { Image(systemName: block.icon).accessibilityHidden(true) }
                    Text(name)
                }
                .font(look.font(.subheadline, .semibold)).foregroundStyle(look.soft)
                .accessibilityAddTraits(.isHeader)
                .modifier(HeadingHold(menu: menu))
            }
            if prefs.lock == true && !unlocked { lockRow(look) } else { content() }
        }
        .environment(\.designLook, look)
        .environment(\.blockMenu, menu)
        .environment(\.dynamicTypeSize, sized)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(BlockSurface(style: prefs.style ?? "plain", corner: CGFloat(prefs.corner ?? 20), look: look))
        .onDisappear { unlocked = false }
    }

    private var sized: DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let i = all.firstIndex(of: type) else { return type }
        return all[min(all.count - 1, max(0, i + (prefs.text ?? 0) * 2))]
    }

    private func lockRow(_ look: DesignLook) -> some View {
        Button {
            Task { if await AppLock.authenticate("Show \(block.title)") { withAnimation(DS.spring) { unlocked = true } } }
        } label: {
            Label("Locked. Tap to show.", systemImage: "lock.fill").font(look.font(.subheadline)).foregroundStyle(look.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(look.card, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(preview)
    }
}

struct HeadingHold: ViewModifier {
    let menu: (() -> AnyView)?
    func body(content: Content) -> some View {
        if let menu { content.frame(minHeight: 28).contentShape(Rectangle()).contextMenu { menu() } } else { content }
    }
}

private struct BlockSurface: ViewModifier {
    let style: String
    let corner: CGFloat
    let look: DesignLook
    func body(content: Content) -> some View {
        switch style {
        case "card": content.padding(14).background(look.card, in: .rect(cornerRadius: corner))
                .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(look.line.opacity(0.7), lineWidth: 0.8))
        case "filled": content.padding(14).background(look.pale, in: .rect(cornerRadius: corner))
        case "glass": content.padding(14).background(.ultraThinMaterial, in: .rect(cornerRadius: corner))
        default: content
        }
    }
}

// MARK: - Sheets

private struct SwatchRow: View {
    @Binding var choice: String?
    let none: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button { choice = nil } label: {
                    Text(none).font(.caption.weight(.semibold)).padding(.horizontal, 12).frame(height: 36)
                        .overlay(Capsule().strokeBorder(choice == nil ? DS.Palette.accent : Color.secondary.opacity(0.4), lineWidth: choice == nil ? 2 : 1))
                }
                ForEach(DesignColor.allCases) { c in
                    Button { choice = c.rawValue } label: {
                        Circle().fill(c.solid).frame(width: 34, height: 34)
                            .overlay { if choice == c.rawValue { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black) } }
                    }
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(choice == c.rawValue ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }
}

/// Everything about one block.
private struct BlockStyleSheet: View {
    let block: CanvasBlock
    @State var prefs: BlockPrefs
    let save: (BlockPrefs) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                look
                shows
                if block.hasTasks { taps }
            }
            .navigationTitle(block.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(prefs); dismiss() } }
            }
        }
    }

    private var look: some View {
        Section("How it looks") {
            TextField("Title (\(block.title))", text: Binding(get: { prefs.title ?? "" }, set: { prefs.title = $0.isEmpty ? nil : $0 }))
            Toggle("Show the title", isOn: flag(\.hideTitle, inverted: true))
            Toggle("Show icons", isOn: flag(\.hideIcon, inverted: true))
            Picker("Style", selection: Binding(get: { prefs.style ?? "plain" }, set: { prefs.style = $0 == "plain" ? nil : $0 })) {
                Text("Plain").tag("plain"); Text("Card").tag("card"); Text("Filled").tag("filled"); Text("Glass").tag("glass")
            }
            .pickerStyle(.segmented)
            SwatchRow(choice: $prefs.color, none: "Design's own")
            Picker("Text size", selection: Binding(get: { prefs.text ?? 0 }, set: { prefs.text = $0 == 0 ? nil : $0 })) {
                Text("Small").tag(-1); Text("Normal").tag(0); Text("Large").tag(1); Text("Larger").tag(2)
            }
            if ["card", "filled", "glass"].contains(prefs.style ?? "") {
                Picker("Corners", selection: Binding(get: { prefs.corner ?? 20 }, set: { prefs.corner = $0 == 20 ? nil : $0 })) {
                    Text("Square").tag(4); Text("Soft").tag(12); Text("Round").tag(20); Text("Very round").tag(30)
                }
            }
            Toggle("Half width", isOn: flag(\.half))
            Picker("On a wide screen", selection: Binding(get: { prefs.side ?? "" }, set: { prefs.side = $0.isEmpty ? nil : $0 })) {
                Text("Either side").tag(""); Text("Left").tag("left"); Text("Right").tag("right")
            }
        }
    }

    private var shows: some View {
        Section {
            Picker("Appears", selection: Binding(get: { prefs.when ?? "always" }, set: { prefs.when = $0 == "always" ? nil : $0 })) {
                Text("Always").tag("always"); Text("Mornings").tag("morning"); Text("Afternoons").tag("afternoon")
                Text("Evenings").tag("evening"); Text("Weekdays").tag("weekdays"); Text("Weekends").tag("weekends")
            }
            Toggle("Hide when empty", isOn: Binding(get: { prefs.hideEmpty != false }, set: { prefs.hideEmpty = $0 ? nil : false }))
            Toggle("Lock with \(AppLock.biometryName)", isOn: flag(\.lock))
        } header: { Text("When it shows") } footer: { Text("A locked block stays covered until you unlock it, each time you come back.") }
    }

    private var taps: some View {
        Section("Tasks in it") {
            Picker("Tapping a task", selection: Binding(get: { prefs.tap ?? "open" }, set: { prefs.tap = $0 == "open" ? nil : $0 })) {
                Text("Opens it").tag("open"); Text("Starts it").tag("start"); Text("Ticks it off").tag("done")
            }
            Picker("Holding a task", selection: Binding(get: { prefs.hold ?? "menu" }, set: { prefs.hold = $0 == "menu" ? nil : $0 })) {
                Text("Shows the menu").tag("menu"); Text("Starts it").tag("start"); Text("Ticks it off").tag("done"); Text("Moves it to tomorrow").tag("tomorrow")
            }
            Toggle("Start button", isOn: flag(\.noStart, inverted: true))
            Stepper("Show up to \(prefs.count ?? 6)", value: Binding(get: { prefs.count ?? 6 }, set: { prefs.count = $0 == 6 ? nil : $0 }), in: 1...30)
        }
    }

    private func flag(_ key: WritableKeyPath<BlockPrefs, Bool?>, inverted: Bool = false) -> Binding<Bool> {
        Binding(get: { (prefs[keyPath: key] == true) != inverted }, set: { prefs[keyPath: key] = ($0 != inverted) ? true : nil })
    }
}

/// Everything about the whole page, and the pages you've saved.
private struct PageStyleSheet: View {
    let page: DesignPage
    let design: KeelDesign
    @Binding var raw: String
    let change: ((inout PagePrefs) -> Void) -> Void
    @AppStorage private var savedRaw: String
    @AppStorage private var layoutRaw: String
    @State private var photo: PhotosPickerItem?
    @State private var photoError = false
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    init(page: DesignPage, design: KeelDesign, raw: Binding<String>, change: @escaping ((inout PagePrefs) -> Void) -> Void) {
        self.page = page
        self.design = design
        _raw = raw
        self.change = change
        _savedRaw = AppStorage(wrappedValue: "", page.savedKey)
        let key = page == .today ? ScreenDesign.today.layoutKey : page == .tasks ? ScreenDesign.tasks.layoutKey : InboxDesign.layoutKey
        _layoutRaw = AppStorage(wrappedValue: KeelDesign.clearDay.rawValue, key)
    }

    private var prefs: PagePrefs { PagePrefs.decode(raw) }

    var body: some View {
        NavigationStack {
            Form {
                background
                text
                arrange
                bars
                saved
                Section {
                    Button("Reset this page", role: .destructive) { change { $0 = PagePrefs() } }
                } footer: { Text("Undo brings it back until you tap Done on the page.") }
            }
            .navigationTitle("\(page.title) page").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: photo) { _, item in Task { await load(item) } }
            .alert("That photo couldn't be opened", isPresented: $photoError) { Button("OK") {} } message: { Text("Try another one.") }
        }
    }

    private var background: some View {
        Section("Background") {
            SwatchRow(choice: Binding(get: { prefs.background == "photo" ? nil : prefs.background }, set: { c in change { $0.background = c } }), none: "Design's own")
            PhotosPicker(selection: $photo, matching: .images) { Label(prefs.background == "photo" ? "Change the photo" : "Use a photo", systemImage: "photo") }
            if prefs.background == "photo" {
                Button("Remove the photo", role: .destructive) { change { $0.background = nil }; DesignPhoto.remove(page) }
            }
            Picker("Dark", selection: Binding(get: { prefs.night ?? (design == .clearDay ? "system" : "evening") }, set: { n in change { $0.night = n } })) {
                Text("With the system").tag("system"); Text("In the evening too").tag("evening"); Text("Never").tag("never")
            }
        }
    }

    private var text: some View {
        Section("Text") {
            Picker("Font", selection: Binding(get: { prefs.font ?? "" }, set: { f in change { $0.font = f.isEmpty ? nil : f } })) {
                Text("Design's own").tag(""); Text("System").tag("system"); Text("Rounded").tag("rounded"); Text("Serif").tag("serif"); Text("Typewriter").tag("mono")
            }
            TextField("Title (blank: the design's own)", text: Binding(get: { prefs.heading ?? "" }, set: { h in change { $0.heading = h.isEmpty ? nil : h } }))
            Toggle("Show the title", isOn: Binding(get: { prefs.hideDate != true }, set: { on in change { $0.hideDate = on ? nil : true } }))
            Toggle("Show the line under it", isOn: Binding(get: { prefs.hideSummary != true }, set: { on in change { $0.hideSummary = on ? nil : true } }))
        }
    }

    private var arrange: some View {
        Section("Layout") {
            Picker("Columns", selection: Binding(get: { prefs.columns ?? 0 }, set: { n in change { $0.columns = n == 0 ? nil : n } })) {
                Text("Fit the screen").tag(0); Text("One").tag(1); Text("Two").tag(2)
            }
            Picker("Spacing", selection: Binding(get: { prefs.spacing ?? 1 }, set: { n in change { $0.spacing = n == 1 ? nil : n } })) {
                Text("Tight").tag(0); Text("Normal").tag(1); Text("Roomy").tag(2)
            }
            Toggle("Movement", isOn: Binding(get: { prefs.still != true }, set: { on in change { $0.still = on ? nil : true } }))
        }
    }

    private var bars: some View {
        Section("Around the page") {
            FocusBarToggle()
            NavigationLink { LazyView(TabBarSettings()) } label: { Label("Menu bar", systemImage: "dock.rectangle") }
        }
    }

    private var saved: some View {
        let list = SavedPage.decode(savedRaw)
        return Section {
            ForEach(list) { s in
                Button { use(s) } label: {
                    HStack {
                        Text(s.name).foregroundStyle(DS.Palette.ink)
                        Spacer()
                        Text(KeelDesign(rawValue: s.design)?.title ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions { Button("Delete", role: .destructive) { savedRaw = SavedPage.encode(list.filter { $0.id != s.id }) } }
            }
            HStack {
                TextField("Name this page", text: $name)
                Button("Save") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    savedRaw = SavedPage.encode(list + [SavedPage(id: UUID().uuidString, name: n, design: design.rawValue, prefs: prefs)])
                    name = ""
                    Haptics.success()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: { Text("Saved pages") } footer: { Text("Keep a page for work days and another for weekends, and tap to swap. Saved pages are on all your devices; what each device shows is its own.") }
    }

    private func use(_ s: SavedPage) {
        if s.design == design.rawValue {
            change { $0 = s.prefs }
        } else if let d = KeelDesign(rawValue: s.design) {
            UserDefaults.standard.set(s.prefs.encoded, forKey: page.prefsKey(d))
            layoutRaw = d.rawValue
            dismiss()
        }
        Haptics.success()
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        if let data = try? await item.loadTransferable(type: Data.self), DesignPhoto.save(data, page: page) {
            change { $0.background = nil }              // so a new photo replaces the last one on screen
            change { $0.background = "photo" }
        } else { photoError = true }
        photo = nil
    }
}
