import SwiftUI
import SwiftData

// Ten ways to see your notes, on top of the original (Houses, Cards or Page tree, which stays the default).
// Notes menu → Layout, or Customise → Notes layout & sections. Opening, pinning and new pages work in every one.

enum NotesLayout: String, DesignOption {
    case original, frontPage, shelves, dayLine, gallery, oneThing, widgets, writtenUp, fastLane, harbour, index
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: "Original"
        case .frontPage: "Front page"
        case .shelves: "Shelves"
        case .dayLine: "Day line"
        case .gallery: "Gallery"
        case .oneThing: "Pick up where you left off"
        case .widgets: "Widget board"
        case .writtenUp: "Written up"
        case .fastLane: "Fast lane"
        case .harbour: "Harbour"
        case .index: "A to Z"
        }
    }
    var detail: String {
        switch self {
        case .original: "Houses, Cards or Page tree, as before."
        case .frontPage: "Your latest page as the headline, the rest in columns."
        case .shelves: "One shelf per folder, side by side."
        case .dayLine: "Today, yesterday, this week, earlier."
        case .gallery: "Big tiles with covers and icons."
        case .oneThing: "The page you were on, one tap to carry on."
        case .widgets: "The sections you pick, as cards, in your order."
        case .writtenUp: "What changed in your notes, written as a paragraph."
        case .fastLane: "Tidy up one page at a time: pin, open or skip."
        case .harbour: "Dark and quiet, for evenings."
        case .index: "Every page, alphabetical, like a book's index."
        }
    }
    var icon: String {
        switch self {
        case .original: "house"
        case .frontPage: "newspaper"
        case .shelves: "books.vertical"
        case .dayLine: "clock"
        case .gallery: "square.grid.2x2"
        case .oneThing: "arrow.uturn.forward"
        case .widgets: "square.grid.3x2"
        case .writtenUp: "text.alignleft"
        case .fastLane: "bolt.horizontal"
        case .harbour: "moon.stars"
        case .index: "textformat.abc"
        }
    }
}

enum NotesSection: String, DesignOption {
    case pinned, recent, today, newThisWeek, folders, meetings, databases, untitled, stats
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pinned: "Pinned"
        case .recent: "Recent"
        case .today: "Edited today"
        case .newThisWeek: "New this week"
        case .folders: "Folders"
        case .meetings: "Meeting notes"
        case .databases: "Databases"
        case .untitled: "Needs a title"
        case .stats: "At a glance"
        }
    }
    var detail: String { title }
    var icon: String {
        switch self {
        case .pinned: "pin"
        case .recent: "clock.arrow.circlepath"
        case .today: "sun.max"
        case .newThisWeek: "sparkle"
        case .folders: "folder"
        case .meetings: "person.2"
        case .databases: "tablecells"
        case .untitled: "questionmark.square.dashed"
        case .stats: "chart.bar"
        }
    }
}

struct NotesLayoutHost: View {
    let layout: NotesLayout
    let notes: [Note]                       // not templates, newest edit first
    let open: (Note) -> Void
    let newNote: () -> Void

    @Environment(\.modelContext) private var ctx
    @AppStorage(ScreenDesign.notes.sectionsKey) private var sectionsRaw = ""
    @AppStorage(ScreenDesign.notes.lookKey) private var look = "app"
    @State private var skipped: Set<UUID> = []
    /// Folders and sections, worked out once when the notes change (not for every card on every redraw).
    @State private var cache = NotesCache()

    private struct NotesCache {
        var key = ""
        var folders: [(String, [Note])] = []
        var sections: [NotesSection: [Note]] = [:]
    }

    private var cacheKey: String {
        let pinned = notes.reduce(0) { n, note in n + (note.isPinned ? 1 : 0) }
        let edited = notes.first?.updatedAt.timeIntervalSince1970 ?? 0
        let day = Calendar.current.component(.day, from: Date())
        return "\(MailRevision.shared.notes)|\(notes.count)|\(edited)|\(pinned)|\(day)"
    }

    private func rebuild() {
        let key = cacheKey
        guard key != cache.key else { return }
        var c = NotesCache()
        c.key = key
        c.folders = computeFolders()
        for s in NotesSection.allCases { c.sections[s] = computeItems(s) }
        cache = c
    }

