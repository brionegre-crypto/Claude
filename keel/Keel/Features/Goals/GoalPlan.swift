import SwiftUI
import SwiftData
import FoundationModels
import UIKit
import CoreText

// MARK: - From this month's goals to this week's and today's
//
// For every goal this month that has no goal under it yet this week (or today), Keel suggests one: a week goal sized
// to what's left of the month, and a small "win for today". Nothing is added until you look it over; every line is
// editable, and each one is linked to the month goal it serves.

struct GoalSuggestion: Identifiable {
    let id = UUID()
    let month: Goal
    var keepWeek: Bool
    var week: String
    var weekTarget: Double?
    var weekUnit: String
    var keepDay: Bool
    var day: String
    let existingWeek: Goal?        // a week goal already serving this month goal (today's then serves it)
}

@MainActor
enum MonthPlan {
    @Generable
    struct Steps {
        @Guide(description: "One goal for this week that moves the month goal forward, short, concrete and finishable this week") var week: String
        @Guide(description: "The number for this week's goal if it's countable (pages, workouts, dollars), else 0") var weekTarget: Int
        @Guide(description: "The unit for that number, like 'workouts', or empty") var weekUnit: String
        @Guide(description: "One small thing to do today toward this week's goal, doable in under an hour, starting with a verb") var today: String
    }

    static func monthGoals(_ all: [Goal]) -> [Goal] { PeriodGoals.goals(all, .month).filter { !PeriodGoals.isDone($0) } }

    /// Month goals still missing a week goal this week or a goal for today.
    static func needsPlan(_ all: [Goal]) -> [Goal] {
        let week = PeriodGoals.goals(all, .week), day = PeriodGoals.goals(all, .day)
        return monthGoals(all).filter { m in
            let w = week.first { $0.parentId == m.id }
            let hasDay = day.contains { $0.parentId == m.id || ($0.parentId != nil && $0.parentId == w?.id) }
            return w == nil || !hasDay
        }
    }

    /// Weeks left in the month, counting this one.
    static func weeksLeft() -> Int {
        let cal = Calendar.current
        let end = GoalHorizon.month.end().addingTimeInterval(-1)
        let w = (cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: end).day ?? 0) / 7 + 1
        return max(1, w)
    }

    static func suggest(_ all: [Goal]) async -> [GoalSuggestion] {
        let week = PeriodGoals.goals(all, .week), day = PeriodGoals.goals(all, .day)
        let left = weeksLeft()
        var out: [GoalSuggestion] = []
        for m in needsPlan(all) {
            let w = week.first { $0.parentId == m.id }
            let hasDay = day.contains { $0.parentId == m.id || ($0.parentId != nil && $0.parentId == w?.id) }
            var s = fallback(m, weeksLeft: left, existingWeek: w)
            if case .available = SystemLanguageModel.default.availability {
                let session = LanguageModelSession(instructions: "You help someone with ADHD turn a goal for this month into one goal for this week and one small win for today. Be concrete and modest. This week's goal must feel doable; today's must take under an hour.")
                var prompt = "Month goal: \(m.title)"
                if !m.why.isEmpty { prompt += "\nWhy it matters: \(m.why)" }
                if m.target != nil { prompt += "\nProgress so far: \(PeriodGoals.progressText(m))" }
                prompt += "\nWeeks left in the month, counting this one: \(left)"
                if let w { prompt += "\nThis week's goal is already set: \(w.title). Suggest only today's step toward it." }
                if let r = try? await session.respond(to: prompt, generating: Steps.self).content {
                    if w == nil, !r.week.trimmingCharacters(in: .whitespaces).isEmpty {
                        s.week = r.week; s.weekTarget = r.weekTarget > 0 ? Double(r.weekTarget) : s.weekTarget; s.weekUnit = r.weekTarget > 0 ? r.weekUnit : s.weekUnit
                    }
                    if !r.today.trimmingCharacters(in: .whitespaces).isEmpty { s.day = r.today }
                }
            }
            s.keepWeek = w == nil
            s.keepDay = !hasDay
            out.append(s)
        }
        return out
    }

    /// Without on-device AI: split what's left of a countable goal across the weeks left; otherwise a clear first step.
    static func fallback(_ m: Goal, weeksLeft: Int, existingWeek: Goal?) -> GoalSuggestion {
        var week = "Move forward on: \(m.title)", target: Double?, unit = m.unit ?? ""
        var day = "Spend 20 minutes on: \(existingWeek?.title ?? m.title)"
        if let t = m.target, t > 0 {
            let remaining = max(0, t - m.current)
            let perWeek = (remaining / Double(weeksLeft)).rounded(.up)
            if perWeek > 0 {
                target = perWeek
                week = "\(m.title): \(fmt(perWeek))\(unit.isEmpty ? "" : " " + unit) this week"
                let perDay = max(1, (perWeek / 5).rounded(.up))
                day = "Do \(fmt(perDay))\(unit.isEmpty ? "" : " " + unit) toward \(m.title)"
            }
        }
        return GoalSuggestion(month: m, keepWeek: existingWeek == nil, week: week, weekTarget: target, weekUnit: unit,
                              keepDay: true, day: day, existingWeek: existingWeek)
    }

    static func fmt(_ x: Double) -> String { x == x.rounded() ? String(Int(x)) : String(format: "%.1f", x) }

    /// Adds the chosen week and day goals, each linked to what it serves. Returns how many were added.
    @discardableResult
    static func apply(_ list: [GoalSuggestion], ctx: ModelContext) -> Int {
        var n = 0
        for s in list {
            var weekGoal = s.existingWeek
            let wTitle = s.week.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.keepWeek, weekGoal == nil, !wTitle.isEmpty {
                weekGoal = PeriodGoals.make(wTitle, .week, target: s.weekTarget, unit: s.weekUnit, area: s.month.area, parent: s.month.id, ctx: ctx)
                n += 1
            }
            let dTitle = s.day.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.keepDay, !dTitle.isEmpty {
                _ = PeriodGoals.make(dTitle, .day, target: nil, unit: nil, area: s.month.area, parent: weekGoal?.id ?? s.month.id, ctx: ctx)
                n += 1
            }
        }
        return n
    }
}

