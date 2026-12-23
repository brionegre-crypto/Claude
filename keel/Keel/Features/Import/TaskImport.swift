import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - Bring tasks from Todoist, TickTick, Things, or any list you can copy
//
// Todoist and TickTick save CSV files. Things has no export, but copying to-dos on a Mac gives plain text, which
// pastes straight in. Reading is separate from saving, so you see what was found first.

struct ImportedTask: Equatable, Identifiable {
    var id = UUID()
    var title: String
    var notes = ""
    var due: Date?
    var priority = TaskPriority.none
    var list: String?
    var tags: [String] = []
    var done = false
    var repeats: Recurrence?
    var steps: [String] = []
    var doneSteps: Set<Int> = []
}

enum TaskImport {
    enum Source: String { case todoist = "Todoist", tickTick = "TickTick", text = "a list", csv = "a CSV file" }

    static func read(_ text: String, fileName: String = "", now: Date = Date()) -> (source: Source, tasks: [ImportedTask]) {
        let rows = Importer.parseCSV(text)
        func norm(_ r: [String]) -> [String] { r.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) } }
        if let first = rows.first.map(norm), first.contains("type"), first.contains("content"), first.contains("indent") {
            return (.todoist, todoist(rows, header: first, list: listName(fileName), now: now))
        }
        // TickTick puts a few lines about the export above its header.
        if let i = rows.prefix(12).firstIndex(where: { let h = norm($0); return h.contains("list name") && h.contains("title") }) {
            return (.tickTick, tickTick(Array(rows[i...]), header: norm(rows[i])))
        }
        return (.text, plain(text, now: now))
    }

    /// Todoist names each file after its project: "Groceries [2203306141].csv".
    static func listName(_ file: String) -> String? {
        let stem = file.replacingOccurrences(of: #"\.csv$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s*\[\d+\]$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return stem.isEmpty ? nil : stem
    }

    // MARK: Todoist

    static func todoist(_ rows: [[String]], header: [String], list: String?, now: Date) -> [ImportedTask] {
        var out: [ImportedTask] = []
        func v(_ r: [String], _ name: String) -> String {
            guard let i = header.firstIndex(of: name), i < r.count else { return "" }
            return r[i].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for r in rows.dropFirst() {
            let content = v(r, "content")
            guard !content.isEmpty else { continue }
            switch v(r, "type").lowercased() {
            case "note":                                    // a comment on the task above it
                if let last = out.indices.last { out[last].notes += (out[last].notes.isEmpty ? "" : "\n") + content }
            case "task":
                let (title, tags) = labels(content)
                var t = ImportedTask(title: title, notes: v(r, "description"), list: list, tags: tags)
                // In these files 1 is Todoist's red "Priority 1" and 4 is an ordinary task.
                switch v(r, "priority") { case "1": t.priority = .high; case "2": t.priority = .medium; case "3": t.priority = .low; default: break }
                let when = v(r, "date")
                t.repeats = repeatRule(when)
                t.due = dueDate(when, repeats: t.repeats, now: now)
                let nested = (Int(v(r, "indent")) ?? 1) > 1
                if nested, t.due == nil, t.notes.isEmpty, let parent = out.indices.last { out[parent].steps.append(t.title) } else { out.append(t) }
            default: break                                  // sections, blank rows
            }
        }
        return out
    }

    /// "Buy milk @errands @quick" → ("Buy milk", ["errands", "quick"]). Email addresses are left alone.
    static func labels(_ s: String) -> (String, [String]) {
        var words: [Substring] = [], tags: [String] = []
        for w in s.split(separator: " ") {
            if w.first == "@", w.count > 1 { tags.append(String(w.dropFirst())) } else { words.append(w) }
        }
        return words.isEmpty ? (s, []) : (words.joined(separator: " "), tags)
    }

    private static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// "every day", "every 2 weeks", "every mon, thu", "every weekday", "every! month"…
    static func repeatRule(_ s: String) -> Recurrence? {
        let t = s.lowercased()
        guard let r = t.range(of: #"^(every!?|ev!?|daily|weekly|monthly|yearly)(?=\s|$)"#, options: .regularExpression) else { return nil }
        let head = String(t[r]), rest = String(t[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "! "))
        var rule: Recurrence?
        switch head {
        case "daily": rule = Recurrence(frequency: .daily)
        case "weekly": rule = Recurrence(frequency: .weekly)
        case "monthly": rule = Recurrence(frequency: .monthly)
        case "yearly": rule = Recurrence(frequency: .yearly)
        default:
            if rest.hasPrefix("weekday") || rest.hasPrefix("workday") { rule = .weekdaysOnly } else {
                let words = rest.split(whereSeparator: { " ,".contains($0) }).map(String.init)
                var n = 1, i = 0
                if let w = words.first { if let k = Int(w) { n = max(1, k); i = 1 } else if w == "other" { n = 2; i = 1 } }
                let unit = i < words.count ? words[i] : ""
                if unit.hasPrefix("day") || unit == "morning" || unit == "evening" || unit == "night" { rule = Recurrence(frequency: .daily, interval: n) }
                else if unit.hasPrefix("week"), !unit.hasPrefix("weekend") { rule = Recurrence(frequency: .weekly, interval: n) }
                else if unit.hasPrefix("weekend") { rule = Recurrence(frequency: .weekly, interval: n, weekdays: [1, 7]) }
                else if unit.hasPrefix("month"), unit.count <= 6 { rule = Recurrence(frequency: .monthly, interval: n) }
                else if unit.hasPrefix("year") { rule = Recurrence(frequency: .yearly, interval: n) }
                else {
                    var days: [Int] = []
                    for w in words[min(i, words.count)...] {
                        if w == "and" { continue }
                        guard w.count >= 3, let d = dayNames.firstIndex(where: { w.hasPrefix($0) }) else { break }
                        days.append(d + 1)
                    }
                    if !days.isEmpty { rule = Recurrence(frequency: .weekly, interval: n, weekdays: days.sorted()) }
                    // "every 15th" or "every 1st"
                    else if unit.range(of: #"^\d+(st|nd|rd|th)$"#, options: .regularExpression) != nil { rule = Recurrence(frequency: .monthly) }
                }
            }
        }
        if head.hasSuffix("!") { rule?.fromCompletion = true }
        return rule
    }

    static func dueDate(_ s: String, repeats: Recurrence?, now: Date) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if let d = isoDate(t) { return d }
        let cal = Calendar.current
        let time = clock(t)
        func at(_ day: Date) -> Date { time.flatMap { cal.date(bySettingHour: $0.0, minute: $0.1, second: 0, of: day) } ?? cal.startOfDay(for: day) }
        guard let repeats else {
            let found = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue))?
                .firstMatch(in: t, range: NSRange(t.startIndex..., in: t))?.date
            return found.map(at)                            // the detector says noon when no time is given
        }
        let today = cal.startOfDay(for: now)
        if let m = t.range(of: #"\b\d{1,2}(st|nd|rd|th)\b"#, options: .regularExpression), repeats.frequency == .monthly, let day = Int(t[m].dropLast(2)) {
            return cal.nextDate(after: today.addingTimeInterval(-1), matching: DateComponents(day: day), matchingPolicy: .nextTime).map(at)
        }
        if repeats.weekdays.isEmpty { return at(today) }
        for i in 0..<7 {
            if let d = cal.date(byAdding: .day, value: i, to: today), repeats.weekdays.contains(cal.component(.weekday, from: d)) { return at(d) }
        }
        return at(today)
    }

    /// "9am", "at 17:30", "9:15 pm" anywhere in the text.
    static func clock(_ s: String) -> (Int, Int)? {
        let pattern = #"(?:\b|at )(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b|\b(\d{1,2}):(\d{2})\b"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: s).map { String(s[$0]) } }
        if let h = g(4).flatMap({ Int($0) }), let mm = g(5).flatMap({ Int($0) }) { return h < 24 && mm < 60 ? (h, mm) : nil }
        guard var h = g(1).flatMap({ Int($0) }), h >= 1, h <= 12 else { return nil }
        let mm = g(2).flatMap { Int($0) } ?? 0
        if g(3)?.lowercased() == "pm" { h = h == 12 ? 12 : h + 12 } else if h == 12 { h = 0 }
        return mm < 60 ? (h, mm) : nil
    }

    // MARK: TickTick

    static func tickTick(_ rows: [[String]], header: [String]) -> [ImportedTask] {
        var out: [ImportedTask] = [], byId: [String: Int] = [:], parents: [(child: Int, parent: String)] = []
        func v(_ r: [String], _ name: String) -> String {
            guard let i = header.firstIndex(of: name), i < r.count else { return "" }
            return r[i].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for r in rows.dropFirst() {
            let title = v(r, "title")
            guard !title.isEmpty, v(r, "kind").lowercased() != "note" else { continue }
            var t = ImportedTask(title: title, list: v(r, "list name").isEmpty ? nil : v(r, "list name"))
            var notes: [String] = []
            for line in v(r, "content").components(separatedBy: .newlines) {
                let l = line.trimmingCharacters(in: .whitespaces)
                if l.hasPrefix("▫") || l.hasPrefix("▪") {
                    if l.hasPrefix("▪") { t.doneSteps.insert(t.steps.count) }
                    t.steps.append(String(l.dropFirst()).trimmingCharacters(in: .whitespaces))
                } else if !l.isEmpty { notes.append(l) }
            }
            t.notes = notes.joined(separator: "\n")
            t.tags = v(r, "tags").split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " #")) }.filter { !$0.isEmpty }
            switch v(r, "priority") { case "5": t.priority = .high; case "3": t.priority = .medium; case "1": t.priority = .low; default: break }
            t.done = ["1", "2"].contains(v(r, "status"))
            let due = isoDate(v(r, "due date")) ?? isoDate(v(r, "start date"))
            t.due = v(r, "is all day").lowercased() == "true" ? due.map { Calendar.current.startOfDay(for: $0) } : due
            t.repeats = rrule(v(r, "repeat"))
            if !v(r, "taskid").isEmpty { byId[v(r, "taskid")] = out.count }
            if !v(r, "parentid").isEmpty { parents.append((out.count, v(r, "parentid"))) }
            out.append(t)
        }
        // Simple subtasks become steps of their parent; ones with their own date or notes stay tasks.
        var folded = Set<Int>()
        for (child, id) in parents {
            guard let p = byId[id], p != child, !folded.contains(p) else { continue }
            let c = out[child]
            guard c.due == nil, c.notes.isEmpty, c.steps.isEmpty, !parents.contains(where: { byId[$0.parent] == child }) else { continue }
            if c.done { out[p].doneSteps.insert(out[p].steps.count) }
            out[p].steps.append(c.title)
            folded.insert(child)
        }
        return out.enumerated().filter { !folded.contains($0.offset) }.map(\.element)
    }

    /// "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH"
    static func rrule(_ s: String) -> Recurrence? {
        var parts: [String: String] = [:]
        for p in s.uppercased().replacingOccurrences(of: "RRULE:", with: "").split(separator: ";") {
            let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { parts[kv[0]] = kv[1] }
        }
        guard let f = parts["FREQ"], let freq = Recurrence.Frequency(rawValue: f.lowercased()) else { return nil }
        var r = Recurrence(frequency: freq, interval: max(1, Int(parts["INTERVAL"] ?? "1") ?? 1))
        let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        if freq == .weekly { r.weekdays = (parts["BYDAY"] ?? "").split(separator: ",").compactMap { d in codes.firstIndex(of: String(d.suffix(2))).map { $0 + 1 } } }
        return r
    }

    static func isoDate(_ s: String) -> Date? {
        guard s.count >= 10 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    // MARK: Plain text (Things, Notes, a message…)

    /// One task per line. Checkboxes, bullets and numbers are understood; indented lines become steps, and a line
    /// ending in a colon starts a list.
    static func plain(_ text: String, now: Date) -> [ImportedTask] {
        var out: [ImportedTask] = [], list: String?
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let indented = raw.hasPrefix("\t") || raw.hasPrefix("  ")
            var l = raw.trimmingCharacters(in: .whitespaces), done = false
            guard !l.isEmpty else { continue }
            if l.hasSuffix(":"), !indented, l.count <= 60 { list = String(l.dropLast()); continue }
            if let r = l.range(of: #"^([-*•]\s*)?\[( |x|X)?\]\s*"#, options: .regularExpression) {
                done = l[r].lowercased().contains("x"); l = String(l[r.upperBound...])
            } else if let r = l.range(of: #"^([-*•–]|\d+[.)])\s+"#, options: .regularExpression) { l = String(l[r.upperBound...]) }
            guard !l.isEmpty else { continue }
            if indented, let i = out.indices.last {
                if done { out[i].doneSteps.insert(out[i].steps.count) }
                out[i].steps.append(l)
            } else {
                out.append(ImportedTask(title: l, list: list, done: done))
            }
        }
        return out
    }

    // MARK: Saving

    /// Adds them, skipping open tasks you already have in the same list. Returns the new tasks' ids, for Undo.
    @MainActor static func save(_ found: [ImportedTask], includeDone: Bool, ctx: ModelContext) async -> (added: [UUID], skipped: Int) {
        func key(_ title: String, _ list: String) -> String { title.lowercased() + "|" + list.lowercased() }
        let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        var have = Set(open.map { key($0.title, $0.listName) })
        var added: [UUID] = [], skipped = 0
        for (i, f) in found.enumerated() where includeDone || !f.done {
            let list = f.list ?? "Inbox"
            if !f.done, !have.insert(key(f.title, list)).inserted { skipped += 1; continue }
            let t = TaskItem(title: f.title, dueDate: f.due, priority: f.priority)
            t.notes = f.notes
            t.listName = list
            t.tags = f.tags
            t.recurrence = f.due == nil ? nil : f.repeats
            t.microSteps = f.steps.enumerated().map { MicroStep(text: $0.element, minutes: 5, done: f.doneSteps.contains($0.offset)) }
            if f.done { t.isDone = true; t.completedAt = f.due ?? Date() }
            ctx.insert(t)
            if !f.done { try? CalendarService.shared.push(t) }
            added.append(t.id)
            if i % 25 == 24 { await Task.yield() }          // keep the screen moving during a big import
        }
        try? ctx.save()
        return (added, skipped)
    }

    @MainActor static func undo(_ ids: [UUID], ctx: ModelContext) {
        let gone = Set(ids)
        for t in (try? ctx.fetch(FetchDescriptor<TaskItem>())) ?? [] where gone.contains(t.id) {
            CalendarService.shared.removeReminder(for: t)
            ctx.delete(t)
        }
        try? ctx.save()
    }
}

