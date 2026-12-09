import SwiftUI
import SwiftData
import FoundationModels

// MARK: - "I need to clean out my shed" → a checklist
//
// Say or type the job; the Captain writes the steps (on this iPhone with Apple Intelligence; a built-in starter
// list for common jobs without it). Edit them, then keep them the way that suits the job: a checklist page, one
// task with its steps (one stop on the Voyage, not twelve), a routine, or a theme day. Print it, or send it as a link.

struct ChecklistDraft: Codable, Hashable {
    var title: String
    var items: [String]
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
        t.microSteps = d.items.map { MicroStep(text: $0, minutes: 5) }
        t.estimatedMinutes = max(10, d.items.count * 5)
        ctx.insert(t)
        try? ctx.save()
        try? CalendarService.shared.push(t)
        return t
    }

    static func asRoutine(_ d: ChecklistDraft, days: [Int]?, theme: Bool) -> Routine {
        var r = Routine(name: d.title, icon: ThemeDays.icon(for: d.title), steps: d.items.map { .init(title: $0, minutes: 5) })
        r.days = days
        r.theme = theme ? true : nil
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
    @FocusState private var typing: Bool

    var body: some View {
        List {
            Section {
                HStack(alignment: .top) {
                    TextField("What do you need to get done? e.g. I need to clean out my shed", text: $request, axis: .vertical)
                        .lineLimit(1...4).focused($typing)
                    KeelMicButton(text: $request, context: .task, separator: " ", size: 20)
                }
                Button {
                    typing = false                     // the steps and the ways to keep them, not the keyboard
                    Task { working = true; draft = await ChecklistAI.make(request); working = false; saved = nil }
                } label: {
                    HStack { Label(working ? "The Captain is writing it…" : "Make my checklist", systemImage: "steeringwheel"); if working { Spacer(); ProgressView() } }
                }
                .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty || working)
            } footer: { Text("Say it the way you'd tell a friend. The Captain breaks it into small steps you can tick off.") }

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
                } header: { Text("\(d.items.count) steps") } footer: { Text("Swipe to delete a step; hold and drag to reorder.") }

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
