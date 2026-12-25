import SwiftUI
import MapKit
import PhotosUI

// Where you train and what's there: pick your equipment (or none), save your gyms, and change a workout before you start.

/// The place workouts are built for. Saved under the same setting as before: "gym" (everything), "dumbbells",
/// "bodyweight" (nothing at all), and now "custom" (the list you ticked) or "gym:<id>" (one of your gyms).
@MainActor
enum TrainingPlace {
    static let gymsKey = "strength.gyms", customKey = "strength.gear"
    static var raw: String { UserDefaults.standard.string(forKey: WorkoutBuilder.kitKey) ?? TrainingKit.gym.rawValue }

    static var gyms: [Gym] {
        get { LocalLog.load(gymsKey) }
        set { LocalLog.save(newValue, gymsKey) }
    }
    static var custom: Set<Gear> {
        get { Set((UserDefaults.standard.string(forKey: customKey) ?? "").split(separator: ",").compactMap { Gear(rawValue: String($0)) }) }
        set { UserDefaults.standard.set(Gear.allCases.filter { newValue.contains($0) }.map(\.rawValue).joined(separator: ","), forKey: customKey) }
    }

    static func gym(_ raw: String) -> Gym? {
        guard raw.hasPrefix("gym:") else { return nil }
        let id = String(raw.dropFirst(4))
        return gyms.first(where: { $0.id.uuidString == id })
    }
    static func value(_ g: Gym) -> String { "gym:" + g.id.uuidString }

    /// What's there. Nil means everything (also when a saved gym was deleted on another device).
    static func gear(_ raw: String) -> Set<Gear>? {
        switch raw {
        case "dumbbells": return [.dumbbells, .bench, .kettlebells, .bands]
        case "bodyweight": return []
        case "custom": return custom
        default: return gym(raw)?.items
        }
    }

    static func label(_ raw: String) -> String {
        switch raw {
        case "custom": return "My own list"
        case "gym": return "Everything"
        default: return gym(raw)?.name ?? TrainingKit(rawValue: raw)?.label ?? "Everything"
        }
    }

    private static var needs: [String: Set<Gear>] = [:]        // worked out once per exercise
    static func needs(_ ex: Exercise) -> Set<Gear> {
        let key = ex.name + "|" + ex.equipment
        if let n = needs[key] { return n }
        let n = EquipmentDatabase.needs(ex.name) ?? GearNeeds.of(name: ex.name, equipment: ex.equipment)
        needs[key] = n
        return n
    }
    static func fits(_ ex: Exercise, _ gear: Set<Gear>?) -> Bool {
        guard let gear else { return true }
        return needs(ex).isSubset(of: gear)
    }

    /// Exercises for the same muscles that you can do here, closest first, ones you've done before ahead of new ones.
    static func alternatives(to ex: Exercise, gear: Set<Gear>?, not used: Set<String>) -> [Exercise] {
        let p = ex.primary.map(\.rawValue), s = ex.secondary.map(\.rawValue)
        let core = Set(ExerciseLibrary.core.map(\.id))
        var scored: [(ex: Exercise, score: Int)] = []
        for e in ExerciseLibrary.all where e.id != ex.id && !used.contains(e.id) && e.category == ex.category && fits(e, gear) {
            var score = WorkoutEdit.swapScore(primary: e.primary.map(\.rawValue), secondary: e.secondary.map(\.rawValue), of: p, s)
            guard score > 0 else { continue }
            if core.contains(e.id) { score += 3 }                       // the well-known ones before the unusual ones
            if StrengthStore.last(e.id) != nil { score += 4 }
            scored.append((e, score))
        }
        return scored.sorted { $0.score > $1.score }.prefix(60).map { $0.ex }
    }

    /// Exercises in a workout that need something you don't have here.
    static func missing(in s: StrengthSession, gear: Set<Gear>?) -> [LoggedExercise] {
        guard gear != nil else { return [] }
        return s.exercises.filter { e in ExerciseLibrary.exercise(e.exerciseId).map { !fits($0, gear) } ?? false }
    }

