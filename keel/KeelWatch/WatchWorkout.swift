import SwiftUI
import HealthKit
import WatchKit

// MARK: - Live workouts on Apple Watch
//
// Heart rate, zone, calories, distance and today's Swell as you train. The workout is saved to Apple Health, so your
// rings, your iPhone and Keel's scores all count it.

struct WatchSport: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let type: HKWorkoutActivityType
    var outdoors = false

    static let all: [WatchSport] = [
        .init(id: "walk", name: "Outdoor walk", icon: "figure.walk", type: .walking, outdoors: true),
        .init(id: "run", name: "Outdoor run", icon: "figure.run", type: .running, outdoors: true),
        .init(id: "treadmill", name: "Treadmill", icon: "figure.run", type: .running),
        .init(id: "strength", name: "Strength", icon: "dumbbell.fill", type: .traditionalStrengthTraining),
        .init(id: "hiit", name: "Intervals", icon: "bolt.heart.fill", type: .highIntensityIntervalTraining),
        .init(id: "cycle", name: "Outdoor ride", icon: "bicycle", type: .cycling, outdoors: true),
        .init(id: "spin", name: "Indoor bike", icon: "bicycle", type: .cycling),
        .init(id: "ruck", name: "Hike or ruck", icon: "figure.hiking", type: .hiking, outdoors: true),
        .init(id: "row", name: "Rowing", icon: "figure.rower", type: .rowing),
        .init(id: "elliptical", name: "Elliptical", icon: "figure.elliptical", type: .elliptical),
        .init(id: "yoga", name: "Yoga", icon: "figure.yoga", type: .yoga),
        .init(id: "other", name: "Other", icon: "figure.mixed.cardio", type: .other),
    ]
}

@MainActor @Observable
final class WatchWorkout: NSObject {
    static let shared = WatchWorkout()
    enum Stage { case idle, starting, running, paused, saving, done }

    private(set) var state = Stage.idle
    private(set) var sport: WatchSport?
    private(set) var heartRate = 0
    private(set) var averageHR = 0
    private(set) var kcal = 0
    private(set) var meters = 0.0
    private(set) var zone = 0                       // 1–5, 0 below zone 1
    private(set) var zoneSeconds = [0.0, 0, 0, 0, 0]
    private(set) var problem: String?
    var elapsed: TimeInterval { builder?.elapsedTime ?? finalTime }

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var maxHR = 185.0
    private var trimp = 0.0
    private var lastSample: Date?
    private var finalTime: TimeInterval = 0

    /// Today's Swell with this workout added, on the same scale as your iPhone.
    func swell(startingAt today: Int) -> Int {
        let before = -180 * log(1 - Double(min(99, max(0, today))) / 100)
        return Int((100 * (1 - exp(-(before + trimp) / 180))).rounded())
    }

