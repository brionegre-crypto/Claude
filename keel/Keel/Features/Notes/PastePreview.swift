import SwiftUI

/// A paste waiting for you to pick how it lands: the way it was copied, or formatted by AI.
struct PastePreview: Identifiable {
    let id = UUID()
    /// The line the paste goes into (nil: the end of the page).
    let blockId: UUID?
    /// Text already in that line, kept in front of the paste.
    let keeping: String
    /// The paste as copied.
    let blocks: [NoteBlock]
    /// Its plain text, for the AI.
    let raw: String
    var startWithAI: Bool
}

/// Shows a paste before it goes in. "As copied" keeps the original layout; "AI formatted" adds headings, lists and
/// bold labels without changing a word. Long pastes are formatted a part at a time, and any part the AI shortened is
/// kept as copied, so nothing you pasted is ever lost.
struct PastePreviewSheet: View {
    let preview: PastePreview
    let paste: ([NoteBlock]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var useAI = false
    @State private var aiBlocks: [NoteBlock]?
    @State private var working: (done: Int, total: Int)?
    @State private var note: String?
    @State private var job: Task<Void, Never>?

    private var shown: [NoteBlock] { useAI ? (aiBlocks ?? []) : preview.blocks }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Format", selection: $useAI) {
                    Text("As copied").tag(false)
                    Text("AI formatted").tag(true)
                }
                .pickerStyle(.segmented)
                .padding()
                .disabled(!NoteHouses.aiReady)
                if !NoteHouses.aiReady {
                    Text("Turn on Apple Intelligence or connect Claude in Settings to format pastes with AI.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).padding(.horizontal)
                }
                if let note {
                    Text(note).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft).padding(.horizontal).padding(.bottom, 6)
                }
                if useAI, let w = working {
                    VStack(spacing: 10) {
                        ProgressView(value: Double(w.done), total: Double(max(w.total, 1)))
                        Text(w.total > 1 ? "Formatting part \(min(w.done + 1, w.total)) of \(w.total)… long pastes may take a while." : "Formatting…")
                            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .padding()
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { i, b in PastedBlockRow(block: b, number: number(at: i)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .background(DS.Palette.accent.opacity(0.04))
                }
            }
            .navigationTitle("Paste").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { job?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Paste \(shown.count) block\(shown.count == 1 ? "" : "s")") { paste(shown); Haptics.success(); dismiss() }
                        .disabled(shown.isEmpty || (useAI && working != nil))
                }
            }
            .onAppear { if preview.startWithAI && NoteHouses.aiReady { useAI = true } }
            .onChange(of: useAI) { _, on in if on && aiBlocks == nil && working == nil { format() } }
            .onDisappear { job?.cancel() }
        }
        .presentationDetents([.large])
    }

    /// Numbered lines count up within each run of numbered lines.
    private func number(at i: Int) -> Int {
        var n = 1, j = i - 1
        while j >= 0, shown[j].kind == .numbered { n += 1; j -= 1 }
        return n
    }

    private func format() {
        let raw = preview.raw.isEmpty ? preview.blocks.map(\.text).joined(separator: "\n\n") : preview.raw
        let onDevice = (AIWriter.defaultModel?.provider ?? .apple) == .apple
        let parts = Self.chunks(SmartPaste.normalizeBreaks(raw), size: onDevice ? 2_500 : 20_000)   // bigger parts for stronger models
        working = (0, parts.count)
        job = Task {
            var out: [NoteBlock] = []
            var keptAsCopied = 0
            for (i, part) in parts.enumerated() {
                if Task.isCancelled { return }
                working = (i, parts.count)
                if let md = await Self.aiFormat(part) {
                    out += SmartPaste.blocks(from: md, markdown: true)
                } else {
                    keptAsCopied += 1
                    out += SmartPaste.blocks(from: part)
                }
            }
            aiBlocks = out
            working = nil
            note = keptAsCopied == 0 ? "Same words, with headings and lists added. Check it, then paste."
                : "\(keptAsCopied) of \(parts.count) part\(parts.count == 1 ? "" : "s") kept as copied (the AI couldn't format \(keptAsCopied == 1 ? "it" : "them") without changing words)."
        }
    }

    /// Paragraph-sized pieces of about 2,500 characters, so even on-device AI can handle each one whole.
    static func chunks(_ text: String, size: Int = 2_500) -> [String] {
        var out: [String] = [], cur = ""
        for p in text.components(separatedBy: "\n") {
            if cur.count + p.count > size, !cur.isEmpty { out.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : "\n") + p
        }
        if !cur.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(cur) }
        return out
    }

    /// Markdown for one piece, or nil if the AI isn't there or dropped words.
    static func aiFormat(_ part: String) async -> String? {
        let prompt = """
        Format this pasted text as Markdown for a notes app.
        Keep every word exactly as written and in the same order. Do not add, remove, summarize, translate or rewrite anything.
        Only add structure: ## for section headings, ### for smaller headings, - for bullet points, 1. for numbered steps, **bold** for short labels (like "Big Idea:"), > for quotations.
        Put a blank line between paragraphs. Reply with the Markdown only.

        Text:
        \(part)
        """
        // Your strongest writing model (Claude if you added a key), else the on-device one.
        var reply: String?
        if let m = AIWriter.defaultModel, m.provider != .apple { reply = try? await AIWriter.write(prompt, with: m) }
        if reply?.isEmpty ?? true { reply = await AIRouter.shared.write(prompt) }
        guard var md = reply else { return nil }
        md = md.trimmingCharacters(in: .whitespacesAndNewlines)
        if md.hasPrefix("```") {
            md = md.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            if md.hasSuffix("```") { md = String(md.dropLast(3)) }
        }
        // Nothing lost: the formatted piece must keep (nearly) every word.
        func words(_ s: String) -> Int { s.split { !$0.isLetter && !$0.isNumber }.count }
        guard words(md) >= Int(Double(words(part)) * 0.92) else { return nil }
        return md
    }
}

/// One block as it will look on the page.
struct PastedBlockRow: View {
    let block: NoteBlock
    let number: Int

    var body: some View {
        let text = Text(RichText.render(block.text))
        let indent = CGFloat(block.indent ?? 0) * 18
        Group {
            switch block.kind {
            case .heading: text.font(.title2.bold())
            case .heading2: text.font(.title3.bold())
            case .heading3: text.font(.headline)
            case .bullet: HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•"); text }
            case .numbered: HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(number).").monospacedDigit(); text }
            case .todo: HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: block.checked ? "checkmark.square" : "square"); text }
            case .quote: text.italic().padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(DS.Palette.inkSoft.opacity(0.4)).frame(width: 3) }
            case .divider: Divider()
            case .code: Text(block.text).font(.system(.callout, design: .monospaced))
            case .table: Text((block.rows ?? []).map { $0.joined(separator: "  |  ") }.joined(separator: "\n")).font(.callout)
            case .bookmark, .image: Label(block.refId ?? block.text, systemImage: "link").font(.callout)
            default: text
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, indent)
    }
}
