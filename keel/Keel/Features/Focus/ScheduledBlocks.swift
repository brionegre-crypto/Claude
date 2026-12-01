import SwiftUI
#if !targetEnvironment(macCatalyst)
import DeviceActivity
import ManagedSettings
import FamilyControls
#endif

/// Scheduled app blocks (like Opal): your chosen apps are blocked during set windows on set days, even when Keel is
/// closed. iOS runs Keel's Focus helper at the start and end of each window.
struct BlockSchedule: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "Mornings"
    var start = 6 * 60                  // minutes after midnight
    var end = 9 * 60
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]   // 1 = Sunday … 7 = Saturday
    var on = true
}

enum ScheduledBlocks {
    static let group = UserDefaults(suiteName: "group.com.briangreenejr.keel")
    static let key = "focus.schedules.v1"

    /// The Focus helper is in this build (it's left out until Apple approves Screen Time for it).
    static var available: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        Bundle.main.builtInPlugInsURL.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("KeelFocusMonitor.appex").path) } ?? false
        #endif
    }

    static var all: [BlockSchedule] {
        get { group?.data(forKey: key).flatMap { try? JSONDecoder().decode([BlockSchedule].self, from: $0) } ?? [] }
        set { group?.set(try? JSONEncoder().encode(newValue), forKey: key); apply(newValue) }
    }

    /// Shares the apps you picked in Focus with the helper.
    @MainActor static func shareSelection() {
        #if !targetEnvironment(macCatalyst)
        group?.set(try? JSONEncoder().encode(ShutdownManager.shared.selection), forKey: "focus.schedule.selection")
        #endif
    }

    // Automatic blocks: while a routine plays, and during the focus time blocks Keel puts on your calendar.
    static var duringRoutines: Bool {
        get { group?.bool(forKey: "focus.block.routines") ?? false }
        set { group?.set(newValue, forKey: "focus.block.routines") }
    }
    static var duringFocusBlocks: Bool {
        get { group?.bool(forKey: "focus.block.timeblocks") ?? false }
        set { group?.set(newValue, forKey: "focus.block.timeblocks") }
    }

    #if !targetEnvironment(macCatalyst)
    private static let routineStore = ManagedSettingsStore(named: .init("keel.routine"))
    #endif

    /// A routine started or finished: block or unblock your chosen apps (Keel is open, so no helper needed).
    @MainActor static func routine(running: Bool) {
        #if !targetEnvironment(macCatalyst)
        guard duringRoutines, ShutdownManager.shared.isAuthorized else { return }
        if running {
            let sel = ShutdownManager.shared.selection
            routineStore.shield.applications = sel.applicationTokens.isEmpty ? nil : sel.applicationTokens
            routineStore.shield.applicationCategories = sel.categoryTokens.isEmpty ? nil : .specific(sel.categoryTokens)
            routineStore.shield.webDomains = sel.webDomainTokens.isEmpty ? nil : sel.webDomainTokens
        } else {
            routineStore.clearAllSettings()
        }
        #endif
    }

    /// A focus time block was put on your calendar: the helper blocks your apps for exactly that window.
    @MainActor static func focusBlock(id: UUID, start: Date, minutes: Int) {
        #if !targetEnvironment(macCatalyst)
        guard duringFocusBlocks, available, start > Date() else { return }
        shareSelection()
        let cal = Calendar.current
        let end = start.addingTimeInterval(Double(minutes * 60))
        let comps: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        let sched = DeviceActivitySchedule(intervalStart: cal.dateComponents(comps, from: start), intervalEnd: cal.dateComponents(comps, from: end), repeats: false)
        try? DeviceActivityCenter().startMonitoring(DeviceActivityName("keel.block.\(id.uuidString)"), during: sched)
        #endif
    }

    /// One repeating window per weekday per schedule.
    static func apply(_ schedules: [BlockSchedule]) {
        #if !targetEnvironment(macCatalyst)
        let center = DeviceActivityCenter()
        // Only the weekly schedules are replaced here; one-off focus-block windows keep running.
        center.stopMonitoring(center.activities.filter { !$0.rawValue.hasPrefix("keel.block.") })
        for s in schedules where s.on && s.end > s.start {
            for day in s.weekdays {
                let name = DeviceActivityName("keel.\(s.id.uuidString).\(day)")
                let sched = DeviceActivitySchedule(
                    intervalStart: DateComponents(hour: s.start / 60, minute: s.start % 60, weekday: day),
                    intervalEnd: DateComponents(hour: s.end / 60, minute: s.end % 60, weekday: day), repeats: true)
                try? center.startMonitoring(name, during: sched)
            }
        }
        #endif
    }
}

struct ScheduledBlocksView: View {
    @State private var schedules = ScheduledBlocks.all
    @State private var shutdown = ShutdownManager.shared

    var body: some View {
        List {
            if !ScheduledBlocks.available {
                Section {
                    Label("Scheduled blocks are almost ready", systemImage: "hourglass").font(DS.Font.headline)
                    Text("They need Apple to approve Screen Time for Keel's Focus helper (the part iOS runs when Keel is closed). Until then, start a Shield or Locked focus to block apps.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            } else {
                Section {
                    Text("Block the apps you chose in Focus during these windows, every week, even when Keel is closed.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    if !shutdown.hasBlockList { Label("Choose apps to block in Focus first.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption) }
                }
                ForEach($schedules) { $s in
                    Section {
                        Toggle(isOn: $s.on) { TextField("Name", text: $s.name).font(DS.Font.headline) }
                        DatePicker("From", selection: time($s.start), displayedComponents: .hourAndMinute)
                        DatePicker("Until", selection: time($s.end), displayedComponents: .hourAndMinute)
                        HStack {
                            ForEach(1...7, id: \.self) { d in
                                let sym = Calendar.current.veryShortWeekdaySymbols[d - 1]
                                Button(sym) { if s.weekdays.contains(d) { s.weekdays.remove(d) } else { s.weekdays.insert(d) } }
                                    .buttonStyle(.bordered).tint(s.weekdays.contains(d) ? DS.Palette.accent : .gray)
                                    .accessibilityLabel(Calendar.current.weekdaySymbols[d - 1] + (s.weekdays.contains(d) ? ", on" : ", off"))
                            }
                        }
                        .font(.caption)
                    }
                }
                .onDelete { schedules.remove(atOffsets: $0) }
                Section {
                    Toggle("Also block while a routine is running", isOn: Binding(get: { ScheduledBlocks.duringRoutines }, set: { ScheduledBlocks.duringRoutines = $0 }))
                    Toggle("Also block during my focus blocks on the calendar", isOn: Binding(get: { ScheduledBlocks.duringFocusBlocks }, set: { ScheduledBlocks.duringFocusBlocks = $0 }))
                } footer: { Text("Focus blocks are the time blocks Keel puts on your calendar when it plans your day.") }
                Section {
                    Button("Add a schedule", systemImage: "plus.circle.fill") { schedules.append(BlockSchedule(name: "Evenings", start: 20 * 60, end: 22 * 60, weekdays: Set(1...7))) }
                }
            }
        }
        .navigationTitle("Scheduled blocks")
        .onChange(of: schedules) { _, new in ScheduledBlocks.shareSelection(); ScheduledBlocks.all = new }
        .onAppear { if schedules.isEmpty && ScheduledBlocks.available { schedules = [BlockSchedule()] } }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
}
