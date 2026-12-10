import Foundation
import SwiftUI
import SwiftData
import CoreLocation
import UserNotifications

// MARK: - Arrival routines
//
// "When I get home: Pray." Arriving at one of your places creates the task (once a day), pins it, and keeps nudging
// until you mark it complete: an alert now, then again every few minutes. The task can start Focus with your apps
// locked until it's done. With "Always" location access Keel does this the moment you arrive, even when it's closed;
// with "While Using" you get the arrival alert and tapping it does the rest.

struct ArrivalRoutine: Codable, Identifiable, Hashable {
    var id = UUID()
    var placeId: UUID
    var title: String
    var focusMinutes = 15
    var lockApps = true
    var nagEveryMinutes = 10
    var nagTimes = 6
    var isOn = true
}

@MainActor
enum ArrivalRoutines {
    static let key = "arrival.routines.v1"
    static let tagPrefix = "~arrival:"
    static let lastKey = "arrival.last."

    static var all: [ArrivalRoutine] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([ArrivalRoutine].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key); refresh() }
    }

    static func place(_ r: ArrivalRoutine) -> LocationReminders.Place? { LocationReminders.places.first { $0.id == r.placeId } }

    // MARK: Watching

    /// Re-arms everything: live region monitoring (Always access) and the arrival alert (While Using).
    static func refresh() {
        ArrivalMonitor.shared.rearm(all.filter(\.isOn))
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            let old = reqs.map(\.identifier).filter { $0.hasPrefix("arrival.enter.") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            Task { @MainActor in
                // With Always access, Keel itself handles arrival (and posts the alert), so the plain alert would double up.
                guard !ArrivalMonitor.shared.hasAlways else { return }
                #if !targetEnvironment(macCatalyst)
                for r in all where r.isOn {
                    guard let p = place(r) else { continue }
                    let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude), radius: max(100, p.radius), identifier: "arrival.enter.\(r.id)")
                    region.notifyOnEntry = true; region.notifyOnExit = false
                    let c = UNMutableNotificationContent()
                    c.title = "You're at \(p.name): \(r.title)"
                    c.body = r.lockApps ? "Tap to start. Your apps stay locked until it's done." : "Tap to start."
                    c.sound = .default
                    c.interruptionLevel = .timeSensitive
                    c.userInfo = ["deeplink": "com.keel.app://arrival/\(r.id.uuidString)"]
                    try? await center.addKeel(UNNotificationRequest(identifier: "arrival.enter.\(r.id)", content: c,
                                                                    trigger: UNLocationNotificationTrigger(region: region, repeats: true)))
                }
                #endif
            }
        }
    }

    // MARK: Arriving

    /// You arrived (Keel was woken by iPhone, or you tapped the arrival alert).
    static func arrived(_ id: UUID, tapped: Bool = false) {
        guard let r = all.first(where: { $0.id == id && $0.isOn }) else { return }
        let ctx = KeelStore.container.mainContext
        let day = Calendar.current.startOfDay(for: Date())
        let tag = tagPrefix + r.id.uuidString
        // Today's task for this routine, or a new one (once a day; done today means done).
        let open = (try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        var task = open.first { $0.tags.contains(tag) }
        if task == nil {
            if let last = UserDefaults.standard.object(forKey: lastKey + r.id.uuidString) as? Date, Calendar.current.isDate(last, inSameDayAs: day), !tapped { return }
            let t = TaskItem(title: r.title)
            t.dueDate = day
            t.isPinned = true
            t.priority = .high
            t.tags.append(tag)
            ctx.insert(t)
            task = t
            TaskActivity.log(t, "Created on arriving at \(place(r)?.name ?? "your place")")
        }
        UserDefaults.standard.set(Date(), forKey: lastKey + r.id.uuidString)
        try? ctx.save()
        guard let t = task else { return }
        nag(r, task: t, now: !tapped)
        // Focus, with your apps locked until it's done (the lock lifts when you mark it complete).
        if r.lockApps || r.focusMinutes > 0 {
            if ShutdownManager.shared.active == nil {
                _ = ShutdownManager.shared.start(minutes: max(5, r.focusMinutes), level: r.lockApps ? .locked : .soft, task: t)
            }
            if tapped { AppRouter.shared.showFocus = true }
        }
    }

    /// An alert now (unless you just tapped one), then again every few minutes until the task is done.
    private static func nag(_ r: ArrivalRoutine, task t: TaskItem, now: Bool) {
        let center = UNUserNotificationCenter.current()
        cancelNags(r.id)
        let firstAt = now ? 1.0 : Double(r.nagEveryMinutes * 60)
        for k in 0..<max(1, r.nagTimes) {
            let c = UNMutableNotificationContent()
            c.title = k == 0 && now ? "You're \(place(r).map { "at \($0.name)" } ?? "here"): \(r.title)" : "Still waiting: \(r.title)"
            c.body = r.lockApps ? "Your apps stay locked until you mark it complete." : "Tap Complete when it's done."
            c.sound = .default
            c.interruptionLevel = .timeSensitive
            c.categoryIdentifier = TaskAlerts.category                 // Complete · Snooze, like any task alert
            c.userInfo = ["taskId": t.id.uuidString, "arrival": r.id.uuidString]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: firstAt + Double(k * r.nagEveryMinutes * 60), repeats: false)
            center.add(UNNotificationRequest(identifier: "arrival.nag.\(r.id).\(k)", content: c, trigger: trigger))
        }
    }

    static func cancelNags(_ id: UUID) {
        let ids = (0..<20).map { "arrival.nag.\(id).\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// Called whenever a task is completed: an arrival task stops nagging and lifts its lock.
    static func taskCompleted(_ t: TaskItem) {
        guard let tag = t.tags.first(where: { $0.hasPrefix(tagPrefix) }), let id = UUID(uuidString: String(tag.dropFirst(tagPrefix.count))) else { return }
        cancelNags(id)
        if let s = ShutdownManager.shared.active, s.taskId == t.id { ShutdownManager.shared.end(early: false) }
    }

    /// com.keel.app://arrival/<id>: the arrival alert was tapped.
    static func open(_ url: URL) -> Bool {
        guard let s = url.pathComponents.dropFirst().first, let id = UUID(uuidString: s) else { return false }
        arrived(id, tapped: true)
        return true
    }
}

/// Live region monitoring, so arriving wakes Keel even when it's closed (needs "Always" location access).
final class ArrivalMonitor: NSObject, CLLocationManagerDelegate {
    @MainActor static let shared = ArrivalMonitor()
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    var hasAlways: Bool { manager.authorizationStatus == .authorizedAlways }

    /// Called at launch (including when iPhone relaunches Keel for an arrival), so the delegate is ready for the event.
    @MainActor func start() { rearm(ArrivalRoutines.all.filter(\.isOn)) }

    @MainActor func askForAlways() { manager.requestAlwaysAuthorization() }

    @MainActor func rearm(_ routines: [ArrivalRoutine]) {
        #if !targetEnvironment(macCatalyst)
        for r in manager.monitoredRegions where r.identifier.hasPrefix("arrival.") { manager.stopMonitoring(for: r) }
        guard hasAlways, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        for r in routines {
            guard let p = ArrivalRoutines.place(r) else { continue }
            let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude), radius: max(100, p.radius), identifier: "arrival.\(r.id.uuidString)")
            region.notifyOnEntry = true; region.notifyOnExit = false
            manager.startMonitoring(for: region)
        }
        #endif
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard region.identifier.hasPrefix("arrival."), let id = UUID(uuidString: String(region.identifier.dropFirst("arrival.".count))) else { return }
        Task { @MainActor in ArrivalRoutines.arrived(id) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in ArrivalRoutines.refresh() }
    }
}

