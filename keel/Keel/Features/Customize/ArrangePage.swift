import SwiftUI

/// Which page you're arranging right now, and each step so far for Undo. Menus and buttons start it from anywhere.
@MainActor @Observable final class PageArranger {
    static let shared = PageArranger()
    var key: String?
    var history: [String] = []
    func begin(_ k: String) { history = []; withAnimation(DS.spring) { key = k }; Haptics.milestone() }
    func end() { withAnimation(DS.spring) { key = nil }; history = []; Haptics.success() }
}

/// A part that belongs to the page itself (its headline, its timeline), next to the cards any page can have.
struct ArrangePiece: Identifiable {
    let id: String
    let title: String
    let icon: String
    var half = false
    var wide = false
}

/// "Edit page", wherever the page wants it.
struct ArrangeButton: View {
    let key: String
    var body: some View {
        Button { PageArranger.shared.begin(key) } label: { Label("Edit page", systemImage: "slider.horizontal.3") }
            .accessibilityHint("Move, add and remove cards")
    }
}

/// A page where every part can move, go, or have any card put above or below it.
struct ArrangePage<Content: View>: View {
    let key: String
    let defaults: [String]
    let own: [ArrangePiece]
    /// What "Your Today cards" becomes when you split it up.
    var splitInto: [String]
    var spacing: CGFloat
    /// Set: neighbouring sections share a grid with columns at least this wide.
    var gridMin: CGFloat?
    /// The key held an older kind of list first: only read it once it's been arranged here (`defaults` covers the old one).
    var onlyByHand: Bool
    let content: (String) -> Content

    @AppStorage private var raw: String
    @State private var arranger = PageArranger.shared
    @State private var adding = false
    @State private var insertAt: Int?

    init(key: String, defaults: [String], own: [ArrangePiece], splitInto: [String] = [], spacing: CGFloat = 14, gridMin: CGFloat? = nil, onlyByHand: Bool = false,
         @ViewBuilder content: @escaping (String) -> Content) {
        self.key = key
        self.defaults = defaults
        self.own = own
        self.splitInto = splitInto
        self.spacing = spacing
        self.gridMin = gridMin
        self.onlyByHand = onlyByHand
        self.content = content
        _raw = AppStorage(wrappedValue: "", key)
    }

    private var editing: Bool { arranger.key == key }
    private func piece(_ id: String) -> ArrangePiece? { own.first(where: { $0.id == id }) }
    private var list: [String] {
        let mine = Set(own.map(\.id))
        return Arrange.decode(onlyByHand && !Arrange.byHand(raw) ? "" : raw, defaults: defaults) { mine.contains($0) || PageCard($0).exists }
    }
    private func name(_ id: String) -> String { piece(id)?.title ?? PageCard(id).title }
    private func icon(_ id: String) -> String { piece(id)?.icon ?? PageCard(id).icon }

    var body: some View {
        let ids = list
        VStack(alignment: .leading, spacing: spacing) {
            if editing {
                bar
                ForEach(ids, id: \.self) { id in card(id, ids) }
                if ids.isEmpty { Text("Nothing on this page yet.").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft) }
            } else {
                ForEach(rows(ids)) { r in row(r) }
            }
        }
        .sheet(isPresented: $adding) {
            CardGallery(groups: PageCard.gallery("This page", own.map { CardGallery.Item(id: $0.id, title: $0.title, icon: $0.icon) }),
                        used: Set(list)) { new in save(Arrange.inserted(list, new, at: insertAt)) }
        }
        .onDisappear { if editing { arranger.end() } }
    }

    private func rows(_ ids: [String]) -> [Arrange.Row] {
        if gridMin != nil { return Arrange.grids(ids) { id in piece(id)?.wide ?? !PageCard(id).small } }
        return Arrange.pairs(ids) { id in piece(id)?.half ?? PageCard(id).small }
    }

    @ViewBuilder private func row(_ r: Arrange.Row) -> some View {
        if r.ids.count == 1 {
            part(r.id)
        } else if let gridMin {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: gridMin), spacing: spacing, alignment: .top)], alignment: .leading, spacing: spacing) {
                ForEach(r.ids, id: \.self) { id in part(id) }
            }
        } else {
            HStack(alignment: .top, spacing: 10) { ForEach(r.ids, id: \.self) { id in part(id) } }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func part(_ id: String) -> some View {
        if editing { bare(id) } else if let p = piece(id), !p.half { content(id) } else { bare(id).contextMenu { menu(id) } }
    }
    @ViewBuilder private func bare(_ id: String) -> some View {
        if piece(id) != nil { content(id) } else { PageCardView(card: PageCard(id)) }
    }
    /// Holding a card: move or hide it without opening Edit page.
    private func menu(_ id: String) -> some View {
        let ids = list
        return CardMenu(title: name(id), up: ids.first == id ? nil : { quick(Arrange.moved(ids, id, by: -1), "Card moved") },
                        down: ids.last == id ? nil : { quick(Arrange.moved(ids, id, by: 1), "Card moved") },
                        hide: { quick(ids.filter { $0 != id }, "Card hidden") }, edit: { arranger.begin(key) })
    }
    private func quick(_ ids: [String], _ said: String) {
        let old = raw
        withAnimation(DS.spring) { raw = Arrange.encode(ids) }
        Haptics.tap()
        UndoCenter.shared.offer(said, undo: { withAnimation(DS.spring) { raw = old } })
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Button { if let last = arranger.history.popLast() { withAnimation(DS.spring) { raw = last }; Haptics.tap() } } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(arranger.history.isEmpty)
            Button { insertAt = 0; adding = true } label: { Label("Add", systemImage: "plus") }
            Button("Reset") { arranger.history.append(raw); withAnimation(DS.spring) { raw = "" } }.disabled(raw.isEmpty)
            Spacer(minLength: 0)
            Button { arranger.end() } label: { Text("Done").fontWeight(.semibold) }.buttonStyle(.borderedProminent)
        }
        .buttonStyle(.bordered).font(.footnote).lineLimit(1).tint(DS.Palette.accent)
    }

    private func card(_ id: String, _ ids: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardArrangeBar(title: name(id), icon: icon(id),
                           up: ids.first == id ? nil : { save(Arrange.moved(ids, id, by: -1)) },
                           down: ids.last == id ? nil : { save(Arrange.moved(ids, id, by: 1)) },
                           add: { insertAt = (ids.firstIndex(of: id) ?? 0) + 1; adding = true },
                           remove: { save(ids.filter { $0 != id }) })
            if id == "cards", !splitInto.isEmpty {
                Button("Split into separate cards", systemImage: "square.split.1x2") { save(Arrange.split(ids, id, into: splitInto)) }
                    .font(.footnote.weight(.semibold)).buttonStyle(.bordered)
            }
            part(id).allowsHitTesting(false).frame(maxHeight: 200, alignment: .top).clipped()
        }
        .cardArrangeFrame()
        .draggable("piece:" + id) { Label(name(id), systemImage: icon(id)).padding(12).background(.regularMaterial, in: Capsule()) }
        .dropDestination(for: String.self) { items, _ in
            guard let d = items.first, d.hasPrefix("piece:") else { return false }
            save(Arrange.dropped(list, String(d.dropFirst(6)), on: id))
            return true
        }
    }

    private func save(_ ids: [String]) {
        let new = Arrange.encode(ids)
        guard new != raw else { return }
        arranger.history.append(raw)
        withAnimation(DS.spring) { raw = new }
        Haptics.tap()
    }
}
