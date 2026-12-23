import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - Budget: a limit for each kind of spending, what's left, and what's safe to spend today
//
// No bank login. Add spending as it happens, or open the statement file your bank lets you download: Keel sorts it into
// categories and learns from your corrections. Everything stays on your devices.

struct BudgetCategory: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var icon: String
    var limit: Double

    static let key = "budget.categories"
    static let starters: [BudgetCategory] = [
        .init(id: "groceries", name: "Groceries", icon: "cart.fill", limit: 400),
        .init(id: "eating", name: "Eating out", icon: "fork.knife", limit: 150),
        .init(id: "transport", name: "Getting around", icon: "car.fill", limit: 150),
        .init(id: "home", name: "Home", icon: "house.fill", limit: 100),
        .init(id: "health", name: "Health", icon: "cross.case.fill", limit: 60),
        .init(id: "fun", name: "Fun", icon: "ticket.fill", limit: 100),
        .init(id: "shopping", name: "Shopping", icon: "bag.fill", limit: 100),
        .init(id: "other", name: "Everything else", icon: "ellipsis.circle.fill", limit: 100),
    ]
    static var all: [BudgetCategory] {
        get { let mine: [BudgetCategory] = LocalLog.load(key); return mine.isEmpty ? starters : mine }
        set { LocalLog.save(newValue, key) }
    }
}

struct Spend: Codable, Hashable, Identifiable {
    var id = UUID()
    var at: Date
    var amount: Double
    var what: String
    var category: String
}

