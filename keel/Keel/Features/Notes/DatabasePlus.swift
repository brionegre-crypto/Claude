import SwiftUI
import SwiftData
import Charts

// MARK: - Rollups: a number worked out from the rows a relation links to

/// Stored in the property's options: [relation property id, property id in the linked database, calculation].
@MainActor
enum DBRollup {
    enum Calc: String, CaseIterable, Identifiable {
        case count, sum, average, min, max, done, earliest, latest, list
        var id: String { rawValue }
        var label: String {
            switch self {
            case .count: "Count rows"; case .sum: "Sum"; case .average: "Average"; case .min: "Smallest"; case .max: "Largest"
            case .done: "Percent done"; case .earliest: "Earliest date"; case .latest: "Latest date"; case .list: "List values"
            }
        }
    }

    static func evaluate(_ p: DBProperty, row: Note) -> String {
        guard p.options.count >= 3, let ctx = row.modelContext else { return "" }
        let ids = DBRelation.ids(row.props[p.options[0]] ?? "")
        guard !ids.isEmpty else { return "" }
        let linked = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        return calculate(Calc(rawValue: p.options[2]) ?? .count, linked.map { $0.props[p.options[1]] ?? "" })
    }

    /// The calculation itself, on the linked rows' stored values (empty when a row has none).
    static func calculate(_ calc: Calc, _ values: [String]) -> String {
        let filled = values.filter { !$0.isEmpty }
        let numbers = filled.compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }
        switch calc {
        case .count: return String(values.count)
        case .sum: return numbers.isEmpty ? "" : text(numbers.reduce(0, +))
        case .average: return numbers.isEmpty ? "" : text(numbers.reduce(0, +) / Double(numbers.count))
        case .min: return numbers.min().map { text($0) } ?? ""
        case .max: return numbers.max().map { text($0) } ?? ""
        case .done:
            guard !values.isEmpty else { return "" }
            let n = values.filter { ["1", "done", "complete", "completed"].contains($0.lowercased()) }.count
            return "\(Int((Double(n) / Double(values.count) * 100).rounded()))%"
        case .earliest: return day(filled.filter { NotesDatabase.date($0) != nil }.min())
        case .latest: return day(filled.filter { NotesDatabase.date($0) != nil }.max())
        case .list: return filled.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")
        }
    }

    private static func text(_ v: Double) -> String { v.rounded() == v && abs(v) < 1e15 ? String(Int(v)) : String(format: "%.2f", v) }
    private static func day(_ s: String?) -> String { NotesDatabase.date(s)?.formatted(date: .abbreviated, time: .omitted) ?? "" }
}

/// Setting up a rollup in the Properties screen.
struct RollupEditor: View {
    @Binding var property: DBProperty
    let db: Note
    let databases: [Note]

    private func option(_ i: Int) -> Binding<String> {
        Binding(get: { i < property.options.count ? property.options[i] : "" }, set: { new in
            var o = property.options
            while o.count < 3 { o.append("") }
            o[i] = new
            if i == 0 { o[1] = "" }                          // another relation: its columns are different ones
            property.options = o
        })
    }

    var body: some View {
        let relations = db.schema.filter { $0.kind == .relation }
        let relation = relations.first(where: { $0.id == option(0).wrappedValue })
        let target = databases.first(where: { $0.id.uuidString == (relation?.options.first ?? "") })
        let calc = option(2).wrappedValue
        if relations.isEmpty {
            Text("Add a Relation property first: a rollup adds up what that relation links to.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
        } else {
            Picker("From", selection: option(0)) {
                Text("Choose a relation").tag("")
                ForEach(relations) { Text($0.name).tag($0.id) }
            }
            Picker("Calculate", selection: option(2)) {
                Text("Choose").tag("")
                ForEach(DBRollup.Calc.allCases) { Text($0.label).tag($0.rawValue) }
            }
            if calc != DBRollup.Calc.count.rawValue {
                Picker("Using", selection: option(1)) {
                    Text("Choose a property").tag("")
                    ForEach((target?.schema ?? []).filter { ![.relation, .formula, .rollup].contains($0.kind) }) { Text($0.name).tag($0.id) }
                }
            }
        }
    }
}

// MARK: - Chart view

@MainActor
enum DBChart {
    struct Bar: Identifiable, Equatable { let id: String; let value: Double }
    static let groupKey = "chart.group", measureKey = "chart.measure"

    /// Columns a chart can group rows by.
    static func groups(_ schema: [DBProperty]) -> [DBProperty] {
        schema.filter { [.select, .status, .multiSelect, .checkbox, .date, .person].contains($0.kind) }
    }

