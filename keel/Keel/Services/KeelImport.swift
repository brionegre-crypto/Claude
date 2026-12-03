import SwiftUI
import SwiftData

// MARK: - "Add to Keel" links
//
// A link carries a whole checklist (title, steps, and how to keep it): com.keel.app://add?c=<data>. Tap it on your
// iPhone and Keel shows what's in it and asks before adding anything. Claude (or Keel itself, from Make a checklist)
// can make these links, so new checklists, routines and theme days arrive without a new version of the app.
// Nothing is fetched from anywhere: the link holds everything, and nothing is added until you tap Add.

struct KeelImport: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case note, task, routine, theme
        var id: String { rawValue }
        var label: String {
            switch self {
            case .note: "A checklist page in Notes"; case .task: "One task with these steps"
            case .routine: "A routine"; case .theme: "A theme day"
            }
        }
    }
    var v = 1
    var t: String                 // title
    var i: [String]               // items
    var k: Kind = .note           // suggested way to keep it
    var d: [Int]? = nil           // weekdays for a theme day or routine (1 = Sunday)
    var id: String { t + "\(i.count)" }

    static let maxItems = 200

    /// The link for a checklist.
    static func link(_ d: ChecklistDraft, kind: Kind, days: [Int]? = nil) -> URL {
        let payload = KeelImport(t: d.title, i: d.items, k: kind, d: days)
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        let b64 = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return URL(string: "com.keel.app://add?c=\(b64)")!
    }

    /// Reads a link (anything malformed or oversized is refused).
    static func parse(_ url: URL) -> KeelImport? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "c" })?.value,
              c.count < 60_000 else { return nil }
        var b = c.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let data = Data(base64Encoded: b), var p = try? JSONDecoder().decode(KeelImport.self, from: data) else { return nil }
        p.t = String(p.t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        p.i = p.i.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)) }.filter { !$0.isEmpty }.prefix(maxItems).map { $0 }
        p.d = p.d?.filter { (1...7).contains($0) }
        guard !p.t.isEmpty || !p.i.isEmpty else { return nil }
        if p.t.isEmpty { p.t = "Checklist" }
        return p
    }

    @MainActor func add(as kind: Kind, days: [Int]?, ctx: ModelContext) -> String {
        let draft = ChecklistDraft(title: t, items: i)
        switch kind {
        case .note: let n = ChecklistSave.asNote(draft, ctx: ctx); return "Added “\(n.title)” to Notes."
        case .task: _ = ChecklistSave.asTask(draft, due: Calendar.current.startOfDay(for: Date()), ctx: ctx); return "Added “\(t)” to today, with \(i.count) steps."
        case .routine: _ = ChecklistSave.asRoutine(draft, days: days, theme: false); return "Added the “\(t)” routine."
        case .theme:
            _ = ChecklistSave.asRoutine(draft, days: days ?? [Calendar.current.component(.weekday, from: Date())], theme: true)
            return "Added “\(t)” as a theme day."
        }
    }
}

/// Shown when an "Add to Keel" link is opened: what's in it, how to keep it, then Add.
struct KeelImportSheet: View {
    let item: KeelImport
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var kind: KeelImport.Kind = .note
    @State private var day = Calendar.current.component(.weekday, from: Date())
    @State private var done: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(item.t).font(DS.Font.headline)
                    ForEach(Array(item.i.prefix(40).enumerated()), id: \.offset) { _, s in Label(s, systemImage: "square").foregroundStyle(DS.Palette.ink) }
                    if item.i.count > 40 { Text("and \(item.i.count - 40) more").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                } header: { Text("Someone sent you a checklist") } footer: { Text("Nothing is added until you tap Add.") }
                Section("Keep it as") {
                    Picker("Keep it as", selection: $kind) { ForEach(KeelImport.Kind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.inline).labelsHidden()
                    if kind == .theme {
                        Picker("Every", selection: $day) { ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) } }
                    }
                }
                if let done { Section { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(DS.Palette.calm) } }
            }
            .navigationTitle("Add to Keel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(done == nil ? "Cancel" : "Done") { dismiss() } }
                if done == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            done = item.add(as: kind, days: kind == .theme ? [day] : item.d, ctx: ctx)
                            Haptics.success()
                        }
                    }
                }
            }
            .onAppear {
                kind = item.k
                if let d = item.d?.first { day = d }
            }
        }
    }
}
