import Foundation

// Strength workouts between iPhone and Apple Watch. A workout open on the iPhone can be ticked off from the Watch, and
// one done on the Watch alone (the iPhone in a locker) lands in your history when they're next in range.

@MainActor
enum LiftLink {
    /// The saved workout changed because of a tap on the Watch.
    nonisolated static let changed = Notification.Name("keel.lift.changed")
    /// It was finished on the Watch (object: its id).
    nonisolated static let ended = Notification.Name("keel.lift.ended")

    static var restEnds: Date?
    private static let appliedKey = "kitlocal.watch.lift.applied", recordedKey = "kitlocal.watch.lift.recorded"
    private static var ready: [WatchLift] = []
    private static var pending: Task<Void, Never>?

    private static func list(_ key: String) -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    private static func remember(_ id: UUID, _ key: String) {
        UserDefaults.standard.set(Array((list(key).filter { $0 != id.uuidString } + [id.uuidString]).suffix(80)), forKey: key)
    }

    /// Bundled, so holding down a stepper sends one update.
    static func push() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            WatchBridge.shared.pushLift()
        }
    }

    // MARK: What the Watch is told

    static func board(rebuild: Bool = false) -> WatchLiftBoard {
        if rebuild || ready.isEmpty { ready = readyLifts() }
        let open = WorkoutDraft.current.flatMap { $0.end == nil ? lift(from: $0) : nil }
        return WatchLiftBoard(active: open, ready: ready, applied: list(appliedKey).compactMap(UUID.init(uuidString:)),
                              restEnds: open == nil ? nil : restEnds.flatMap { $0 > Date() ? $0 : nil }, stamp: Date().timeIntervalSince1970)
    }

    /// Today's workout for your goal, equipment and recovery, then your routines.
    private static func readyLifts() -> [WatchLift] {
        let d = UserDefaults.standard
        let kit = d.string(forKey: WorkoutBuilder.kitKey) ?? TrainingKit.gym.rawValue
        let plan = WorkoutBuilder.build(tide: BodyScores.today()?.tide, goal: TrainingGoal(rawValue: d.string(forKey: WorkoutBuilder.goalKey) ?? "") ?? .general,
                                        kit: TrainingKit(rawValue: kit) ?? .gym, fatigue: StrengthStore.fatigue(), weekSets: StrengthStore.setsPerMuscle(),
                                        gear: TrainingPlace.gear(kit), place: TrainingPlace.label(kit))
        let mine = StrengthStore.routines.prefix(10).map { StrengthStore.session(from: $0) }
        return ([plan.session] + mine).filter { !$0.exercises.isEmpty }.map { lift(from: $0) }
    }

    static func lift(from s: StrengthSession) -> WatchLift {
        let rest = UserDefaults.standard.integer(forKey: "strength.rest")
        let moves: [WatchLift.Move] = s.exercises.map { e in
            let ex = ExerciseLibrary.exercise(e.exerciseId)
            let weighted = !(ex?.bodyweight ?? false)
            let before = StrengthStore.last(e.exerciseId)?.sets.filter { $0.done && !$0.warmup } ?? []
            let name = ex?.name ?? e.exerciseId.replacingOccurrences(of: "custom-", with: "").replacingOccurrences(of: "-", with: " ").capitalized
            return WatchLift.Move(id: e.id, exercise: e.exerciseId, name: name,
                                  measure: ex?.minutes == true ? "min" : ex?.timed == true ? "sec" : "reps", weighted: weighted,
                                  last: before.prefix(8).map { weighted ? "\(WatchLift.number($0.weight)) × \($0.reps)" : "\($0.reps)" },
                                  sets: e.sets.map { WatchLift.Row(id: $0.id, reps: $0.reps, weight: $0.weight, done: $0.done, warmup: $0.warmup, rpe: $0.rpe) })
        }
        return WatchLift(id: s.id, name: s.name, start: s.start, end: s.end, moves: moves, unit: StrengthStore.unit, step: StrengthStore.increment, rest: rest > 0 ? rest : 90)
    }

    static func session(from l: WatchLift) -> StrengthSession {
        StrengthSession(id: l.id, name: l.name, start: l.start, end: l.end, exercises: l.moves.map { m in
            LoggedExercise(id: m.id, exerciseId: m.exercise, sets: m.sets.map { liftSet($0) })
        })
    }
    private static func liftSet(_ r: WatchLift.Row) -> LiftSet { LiftSet(id: r.id, reps: r.reps, weight: r.weight, done: r.done, warmup: r.warmup, rpe: r.rpe) }

    // MARK: What the Watch tells us

    static func recordedOnWatch(_ id: UUID) { remember(id, recordedKey) }
    static func isRecordedOnWatch(_ id: UUID) -> Bool { list(recordedKey).contains(id.uuidString) }

    static func receive(_ e: WatchLift.Edit) {
        guard !list(appliedKey).contains(e.id.uuidString) else { return }
        remember(e.id, appliedKey)
        if var open = WorkoutDraft.current, open.id == e.lift {
            apply(e, to: &open)
            WorkoutDraft.save(open)
            NotificationCenter.default.post(name: changed, object: nil)
        } else if var old = StrengthStore.sessions.first(where: { $0.id == e.lift }) {
            // Finished on the iPhone before this tap reached it.
            apply(e, to: &old)
            StrengthStore.sessions = StrengthStore.sessions.map { $0.id == old.id ? old : $0 }
        }
    }

    /// The same rule as ticking a set on the iPhone.
    static func apply(_ e: WatchLift.Edit, to s: inout StrengthSession) {
        guard let x = s.exercises.firstIndex(where: { $0.id == e.move }) else { return }
        guard let i = s.exercises[x].sets.firstIndex(where: { $0.id == e.row.id }) else { s.exercises[x].sets.append(liftSet(e.row)); return }
        let before = s.exercises[x].sets[i].done
        s.exercises[x].sets[i] = liftSet(e.row)
        if e.row.done, !before { WorkoutFlow.complete(&s, .init(exercise: x, set: i)) }
    }

    static func finish(_ l: WatchLift, recorded: Bool) {
        if recorded { recordedOnWatch(l.id) } else { UserDefaults.standard.set(list(recordedKey).filter { $0 != l.id.uuidString }, forKey: recordedKey) }
        if var open = WorkoutDraft.current, open.id == l.id {
            merge(l, into: &open)
            open.end = l.end ?? Date()
            restEnds = nil
            Kit.cancel(["strength.rest"])
            StrengthStore.finish(open)
            NotificationCenter.default.post(name: ended, object: l.id)
        } else if var old = StrengthStore.sessions.first(where: { $0.id == l.id }) {
            merge(l, into: &old)
            StrengthStore.sessions = StrengthStore.sessions.map { $0.id == old.id ? old : $0 }
        } else {
            StrengthStore.record(session(from: l))          // done on the Watch alone; a workout open on the iPhone stays open
        }
    }

    /// Sets done on the Watch, in case a tap hasn't arrived yet. Nothing done on the iPhone is undone.
    static func merge(_ l: WatchLift, into s: inout StrengthSession) {
        for m in l.moves {
            guard let x = s.exercises.firstIndex(where: { $0.id == m.id }) else { continue }
            for r in m.sets where r.done {
                if let i = s.exercises[x].sets.firstIndex(where: { $0.id == r.id }) { s.exercises[x].sets[i] = liftSet(r) } else { s.exercises[x].sets.append(liftSet(r)) }
            }
        }
    }
}
