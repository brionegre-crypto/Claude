import SwiftUI
import SwiftData
import UserNotifications

// MARK: - Medication safety (Medisafe-style, done Keel's way)
//
// • Refill countdown: how many days your pills last, and a reminder five days before they run out.
// • Interaction check: reads the FDA drug labels (openFDA, free) for each of your medicines and flags any that name
//   another one you take. It points you to your pharmacist; it never tells you to stop or change anything.
// • Missed-dose alert: if a dose still isn't logged an hour or two after its time, Keel tells someone you chose,
//   in your family space's chat.

@MainActor
enum MedSafety {

    // MARK: Refills

    /// Days the pills you have left will last, from how many times a day you take it.
    static func daysLeft(_ m: Medication) -> Int? {
        guard let left = m.pillsLeft, m.isActive, !m.times.isEmpty else { return nil }
        return left / max(1, m.times.count)
    }

    static func runsOut(_ m: Medication) -> Date? {
        daysLeft(m).flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: Date())) }
    }

    static let refillLeadDays = 5

    /// One reminder per medicine, five days before it runs out (at 10 AM), refreshed whenever doses change.
    static func scheduleRefills(_ meds: [Medication]) {
        let center = UNUserNotificationCenter.current()
        Task { @MainActor in
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("medrefill.") }
            var keep = Set<String>()
            let cal = Calendar.current
            for m in meds where !m.isDeleted {
                guard let out = runsOut(m), let days = daysLeft(m) else { continue }
                let fireDay = cal.date(byAdding: .day, value: -refillLeadDays, to: out) ?? out
                guard var fire = cal.date(bySettingHour: 10, minute: 0, second: 0, of: fireDay) else { continue }
                if fire < Date() {
                    guard days <= refillLeadDays else { continue }
                    fire = Date().addingTimeInterval(3600)          // already inside the window: remind within the hour, once a day
                    if UserDefaults.standard.string(forKey: "medrefill.told.\(m.id)") == BodyMath.dayKey(Date()) {
                        keep.insert("medrefill.\(m.id)")            // today's is already set: logging a dose mustn't cancel it
                        continue
                    }
                    UserDefaults.standard.set(BodyMath.dayKey(Date()), forKey: "medrefill.told.\(m.id)")
                }
                let c = UNMutableNotificationContent()
                c.title = "Order a refill of \(m.name)"
                c.body = "About \(max(0, min(days, refillLeadDays))) days left (runs out around \(out.formatted(.dateTime.weekday(.wide).month().day()))). Pharmacies often need 2–3 days."
                c.sound = .default
                c.userInfo = ["deeplink": "com.keel.app://tool/meds"]
                let id = "medrefill.\(m.id)"
                keep.insert(id)
                try? await center.add(UNNotificationRequest(identifier: id, content: c,
                    trigger: UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)))
            }
            center.removePendingNotificationRequests(withIdentifiers: old.filter { !keep.contains($0) })
        }
    }

    // MARK: Interactions (FDA drug labels via openFDA)

    struct DrugLabel: Codable {
        var query: String
        var names: [String]          // generic and brand names, lowercased
        var classes: [String]        // pharmacologic classes, e.g. "monoamine oxidase inhibitor"
        var text: String             // the label's interactions, contraindications and boxed warning, lowercased
    }

    struct Finding: Codable, Identifiable, Hashable {
        var a: String, b: String
        var excerpt: String
        var serious: Bool           // named in a contraindication or boxed warning
        var id: String { a + "|" + b }
    }

    static let cacheKey = "medsafety.labels", findingsKey = "medsafety.findings", checkedKey = "medsafety.checked"

    static var findings: [Finding] {
        (UserDefaults.standard.data(forKey: findingsKey)).flatMap { try? JSONDecoder().decode([Finding].self, from: $0) } ?? []
    }
    static var lastChecked: Date? { let t = UserDefaults.standard.double(forKey: checkedKey); return t > 0 ? Date(timeIntervalSince1970: t) : nil }

    /// "Adderall XR 20 mg" → "adderall xr"; keeps the words, drops doses and forms.
    static func searchName(_ name: String) -> String {
        let drop: Set<String> = ["mg", "mcg", "ml", "tablet", "tablets", "tab", "capsule", "capsules", "cap", "er", "sr", "xl", "dr", "pill", "pills", "daily"]
        let words = name.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init).filter { $0.count > 1 && !drop.contains($0) }
        return words.prefix(2).joined(separator: " ")
    }

    private static func label(for name: String) async -> DrugLabel? {
        let q = searchName(name)
        guard !q.isEmpty else { return nil }
        var cache = (UserDefaults.standard.data(forKey: cacheKey)).flatMap { try? JSONDecoder().decode([String: DrugLabel].self, from: $0) } ?? [:]
        if let hit = cache[q] { return hit }
        // Try the full name, then the first word ("adderall xr" → "adderall").
        for term in Array(Set([q, String(q.split(separator: " ").first ?? "")])).sorted(by: { $0.count > $1.count }) where term.count >= 3 {
            let quoted = "\"\(term)\""
            let search = "openfda.brand_name:\(quoted)+openfda.generic_name:\(quoted)+openfda.substance_name:\(quoted)"
            guard let enc = search.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)?.replacingOccurrences(of: "%2B", with: "+"),
                  let url = URL(string: "https://api.fda.gov/drug/label.json?search=\(enc)&limit=1") else { continue }
            var req = URLRequest(url: url); req.timeoutInterval = 15
            guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let r = (obj["results"] as? [[String: Any]])?.first else { continue }
            let fda = r["openfda"] as? [String: Any] ?? [:]
            func list(_ k: String) -> [String] { (fda[k] as? [String] ?? []).map { $0.lowercased() } }
            func text(_ k: String) -> String { (r[k] as? [String] ?? []).joined(separator: " ").lowercased() }
            let classes = (list("pharm_class_epc") + list("pharm_class_moa")).map { $0.replacingOccurrences(of: #"\s*\[(epc|moa)\]"#, with: "", options: .regularExpression) }
            let l = DrugLabel(query: q, names: Array(Set(list("generic_name") + list("brand_name") + list("substance_name") + [term])),
                          classes: classes,
                          text: ["drug_interactions", "contraindications", "boxed_warning", "warnings_and_cautions"].map(text).joined(separator: " \n "))
            cache[q] = l
            UserDefaults.standard.set(try? JSONEncoder().encode(cache), forKey: cacheKey)
            return l
        }
        return nil
    }

    /// Words a label might use for a class: "monoamine oxidase inhibitors" also reads as "maoi" and "mao inhibitor".
    static func classTerms(_ cls: String) -> [String] {
        var out = [cls]
        let aliases: [String: [String]] = [
            "monoamine oxidase inhibitor": ["maoi", "mao inhibitor", "monoamine oxidase inhibitor"],
            "serotonin reuptake inhibitor": ["ssri", "serotonin reuptake inhibitor", "serotonergic"],
            "selective serotonin reuptake inhibitor": ["ssri", "serotonin reuptake inhibitor", "serotonergic"],
            "serotonin and norepinephrine reuptake inhibitor": ["snri", "serotonergic"],
            "central nervous system stimulant": ["cns stimulant", "sympathomimetic", "stimulant"],
            "opioid agonist": ["opioid"],
            "benzodiazepine": ["benzodiazepine"],
            "anticoagulant": ["anticoagulant", "warfarin"],
            "nonsteroidal anti-inflammatory drug": ["nsaid"],
            "proton pump inhibitor": ["proton pump inhibitor", "ppi"],
        ]
        for (k, v) in aliases where cls.contains(k) { out += v }
        return out
    }

    /// The sentence around the first mention, so you see exactly what the label says.
    static func excerpt(_ text: String, around term: String) -> String? {
        guard let r = text.range(of: term) else { return nil }
        let before = text[..<r.lowerBound].lastIndex(where: { $0 == "." || $0 == "\n" }).map { text.index(after: $0) } ?? text.startIndex
        let after = text[r.upperBound...].firstIndex(where: { $0 == "." || $0 == "\n" }) ?? text.endIndex
        let s = text[before..<after].trimmingCharacters(in: .whitespacesAndNewlines)
        return s.count > 280 ? String(s.prefix(277)) + "…" : s
    }

    static func pairs(_ la: DrugLabel, _ lb: DrugLabel) -> Finding? {
        let terms = (lb.names.filter { $0.count >= 4 } + lb.classes.flatMap(classTerms)).filter { $0.count >= 3 }
        for t in terms.sorted(by: { $0.count > $1.count }) {
            // Word boundary, so "maoi" doesn't match inside another word.
            guard let r = la.text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: t), options: .regularExpression) else { continue }
            let hit = String(la.text[r])
            let ex = excerpt(la.text, around: hit) ?? hit
            let serious = ex.contains("contraindicated") || ex.contains("do not use") || ex.contains("should not be")
            return Finding(a: la.query, b: lb.query, excerpt: ex, serious: serious)
        }
        return nil
    }

    /// Checks every pair of your medicines (scheduled and as-needed). Needs the internet; labels are kept for next time.
    static func check(names: [String]) async -> [Finding] {
        let unique = Array(Set(names.map(searchName).filter { !$0.isEmpty }))
        var labels: [DrugLabel] = []
        for n in unique { if let l = await label(for: n) { labels.append(l) } }
        var out: [Finding] = []
        for i in labels.indices { for j in labels.indices where i < j {
            if let f = pairs(labels[i], labels[j]) ?? pairs(labels[j], labels[i]) { out.append(f) }
        } }
        UserDefaults.standard.set(try? JSONEncoder().encode(out), forKey: findingsKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: checkedKey)
        return out
    }

    static func allNames(ctx: ModelContext) -> [String] {
        ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive).map(\.name) + PRN.meds.map(\.name)
    }

    // MARK: Missed-dose alert (family space)

    static let alertBoardKey = "medsafety.alert.board", alertNameKey = "medsafety.alert.name", alertAfterKey = "medsafety.alert.after"
    static var alertBoard: TeamBoardRef? {
        let id = UserDefaults.standard.string(forKey: alertBoardKey) ?? ""
        return id.isEmpty ? nil : TeamAPI.boards.first { $0.id == id }
    }
    static var alertAfter: Int { let v = UserDefaults.standard.integer(forKey: alertAfterKey); return v > 0 ? v : 90 }

    /// Doses whose time + the grace period has passed today and still aren't logged. Called on open and in the background.
    static func checkMissed(ctx: ModelContext) async {
        guard let board = alertBoard else { return }
        let meds = ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter { $0.isActive && $0.remind }
        let doses = RecentData.doses(ctx)
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date())
        let nowMin = cal.component(.hour, from: Date()) * 60 + cal.component(.minute, from: Date())
        let who = (UserDefaults.standard.string(forKey: alertNameKey) ?? "").trimmingCharacters(in: .whitespaces)
        for m in meds {
            for slot in m.times where slot + alertAfter <= nowMin && nowMin - slot < 6 * 60 {
                guard MedEngine.taken(m, slot: slot, on: day, doses: doses) == nil else { continue }
                let key = "medsafety.sent.\(m.id).\(slot).\(BodyMath.dayKey(day))"
                guard !UserDefaults.standard.bool(forKey: key) else { continue }
                let mention = who.isEmpty ? "" : "@\(who) "
                let text = "\(mention)Heads-up from Keel: the \(MedEngine.timeLabel(slot)) \(m.name) isn't logged yet. Might be worth a quick check-in."
                var op: [String: Any] = ["op": "chat", "text": text]
                if !who.isEmpty { op["mentions"] = [who] }
                if (try? await TeamAPI.change(board, op)) != nil { UserDefaults.standard.set(true, forKey: key) }
            }
        }
    }
}

