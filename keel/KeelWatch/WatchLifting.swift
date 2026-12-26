import SwiftUI
import WatchKit
import WidgetKit

// Strength sets on your wrist: the weight and reps for this set, one tap (or a double tap of finger and thumb) when
// it's done, then the rest timer. Start one of your routines here and leave the iPhone in a locker, or tick off the
// workout that's open on it.

@MainActor @Observable
final class WatchLifting {
    static let shared = WatchLifting()

    struct Finished { var lift: WatchLift; var heart: Int; var kcal: Int; var recorded: Bool; var onPhone: Bool }
    private struct Saved: Codable { var own: WatchLift?; var edits: [WatchLift.Edit]; var joined: UUID?; var closed: [UUID]; var recording: UUID? }

    private(set) var board = WatchLiftBoard()
    private(set) var restEnds: Date?
    private(set) var finished: Finished?
    private(set) var busy = false
    var focus = 0                                       // the exercise you're on
    private var own: WatchLift?                         // started on the Watch
    private var edits: [WatchLift.Edit] = []            // taps the iPhone hasn't confirmed
    private(set) var joined: UUID?                      // the iPhone's workout you're logging here
    private var closed: [UUID] = []                     // finished here; the iPhone may not know yet
    private var recording: UUID?
    private var restTask: Task<Void, Never>?
    private static let boardKey = "lift.board", savedKey = "lift.saved"
    static let recordKey = "watch.lift.record"

    init() {
        let d = UserDefaults.standard
        if let raw = d.data(forKey: Self.boardKey), let b = WatchCoding.decode(WatchLiftBoard.self, raw) { board = b }
        guard let raw = d.data(forKey: Self.savedKey), let s = WatchCoding.decode(Saved.self, raw) else { return }
        // Half a day later it isn't the same workout any more: what you did is kept, as on iPhone.
        if let o = s.own, o.start < Date().addingTimeInterval(-12 * 3600) { leftover = o } else { own = s.own }
        edits = s.edits; joined = s.joined; closed = s.closed; recording = s.recording
    }
    private var leftover: WatchLift?

    /// The workout open on the iPhone, with your taps on top.
    var onPhone: WatchLift? {
        guard let a = board.active, !closed.contains(a.id), a.start > Date().addingTimeInterval(-12 * 3600) else { return nil }
        return a.with(edits, applied: board.applied)
    }
    var current: WatchLift? { own ?? onPhone.flatMap { $0.id == joined ? $0 : nil } }
    var isOwn: Bool { own != nil }
    var spot: WatchLift.Spot? { current?.next(from: focus) }

    // MARK: From the iPhone

    func receive(_ data: Data) {
        guard let b = WatchCoding.decode(WatchLiftBoard.self, data), b.stamp >= board.stamp else { return }
        let before = board
        let mine = onPhone                              // with every tap so far, in case the iPhone just closed it
        board = b
        UserDefaults.standard.set(data, forKey: Self.boardKey)
        edits.removeAll { b.applied.contains($0.id) || $0.at < Date().addingTimeInterval(-12 * 3600) }
        if let was = before.active?.id, was == joined, own == nil {
            if b.active?.id != was {
                joined = nil
                rest(until: nil)
                Task { await closedOnPhone(was, mine) }
            } else if b.restEnds != before.restEnds { rest(until: b.restEnds) }
        }
        save()
    }

    /// Finished (or thrown away) on the iPhone: stop recording and keep what the Watch measured.
    private func closedOnPhone(_ id: UUID, _ lift: WatchLift?) async {
        let saved = await stopRecording(id)
        if let lift, lift.done > 0 { finished = Finished(lift: lift, heart: saved.heart, kcal: saved.kcal, recorded: saved.ok, onPhone: true) }
        WatchWorkout.shared.closeIfDone()
    }

    // MARK: Starting

    func start(_ ready: WatchLift) async {
        guard current == nil, !busy else { return }
        busy = true; defer { busy = false }
        finished = nil; focus = 0
        let lift = ready.fresh()
        own = lift
        save()
        await record(lift.id)
        WKInterfaceDevice.current().play(.start)
    }

    func join(_ lift: WatchLift) async {
        guard own == nil, !busy else { return }
        busy = true; defer { busy = false }
        finished = nil
        joined = lift.id
        focus = lift.next()?.move ?? 0
        save()
        await record(lift.id)
        if recording == lift.id { WatchStore.shared.send(.liftJoined(lift.id)) }
    }

    /// Heart rate and calories while you lift. It also keeps Keel on screen, so the rest timer can tap your wrist.
    private func record(_ id: UUID) async {
        guard UserDefaults.standard.object(forKey: Self.recordKey) as? Bool ?? true else { return }
        let w = WatchWorkout.shared
        if w.state == .running || w.state == .paused {
            if w.sport?.id == "strength" { recording = id }          // you'd already started one: that's this workout
        } else if let s = WatchSport.all.first(where: { $0.id == "strength" }) {
            await w.start(s)
            if w.state == .running { recording = id }
        }
        save()
    }