struct TaskImportView: View {
    @Environment(\.modelContext) private var ctx
    @State private var picking = false
    @State private var pasted = ""
    @State private var found: [ImportedTask] = []
    @State private var source: TaskImport.Source?
    @State private var includeDone = false
    @State private var saving = false
    @State private var added: [UUID] = []
    @State private var result: String?

    var body: some View {
        List {
            if let result {
                Section {
                    Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(DS.Palette.calm)
                    if !added.isEmpty {
                        Button("Undo this import", role: .destructive) { TaskImport.undo(added, ctx: ctx); added = []; self.result = "Import undone." }
                    }
                }
            }
            if found.isEmpty { choose } else { preview }
        }
        .navigationTitle("Bring your tasks")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .zip], allowsMultipleSelection: true) { res in
            if case .success(let urls) = res { Task { await open(urls) } }
        }
    }

    @ViewBuilder private var choose: some View {
        Section {
            Button("Choose files", systemImage: "folder") { result = nil; picking = true }
        } footer: {
            Text("Todoist: Settings → Backups, then download one, or export a project as CSV.\nTickTick: on the web, Settings → Account → Generate Backup.\nLists, dates, repeats, priorities, tags and subtasks come across.")
        }
        Section {
            TextField("Paste your tasks, one per line", text: $pasted, axis: .vertical).lineLimit(4...12)
            Button("Read this list") { result = nil; show(TaskImport.read(pasted)) }.disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: { Text("Things, or any list") } footer: {
            Text("In Things on your Mac, select your to-dos and copy them, then paste here. Indented lines become steps, and a line ending in a colon starts a new list.")
        }
        Section { NavigationLink("Another app's CSV") { LazyView(TaskCSVImportView()) } }
    }

    @ViewBuilder private var preview: some View {
        let open = found.filter { !$0.done }, done = found.count - open.count
        Section {
            Text("Found \(found.count) task\(found.count == 1 ? "" : "s") from \(source?.rawValue ?? "your file")").font(.headline)
            if done > 0 { Toggle("Include \(done) finished", isOn: $includeDone) }
            Button(saving ? "Adding…" : "Add to Keel") { Task { await save() } }.disabled(saving || (open.isEmpty && !includeDone))
            Button("Cancel", role: .cancel) { found = [] }
        }
        Section("First few") {
            ForEach(open.prefix(12)) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title)
                    Text(detail(t)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        }
    }

    private func detail(_ t: ImportedTask) -> String {
        var s = [t.list ?? "Inbox"]
        if let d = t.due { s.append(d.formatted(date: .abbreviated, time: .omitted)) }
        if let r = t.repeats { s.append(r.label) }
        if !t.steps.isEmpty { s.append("\(t.steps.count) step\(t.steps.count == 1 ? "" : "s")") }
        return s.joined(separator: " · ")
    }

    private func show(_ r: (source: TaskImport.Source, tasks: [ImportedTask])) {
        found = r.tasks; source = r.source
        if r.tasks.isEmpty { result = "No tasks found in that." }
    }

    private func open(_ urls: [URL]) async {
        var all: [ImportedTask] = [], from: TaskImport.Source = .text
        for u in urls {
            if u.pathExtension.lowercased() == "zip" {
                let a = ImportArchive(urls: [u])
                for p in a.paths where p.lowercased().hasSuffix(".csv") {
                    guard let t = a.text(p) else { continue }
                    let r = TaskImport.read(t, fileName: (p as NSString).lastPathComponent)
                    all += r.tasks; from = r.source
                }
            } else if let t = Importer.read(u) {
                let r = TaskImport.read(t, fileName: u.lastPathComponent)
                all += r.tasks; from = r.source
            }
        }
        show((from, all))
    }

    private func save() async {
        saving = true
        let r = await TaskImport.save(found, includeDone: includeDone, ctx: ctx)
        saving = false; found = []; pasted = ""; added = r.added
        result = "Added \(r.added.count) task\(r.added.count == 1 ? "" : "s")." + (r.skipped > 0 ? " Skipped \(r.skipped) you already had." : "")
        Haptics.success()
    }
}
