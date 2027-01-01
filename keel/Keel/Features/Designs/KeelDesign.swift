import SwiftUI
import UIKit

// Clear day, Time left and Plain words: three designs that run through Today, the running timer, Tasks, Inbox and the calendar.
// Clear day is what a page shows until you pick something else. Every earlier layout is still in the same lists, and
// each page can use a different one.

enum KeelDesign: String, DesignOption {
    case clearDay, timeLeft, plainWords
    var id: String { rawValue }
    var title: String {
        switch self { case .clearDay: "Clear day"; case .timeLeft: "Time left"; case .plainWords: "Plain words" }
    }
    var detail: String {
        switch self {
        case .clearDay: "Your day top to bottom in colored blocks, with the free time showing."
        case .timeLeft: "How long until the next thing, and what fits before it."
        case .plainWords: "What to do, written as a sentence."
        }
    }
    var icon: String {
        switch self { case .clearDay: "calendar.day.timeline.left"; case .timeLeft: "hourglass"; case .plainWords: "text.quote" }
    }

    /// The running timer's own choice ("original" is the ring).
    static var focusKey: String { "focus.design.layout.\(InboxDesign.deviceKey)" }
    static var pageKeys: [String] {
        [ScreenDesign.today.layoutKey, ScreenDesign.tasks.layoutKey, InboxDesign.layoutKey, focusKey, ScreenDesign.calendar.layoutKey]
    }
    /// Puts this design on all five pages of this device.
    @MainActor func useEverywhere() {
        let d = UserDefaults.standard
        // An Inbox showing all your mail in one list stays that way: a look for the app shouldn't sort it back into piles.
        let listed = (d.string(forKey: InboxDesign.layoutKey) ?? InboxLayout.standard.rawValue) == InboxLayout.allMail.rawValue
        for k in Self.pageKeys where !(listed && k == InboxDesign.layoutKey) { UserDefaults.standard.set(rawValue, forKey: k) }
        Haptics.success()
    }
}

/// The pages a design can be changed on.
enum DesignPage: String, Identifiable {
    case today, tasks, inbox
    var id: String { rawValue }
    var title: String { switch self { case .today: "Today"; case .tasks: "Tasks"; case .inbox: "Inbox" } }
    func prefsKey(_ d: KeelDesign) -> String { "design.page.\(d.rawValue).\(rawValue).\(InboxDesign.deviceKey)".lowercased() }
    var savedKey: String { "design.saved.\(rawValue)" }
}

// MARK: - Colors and type

enum DayKind { case task, event, personal, rest }

