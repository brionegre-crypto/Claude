import SwiftUI
import SwiftData
import FoundationModels

// MARK: - "I need to clean out my shed" → a checklist
//
// Say or type the job; the Captain writes the steps (on this iPhone with Apple Intelligence; a built-in starter
// list for common jobs without it). Edit them, then keep them the way that suits the job: a checklist page, one
// task with its steps (one stop on the Voyage, not twelve), a routine, or a theme day. Print it, or send it as a link.

struct ChecklistDraft: Codable, Hashable, Identifiable {
    var id: String { title + "\u{1}" + items.joined(separator: "\u{1}") }
    var title: String
    var items: [String]
    var minutes: [Int]? = nil        // per item, when the text said ("Shower 10 min")
    var startMinute: Int? = nil      // the first clock time in the text ("6:30 wake up"), minutes after midnight
    var fromYou: Bool? = nil         // the steps are yours (read from your text), not written by the Captain
}

@MainActor
enum ChecklistAI {
    @Generable
    struct Out {
        @Guide(description: "A short title for the job, like 'Clean out the shed'") var title: String
        @Guide(description: "The steps in the order to do them, each one short and concrete, starting with a verb", .count(4...16)) var steps: [String]
    }

    static func make(_ request: String) async -> ChecklistDraft {
        let ask = request.trimmingCharacters(in: .whitespacesAndNewlines)
        // Your own list (pasted or typed line by line): keep your steps exactly, just tidied.
        if let mine = ChecklistText.read(ask) { return mine }
        // A paragraph describing what you do ("I wake up at 6, drink water, then pray…"): pull out your steps, add none.
        if ask.count > 90 || ask.lowercased().contains(" then ") {
            if let mine = await ChecklistText.extract(ask) { return mine }
        }
        if case .available = SystemLanguageModel.default.availability {
            let s = LanguageModelSession(instructions: """
            You turn a job someone needs to do into a practical checklist for someone with ADHD: small concrete steps \
            in the order they'd do them, each starting with a verb, no step longer than about 15 minutes, nothing vague. \
            Include gathering what's needed first and putting things away at the end. 5 to 14 steps.
            """)
            if let out = try? await s.respond(to: ask, generating: Out.self).content, !out.steps.isEmpty {
                return ChecklistDraft(title: out.title.isEmpty ? title(from: ask) : out.title,
                                      items: out.steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            }
        }
        return starter(for: ask)
    }

    /// "I need to clean out my shed" → "Clean out my shed".
    static func title(from s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for p in ["i need to ", "i have to ", "i've got to ", "i gotta ", "i want to ", "help me ", "make a checklist for ", "checklist for ", "remind me to "] {
            if t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        }
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// Without Apple Intelligence: good starter lists for common jobs, else a gentle generic plan.
    static func starter(for request: String) -> ChecklistDraft {
        let low = request.lowercased()
        let t = title(from: request)
        let library: [(keys: [String], steps: [String])] = [
            (["shed", "garage", "attic", "basement", "storage"], ["Get bins or bags for keep, donate and trash", "Clear a space outside to sort", "Take everything off one shelf or corner", "Sort it into keep, donate and trash", "Repeat shelf by shelf", "Sweep and wipe down the empty space", "Check for leaks, pests or damage", "Put the keep items back, most-used in front", "Bag the trash and take it out", "Load the donations in the car"]),
            (["bathroom"], ["Clear the counters and put things away", "Spray the toilet, sink and tub and let it sit", "Scrub and disinfect the toilet", "Clean the sink and faucet", "Scrub the tub or shower", "Wipe the mirror", "Swap towels and bath mat", "Empty the trash", "Sweep and mop the floor"]),
            (["kitchen"], ["Load or unload the dishwasher", "Wash anything left in the sink", "Clear and wipe the counters", "Wipe the stovetop and microwave", "Toss old food from the fridge", "Take out trash and recycling", "Sweep and mop the floor"]),
            (["living room", "lounge", "family room"], ["Pick up and put away anything out of place", "Fold blankets and fluff cushions", "Dust surfaces and the TV stand", "Wipe light switches and remotes", "Vacuum the floor and under cushions", "Empty the trash"]),
            (["bedroom"], ["Make the bed", "Put clothes away or in the hamper", "Clear the nightstand", "Dust surfaces", "Vacuum the floor", "Take out cups and trash"]),
            (["laundry"], ["Gather all the laundry", "Sort lights, darks and towels", "Start the first load", "Move it to the dryer and start the next", "Fold straight out of the dryer", "Put everything away"]),
            (["move", "moving"], ["Book the movers or truck", "Get boxes, tape and markers", "Pack one room at a time, labelled", "Change your address", "Set up utilities at the new place", "Pack an essentials box for the first night", "Clean the old place", "Hand over the keys"]),
            (["trip", "travel", "vacation", "pack"], ["Check the weather where you're going", "Lay out clothes for each day", "Pack toiletries and medications", "Pack chargers and devices", "Print or save tickets and bookings", "Arrange pets and mail", "Take out trash and empty the fridge", "Lock up and set the thermostat"]),
            (["work", "ready for work"], ["Shower and get dressed", "Take your meds", "Eat breakfast", "Pack lunch, laptop and charger", "Check today's first meeting", "Keys, wallet, phone", "Out the door"]),
            (["kids", "school"], ["Wake the kids", "Get them dressed", "Breakfast", "Brush teeth and hair", "Pack lunches and water bottles", "Check backpacks and homework", "Shoes and jackets on", "Out the door"]),
            (["car"], ["Clear out trash and loose items", "Vacuum seats and mats", "Wipe the dashboard and console", "Clean the inside of the windows", "Wash the outside", "Check tire pressure and fluids"]),
            (["yard", "garden", "lawn"], ["Pick up sticks and debris", "Mow the lawn", "Trim the edges", "Pull weeds", "Water the plants", "Put tools away"]),
        ]
        if let hit = library.first(where: { $0.keys.contains { low.contains($0) } }) { return ChecklistDraft(title: t, items: hit.steps) }
        return ChecklistDraft(title: t, items: ["Gather what you need for \(t.lowercased())", "Do the first small piece (5 minutes)", "Do the next piece", "Check what's left", "Finish and put everything away"])
    }
}

/// Reads steps out of text you give the Captain: a pasted list, a note, or a paragraph about your morning.
@MainActor
enum ChecklistText {
    @Generable
    struct Steps {
        @Guide(description: "A short title, like 'Morning routine'") var title: String
        @Guide(description: "The person's own steps in their order, short, each starting with a verb. Only steps they wrote; add nothing.", .count(2...30)) var steps: [String]
        @Guide(description: "The time it starts as HH:mm in 24-hour time, or empty if none is given") var start: String
    }

    /// A list: three or more lines (bullets, numbers, checkboxes, times all fine), or "a, b, c and d" after a colon.
    static func read(_ text: String) -> ChecklistDraft? {
        var lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var title: String?
        if lines.count < 3, let colon = text.firstIndex(of: ":") {
            // "Morning routine: water, meds, shower, dress and breakfast"
            let head = String(text[..<colon]), tail = String(text[text.index(after: colon)...])
            let parts = tail.replacingOccurrences(of: " and ", with: ", ").replacingOccurrences(of: ";", with: ",")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard parts.count >= 3, head.count <= 40, !head.contains(where: \.isNumber) else { return nil }
            title = head; lines = parts
        }
        guard lines.count >= 3 else { return nil }
        if title == nil, let first = lines.first, isHeading(first) { title = first; lines.removeFirst() }
        var items: [String] = [], mins: [Int] = [], start: Int?
        for raw in lines {
            let read = stripClock(clean(raw))
            var t = read.0
            if start == nil { start = read.1 }
            let m = takeMinutes(&t)
            t = t.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—:,.")))
            guard !t.isEmpty else { continue }
            items.append(t.prefix(1).uppercased() + t.dropFirst()); mins.append(m ?? 5)
        }
        guard items.count >= 2 else { return nil }
        let name = (title.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ": ")) }).flatMap { $0.isEmpty ? nil : $0 } ?? guessTitle(items, start: start)
        return ChecklistDraft(title: name, items: items, minutes: mins, startMinute: start, fromYou: true)
    }

    /// A paragraph: Apple Intelligence picks out your steps (never adds its own). Nil without it.
    static func extract(_ text: String) async -> ChecklistDraft? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let s = LanguageModelSession(instructions: """
        Someone describes a routine or a job in their own words. List THEIR steps in their order, each short and starting         with a verb. Do not add steps they didn't mention. If they say when it starts, give the time.
        """)
        guard let out = try? await s.respond(to: text, generating: Steps.self).content, out.steps.count >= 2 else { return nil }
        let start = out.start.split(separator: ":").compactMap { Int($0) }
        return ChecklistDraft(title: out.title.isEmpty ? "My routine" : out.title,
                              items: out.steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
                              startMinute: start.count == 2 ? start[0] * 60 + start[1] : nil, fromYou: true)
    }

    private static func isHeading(_ s: String) -> Bool {
        let l = s.lowercased()
        return s.hasSuffix(":") || (s.count <= 32 && ["routine", "checklist", "list", "morning", "evening", "night", "before", "leaving"].contains { l.contains($0) }
                                    && !l.hasPrefix("-") && !l.hasPrefix("•"))
    }

    /// Bullets, numbers and checkboxes off the front.
    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"^\s*(?:[-*•·▪◦☐☑✓✔]|\[[ xX]?\]|\d{1,2}[.)]|[a-zA-Z][.)](?=\s))\s*"#, with: "", options: .regularExpression)
    }

    /// "6:30 Wake up", "6:30am – wake up", "Wake up at 6:30" → ("Wake up", 390).
    private static func stripClock(_ s: String) -> (String, Int?) {
        let pattern = #"(?i)\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              // a bare number ("10 pushups", "2 min") isn't a time: it needs minutes or am/pm
              let m = re.matches(in: s, range: NSRange(s.startIndex..., in: s))
                .first(where: { $0.range(at: 2).location != NSNotFound || $0.range(at: 3).location != NSNotFound }),
              let hR = Range(m.range(at: 1), in: s) else { return (s, nil) }
        let hasMin = m.range(at: 2).location != NSNotFound, hasAmPm = m.range(at: 3).location != NSNotFound
        var h = Int(s[hR]) ?? 0
        let mi = hasMin ? Range(m.range(at: 2), in: s).flatMap { Int(s[$0]) } ?? 0 : 0
        if hasAmPm, let r = Range(m.range(at: 3), in: s) {
            let pm = s[r].lowercased().hasPrefix("p")
            if pm && h < 12 { h += 12 } else if !pm && h == 12 { h = 0 }
        }
        guard h < 24, mi < 60, let whole = Range(m.range, in: s) else { return (s, nil) }
        var rest = s; rest.removeSubrange(whole)
        return (rest.trimmingCharacters(in: .whitespaces), h * 60 + mi)
    }

    /// "Shower (10 min)", "Shower - 10 minutes" → 10, and takes it out of the text.
    private static func takeMinutes(_ s: inout String) -> Int? {
        let pattern = #"(?i)[\(\[]?\s*(\d{1,3})\s*(?:min|mins|minutes|m)\b\.?\s*[\)\]]?"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s), let whole = Range(m.range, in: s), let n = Int(s[r]) else { return nil }
        s.removeSubrange(whole)
        return max(1, min(120, n))
    }

    private static func guessTitle(_ items: [String], start: Int?) -> String {
        let all = items.joined(separator: " ").lowercased()
        if let st = start { return st < 11 * 60 ? "Morning routine" : st >= 18 * 60 ? "Evening routine" : "My routine" }
        if ["keys", "wallet", "bag", "lunch"].contains(where: all.contains) { return "Before I leave" }
        if ["brush teeth", "shower", "breakfast", "meds", "coffee"].contains(where: all.contains) { return "Morning routine" }
        return "My checklist"
    }
}

