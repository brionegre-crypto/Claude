import SwiftUI
import SwiftData

/// Medications: today's doses with one-tap logging, refill counts, and 2 weeks of history.
struct MedsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Medication.createdAt) private var meds: [Medication]
    @Query(sort: \MedDose.takenAt, order: .reverse) private var doses: [MedDose]
    @State private var editing: Medication?
    @State private var adding = false
    @State private var logging = false
    @State private var scanningLabel = false

    var body: some View {
        List {
            if meds.isEmpty {
                ContentUnavailableView {
                    Label("No medications", systemImage: "pills")
                } description: {
                    Text("Add a medication to get reminders with a Taken button, and always know whether you already took it.")
                } actions: {
                    Button("Add medication") { adding = true }.buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                    Button("Scan a prescription label", systemImage: "doc.text.viewfinder") { scanningLabel = true }
                    Button("Log a dose") { logging = true }
                }
            } else {
                Section {
                    Text(MedEngine.statusSentence(ctx: ctx)).font(.callout)
                    Button { logging = true } label: { Label("Log a dose", systemImage: "checkmark.circle.fill") }
                    RecentDosesList(meds: meds, doses: doses)
                } header: { Text("Did I take it?") }
                Section("Today") {
                    ForEach(meds.filter(\.isActive)) { m in
                        ForEach(m.times.sorted(), id: \.self) { slot in MedDoseRow(med: m, slot: slot, doses: doses) }
                    }
                }
                Section("Medications") {
                    ForEach(meds) { m in
                        Button { editing = m } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(m.name) \(m.dose)").foregroundStyle(DS.Palette.ink)
                                HStack(spacing: 8) {
                                    Text(m.asNeeded ? "As needed" : m.times.sorted().map(MedEngine.timeLabel).joined(separator: ", "))
                                    if let left = m.pillsLeft {
                                        Text("· \(left) left").foregroundStyle(left <= m.refillAt ? .orange : DS.Palette.inkSoft)
                                    }
                                    if let r = m.refillsLeft { Text(r == 0 ? "· no refills" : "· \(r) refill\(r == 1 ? "" : "s")").foregroundStyle(r == 0 ? .orange : DS.Palette.inkSoft) }
                                    if !m.isActive { Text("· paused") }
                                }
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                    }
                    .onDelete { for i in $0 { ctx.delete(meds[i]) }; MedEngine.scheduleAll(ctx: ctx) }
                }
                MedSafetySection(meds: meds)
                Section("Last 14 days") { history }
            }
        }
        .navigationTitle("Medications")
        .toolbar {
            Button("Log a dose", systemImage: "checkmark.circle") { logging = true }
            Button("Scan a prescription label", systemImage: "doc.text.viewfinder") { scanningLabel = true }
            Button("Add", systemImage: "plus") { adding = true }
        }
        .sheet(isPresented: $adding) { MedEditor(med: nil) }
        .sheet(isPresented: $scanningLabel) { MedEditor(med: nil, startWithScan: true) }
        .sheet(isPresented: $logging) { LogDoseSheet() }
        .sheet(item: $editing) { MedEditor(med: $0) }
    }

    private var history: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let active = meds.filter(\.isActive)
        let perDay = max(1, active.reduce(0) { $0 + $1.times.count })
        return HStack(spacing: 4) {
            ForEach((0..<14).reversed(), id: \.self) { i in
                let d = cal.date(byAdding: .day, value: -i, to: today)!
                let n = doses.filter { $0.day == d && !MedLog.isExtra($0) }.count
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(n >= perDay ? DS.Palette.calm : n > 0 ? DS.Palette.warmth : Color.secondary.opacity(0.2))
                        .frame(height: 22)
                    Text(d.formatted(.dateTime.weekday(.narrow))).scaledFont(size: 9, maxScale: 1.3).foregroundStyle(DS.Palette.inkSoft)
                }
                .accessibilityLabel("\(d.formatted(date: .abbreviated, time: .omitted)): \(n) of \(perDay)")
            }
        }
    }
}

struct MedDoseRow: View {
    let med: Medication
    let slot: Int
    let doses: [MedDose]
    @Environment(\.modelContext) private var ctx

