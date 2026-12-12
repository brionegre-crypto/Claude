import SwiftUI
import EventKit

/// Which calendars and reminder lists Keel uses. Turn off ones that aren't yours (a calendar someone shares with
/// you, a family list) and they stay out of Today, planning and Tasks. Nothing changes in Calendar or Reminders.
struct CalendarChoices: View {
    /// In setup: plain cards instead of a settings list.
    var compact = false
    @AppStorage(CalendarService.hiddenKey) private var hiddenRaw = ""
    @AppStorage(CalendarService.hiddenListsKey) private var hiddenListsRaw = ""
    @State private var calendars: [(source: String, calendars: [EKCalendar])] = []
    @State private var lists: [EKCalendar] = []

    private var off: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    private var offLists: Set<String> { Set(hiddenListsRaw.split(separator: ",").map(String.init)) }
    private var sharedOn: [EKCalendar] {
        calendars.flatMap(\.calendars).filter { CalendarService.looksShared($0) && $0.type != .birthday && !off.contains($0.calendarIdentifier) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            if !sharedOn.isEmpty {
                Button {
                    for c in sharedOn { CalendarService.setOn(false, id: c.calendarIdentifier, key: CalendarService.hiddenKey) }
                    hiddenRaw = UserDefaults.standard.string(forKey: CalendarService.hiddenKey) ?? hiddenRaw
                    Haptics.success()
                } label: {
                    Label("Turn off \(sharedOn.count) shared calendar\(sharedOn.count == 1 ? "" : "s")", systemImage: "person.2.slash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(DS.Palette.accent)
            }
            ForEach(calendars, id: \.source) { group in
                card(group.source) {
                    ForEach(group.calendars, id: \.calendarIdentifier) { c in
                        row(c, on: !off.contains(c.calendarIdentifier), shared: CalendarService.looksShared(c)) { on in
                            CalendarService.setOn(on, id: c.calendarIdentifier, key: CalendarService.hiddenKey)
                            hiddenRaw = UserDefaults.standard.string(forKey: CalendarService.hiddenKey) ?? ""
                        }
                    }
                }
            }
            if !lists.isEmpty {
                card("Reminder lists") {
                    ForEach(lists, id: \.calendarIdentifier) { c in
                        row(c, on: !offLists.contains(c.calendarIdentifier), shared: !c.allowsContentModifications) { on in
                            CalendarService.setOn(on, id: c.calendarIdentifier, key: CalendarService.hiddenListsKey)
                            hiddenListsRaw = UserDefaults.standard.string(forKey: CalendarService.hiddenListsKey) ?? ""
                        }
                    }
                }
            }
            if calendars.isEmpty && lists.isEmpty {
                Text("Allow Calendar & Reminders to choose here.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .task { load() }
    }

    private func load() {
        let svc = CalendarService.shared
        calendars = svc.hasCalendarAccess ? svc.calendarsBySource : []
        lists = svc.hasReminderAccess ? svc.reminderLists.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } : []
    }

    @ViewBuilder private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft).textCase(.uppercase)
                .padding(.bottom, 6)
            content()
        }
        .padding(compact ? DS.Space.m : 0)
        .background(compact ? DS.Palette.elevated : .clear, in: .rect(cornerRadius: DS.Radius.chip))
    }

    private func row(_ c: EKCalendar, on: Bool, shared: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { set($0); Haptics.tap() })) {
            HStack(spacing: 8) {
                Circle().fill(Color(cgColor: c.cgColor)).frame(width: 11, height: 11)
                Text(c.title).font(DS.Font.body).foregroundStyle(DS.Palette.ink).lineLimit(1)
                if shared {
                    Text("Shared").font(.caption2.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(DS.Palette.inkSoft.opacity(0.12), in: Capsule())
                }
            }
        }
        .tint(DS.Palette.accent)
        .padding(.vertical, 4)
    }
}
