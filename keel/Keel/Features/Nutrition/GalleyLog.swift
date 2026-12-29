import SwiftUI
import SwiftData
import Speech
import AVFoundation

// MARK: - Galley: logging
//
// One bar at the bottom of Food: type it, say it, snap it or scan it. Whatever you give it becomes a confirm card: every
// item, how sure Keel is, portions you tap to change, the oil Keel can't see, "add what it missed", plain-words fixes
// ("only half", "no cheese"), and what it does to today's score before you save. The meal is picked from the time; one
// tap on the card changes it. No menus.

// MARK: Score, with its reasons

/// The day's Nutrition Score as separate contributions, so "why 78" can show each one with its points.
/// Same rules as NutritionScore (protein, fiber, sugar, sodium, plan fit, brain foods), plus late eating.
enum GalleyScore {
    struct Bite { let facts: NutritionFacts; let verdict: DietVerdict; let brain: Bool; let date: Date }
    struct Part: Identifiable { let id = UUID(); let label: String; let points: Int; let detail: String }
    struct Result { let score: Int; let parts: [Part]; let early: Bool }

    static func bites(_ entries: [FoodEntry]) -> [Bite] {
        entries.map { Bite(facts: $0.facts, verdict: $0.verdict, brain: !$0.tags.isEmpty, date: $0.date) }
    }

    static func score(_ bites: [Bite], proteinGoal: Double) -> Result? {
        guard !bites.isEmpty else { return nil }
        let protein = bites.reduce(0) { $0 + ($1.facts.protein ?? 0) }
        let fiber = bites.reduce(0) { $0 + ($1.facts.fiber ?? 0) }
        let sugar = bites.reduce(0) { $0 + ($1.facts.addedSugar ?? ($1.facts.sugar ?? 0) * 0.5) }
        let sodium = bites.reduce(0) { $0 + ($1.facts.sodiumMg ?? 0) }
        let kcal = bites.reduce(0) { $0 + ($1.facts.calories ?? 0) }
        let n = Double(bites.count)
        let green = Double(bites.filter { $0.verdict == .green }.count) / n
        let red = Double(bites.filter { $0.verdict == .red }.count) / n
        var parts: [Part] = []
        let p = Int(min(15, protein / max(1, proteinGoal) * 15).rounded())
        parts.append(Part(label: "Protein", points: p, detail: "\(Int(protein)) of \(Int(proteinGoal)) g"))
        let f = Int(min(15, fiber / max(1, NutritionGoals.fiber) * 15).rounded())
        parts.append(Part(label: "Fiber", points: f, detail: "\(Int(fiber)) of \(Int(NutritionGoals.fiber)) g"))
        let cap = NutritionGoals.addedSugarCap
        if sugar <= cap { parts.append(Part(label: "Added sugar", points: 10, detail: "\(Int(sugar)) g, under your \(Int(cap)) g cap")) }
        else { parts.append(Part(label: "Added sugar", points: -Int(min(15, (sugar - cap) / 2).rounded()), detail: "\(Int(sugar)) g, over your \(Int(cap)) g cap")) }
        if sodium > 0 {
            parts.append(sodium <= 2300 ? Part(label: "Sodium", points: 5, detail: "\(Int(sodium)) mg, in range")
                                        : Part(label: "Sodium", points: -5, detail: "\(Int(sodium)) mg, over 2,300"))
        }
        let fit = Int((green * 15 - red * 20).rounded())
        if fit != 0 { parts.append(Part(label: "Fits your plan", points: fit, detail: "\(bites.filter { $0.verdict == .green }.count) good, \(bites.filter { $0.verdict == .red }.count) off-plan")) }
        if bites.contains(where: \.brain) { parts.append(Part(label: "Brain foods", points: 5, detail: "oily fish, nuts, seeds or greens")) }
        if let late = bites.map(\.date).max(), Calendar.current.component(.hour, from: late) >= 21 {
            parts.append(Part(label: "Late meal", points: -3, detail: "eating late tends to lower your Anchor"))
        }
        let s = 45 + parts.reduce(0) { $0 + $1.points }
        return Result(score: min(100, max(0, s)), parts: parts, early: kcal < NutritionGoals.calories / 3)
    }
}

// MARK: Speech in the log bar