struct MonthPlanSheet: View {
    let all: [Goal]
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var items: [GoalSuggestion] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Form {
                if loading {
                    Section { HStack(spacing: 10) { ProgressView(); Text("Reading this month's goals…").foregroundStyle(DS.Palette.inkSoft) } }
                } else if items.isEmpty {
                    Section { Text("Every goal this month already has a goal this week and one for today.").foregroundStyle(DS.Palette.inkSoft) }
                } else {
                    ForEach($items) { $s in
                        Section {
                            if let w = s.existingWeek {
                                Label("This week: \(w.title)", systemImage: "calendar").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                            } else {
                                Toggle(isOn: $s.keepWeek) { Label("This week", systemImage: "calendar") }
                                if s.keepWeek { TextField("This week's goal", text: $s.week, axis: .vertical) }
                            }
                            Toggle(isOn: $s.keepDay) { Label("Today", systemImage: "sun.max") }
                            if s.keepDay { TextField("Today's win", text: $s.day, axis: .vertical) }
                        } header: {
                            Text("🗓️ \(s.month.title)").textCase(nil)
                        } footer: {
                            if s.month.target != nil { Text("Month so far: \(PeriodGoals.progressText(s.month)) · \(MonthPlan.weeksLeft()) week\(MonthPlan.weeksLeft() == 1 ? "" : "s") left") }
                        }
                    }
                }
            }
            .navigationTitle("Plan from the month").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let n = MonthPlan.apply(items, ctx: ctx)
                        if n > 0 { Haptics.success() }
                        dismiss()
                    }
                    .disabled(loading || !items.contains { ($0.keepWeek && $0.existingWeek == nil) || $0.keepDay })
                }
            }
            .task {
                items = await MonthPlan.suggest(all)
                loading = false
            }
        }
        .presentationDetents([.large])
    }
}

/// Shown above the week and today goals: appears by itself when a month goal has nothing under it this week or today.
struct MonthPlanPrompt: View {
    let all: [Goal]
    @State private var open = false