    private func rebuildNow() { cache.key = ""; rebuild() }

    private var sections: [NotesSection] { ScreenDesign.onSections(sectionsRaw, off: [.databases, .untitled]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button(action: newNote) {
                    Label("New page", systemImage: "square.and.pencil").font(DS.Font.body.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
                content
                Color.clear.frame(height: 80)
            }
            .padding(.horizontal, DS.Space.m)
        }
        .designBackground(look, harbour: layout == .harbour)
        .onAppear { rebuild() }
        .onChange(of: cacheKey) { _, _ in rebuild() }
    }

    // MARK: Sorting

    private var visible: [Note] { notes.filter { $0.parentId == nil || $0.isPinned } }
    private func name(_ n: Note) -> String { n.title.isEmpty ? "Untitled" : n.title }
    private func snippet(_ n: Note) -> String { n.isLocked ? "Locked" : NoteSnippet.text(n) }

    private func items(_ s: NotesSection) -> [Note] { cache.key.isEmpty ? computeItems(s) : (cache.sections[s] ?? []) }
    private var folders: [(String, [Note])] { cache.key.isEmpty ? computeFolders() : cache.folders }

    private func computeItems(_ s: NotesSection) -> [Note] {
        let cal = Calendar.current
        switch s {
        case .pinned: return notes.filter(\.isPinned)
        case .recent: return Array(notes.prefix(12))
        case .today: return notes.filter { cal.isDateInToday($0.updatedAt) }
        case .newThisWeek:
            let since = Date().addingTimeInterval(-7 * 86_400)
            return notes.filter { $0.createdAt > since }
        case .meetings: return notes.filter { $0.linkedEventId != nil }
        case .databases: return notes.filter(\.isDatabase)
        case .untitled: return notes.filter { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }
        case .folders, .stats: return []
        }
    }

    private func computeFolders() -> [(String, [Note])] {
        var map: [String: [Note]] = [:]
        for n in notes { map[n.folder ?? "No folder", default: []].append(n) }
        return map.keys.sorted { a, b in a == "No folder" ? false : b == "No folder" ? true : a < b }.map { k in (k, map[k] ?? []) }
    }

    // MARK: Pieces

    @ViewBuilder private func menu(_ n: Note) -> some View {
        Button { open(n) } label: { Label("Open", systemImage: "doc.text") }
        Button { n.isPinned.toggle(); try? ctx.save(); rebuildNow(); Haptics.tap() } label: { Label(n.isPinned ? "Unpin" : "Pin", systemImage: "pin") }
    }

    private func icon(_ n: Note) -> some View {
        Group {
            if let i = n.icon, !i.isEmpty { Text(i).font(.title3) }
            else { Image(systemName: n.isDatabase ? "tablecells" : n.linkedEventId != nil ? "person.2" : "doc.text").foregroundStyle(DS.Palette.accent) }
        }
        .frame(width: 28)
    }

    private func row(_ n: Note) -> some View {
        Button { open(n) } label: {
            HStack(alignment: .top, spacing: 10) {
                icon(n)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(name(n)).font(DS.Font.body).foregroundStyle(DS.Palette.ink).lineLimit(1)
                        if n.isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                    }
                    let s = snippet(n)
                    if !s.isEmpty { Text(s).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Text(n.updatedAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menu(n) }
    }

    private func rows(_ list: [Note], limit: Int = 6) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if list.isEmpty { Text("Nothing here.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            ForEach(list.prefix(limit)) { n in row(n) }
            if list.count > limit { Text("+ \(list.count - limit) more").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
        }
    }

    private func tile(_ n: Note, height: CGFloat = 150) -> some View {
        Button { open(n) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    if !n.isLocked, let data = n.cover, let img = UIImage(data: data) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        LinearGradient(colors: [DS.Palette.accent.opacity(0.25), DS.Palette.calm.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        if let i = n.icon, !i.isEmpty { Text(i).font(.system(size: 34)) }
                    }
                }
                .frame(height: height * 0.55).frame(maxWidth: .infinity).clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(name(n)).font(DS.Font.body.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                    Text(snippet(n)).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: height, alignment: .top)
            .background(DS.Palette.elevated)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { menu(n) }
    }

    @ViewBuilder private func card(_ s: NotesSection) -> some View {
        switch s {
        case .folders:
            let fs = folders
            DesignCard(title: s.title, icon: s.icon, count: fs.count) {
                ForEach(fs.prefix(8).map { $0.0 }, id: \.self) { f in
                    let list = fs.first(where: { $0.0 == f })?.1 ?? []
                    HStack {
                        Label(f, systemImage: "folder").foregroundStyle(DS.Palette.ink)
                        Spacer()
                        Text("\(list.count)").font(.caption.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .font(DS.Font.body)
                }
            }
        case .stats:
            DesignCard(title: s.title, icon: s.icon) {
                HStack(spacing: 18) {
                    stat("\(notes.count)", "pages")
                    stat("\(items(.today).count)", "edited today")
                    stat("\(items(.newThisWeek).count)", "new this week")
                    stat("\(folders.count)", "folders")
                }
            }
        default:
            DesignCard(title: s.title, icon: s.icon, count: items(s).count) { rows(items(s)) }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(DS.Palette.ink)
            Text(label).font(.caption).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    @ViewBuilder private var content: some View {
        switch layout {
        case .original, .widgets: widgetBoard
        case .frontPage: frontPage
        case .shelves: shelves
        case .dayLine: dayLine
        case .gallery: gallery
        case .oneThing: oneThing
        case .writtenUp: writtenUp
        case .fastLane: fastLane
        case .harbour: harbour
        case .index: index
        }
    }

    // MARK: Layouts

    private var widgetBoard: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            ForEach(sections) { s in card(s) }
        }
    }

    private var frontPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let n = notes.first {
                Text("LAST EDITED \(n.updatedAt.formatted(.relative(presentation: .named)).uppercased())")
                    .font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).kerning(1.2)
                Button { open(n) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(name(n)).font(.system(.largeTitle, design: .serif, weight: .bold)).foregroundStyle(DS.Palette.ink).multilineTextAlignment(.leading)
                        Text(snippet(n)).font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft).lineLimit(4).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .contextMenu { menu(n) }
            }
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) {
                ForEach(sections) { s in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.title).font(.system(.headline, design: .serif)).foregroundStyle(DS.Palette.ink)
                        if s == .folders || s == .stats { card(s) } else { rows(items(s), limit: 5) }
                    }
                }
            }
        }
    }

    private var shelves: some View {
        let fs = folders
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(fs.map { $0.0 }, id: \.self) { f in
                let list = fs.first(where: { $0.0 == f })?.1 ?? []
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(f) · \(list.count)").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(list.prefix(25)) { n in tile(n, height: 140).frame(width: 170) }
                        }
                    }
                }
            }
        }
    }

    private var dayLine: some View {
        let cal = Calendar.current
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let groups: [(String, [Note])] = [
            ("Today", notes.filter { cal.isDateInToday($0.updatedAt) }),
            ("Yesterday", notes.filter { cal.isDateInYesterday($0.updatedAt) }),
            ("Earlier this week", notes.filter { !cal.isDateInToday($0.updatedAt) && !cal.isDateInYesterday($0.updatedAt) && $0.updatedAt > weekAgo }),
            ("Earlier", Array(notes.filter { $0.updatedAt <= weekAgo }.prefix(40))),
        ]
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(groups.map { $0.0 }, id: \.self) { g in
                let list = groups.first(where: { $0.0 == g })?.1 ?? []
                if !list.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        Rectangle().fill(DS.Palette.accent.opacity(0.5)).frame(width: 3)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(g).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                            rows(list, limit: 40)
                        }
                    }
                }
            }
        }
    }

    private var gallery: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
            ForEach(visible.prefix(120)) { n in tile(n) }
        }
    }

    private var oneThing: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 30)
            if let n = notes.first {
                Text("Pick up where you left off").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).textCase(.uppercase)
                if let i = n.icon, !i.isEmpty { Text(i).font(.system(size: 48)) }
                Text(name(n)).font(.system(size: 30, weight: .bold, design: .serif)).multilineTextAlignment(.center)
                Text(snippet(n)).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center).lineLimit(5)
                Button { open(n) } label: { Label("Carry on", systemImage: "arrow.right").frame(maxWidth: 260) }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(DS.Palette.accent)
                if notes.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Or one of these").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                        rows(Array(notes.dropFirst().prefix(4)), limit: 4)
                    }
                    .padding(.top, 20)
                }
            } else {
                Text("No pages yet.").font(DS.Font.title)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var writtenUp: some View {
        let today = items(.today), fresh = items(.newThisWeek)
        let todayNames: [String] = today.prefix(3).map { n in name(n) }
        let joined = ListFormatter.localizedString(byJoining: todayNames)
        let more = today.count > 3 ? " and \(today.count - 3) more" : ""
        var para = today.isEmpty ? "You haven't touched your notes today." : "Today you worked on \(joined)\(more)."
        para += " \(fresh.count) new page\(fresh.count == 1 ? "" : "s") this week, \(notes.count) in all."
        let pinned = items(.pinned)
        let pinnedNames: [String] = pinned.prefix(4).map { n in name(n) }
        return VStack(alignment: .leading, spacing: 16) {
            Text("Your notes").font(.system(.title2, design: .serif, weight: .semibold))
            Text(para).font(.system(.title3, design: .serif)).foregroundStyle(DS.Palette.ink)
            if !pinned.isEmpty {
                Text("Kept close: \(ListFormatter.localizedString(byJoining: pinnedNames)).")
                    .font(.system(.body, design: .serif)).foregroundStyle(DS.Palette.inkSoft)
            }
            Divider()
            rows(Array(notes.prefix(30)), limit: 30)
        }
    }

    private var fastLane: some View {
        let queue = notes.filter { !skipped.contains($0.id) && !$0.isPinned }
        return VStack(alignment: .leading, spacing: 16) {
            Text("Tidy up · \(queue.count) left").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            if let n = queue.first {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name(n)).font(.system(.title2, weight: .semibold))
                    Text("\(n.folder ?? "No folder") · edited \(n.updatedAt.formatted(.relative(presentation: .named)))").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    Text(snippet(n)).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).lineLimit(6)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                HStack(spacing: 10) {
                    lane("Pin", "pin", "1") { n.isPinned = true; try? ctx.save(); rebuildNow(); Haptics.tap() }
                    lane("Open", "doc.text", "2") { open(n) }
                    lane("Skip", "forward", "3") { skipped.insert(n.id) }
                }
            } else {
                Label("All tidy.", systemImage: "checkmark.seal").font(DS.Font.title).foregroundStyle(DS.Palette.calm)
                if !skipped.isEmpty { Button("Go round again") { skipped = [] } }
            }
        }
    }

    private func lane(_ title: String, _ icon: String, _ key: Character, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered).controlSize(.large).tint(DS.Palette.accent)
            .keyboardShortcut(KeyEquivalent(key), modifiers: [])
    }

    private var harbour: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("\(notes.count) pages").font(.system(.largeTitle, design: .serif, weight: .semibold)).foregroundStyle(.white)
            ForEach(sections) { s in
                VStack(alignment: .leading, spacing: 10) {
                    Label(s.title, systemImage: s.icon).font(DS.Font.caption.weight(.semibold)).foregroundStyle(Color(red: 0.55, green: 0.75, blue: 0.85))
                    if s == .folders || s == .stats { card(s) } else { rows(items(s), limit: 8) }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var index: some View {
        let sorted = visible.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
        let letters = Array(Set(sorted.map { String(name($0).prefix(1)).uppercased() })).sorted()
        return LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
            ForEach(letters, id: \.self) { l in
                Section {
                    ForEach(sorted.filter { String(name($0).prefix(1)).uppercased() == l }) { n in row(n) }
                } header: {
                    Text(l).font(.system(.title3, design: .serif, weight: .bold)).foregroundStyle(DS.Palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).background(.bar)
                }
            }
        }
    }
}

struct NotesDesignSettings: View {
    var body: some View {
        ScreenDesignSettings<NotesLayout, NotesSection>(screenName: "Notes", design: .notes, original: .original,
                                                        sectionsOff: [.databases, .untitled],
                                                        sectionsFooter: "Widget board, Front page and Harbour use these, in this order. The original Houses, Cards and Page tree are unchanged.")
    }
}