/// Where a checklist ends up.
@MainActor
enum ChecklistSave {
    static func asNote(_ d: ChecklistDraft, ctx: ModelContext) -> Note {
        let n = Note(title: d.title, blocks: d.items.map { NoteBlock(kind: .todo, text: $0) })
        n.icon = "☑️"
        ctx.insert(n)
        try? ctx.save()
        return n
    }

    /// One task whose steps are the checklist: a single stop on the Voyage and Today.
    static func asTask(_ d: ChecklistDraft, due: Date?, ctx: ModelContext) -> TaskItem {
        let t = TaskItem(title: d.title, dueDate: due)
        t.microSteps = d.items.enumerated().map { i, x in MicroStep(text: x, minutes: d.minutes?[safe: i] ?? 5) }
        t.estimatedMinutes = max(10, t.microSteps.reduce(0) { $0 + $1.minutes })
        ctx.insert(t)
        try? ctx.save()
        try? CalendarService.shared.push(t)
        return t
    }

    static func asRoutine(_ d: ChecklistDraft, days: [Int]?, theme: Bool, start: Int? = nil, tickList: Bool = false, popUp: Bool = false, alarm: Bool = false) -> Routine {
        let steps = d.items.enumerated().map { i, t in Routine.Step(title: t, minutes: d.minutes?[safe: i] ?? 5) }
        var r = Routine(name: d.title, icon: ThemeDays.icon(for: d.title), steps: steps)
        r.days = days
        r.theme = theme ? true : nil
        r.startAt = start
        r.checklist = tickList ? true : nil
        r.popUp = (start != nil && popUp && !alarm) ? true : nil
        r.alarm = (start != nil && alarm) ? true : nil
        var all = RoutineStore.all
        all.append(r)
        RoutineStore.all = all
        return r
    }
}