    /// One bar per value: how many rows have it or, with a number property, what they add up to.
    static func bars(_ rows: [Note], by p: DBProperty, sum measure: DBProperty?) -> [Bar] {
        var totals: [String: Double] = [:]
        var months: [String: Date] = [:]
        for r in rows {
            let raw = r.props[p.id] ?? ""
            var names: [String]
            switch p.kind {
            case .checkbox: names = [raw == "1" ? "Checked" : "Not checked"]
            case .multiSelect: names = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case .date:
                if let d = NotesDatabase.date(raw), let m = Calendar.current.dateInterval(of: .month, for: d)?.start {
                    let name = m.formatted(.dateTime.month(.abbreviated).year())
                    months[name] = m
                    names = [name]
                } else { names = [] }
            default: names = raw.isEmpty ? [] : [raw]
            }
            if names.isEmpty { names = ["Empty"] }
            let value = measure.map { Double((r.props[$0.id] ?? "").replacingOccurrences(of: ",", with: "")) ?? 0 } ?? 1
            for n in names { totals[n, default: 0] += value }
        }
        // Options keep the order you gave them, dates run in time order, anything else goes biggest first; Empty is last.
        let names = totals.keys.sorted { a, b in
            if (a == "Empty") != (b == "Empty") { return b == "Empty" }
            if let x = months[a], let y = months[b] { return x < y }
            let i = p.options.firstIndex(of: a) ?? Int.max, j = p.options.firstIndex(of: b) ?? Int.max
            if i != j { return i < j }
            let u = totals[a] ?? 0, v = totals[b] ?? 0
            return u == v ? a < b : u > v
        }
        return names.map { Bar(id: $0, value: totals[$0] ?? 0) }
    }
}

struct DatabaseChart: View {
    @Bindable var db: Note
    let rows: [Note]

    var body: some View {
        let groups = DBChart.groups(db.schema)
        let numbers = db.schema.filter { $0.kind == .number }
        let group = groups.first(where: { $0.id == db.props[DBChart.groupKey] }) ?? groups.first
        let measure = numbers.first(where: { $0.id == db.props[DBChart.measureKey] })
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if let group {
                let bars = DBChart.bars(rows, by: group, sum: measure)
                let shown = Array(bars.prefix(20))
                HStack {
                    Picker("Group by", selection: Binding(get: { group.id }, set: { db.props[DBChart.groupKey] = $0 })) {
                        ForEach(groups) { Text("By \($0.name)").tag($0.id) }
                    }
                    if !numbers.isEmpty {
                        Picker("Measure", selection: Binding(get: { measure?.id ?? "" }, set: { db.props[DBChart.measureKey] = $0.isEmpty ? nil : $0 })) {
                            Text("Count rows").tag("")
                            ForEach(numbers) { Text("Sum of \($0.name)").tag($0.id) }
                        }
                    }
                }
                .pickerStyle(.menu).font(DS.Font.caption)
                if rows.isEmpty {
                    Text("Add a row to see the chart.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                } else {
                    Chart(shown) { bar in
                        BarMark(x: .value(measure?.name ?? "Rows", bar.value), y: .value(group.name, bar.id), height: .fixed(18))
                            .foregroundStyle(DS.Palette.accent)
                            .cornerRadius(4)
                            .annotation(position: .trailing, alignment: .leading, spacing: 4) {
                                Text(bar.value.formatted(.number.precision(.fractionLength(0...2)))).font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                            }
                    }
                    .chartXAxis(.hidden)
                    .chartYScale(domain: shown.map(\.id))
                    .frame(height: CGFloat(shown.count) * 34 + 12)
                    .padding(.trailing, 24)
                    if bars.count > shown.count {
                        Text("Showing 20 of \(bars.count) groups.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    }
                }
            } else {
                Text("Add a Status, Select, Date, Checkbox or Person property to see rows as a chart.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
        }
    }
}

// MARK: - Form view: add rows one question at a time

struct DatabaseForm: View {
    @Bindable var db: Note
    @Environment(\.modelContext) private var ctx
    @State private var draft = Note(title: "")
    @State private var added = 0

    /// Properties someone can fill in (worked-out ones answer themselves).
    static func questions(_ schema: [DBProperty]) -> [DBProperty] {
        schema.filter { ![.formula, .rollup, .ai].contains($0.kind) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Name").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                TextField("Name", text: $draft.title).textFieldStyle(.roundedBorder)
            }
            ForEach(Self.questions(db.schema)) { p in
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    PropertyValueEditor(property: p, row: draft)
                }
            }
            HStack {
                Button("Add row", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty && draft.props.isEmpty)
                if added > 0 { Text("\(added) added").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft) }
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: 520, alignment: .leading)
        .background(DS.Palette.elevated.opacity(0.6), in: .rect(cornerRadius: 12))
        .id(draft.id)                                    // fresh fields after each row
    }

    private func submit() {
        let row = NotesDatabase.newRow(in: db, ctx: ctx, preset: draft.props)
        row.title = draft.title.trimmingCharacters(in: .whitespaces)
        draft = Note(title: "")
        added += 1
        Haptics.success()
    }
}
