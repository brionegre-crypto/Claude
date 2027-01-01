import SwiftUI
import SwiftData

// How far to trust a scan, the exact grams you had, and a way to put a wrong number right.

extension FoodProduct {
    var trust: ScanTrust.Note { ScanTrust.note(facts: facts, grams: servingGrams, source: source) }
    /// What the listed numbers are for, in grams (or millilitres for a drink).
    var weighs: Double? { facts.servingLabel == "per 100 g" ? 100 : servingGrams.flatMap { $0 > 0 ? $0 : nil } }
}

extension NutritionFacts {
    /// "230 kcal · 3 P · 37 C · 8 F". A number nobody has shows as a dash, never as zero.
    func shortLine(_ servings: Double) -> String {
        func n(_ v: Double?) -> String { v.map { String(Int(($0 * servings).rounded())) } ?? "–" }
        return "\(n(calories)) kcal · \(n(protein)) P · \(n(carbs)) C · \(n(fat)) F"
    }
}

struct TrustLine: View {
    let product: FoodProduct
    var onEdit: () -> Void
    var body: some View {
        let t = product.trust
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(t.text, systemImage: t.level == .good ? "checkmark.seal.fill" : t.level == .plain ? "checkmark.circle" : "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(t.level == .good ? DS.Palette.calm : t.level == .plain ? DS.Palette.inkSoft : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Fix numbers", action: onEdit).font(.caption.weight(.semibold)).buttonStyle(.borderless)
                .accessibilityIdentifier("scan.fix")
        }
    }
}

/// A number you type. It counts on every keystroke, so tapping Log it or Save without closing the keyboard keeps it.
struct TypedNumber: View {
    let title: String
    @Binding var value: Double?
    @State private var text = ""
    @FocusState private var on: Bool

    static func read(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0 < 100_000 ? $0 : nil }
    }
    static func show(_ v: Double?) -> String { v.map { ($0 * 100).rounded() / 100 }.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "" }

    var body: some View {
        TextField("–", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().focused($on)
            .accessibilityLabel(title)
            .onAppear { text = Self.show(value) }
            // Tapping it picks the whole number, so typing replaces it (34 in front of a 3 read as 343).
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { n in
                guard let f = n.object as? UITextField, f.keyboardType == .decimalPad else { return }
                DispatchQueue.main.async { f.selectAll(nil) }
            }
            .onChange(of: text) { if on { value = Self.read(text) } }
            .onChange(of: value) { if !on { text = Self.show(value) } }
    }
}

/// The exact weight, for when you've put it on a scale or only had some of it.
struct GramsRow: View {
    let grams: Double
    @Binding var servings: Double
    var body: some View {
        HStack {
            Text("Grams or ml").font(.subheadline)
            Spacer()
            TypedNumber(title: "Grams or ml", value: Binding(get: { (servings * grams * 10).rounded() / 10 }, set: { if let g = $0, g > 0 { servings = g / grams } }))
                .frame(width: 80).padding(.horizontal, 10).padding(.vertical, 6)
                .background(DS.Palette.elevated, in: .rect(cornerRadius: 10))
                .accessibilityIdentifier("scan.grams")
        }
    }
}

/// The pack in your hand wins: type what it says, and every later scan of this product uses it.
struct ProductNumbersEditor: View {
    @Bindable var product: FoodProduct
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @State private var name = ""
    @State private var grams: Double?
    @State private var f = NutritionFacts()

    var body: some View {
        Form {
            Section("Product") { TextField("Name", text: $name) }
            Section {
                row("Serving size (g or ml)", $grams)
                row("Calories", $f.calories); row("Fat (g)", $f.fat); row("Sodium (mg)", $f.sodiumMg); row("Carbs (g)", $f.carbs)
                row("Fiber (g)", $f.fiber); row("Sugar (g)", $f.sugar); row("Added sugar (g)", $f.addedSugar); row("Protein (g)", $f.protein)
            } header: { Text("For one serving, as printed") } footer: {
                if case .suspicious(let why) = FoodCheck.check(f, grams: grams) {
                    Label("\(why). Check each number once more.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else { Text("In the order most labels print them. Leave out anything the pack doesn't say.") }
            }
        }
        .navigationTitle("Fix the numbers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(f.calories == nil) }
        }
        .onAppear { name = product.name; f = product.facts; grams = product.weighs }
    }

    private func row(_ title: String, _ v: Binding<Double?>) -> some View {
        LabeledContent(title) {
            TypedNumber(title: title, value: v)
        }
    }

    private func save() {
        // A new serving size needs its own words; vitamins that came with the old numbers go with their weight.
        if let g = grams, g > 0, g != product.weighs {
            f.servingLabel = "per serving (\(g.formatted()) g)"
            if let old = product.weighs { f.micros = f.micros?.mapValues { $0 * g / old } } else { f.micros = nil }
        }
        product.name = name.trimmingCharacters(in: .whitespaces)
        product.facts = f
        product.servingGrams = grams
        product.source = ScanTrust.yours
        product.recheck()
        try? ctx.save()
        Haptics.success()
        dismiss()
    }
}
