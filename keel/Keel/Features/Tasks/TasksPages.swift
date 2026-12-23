import SwiftUI
import SwiftData

// MARK: - Tasks page layouts
//
// Today first (the default): Today / Upcoming / Lists at the top; Today in Now, Next and Later (Later folds away),
// overdue tasks in one banner with "Move to today", routines as one row each, and an add bar always at the bottom.
// Smart lists: count tiles like Apple Reminders, then your lists and routines. Agenda: a week strip and the day by
// time. Classic: the chips and the full list, as before. Every filter, list, tag and tool is reachable in each.

enum TasksPage: String, CaseIterable, Identifiable {
    case todayFirst, smartLists, agenda, classic
    static let key = "tasks.page"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .todayFirst: "Today first"; case .smartLists: "Smart lists"; case .agenda: "Agenda"; case .classic: "Classic"
        }
    }
    var icon: String {
        switch self {
        case .todayFirst: "sun.max"; case .smartLists: "square.grid.2x2"; case .agenda: "calendar.day.timeline.left"; case .classic: "list.bullet"
        }
    }
    static func from(_ raw: String) -> TasksPage { TasksPage(rawValue: raw) ?? .todayFirst }
}

/// The add bar that stays at the bottom (Today first): shows what it understood as you type.
struct TasksAddBar: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var placeholder = "Add a task…"
    let onSubmit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(DS.Palette.accent)
                TextField(placeholder, text: $text)
                    .focused(focus)
                    .onSubmit(onSubmit)
                    .submitLabel(.done)
                KeelMicButton(text: $text, context: .task, size: 14)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: onSubmit) { Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(DS.Palette.accent) }
                        .buttonStyle(.plain).accessibilityLabel("Add task")
                }
            }
            let chips = understood
            if !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chips, id: \.self) { c in
                            Text(c).font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                                .background(DS.Palette.accent.opacity(0.12), in: Capsule()).foregroundStyle(DS.Palette.accent)
                        }
                    }
                }
            } else if focus.wrappedValue {
                Text("“tomorrow 5pm” · “every weekday” · !high · #tag · ~List").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DS.Palette.ink.opacity(0.1), lineWidth: 0.7))
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    /// "tomorrow 9am", "every week", "!high", "#errands", "~Work".
    private var understood: [String] {
        let raw = text.trimmingCharacters(in: .whitespaces)
        guard raw.count > 2 else { return [] }
        let r = QuickAdd.parse(raw)
        var out: [String] = []
        if let d = r.dueDate {
            let day = Calendar.current.isDateInToday(d) ? "today" : Calendar.current.isDateInTomorrow(d) ? "tomorrow" : d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            out.append(QuickAdd.hasTime(d) ? day + " " + d.formatted(date: .omitted, time: .shortened) : day)
        }
        if let rec = r.recurrence { out.append("every " + (rec.interval > 1 ? "\(rec.interval) \(rec.frequency.unit)s" : rec.frequency.unit)) }
        if r.priority != .none { out.append("!" + r.priority.label.lowercased()) }
        out += r.tags.map { "#" + $0 }
        if let l = r.list { out.append("~" + l) }
        return out
    }
}

/// A routine as one row in the task list: tap to run it, swipe right to tick it all off.
struct TaskRoutineRow: View {
    let routine: Routine
    @Environment(\.modelContext) private var ctx
    @State private var progress = RoutineProgress.shared

    var body: some View {
        let r = routine
        let active = progress.activeSteps(r)
        let left = progress.remaining(r)
        let complete = progress.isComplete(r)
        Button { RoutineLaunch.shared.start(r.id); Haptics.tap() } label: {
            HStack(spacing: 12) {
                Image(systemName: complete ? "checkmark" : r.icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Palette.canvas)
                    .frame(width: 26, height: 26)
                    .background(complete ? DS.Palette.calm : DS.Palette.ink, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.name).foregroundStyle(complete ? DS.Palette.inkSoft : DS.Palette.ink).strikethrough(complete).lineLimit(1)
                    Text(complete ? "Done for today" : timeText(r) + "\(left.count) \(r.isChecklist ? "items" : "steps") left · \(progress.minutesLeft(r)) min")
                        .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer(minLength: 4)
                Text("\(progress.doneCount(r))/\(active.count)").font(.caption.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(DS.Palette.ink.opacity(0.08), in: Capsule())
                    .foregroundStyle(DS.Palette.inkSoft)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(RoutineLongPress(routine: r))
        .accessibilityLabel("\(r.name) routine, \(progress.doneCount(r)) of \(active.count) done")
        .swipeActions(edge: .leading) {
            if complete {
                Button { progress.reset(r) } label: { Label("Not done", systemImage: "circle") }.tint(DS.Palette.inkSoft)
            } else {
                Button {
                    let before = progress.remaining(r)
                    progress.completeAll(r, ctx: ctx)
                    UndoCenter.shared.offer("\(r.name) done") { for st in before { progress.setDone(st, in: r, false, ctx: nil) } }
                } label: { Label("Done", systemImage: "checkmark") }.tint(DS.Palette.calm)
            }
        }
    }

    private func timeText(_ r: Routine) -> String {
        guard let m = r.startMinute,
              let d = Calendar.current.date(bySettingHour: m / 60 % 24, minute: m % 60, second: 0, of: Date()) else { return "" }
        return d.formatted(date: .omitted, time: .shortened) + " · "
    }
}

/// A count tile on the Lists home (Smart lists).
struct TasksTile: View {
    let title: String
    let icon: String
    let color: Color
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: { action(); Haptics.tap() }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(color, in: Circle())
                    Spacer()
                    Text("\(count)").font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(DS.Palette.ink)
                }
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.elevated, in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)")
    }
}
