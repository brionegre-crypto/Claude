import SwiftUI

// MARK: - Training together
//
// A weekly goal, how many workouts each person did, and workouts you can copy. A team sees nothing from you until
// you turn it on, one thing at a time, and turning something off takes back what was sent.

struct TeamTrainWeek: Codable {
    struct Health: Codable, Hashable { var sleep: Int?; var tide: Int?; var heart: Int?; var at: Double }
    struct Person: Codable, Identifiable, Hashable { var id: String; var name: String; var sharing: Bool; var count: Int; var health: Health? }
    struct Workout: Codable, Identifiable, Hashable { var id: String; var uid: String; var by: String; var at: Double; var minutes: Int; var name: String; var data: TeamData? }
    var goal: Int; var total: Int; var people: [Person]; var workouts: [Workout]
}

@MainActor
enum TeamTraining {
    /// The workout as others get it: exercises and sets, without how you felt or what you wrote.
    static func details(_ s: StrengthSession) -> TeamData {
        var w = s
        w.note = nil; w.feeling = nil
        w.exercises = s.exercises.map { var e = $0; e.note = ""; return e }
        var d = TeamData()
        d.workout = w; d.unit = StrengthStore.unit; d.best = best(s)
        return d
    }
    /// "Squat best 225 lb": the heaviest lift.
    static func best(_ s: StrengthSession) -> String? {
        guard let top = s.workingSets.filter({ $0.1.weight > 0 }).max(by: { $0.1.weight < $1.1.weight }),
              let ex = ExerciseLibrary.exercise(top.0.exerciseId) else { return nil }
        return "\(ex.name) best \(StrengthStore.format(top.1.weight)) \(StrengthStore.unit)"
    }

    /// Someone else's workout as one of yours to do: nothing ticked, their pounds or kilos in yours.
    static func fresh(_ s: StrengthSession, factor: Double) -> StrengthSession {
        var w = StrengthSession(name: s.name)
        w.exercises = s.exercises.filter { ExerciseLibrary.exercise($0.exerciseId) != nil }.map { e in
            LoggedExercise(exerciseId: e.exerciseId, sets: e.sets.map { LiftSet(reps: $0.reps, weight: ($0.weight * factor * 2).rounded() / 2, warmup: $0.warmup) })
        }
        return w
    }
    static func factor(from: String?, to: String) -> Double {
        from == "kg" && to == "lb" ? 2.20462 : from == "lb" && to == "kg" ? 0.453592 : 1
    }
    static func copy(_ s: StrengthSession) -> String {
        let items = fresh(s, factor: 1).exercises.map { e in
            StrengthRoutine.Item(exerciseId: e.exerciseId, sets: max(1, e.sets.filter { !$0.warmup }.count), reps: e.sets.last?.reps ?? 8)
        }
        guard !items.isEmpty else { return "None of these exercises are in your library" }
        StrengthStore.routines += [StrengthRoutine(name: TeamAdopt.free(s.name, taken: StrengthStore.routines.map(\.name)), items: items)]
        return "Saved to your workout routines"
    }

    /// A finished workout goes to the teams you chose to share workouts (or just the count) with.
    static func post(_ s: StrengthSession, to only: [Team]? = nil) {
        guard Crew.available else { return }
        for t in only ?? TeamStore.shared.groups {
            guard let share = t.me?.share, !t.isGuest, share.count || share.workouts else { continue }
            var body: [String: Any] = ["id": s.id.uuidString, "at": s.start.timeIntervalSince1970 * 1000, "minutes": s.minutes]
            if share.workouts { body["name"] = s.name; body["data"] = TeamServer.object(details(s)) }
            let id = t.id, sent = body
            Task { _ = try? await TeamServer.post("space/\(id)/train", sent) }
        }
    }

    static func setShare(_ team: Team, _ share: TeamShareChoice) async throws {
        let had = team.me?.share ?? TeamShareChoice()
        TeamStore.shared.take(try await TeamServer.post("space/\(team.id)/me", ["share": ["count": share.count, "workouts": share.workouts, "health": share.health]]))
        guard let now = TeamStore.shared.team(team.id) else { return }
        // Just turned on: this week's workouts count from the start.
        if (share.count && !had.count) || (share.workouts && !had.workouts) {
            for s in StrengthStore.sessions where s.start >= weekStart { post(s, to: [now]) }
        }
        if share.health && !had.health { await postHealth([now]) }
    }

    static var weekStart: Date { Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? Calendar.current.startOfDay(for: Date()) }

    static func postHealthIfDue() async {
        let on = TeamStore.shared.groups.filter { $0.me?.share.health == true }
        guard !on.isEmpty, BodyEngine.shared.today != nil, Throttle.due("teams.health", every: 4 * 3600) else { return }
        await postHealth(on)
    }
    private static func postHealth(_ teams: [Team]) async {
        guard let d = BodyEngine.shared.today else { return }
        var h: [String: Any] = [:]
        if d.asleep > 0 { h["sleep"] = Int(d.asleep.rounded()) }
        if let t = d.tide { h["tide"] = t }
        if let r = d.rhr { h["heart"] = Int(r.rounded()) }
        guard !h.isEmpty else { return }
        for t in teams { _ = try? await TeamServer.post("space/\(t.id)/me", ["health": h]) }
    }
}

