import SwiftUI
import SwiftData
import EventKit

// MARK: - Keel for Mac: the Home board
//
// Today as one screen of large blocks that fill the window: what you're doing now, who needs a reply, your day to scale,
// tasks, Body, water and a line to jot. Edit board moves, resizes, recolors, adds and removes blocks, and any card in
// Keel can be a block. A dock along the top switches pages. The Logbook (sidebar and Today page) is still there:
// the ⋯ menu, or Settings → Customize Keel → Layout.

enum MacLayout: String, CaseIterable, Identifiable {
    case board, logbook
    static let key = "mac.layout"
    var id: String { rawValue }
    var title: String { switch self { case .board: "Home board"; case .logbook: "Logbook" } }
    var icon: String { switch self { case .board: "square.grid.2x2"; case .logbook: "sidebar.left" } }
}

/// Is the board being edited, and every step so far, for Undo. The Edit button is in the bar above the board.
@MainActor @Observable final class BoardEditor {
    static let shared = BoardEditor()
    var on = false
    var history: [String] = []
    func toggle() { withAnimation(DS.spring) { on.toggle() }; history = []; Haptics.tap() }
}

/// The board's own blocks. Everything else you can add is a PageCard.
enum BoardOwn: String, CaseIterable, Identifiable {
    case now, day, tasks, replies, body, water, jot, meetings, pages
    var id: String { rawValue }
    var title: String {
        switch self {
        case .now: "Now"; case .day: "Your day"; case .tasks: "Tasks"; case .replies: "Needs a reply"; case .body: "Body"; case .water: "Water"
        case .jot: "Jot something"; case .meetings: "Today's meetings"; case .pages: "Recent pages"
        }
    }
    var icon: String {
        switch self {
        case .now: "play.circle"; case .day: "calendar.day.timeline.left"; case .tasks: "checklist"; case .replies: "envelope"; case .body: "heart"
        case .water: "drop"; case .jot: "pencil.line"; case .meetings: "waveform"; case .pages: "doc.text"
        }
    }
    var size: (w: Int, h: Int) {
        switch self {
        case .now: (2, 2); case .day: (1, 7); case .tasks, .replies: (1, 5); case .water, .jot: (1, 2); default: (1, 3)
        }
    }
    var color: DesignColor? { switch self { case .now: .orange; case .water: .blue; case .jot: .yellow; default: nil } }
}