// MARK: - Settings: When I arrive

struct ArrivalRoutinesView: View {
    @State private var routines = ArrivalRoutines.all
    @State private var editing: ArrivalRoutine?
    private var places: [LocationReminders.Place] { LocationReminders.places }

    var body: some View {
        List {
            if !ArrivalMonitor.shared.hasAlways {
                Section {
                    Button("Allow “Always” location") { ArrivalMonitor.shared.askForAlways() }
                } footer: {
                    Text("With Always, Keel makes the task and locks your apps the moment you arrive, even when it's closed. Without it, you get an alert on arrival and tapping it does the rest.")
                }
            }
            Section {
                ForEach(routines) { r in
                    Button { editing = r } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(ArrivalRoutines.place(r)?.name ?? "A place") → \(r.title)").foregroundStyle(DS.Palette.ink)
                            Text([r.lockApps ? "Apps locked" : nil, r.focusMinutes > 0 ? "\(r.focusMinutes) min focus" : nil, "nudges every \(r.nagEveryMinutes) min until done", r.isOn ? nil : "off"]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                    }
                }
                .onDelete { routines.remove(atOffsets: $0); ArrivalRoutines.all = routines }
                Button { editing = ArrivalRoutine(placeId: places.first?.id ?? UUID(), title: "") } label: { Label("Add an arrival routine", systemImage: "plus.circle") }
                    .disabled(places.isEmpty)
            } header: { Text("When I arrive") } footer: {
                Text(places.isEmpty ? "Add a place first (Home, Work…) under Your places." : "Once a day per place. Marking the task complete stops the nudges and unlocks your apps.")
            }
        }
        .navigationTitle("Arrival routines")
        .sheet(item: $editing) { r in
            ArrivalRoutineEditor(routine: r) { saved in
                if let i = routines.firstIndex(where: { $0.id == saved.id }) { routines[i] = saved } else { routines.append(saved) }
                ArrivalRoutines.all = routines
            }
        }
    }
}

private struct ArrivalRoutineEditor: View {
    @State var routine: ArrivalRoutine
    var onSave: (ArrivalRoutine) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("When I arrive at", selection: $routine.placeId) {
                        ForEach(LocationReminders.places) { Label($0.name, systemImage: $0.icon).tag($0.id) }
                    }
                    TextField("Task, e.g. Pray", text: $routine.title)
                }
                Section {
                    Toggle("Lock my apps until it's done", isOn: $routine.lockApps)
                    Stepper("Focus for \(routine.focusMinutes) min", value: $routine.focusMinutes, in: 5...120, step: 5)
                } footer: { Text("Uses the apps you chose to block in Focus. The lock lifts when you mark the task complete, or when the focus time ends.") }
                Section {
                    Picker("Nudge every", selection: $routine.nagEveryMinutes) { ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) } }
                    Stepper("Up to \(routine.nagTimes) nudges", value: $routine.nagTimes, in: 1...12)
                    Toggle("On", isOn: $routine.isOn)
                }
            }
            .navigationTitle("Arrival routine").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(routine); dismiss() }.disabled(routine.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