    var body: some View {
        let dose = MedEngine.taken(med, slot: slot, doses: doses)
        HStack {
            Image(systemName: "pills.fill").foregroundStyle(dose == nil ? DS.Palette.accent : DS.Palette.calm)
            VStack(alignment: .leading) {
                Text("\(med.name) \(med.dose)")
                Text(dose.map { "Taken at \($0.takenAt.formatted(date: .omitted, time: .shortened))" } ?? "Due \(MedEngine.timeLabel(slot))")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            Spacer()
            if let dose {
                Button("Undo") { MedEngine.undo(dose, med: med, ctx: ctx) }.font(DS.Font.caption)
            } else {
                Button("Taken") { MedEngine.take(med, slot: slot, ctx: ctx) }
                    .buttonStyle(.borderedProminent).tint(DS.Palette.accent)
            }
        }
        // Swipe right to mark it taken, left to undo, like checking off a reminder.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if dose == nil {
                Button { MedEngine.take(med, slot: slot, ctx: ctx) } label: { Label("Taken", systemImage: "checkmark") }.tint(DS.Palette.calm)
            }
        }
        .swipeActions(edge: .trailing) {
            if let dose {
                Button { MedEngine.undo(dose, med: med, ctx: ctx) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.tint(.orange)
            }
        }
    }
}