@MainActor @Observable
final class FoodDictation {
    var text = ""
    var listening = false
    /// Why nothing is being heard, and what to do about it.
    var problem = ""
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() async {
        let ok = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        problem = ""
        guard ok, await AVAudioApplication.requestRecordPermission() else { problem = "Keel isn't allowed to listen. Turn on Microphone and Speech Recognition for Keel in the Settings app."; return }
        guard let recognizer, recognizer.isAvailable else { problem = "Speech isn't available right now. You can type it instead."; return }
        stop()
        text = ""
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request = req
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in req.append(buf) }
        engine.prepare()
        guard (try? engine.start()) != nil else { input.removeTap(onBus: 0); problem = "The microphone is busy. Try again in a moment."; return }
        listening = true
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let said = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self else { return }
                if let said { self.text = said }
                if final || error != nil { self.stop() }
            }
        }
    }

    func stop() {
        guard listening || task != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: The log bar

/// What the box and the list under it share. The box reads only `listening`; the list reads the rest. Kept apart so a
/// list appearing never redraws the box: when it did, letters typed in that instant were overwritten and lost.
@MainActor @Observable
final class MealTyping {
    var suggestions: [CatalogFood] = []
    var opening: String?
    var isEmpty = true
    var listening = false
    /// Bumped to empty the box after a food is picked from the list.
    var clear = 0
    @ObservationIgnored var latest = ""

    /// Predictions for one food: the built-in list at once, then products from the food database.
    func predict(_ typed: String) async {
        let q = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing happens between fast letters: searching on each one made the box fall behind and drop what you typed.
        if !q.isEmpty { try? await Task.sleep(for: .milliseconds(140)) }
        if Task.isCancelled { return }
        // A whole meal ("2 eggs and toast") goes to the breakdown; predictions are for one food.
        guard q.count >= 2, MealPhrase.parts(q).count == 1, DayTalk.read(q).isEmpty, !listening else {
            if !suggestions.isEmpty { withAnimation(DS.spring) { suggestions = [] } }
            return
        }
        let local = FoodCatalog.search(q, in: FoodCatalog.all, limit: 4)
        withAnimation(DS.spring) { suggestions = local }
        try? await Task.sleep(for: .milliseconds(80))
        if Task.isCancelled { return }
        let web = await FoodWebSearch.suggest(q)
        if Task.isCancelled || latest != typed { return }
        let names = Set(local.map { $0.name.lowercased() })
        withAnimation(DS.spring) { suggestions = local + web.filter { !names.contains($0.name.lowercased()) } }
    }
}

struct GalleyLogBar: View {
    @State private var typing = MealTyping()
    @State private var confirming: ConfirmSource?
    @State private var wholeDay: DayDraft?
    @State private var scanning = false
    @State private var snapping = false
    /// Foods from the photo, waiting for the photo sheet to finish closing before the confirm card opens.
    @State private var fromPhoto: [DetectedFood]?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MealBox(typing: typing, send: send, snap: { snapping = true }, scan: { scanning = true })
            MealSuggestions(typing: typing) { confirming = .food($0) }
        }
        .fullScreenCover(isPresented: $scanning) { BarcodeReaderView() }
        // The confirm card opens once the photo sheet has really closed (a fixed delay sometimes lost it, so nothing opened).
        .sheet(isPresented: $snapping, onDismiss: {
            if let found = fromPhoto, !found.isEmpty { confirming = .photo(found) }
            fromPhoto = nil
        }) {
            NavigationStack {
                MealScanView(onAdd: { _ in }, onFound: { found in fromPhoto = found })
            }
        }
        .sheet(item: $confirming) { src in
            MealConfirmSheet(source: src)
                .presentationDetents([.large])
        }
        .sheet(item: $wholeDay) { MealDaySheet(draft: $0) }
    }

    private func send(_ t: String) {
        // "Eggs at 8, salad for lunch, pizza at 7pm": each meal at its own time.
        let pieces = DayTalk.read(t)
        if pieces.count > 1 { wholeDay = DayDraft(pieces: pieces) }
        else if let p = pieces.first { confirming = .piece(p) }
        else { confirming = .text(t) }
    }
}