struct ChecklistMakerView: View {
    var initial: String = ""
    @Environment(\.modelContext) private var ctx
    @State private var request = ""
    @State private var draft: ChecklistDraft?
    @State private var working = false
    @State private var newItem = ""
    @State private var saved: String?
    @State private var themeDay = 2
    @State private var printing = false
    @State private var settingUp: ChecklistDraft?      // the Captain's walk-through
    @FocusState private var typing: Bool

    var body: some View {
        List {
            Section {
                HStack(alignment: .top) {
                    TextField("What do you need to get done? Or paste your routine or list", text: $request, axis: .vertical)
                        .lineLimit(1...10).focused($typing)
                    KeelMicButton(text: $request, context: .task, separator: " ", size: 20)
                }
                if request.isEmpty {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in request = strings.joined(separator: "\n") }
                    }
                    .labelStyle(.titleAndIcon).buttonBorderShape(.capsule)
                }
                Button {
                    typing = false                     // the steps and the ways to keep them, not the keyboard
                    Task { working = true; draft = await ChecklistAI.make(request); working = false; saved = nil }
                } label: {
                    HStack { Label(working ? "The Captain is reading it…" : "Make my checklist", systemImage: "steeringwheel"); if working { Spacer(); ProgressView() } }
                }
                .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty || working)
            } footer: { Text("Say it the way you'd tell a friend, or paste a list or your routine from a note or a message. Your own steps stay yours; the Captain only writes steps when you just name the job.") }

            if let d = draft {
                Section {
                    TextField("Title", text: Binding(get: { draft?.title ?? "" }, set: { draft?.title = $0 })).font(DS.Font.headline)
                    ForEach(Array(d.items.enumerated()), id: \.offset) { i, _ in
                        HStack {
                            Image(systemName: "square").foregroundStyle(DS.Palette.inkSoft)
                            TextField("Step", text: Binding(get: { draft?.items[safe: i] ?? "" }, set: { if draft?.items.indices.contains(i) == true { draft?.items[i] = $0 } }))
                        }
                    }
                    .onDelete { draft?.items.remove(atOffsets: $0) }
                    .onMove { draft?.items.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField("Add a step", text: $newItem).onSubmit(addItem)
                        Button("Add", action: addItem).disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("\(d.items.count) steps" + (d.startMinute.map { " · starts \(RoutinesView.clock($0))" } ?? "")) } footer: {
                    Text((d.fromYou == true ? "Read from your text. " : "") + "Swipe to delete a step; hold and drag to reorder.")
                }

                Section {
                    Button { settingUp = draft } label: {
                        Label("Set it up with the Captain", systemImage: "steeringwheel")
                            .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } footer: { Text("A few quick questions: a routine or a one-off, when it starts, a tick list or timed steps, and whether it pops up.") }

                Section("Keep it as") {
                    // Shown right where you tapped (at the bottom of a long checklist it was off screen).
                    if let saved { Label(saved, systemImage: "checkmark.circle.fill").foregroundStyle(DS.Palette.calm) }
                    Button("A checklist page in Notes", systemImage: "checklist") { let n = ChecklistSave.asNote(d, ctx: ctx); saved = "Saved to Notes: \(n.title)"; Haptics.success() }
                    Button("One task for today, with these steps", systemImage: "list.bullet.indent") { _ = ChecklistSave.asTask(d, due: Calendar.current.startOfDay(for: Date()), ctx: ctx); saved = "Added to today as one task with \(d.items.count) steps."; Haptics.success() }
                    Button("A routine (every day)", systemImage: "arrow.triangle.2.circlepath") { _ = ChecklistSave.asRoutine(d, days: nil, theme: false); saved = "Saved as a routine."; Haptics.success() }
                    HStack {
                        Button("A theme day every", systemImage: "calendar") {
                            _ = ChecklistSave.asRoutine(d, days: [themeDay], theme: true)
                            saved = "Saved: \(Calendar.current.weekdaySymbols[themeDay - 1]) is now \(d.title)."; Haptics.success()
                        }
                        Spacer()
                        Picker("Day", selection: $themeDay) { ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) } }.labelsHidden()
                    }
                }
                Section {
                    Button("Print or save as PDF", systemImage: "printer") { ChecklistPrint.present(title: d.title, items: d.items) }
                    ShareLink(item: KeelImport.link(d, kind: .note), subject: Text(d.title), message: Text("A checklist for Keel: \(d.title)")) {
                        Label("Send as a Keel link", systemImage: "link")
                    }
                } footer: { Text("Anyone with Keel can open the link to add this checklist.") }
            }
        }
        .environment(\.editMode, .constant(draft == nil ? .inactive : .active))
        .sheet(item: $settingUp) { d in CaptainSetupView(draft: d) { saved = $0 } }
        .navigationTitle("Make a checklist")
        .onAppear { if request.isEmpty && !initial.isEmpty { request = initial; Task { working = true; draft = await ChecklistAI.make(initial); working = false } } }
    }

    private func addItem() {
        let s = newItem.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        draft?.items.append(s); newItem = ""
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
