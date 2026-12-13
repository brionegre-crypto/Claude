import SwiftUI
import SwiftData

// MARK: - The Captain walks you through it
//
// After the Captain reads your text (or writes the steps), a few quick questions, one at a time, decide what it
// becomes: a routine that repeats (morning, evening, before you leave), a tick list that pops up at a time, one task
// with these steps, or a checklist page. Every choice can be changed later in Routines or on the task.

struct CaptainSetupView: View {
    @State var draft: ChecklistDraft
    var onSaved: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx

    enum Kind: String, CaseIterable { case routine, task, note }
    enum Days: String, CaseIterable { case every = "Every day", weekdays = "Weekdays", weekends = "Weekends", pick = "Pick days" }
    enum Remind: String, CaseIterable { case popUp = "Pop-up with the list", alarm = "Full-screen alarm", none = "No reminder" }

    @State private var page = 0
    @State private var kind: Kind = .routine
    @State private var hasTime = false
    @State private var time = Date()
    @State private var days: Days = .every
    @State private var picked: Set<Int> = []
    @State private var tickList = true
    @State private var remind: Remind = .popUp
    @State private var due = Calendar.current.startOfDay(for: Date())

    /// The questions this choice needs.
    private var pages: [Int] { kind == .routine ? (hasTime ? [0, 1, 2, 3, 4] : [0, 1, 2, 4]) : kind == .task ? [0, 5, 4] : [0, 4] }
    private var current: Int { pages[min(page, pages.count - 1)] }
    private var isLast: Bool { page >= pages.count - 1 }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                captainSays(question)
                ScrollView { answers.frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollBounceBehavior(.basedOnSize)
                Spacer(minLength: 0)
                HStack {
                    if page > 0 { Button("Back") { withAnimation(DS.spring) { page -= 1 } }.buttonStyle(.bordered) }
                    Spacer()
                    Button(isLast ? "Save it" : "Next") {
                        if isLast { save() } else { withAnimation(DS.spring) { page += 1 } }
                    }
                        .buttonStyle(.borderedProminent).tint(DS.Palette.accent).bold()
                        .disabled(current == 1 && days == .pick && picked.isEmpty)
                }
                .controlSize(.large)
            }
            .padding()
            .navigationTitle(draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .animation(DS.spring, value: page)
        }
        .presentationDetents([.medium, .large])
        .onAppear(perform: guess)
    }

    // MARK: Questions

    private var question: String {
        switch current {
        case 0: return draft.fromYou == true ? "Got your \(draft.items.count) steps. What should “\(draft.title)” be?" : "What should “\(draft.title)” be?"
        case 1: return "When do you do it?"
        case 2: return "How do you want to go through it?"
        case 3: return "Should I remind you at \(time.formatted(date: .omitted, time: .shortened))?"
        case 5: return "When's it due?"
        default: return "Here's the plan. Look right?"
        }
    }

    @ViewBuilder private var answers: some View {
        switch current {
        case 0:
            VStack(spacing: 10) {
                TextField("Name", text: $draft.title).font(DS.Font.headline).textFieldStyle(.roundedBorder)
                choice("A routine I repeat", "Morning, evening, before I leave…", "arrow.triangle.2.circlepath", kind == .routine) { kind = .routine }
                choice("One task with these steps", "A one-off job, one stop on Today", "list.bullet.indent", kind == .task) { kind = .task }
                choice("A checklist page in Notes", "To keep, print or share", "checklist", kind == .note) { kind = .note }
            }
        case 1:
            VStack(alignment: .leading, spacing: 12) {
                Toggle("At a set time", isOn: $hasTime.animation())
                if hasTime { DatePicker("Starts", selection: $time, displayedComponents: .hourAndMinute) }
                Picker("Days", selection: $days) { ForEach(Days.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                if days == .pick {
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { d in
                            let on = picked.contains(d)
                            Button { if on { picked.remove(d) } else { picked.insert(d) } } label: {
                                Text(Calendar.current.veryShortWeekdaySymbols[d - 1]).font(.subheadline.weight(.semibold))
                                    .frame(width: 36, height: 36)
                                    .background(on ? DS.Palette.accent : DS.Palette.inkSoft.opacity(0.12), in: Circle())
                                    .foregroundStyle(on ? .white : DS.Palette.ink)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        case 2:
            VStack(spacing: 10) {
                choice("Tick list", "Everything on one screen, tap what's done, like Leaving home", "checklist.checked", tickList) { tickList = true }
                choice("Step by step", "One step at a time with a timer, and a heads-up if you're running late", "timer", !tickList) { tickList = false }
            }
        case 3:
            VStack(spacing: 10) {
                choice(Remind.popUp.rawValue, "On your iPhone and Apple Watch; tap it to open the list", "bell.badge", remind == .popUp) { remind = .popUp }
                choice(Remind.alarm.rawValue, "Rings like an alarm clock, even on Silent", "alarm", remind == .alarm) { remind = .alarm }
                choice(Remind.none.rawValue, "It just sits on Today at its time", "bell.slash", remind == .none) { remind = .none }
            }
        case 5:
            DatePicker("Due", selection: $due, displayedComponents: .date).datePickerStyle(.graphical)
        default:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(summary, id: \.self) { Label($0, systemImage: "checkmark").font(.subheadline) }
                Divider().padding(.vertical, 4)
                ForEach(Array(draft.items.enumerated()), id: \.offset) { i, item in
                    Text("\(i + 1). \(item)").font(.footnote).foregroundStyle(DS.Palette.inkSoft)
                }
            }
        }
    }

    private var summary: [String] {
        switch kind {
        case .routine:
            var s = ["A routine: \(draft.title)", "\(dayWords)" + (hasTime ? " at \(time.formatted(date: .omitted, time: .shortened))" : "")]
            s.append(tickList ? "Runs as a tick list" : "Runs step by step with timers")
            if hasTime { s.append(remind == .none ? "No reminder" : remind.rawValue) }
            return s
        case .task: return ["One task: \(draft.title)", "Due \(due.formatted(date: .abbreviated, time: .omitted))", "\(draft.items.count) steps inside"]
        case .note: return ["A checklist page in Notes: \(draft.title)"]
        }
    }

    private var dayWords: String {
        switch days {
        case .every: "Every day"
        case .weekdays: "Weekdays"
        case .weekends: "Weekends"
        case .pick: picked.sorted().map { Calendar.current.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", ")
        }
    }

    private var dayList: [Int]? {
        switch days {
        case .every: nil
        case .weekdays: [2, 3, 4, 5, 6]
        case .weekends: [1, 7]
        case .pick: picked.sorted()
        }
    }

    // MARK: Pieces

    private func captainSays(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "steeringwheel").font(.title3).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(DS.Palette.accent.gradient, in: Circle())
            Text(text).font(DS.Font.headline)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.accent.opacity(0.10), in: .rect(cornerRadius: 16, style: .continuous))
                .contentTransition(.opacity)
        }
        .id(current)
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }

    private func choice(_ title: String, _ detail: String, _ icon: String, _ on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button { pick(); Haptics.tap() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3).frame(width: 30).foregroundStyle(DS.Palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    Text(detail).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? DS.Palette.accent : DS.Palette.inkSoft.opacity(0.5))
            }
            .padding(12)
            .background(on ? DS.Palette.accent.opacity(0.10) : DS.Palette.inkSoft.opacity(0.06), in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Sensible first answers from the text: a time means a routine at that time; a "leaving"/"before" list is a tick list.
    private func guess() {
        let low = (draft.title + " " + draft.items.joined(separator: " ")).lowercased()
        if let m = draft.startMinute {
            hasTime = true
            time = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        } else if low.contains("morning") {
            time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
        } else if low.contains("evening") || low.contains("night") || low.contains("bed") {
            time = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()
        }
        let routineWords = ["routine", "morning", "evening", "night", "every", "daily", "before i leave", "leaving", "bedtime"]
        kind = routineWords.contains(where: low.contains) || draft.startMinute != nil || draft.fromYou == true ? .routine : .task
        // Timed steps help when your text gave minutes; otherwise a quick tick list.
        tickList = !(draft.minutes?.contains { $0 != 5 } ?? false)
    }

    private func save() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        let start = hasTime ? (c.hour ?? 0) * 60 + (c.minute ?? 0) : nil
        let message: String
        switch kind {
        case .routine:
            let r = ChecklistSave.asRoutine(draft, days: dayList, theme: false, start: start, tickList: tickList,
                                            popUp: remind == .popUp, alarm: remind == .alarm)
            message = "Saved “\(r.name)” to Routines" + (start != nil && remind == .popUp ? ". It pops up at \(time.formatted(date: .omitted, time: .shortened))." : ".")
        case .task:
            let t = ChecklistSave.asTask(draft, due: due, ctx: ctx)
            message = "Added “\(t.title)” with \(draft.items.count) steps."
        case .note:
            let n = ChecklistSave.asNote(draft, ctx: ctx)
            message = "Saved to Notes: \(n.title)"
        }
        Haptics.success()
        onSaved(message)
        dismiss()
    }
}