enum Budget {
    // One saved list per month, so the settings that sync stay small. Older than 13 months is dropped.
    static func key(_ month: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: month)
        return String(format: "budget.m.%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
    static func spends(_ month: Date) -> [Spend] { LocalLog.load(key(month)) }
    static func save(_ s: [Spend], _ month: Date) { LocalLog.save(s, key(month)) }

    static func add(_ new: [Spend], now: Date = Date()) {
        for (k, list) in Dictionary(grouping: new, by: { key($0.at) }) {
            let old: [Spend] = LocalLog.load(k)
            LocalLog.save(old + list, k)
        }
        if let cut = Calendar.current.date(byAdding: .month, value: -13, to: now) {
            let oldest = key(cut)
            for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("budget.m.") && k < oldest { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    /// What's left after limits, spread over the days that remain (today included). Never below zero.
    static func safeToday(limits: Double, spent: Double, now: Date = Date()) -> Double {
        let cal = Calendar.current
        let days = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        let left = max(1, days - cal.component(.day, from: now) + 1)
        return max(0, (limits - spent) / Double(left))
    }

    // MARK: Sorting

    static let learnedKey = "budget.learned"        // "shop name" → category id
    static let hints: [(String, [String])] = [
        ("groceries", ["grocer", "supermarket", "market", "aldi", "lidl", "tesco", "kroger", "safeway", "trader joe", "whole foods", "costco", "publix", "wegmans"]),
        ("eating", ["restaurant", "cafe", "coffee", "pizza", "burger", "grill", "bakery", "doordash", "uber eats", "ubereats", "grubhub", "starbucks", "mcdonald", "chipotle", "taco"]),
        ("transport", ["uber", "lyft", "gas", "fuel", "shell", "exxon", "chevron", "parking", "transit", "metro", "rail", "toll"]),
        ("health", ["pharmacy", "cvs", "walgreens", "dental", "doctor", "clinic", "gym", "fitness"]),
        ("home", ["home depot", "lowe's", "ikea", "electric", "water", "internet", "rent", "hardware"]),
        ("fun", ["cinema", "theatre", "theater", "netflix", "spotify", "steam", "ticket", "hulu", "disney"]),
        ("shopping", ["amazon", "target", "walmart", "ebay", "etsy", "best buy", "clothing"]),
    ]

    /// The shop without store numbers and codes: "STARBUCKS #1234 SEATTLE" → "starbucks seattle".
    static func shop(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"[#*]?\d+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0 == " " }).prefix(3).joined(separator: " ")
    }

    static func category(for what: String, in cats: [BudgetCategory], learned: [String: String]) -> String {
        let ids = Set(cats.map(\.id)), text = " " + what.lowercased()
        if let l = learned[shop(what)], ids.contains(l) { return l }
        for (id, words) in hints where ids.contains(id) {
            // From the start of a word, so "gas" doesn't match "Vegas".
            if words.contains(where: { text.contains(" " + $0) }) { return id }
        }
        return ids.contains("other") ? "other" : cats.first?.id ?? "other"
    }

    static func learn(_ what: String, _ category: String) {
        var l = UserDefaults.standard.dictionary(forKey: learnedKey) as? [String: String] ?? [:]
        let k = shop(what)
        guard !k.isEmpty else { return }
        if l.count > 400 { l.removeAll() }
        l[k] = category
        UserDefaults.standard.set(l, forKey: learnedKey)
    }

    // MARK: Bank files

    static func number(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces)
        let negative = t.hasPrefix("(") || t.hasPrefix("-") || t.hasSuffix("-")
        t = t.filter { $0.isNumber || $0 == "." || $0 == "," }
        // "1.234,56" or "12,50": the last separator with two digits after it is the decimal point.
        if let i = t.lastIndex(where: { $0 == "," || $0 == "." }) {
            let after = String(t[t.index(after: i)...])
            let whole = String(t[..<i].filter(\.isNumber))
            t = after.count == 3 && t[i] == "," ? whole + after : whole + "." + after
        }
        return Double(t).map { negative ? -$0 : $0 }
    }

    /// Money out from a bank's CSV. Handles separate debit columns, and one amount column either way round.
    static func statement(_ rows: [[String]], categories: [BudgetCategory], learned: [String: String], monthFirst: Bool = true) -> [Spend] {
        func norm(_ r: [String]) -> [String] { r.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) } }
        guard let h = rows.prefix(15).firstIndex(where: { r in let n = norm(r); return n.contains { $0.contains("date") } && n.contains { $0.contains("amount") || $0.contains("debit") || $0.contains("money out") } }) else { return [] }
        let head = norm(rows[h]), body = rows[(h + 1)...]
        func col(_ names: [String]) -> Int? {
            for n in names { if let i = head.firstIndex(of: n) { return i } }
            for n in names { if let i = head.firstIndex(where: { $0.contains(n) }) { return i } }
            return nil
        }
        guard let date = col(["transaction date", "date", "posted date"]) else { return [] }
        let what = col(["description", "merchant", "payee", "name", "details", "memo", "reference"])
        var debit = col(["debit", "money out", "paid out", "withdrawal"])
        let amount = col(["amount"])
        func cell(_ r: [String], _ i: Int?) -> String { guard let i, i < r.count else { return "" }; return r[i].trimmingCharacters(in: .whitespacesAndNewlines) }
        // A "Credit/Debit" column that only holds words is not an amount.
        if amount != nil, !body.contains(where: { number(cell($0, debit)) != nil }) { debit = nil }
        let raw = body.map { number(cell($0, amount)) ?? 0 }
        let spendsAreNegative = raw.contains { $0 < 0 } && raw.filter({ $0 < 0 }).count >= raw.filter({ $0 > 0 }).count
        return body.compactMap { r -> Spend? in
            guard let d = day(cell(r, date), monthFirst: monthFirst) else { return nil }
            var out: Double
            if let debit { out = abs(number(cell(r, debit)) ?? 0) } else {
                let v = number(cell(r, amount)) ?? 0
                out = spendsAreNegative ? -v : v
            }
            guard out > 0 else { return nil }
            out = (out * 100).rounded() / 100
            let name = cell(r, what)
            return Spend(at: d, amount: out, what: name.isEmpty ? "Card payment" : name, category: category(for: name, in: categories, learned: learned))
        }
    }

    static func day(_ s: String, monthFirst: Bool) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.isLenient = false
        let slashes = monthFirst ? ["MM/dd/yyyy", "MM/dd/yy", "dd/MM/yyyy", "dd/MM/yy"] : ["dd/MM/yyyy", "dd/MM/yy", "MM/dd/yyyy", "MM/dd/yy"]
        let short = String(s.prefix(10)).trimmingCharacters(in: .whitespaces)
        let parts = short.split(separator: "/"), american = parts.count == 3 && parts[0].count <= 2
        let longYear = (parts.last?.count ?? 0) >= 4
        let usable = slashes.filter { $0.hasSuffix("yyyy") == longYear }
        for fmt in (american ? usable : ["yyyy-MM-dd", "yyyy/MM/dd", "dd-MM-yyyy", "dd.MM.yyyy", "dd MMM yyyy", "MMM d, yyyy"]) {
            f.dateFormat = fmt
            if let d = f.date(from: fmt.contains("MMM") ? s : short) { return d }
        }
        return nil
    }

