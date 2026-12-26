import SwiftUI

// Shared pieces for the mix-and-match screen designs (Today, Tasks, Notes; Inbox has its own, older copy).
// Each screen keeps: a layout per device (iPhone, iPad and Mac each choose), sections you switch on and off
// and put in your order, and a look (app, paper, night, clean). The screen's original layout stays the default.

protocol DesignOption: CaseIterable, Identifiable, Hashable, RawRepresentable where RawValue == String, AllCases: RandomAccessCollection {
    var title: String { get }
    var detail: String { get }
    var icon: String { get }
}

struct ScreenDesign {
    let screen: String                       // "tasks", "notes", "today"
    var layoutKey: String { "\(screen).design.layout.\(InboxDesign.deviceKey)" }
    var sectionsKey: String { "\(screen).design.sections" }
    var lookKey: String { "\(screen).design.look" }

    static let tasks = ScreenDesign(screen: "tasks")
    static let notes = ScreenDesign(screen: "notes")
    static let today = ScreenDesign(screen: "today")
    static let calendar = ScreenDesign(screen: "calendar")

    /// Every section, in your order, with whether it's on. Ones you've never touched come last, on unless listed in `off`.
    static func sections<S: DesignOption>(_ raw: String, off: Set<S> = []) -> [(S, Bool)] {
        var out: [(S, Bool)] = []
        var seen = Set<S>()
        for part in raw.split(separator: ",") {
            let isOff = part.hasPrefix("-")
            guard let s = S(rawValue: String(isOff ? part.dropFirst() : part)), seen.insert(s).inserted else { continue }
            out.append((s, !isOff))
        }
        for s in S.allCases where !seen.contains(s) { out.append((s, !off.contains(s))) }
        return out
    }
    static func encode<S: DesignOption>(_ list: [(S, Bool)]) -> String {
        list.map { ($0.1 ? "" : "-") + $0.0.rawValue }.joined(separator: ",")
    }
    static func onSections<S: DesignOption>(_ raw: String, off: Set<S> = []) -> [S] {
        sections(raw, off: off).filter { $0.1 }.map { $0.0 }
    }
}

/// The page colour behind a design, from its look.
struct DesignBackground: ViewModifier {
    let look: String
    let harbour: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(look == "app" && !harbour ? .automatic : .hidden)
            .background(colour.ignoresSafeArea())
            .environment(\.colorScheme, look == "night" || harbour ? .dark : scheme)
    }

    private var colour: Color {
        if harbour { return Color(red: 0.06, green: 0.11, blue: 0.15) }
        switch look {
        case "paper": return Color(red: 0.95, green: 0.93, blue: 0.89)
        case "night": return Color(red: 0.07, green: 0.09, blue: 0.12)
        case "clean": return scheme == .dark ? .black : .white
        default: return .clear
        }
    }
}

extension View {
    func designBackground(_ look: String, harbour: Bool = false) -> some View { modifier(DesignBackground(look: look, harbour: harbour)) }
}

/// A titled card used by every design.
struct DesignCard<Content: View>: View {
    let title: String
    let icon: String
    var tint: Color = DS.Palette.accent
    var count: Int? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).textCase(.uppercase)
                if let count { Text("\(count)").font(DS.Font.caption.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft) }
                Spacer()
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The layout, sections and look for one screen, as Form/List sections. Used on its own page (Customise → …)
/// and at the top of each page's own settings (the gear on that page).
struct ScreenDesignControls<L: DesignOption, S: DesignOption>: View {
    let design: ScreenDesign
    let original: L
    var standard: L                          // what shows until you pick (Reset goes back to it)
    var sectionsOff: Set<S> = []
    var sectionsFooter = "The layouts made of cards use these, in this order."
    var showReset = false
    var screenName = ""

    @AppStorage private var layoutRaw: String
    @AppStorage private var sectionsRaw: String
    @AppStorage private var look: String
    @State private var list: [(S, Bool)] = []

