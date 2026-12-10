import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Completion details
//
// When a task is done, its page shows when (you can correct it), what got done in your own words, and the photos and
// files that prove it, and lets you send that as a report from Keel: by email (attachments included), by text, or with
// any app through Share. "Mark done with details…" does it all in one step. The note lives on the task, so it syncs.

extension TaskMeta {
    nonisolated static let completionPrefix = "~donenote:"

    nonisolated static func completionNote(_ t: TaskItem) -> String {
        t.tags.first { $0.hasPrefix(completionPrefix) }.map { String($0.dropFirst(completionPrefix.count)) } ?? ""
    }

    nonisolated static func setCompletionNote(_ t: TaskItem, _ note: String) {
        t.tags.removeAll { $0.hasPrefix(completionPrefix) }
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { t.tags.append(completionPrefix + n) }
        t.updatedAt = Date()
    }
}

@MainActor
enum CompletionReport {
    static func attachments(_ t: TaskItem, ctx: ModelContext) -> [TaskAttachment] {
        let id = t.id
        return (try? ctx.fetch(FetchDescriptor<TaskAttachment>(predicate: #Predicate { $0.taskId == id }, sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    /// Everything attached to the task: synced attachments plus files kept on this device.
    static func files(_ t: TaskItem, ctx: ModelContext) -> [OutgoingAttachment] {
        var out = attachments(t, ctx: ctx).map { a in
            OutgoingAttachment(filename: a.filename.isEmpty ? (a.kind == "photo" ? "Photo.jpg" : "File") : a.filename,
                               mimeType: mime(a.filename, photo: a.kind == "photo"), data: a.data)
        }
        for u in TaskFiles.list(t) {
            if let d = try? Data(contentsOf: u) {
                let name = String(u.lastPathComponent.drop { $0 != "-" }.dropFirst())
                out.append(OutgoingAttachment(filename: name.isEmpty ? u.lastPathComponent : name, mimeType: mime(u.lastPathComponent, photo: false), data: d))
            }
        }
        return out
    }

    static func mime(_ name: String, photo: Bool) -> String {
        if photo { return "image/jpeg" }
        return UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    static func text(_ t: TaskItem, ctx: ModelContext) -> String {
        var lines = ["✅ \(t.title)"]
        if let at = t.completedAt { lines.append("Completed: \(at.formatted(date: .complete, time: .shortened))") }
        if let due = t.dueDate { lines.append("Was due: \(due.formatted(date: .abbreviated, time: t.hasDueTime ? .shortened : .omitted))") }
        if t.listName != "Inbox" { lines.append("List: \(t.listName)") }
        if let gid = t.goalId, let g = try? ctx.fetch(FetchDescriptor<Goal>(predicate: #Predicate { $0.id == gid })).first {
            lines.append("Goal: \(g.title)")
        }
        let steps = t.microSteps
        if !steps.isEmpty { lines.append("Steps: \(steps.filter(\.done).count) of \(steps.count) done") }
        let note = TaskMeta.completionNote(t)
        if !note.isEmpty { lines.append(""); lines.append(note) }
        let n = files(t, ctx: ctx).count
        if n > 0 { lines.append(""); lines.append("\(n) attachment\(n == 1 ? "" : "s") included.") }
        return lines.joined(separator: "\n")
    }

    static func email(_ t: TaskItem, ctx: ModelContext) {
        var d = ComposeDraft()
        d.subject = "Done: \(t.title)"
        d.body = text(t, ctx: ctx)
        d.attachments = files(t, ctx: ctx)
        MailRouter.shared.pending = d
    }

    static func message(_ t: TaskItem, ctx: ModelContext) {
        AppRouter.shared.textDraft = TextDraft(body: text(t, ctx: ctx), context: "Completed task: \(t.title)")
    }

    /// Files written to a temporary folder for Share (Messages, AirDrop, Slack…).
    static func shareURLs(_ t: TaskItem, ctx: ModelContext) -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("KeelReport-\(t.id.uuidString)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return files(t, ctx: ctx).enumerated().compactMap { i, f in
            let u = dir.appendingPathComponent("\(i + 1)-\(f.filename)")
            return (try? f.data.write(to: u)) != nil ? u : nil
        }
    }
}

/// On a task's page: for a done task, when it was completed, what got done, and Send; otherwise "Mark done with details…".
struct TaskCompletionSection: View {
    @Bindable var task: TaskItem
    @Environment(\.modelContext) private var ctx
    @State private var completing = false
    @State private var note = ""
    @State private var sharing: [Any]?

    var body: some View {
        if task.isDone {
            Section {
                DatePicker("Completed", selection: Binding(get: { task.completedAt ?? Date() }, set: { task.completedAt = $0; task.updatedAt = Date() }),
                           in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                TextField("What got done, results, anything worth remembering", text: $note, axis: .vertical)
                    .lineLimit(2...8)
                    .onChange(of: note) { _, v in TaskMeta.setCompletionNote(task, v) }
                Menu {
                    Button("Email it (with attachments)", systemImage: "envelope") { CompletionReport.email(task, ctx: ctx) }
                    Button("Text it", systemImage: "message") { CompletionReport.message(task, ctx: ctx) }
                    Button("Share with another app…", systemImage: "square.and.arrow.up") {
                        sharing = [CompletionReport.text(task, ctx: ctx)] + CompletionReport.shareURLs(task, ctx: ctx)
                    }
                } label: { Label("Send completion report", systemImage: "paperplane") }
            } header: { Text("Completed") } footer: {
                Text("Add photos or files below as proof; the report includes them, the time, your note, the goal and steps.")
            }
            .onAppear { note = TaskMeta.completionNote(task) }
            .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
                ActivityShareSheet(items: sharing ?? [])
            }
        } else {
            Section {
                Button { completing = true } label: { Label("Mark done with details…", systemImage: "checkmark.seal") }
            } footer: { Text("Record when it was done, what you did, and photos or files, then send it if you like.") }
            .sheet(isPresented: $completing) { CompleteTaskSheet(task: task) }
        }
    }
}

/// Done, with the details: when, what got done, proof, and an optional report.
struct CompleteTaskSheet: View {
    @Bindable var task: TaskItem
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var at = Date()
    @State private var note = ""
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var added: [String] = []
    @State private var send = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(task.title).font(.headline)
                    DatePicker("Completed", selection: $at, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                }
                Section("What got done") {
                    HStack(alignment: .top) {
                        TextField("Results, details, what's next", text: $note, axis: .vertical).lineLimit(3...10)
                        KeelMicButton(text: $note, context: .note, separator: " ", size: 18)
                    }
                }
                Section {
                    ForEach(added, id: \.self) { Label($0, systemImage: "paperclip").lineLimit(1) }
                    PhotosPicker(selection: $photos, maxSelectionCount: 6, matching: .images) { Label("Add photos", systemImage: "photo.badge.plus") }
                    Button { importing = true } label: { Label("Add a file", systemImage: "doc.badge.plus") }
                } header: { Text("Proof") } footer: { Text("Kept with the task and synced to your other devices.") }
                Section {
                    Toggle("Send a report after", isOn: $send)
                } footer: { Text("Opens an email with the details and attachments, ready to address.") }
            }
            .navigationTitle("Mark done").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { finish() } }
            }
            .onChange(of: photos) { _, items in
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.8) {
                            ctx.insert(TaskAttachment(taskId: task.id, data: jpg, filename: "Photo \(added.count + 1).jpg", kind: "photo"))
                            added.append("Photo \(added.count + 1).jpg")
                        }
                    }
                    photos = []
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url), data.count < 25_000_000 {
                        ctx.insert(TaskAttachment(taskId: task.id, data: data, filename: url.lastPathComponent, kind: "file"))
                        added.append(url.lastPathComponent)
                    }
                }
            }
        }
    }

    private func finish() {
        let rolled = TaskActions.setDone(task, true)
        if task.isDone {
            task.completedAt = at
            TaskMeta.setCompletionNote(task, note)
        }
        // A repeating task rolls on to its next date: its details go in the task's activity instead.
        let line = "Completed \(at.formatted(date: .abbreviated, time: .shortened))" + (note.isEmpty ? "" : ": \(note)")
        TaskActivity.log(task, line, comment: true)
        try? ctx.save()
        Haptics.success()
        if let next = rolled { UndoCenter.shared.notify("Done · next one \(next.formatted(.relative(presentation: .named)))") }
        let wantsSend = send
        let t = task
        dismiss()
        if wantsSend {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                CompletionReport.email(t, ctx: ctx)
            }
        }
    }
}

/// The system share sheet, for text plus files.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