/// Named colors for backgrounds and blocks, each with a light and a dark version.
enum DesignColor: String, CaseIterable, Identifiable {
    case orange, red, pink, purple, blue, teal, green, lime, yellow, sand, gray
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var solid: Color {
        switch self {
        case .orange: Self.c(0xF26B3A); case .red: Self.c(0xD9483B); case .pink: Self.c(0xE56A9A); case .purple: Self.c(0x8A6BDB)
        case .blue: Self.c(0x4A93E6); case .teal: Self.c(0x2FA6A0); case .green: Self.c(0x3FAE6C); case .lime: Self.c(0xB4DB55)
        case .yellow: Self.c(0xF0C043); case .sand: Self.c(0xD8C39A); case .gray: Self.c(0x9AA1AE)
        }
    }
    static func c(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

struct DesignLook {
    let design: KeelDesign
    let dark: Bool
    var page: Color
    var ink: Color
    var soft: Color
    var card: Color
    var line: Color
    var accent: Color            // the one strong color
    var onAccent: Color          // text on it
    var pale: Color              // a quiet wash of it
    var fill: Color              // what drains
    var face: Font.Design
    // From the block's own settings.
    var tap = "open"
    var hold = "menu"
    var noStart = false
    var noIcon = false
    var count: Int?
    var still = false

    init(_ design: KeelDesign, dark: Bool) {
        self.design = design
        self.dark = dark
        let c = DesignColor.c
        switch design {
        case .clearDay:
            page = dark ? c(0x12151C) : .white; ink = dark ? c(0xF1F3F7) : c(0x1B2130); soft = dark ? c(0xA3AABA) : c(0x5F6676)
            card = dark ? c(0x1C212C) : c(0xF5F6F8); line = dark ? c(0x39414F) : c(0xDADDE3)
            accent = c(0xF26B3A); onAccent = c(0x2B1206); pale = dark ? c(0x3A2117) : c(0xFFE1D3); fill = dark ? c(0x6B351C) : c(0xFFC7AC)
            face = .rounded
        case .timeLeft:
            page = dark ? c(0x10151F) : .white; ink = dark ? c(0xEEF1FB) : c(0x16240A); soft = dark ? c(0xAAB4D6) : c(0x40551F)
            card = dark ? c(0x1A2233) : c(0xF5F6F8); line = dark ? c(0x33406B) : c(0xD5E0BF)
            accent = dark ? c(0xEEF1FB) : c(0x16240A); onAccent = dark ? c(0x10151F) : c(0xF1FBDD)
            pale = dark ? c(0x222C49) : c(0xE4F3BE); fill = dark ? c(0x33406B) : c(0xC5E86C)
            face = .default
        case .plainWords:
            page = dark ? c(0x10192A) : .white; ink = dark ? c(0xF1ECDF) : c(0x1D2B3C); soft = dark ? c(0xA9B0BD) : c(0x5F6470)
            card = dark ? c(0x1A2538) : c(0xF6F6F6); line = dark ? c(0x354157) : c(0xDADADA)
            accent = dark ? c(0xF0A48F) : c(0xB5321F); onAccent = dark ? c(0x2A120B) : c(0xFFF7EE)
            pale = dark ? c(0x39282A) : c(0xF0D9CE); fill = dark ? c(0x39282A) : c(0xF0D9CE)
            face = .serif
        }
    }

    func kind(_ k: DayKind) -> (pale: Color, text: Color, solid: Color) {
        let c = DesignColor.c
        switch k {
        case .task: return dark ? (c(0x3A2117), c(0xFFC9B0), c(0xF26B3A)) : (c(0xFFE1D3), c(0x7A2A0C), c(0xF26B3A))
        case .event: return dark ? (c(0x16273C), c(0xB5D4FB), c(0x4F96E6)) : (c(0xD8E8FB), c(0x123F73), c(0x2F7FD6))
        case .personal: return dark ? (c(0x163021), c(0xAEE0C2), c(0x3FAE74)) : (c(0xD9F0E2), c(0x12492D), c(0x2F9B62))
        case .rest: return dark ? (c(0x272040), c(0xD3C6FA), c(0x9175DE)) : (c(0xE9E2FA), c(0x432A80), c(0x7F5FD0))
        }
    }

    func font(_ s: Font.TextStyle, _ w: Font.Weight = .regular) -> Font { .system(s, design: face, weight: w) }

    func with(_ p: PagePrefs) -> DesignLook { var l = self; l.apply(p); return l }
    func with(_ b: BlockPrefs) -> DesignLook { var l = self; l.apply(b); return l }

    mutating func apply(_ p: PagePrefs) {
        switch p.font ?? "" {
        case "system": face = .default; case "rounded": face = .rounded; case "serif": face = .serif; case "mono": face = .monospaced
        default: break
        }
        still = p.still == true
        if let b = p.background, let col = DesignColor(rawValue: b) { page = page.mix(with: col.solid, by: dark ? 0.16 : 0.22) }
    }

    mutating func apply(_ b: BlockPrefs) {
        tap = b.tap ?? "open"; hold = b.hold ?? "menu"; noStart = b.noStart == true; noIcon = b.hideIcon == true; count = b.count
        guard let raw = b.color, let col = DesignColor(rawValue: raw) else { return }
        accent = col.solid
        onAccent = DesignColor.c(0x15120E)            // every named color is light enough for dark text
        pale = page.mix(with: col.solid, by: dark ? 0.24 : 0.28)
        fill = page.mix(with: col.solid, by: dark ? 0.4 : 0.55)
    }
}

/// Whether a page is dark right now: with your system, or from the evening on.
enum DesignNight {
    static func isDark(_ p: PagePrefs, _ d: KeelDesign, system: Bool, now: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: now)
        switch p.night ?? (d == .clearDay ? "system" : "evening") {
        case "never": return false
        case "evening": return system || hour >= 19 || hour < 5
        default: return system
        }
    }
}

// MARK: - Page background

/// A photo you chose for a page. Kept on this device only.
@MainActor enum DesignPhoto {
    private static var cache: [String: UIImage] = [:]
    static func url(_ page: DesignPage) -> URL {
        URL.applicationSupportDirectory.appending(path: "design-\(page.rawValue).jpg")
    }
    static func image(_ page: DesignPage) -> UIImage? {
        if let i = cache[page.rawValue] { return i }
        guard let i = UIImage(contentsOfFile: url(page).path(percentEncoded: false)) else { return nil }
        cache[page.rawValue] = i
        return i
    }
    /// Shrunk to a screen's size, so scrolling over it stays smooth.
    static func save(_ data: Data, page: DesignPage) -> Bool {
        guard let full = UIImage(data: data), full.size.width > 0, full.size.height > 0 else { return false }
        let scale = min(1, 1800 / max(full.size.width, full.size.height))
        let size = CGSize(width: full.size.width * scale, height: full.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in full.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpg = small.jpegData(compressionQuality: 0.82) else { return false }
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        do { try jpg.write(to: url(page), options: .atomic) } catch { return false }
        cache[page.rawValue] = small
        return true
    }
    static func remove(_ page: DesignPage) {
        cache[page.rawValue] = nil
        try? FileManager.default.removeItem(at: url(page))
    }
}

/// Behind a whole page: its color or photo, and light or dark.
struct DesignPageBackground: ViewModifier {
    let design: KeelDesign
    let page: DesignPage
    @AppStorage private var raw: String
    @Environment(\.colorScheme) private var scheme

