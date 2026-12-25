import SwiftUI
import SwiftData

/// How the running timer looks: the ring, or one of the three designs. Each device keeps its own.
enum FocusFace: String, DesignOption {
    case clearDay, timeLeft, plainWords, original
    var id: String { rawValue }
    static let standard = FocusFace.clearDay
    var design: KeelDesign? { KeelDesign(rawValue: rawValue) }
    var title: String { design?.title ?? "Ring" }
    var detail: String {
        switch self {
        case .clearDay: "A card that empties, with the steps to tick off."
        case .timeLeft: "The minutes, huge, on a page that drains."
        case .plainWords: "One step at a time, in words."
        case .original: "The time ring, as before."
        }
    }
    var icon: String { design?.icon ?? "timer" }
}

struct FocusFaceSection: View {
    @AppStorage(KeelDesign.focusKey) private var raw = FocusFace.standard.rawValue
    var body: some View {
        Section {
            Picker(selection: $raw) {
                ForEach(FocusFace.allCases) { f in Label(f.title, systemImage: f.icon).tag(f.rawValue) }
            } label: { Label("While a timer runs", systemImage: "timer") }
            Text((FocusFace(rawValue: raw) ?? .standard).detail).font(.caption).foregroundStyle(.secondary)
        } header: { Text("Design") }
    }
}

/// The running timer in one of the three designs.
struct DoingIt<Ending: View>: View {
    let design: KeelDesign
    let task: TaskItem?
    let left: Double
    let total: Double
    let paused: Bool
    let locked: Bool                     // Locked: no pausing or finishing before time
    let finish: () -> Void               // done: ticks the task off and ends the timer
    let pause: () -> Void
    let more: () -> Void
    @ViewBuilder let ending: () -> Ending        // the way out before time (cool-down and commit rules included)

    @Environment(\.modelContext) private var ctx
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 150
    @State private var stuck = false
    @State private var after: String?

    private var look: DesignLook {
        DesignLook(design, dark: DesignNight.isDark(PagePrefs(), design, system: scheme == .dark))
    }
    private var steps: [MicroStep] { task?.microSteps ?? [] }
    private var minutes: Int { Int((left / 60).rounded(.up)) }
    private var part: CGFloat { CGFloat(DayMath.fill(left: left, whole: total)) }
    private var ends: String { Date().addingTimeInterval(left).formatted(date: .omitted, time: .shortened) }
    private var name: String { task?.title ?? "Focus" }

    var body: some View {
        VStack(spacing: 22) {
            switch design {
            case .clearDay: clear
            case .timeLeft: time
            case .plainWords: words
            }
        }
        .foregroundStyle(look.ink)
        .environment(\.designLook, look)
        .environment(\.colorScheme, look.dark ? .dark : .light)
        .task(id: Int(Date().addingTimeInterval(left).timeIntervalSince1970 / 120)) { findNext() }
    }

    // MARK: Clear day