    func start(_ s: WatchSport) async {
        guard state == .idle || state == .done else { return }
        guard HKHealthStore.isHealthDataAvailable() else { problem = "Apple Health isn't available."; return }
        reset(); sport = s; state = .starting
        do {
            try await store.requestAuthorization(
                toShare: [HKObjectType.workoutType()],
                read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning),
                       HKQuantityType(.distanceCycling), HKCharacteristicType(.dateOfBirth), HKObjectType.workoutType()])
            if let y = try? store.dateOfBirthComponents().year {
                let age = Double(Calendar.current.component(.year, from: Date()) - y)
                if age > 10, age < 100 { maxHR = 208 - 0.7 * age }          // the same estimate as your iPhone
            }
            let config = HKWorkoutConfiguration()
            config.activityType = s.type
            config.locationType = s.outdoors ? .outdoor : .indoor
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            session.delegate = self
            builder.delegate = self
            self.session = session; self.builder = builder
            let now = Date()
            session.startActivity(with: now)
            try await builder.beginCollection(at: now)
            state = .running
            WKInterfaceDevice.current().play(.start)
        } catch {
            session?.end()
            session = nil; builder = nil
            problem = "Couldn't start. Check that Keel can use Health in your iPhone's Settings."
            state = .idle
        }
    }

    func togglePause() {
        if state == .running { session?.pause() } else if state == .paused { session?.resume() }
    }

    func end() async {
        guard let builder, state == .running || state == .paused else { return }
        finalTime = builder.elapsedTime
        state = .saving
        session?.end()
        do {
            try await builder.endCollection(at: Date())
            _ = try await builder.finishWorkout()
        } catch {
            problem = "This workout couldn't be saved to Apple Health."
        }
        self.session = nil; self.builder = nil
        state = .done
        WKInterfaceDevice.current().play(.success)
    }

    func close() { reset(); state = .idle }
    func closeIfDone() { if state == .done { close() } }

    /// Stops without saving anything to Health.
    func discard() {
        guard state == .running || state == .paused else { return }
        state = .saving                                         // so the session ending isn't saved by `changed(to:)`
        session?.end()
        builder?.discardWorkout()
        session = nil; builder = nil
        close()
    }

    private func reset() {
        heartRate = 0; averageHR = 0; kcal = 0; meters = 0; zone = 0; zoneSeconds = [0, 0, 0, 0, 0]
        problem = nil; trimp = 0; lastSample = nil; finalTime = 0; sport = nil
    }

    /// The same weights as Swell on iPhone: minutes in each zone, counted 1 to 5.
    private func heart(_ bpm: Double, at date: Date) {
        heartRate = Int(bpm.rounded())
        let share = bpm / maxHR
        let z = share >= 0.9 ? 5 : share >= 0.8 ? 4 : share >= 0.7 ? 3 : share >= 0.6 ? 2 : share >= 0.5 ? 1 : 0
        if let last = lastSample, date > last, state == .running {
            let secs = min(60, date.timeIntervalSince(last))
            trimp += Double(z) * secs / 60
            if z > 0 { zoneSeconds[z - 1] += secs }
        }
        if z != zone, z == 5 { WKInterfaceDevice.current().play(.directionUp) }
        zone = z
        lastSample = date
    }

    private func update() {
        guard let builder else { return }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        if let s = builder.statistics(for: HKQuantityType(.heartRate)) {
            if let q = s.mostRecentQuantity() { heart(q.doubleValue(for: bpm), at: s.mostRecentQuantityDateInterval()?.end ?? Date()) }
            if let a = s.averageQuantity() { averageHR = Int(a.doubleValue(for: bpm).rounded()) }
        }
        if let e = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity() { kcal = Int(e.doubleValue(for: .kilocalorie())) }
        let d = builder.statistics(for: HKQuantityType(sport?.type == .cycling ? .distanceCycling : .distanceWalkingRunning))
        if let m = d?.sumQuantity() { meters = m.doubleValue(for: .meter()) }
    }

    private func changed(to s: HKWorkoutSessionState) {
        if s == .paused, state == .running { state = .paused; lastSample = nil }
        if s == .running, state == .paused { state = .running }
        // Ended by the Watch itself (another app started a workout, say): save what there is.
        if s == .ended || s == .stopped { Task { await end() } }
    }

    private func failed() {
        guard state == .running || state == .paused else { return }
        Task { await end() }                                    // keep everything up to here
    }

    /// Keel was closed mid-workout (a crash or a restart): the Watch hands the same workout back.
    func recover() {
        guard state == .idle else { return }
        store.recoverActiveWorkoutSession { found, _ in
            guard let found else { return }
            Task { @MainActor in self.carryOn(found) }
        }
    }
    private func carryOn(_ s: HKWorkoutSession) {
        guard state == .idle else { return }
        reset()
        let config = s.workoutConfiguration
        let same = WatchSport.all.filter { $0.type == config.activityType }
        sport = same.first(where: { $0.outdoors == (config.locationType == .outdoor) }) ?? same.first ?? WatchSport.all.last
        let b = s.associatedWorkoutBuilder()
        b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
        s.delegate = self; b.delegate = self
        session = s; builder = b
        state = s.state == .paused ? .paused : .running
    }
}

extension WatchWorkout: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in self.changed(to: to) }
    }
    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.failed() }
    }
    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        Task { @MainActor in self.update() }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() { Task { @MainActor in WatchWorkout.shared.recover() } }
}