    init(design: KeelDesign, page: DesignPage) {
        self.design = design
        self.page = page
        _raw = AppStorage(wrappedValue: "", page.prefsKey(design))
    }

    func body(content: Content) -> some View {
        let p = PagePrefs.decode(raw)
        let dark = DesignNight.isDark(p, design, system: scheme == .dark)
        let look = DesignLook(design, dark: dark).with(p)
        return content
            .scrollContentBackground(.hidden)
            .background { backdrop(p, look).ignoresSafeArea() }
            .environment(\.colorScheme, dark ? .dark : .light)
    }

    @ViewBuilder private func backdrop(_ p: PagePrefs, _ look: DesignLook) -> some View {
        if p.background == "photo", let img = DesignPhoto.image(page) {
            Color.clear
                .overlay { Image(uiImage: img).resizable().scaledToFill() }
                .overlay { look.page.opacity(look.dark ? 0.62 : 0.72) }      // keeps the words readable over any photo
                .clipped()
        } else {
            look.page
        }
    }
}

/// The page color for whichever layout is on: one of the three designs, or an earlier layout's look.
struct DesignPageLook: ViewModifier {
    let design: KeelDesign?
    let page: DesignPage
    let look: String
    let harbour: Bool
    func body(content: Content) -> some View {
        if let design { content.modifier(DesignPageBackground(design: design, page: page)) }
        else { content.designBackground(look, harbour: harbour) }
    }
}

// MARK: - Choosing a design

/// Three small pictures of the designs: tap one to use it on every page. Used at the top of Customize Keel and in each
/// page's own settings.
struct KeelDesignSection: View {
    @AppStorage(ScreenDesign.today.layoutKey) private var today = TodayLayout.standard.rawValue
    @AppStorage(ScreenDesign.tasks.layoutKey) private var tasks = TasksLayout.standard.rawValue
    @AppStorage(InboxDesign.layoutKey) private var inbox = InboxLayout.standard.rawValue
    @AppStorage(KeelDesign.focusKey) private var focus = KeelDesign.clearDay.rawValue
    @AppStorage(ScreenDesign.calendar.layoutKey) private var calendar = CalendarLayout.standard.rawValue