    /// The same workout with every exercise you can't do here changed for the closest one you can.
    static func adapted(_ s: StrengthSession, gear: Set<Gear>?) -> StrengthSession {
        var out = s
        for e in missing(in: s, gear: gear) {
            guard let i = out.exercises.firstIndex(where: { $0.id == e.id }), let ex = ExerciseLibrary.exercise(e.exerciseId) else { continue }
            let used = Set(out.exercises.map(\.exerciseId))
            if let best = alternatives(to: ex, gear: gear, not: used).first { out.exercises[i] = swapped(e, for: best) }
        }
        return out
    }

    /// Same number of sets and reps, with a weight that suits the new exercise.
    static func swapped(_ e: LoggedExercise, for ex: Exercise) -> LoggedExercise {
        var new = StrengthStore.fresh(ex)
        let count = max(1, e.sets.filter { !$0.warmup }.count)
        let model = new.sets.first(where: { !$0.warmup }) ?? LiftSet(reps: 10, weight: 0)
        let old = ExerciseLibrary.exercise(e.exerciseId)
        let sameKind = old?.timed == ex.timed && old?.minutes == ex.minutes
        let reps = sameKind ? (e.sets.first(where: { !$0.warmup })?.reps ?? model.reps) : model.reps
        new.sets = (0..<count).map { _ in LiftSet(reps: reps, weight: model.weight) }
        return new
    }
}

// MARK: - Choosing equipment

struct EquipmentView: View {
    @AppStorage(WorkoutBuilder.kitKey) private var raw = TrainingKit.gym.rawValue
    @State private var gyms: [Gym] = []
    @State private var custom: Set<Gear> = []
    @State private var adding = false
    @State private var editing: Gym?

    var body: some View {
        List {
            Section {
                ForEach(gyms) { g in
                    HStack {
                        choice(TrainingPlace.value(g), g.name, detail(g), "building.2")
                        Button("Edit") { editing = g }.buttonStyle(.borderless).font(DS.Font.caption)
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { remove(g) }
                    }
                }
                Button("Add a gym", systemImage: "plus") { adding = true }
            } header: { Text("My gyms") } footer: {
                Text("Find your gym on the map and Keel fills in its equipment. Check the list once and it's saved.")
            }
            Section("Anywhere") {
                choice("bodyweight", "No equipment", "Just you and the floor", "figure.core.training")
                choice("dumbbells", TrainingKit.dumbbells.label, "Dumbbells, bench, kettlebells and bands", "dumbbell")
                choice("gym", "Everything", "Any exercise in Keel", "square.grid.2x2")
                choice("custom", "My own list", custom.isEmpty ? "Tick exactly what you have" : "\(custom.count) kinds of equipment", "checklist")
            }
            if raw == "custom" { GearChecklist(gear: $custom) }
        }
        .navigationTitle("Equipment")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { gyms = TrainingPlace.gyms; custom = TrainingPlace.custom }
        .onChange(of: custom) { _, c in if c != TrainingPlace.custom { TrainingPlace.custom = c } }
        .sheet(isPresented: $adding) { AddGymView { g in save(g); raw = TrainingPlace.value(g) } }
        .sheet(item: $editing) { g in
            NavigationStack { GymEditor(gym: g, isNew: false) { save($0) } }
        }
    }

    private func detail(_ g: Gym) -> String {
        let n = "\(g.items.count) kinds of equipment"
        guard let a = g.address, !a.isEmpty else { return n }
        return n + " · " + a
    }

