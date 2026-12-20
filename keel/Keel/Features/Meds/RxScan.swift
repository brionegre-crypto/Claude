import SwiftUI
import PhotosUI
import Vision

// MARK: - What a prescription label says

/// Everything Keel could read off a prescription label, matched to the drug database.
struct RxLabel {
    var name = ""                 // as read: "Lisinopril"
    var strength = ""             // "10 mg tablet"
    var directions = ""           // "Take 1 tablet by mouth twice daily"
    var quantity: Int?
    var refills: Int?
    var rxNumber = ""
    var pharmacy = ""
    var prescriber = ""
    var filled: Date?
    var slots: [Int] = []         // reminder times, minutes after midnight
    var asNeeded = false
    var matched: MedSuggestion?   // the drug database's entry
    var rxcui = ""
    var lines: [String] = []

    /// The name to save: the database's spelling when it matched, otherwise what was read.
    var bestName: String { matched?.plainName ?? name }
    var isEmpty: Bool { name.isEmpty && matched == nil && directions.isEmpty }
}

// MARK: - Reading the label

enum RxLabelReader {
    /// The label's text, top to bottom, from a photo (on this device; nothing is uploaded).
    static func lines(in image: UIImage) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.minimumTextHeight = 0.012
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([req])
            let obs = (req.results ?? []).sorted { a, b in
                // Top to bottom, then left to right on the same line.
                abs(a.boundingBox.midY - b.boundingBox.midY) > 0.012 ? a.boundingBox.midY > b.boundingBox.midY : a.boundingBox.minX < b.boundingBox.minX
            }
            return obs.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }.value
    }

    private static let verbs = ["TAKE", "USE", "APPLY", "INHALE", "INSERT", "PLACE", "DISSOLVE", "INJECT", "CHEW", "GIVE", "INSTILL", "SPRAY", "RUB", "SWALLOW", "MIX"]
    private static let fieldWords = ["QTY", "QUANTITY", "REFILL", "RX", "DR.", "DR ", "DATE", "MFG", "MFR", "DISCARD", "PHARMACY", "PHARMACIST", "NDC", "USE BY", "EXP", "PH:", "PHONE", "TEL"]
    private static let chains = ["CVS", "WALGREENS", "RITE AID", "WALMART", "COSTCO", "KROGER", "PUBLIX", "TARGET", "SAFEWAY", "ALBERTSONS",
                                 "EXPRESS SCRIPTS", "OPTUM", "AMAZON PHARMACY", "PILLPACK", "CAREMARK", "HEB", "H-E-B", "MEIJER", "HY-VEE",
                                 "WEGMENS", "GIANT EAGLE", "SAM'S CLUB", "BOOTS", "LLOYDS", "SUPERDRUG", "SHOPPERS DRUG MART", "REXALL",
                                 "LONDON DRUGS", "JEAN COUTU", "PHARMAPRIX", "CHEMIST WAREHOUSE", "PRICELINE", "TERRY WHITE"]

    /// Pulls the fields out of the label's lines. Labels differ by pharmacy, so each field has a few ways to be found.
    static func parse(_ lines: [String]) -> RxLabel {
        var out = RxLabel()
        out.lines = lines
        let up = lines.map { $0.uppercased() }
        let all = up.joined(separator: "\n")

        out.rxNumber = first(#"\bRX\s*(?:NO\.?|NUMBER|#)?\s*[:#.]?\s*([0-9][0-9\-]{4,})"#, all) ?? ""
        out.quantity = first(#"\b(?:QTY|QUANTITY|QTY DISPENSED|DISP(?:ENSED)?)\s*[:.]?\s*(\d{1,4})"#, all).flatMap { Int($0) }
        if let r = first(#"\b(?:REFILLS?|RFL|REF)\s*(?:LEFT|REMAINING|AUTHORIZED)?\s*[:.]?\s*(\d{1,2}|NO|NONE|ZERO)\b"#, all)
            ?? first(#"\b(\d{1,2}|NO)\s+REFILLS?\b"#, all) {
            out.refills = Int(r) ?? 0
        }
        if let d = first(#"\b(?:DATE FILLED|FILLED|FILL DATE|DATE|DT)\s*[:.]?\s*(\d{1,2}[/\-.]\d{1,2}[/\-.]\d{2,4})"#, all) {
            out.filled = date(d)
        }
        // Prescriber: a labelled field, or a line that starts with "Dr" (not a street ending in "Dr").
        if let p = first(#"\b(?:PRESCRIBER|PRESCRIBED BY|PRESCRIBING DR\.?)\s*[:.]?\s*(?:DR\.?\s+)?([A-Z][A-Z .,'\-]{2,40})"#, all)
            ?? first(#"(?m)^\s*DR\.?\s+([A-Z][A-Z .,'\-]{2,40})$"#, all) {
            out.prescriber = tidyName(p)
        }
        if let chain = chains.first(where: { c in up.contains { $0.contains(c) } }) {
            out.pharmacy = chain.capitalized.replacingOccurrences(of: "Cvs", with: "CVS").replacingOccurrences(of: "Heb", with: "HEB")
        } else if let line = lines.first(where: { $0.uppercased().contains("PHARMACY") }) {
            out.pharmacy = line.trimmingCharacters(in: .whitespaces)
        }

        // Directions: from the line that starts with "Take", "Apply", … until the next labelled field.
        var used = Set<Int>()
        if let start = up.firstIndex(where: { l in verbs.contains { l.hasPrefix($0 + " ") } }) {
            var parts: [String] = []
            for i in start..<min(up.count, start + 4) {
                let l = up[i]
                if i > start && (fieldWords.contains { l.hasPrefix($0) || l.contains(" " + $0) } || l.range(of: #"\d+\s*(MG|MCG)\b"#, options: .regularExpression) != nil) { break }
                parts.append(lines[i]); used.insert(i)
            }
            out.directions = sentence(parts.joined(separator: " "))
        }

        // Name and strength: the line with "10 MG" (and usually "TAB"), the words before it are the drug.
        let strengthPattern = #"(\d+(?:\.\d+)?)\s*(MG/ML|MG/5ML|MCG/ML|MG|MCG|G|ML|%|UNITS?|IU|MEQ)\b"#
        for (i, l) in up.enumerated() where !used.contains(i) {
            guard let r = l.range(of: strengthPattern, options: .regularExpression) else { continue }
            if l.hasPrefix("QTY") || l.contains("REFILL") { continue }
            let before = String(l[..<r.lowerBound])
                .replacingOccurrences(of: #"\b(GENERIC|SUB(STITUTED)? FOR|FOR|RX|ONLY)\b"#, with: " ", options: .regularExpression)
                .filter { $0.isLetter || $0 == " " || $0 == "-" || $0 == "/" }
                .trimmingCharacters(in: .whitespaces)
            var name = before
            if name.count < 3, i > 0 { name = up[i - 1].filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces) }
            let after = String(l[r.upperBound...])
            out.strength = strengthText(String(l[r]), form: after)
            if name.count >= 3 { out.name = tidyDrug(name); break }
        }
        // No strength line: any word on the label that's a known medicine.
        if out.name.isEmpty {
            let known = MedDatabase.knownWords
            outer: for (i, l) in up.enumerated() where !used.contains(i) {
                for w in l.split(whereSeparator: { !$0.isLetter }) where w.count >= 4 && known.contains(w.lowercased()) {
                    out.name = tidyDrug(String(w)); break outer
                }
            }
        }

        let d = out.directions.uppercased()
        out.asNeeded = d.contains("AS NEEDED") || d.contains(" PRN") || d.contains("IF NEEDED") || d.contains("WHEN NEEDED")
        out.slots = slots(for: d)
        return out
    }

    /// Reminder times from the directions: "twice daily" → 8 am and 8 pm, "at bedtime" → 9 pm.
    static func slots(for d: String) -> [Int] {
        var n = 0
        if let h = first(#"EVERY\s+(\d{1,2})\s+HOURS?"#, d).flatMap({ Int($0) }), h > 0 { n = min(6, max(1, 24 / h)) }
        else if d.range(of: #"\b(FOUR TIMES|4 TIMES|QID)\b"#, options: .regularExpression) != nil { n = 4 }
        else if d.range(of: #"\b(THREE TIMES|3 TIMES|TID)\b"#, options: .regularExpression) != nil { n = 3 }
        else if d.range(of: #"\b(TWICE|2 TIMES|BID)\b"#, options: .regularExpression) != nil { n = 2 }
        else if d.range(of: #"\b(ONCE|DAILY|EVERY DAY|EACH DAY|A DAY|QD|EVERY MORNING|IN THE MORNING|AT BEDTIME|EVERY NIGHT|NIGHTLY|EVERY EVENING|IN THE EVENING|WEEKLY|EVERY WEEK)\b"#, options: .regularExpression) != nil { n = 1 }
        switch n {
        case 1:
            if d.contains("BEDTIME") || d.contains("NIGHT") { return [21 * 60] }
            if d.contains("EVENING") || d.contains("SUPPER") || d.contains("DINNER") { return [18 * 60] }
            return [8 * 60]
        case 2: return [8 * 60, 20 * 60]
        case 3: return [8 * 60, 14 * 60, 20 * 60]
        case 4: return [8 * 60, 12 * 60, 16 * 60, 20 * 60]
        case 5...: return (0..<n).map { 7 * 60 + $0 * (15 * 60 / (n - 1)) }
        default: return []
        }
    }

    // MARK: Helpers

    static func first(_ pattern: String, _ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r]).trimmingCharacters(in: .whitespaces)
    }

    private static func date(_ s: String) -> Date? {
        let parts = s.split(whereSeparator: { "/-.".contains($0) }).compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var y = parts[2]; if y < 100 { y += 2000 }
        // US labels are month first; a first number over 12 means day first.
        let (m, d) = parts[0] > 12 ? (parts[1], parts[0]) : (parts[0], parts[1])
        return Calendar.current.date(from: DateComponents(year: y, month: m, day: d))
    }

    private static func strengthText(_ s: String, form: String) -> String {
        let amount = s.lowercased().replacingOccurrences(of: #"(\d)(mg|mcg|g|ml|iu|meq|unit)"#, with: "$1 $2", options: .regularExpression)
        let f = form.uppercased()
        let forms: [(String, String)] = [("TAB", "tablet"), ("CAP", "capsule"), ("SOLN", "solution"), ("SOL", "solution"), ("SUSP", "suspension"),
                                         ("CREAM", "cream"), ("OINT", "ointment"), ("INH", "inhaler"), ("PATCH", "patch"), ("INJ", "injection"), ("DROP", "drops")]
        var out = amount
        if f.contains(" ER") || f.hasPrefix("ER") { out += " ER" } else if f.contains("XR") { out += " XR" } else if f.contains(" SR") { out += " SR" }
        if let hit = forms.first(where: { f.contains($0.0) }) { out += " " + hit.1 }
        return out
    }

    private static func tidyDrug(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    private static func tidyName(_ s: String) -> String {
        let credentials: Set<String> = ["MD", "DO", "NP", "PA", "PA-C", "DDS", "DMD", "FNP", "APRN", "RN", "PHD"]
        let words = s.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty && !credentials.contains($0.uppercased()) }
        return words.prefix(4).map { $0.capitalized }.joined(separator: " ")
    }

    private static func sentence(_ s: String) -> String {
        let t = s.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// Reads, parses and matches in one go.
    @MainActor
    static func read(_ images: [UIImage]) async -> RxLabel {
        var lines: [String] = []
        for img in images { lines += await self.lines(in: img) }
        var label = parse(lines)
        label.matched = await MedDatabase.match(label.name)
        if label.matched == nil {
            // The name may have been misread: try the longer words on the label against the database.
            let words = Set(lines.flatMap { $0.split(whereSeparator: { !$0.isLetter }) }.map(String.init).filter { $0.count >= 6 })
            for w in words.prefix(12) {
                if let near = MedDatabase.closestLocal(w) { label.matched = await MedDatabase.match(near); break }
            }
        }
        if let m = label.matched {
            if label.name.isEmpty { label.name = m.plainName }
            // The RxNorm id of the strength on the label.
            let num = label.strength.split(separator: " ").first.map(String.init) ?? ""
            if !num.isEmpty, let i = m.strengths.firstIndex(where: { $0.hasPrefix(num + " ") }), i < m.rxcuis.count {
                label.rxcui = m.rxcuis[i]
            } else if m.rxcuis.count == 1 {
                label.rxcui = m.rxcuis[0]
            }
        }
        return label
    }
}

private extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - The scan screen

/// Photograph a prescription label (one side or several, for a round bottle), read it on this device,
/// match it to the drug database, then hand it to the medication editor to check and save.
struct RxScanView: View {
    var onUse: (RxLabel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var images: [UIImage] = []
    @State private var label: RxLabel?
    @State private var reading = false
    @State private var showCamera = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                if images.isEmpty {
                    VStack(spacing: 10) {
                        if CameraCapture.available {
                            Button { showCamera = true } label: {
                                Label("Photograph the label", systemImage: "camera.fill").font(.headline)
                                    .frame(maxWidth: .infinity).frame(height: 92)
                                    .background(DS.Palette.accent.opacity(0.12), in: .rect(cornerRadius: 20, style: .continuous))
                            }
                            .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
                        }
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label("Choose from Photos", systemImage: "photo.on.rectangle").font(.headline)
                                .frame(maxWidth: .infinity).frame(height: CameraCapture.available ? 92 : 180)
                                .background(DS.Palette.accent.opacity(0.07), in: .rect(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
                    }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(images.indices, id: \.self) { i in
                                Image(uiImage: images[i]).resizable().scaledToFill().frame(width: 120, height: 150)
                                    .clipShape(.rect(cornerRadius: 14))
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    HStack {
                        if CameraCapture.available { Button("Add another side", systemImage: "camera") { showCamera = true } }
                        Spacer()
                        PhotosPicker(selection: $pickerItem, matching: .images) { Label("From Photos", systemImage: "photo") }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .listRowBackground(Color.clear)
                }
            } footer: {
                if images.isEmpty {
                    Text("Hold the bottle so the drug name and directions fill the frame. For a round bottle, add a photo of each side. The label is read on this iPhone; only the drug name is looked up in the US National Library of Medicine's database.")
                }
            }

            if reading {
                Section { HStack(spacing: 10) { ProgressView(); Text("Reading the label…").foregroundStyle(DS.Palette.inkSoft) } }
            } else if let label {
                Section("Found") {
                    if label.isEmpty {
                        Text("Keel couldn't read a medication on this label. Try a sharper, closer photo with the drug name in view, or add another side.")
                            .foregroundStyle(DS.Palette.inkSoft)
                    } else {
                        field("Medication", label.bestName.isEmpty ? nil : label.bestName)
                        if let m = label.matched {
                            Label(m.fromDatabase ? "Matched in the drug database\(m.detail.map { " · \($0)" } ?? "")" : "Matched to a common medication",
                                  systemImage: "checkmark.seal.fill")
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.calm)
                        } else if !label.name.isEmpty {
                            Label("Not found in the drug database. Check the spelling before saving.", systemImage: "exclamationmark.triangle.fill")
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.warmth)
                        }
                        field("Strength", label.strength.isEmpty ? nil : label.strength)
                        field("Directions", label.directions.isEmpty ? nil : label.directions)
                        field("Reminders", label.asNeeded ? "As needed (no reminders)" : label.slots.isEmpty ? nil : label.slots.map(MedEngine.timeLabel).joined(separator: ", "))
                        field("Quantity", label.quantity.map { "\($0)" })
                        field("Refills", label.refills.map { $0 == 0 ? "None left" : "\($0)" })
                        field("Rx number", label.rxNumber.isEmpty ? nil : label.rxNumber)
                        field("Pharmacy", label.pharmacy.isEmpty ? nil : label.pharmacy)
                        field("Prescriber", label.prescriber.isEmpty ? nil : label.prescriber)
                        field("Filled", label.filled?.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                if !label.lines.isEmpty {
                    Section {
                        DisclosureGroup("Everything Keel read") {
                            Text(label.lines.joined(separator: "\n")).font(.caption.monospaced()).foregroundStyle(DS.Palette.inkSoft).textSelection(.enabled)
                        }
                    }
                }
            }
            if let error { Section { Text(error).font(.caption).foregroundStyle(.red) } }
        }
        .navigationTitle("Scan a prescription")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Use") {
                    if let label { onUse(label) }
                    Haptics.success()
                    dismiss()
                }
                .disabled(reading || label == nil || label?.isEmpty == true)
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraCapture { img in
                showCamera = false
                if let img { add(img) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: pickerItem) {
            guard let item = pickerItem else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                pickerItem = nil
                if let data, let img = UIImage(data: data) { add(img) }
                else { error = "Couldn't open that photo. If it's in iCloud, wait for it to download and try again." }
            }
        }
    }

    @ViewBuilder private func field(_ title: String, _ value: String?) -> some View {
        if let value {
            LabeledContent(title) { Text(value).multilineTextAlignment(.trailing).foregroundStyle(DS.Palette.ink) }
        }
    }

    private func add(_ img: UIImage) {
        error = nil
        images.append(MealVision.resized(img, maxSide: 2200))
        Task {
            reading = true
            let read = await RxLabelReader.read(images)
            withAnimation(DS.spring) { label = read }
            reading = false
        }
    }
}