    // MARK: Logging

    private func change(_ move: WatchLift.Move, _ row: WatchLift.Row) {
        guard let lift = current else { return }
        let e = WatchLift.Edit(lift: lift.id, move: move.id, row: row)
        if own != nil { own?.apply(e) } else { edits.append(e); WatchStore.shared.send(.liftEdit(e)) }
        save()
    }

    func done(_ at: WatchLift.Spot, weight: Double, reps: Int) {
        guard let lift = current, lift.moves.indices.contains(at.move), lift.moves[at.move].sets.indices.contains(at.set) else { return }
        var row = lift.moves[at.move].sets[at.set]
        row.weight = weight; row.reps = reps; row.done = true
        change(lift.moves[at.move], row)
        focus = at.move
        lastDone = at
        let more = current?.next(from: at.move)
        WKInterfaceDevice.current().play(more == nil ? .success : .click)
        if let more { focus = more.move; rest(until: Date().addingTimeInterval(Double(lift.rest))) } else { rest(until: nil) }
    }
    private(set) var lastDone: WatchLift.Spot?

    /// How hard the set you just did was, 6 to 10. It decides whether Keel adds weight next time.
    var lastEffort: Int? {
        guard let s = lastDone, let l = current, l.moves.indices.contains(s.move), l.moves[s.move].sets.indices.contains(s.set) else { return nil }
        return l.moves[s.move].sets[s.set].rpe
    }
    func effort(_ n: Int) {
        guard let s = lastDone, let l = current, l.moves.indices.contains(s.move), l.moves[s.move].sets.indices.contains(s.set) else { return }
        var row = l.moves[s.move].sets[s.set]
        row.rpe = n
        change(l.moves[s.move], row)
        WKInterfaceDevice.current().play(.click)
    }

    func toggle(_ move: WatchLift.Move, _ row: WatchLift.Row) {
        var r = row
        r.done.toggle()
        change(move, r)
        WKInterfaceDevice.current().play(.click)
    }

    func addSet(_ move: WatchLift.Move) {
        change(move, WatchLift.Row(reps: move.sets.last?.reps ?? 8, weight: move.sets.last?.weight ?? 0))
        if let i = current?.moves.firstIndex(where: { $0.id == move.id }) { focus = i }
        WKInterfaceDevice.current().play(.click)
    }

    // MARK: Rest

    func rest(until end: Date?) {
        restTask?.cancel()
        restEnds = end.flatMap { $0 > Date() ? $0 : nil }
        guard let restEnds else { share(); return }
        share()
        restTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0, restEnds.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
            self.restEnds = nil
            share()
        }
    }
    func moreRest() { if let r = restEnds { rest(until: r.addingTimeInterval(15)) } }

    // MARK: Finishing

    func finish() async {
        guard var lift = current, !busy else { return }
        busy = true; defer { busy = false }
        rest(until: nil)
        lift.end = Date()
        let saved = await stopRecording(lift.id)
        WatchStore.shared.send(.finishLift(lift, saved.ok))
        close(lift.id)
        finished = Finished(lift: lift, heart: saved.heart, kcal: saved.kcal, recorded: saved.ok, onPhone: false)
        WatchWorkout.shared.closeIfDone()
        WKInterfaceDevice.current().play(.success)
    }

    /// Throws away a workout started here. One from the iPhone stays open there.
    func leave() async {
        guard let lift = current, !busy else { return }
        busy = true; defer { busy = false }
        rest(until: nil)
        if own != nil {
            if recording == lift.id { WatchWorkout.shared.discard(); recording = nil }
            close(lift.id)
        } else {
            _ = await stopRecording(lift.id)
            WatchWorkout.shared.closeIfDone()
            joined = nil
            save()
        }
    }

    private func close(_ id: UUID) {
        if own == nil { closed = Array((closed + [id]).suffix(10)) }
        own = nil; joined = nil; lastDone = nil; focus = 0
        save()
    }
    func dismissSummary() { finished = nil }

    /// A workout from half a day ago or more, sent with the sets you ticked.
    func settle() {
        guard var l = leftover else { return }
        leftover = nil
        if l.done > 0 { l.end = l.start.addingTimeInterval(Double(max(5, l.done * 3)) * 60); WatchStore.shared.send(.finishLift(l, false)) }
        save()
    }

    private func stopRecording(_ id: UUID) async -> (ok: Bool, heart: Int, kcal: Int) {
        guard recording == id else { return (false, 0, 0) }
        recording = nil
        let w = WatchWorkout.shared
        if w.state == .running || w.state == .paused { await w.end() }
        return (w.problem == nil, w.averageHR, w.kcal)
    }

    private func save() {
        let s = Saved(own: own, edits: edits, joined: joined, closed: closed, recording: recording)
        UserDefaults.standard.set(WatchCoding.encode(s), forKey: Self.savedKey)
        share()
    }
    /// For the Smart Stack card.
    private func share() {
        WatchLiftNow.save(current.map { WatchLiftNow(lift: $0, move: focus, restEnds: restEnds) })
        WidgetCenter.shared.reloadTimelines(ofKind: "KeelWatchStrength")
        WidgetCenter.shared.invalidateRelevance(ofKind: "KeelWatchStrength")
    }
}