    init(design: ScreenDesign, original: L, standard: L? = nil, sectionsOff: Set<S> = [], sectionsFooter: String? = nil, showReset: Bool = false, screenName: String = "") {
        self.design = design
        self.original = original
        self.standard = standard ?? original
        self.sectionsOff = sectionsOff
        if let sectionsFooter { self.sectionsFooter = sectionsFooter }
        self.showReset = showReset
        self.screenName = screenName
        _layoutRaw = AppStorage(wrappedValue: (standard ?? original).rawValue, design.layoutKey)
        _sectionsRaw = AppStorage(wrappedValue: "", design.sectionsKey)
        _look = AppStorage(wrappedValue: "app", design.lookKey)
    }

    private var deviceName: String {
        switch InboxDesign.deviceKey { case "phone": "iPhone"; case "pad": "iPad"; default: "Mac" }
    }

    var body: some View {
        Group {
            Section {
                ForEach(Array(L.allCases)) { l in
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
            } header: { Text("Layout") } footer: { Text("This \(deviceName) keeps its own layout.") }

            Section {
                ForEach(list.map { $0.0 }) { s in
                    Toggle(isOn: Binding(get: { list.first(where: { $0.0 == s })?.1 ?? false },
                                         set: { on in if let i = list.firstIndex(where: { $0.0 == s }) { list[i].1 = on; save() } })) {
                        Label(s.title, systemImage: s.icon)
                    }
                }
                .onMove { from, to in list.move(fromOffsets: from, toOffset: to); save() }
            } header: {
                HStack {
                    Text("Sections")
                    Spacer()
                    EditButton().font(.caption.weight(.semibold)).textCase(nil)      // shows the handles to reorder
                }
            } footer: { Text(sectionsFooter) }

            Section("Look") {
                Picker("Look", selection: $look) {
                    Text("App look").tag("app"); Text("Paper").tag("paper"); Text("Night").tag("night"); Text("Clean").tag("clean")
                }.pickerStyle(.segmented)
                NauticalNamesToggle()
            }

            if showReset {
                Section {
                    Button("Reset to the original \(screenName)", role: .destructive) {
                        layoutRaw = original.rawValue; sectionsRaw = ""; look = "app"
                        list = ScreenDesign.sections("", off: sectionsOff)
                    }
                }
            }
        }
        .onAppear { list = ScreenDesign.sections(sectionsRaw, off: sectionsOff) }
    }

    private func save() { sectionsRaw = ScreenDesign.encode(list) }
}

/// One settings page per screen: the layouts, the sections (on, off, order) and the look.
struct ScreenDesignSettings<L: DesignOption, S: DesignOption>: View {
    let screenName: String
    let design: ScreenDesign
    let original: L
    var sectionsOff: Set<S> = []
    var sectionsFooter: String? = nil

    init(screenName: String, design: ScreenDesign, original: L, sectionsOff: Set<S> = [], sectionsFooter: String? = nil) {
        self.screenName = screenName
        self.design = design
        self.original = original
        self.sectionsOff = sectionsOff
        self.sectionsFooter = sectionsFooter
    }

    var body: some View {
        List {
            ScreenDesignControls<L, S>(design: design, original: original, sectionsOff: sectionsOff, sectionsFooter: sectionsFooter,
                                       showReset: true, screenName: screenName)
        }
        .navigationTitle("Customise \(screenName)")
    }
}

/// A layout picker for a screen's own menu.
struct ScreenLayoutPicker<L: DesignOption>: View {
    @Binding var raw: String
    let current: L
    var body: some View {
        Picker(selection: $raw) {
            ForEach(Array(L.allCases)) { l in Label(l.title, systemImage: l.icon).tag(l.rawValue) }
        } label: { Label("Layout: \(current.title)", systemImage: "rectangle.3.group") }
        .pickerStyle(.menu)
    }
}