    private func choice(_ value: String, _ title: String, _ detail: String, _ icon: String) -> some View {
        Button { raw = value; Haptics.tap() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(BodyStyle.swell).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(DS.Palette.ink)
                    Text(detail).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                }
                Spacer(minLength: 0)
                if raw == value { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(DS.Palette.calm) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(raw == value ? .isSelected : [])
    }

    private func save(_ g: Gym) {
        var all = TrainingPlace.gyms
        if let i = all.firstIndex(where: { $0.id == g.id }) { all[i] = g } else { all.append(g) }
        TrainingPlace.gyms = all
        gyms = all
    }
    private func remove(_ g: Gym) {
        TrainingPlace.gyms = TrainingPlace.gyms.filter { $0.id != g.id }
        gyms = TrainingPlace.gyms
        if raw == TrainingPlace.value(g) { raw = TrainingKit.gym.rawValue }
    }
}

/// Every kind of equipment, ticked or not.
struct GearChecklist: View {
    @Binding var gear: Set<Gear>
    var body: some View {
        ForEach(Gear.Group.allCases) { group in
            Section {
                ForEach(group.items) { g in
                    Button {
                        if gear.contains(g) { gear.remove(g) } else { gear.insert(g) }
                        Haptics.tap()
                    } label: {
                        HStack {
                            Text(g.name).foregroundStyle(DS.Palette.ink)
                            Spacer()
                            Image(systemName: gear.contains(g) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(gear.contains(g) ? DS.Palette.calm : DS.Palette.inkSoft)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(gear.contains(g) ? .isSelected : [])
                }
            } header: {
                HStack {
                    Text(group.rawValue)
                    Spacer()
                    let all = gear.isSuperset(of: group.items)
                    Button(all ? "None" : "All") {
                        if all { gear.subtract(group.items) } else { gear.formUnion(group.items) }
                    }
                    .font(.caption.weight(.semibold)).textCase(nil)
                    .accessibilityLabel(all ? "Clear \(group.rawValue)" : "Select all \(group.rawValue)")
                }
            }
        }
    }
}

// MARK: - Adding a gym

struct AddGymView: View {
    var save: (Gym) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [GymPlace] = []
    @State private var searching = false
    @State private var searched = false
    @State private var draft: Gym?

    var body: some View {
        NavigationStack {
            List {
                if searching { HStack { ProgressView(); Text("Looking for gyms") }.foregroundStyle(DS.Palette.inkSoft) }
                if searched && results.isEmpty && !searching { Text("No gym found. Try its name with the town, or add it yourself.").foregroundStyle(DS.Palette.inkSoft) }
                Section {
                    ForEach(results) { p in
                        Button { pick(p) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                                Text(detail(p)).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
                            }
                        }
                    }
                } footer: {
                    if !results.isEmpty { Text("Places from Apple Maps and \(OpenStreetMap.credit).") }
                }
                Section {
                    Button("Add it without searching", systemImage: "square.and.pencil") {
                        let name = query.trimmingCharacters(in: .whitespaces)
                        var g = Gym(name: name, gear: [])
                        g.items = GymKind.guess(name).gear
                        draft = g
                    }
                }
            }
            .navigationTitle("Add a gym").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Gym name or town")
            .onSubmit(of: .search) { Task { await find(query) } }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { if results.isEmpty, CLLocationManager().location != nil { await find("gym") } }      // ones near you, if Keel may know where you are
            .navigationDestination(item: $draft) { g in
                GymEditor(gym: g, isNew: true) { done in save(done); dismiss() }
            }
        }
    }

    private func detail(_ p: GymPlace) -> String {
        if p.osm?.outdoor == true { return p.address.isEmpty ? "Outdoor, free to use" : "Outdoor · " + p.address }
        return p.address.isEmpty ? "Gym" : p.address
    }

    private func find(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        req.resultTypes = .pointOfInterest
        if q == "gym" { req.pointOfInterestFilter = MKPointOfInterestFilter(including: [.fitnessCenter]) }
        let here = CLLocationManager().location?.coordinate
        if let here { req.region = MKCoordinateRegion(center: here, latitudinalMeters: 15_000, longitudinalMeters: 15_000) }
        let items = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
        guard !Task.isCancelled else { return }
        let apple = items.enumerated().map { i, item in
            GymPlace(id: "apple\(i)", name: item.name ?? q, address: item.placemark.title ?? "", latitude: item.placemark.coordinate.latitude,
                     longitude: item.placemark.coordinate.longitude, website: item.url?.absoluteString, osm: nil)
        }
        results = apple
        // OpenStreetMap around the first place found (or you): more gyms, outdoor ones, and what they're for.
        let first = apple.first.map { ($0.latitude, $0.longitude) }
        let center = q == "gym" ? here.map { ($0.latitude, $0.longitude) } ?? first : first ?? here.map { ($0.latitude, $0.longitude) }
        if let center {
            var osm = await OpenStreetMap.near(latitude: center.0, longitude: center.1)
            guard !Task.isCancelled else { return }
            if q != "gym", !apple.isEmpty {
                // You searched for one: only add others with that name, or right beside it.
                let want = GymPlace.letters(q)
                osm = osm.filter { o in GymPlace.letters(o.name).contains(want) || GymPlace.meters(center, (o.latitude, o.longitude)) < 1_500 }
            }
            results = GymPlace.merged(apple, osm, from: center)
        }
        searching = false
        searched = true
    }

    private func pick(_ p: GymPlace) {
        var g = Gym(name: p.name, gear: [])
        if let o = p.osm, o.outdoor { g.items = o.gear }
        else {
            g.items = (p.osm?.kind ?? GymKind.guess(p.name)).gear.union(p.osm?.gear ?? [])
            g.kind = p.osm?.kind?.rawValue
        }
        g.outdoor = p.osm?.outdoor
        g.address = p.address
        g.latitude = p.latitude
        g.longitude = p.longitude
        g.website = p.website
        draft = g
    }
}

/// One gym: its name and what it has. A new one is filled in from the databases and its website first.
struct GymEditor: View {
    @State var gym: Gym
    let isNew: Bool
    var save: (Gym) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var gear: Set<Gear> = []
    @State private var kind = GymKind.big
    @State private var ready = false
    @State private var status = ""
    @State private var busy = false
    @State private var share = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var camera = false

    private var key: String? {
        guard let lat = gym.latitude, let lon = gym.longitude else { return nil }
        return GymShare.key(name: gym.placeName ?? gym.name, latitude: lat, longitude: lon)
    }

    var body: some View {
        List {
            Section {
                TextField("Gym name", text: $gym.name)
                if let a = gym.address, !a.isEmpty { Text(a).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
            }
            fill
            GearChecklist(gear: $gear)
            if key != nil, KeelServer.isConfigured {
                Section {
                    Toggle("Share this list with other Keel users", isOn: $share)
                } footer: { Text("Anyone adding this gym starts from the equipment most people report. Only the gym and its equipment are shared, never who sent it.") }
            }
        }
        .navigationTitle(isNew ? "Check the equipment" : gym.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { finish() }.disabled(gym.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !isNew { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            guard !ready else { return }
            gear = gym.items
            kind = gym.kind.flatMap { GymKind(rawValue: $0) } ?? GymKind.guess(gym.name)
            share = gym.shared == true
            if isNew { gym.placeName = gym.name }
            ready = true
            if isNew { await look() }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var images: [UIImage] = []
                for i in items { if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d) { images.append(img) } }
                photos = []
                await read(images)
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraCapture { img in camera = false; if let img { Task { await read([img]) } } }.ignoresSafeArea()
        }
    }

    private var fill: some View {
        Section {
            Picker("Start from", selection: Binding(get: { kind }, set: { k in kind = k; gym.kind = k.rawValue; gear = k.gear; status = "" })) { ForEach(GymKind.allCases) { Text($0.label).tag($0) } }
            if key != nil || gym.website != nil {
                Button("Look it up again", systemImage: "arrow.clockwise") { Task { await look() } }.disabled(busy)
            }
            if MealVision.canSharpen {
                PhotosPicker(selection: $photos, maxSelectionCount: 3, matching: .images) { Label("Read photos of the gym", systemImage: "photo.on.rectangle") }.disabled(busy)
                if CameraCapture.available { Button("Take a photo of the gym", systemImage: "camera") { camera = true }.disabled(busy) }
            }
            if busy { HStack { ProgressView(); Text("Looking for equipment") }.foregroundStyle(DS.Palette.inkSoft) }
            if !status.isEmpty { Text(status).font(.callout) }
        } header: { Text("Fill in the equipment") } footer: {
            Text("Keel uses what other members of this gym report. If nobody has yet, it starts from the kind of gym and adds what the gym's website or your photos show. Untick anything it doesn't have.")
        }
    }

    private func finish() {
        gym.items = gear
        gym.name = gym.name.trimmingCharacters(in: .whitespaces)
        if let key, KeelServer.isConfigured {
            // Sent when you share it; taken back when you stop.
            if share {
                let body: [String: Any] = ["key": key, "name": gym.placeName ?? gym.name, "gear": gym.gear]
                Task { _ = await KeelServer.call("gyms", method: "POST", body: body) }
            } else if gym.shared == true {
                Task { _ = await KeelServer.call("gyms", method: "POST", body: ["key": key, "remove": true]) }
            }
            gym.shared = share
        }
        save(gym); Haptics.success(); dismiss()
    }

    /// Other members' list first. Only when there isn't one: the gym's own website.
    private func look() async {
        busy = true
        defer { busy = false }
        if let key, let json = await KeelServer.call("gyms", method: "POST", body: ["key": key]), let a = GymShare.answer(json), a.lists > 0, !a.gear.isEmpty {
            gear = a.gear
            status = a.lists == 1 ? "Filled in from a list by another member." : "Filled in from \(a.lists) lists by members."
            return
        }
        if gym.outdoor == true { status = "From \(OpenStreetMap.credit)."; return }
        guard let w = gym.website, let url = URL(string: w) else { return }
        add(await GymReader.website(url), from: "Its website", plural: false)
    }
    private func read(_ images: [UIImage]) async {
        guard !images.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            add(try await GymReader.photos(images), from: "The photos", plural: true)
        } catch {
            status = "Keel couldn't read the photos. Try again in a moment."
        }
    }
    private func add(_ found: Set<Gear>, from what: String, plural: Bool) {
        let new = found.subtracting(gear)
        gear.formUnion(found)
        if found.isEmpty { status = what + (plural ? " don't" : " doesn't") + " show any equipment. The list below is the usual for this kind of gym." }
        else if new.isEmpty { status = what + (plural ? " match" : " matches") + " the list below." }
        else { status = "Added from " + what.lowercased() + ": " + Gear.allCases.filter { new.contains($0) }.map(\.name).joined(separator: ", ") + "." }
    }
}

/// Reads what a gym has from its own website or from photos.
enum GymReader {
    /// The page Apple Maps links to, plus up to three pages on the same site about equipment or amenities.
    static func website(_ start: URL) async -> Set<Gear> {
        guard let home = secure(start), let html = await page(home) else { return [] }
        var found = Gear.found(in: text(html))
        for u in links(html, base: home).prefix(3) {
            if let h = await page(u) { found.formUnion(Gear.found(in: text(h))) }
        }
        return found
    }

    private static func secure(_ u: URL) -> URL? {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.host != nil else { return nil }
        c.scheme = "https"
        return c.url
    }
    private static func page(_ u: URL) async -> String? {
        var req = URLRequest(url: u)
        req.timeoutInterval = 10
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200, d.count < 4_000_000 else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    /// The words people see: no scripts, styles or tags.
    private static func text(_ html: String) -> String {
        html.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
    private static func links(_ html: String, base: URL) -> [URL] {
        guard let re = try? NSRegularExpression(pattern: "href=[\"']([^\"'#]*(?:equipment|amenit|facilit|weight|strength|gym-floor)[^\"'#]*)[\"']", options: .caseInsensitive) else { return [] }
        var out: [URL] = []
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            guard let u = URL(string: ns.substring(with: m.range(at: 1)), relativeTo: base)?.absoluteURL, u.host == base.host, let s = secure(u) else { continue }
            let ext = s.pathExtension.lowercased()
            if ["css", "js", "png", "jpg", "jpeg", "webp", "svg", "pdf", "ico"].contains(ext) { continue }
            if s != base && !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// Up to three photos, read by your Keel server or your own AI key.
    @MainActor static func photos(_ images: [UIImage]) async throws -> Set<Gear> {
        let jpegs = images.prefix(3).compactMap { MealVision.resized($0, maxSide: 1536).jpegData(compressionQuality: 0.8) }
        let names = Gear.allCases.map(\.rawValue)
        let list: [String: Any] = ["type": "array", "items": ["type": "string", "enum": names] as [String: Any]]
        let schema: [String: Any] = ["type": "object", "additionalProperties": false, "required": ["items"], "properties": ["items": list] as [String: Any]]
        let key = Gear.allCases.map { $0.rawValue + " = " + $0.name }.joined(separator: "; ")
        let system = "You identify gym equipment in photos. List only equipment you can clearly see. Use these codes: " + key + ". Ignore people."
        let user = "Which equipment is in these photos of a gym?"
        let data: Data
        if KeelServer.serverClaude {
            do {
                data = try await KeelServer.vision(task: "gym_photo", system: system, user: user, schema: schema, images: jpegs)
            } catch {
                guard let p = DirectAI.visionProvider else { throw error }
                data = try await DirectAI.json(task: "gym_photo", system: system, user: user, schema: schema, images: jpegs, provider: p)
            }
        } else if let p = DirectAI.visionProvider {
            data = try await DirectAI.json(task: "gym_photo", system: system, user: user, schema: schema, images: jpegs, provider: p)
        } else { throw DirectAI.Failure.empty }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return Set(((obj?["items"] as? [String]) ?? []).compactMap { Gear(rawValue: $0) })
    }
}

// MARK: - Changing a workout before you start

struct WorkoutPlanEditor: View {
    @State var session: StrengthSession
    let place: String
    var done: (StrengthSession) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var swapping: LoggedExercise?
    @State private var saved = false

    var body: some View {
        let gear = TrainingPlace.gear(place)
        List {
            Section { TextField("Workout name", text: $session.name) }
            Section {
                if session.exercises.isEmpty { Text("No exercises yet.").foregroundStyle(DS.Palette.inkSoft) }
                ForEach($session.exercises) { $e in row($e, gear) }
                    .onDelete { session.exercises.remove(atOffsets: $0) }
                    .onMove { session.exercises.move(fromOffsets: $0, toOffset: $1) }
                Button("Add exercises", systemImage: "plus") { adding = true }
            } header: {
                HStack { Text("Exercises"); Spacer(); EditButton().font(.caption.weight(.semibold)).textCase(nil) }
            } footer: { Text("Equipment: \(TrainingPlace.label(place)). Swipe to remove an exercise.") }
            let missing = TrainingPlace.missing(in: session, gear: gear)
            if !missing.isEmpty {
                Section {
                    Button("Swap all \(missing.count) for ones I can do here", systemImage: "arrow.triangle.2.circlepath") {
                        session = TrainingPlace.adapted(session, gear: gear); Haptics.success()
                    }
                }
            }
            Section {
                Button(saved ? "Saved to my routines" : "Save as a routine", systemImage: saved ? "checkmark" : "square.and.arrow.down") { saveRoutine() }
                    .disabled(saved || session.exercises.isEmpty)
            }
        }
        .navigationTitle("Edit workout").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { done(session); dismiss() } }
        }
        .sheet(isPresented: $adding) {
            ExercisePicker(already: session.exercises.map(\.exerciseId)) { picked in
                session.exercises += picked.map { StrengthStore.fresh($0) }
                adding = false
            }
        }
        .sheet(item: $swapping) { e in
            SwapExerciseView(exerciseId: e.exerciseId, used: Set(session.exercises.map(\.exerciseId))) { ex in
                if let i = session.exercises.firstIndex(where: { $0.id == e.id }) { session.exercises[i] = TrainingPlace.swapped(e, for: ex) }
                swapping = nil
            }
        }
    }

    private func row(_ e: Binding<LoggedExercise>, _ gear: Set<Gear>?) -> some View {
        let ex = ExerciseLibrary.exercise(e.wrappedValue.exerciseId)
        let fits = ex.map { TrainingPlace.fits($0, gear) } ?? true
        let reps = e.wrappedValue.sets.first?.reps ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ex?.name ?? "Exercise").foregroundStyle(DS.Palette.ink)
                Spacer()
                Button("Swap") { swapping = e.wrappedValue }.buttonStyle(.bordered).controlSize(.small)
            }
            if !fits, let ex {
                Text("Needs " + TrainingPlace.needs(ex).subtracting(gear ?? []).map { $0.name.lowercased() }.sorted().joined(separator: " and "))
                    .font(.caption).foregroundStyle(.orange)
            }
            Stepper(e.wrappedValue.sets.count == 1 ? "1 set" : "\(e.wrappedValue.sets.count) sets", value: sets(e), in: 1...12).font(.callout)
            Stepper(amount(reps, ex), value: repsBinding(e), in: 1...600, step: ex?.timed == true ? 5 : 1).font(.callout)
        }
        .padding(.vertical, 4)
    }

    private func amount(_ reps: Int, _ ex: Exercise?) -> String {
        if ex?.minutes == true { return "\(reps) min" }
        if ex?.timed == true { return "\(reps) seconds" }
        return reps == 1 ? "1 rep" : "\(reps) reps"
    }
    private func sets(_ e: Binding<LoggedExercise>) -> Binding<Int> {
        Binding(get: { e.wrappedValue.sets.count }, set: { n in
            var s = e.wrappedValue.sets
            while s.count > max(1, n) { s.removeLast() }
            while s.count < n { s.append(LiftSet(reps: s.last?.reps ?? 10, weight: s.last?.weight ?? 0)) }
            e.wrappedValue.sets = s
        })
    }
    private func repsBinding(_ e: Binding<LoggedExercise>) -> Binding<Int> {
        Binding(get: { e.wrappedValue.sets.first?.reps ?? 0 }, set: { n in
            for i in e.wrappedValue.sets.indices { e.wrappedValue.sets[i].reps = n }
        })
    }

    private func saveRoutine() {
        let items = session.exercises.map { StrengthRoutine.Item(exerciseId: $0.exerciseId, sets: $0.sets.count, reps: $0.sets.first?.reps ?? 10) }
        StrengthStore.routines = StrengthStore.routines + [StrengthRoutine(name: session.name.isEmpty ? "My workout" : session.name, items: items)]
        saved = true
        Haptics.success()
    }
}

/// Other exercises for the same muscles, using what you have.
struct SwapExerciseView: View {
    let exerciseId: String
    let used: Set<String>
    var pick: (Exercise) -> Void
    @AppStorage(WorkoutBuilder.kitKey) private var place = TrainingKit.gym.rawValue
    @Environment(\.dismiss) private var dismiss
    @State private var options: [Exercise] = []
    @State private var loaded = false
    @State private var search = false
    @State private var equipment = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { equipment = true } label: { LabeledContent("Equipment", value: TrainingPlace.label(place)) }
                    Button("Search every exercise", systemImage: "magnifyingglass") { search = true }
                }
                Section("Works the same muscles") {
                    if loaded && options.isEmpty { Text("Nothing similar with this equipment. Change the equipment or search every exercise.").foregroundStyle(DS.Palette.inkSoft) }
                    ForEach(options) { ex in
                        Button { pick(ex); Haptics.success() } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ex.name).foregroundStyle(DS.Palette.ink)
                                Text(detail(ex)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Swap \(ExerciseLibrary.exercise(exerciseId)?.name ?? "exercise")").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: place) { load() }
            .sheet(isPresented: $equipment, onDismiss: load) { EquipmentSheet() }
            .sheet(isPresented: $search) {
                ExercisePicker(already: Array(used)) { picked in search = false; if let ex = picked.first { pick(ex) } }
            }
        }
    }
    private func detail(_ ex: Exercise) -> String {
        let need = TrainingPlace.needs(ex).map(\.name).sorted().joined(separator: ", ")
        return ex.primary.map(\.name).joined(separator: ", ") + " · " + (need.isEmpty ? "No equipment" : need)
    }
    private func load() {
        if let ex = ExerciseLibrary.exercise(exerciseId) { options = TrainingPlace.alternatives(to: ex, gear: TrainingPlace.gear(place), not: used) }
        loaded = true
    }
}

/// The equipment page as a sheet, from a workout.
struct EquipmentSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            EquipmentView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