struct WorkoutPage: View {
    @State private var workout = WatchWorkout.shared
    let scores: BodyScores?

    var body: some View {
        switch workout.state {
        case .idle: picker
        case .starting: ProgressView("Starting…")
        case .running, .paused: LiveWorkoutPage(workout: workout, scores: scores)
        case .saving: ProgressView("Saving…")
        case .done: summary
        }
    }

    private var picker: some View {
        List {
            if let p = workout.problem { Text(p).font(.caption2).foregroundStyle(.orange) }
            if let s = scores { Text("Today's Swell \(s.swell). Aim for \(s.swellLow)–\(s.swellHigh).").font(.caption2).foregroundStyle(.secondary) }
            NavigationLink { StrengthPage() } label: { Label("Strength, set by set", systemImage: "dumbbell.fill").foregroundStyle(BodyInk.swell) }
            ForEach(WatchSport.all) { s in
                Button { Task { await workout.start(s) } } label: { Label(s.name, systemImage: s.icon) }
            }
        }
        .navigationTitle("Workout")
    }

    private var summary: some View {
        List {
            if let p = workout.problem { Text(p).font(.caption2).foregroundStyle(.orange) } else { Label("Saved to Health", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            LabeledContent("Time", value: LiveWorkoutPage.clock(workout.elapsed))
            LabeledContent("Calories", value: "\(workout.kcal)")
            if workout.averageHR > 0 { LabeledContent("Average heart rate", value: "\(workout.averageHR)") }
            if workout.meters > 50 { LabeledContent("Distance", value: LiveWorkoutPage.distance(workout.meters)) }
            ForEach(0..<5, id: \.self) { i in
                if workout.zoneSeconds[i] >= 30 { LabeledContent("Zone \(i + 1)", value: LiveWorkoutPage.clock(workout.zoneSeconds[i])) }
            }
            Button("Done") { workout.close() }
        }
        .navigationTitle(workout.sport?.name ?? "Workout")
    }
}

struct LiveWorkoutPage: View {
    let workout: WatchWorkout
    let scores: BodyScores?
    @State private var confirmEnd = false
    private static let zoneColors: [Color] = [.gray, .blue, .teal, .green, .orange, .red]

    var body: some View {
        TabView {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.clock(workout.elapsed)).font(.system(.title, design: .rounded, weight: .semibold)).foregroundStyle(.yellow)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(workout.heartRate > 0 ? "\(workout.heartRate)" : "--").font(.system(.title2, design: .rounded, weight: .semibold))
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(.red)
                        Spacer()
                        Text(workout.zone > 0 ? "Zone \(workout.zone)" : "Easy").font(.caption.weight(.bold)).foregroundStyle(Self.zoneColors[workout.zone])
                    }
                    HStack {
                        Text("\(workout.kcal) kcal")
                        if workout.meters > 50 { Spacer(); Text(Self.distance(workout.meters)) }
                    }
                    .font(.body)
                    if let s = scores {
                        let now = workout.swell(startingAt: s.swell)
                        Gauge(value: Double(min(now, 100)), in: 0...100) { Text("Swell") }.tint(Color(red: 0.98, green: 0.52, blue: 0.36))
                        Text(now < s.swellLow ? "Swell \(now), aim for \(s.swellLow)" : now <= s.swellHigh ? "Swell \(now), on target" : "Swell \(now), past \(s.swellHigh)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 10) {
                Button(workout.state == .paused ? "Resume" : "Pause", systemImage: workout.state == .paused ? "play.fill" : "pause.fill") { workout.togglePause() }.tint(.yellow)
                Button("End", systemImage: "xmark") { confirmEnd = true }.tint(.red)
            }
        }
        .tabViewStyle(.verticalPage)
        .navigationTitle(workout.state == .paused ? "Paused" : workout.sport?.name ?? "Workout")
        .navigationBarBackButtonHidden()
        .confirmationDialog("End this workout?", isPresented: $confirmEnd) { Button("End and save", role: .destructive) { Task { await workout.end() } } }
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func distance(_ m: Double) -> String {
        Locale.current.measurementSystem == .us ? String(format: "%.2f mi", m / 1609.344) : String(format: "%.2f km", m / 1000)
    }
}
