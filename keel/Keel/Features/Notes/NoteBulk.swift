import SwiftUI
import SwiftData

/// Notes menu → Organize → Select pages: pick many pages at once, then move, favorite, delete, or delete for good.
/// Loads the pages once when it opens (not a live query), so ticking boxes stays instant with a big library.
struct SelectPagesView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @AppStorage("notes.emptyFolders") private var emptyFoldersRaw = ""

    @State private var pages: [Note] = []
    @State private var selected = Set<UUID>()
    @State private var search = ""
    @State private var folderFilter: String? = nil        // nil = every folder
    @State private var confirmTrash = false
    @State private var confirmForever = false

    private var folders: [String] {
        let used = Set(pages.compactMap(\.folder).filter { !$0.isEmpty })
        let empty = emptyFoldersRaw.split(separator: "\n").map(String.init)
        return Array(used.union(empty)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var shown: [Note] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return pages.filter { n in
            (folderFilter == nil || n.folder == folderFilter || (folderFilter == "" && (n.folder ?? "").isEmpty))
                && (q.isEmpty || n.title.lowercased().contains(q))
        }
    }

    var body: some View {
        List(selection: $selected) {
            Section {
                Picker("Show", selection: $folderFilter) {
                    Text("Every page").tag(String?.none)
                    Text("No folder").tag(String?.some(""))
                    ForEach(folders, id: \.self) { f in Text(f.replacingOccurrences(of: "/", with: " › ")).tag(String?.some(f)) }
                }
            }
            Section {
                if shown.isEmpty {
                    Text(pages.isEmpty ? "No pages yet." : "No pages match.").foregroundStyle(DS.Palette.inkSoft)
                }
                ForEach(shown) { n in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(n.icon ?? "📄") \(n.title.isEmpty ? "Untitled" : n.title)").lineLimit(2)
                        Text([n.folder?.replacingOccurrences(of: "/", with: " › "), "Edited " + n.updatedAt.formatted(.relative(presentation: .named))]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .tag(n.id)
                }
            } header: {
                Text("\(selected.count) of \(shown.count) selected").textCase(nil)
            }
        }
        .environment(\.editMode, .constant(.active))
        .searchable(text: $search, prompt: "Find pages")
        .navigationTitle("Select pages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let all = Set(shown.map(\.id))
                Button(!all.isEmpty && all.isSubset(of: selected) ? "Select None" : "Select All") {
                    if all.isSubset(of: selected) { selected.subtract(all) } else { selected.formUnion(all) }
                }
                .disabled(shown.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) { if !selected.isEmpty { actionBar } }
        .confirmationDialog("Move \(selected.count) page\(selected.count == 1 ? "" : "s") to Recently deleted?", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("Move to Recently deleted", role: .destructive) { delete(forever: false) }
        } message: { Text("They stay there for 30 days, so you can bring them back. Pages inside them move up a level.") }
        .confirmationDialog("Delete \(selected.count) page\(selected.count == 1 ? "" : "s") permanently?", isPresented: $confirmForever, titleVisibility: .visible) {
            Button("Delete permanently", role: .destructive) { delete(forever: true) }
        } message: { Text("They won't go to Recently deleted and can't be undone. Their photos and scans go too. Pages inside them move up a level.") }
        .onAppear(perform: load)
        .premiumBackground()
    }

    private var actionBar: some View {
        HStack(spacing: DS.Space.l) {
            Menu {
                Button("No folder", systemImage: "tray") { move(to: nil) }
                ForEach(folders, id: \.self) { f in
                    Button(f.replacingOccurrences(of: "/", with: " › ")) { move(to: f) }
                }
            } label: { Label("Move", systemImage: "folder") }
            Button {
                let picked = chosen
                let allPinned = picked.allSatisfy(\.isPinned)
                for n in picked { n.isPinned = !allPinned }
                try? ctx.save()
                Haptics.tap()
                UndoCenter.shared.notify(allPinned ? "Removed from favorites" : "Added to favorites")
            } label: { Label("Favorite", systemImage: "star") }
            Menu {
                Button("Move to Recently deleted", systemImage: "trash") { confirmTrash = true }
                Button("Delete permanently…", systemImage: "trash.slash", role: .destructive) { confirmForever = true }
            } label: { Label("Delete", systemImage: "trash") }
        }
        .labelStyle(.iconOnly).font(.title3)
        .padding(.horizontal, DS.Space.l).padding(.vertical, DS.Space.m)
        .glassEffect(.regular, in: Capsule())
        .padding(.bottom, DS.Space.s)
    }

    private var chosen: [Note] { pages.filter { selected.contains($0.id) } }

    private func load() {
        pages = ((try? ctx.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? [])
            .filter { !$0.isTemplate }
    }

    private func move(to folder: String?) {
        let picked = chosen
        for n in picked { n.folder = folder }
        try? ctx.save()
        Haptics.success()
        UndoCenter.shared.notify("Moved \(picked.count) page\(picked.count == 1 ? "" : "s")" + (folder.map { " to \(NotePath.leaf($0))" } ?? " out of folders"))
        selected = []
    }

    /// Same rules as deleting one page: pages inside move up a level, a database's rows go with it.
    private func delete(forever: Bool) {
        let picked = chosen
        let ids = Set(picked.map(\.id))
        var gone = picked
        for n in picked {
            let nid = n.id
            for child in (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.parentId == nid }))) ?? [] where !ids.contains(child.id) {
                if n.isDatabase { gone.append(child) } else { child.parentId = n.parentId }
            }
        }
        if forever {
            let goneIds = gone.map(\.id)
            for a in (try? ctx.fetch(FetchDescriptor<NoteAttachment>(predicate: #Predicate { goneIds.contains($0.noteId) }))) ?? [] {
                ctx.delete(a)
            }
            for n in gone { ctx.delete(n) }
        } else {
            for n in gone { NoteTrash.delete(n, ctx: ctx) }
        }
        try? ctx.save()
        Haptics.success()
        let n = picked.count
        UndoCenter.shared.notify(forever ? "Deleted \(n) page\(n == 1 ? "" : "s") permanently" : "Moved \(n) page\(n == 1 ? "" : "s") to Recently deleted")
        withAnimation {
            let goneSet = Set(gone.map(\.id))
            pages.removeAll { goneSet.contains($0.id) }
            selected = []
        }
    }
}
