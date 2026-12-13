import SwiftUI
import SwiftData
import UserNotifications

// MARK: - A routine as one quick tick-off list
//
// Like the "Leaving home?" list: no timers, no one-step-at-a-time. Every item on one screen; tap what's done.
// Ticks are shared with Today's Voyage (same routine, same day), and finishing logs the routine.

struct RoutineChecklistView: View {
    let routine: Routine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @State private var progress = RoutineProgress.shared
    @State private var tick = 0                   // redraws after a tap (progress lives outside SwiftUI state)

    private var steps: [Routine.Step] { progress.activeSteps(routine) }
    private var doneCount: Int { _ = tick; return steps.filter { progress.isDone($0, in: routine) }.count }
    private var allDone: Bool { !steps.isEmpty && doneCount == steps.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ProgressView(value: Double(doneCount), total: Double(max(steps.count, 1)))
                        .tint(allDone ? DS.Palette.calm : DS.Palette.accent)
                        .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(steps) { step in
                        let done = { _ = tick; return progress.isDone(step, in: routine) }()
                        Button {
                            progress.setDone(step, in: routine, !done, ctx: ctx)
                            tick += 1
                            if !done { allDone ? Haptics.success() : Haptics.tap() }
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(done ? DS.Palette.calm : DS.Palette.inkSoft)
                                    .contentTransition(.symbolEffect(.replace))
                                Text(step.title).font(DS.Font.headline)
                                    .foregroundStyle(done ? DS.Palette.inkSoft : DS.Palette.ink)
                                    .strikethrough(done, color: DS.Palette.inkSoft)
                                Spacer()
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(done ? "Done" : "Not done")
                    }
                } footer: {
                    if allDone { Label("All set. Nicely done.", systemImage: "checkmark.seal.fill").foregroundStyle(DS.Palette.calm) }
                }
            }
            .navigationTitle(allDone ? "All set. Go!" : routine.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !allDone { Button("Tick all") { progress.completeAll(routine, ctx: ctx); tick += 1; Haptics.success() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold() }
            }
            .animation(DS.spring, value: tick)
        }
    }
}

/// A plain pop-up at a routine's start time (when it isn't set to ring like an alarm): its items in the alert,
/// and tapping it opens the tick-off list. Shows on Apple Watch too when your iPhone is locked.
@MainActor
enum RoutinePopUps {
    private static let prefix = "routine.pop."

    static func refresh() {
        Task {
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for r in RoutineStore.all where r.popUp == true && r.alarm != true { schedule(r) }
        }
    }

    private static func schedule(_ r: Routine) {
        guard let m = r.startMinute, m >= 0 else { return }
        let c = UNMutableNotificationContent()
        c.title = r.isChecklist ? "\(r.name): got everything?" : "Time for \(r.name)"
        let items = r.steps.map(\.title)
        c.body = items.prefix(6).joined(separator: " · ") + (items.count > 6 ? " · +\(items.count - 6) more" : "")
        c.sound = .default
        c.interruptionLevel = .timeSensitive
        c.threadIdentifier = "routines"
        c.userInfo = ["deeplink": "com.keel.app://routine/\(r.id.uuidString)"]
        let days = (r.days?.isEmpty == false) ? r.days!.map { Optional($0) } : [nil]
        for d in days {
            var comps = DateComponents(hour: m / 60, minute: m % 60)
            comps.weekday = d
            UNUserNotificationCenter.current().addKeel(UNNotificationRequest(
                identifier: prefix + r.id.uuidString + "." + (d.map(String.init) ?? "all"), content: c,
                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)))
        }
    }
}
