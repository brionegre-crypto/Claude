import SwiftUI
import SwiftData

// MARK: - Ideate
//
// Start from an idea ("Build a deeper emotional connection with my wife") and Keel walks you through it, one screen at
// a time: things to do this month, every week and every day. Each list is a suggestion: tick what fits, edit the
// words, add your own, or ask for different ones. At the end it becomes a goal with month and week goals under it,
// and the weekly and daily actions become repeating tasks linked to it, so they show up on Today without you
// having to remember them.

struct IdeaAction: Identifiable, Hashable {
    let id = UUID()
    var text: String
    var on: Bool = true
}

enum IdeaTier: Int, CaseIterable {
    case month, week, day
    var title: String { switch self { case .month: "This month"; case .week: "Every week"; case .day: "Every day" } }
    var icon: String { switch self { case .month: "calendar.badge.clock"; case .week: "calendar"; case .day: "sun.max" } }
    var hint: String {
        switch self {
        case .month: "Bigger moves you'd make once or twice this month."
        case .week: "Rhythms to keep each week. One or two is plenty."
        case .day: "Tiny actions, under 10 minutes, that add up."
        }
    }
    var ask: String {
        switch self {
        case .month: "4 bigger actions to do once this month (a plan, an event, a conversation, a purchase)"
        case .week: "4 actions to repeat every week, each 15 to 60 minutes"
        case .day: "4 tiny actions to repeat every day, each under 10 minutes"
        }
    }
}

@MainActor
enum Ideator {
    /// Four suggestions for one tier. Uses on-device AI, or your AI account, else sensible starters.
    static func suggest(_ idea: String, why: String, tier: IdeaTier, avoid: [String]) async -> [String] {
        var prompt = """
        Someone with ADHD has this idea: "\(idea)".
        """
        if !why.isEmpty { prompt += "\nWhy it matters to them: \(why)" }
        prompt += """

        Suggest \(tier.ask) that move this idea forward. Make each specific and doable, starting with a verb, under 12 words.
        Reply with exactly 4 lines, one action per line, no numbering, no extra text.
        """
        if !avoid.isEmpty { prompt += "\nDon't repeat these: " + avoid.joined(separator: "; ") }
        if let out = await AIRouter.shared.write(prompt) {
            let lines = out.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "-•*0123456789.) ")) }
                .filter { $0.count > 3 && $0.count < 140 }
            if lines.count >= 2 { return Array(lines.prefix(4)) }
        }
        return starters(idea, tier)
    }

    static func starters(_ idea: String, _ tier: IdeaTier) -> [String] {
        switch tier {
        case .month: ["Write down what \"\(idea)\" looks like when it's working", "Block one evening for a focused step", "Ask someone who's done it for one tip", "Review progress on the last Sunday"]
        case .week: ["Set aside 30 minutes for it", "Check in on how it's going", "Plan next week's step on Sunday", "Do one thing that's a little uncomfortable"]
        case .day: ["Spend 5 minutes on it", "Write one line about it tonight", "Say one thing out loud that moves it forward", "Notice one small win"]
        }
    }

    /// Makes the goal, its month and week goals, and repeating tasks. Returns the new goal.
    @discardableResult
    static func commit(idea: String, why: String, area: LifeArea, month: [String], week: [String], day: [String], ctx: ModelContext) -> Goal {
        let g = Goal(title: idea, area: area)
        g.why = why
        g.emoji = "💡"
        ctx.insert(g)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        // Month actions: a goal each for this month, due spread across the month.
        let monthEnd = GoalHorizon.month.end().addingTimeInterval(-1)
        let span = max(0, cal.dateComponents([.day], from: today, to: monthEnd).day ?? 0)
        for (i, m) in month.enumerated() {
            let mg = PeriodGoals.make(m, .month, target: nil, unit: nil, area: area, parent: g.id, ctx: ctx)
            let offset = month.count == 1 ? span : Int((Double(span) * Double(i + 1) / Double(month.count)).rounded())
            mg.targetDate = cal.date(byAdding: .day, value: offset, to: today)
        }
        // Week actions: this week's goal, plus a weekly repeating task so it comes back.
        for w in week {
            _ = PeriodGoals.make(w, .week, target: nil, unit: nil, area: area, parent: g.id, ctx: ctx)
            let t = QuickAdd.create(w, in: ctx, defaultDue: GoalHorizon.week.end().addingTimeInterval(-1))
            t.goalId = g.id
            t.recurrence = Recurrence(frequency: .weekly)
            t.updatedAt = Date()
        }
        // Daily actions: repeating daily tasks starting today.
        for d in day {
            let t = QuickAdd.create(d, in: ctx, defaultDue: today)
            t.goalId = g.id
            t.recurrence = Recurrence(frequency: .daily)
            t.estimatedMinutes = t.estimatedMinutes ?? 10
            t.updatedAt = Date()
        }
        try? ctx.save()
        return g
    }
}