// MARK: - Views

/// Meds → Safety: refills, interactions and who to tell about a missed dose.
struct MedSafetySection: View {
    let meds: [Medication]
    @Environment(\.modelContext) private var ctx
    @State private var findings = MedSafety.findings
    @State private var checking = false
    @State private var checkedOnce = MedSafety.lastChecked != nil

    var body: some View {
        let counted = meds.filter { MedSafety.daysLeft($0) != nil }
        if !counted.isEmpty {
            Section {
                ForEach(counted) { m in
                    let days = MedSafety.daysLeft(m) ?? 0
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.name).foregroundStyle(DS.Palette.ink)
                            Text(days == 0 ? "Out today" : "Runs out \(MedSafety.runsOut(m)?.formatted(.dateTime.weekday(.wide).month().day()) ?? "")")
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Text("\(days) day\(days == 1 ? "" : "s")").font(DS.Font.headline).monospacedDigit()
                            .foregroundStyle(days <= MedSafety.refillLeadDays ? .orange : DS.Palette.calm)
                    }
                }
            } header: { Text("Refills") } footer: { Text("Keel reminds you \(MedSafety.refillLeadDays) days before each one runs out. Update the count in each medicine after a refill.") }
        }
        Section {
            if checking {
                HStack { ProgressView(); Text("Reading the FDA labels…").font(DS.Font.caption) }
            } else if checkedOnce && findings.isEmpty {
                Label("No interactions between your medicines are named in their FDA labels.", systemImage: "checkmark.shield.fill").foregroundStyle(DS.Palette.calm)
            }
            ForEach(findings) { f in
                VStack(alignment: .leading, spacing: 4) {
                    Label("\(f.a.capitalized) + \(f.b.capitalized)", systemImage: f.serious ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(DS.Font.headline).foregroundStyle(f.serious ? .red : .orange)
                    Text("The label says: “\(f.excerpt)”").font(DS.Font.caption).foregroundStyle(DS.Palette.ink)
                    Text("Ask your pharmacist or doctor before changing anything.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                }
            }
            Button(checkedOnce ? "Check again" : "Check my medicines together", systemImage: "cross.vial") {
                Task {
                    checking = true
                    findings = await MedSafety.check(names: MedSafety.allNames(ctx: ctx))
                    checking = false; checkedOnce = true
                }
            }
            .disabled(checking || MedSafety.allNames(ctx: ctx).count < 2)
            NavigationLink { LazyView(MissedDoseAlertView()) } label: {
                LabeledContent { Text(MedSafety.alertBoard == nil ? "Off" : (UserDefaults.standard.string(forKey: MedSafety.alertNameKey).flatMap { $0.isEmpty ? nil : $0 } ?? "On")) } label: {
                    SwiftUI.Label("Tell someone if I miss a dose", systemImage: "person.2.badge.gearshape")
                }
            }
        } header: { Text("Safety") } footer: {
            Text("The check reads the official FDA drug labels (openFDA) for your scheduled and as-needed medicines and shows where one label names another. It isn't medical advice and can miss things; your pharmacist can check everything you take, including supplements.")
        }
    }
}

struct MissedDoseAlertView: View {
    @AppStorage(MedSafety.alertBoardKey) private var boardId = ""
    @AppStorage(MedSafety.alertNameKey) private var name = ""
    @AppStorage(MedSafety.alertAfterKey) private var after = 90

    var body: some View {
        let boards = TeamAPI.boards
        Form {
            if boards.isEmpty {
                Section {
                    Text("This uses your family space: a private board you share with the people you trust. Start one, invite them, then come back here.")
                    NavigationLink { LazyView(TeamBoardsView()) } label: { SwiftUI.Label("Set up a family space", systemImage: "house.fill") }
                }
            } else {
                Section {
                    Picker("Post in", selection: $boardId) {
                        Text("Off").tag("")
                        ForEach(boards) { Text($0.name).tag($0.id) }
                    }
                    if !boardId.isEmpty {
                        TextField("Who to tell (their name on the board)", text: $name).textInputAutocapitalization(.words)
                        Picker("If not logged after", selection: $after) {
                            Text("1 hour").tag(60); Text("1½ hours").tag(90); Text("2 hours").tag(120); Text("3 hours").tag(180)
                        }
                    }
                } footer: {
                    Text("When a dose still isn't logged after this long, Keel posts a short note in that board's chat (and mentions them, so they get an alert). Only the medicine's name and time are shared, never your other health data.")
                }
            }
        }
        .navigationTitle("Missed-dose alert")
    }
}