struct MacHomeBoard: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.macOpenTab) private var openTab
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @Query(TodayView.recentlyDoneQuery) private var recentlyDone: [TaskItem]
    @AppStorage("mac.board.blocks") private var raw = ""
    @State private var editor = BoardEditor.shared
    @State private var day: HomeDay?
    @State private var minute = Date()
    @State private var calendarTick = 0
    @State private var size = CGSize.zero
    @State private var adding = false
    @State private var resizing: BoardBlock?
    @State private var heldUnit: CGFloat?          // rows keep their height while you drag a corner

    private let gap: CGFloat = 12

    private var blocks: [BoardBlock] {
        let list = BoardMath.decode(raw) { BoardOwn(rawValue: $0) != nil || PageCard($0).exists }
        guard let r = resizing else { return list }
        return list.map { $0.id == r.id ? r : $0 }
    }
    private var act: TaskDo { TaskDo(ctx: ctx, start: { start($0) }, open: { openTab?(.task($0.id)) }) }

    private var dayKey: String {
        "\(open.count)|\(open.reduce(0.0) { max($0, $1.updatedAt.timeIntervalSince1970) })|\(recentlyDone.count)|\(Int(minute.timeIntervalSince1970 / 60))|\(NextSkip.shared.revision)|\(calendarTick)"
    }
    /// Worked out when something changes or the minute turns, not on every redraw (it reads the calendar).
    private func rebuild() {
        let done = recentlyDone.filter { $0.completedAt.map { Calendar.current.isDateInToday($0) } ?? false }
        day = HomeDay(tasks: open, doneToday: done.count, done: Array(done.prefix(8)))
    }

    var body: some View {
        let list = blocks
        NavigationStack {
            VStack(spacing: 0) {
                if editor.on { editBar }
                ScrollView {
                    if list.isEmpty {
                        ContentUnavailableView("Nothing on your board", systemImage: "square.grid.2x2", description: Text("Press Edit board, then Add."))
                            .frame(minHeight: 400)
                    } else if size.width > 0 { grid(list) }
                }
                .scrollBounceBehavior(.basedOnSize)
                // Take the window's space first, then measure that. A scroll view is only as wide as what's in it, and the
                // blocks are sized from this measurement: measuring the scroll view alone kept the board one column wide.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            }
            .background(DS.Palette.canvas)
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: dayKey) { rebuild() }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(20)); minute = Date() } }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in calendarTick += 1 }
        .sheet(isPresented: $adding) {
            CardGallery(groups: PageCard.gallery("The board", BoardOwn.allCases.map { CardGallery.Item(id: $0.id, title: $0.title, icon: $0.icon) }),
                        used: Set(list.map(\.id))) { new in add(new) }
        }
        .onDisappear { if editor.on { editor.toggle() } }
    }

    private func grid(_ list: [BoardBlock]) -> some View {
        let columns = BoardMath.columns(width: Double(size.width))
        let spots = BoardMath.pack(list, columns: columns, fill: !editor.on)
        let rows = BoardMath.rows(spots)
        let unit = heldUnit ?? CGFloat(BoardMath.unit(height: Double(size.height - 28), rows: rows, gap: Double(gap)))
        let col = max(120, (size.width - 32 - gap * CGFloat(columns - 1)) / CGFloat(columns))
        return ZStack(alignment: .topLeading) {
            ForEach(spots) { s in
                if let b = list.first(where: { $0.id == s.id }) {
                    let w = CGFloat(s.w) * (col + gap) - gap, h = CGFloat(s.h) * (unit + gap) - gap
                    tile(b, height: h, col: col, unit: unit)
                        .frame(width: w, height: h)
                        .offset(x: CGFloat(s.x) * (col + gap), y: CGFloat(s.y) * (unit + gap))
                }
            }
        }
        .frame(width: CGFloat(columns) * (col + gap) - gap, height: max(0, CGFloat(rows) * (unit + gap) - gap), alignment: .topLeading)
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        .animation(DS.spring, value: spots)
    }

    // MARK: A block

    @ViewBuilder private func tile(_ b: BoardBlock, height: CGFloat, col: CGFloat, unit: CGFloat) -> some View {
        let color = shade(b)
        if editor.on {
            VStack(spacing: 0) {
                handle(b)
                content(b, height: height - 40, color: color).allowsHitTesting(false).frame(maxHeight: .infinity, alignment: .top).clipped()
            }
            .background(fill(b, color))
            .clipShape(.rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DS.Palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .overlay(alignment: .bottomTrailing) { corner(b, col: col, unit: unit) }
            .dropDestination(for: String.self) { items, _ in
                guard let d = items.first, d.hasPrefix("piece:") else { return false }
                save(BoardMath.dropped(blocks, String(d.dropFirst(6)), on: b.id))
                return true
            }
        } else {
            content(b, height: height, color: color)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(fill(b, color))
                .clipShape(.rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DS.Palette.ink.opacity(0.07), lineWidth: 0.8))
        }
    }

    private func shade(_ b: BoardBlock) -> DesignColor? {
        if let c = b.color { return DesignColor(rawValue: c) }
        return BoardOwn(rawValue: b.id)?.color
    }
    @ViewBuilder private func fill(_ b: BoardBlock, _ c: DesignColor?) -> some View {
        if b.id == "now", let c { BoardInk.strong(c) }
        else if let c { DS.Palette.elevated.mix(with: c.solid, by: 0.17) }
        else { DS.Palette.elevated }
    }

    @ViewBuilder private func content(_ b: BoardBlock, height: CGFloat, color: DesignColor?) -> some View {
        switch BoardOwn(rawValue: b.id) {
        case .now: BoardNow(day: day, act: act, height: height, ink: color.map { BoardInk.on($0) } ?? DS.Palette.ink)
        case .day: BoardDay(day: day, act: act, height: height)
        case .tasks: BoardTasks(day: day, act: act)
        case .replies: BoardReplies()
        case .body: BoardBody(tall: height > 250)
        case .water: BoardWater(tall: height > 140)
        case .jot: BoardJot()
        case .meetings: BoardMeetings()
        case .pages: BoardPages()
        case nil: BoardAnyCard(card: PageCard(b.id))
        }
    }

    // MARK: Editing

    private var editBar: some View {
        HStack(spacing: 8) {
            Button { if let last = editor.history.popLast() { withAnimation(DS.spring) { raw = last } } } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(editor.history.isEmpty)
            Button { adding = true } label: { Label("Add", systemImage: "plus") }
            Button("Reset") { editor.history.append(raw); withAnimation(DS.spring) { raw = "" } }.disabled(raw.isEmpty)
            Text("Drag a block by its name to move it. Drag its corner to resize it.").font(.callout).foregroundStyle(DS.Palette.inkSoft).lineLimit(1).padding(.leading, 6)
            Spacer(minLength: 0)
            Button { editor.toggle() } label: { Text("Done").fontWeight(.semibold) }.buttonStyle(.borderedProminent)
        }
        .buttonStyle(.bordered).tint(DS.Palette.accent)
        .padding(.horizontal, 16).padding(.top, 10)
    }

    private func name(_ b: BoardBlock) -> String { BoardOwn(rawValue: b.id)?.title ?? PageCard(b.id).title }
    private func icon(_ b: BoardBlock) -> String { BoardOwn(rawValue: b.id)?.icon ?? PageCard(b.id).icon }

    private func handle(_ b: BoardBlock) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal").foregroundStyle(DS.Palette.inkSoft)
                Text(name(b)).font(.callout.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .draggable("piece:" + b.id) { Label(name(b), systemImage: icon(b)).padding(12).background(.regularMaterial, in: Capsule()) }
            Menu {
                Button("Wider") { grow(b, 1, 0) }
                Button("Narrower") { grow(b, -1, 0) }
                Button("Taller") { grow(b, 0, 1) }
                Button("Shorter") { grow(b, 0, -1) }
                Button("Move earlier") { step(b, -1) }
                Button("Move later") { step(b, 1) }
                Picker("Color", selection: Binding(get: { b.color ?? "own" }, set: { paint(b, $0) })) {
                    Text("Its own").tag("own")
                    Text("None").tag("plain")
                    ForEach(DesignColor.allCases) { c in Text(c.name).tag(c.rawValue) }
                }
                .pickerStyle(.menu)
            } label: { Image(systemName: "slider.horizontal.3").frame(width: 30, height: 30).contentShape(Rectangle()) }
            .accessibilityLabel("Size and color of \(name(b))")
            Button { save(blocks.filter { $0.id != b.id }) } label: { Image(systemName: "xmark").frame(width: 30, height: 30).contentShape(Rectangle()) }
                .accessibilityLabel("Remove \(name(b))")
        }
        .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 40)
        .background(DS.Palette.elevated)
    }

    private func corner(_ b: BoardBlock, col: CGFloat, unit: CGFloat) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.footnote.weight(.bold)).foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(DS.Palette.accent, in: .rect(cornerRadius: 9))
            .padding(5)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { v in
                    guard let from = saved(b.id) else { return }
                    if heldUnit == nil { heldUnit = unit }
                    let columns = BoardMath.columns(width: Double(size.width))
                    let w = min(columns, from.w) + Int((v.translation.width / (col + gap)).rounded())
                    let h = from.h + Int((v.translation.height / (unit + gap)).rounded())
                    let next = BoardMath.resized(from, w: w, h: h)
                    if next != resizing { resizing = next }
                }
                .onEnded { _ in
                    let list = blocks
                    resizing = nil
                    heldUnit = nil
                    save(list)
                })
            .accessibilityHidden(true)            // the menu has the same sizes
    }

    /// The block as it was before this drag.
    private func saved(_ id: String) -> BoardBlock? {
        BoardMath.decode(raw) { BoardOwn(rawValue: $0) != nil || PageCard($0).exists }.first(where: { $0.id == id })
    }
    private func grow(_ b: BoardBlock, _ dw: Int, _ dh: Int) { change(b) { BoardMath.resized($0, w: $0.w + dw, h: $0.h + dh) } }
    private func paint(_ b: BoardBlock, _ c: String) { change(b) { var n = $0; n.color = c == "own" ? nil : c; return n } }
    private func change(_ b: BoardBlock, _ edit: (BoardBlock) -> BoardBlock) { save(blocks.map { $0.id == b.id ? edit($0) : $0 }) }
    private func step(_ b: BoardBlock, _ by: Int) {
        var l = blocks
        guard let i = l.firstIndex(where: { $0.id == b.id }), l.indices.contains(i + by) else { return }
        l.swapAt(i, i + by)
        save(l)
    }
    private func add(_ ids: [String]) {
        let new = ids.map { id -> BoardBlock in
            if let own = BoardOwn(rawValue: id) { return BoardBlock(id: id, w: own.size.w, h: own.size.h) }
            return BoardBlock(id: id, w: 1, h: PageCard(id).small ? 1 : 3)
        }
        save(blocks + new)
    }
    private func save(_ list: [BoardBlock]) {
        let new = BoardMath.encode(list)
        guard new != raw else { return }
        editor.history.append(raw)
        withAnimation(DS.spring) { raw = new }
    }

    private func start(_ t: TaskItem?) {
        guard let t else { return }
        guard ShutdownManager.shared.active == nil else { AppRouter.shared.showFocus = true; return }
        NowTimer.start(t, ctx: ctx)
        try? ctx.save()
    }
}