    /// Only what isn't there yet. Two identical coffees on one day are both kept, however often you open the file.
    static func fresh(_ new: [Spend], existing: [Spend]) -> [Spend] {
        func k(_ s: Spend) -> String { "\(Kit.dayKey(s.at))|\(s.amount)|\(shop(s.what))" }
        var have = Dictionary(existing.map { (k($0), 1) }, uniquingKeysWith: +)
        return new.filter { s in
            if let n = have[k(s)], n > 0 { have[k(s)] = n - 1; return false }
            return true
        }
    }
}

struct BudgetView: View {
    @Query(filter: #Predicate<Subscription> { !$0.isHidden }) private var subs: [Subscription]
    @State private var month = Date()
    @State private var cats: [BudgetCategory] = []
    @State private var spends: [Spend] = []
    @State private var amount = ""
    @State private var what = ""
    @State private var category = "groceries"
    @State private var picking = false
    @State private var editing = false
    @State private var message: String?

    private var thisMonth: Bool { Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month) }

    var body: some View {
        let limits = cats.reduce(0) { $0 + $1.limit }, spent = spends.reduce(0) { $0 + $1.amount }
        List {
            Section {
                HStack {
                    Button("Earlier month", systemImage: "chevron.left") { move(-1) }
                    Spacer()
                    Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
                    Spacer()
                    Button("Later month", systemImage: "chevron.right") { move(1) }.disabled(thisMonth)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                VStack(alignment: .leading, spacing: 4) {
                    if thisMonth {
                        Text(Kit.money(Budget.safeToday(limits: limits, spent: spent))).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                        Text("safe to spend today").foregroundStyle(DS.Palette.inkSoft)
                    }
                    Text(spent > limits ? "\(Kit.money(spent - limits)) over your \(Kit.money(limits)) budget" : "\(Kit.money(limits - spent)) left of \(Kit.money(limits))")
                        .font(DS.Font.caption).foregroundStyle(spent > limits ? .orange : DS.Palette.inkSoft)
                }
            }
            if thisMonth { addSection }
            Section("Categories") { ForEach(cats) { c in row(c) } }
            if fixed > 0 {
                Section { LabeledContent("Subscriptions", value: "\(Kit.money(fixed)) a month") } footer: { Text("Found in your email. Shown for reference, not taken from the limits above.") }
            }
            Section("Spending") {
                if spends.isEmpty { Text("Nothing yet.").foregroundStyle(DS.Palette.inkSoft) }
                ForEach(sorted) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.what).lineLimit(1)
                            Text(s.at.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Menu(cats.first(where: { $0.id == s.category })?.name ?? "Sort") {
                            ForEach(cats) { c in Button(c.name, systemImage: c.icon) { recategorize(s, c.id) } }
                        }
                        .font(.caption)
                        Text(Kit.money(s.amount)).monospacedDigit()
                    }
                }
                .onDelete { idx in
                    let ids = Set(idx.map { sorted[$0].id })
                    spends.removeAll { ids.contains($0.id) }; Budget.save(spends, month)
                }
            }
        }
        .navigationTitle("Budget")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Change limits", systemImage: "slider.horizontal.3") { editing = true }
                    Button("Open a bank statement (CSV)", systemImage: "tablecells") { picking = true }
                }
            }
        }
        .onAppear { cats = BudgetCategory.all; load() }
        .sheet(isPresented: $editing, onDismiss: { cats = BudgetCategory.all }) { BudgetLimitsView() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { res in
            if case .success(let url) = res { open(url) }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
    }

    private var addSection: some View {
        Section("Add spending") {
            HStack {
                TextField("Amount", text: $amount).keyboardType(.decimalPad).frame(maxWidth: 110)
                TextField("What for", text: $what)
            }
            Picker("Category", selection: $category) { ForEach(cats) { Label($0.name, systemImage: $0.icon).tag($0.id) } }
            Button("Add") {
                guard let a = Budget.number(amount), a > 0 else { return }
                let name = cats.first(where: { $0.id == category })?.name ?? "Spending"
                Budget.add([Spend(at: Date(), amount: a, what: what.isEmpty ? name : what, category: category)])
                if !what.isEmpty { Budget.learn(what, category) }
                amount = ""; what = ""; load(); Haptics.success()
            }
            .disabled((Budget.number(amount) ?? 0) <= 0)
        }
    }

    private var sorted: [Spend] { spends.sorted { $0.at > $1.at } }
    private var fixed: Double { subs.filter { $0.kind == "subscription" }.reduce(0) { $0 + $1.monthlyCost } }

    private func row(_ c: BudgetCategory) -> some View {
        let used = spends.filter { $0.category == c.id }.reduce(0) { $0 + $1.amount }
        let over = used > c.limit
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(c.name, systemImage: c.icon)
                Spacer()
                Text(over ? "\(Kit.money(used - c.limit)) over" : "\(Kit.money(c.limit - used)) left").font(.caption).monospacedDigit()
                    .foregroundStyle(over ? .orange : DS.Palette.inkSoft)
            }
            ProgressView(value: min(used, max(c.limit, 0.01)), total: max(c.limit, 0.01)).tint(over ? .orange : .green)
        }
    }

    private func load() { spends = Budget.spends(month) }
    private func move(_ n: Int) { month = Calendar.current.date(byAdding: .month, value: n, to: month) ?? month; load() }

    private func recategorize(_ s: Spend, _ id: String) {
        guard let i = spends.firstIndex(where: { $0.id == s.id }) else { return }
        spends[i].category = id
        Budget.learn(s.what, id)
        Budget.save(spends, month)
    }

    private func open(_ url: URL) {
        guard let text = Importer.read(url) else { message = "Keel couldn't read that file."; return }
        let learned = UserDefaults.standard.dictionary(forKey: Budget.learnedKey) as? [String: String] ?? [:]
        let monthFirst = Locale.current.region?.identifier == "US"
        let found = Budget.statement(Importer.parseCSV(text), categories: cats, learned: learned, monthFirst: monthFirst)
        guard !found.isEmpty else { message = "No spending found. Keel needs a CSV with a date, a description and an amount."; return }
        let have = Set(found.map { Budget.key($0.at) }).flatMap { k -> [Spend] in LocalLog.load(k) }
        let new = Budget.fresh(found, existing: have)
        Budget.add(new)
        load()
        message = new.isEmpty ? "You've already added everything in that file." : "Added \(new.count) payment\(new.count == 1 ? "" : "s"). Tap a category to correct it, and Keel remembers."
        Haptics.success()
    }
}

private struct BudgetLimitsView: View {
    @State private var cats: [BudgetCategory] = []
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($cats) { $c in
                        HStack {
                            Image(systemName: c.icon).frame(width: 26)
                            TextField("Name", text: $c.name)
                            TextField("Limit", value: $c.limit, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
                        }
                    }
                    .onDelete { cats.remove(atOffsets: $0) }
                    Button("Add a category", systemImage: "plus") { cats.append(BudgetCategory(name: "New", icon: "tag.fill", limit: 50)) }
                } header: { Text("Each month") }
            }
            .navigationTitle("Limits").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { BudgetCategory.all = cats; dismiss() }.disabled(cats.isEmpty) }
            }
        }
        .onAppear { cats = BudgetCategory.all }
    }
}