struct IdeateView: View {
    var seed: String = ""
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0                 // 0 idea · 1 month · 2 week · 3 day · 4 review
    @State private var idea = ""
    @State private var why = ""
    @State private var area: LifeArea = .relationships
    @State private var lists: [IdeaTier: [IdeaAction]] = [:]
    @State private var loading: IdeaTier?
    @State private var custom = ""

    private let examples = ["Build a deeper emotional connection with my wife", "Be more present with my kids", "Grow the men's ministry at church", "Get out of debt", "Pray with more consistency"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step), total: 4).tint(DS.Palette.accent).padding(.horizontal).padding(.top, 6)
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        switch step {
                        case 0: ideaStep
                        case 1, 2, 3: tierStep(IdeaTier(rawValue: step - 1) ?? .month)
                        default: reviewStep
                        }
                    }
                    .padding()
                    .animation(DS.spring, value: step)
                }
                footer
            }
            .navigationTitle("Ideate").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { if idea.isEmpty { idea = seed } }
        }
        .presentationDetents([.large])
    }

    // MARK: Steps

    private var ideaStep: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("What's the idea?").font(DS.Font.title)
            Text("Something you want more of in your life. Keel will suggest what to do this month, every week and every day.")
                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            HStack(alignment: .top) {
                TextField("e.g. Build a deeper emotional connection with my wife", text: $idea, axis: .vertical)
                    .font(DS.Font.body).lineLimit(1...4)
                KeelMicButton(text: $idea, context: .task, separator: " ", size: 20)
            }
            .padding(DS.Space.m).background { PremiumSurface() }
            TextField("Why it matters (optional)", text: $why, axis: .vertical)
                .font(DS.Font.body).lineLimit(1...4)
                .padding(DS.Space.m).background { PremiumSurface() }
            Picker("Life area", selection: $area) { ForEach(LifeArea.allCases) { Label($0.title, systemImage: $0.icon).tag($0) } }
            if idea.isEmpty {
                Text("IDEAS").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).padding(.top, 6)
                ForEach(examples, id: \.self) { e in
                    Button { idea = e } label: {
                        Label(e, systemImage: "lightbulb").font(DS.Font.caption).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered).tint(DS.Palette.accent)
                }
            }
        }
    }

    private func tierStep(_ tier: IdeaTier) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Label(tier.title, systemImage: tier.icon).font(DS.Font.title)
            Text(tier.hint).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            Text("“\(idea)”").font(DS.Font.caption.italic()).foregroundStyle(DS.Palette.accent)
            if loading == tier && (lists[tier] ?? []).isEmpty {
                HStack(spacing: 10) { ProgressView(); Text("Thinking of a few…").foregroundStyle(DS.Palette.inkSoft) }.padding(.vertical)
            }
            ForEach(Binding(get: { lists[tier] ?? [] }, set: { lists[tier] = $0 })) { $a in
                HStack(alignment: .top, spacing: DS.Space.m) {
                    Button { withAnimation(DS.spring) { a.on.toggle() }; Haptics.tap() } label: {
                        Image(systemName: a.on ? "checkmark.circle.fill" : "circle").font(.title2)
                            .foregroundStyle(a.on ? DS.Palette.calm : DS.Palette.inkSoft)
                    }
                    .buttonStyle(.plain).accessibilityLabel(a.on ? "Don't keep \(a.text)" : "Keep \(a.text)")
                    TextField("Action", text: $a.text, axis: .vertical).font(DS.Font.body)
                        .foregroundStyle(a.on ? DS.Palette.ink : DS.Palette.inkSoft)
                }
                .padding(DS.Space.m).background { PremiumSurface() }
            }
            HStack {
                TextField("Add your own", text: $custom).onSubmit { addCustom(tier) }
                Button("Add") { addCustom(tier) }.disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(DS.Space.m).background { PremiumSurface() }
            Button {
                Task { await load(tier, more: true) }
            } label: { Label(loading == tier ? "Thinking…" : "Suggest different ones", systemImage: "arrow.triangle.2.circlepath") }
                .buttonStyle(.bordered).disabled(loading != nil)
        }
        .task(id: tier) { if (lists[tier] ?? []).isEmpty { await load(tier, more: false) } }
    }

    private var reviewStep: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Your plan").font(DS.Font.title)
            Text("💡 \(idea)").font(DS.Font.headline)
            if !why.isEmpty { Text(why).font(DS.Font.caption.italic()).foregroundStyle(DS.Palette.inkSoft) }
            ForEach(IdeaTier.allCases, id: \.rawValue) { tier in
                let kept = chosen(tier)
                if !kept.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(tier.title, systemImage: tier.icon).font(DS.Font.headline)
                        ForEach(kept, id: \.self) { Text("• \($0)").font(DS.Font.body) }
                        Text(tier == .month ? "Become goals for this month, spread across the weeks left." : tier == .week ? "This week's goals, and a weekly repeating task each." : "Repeating daily tasks, starting today.")
                            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .padding(DS.Space.m).frame(maxWidth: .infinity, alignment: .leading).background { PremiumSurface() }
                }
            }
            Text("Everything is linked to the idea in Goals, so you can see it all in one place and share it as a PDF.")
                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
        }
    }

    private var footer: some View {
        HStack {
            if step > 0 { Button("Back") { withAnimation(DS.spring) { step -= 1 } }.buttonStyle(.bordered) }
            Spacer()
            if step < 4 {
                Button(step == 0 ? "Suggest actions" : "Next") { withAnimation(DS.spring) { step += 1 }; Haptics.tap() }
                    .buttonStyle(.borderedProminent).tint(DS.Palette.accent)
                    .disabled(idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button("Add to Keel") {
                    Ideator.commit(idea: idea.trimmingCharacters(in: .whitespacesAndNewlines), why: why, area: area,
                                   month: chosen(.month), week: chosen(.week), day: chosen(.day), ctx: ctx)
                    Haptics.success(); dismiss()
                }
                .buttonStyle(.borderedProminent).tint(DS.Palette.calm)
            }
        }
        .padding()
        .background(.bar)
    }

    // MARK: Helpers

    private func chosen(_ tier: IdeaTier) -> [String] {
        (lists[tier] ?? []).filter(\.on).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func addCustom(_ tier: IdeaTier) {
        let t = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        withAnimation(DS.spring) { lists[tier, default: []].append(IdeaAction(text: t)) }
        custom = ""
    }

    private func load(_ tier: IdeaTier, more: Bool) async {
        loading = tier
        let current = lists[tier] ?? []
        let fresh = await Ideator.suggest(idea, why: why, tier: tier, avoid: current.map(\.text))
        withAnimation(DS.spring) {
            // Keep the ones you ticked; replace the rest with new ideas.
            lists[tier] = (more ? current.filter(\.on) : []) + fresh.map { IdeaAction(text: $0) }
        }
        loading = nil
    }
}

/// The Goals screen's way in.
struct IdeateCard: View {
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: DS.Space.m) {
                Image(systemName: "lightbulb.max").font(.title2).foregroundStyle(DS.Palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ideate").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                    Text("Turn an idea into what to do this month, every week and every day.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            .padding(DS.Space.m)
            .background { PremiumSurface(tint: DS.Palette.accent) }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) { IdeateView() }
    }
}