    @ViewBuilder private var clear: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(name).font(look.font(.title, .bold)).multilineTextAlignment(.leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(minutes == 0 ? "Time's up" : "\(minutes) min left").font(look.font(.largeTitle, .bold)).monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                Text(paused ? "Paused" : minutes == 0 ? "Finish up, or take more time" : "Ends \(ends)").font(look.font(.subheadline))
            }
            if !steps.isEmpty { VStack(alignment: .leading, spacing: 2) { ForEach(steps) { s in stepRow(s) } } }
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 330, alignment: .topLeading)
        .background { drain(look.fill, over: look.card) }
        .clipShape(.rect(cornerRadius: 30))
        .overlay(RoundedRectangle(cornerRadius: 30).strokeBorder(look.accent.opacity(0.5), lineWidth: 1))
        controls
        quiet
    }

    // MARK: Time left

    @ViewBuilder private var time: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(look.font(.title3, .semibold)).multilineTextAlignment(.leading)
            Text("\(minutes)").font(.system(size: min(size, 230), weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
            Text(paused ? "minutes left, paused" : minutes == 1 ? "minute left" : "minutes left").font(look.font(.title2, .semibold))
            if let s = steps.first(where: { !$0.done }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next step").font(look.font(.footnote, .semibold)).foregroundStyle(look.soft)
                    stepRow(s)
                }
                .padding(.top, 18)
            }
            if let after { Text(after).font(look.font(.subheadline)).foregroundStyle(look.soft).padding(.top, 8) }
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 420, alignment: .topLeading)
        .background { drain(look.fill, over: look.pale) }
        .clipShape(.rect(cornerRadius: 30))
        .accessibilityElement(children: .contain)
        controls
        quiet
    }

    // MARK: Plain words

    @ViewBuilder private var words: some View {
        let at = steps.firstIndex { !$0.done }
        VStack(alignment: .leading, spacing: 18) {
            if let at {
                Text("Step \(at + 1) of \(steps.count)").font(look.font(.headline)).foregroundStyle(look.soft)
                Text(DayMath.sentence(steps[at].text)).font(look.font(.largeTitle, .semibold))
            } else {
                if !steps.isEmpty { Text("Every step is done").font(look.font(.headline)).foregroundStyle(look.soft) }
                Text(DayMath.sentence(name)).font(look.font(.largeTitle, .semibold))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(look.line)
                    Capsule().fill(look.accent).frame(width: g.size.width * (1 - part))
                }
            }
            .frame(height: 6).accessibilityHidden(true)
            Text(paused ? "Paused with \(minutes) min left." : minutes == 0 ? "The time is up." : "\(minutes) min left, until \(ends).").font(look.font(.subheadline)).foregroundStyle(look.soft)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 280, alignment: .leading)
        if let at, at < steps.count - 1 {
            wide("Done, what's next?") { tick(steps[at]) }
        } else if !locked || left == 0 {
            wide("Done", finish)
        }
        HStack(spacing: 8) {
            if task != nil { DesignButton(title: stuck ? "One moment…" : "I'm stuck") { Task { await unstick(at) } }.disabled(stuck) }
            if !locked { DesignButton(title: paused ? "Carry on" : "Take a break", act: pause) }
            if minutes <= 5 { DesignButton(title: "+5 min", act: more) }
        }
        quiet
    }

    // MARK: Pieces

    private func drain(_ fill: Color, over base: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                base
                fill.frame(height: g.size.height * part)
            }
        }
        .animation(reduceMotion ? nil : .linear(duration: 1), value: part)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if !locked || left == 0 { DesignButton(title: "Done", icon: "checkmark", strong: true, act: finish) }
            if !locked { DesignButton(title: paused ? "Carry on" : "Pause", icon: paused ? "play.fill" : "pause.fill", act: pause) }
            DesignButton(title: "+5 min", act: more)
        }
    }
    private var quiet: some View { ending().font(look.font(.subheadline)).frame(minHeight: 44) }

    private func wide(_ t: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(look.font(.headline)).foregroundStyle(look.onAccent).frame(maxWidth: .infinity, minHeight: 54)
                .background(look.accent, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func stepRow(_ s: MicroStep) -> some View {
        Button { tick(s) } label: {
            HStack(spacing: 10) {
                Image(systemName: s.done ? "checkmark.circle.fill" : "circle").font(.title3)
                Text(s.text).font(look.font(.body)).strikethrough(s.done).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .opacity(s.done ? 0.6 : 1).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(s.done ? .isSelected : [])
    }

    private func tick(_ s: MicroStep) {
        guard let task, let i = task.microSteps.firstIndex(where: { $0.id == s.id }) else { return }
        task.microSteps[i].done.toggle()
        task.updatedAt = Date()
        try? ctx.save()
        Haptics.success()
    }

    /// Splits the step you're on (or the whole task) into smaller ones.
    private func unstick(_ at: Int?) async {
        guard let task else { return }
        stuck = true
        let what = at.map { steps[$0].text } ?? task.title
        let smaller = await AIRouter.shared.breakDown(what, minutesAvailable: max(5, minutes))
        stuck = false
        guard !smaller.isEmpty else { UndoCenter.shared.notify("Try just the first two minutes of it"); return }
        if let at, task.microSteps.indices.contains(at), task.microSteps[at].text == what {
            task.microSteps.replaceSubrange(at...at, with: smaller)
        } else {
            task.microSteps += smaller
        }
        task.updatedAt = Date()
        try? ctx.save()
        Haptics.tap()
    }

    /// "Team sync is 14 min after."
    private func findNext() {
        let end = Date().addingTimeInterval(left)
        let next = CalendarService.shared.todaysEvents().filter { !$0.isAllDay && $0.startDate >= end && CalendarRoles.shows($0) }
            .min { $0.startDate < $1.startDate }
        guard let next else { after = nil; return }
        let gap = Int(next.startDate.timeIntervalSince(end) / 60)
        after = gap < 1 ? "\(next.title ?? "Your next event") is right after." : "\(next.title ?? "Your next event") is \(DayMath.length(gap)) after."
    }
}