/// Strong block colors, dark enough for white words (yellow, lime and sand stay light and take dark ones).
enum BoardInk {
    static func strong(_ c: DesignColor) -> Color {
        switch c {
        case .orange: DesignColor.c(0xCC4A1C); case .red: DesignColor.c(0xC03A2E); case .pink: DesignColor.c(0xBF3F72); case .purple: DesignColor.c(0x7552C8)
        case .blue: DesignColor.c(0x2A6FC2); case .teal: DesignColor.c(0x1C7C77); case .green: DesignColor.c(0x25804A); case .gray: DesignColor.c(0x5F6676)
        case .lime, .yellow, .sand: c.solid
        }
    }
    static func on(_ c: DesignColor) -> Color {
        switch c { case .lime, .yellow, .sand: DesignColor.c(0x1B1F2A); default: .white }
    }
    static func day(_ k: DayKind) -> DesignColor {
        switch k { case .task: .orange; case .event: .blue; case .personal: .yellow; case .rest: .purple }
    }
}

/// A block's name and one quiet fact. Clicking the name opens the page it comes from.
struct BoardHead: View {
    let title: String
    var detail = ""
    var open: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let open {
                Button(action: open) { Text(title).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1) }
                    .buttonStyle(.plain).help("Open \(title)")
            } else {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(DS.Palette.inkSoft).monospacedDigit().lineLimit(1) }
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 6)
    }
}
struct BoardQuiet: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.callout).foregroundStyle(DS.Palette.inkSoft).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6) }
}

/// Any other Keel card as a block. One with nothing to show today says so, instead of leaving a blank.
private struct BoardAnyCard: View {
    let card: PageCard
    @State private var tall: CGFloat = 100
    var body: some View {
        ScrollView {
            PageCardView(card: card)
                .frame(maxWidth: .infinity, alignment: .top)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
            if tall < 6 {
                VStack(alignment: .leading, spacing: 2) {
                    Label(card.title, systemImage: card.icon).font(.callout.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                    BoardQuiet("Nothing here right now.")
                }
                .padding(16)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
