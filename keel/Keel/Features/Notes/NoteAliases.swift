import SwiftUI

// Other names for a page: with "JS" as another name of "JavaScript", [[JS]] links there, the quick switcher finds it,
// and pages that say "JS" show up under Mentioned in. Kept with the page's own properties, so they sync like the rest.

extension Note {
    static let aliasKey = "aliases"

    var aliases: [String] {
        get { Self.splitAliases(props[Self.aliasKey] ?? "") }
        set {
            let joined = Self.splitAliases(newValue.joined(separator: ",")).joined(separator: ", ")
            props[Self.aliasKey] = joined.isEmpty ? nil : joined
        }
    }

    static func splitAliases(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .reduce(into: [String]()) { out, a in
                if !a.isEmpty, !out.contains(where: { $0.caseInsensitiveCompare(a) == .orderedSame }) { out.append(a) }
            }
    }

    /// The title, then the other names.
    var names: [String] {
        let t = title.trimmingCharacters(in: .whitespaces)
        return (t.isEmpty ? [] : [t]) + aliases
    }

    /// The page a [[link]] points to: by title first, then by another name.
    static func named(_ name: String, in notes: [Note]) -> Note? {
        notes.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame })
            ?? notes.first(where: { n in n.props[aliasKey] != nil && n.aliases.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) })
    }
}

struct AliasEditor: View {
    @Bindable var note: Note
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("JS, ECMAScript", text: $text, axis: .vertical).autocorrectionDisabled()
                } footer: {
                    Text("Separate names with commas. A [[link]] to any of them opens this page, and pages that mention them appear under Mentioned in.")
                }
            }
            .navigationTitle("Other names").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { note.aliases = [text]; note.updatedAt = Date(); dismiss() }
                }
            }
            .onAppear { text = note.aliases.joined(separator: ", ") }
        }
        .presentationDetents([.medium])
    }
}