// MARK: - Screens

struct StrengthPage: View {
    @State private var lifting = WatchLifting.shared
    @AppStorage(WatchLifting.recordKey) private var record = true

    var body: some View {
        if lifting.busy { ProgressView() }
        else if let f = lifting.finished { LiftSummaryPage(done: f) }
        else if lifting.current != nil { LiftSetPage() }
        else { picker }
    }

    private var picker: some View {
        List {
            if let open = lifting.onPhone {
                Section("Open on your iPhone") {
                    Button { Task { await lifting.join(open) } } label: { row(open, "\(open.done) of \(open.total) sets done", "iphone") }.tint(BodyInk.swell)
                }
            }
            if lifting.board.ready.isEmpty {
                Text("Open Keel on your iPhone once and your workouts show here.").font(.caption2).foregroundStyle(.secondary)
            } else {
                Section("Start") {
                    ForEach(Array(lifting.board.ready.enumerated()), id: \.offset) { _, l in
                        Button { Task { await lifting.start(l) } } label: { row(l, "\(l.moves.count) exercises, \(l.total) sets", "dumbbell.fill") }
                    }
                }
            }
            Section {
                Toggle("Record heart rate", isOn: $record)
            } footer: { Text("Saves the workout to Apple Health from your Watch. It also lets the rest timer tap your wrist while the screen is off.") }
        }
        .navigationTitle("Strength")
    }

    private func row(_ l: WatchLift, _ detail: String, _ icon: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(BodyInk.swell).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(l.name).lineLimit(2)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// One set in big numbers. Tap a number and turn the crown to change it.
struct LiftSetPage: View {
    @State private var lifting = WatchLifting.shared
    @State private var workout = WatchWorkout.shared
    @State private var weight = 0.0
    @State private var reps = 0.0
    @FocusState private var field: Field?
    private enum Field { case weight, reps }

    var body: some View {
        Group {
            if let lift = lifting.current {
                if let end = lifting.restEnds { resting(lift, end) }
                else if let at = lifting.spot { oneSet(lift, at) }
                else { allDone(lift) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { LiftListPage() } label: { Image(systemName: "list.bullet") }.accessibilityLabel("All sets")
            }
        }
    }

    private func oneSet(_ lift: WatchLift, _ at: WatchLift.Spot) -> some View {
        let m = lift.moves[at.move], r = m.sets[at.set]
        return VStack(spacing: 5) {
            Text(m.name).font(.headline).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            Text(detail(m, at.set, r)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 6) {
                if m.weighted {
                    tile(WatchLift.number(weight), lift.unit, field == .weight)
                        .focusable().focused($field, equals: .weight)
                        .digitalCrownRotation($weight, from: 0, through: 1_000, by: lift.step / 2, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                }
                tile("\(Int(reps))", m.measure, field == .reps)
                    .focusable().focused($field, equals: .reps)
                    .digitalCrownRotation($reps, from: 0, through: 600, by: m.measure == "sec" ? 5 : 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            }
            Button { lifting.done(at, weight: weight, reps: Int(reps)) } label: { Label("Set done", systemImage: "checkmark").font(.headline) }
                .buttonStyle(.borderedProminent).tint(BodyInk.swell)
                .handGestureShortcut(.primaryAction)
        }
        .onChange(of: r, initial: true) {
            weight = r.weight; reps = Double(r.reps)
            field = m.weighted ? .weight : .reps
        }
    }

    private func detail(_ m: WatchLift.Move, _ i: Int, _ r: WatchLift.Row) -> String {
        var parts = [r.warmup ? "Warm-up" : "Set \(i + 1) of \(m.sets.count)"]
        if let l = m.last.indices.contains(i) ? m.last[i] : m.last.last { parts.append("last \(l)") }
        if workout.heartRate > 0 { parts.append("♥ \(workout.heartRate)") }
        return parts.joined(separator: " · ")
    }

    private func tile(_ value: String, _ unit: String, _ on: Bool) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 4)
        .background(.white.opacity(0.1), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(on ? BodyInk.swell : .clear, lineWidth: 2) }
        .accessibilityElement(children: .combine)
    }

    private func resting(_ lift: WatchLift, _ end: Date) -> some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Rest").font(.caption).foregroundStyle(.secondary)
                Text(timerInterval: Date()...max(Date(), end), countsDown: true).font(.system(size: 42, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(BodyInk.tide)
                if let at = lifting.spot {
                    let m = lift.moves[at.move]
                    Text("Next: \(m.name), \(lift.text(m.sets[at.set], in: m))").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                }
                HStack {
                    Button("+15 s") { lifting.moreRest() }
                    Button("Skip") { lifting.rest(until: nil) }.tint(BodyInk.swell).handGestureShortcut(.primaryAction)
                }
                Text("How hard was that?").font(.caption2).foregroundStyle(.secondary).padding(.top, 4)
                HStack(spacing: 4) { effort("Easy", 7); effort("Hard", 9); effort("Max", 10) }
            }
        }
    }
    private func effort(_ name: String, _ n: Int) -> some View {
        Button { lifting.effort(n) } label: { Text(name).font(.caption2).lineLimit(1).minimumScaleFactor(0.7) }
            .tint(lifting.lastEffort == n ? BodyInk.swell : nil)
            .accessibilityAddTraits(lifting.lastEffort == n ? .isSelected : [])
    }

    private func allDone(_ lift: WatchLift) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
            Text("All \(lift.total) sets done").font(.headline)
            Button("Finish workout") { Task { await lifting.finish() } }.buttonStyle(.borderedProminent).tint(BodyInk.swell).handGestureShortcut(.primaryAction)
        }
    }
}