/// The box you type or speak a meal into, with its buttons. Nothing outside it writes to its text.
private struct MealBox: View {
    let typing: MealTyping
    let send: (String) -> Void
    let snap: () -> Void
    let scan: () -> Void
    @State private var text = ""
    @State private var dictation = FoodDictation()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("", text: $text, prompt: Text(dictation.listening ? "Listening…" : "What did you eat?").foregroundStyle(Color.white.opacity(0.6)), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($focused)
                    .accessibilityIdentifier("meal.box")
                    .submitLabel(.done)
                    .onSubmit(go)
                    .foregroundStyle(.white)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    circle("arrow.up", label: "Log it", action: go).tint(Nautical.chartRed)
                } else {
                    circle("camera.fill", label: "Snap a meal", action: snap)
                    circle("barcode.viewfinder", label: "Scan a barcode", action: scan)
                    circle(dictation.listening ? "stop.fill" : "mic.fill", label: dictation.listening ? "Stop" : "Say it") {
                        if dictation.listening { dictation.stop(); text = dictation.text; if !text.isEmpty { go() } }
                        else { Task { await dictation.start() } }
                    }
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .background(DS.Palette.ink.opacity(0.96), in: .rect(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
            if !dictation.problem.isEmpty, text.isEmpty { Text(dictation.problem).font(.caption).foregroundStyle(DS.Palette.ink).padding(.horizontal, 16) }
        }
        .task(id: text) { await typing.predict(text) }
        .onChange(of: text) { _, t in
            typing.latest = t
            if typing.isEmpty != t.isEmpty { typing.isEmpty = t.isEmpty }
        }
        .onChange(of: dictation.text) { _, t in if dictation.listening { text = t } }
        .onChange(of: dictation.listening) { _, on in typing.listening = on }
        .onChange(of: typing.clear) { focused = false; text = "" }
    }

    private func go() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if dictation.listening { dictation.stop() }
        focused = false
        text = ""
        send(t)
    }

    private func circle(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(Color.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct MealSuggestions: View {
    let typing: MealTyping
    let picked: (CatalogFood) -> Void

    var body: some View {
        // Shown while there's text, not only while the box has focus: tapping a row ends editing first.
        if !typing.isEmpty && !typing.suggestions.isEmpty {
        VStack(spacing: 0) {
            ForEach(typing.suggestions.prefix(6)) { f in
                Button { choose(f) } label: {
                    HStack(spacing: 10) {
                        FoodThumb(food: f, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.name).font(.subheadline).foregroundStyle(DS.Palette.ink).lineLimit(1)
                            Text([f.brand.isEmpty ? nil : f.brand, f.serving, f.facts.calories == nil ? nil : "\(f.kcal) kcal"].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if typing.opening == f.id { ProgressView().controlSize(.small) }
                        else { Image(systemName: "plus.circle.fill").foregroundStyle(DS.Palette.accent) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log \(f.name)")
                if f.id != typing.suggestions.prefix(6).last?.id { Divider().padding(.leading, 54) }
            }
        }
        .background(DS.Palette.elevated, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(DS.Palette.ink.opacity(0.08)))
        .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    /// A picked food goes to the same confirm card, with its real nutrition (looked up by barcode if needed).
    private func choose(_ f: CatalogFood) {
        typing.opening = f.id
        Task {
            let full = await FoodWebSearch.complete(f)
            typing.opening = nil
            typing.clear += 1
            typing.suggestions = []
            picked(full)
        }
    }
}

enum ConfirmSource: Identifiable {
    case text(String)
    case photo([DetectedFood])
    case food(CatalogFood)
    /// One meal of several, or one you're filling in later: what you said, which meal, and when.
    case piece(DayTalk.Piece)
    var id: String {
        switch self {
        case .text(let t): "t:" + t
        case .photo(let d): "p:" + d.map(\.id.uuidString).joined()
        case .food(let f): "f:" + f.id
        case .piece(let p): "d:" + p.id.uuidString
        }
    }
}

// MARK: Quick add

/// Just numbers: calories and macros, no food needed.
struct QuickAddSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var meal = FoodEntry.mealNow()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $name)
                    number("Calories", $kcal, "kcal")
                    number("Protein", $protein, "g")
                    number("Carbs", $carbs, "g")
                    number("Fat", $fat, "g")
                } footer: { Text("For a restaurant receipt, a coach's plan or anything you already know the numbers for.") }
                Section { MealChips(meal: $meal) }
            }
            .navigationTitle("Quick add").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Log") { log() }.disabled(Double(kcal) == nil && Double(protein) == nil) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func number(_ label: String, _ v: Binding<String>, _ unit: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", text: v).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
            Text(unit).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    private func log() {
        var f = NutritionFacts()
        f.calories = Double(kcal); f.protein = Double(protein); f.carbs = Double(carbs); f.fat = Double(fat)
        f.servingLabel = "quick add"
        let n = name.trimmingCharacters(in: .whitespaces)
        _ = NutritionLog.logMeal(name: n.isEmpty ? "Quick add" : n, ingredients: "", facts: f, verdict: .unknown, meal: meal, ctx: ctx)
        try? ctx.save()
        Haptics.success()
        dismiss()
    }
}