    private func everywhere(_ d: KeelDesign) -> Bool {
        [today, tasks, focus, calendar].allSatisfy { $0 == d.rawValue } && (inbox == d.rawValue || inbox == InboxLayout.allMail.rawValue)
    }

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                ForEach(KeelDesign.allCases) { d in
                    Button { d.useEverywhere() } label: { tile(d) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(d.title). \(d.detail)")
                        .accessibilityAddTraits(everywhere(d) ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        } header: { Text("Design for the whole app") } footer: {
            Text("Sets Today, Tasks, Inbox, the calendar and the running timer together (an Inbox set to All mail stays one list). You can still give any page a different layout in its own settings.")
        }
    }

    private func tile(_ d: KeelDesign) -> some View {
        let on = everywhere(d)
        return VStack(spacing: 6) {
            DesignThumb(design: d).frame(height: 116)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? DS.Palette.accent : Color.primary.opacity(0.15), lineWidth: on ? 2.5 : 1))
            HStack(spacing: 4) {
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Palette.accent) }
                Text(d.title).fontWeight(on ? .semibold : .regular)
            }
            .font(.caption).foregroundStyle(DS.Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

/// "Edit page" in a page's settings: goes to the page with editing on.
struct EditPageRow: View {
    let page: DesignPage
    let design: KeelDesign
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Section {
            Button {
                dismiss()
                AppRouter.shared.showSettings = false
                switch page { case .today: AppRouter.shared.tab = .today; case .tasks: AppRouter.shared.tab = .tasks; case .inbox: AppRouter.shared.tab = .inbox }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))      // after the settings have gone
                    DesignEditor.shared.begin(page)
                }
            } label: { Label("Edit the \(page.title) page", systemImage: "slider.horizontal.3") }
        } footer: { Text("Move, resize, restyle, add or remove anything on it. You can also hold the title at the top of the page.") }
    }
}

/// A small drawing of a design.
struct DesignThumb: View {
    let design: KeelDesign
    var body: some View {
        let look = DesignLook(design, dark: false)
        ZStack(alignment: .topLeading) {
            look.page
            switch design {
            case .clearDay: clear(look)
            case .timeLeft: time(look)
            case .plainWords: words(look)
            }
        }
        .accessibilityHidden(true)
    }
    private func bar(_ c: Color, _ h: CGFloat, _ w: CGFloat? = nil) -> some View {
        RoundedRectangle(cornerRadius: min(5, h / 2)).fill(c).frame(width: w, height: h)
    }
    private func clear(_ l: DesignLook) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            bar(l.ink, 6, 38)
            bar(l.accent, 30)
            bar(l.kind(.event).pale, 20)
            RoundedRectangle(cornerRadius: 5).strokeBorder(l.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(height: 14)
            bar(l.kind(.personal).pale, 16)
        }
        .padding(9)
    }
    private func time(_ l: DesignLook) -> some View {
        ZStack(alignment: .bottomLeading) {
            l.fill.padding(.top, 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "40").font(.system(size: 36, weight: .bold)).foregroundStyle(l.ink)
                bar(l.accent, 5, 60); bar(l.accent.opacity(0.6), 5, 42); bar(l.accent.opacity(0.35), 5, 24)
            }
            .padding(9)
        }
    }
    private func words(_ l: DesignLook) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            bar(l.ink, 7); bar(l.ink, 7, 62); bar(l.ink, 7, 44)
            bar(l.accent, 14, 40).padding(.top, 3)
            bar(l.line, 3); bar(l.line, 3)
        }
        .padding(10)
    }
}