    var body: some View {
        let missing = MonthPlan.needsPlan(all)
        if !missing.isEmpty {
            Button { open = true } label: {
                HStack(spacing: DS.Space.m) {
                    Image(systemName: "wand.and.stars").font(.title3).foregroundStyle(DS.Palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Suggest this week's and today's goals").font(DS.Font.body.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                        Text("From \(missing.count) month goal\(missing.count == 1 ? "" : "s"). You review before anything is added.")
                            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .padding(DS.Space.m)
                .background { PremiumSurface(tint: DS.Palette.accent) }
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $open) { MonthPlanSheet(all: all) }
        }
    }
}

// MARK: - Share as a PDF
//
// One readable page flow: the big goals first, then what each breaks into this month, this week and today, with
// progress, the reason it matters and its steps. Someone who has never seen Keel can follow it top to bottom.

@MainActor
enum GoalsPDF {
    static func make(goals all: [Goal], tasks: [TaskItem], theme: String) -> URL? {
        let goals = all.filter { !$0.isArchived }
        let doc = NSMutableAttributedString()
        let ink = UIColor(red: 0.12, green: 0.16, blue: 0.21, alpha: 1)
        let soft = UIColor(red: 0.42, green: 0.45, blue: 0.50, alpha: 1)
        let accent = UIColor(red: 0.75, green: 0.22, blue: 0.16, alpha: 1)
        let calm = UIColor(red: 0.20, green: 0.50, blue: 0.40, alpha: 1)

        func serif(_ size: CGFloat, _ weight: UIFont.Weight = .semibold) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        func para(_ indent: CGFloat, before: CGFloat = 0, after: CGFloat = 2) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = indent; p.headIndent = indent + 14
            p.paragraphSpacingBefore = before; p.paragraphSpacing = after; p.lineSpacing = 1.5
            return p
        }
        func add(_ text: String, _ font: UIFont, _ color: UIColor, _ style: NSParagraphStyle) {
            doc.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }

        let now = Date()
        // Title
        add("Goals", serif(30, .bold), ink, para(0, after: 2))
        add("\(GoalHorizon.month.label()) · shared \(now.formatted(date: .abbreviated, time: .omitted))", .systemFont(ofSize: 11), soft, para(0, after: 10))
        if !theme.trimmingCharacters(in: .whitespaces).isEmpty {
            add("Theme of the year: \(theme)", serif(15, .medium), accent, para(0, after: 10))
        }
        add("How to read this: each big goal is broken into a goal for this month, then this week, then today. Indented goals serve the one above them. ✓ means done; numbers show progress.",
            .systemFont(ofSize: 11), soft, para(0, after: 14))

        // At a glance
        var glance: [String] = []
        for h in [GoalHorizon.year, .month, .week, .day] {
            let g = PeriodGoals.goals(goals, h)
            if !g.isEmpty { glance.append("\(h.title): \(g.filter(PeriodGoals.isDone).count) of \(g.count) done") }
        }
        if !glance.isEmpty {
            add("At a glance", serif(17), ink, para(0, before: 4, after: 4))
            add(glance.joined(separator: "   ·   "), .systemFont(ofSize: 12, weight: .medium), calm, para(0, after: 14))
        }

        // The flow, top down
        func isCurrent(_ g: Goal) -> Bool {
            guard let raw = g.horizon, let h = GoalHorizon(rawValue: raw) else { return true }      // long-term goals always count
            guard let s = g.periodStart else { return false }
            return Calendar.current.isDate(s, inSameDayAs: h.start(of: now))
        }
        let shown = goals.filter(isCurrent)
        let ids = Set(shown.map(\.id))
        func rank(_ g: Goal) -> Int {
            switch g.horizon.flatMap(GoalHorizon.init(rawValue:)) {
            case .none: return 0
            case .some(.year): return 1
            case .some(.month): return 2
            case .some(.week): return 3
            case .some(.day): return 4
            }
        }
        func children(_ g: Goal) -> [Goal] {
            shown.filter { $0.parentId == g.id }.sorted { rank($0) < rank($1) || (rank($0) == rank($1) && $0.createdAt < $1.createdAt) }
        }
        func line(_ g: Goal, level: Int) {
            let indent = CGFloat(level) * 22
            let done = PeriodGoals.isDone(g)
            let tier = g.horizon.flatMap(GoalHorizon.init(rawValue:))?.title.uppercased() ?? "BIG PICTURE · \(g.area.title.uppercased())"
            add(tier, .systemFont(ofSize: 8.5, weight: .semibold), level == 0 ? accent : soft, para(indent, before: level == 0 ? 12 : 6, after: 1))
            add("\(done ? "✓" : "○")  \(g.title)", level == 0 ? serif(16) : serif(13.5, .medium), done ? calm : ink, para(indent, after: 1))
            var meta: [String] = []
            if g.target != nil { meta.append(PeriodGoals.progressText(g)) }
            if let d = g.targetDate, !done { meta.append("due \(d.formatted(.dateTime.month(.abbreviated).day()))") }
            if !meta.isEmpty { add(meta.joined(separator: " · "), .systemFont(ofSize: 10.5), soft, para(indent + 16, after: 1)) }
            if !g.why.trimmingCharacters(in: .whitespaces).isEmpty {
                add("Why: \(g.why)", .italicSystemFont(ofSize: 10.5), soft, para(indent + 16, after: 1))
            }
            let steps = tasks.filter { $0.goalId == g.id }.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
            if !steps.isEmpty {
                add("Steps: \(steps.filter(\.isDone).count) of \(steps.count) done", .systemFont(ofSize: 10, weight: .medium), soft, para(indent + 16, after: 0))
                for t in steps.prefix(8) {
                    add("\(t.isDone ? "✓" : "–") \(t.title)", .systemFont(ofSize: 10), t.isDone ? calm : ink, para(indent + 26, after: 0))
                }
                if steps.count > 8 { add("+ \(steps.count - 8) more", .systemFont(ofSize: 10), soft, para(indent + 26, after: 0)) }
            }
            for c in children(g) { line(c, level: level + 1) }
        }
        let roots = shown.filter { $0.parentId.map { !ids.contains($0) } ?? true }
            .sorted { rank($0) < rank($1) || (rank($0) == rank($1) && $0.createdAt < $1.createdAt) }
        if roots.isEmpty {
            add("No goals set yet.", .systemFont(ofSize: 12), soft, para(0))
        }
        var lastSection = -1
        for r in roots {
            let section = rank(r)
            if section != lastSection {
                let name = ["The big picture", "This year", "This month", "This week", "Today"][section]
                add(name, serif(19, .bold), ink, para(0, before: 16, after: 2))
                lastSection = section
            }
            line(r, level: 0)
        }
        add("Made with Keel", .systemFont(ofSize: 9), soft, para(0, before: 18))

        // Lay it out across US Letter pages
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let frameRect = page.insetBy(dx: 54, dy: 56)
        let name = "Goals \(GoalHorizon.month.label()).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let setter = CTFramesetterCreateWithAttributedString(doc as CFAttributedString)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        do {
            try renderer.writePDF(to: url) { pdf in
                var start = 0, pageNo = 0
                repeat {
                    pdf.beginPage()
                    pageNo += 1
                    let cg = pdf.cgContext
                    cg.saveGState()
                    cg.textMatrix = .identity
                    cg.translateBy(x: 0, y: page.height)
                    cg.scaleBy(x: 1, y: -1)
                    let path = CGPath(rect: CGRect(x: frameRect.minX, y: page.height - frameRect.maxY, width: frameRect.width, height: frameRect.height), transform: nil)
                    let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), path, nil)
                    CTFrameDraw(frame, cg)
                    let visible = CTFrameGetVisibleStringRange(frame)
                    cg.restoreGState()
                    ("\(pageNo)" as NSString).draw(at: CGPoint(x: page.width / 2 - 4, y: page.height - 34),
                                                  withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: soft])
                    if visible.length == 0 { break }
                    start += visible.length
                } while start < doc.length
            }
            return url
        } catch { return nil }
    }
}

/// Toolbar button: builds the PDF and opens the share sheet.
struct ShareGoalsButton: View {
    @Query(filter: #Predicate<Goal> { !$0.isArchived }) private var goals: [Goal]
    @Query(filter: #Predicate<TaskItem> { $0.goalId != nil }) private var tasks: [TaskItem]
    @AppStorage("year.theme") private var theme = ""
    @State private var file: ExportFile?

    var body: some View {
        Button {
            if let url = GoalsPDF.make(goals: goals, tasks: tasks, theme: theme) { file = ExportFile(url: url); Haptics.tap() }
        } label: { Label("Share goals as PDF", systemImage: "square.and.arrow.up") }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
    }
}
