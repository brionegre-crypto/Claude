import SwiftUI

/// Rich text editing (beta, Page style): the line shows bold, italic, underline, strikethrough, code, links, colours
/// and highlights while you type, and the system's own format menu (select text → BIU) works. Underneath, Keel keeps
/// the same markup it always stores (**bold**, {u}…{/}…), so pages read the same with the beta on or off.
enum RichMarkup {
    /// Markup → styled text (Keel's own renderer).
    static func attributed(_ markup: String) -> AttributedString { RichText.render(markup) }

    /// Styled text → markup, run by run.
    static func markup(_ a: AttributedString) -> String {
        var out = ""
        for run in a.runs {
            var t = String(a[run.range].characters)
            guard !t.isEmpty else { continue }
            // Keep leading/trailing spaces outside the marks ("** bold **" isn't valid Markdown).
            let lead = String(t.prefix { $0 == " " }), trail = String(t.reversed().prefix { $0 == " " })
            t = String(t.dropFirst(lead.count).dropLast(min(trail.count, max(0, t.count - lead.count))))
            if t.isEmpty { out += lead + trail; continue }
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { t = "`" + t + "`" }
            if intent.contains(.strikethrough) { t = "~~" + t + "~~" }
            if intent.contains(.emphasized) { t = "*" + t + "*" }
            if intent.contains(.stronglyEmphasized) { t = "**" + t + "**" }
            if let link = run.link { t = "[" + t + "](" + link.absoluteString + ")" }
            if run.underlineStyle != nil { t = "{u}" + t + "{/}" }
            if let fg = run.foregroundColor, let name = BlockColor.allCases.first(where: { $0.color == fg })?.rawValue { t = "{c:\(name)}" + t + "{/}" }
            if let bg = run.backgroundColor {
                if bg == Color.yellow.opacity(0.35) { t = "==" + t + "==" }
                else if let name = BlockColor.allCases.first(where: { $0.color.opacity(0.25) == bg })?.rawValue { t = "{b:\(name)}" + t + "{/}" }
            }
            out += lead + t + trail
        }
        return out
    }
}

struct RichBlockEditor: View {
    let committed: String
    let font: Font
    let id: UUID
    var focus: FocusState<UUID?>.Binding
    /// The page's typing buffer: Bold, AI and other toolbar actions flush pending typing through it first.
    var buffer: TypingBuffer? = nil
    let commit: (String) -> Void

    @State private var text = AttributedString()
    @State private var selection = AttributedTextSelection()
    @State private var lastMarkup = ""
    @State private var pending: Task<Void, Never>?

    var body: some View {
        TextEditor(text: $text, selection: $selection)
            .font(font)
            .writingToolsBehavior(.complete)
            .scrollDisabled(true)
            .frame(minHeight: 28)
            .focused(focus, equals: id)
            .onAppear {
                lastMarkup = committed
                text = RichMarkup.attributed(committed)
                focus.wrappedValue = id
                buffer?.text = committed
                buffer?.flush = { flushNow() }
            }
            .onChange(of: text) { _, new in
                let m = RichMarkup.markup(new)
                guard m != lastMarkup else { return }
                // Return, paste and "/" go through at once (they make new lines and menus); other typing waits a beat.
                let urgent = m.contains("\n") || m.hasSuffix("/") || m.count - lastMarkup.count > 1
                pending?.cancel()
                if urgent { lastMarkup = m; commit(m) } else {
                    pending = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        guard !Task.isCancelled else { return }
                        lastMarkup = m; commit(m)
                    }
                }
            }
            .onChange(of: committed) { _, v in
                guard v != lastMarkup else { return }       // changed elsewhere (Bold button, AI, voice)
                lastMarkup = v
                text = RichMarkup.attributed(v)
            }
            .onDisappear { flushNow() }
    }

    /// Saves what's been typed right now (no waiting), so a toolbar action never works on stale text.
    private func flushNow() {
        pending?.cancel()
        let m = RichMarkup.markup(text)
        buffer?.text = m
        if m != lastMarkup { lastMarkup = m; commit(m) }
    }
}