struct TeamTrainView: View {
    let teamID: String
    @State private var store = TeamStore.shared
    @State private var week: TeamTrainWeek?
    @State private var error: String?
    @State private var active: StrengthSession?
    @State private var editingGoal = false
    @State private var goal = 12

    @State private var picked: TeamShareChoice?          // what you just chose, shown while it's being saved
    private var share: TeamShareChoice { picked ?? store.team(teamID)?.me?.share ?? TeamShareChoice() }

    var body: some View {
        List {
            if let w = week { weekParts(w) } else if let error { Text(error).foregroundStyle(.red) } else { ProgressView().frame(maxWidth: .infinity) }
            Section {
                Toggle("Workout count", isOn: choice(\.count))
                Toggle("Workouts I share", isOn: choice(\.workouts))
                Toggle("Sleep, recovery, heart rate", isOn: choice(\.health))
            } header: { Text("What this team sees from you") } footer: {
                Text("All off until you turn them on. Turning one off removes what the team had.")
            }
        }
        .navigationTitle("Training")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .fullScreenCover(item: $active) { s in
            NavigationStack { ActiveWorkoutView(session: s) { done in StrengthStore.finish(done); active = nil; Task { await load() } } }
        }
        .alert("Weekly goal", isPresented: $editingGoal) {
            TextField("Workouts", value: $goal, format: .number).keyboardType(.numberPad)
            Button("Save") {
                let g = max(0, goal)
                Task {
                    if let d = try? await TeamServer.post("space/\(teamID)/settings", ["goal": g]) { store.take(d) }
                    await load()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("How many workouts you want to do together each week.") }
    }

    @ViewBuilder private func weekParts(_ w: TeamTrainWeek) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("This week: \(w.total) workout\(w.total == 1 ? "" : "s") together").font(DS.Font.headline)
                if w.goal > 0 {
                    ProgressView(value: Double(min(w.total, w.goal)), total: Double(w.goal)).tint(DS.Palette.calm)
                }
                Button(w.goal > 0 ? "Goal \(w.goal)" : "Set a weekly goal") { goal = w.goal > 0 ? w.goal : 12; editingGoal = true }
                    .font(.subheadline).buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
        }
        Section {
            ForEach(w.people.sorted { $0.count > $1.count }) { p in
                HStack(spacing: 12) {
                    TeamBadge(name: p.name, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.id == store.team(teamID)?.me?.id ? "You" : p.name)
                        if let h = p.health, let line = Self.healthLine(h) { Text(line).font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                    }
                    Spacer()
                    Text(p.sharing ? "\(p.count) workout\(p.count == 1 ? "" : "s")" : "Not sharing").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        }
        if !w.workouts.isEmpty {
            Section("Shared") { ForEach(w.workouts) { x in workoutRow(x) } }
        }
    }

    private func workoutRow(_ x: TeamTrainWeek.Workout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                TeamBadge(name: x.by, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(x.name.isEmpty ? "Workout" : x.name).font(DS.Font.headline)
                    Text(["\(x.by), \(x.minutes) min", x.data?.best].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            if let s = x.data?.workout {
                HStack {
                    Button("Copy workout") { UndoCenter.shared.notify(TeamTraining.copy(s)); Haptics.success() }
                    Button("Do it now") {
                        let f = TeamTraining.fresh(s, factor: TeamTraining.factor(from: x.data?.unit, to: StrengthStore.unit))
                        if f.exercises.isEmpty { UndoCenter.shared.notify("None of these exercises are in your library") } else { active = f }
                    }
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    static func healthLine(_ h: TeamTrainWeek.Health) -> String? {
        guard Date().timeIntervalSince1970 * 1000 - h.at < 36 * 3_600_000 else { return nil }       // yesterday's news
        let parts = [h.sleep.map { "Slept \($0 / 60)h \($0 % 60)m" }, h.tide.map { "Recovery \($0)" }, h.heart.map { "\($0) bpm at rest" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func choice(_ path: WritableKeyPath<TeamShareChoice, Bool>) -> Binding<Bool> {
        Binding(get: { share[keyPath: path] }, set: { on in
            guard let team = store.team(teamID) else { return }
            var s = share
            s[keyPath: path] = on
            picked = s
            Task {
                do { try await TeamTraining.setShare(team, s); await load() }
                catch { UndoCenter.shared.notify("Not saved. Check your connection.") }
                picked = nil
            }
        })
    }

    private func load() async {
        do { week = try await TeamServer.get(TeamTrainWeek.self, "space/\(teamID)/train", ["from": String(Int(TeamTraining.weekStart.timeIntervalSince1970 * 1000))]) }
        catch { if week == nil { self.error = error.localizedDescription } }
    }
}
