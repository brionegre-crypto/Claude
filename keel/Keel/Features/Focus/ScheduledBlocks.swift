import SwiftUI
#if !targetEnvironment(macCatalyst)
import DeviceActivity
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

    /// One repeating window per weekday per schedule.
    static func apply(_ schedules: [BlockSchedule]) {
        #if !targetEnvironment(macCatalyst)
        let center = DeviceActivityCenter()
        center.stopMonitoring()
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