/// Every exercise and set, and the way out.
struct LiftListPage: View {
    @State private var lifting = WatchLifting.shared
    @State private var workout = WatchWorkout.shared
    @State private var leaving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let lift = lifting.current {
                Section {
                    LabeledContent("Time") { Text(lift.start, style: .timer).monospacedDigit() }
                    LabeledContent("Sets", value: "\(lift.done) of \(lift.total)")
                    if workout.heartRate > 0 { LabeledContent("Heart rate", value: "\(workout.heartRate)") }
                    if workout.kcal > 0 { LabeledContent("Calories", value: "\(workout.kcal)") }
                }
                ForEach(Array(lift.moves.enumerated()), id: \.element.id) { i, m in
                    Section {
                        ForEach(m.sets) { r in
                            Button { lifting.toggle(m, r) } label: {
                                HStack {
                                    Text(lift.text(r, in: m)).monospacedDigit()
                                    Spacer()
                                    Image(systemName: r.done ? "checkmark.circle.fill" : "circle").foregroundStyle(r.done ? .green : .secondary)
                                }
                            }
                            .accessibilityAddTraits(r.done ? .isSelected : [])
                        }
                        if m.sets.contains(where: { !$0.done }) { Button("Do this now", systemImage: "arrow.right") { lifting.focus = i; lifting.rest(until: nil); dismiss() } }
                        Button("Add a set", systemImage: "plus") { lifting.addSet(m) }
                    } header: { Text(m.name) }
                }
                Section {
                    if lift.done > 0 { Button("Finish and save", systemImage: "checkmark") { Task { await lifting.finish() }; dismiss() }.tint(.green) }
                    Button(lifting.isOwn ? "Throw it away" : "Stop logging here", systemImage: "xmark", role: .destructive) { leaving = true }
                }
            }
        }
        .navigationTitle("All sets")
        .confirmationDialog(lifting.isOwn ? "Throw this workout away?" : "Stop logging here? It stays open on your iPhone.", isPresented: $leaving, titleVisibility: .visible) {
            Button(lifting.isOwn ? "Throw it away" : "Stop logging", role: .destructive) { Task { await lifting.leave() }; dismiss() }
        }
    }
}

struct LiftSummaryPage: View {
    let done: WatchLifting.Finished
    var body: some View {
        let l = done.lift
        List {
            Label(done.onPhone ? "Finished on your iPhone" : "Workout saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            LabeledContent("Time", value: LiveWorkoutPage.clock((l.end ?? Date()).timeIntervalSince(l.start)))
            LabeledContent("Sets", value: "\(l.done)")
            if l.volume > 0 { LabeledContent("Lifted", value: "\(Int(l.volume)) \(l.unit)") }
            if done.heart > 0 { LabeledContent("Average heart rate", value: "\(done.heart)") }
            if done.kcal > 0 { LabeledContent("Calories", value: "\(done.kcal)") }
            if !done.onPhone { Text("It's in Keel on your iPhone when the two are next in range.").font(.caption2).foregroundStyle(.secondary) }
            Button("Done") { WatchLifting.shared.dismissSummary() }
        }
        .navigationTitle(l.name)
    }
}