struct MedEditor: View {
    var med: Medication?
    /// Open straight onto the prescription scanner (Medications → Scan a label).
    var startWithScan = false
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Medication.createdAt) private var allMeds: [Medication]
    @State private var name = ""
    @State private var dose = ""
    @State private var times: [Date] = [Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date())!]
    @State private var remind = true
    @State private var active = true
    @State private var track = false
    @State private var pillsLeft = 30
    @State private var refillAt = 7
    @State private var asNeeded = false
    // Prescription
    @State private var directions = ""
    @State private var rxNumber = ""
    @State private var pharmacy = ""
    @State private var prescriber = ""
    @State private var rxcui = ""
    @State private var refillsKnown = false
    @State private var refillsLeft = 0
    @State private var lastFilled: Date?
    // Search and scan
    @State private var suggestions: [MedSuggestion] = []
    @State private var picked: MedSuggestion?
    @State private var scanning = false
    @State private var scanned = false
    /// Scanned or typed a medication you already have: save into that one instead of making a second.
    @State private var updating: Medication?
    @FocusState private var nameFocused: Bool
    /// Shown after you type, hidden once you pick one (not tied to focus: tapping a row ends editing first).
    @State private var showSuggestions = false

    private var target: Medication? { updating ?? med }
    /// The same medicine already in your list (only while adding a new one).
    private var duplicate: Medication? {
        guard med == nil, updating == nil, name.count >= 3 else { return nil }
        return allMeds.first { MedDatabase.sameDrug($0.name, name) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if med == nil {
                    Section {
                        Button { scanning = true } label: {
                            Label(scanned ? "Scan the label again" : "Scan a prescription label", systemImage: "doc.text.viewfinder")
                        }
                    } footer: {
                        if !scanned { Text("Keel reads the name, strength, directions, quantity and refills, and matches the medicine to the drug database.") }
                    }
                }
                Section {
                    TextField("Name", text: $name)
                        .focused($nameFocused)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .onChange(of: name) { _, now in
                            if let p = picked, p.plainName != now { picked = nil; rxcui = "" }
                            if picked == nil && nameFocused { showSuggestions = !now.isEmpty }
                        }
                    if showSuggestions && picked == nil && !suggestions.isEmpty {
                        ForEach(suggestions.prefix(6)) { s in
                            Button { pick(s) } label: {
                                HStack {
                                    Image(systemName: "pills").foregroundStyle(DS.Palette.accent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(s.plainName).foregroundStyle(DS.Palette.ink)
                                        if let d = s.detail { Text(d).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                                    }
                                    Spacer()
                                    if !s.strengths.isEmpty {
                                        Text("\(s.strengths.count) strength\(s.strengths.count == 1 ? "" : "s")").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                                    }
                                }
                            }
                        }
                    }
                    if let p = picked, !p.strengths.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(p.strengths.enumerated()), id: \.offset) { i, st in
                                    let text = Self.readable(st)
                                    Button {
                                        dose = text
                                        if i < p.rxcuis.count { rxcui = p.rxcuis[i] }
                                        Haptics.tap()
                                    } label: {
                                        Text(text).font(.caption)
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(dose == text ? DS.Palette.accent : DS.Palette.elevated, in: Capsule())
                                            .foregroundStyle(dose == text ? .white : DS.Palette.ink)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    TextField("Dose (e.g. 20 mg)", text: $dose)
                } footer: {
                    if picked != nil || !rxcui.isEmpty {
                        Label("In the drug database", systemImage: "checkmark.seal.fill").foregroundStyle(DS.Palette.calm)
                    } else if name.count >= 2 && !nameFocused {
                        Text("Start typing for suggestions from the drug database.")
                    }
                }
                if let d = duplicate {
                    Section {
                        Button {
                            updating = d
                            if times.count == 1 && !scanned { times = d.times.sorted().map(Self.date) }
                        } label: {
                            Label("You already have \(d.name) \(d.dose). Update that one instead", systemImage: "arrow.triangle.2.circlepath")
                        }
                    } footer: { Text("Saving otherwise adds it as a second medication.") }
                }
                if let u = updating {
                    Section { Label("Saving into your existing \(u.name)", systemImage: "checkmark.circle").foregroundStyle(DS.Palette.calm) }
                }
                Section {
                    Toggle("Take as needed", isOn: $asNeeded)
                } footer: { if asNeeded { Text("No scheduled reminders. Log each dose when you take it.") } }
                if !asNeeded {
                    Section("Times") {
                        ForEach(times.indices, id: \.self) { i in
                            DatePicker("Dose \(i + 1)", selection: $times[i], displayedComponents: .hourAndMinute)
                        }
                        .onDelete { if times.count > 1 { times.remove(atOffsets: $0) } }
                        Button("Add a time", systemImage: "plus") { times.append((times.last ?? Date()).addingTimeInterval(4 * 3600)) }
                    }
                }
                Section {
                    Toggle("Remind me", isOn: $remind).disabled(asNeeded)
                    Toggle("Active", isOn: $active)
                } footer: { if !asNeeded { Text("If you don't tap Taken, Keel nudges you once more 30 minutes later.") } }
                Section("Refills") {
                    Toggle("Count pills", isOn: $track)
                    if track {
                        Stepper("\(pillsLeft) left", value: $pillsLeft, in: 0...999)
                        Stepper("Warn at \(refillAt)", value: $refillAt, in: 1...60)
                    }
                    Toggle("Track refills on the prescription", isOn: $refillsKnown)
                    if refillsKnown {
                        Stepper(refillsLeft == 0 ? "No refills left" : "\(refillsLeft) refill\(refillsLeft == 1 ? "" : "s") left", value: $refillsLeft, in: 0...24)
                    }
                }
                Section {
                    TextField("Directions", text: $directions, axis: .vertical).lineLimit(1...4)
                    TextField("Rx number", text: $rxNumber).keyboardType(.numbersAndPunctuation)
                    TextField("Pharmacy", text: $pharmacy)
                    TextField("Prescriber", text: $prescriber)
                    if let lastFilled {
                        LabeledContent("Last filled", value: lastFilled.formatted(date: .abbreviated, time: .omitted))
                    }
                } header: { Text("Prescription") }
            }
            .navigationTitle(med == nil ? "New Medication" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            .onAppear {
                load()
                if startWithScan && med == nil && !scanned { scanning = true }
            }
            .task(id: name) {
                // Predictions while you type: the built-in list at once, the full database a beat later.
                guard nameFocused, picked == nil else { return }
                let q = name
                suggestions = MedDatabase.local(q)
                guard q.count >= 2 else { return }
                try? await Task.sleep(for: .milliseconds(180))
                if Task.isCancelled { return }
                let found = await MedDatabase.suggest(q)
                if !Task.isCancelled && name == q { suggestions = found }
            }
            .sheet(isPresented: $scanning) {
                NavigationStack { RxScanView { apply($0) } }
            }
        }
    }

    private func pick(_ s: MedSuggestion) {
        picked = s
        name = s.plainName
        if s.strengths.count == 1 {
            dose = Self.readable(s.strengths[0])
            if let id = s.rxcuis.first { rxcui = id }
        }
        suggestions = []
        showSuggestions = false
        nameFocused = false
        Haptics.tap()
    }

    /// "10 mg Tab" → "10 mg tablet".
    static func readable(_ s: String) -> String {
        let words: [String: String] = ["Tab": "tablet", "Cap": "capsule", "Sol": "solution", "Susp": "suspension", "Inj": "injection",
                                       "Crm": "cream", "Oint": "ointment", "Chew": "chewable", "Disintegrating": "dissolving"]
        return s.split(separator: " ").map { words[String($0)] ?? String($0) }.joined(separator: " ")
    }

    private static func date(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date())!
    }

    /// Fills the form from a scanned label (anything it couldn't read stays as it was).
    private func apply(_ l: RxLabel) {
        scanned = true
        showSuggestions = false
        if !l.bestName.isEmpty { name = l.bestName }
        picked = l.matched
        if !l.strength.isEmpty { dose = l.strength }
        if !l.rxcui.isEmpty { rxcui = l.rxcui }
        if !l.directions.isEmpty { directions = l.directions }
        asNeeded = l.asNeeded
        if !l.slots.isEmpty { times = l.slots.map(Self.date) }
        if let q = l.quantity { track = true; pillsLeft = q; refillAt = max(3, min(14, q / 5)) }
        if let r = l.refills { refillsKnown = true; refillsLeft = r }
        if !l.rxNumber.isEmpty { rxNumber = l.rxNumber }
        if !l.pharmacy.isEmpty { pharmacy = l.pharmacy }
        if !l.prescriber.isEmpty { prescriber = l.prescriber }
        lastFilled = l.filled ?? Date()
        // A new fill of something you already take: offer to update it (shown above), keeping your times if the label had none.
        if med == nil, let d = allMeds.first(where: { MedDatabase.sameDrug($0.name, name) }), l.slots.isEmpty {
            times = d.times.sorted().map(Self.date)
        }
    }

    private func load() {
        guard let m = med else { return }
        name = m.name; dose = m.dose; remind = m.remind; active = m.isActive
        asNeeded = m.asNeeded
        times = m.times.isEmpty ? times : m.times.sorted().map(Self.date)
        if let p = m.pillsLeft { track = true; pillsLeft = p }
        refillAt = m.refillAt
        directions = m.directions; rxNumber = m.rxNumber; pharmacy = m.pharmacy; prescriber = m.prescriber; rxcui = m.rxcui
        if let r = m.refillsLeft { refillsKnown = true; refillsLeft = r }
        lastFilled = m.lastFilled
    }

    private func save() {
        let mins = asNeeded ? [] : Array(Set(times.map { Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0) })).sorted()
        let m = target ?? Medication(name: name)
        if target == nil { ctx.insert(m) }
        m.name = name.trimmingCharacters(in: .whitespaces); m.dose = dose; m.times = mins
        m.remind = asNeeded ? false : remind; m.isActive = active; m.asNeeded = asNeeded
        m.pillsLeft = track ? pillsLeft : nil; m.refillAt = refillAt
        m.directions = directions; m.rxNumber = rxNumber; m.pharmacy = pharmacy; m.prescriber = prescriber; m.rxcui = rxcui
        m.refillsLeft = refillsKnown ? refillsLeft : nil
        if let lastFilled { m.lastFilled = lastFilled }
        try? ctx.save()
        MedEngine.scheduleAll(ctx: ctx)
        Haptics.success()
        dismiss()
    }
}

/// Today card: shows only when a dose is due or overdue and not yet taken.
struct MedsTodayCard: View {
    @Query private var meds: [Medication]
    @Query(MedsTodayCard.recentDoses) private var doses: [MedDose]      // today's doses only, not every dose ever logged

    static var recentDoses: FetchDescriptor<MedDose> {
        let since = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-86_400)
        return FetchDescriptor<MedDose>(predicate: #Predicate { $0.day >= since })
    }

    var body: some View {
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let nowMin = (now.hour ?? 0) * 60 + (now.minute ?? 0)
        let due = meds.filter(\.isActive).flatMap { m in m.times.sorted().map { (m, $0) } }
            .filter { $0.1 <= nowMin + 60 && MedEngine.taken($0.0, slot: $0.1, doses: doses) == nil }
        if !due.isEmpty {
            GlassCard {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    NavigationLink { LazyView(MedsView()) } label: {
                        Label("Medication", systemImage: "pills.fill").font(DS.Font.headline)
                    }.buttonStyle(.plain)
                    ForEach(Array(due.enumerated()), id: \.offset) { item in
                        MedDoseRow(med: item.element.0, slot: item.element.1, doses: doses)
                    }
                }
            }
        }
    }
}
