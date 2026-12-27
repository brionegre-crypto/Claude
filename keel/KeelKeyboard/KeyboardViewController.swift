import UIKit
import SwiftUI

/// The Keel keyboard: Keel Voice in any app. iOS doesn't let keyboards use the microphone, so (like Wispr Flow)
/// the keyboard asks the Keel app to listen and types what Keel sends back: first the words, then, a moment later,
/// the tidied version (only if you haven't typed since).
final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardModel()
    private let keysView = KeysView()
    private let emojiView = EmojiView()
    private let searchStrip = EmojiSearchStrip()
    private var searchingEmoji = false
    private let assist = TextAssist()
    static let barHeight: CGFloat = 46

    /// The system keyboard's own background and key clicks (UIInputViewAudioFeedback).
    override func loadView() {
        let v = ClickInputView(frame: .zero, inputViewStyle: .keyboard)
        v.allowsSelfSizing = true
        inputView = v
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.controller = self
        model.assist = assist
        assist.proxy = textDocumentProxy
        // The Keel Voice bar on top (also suggestions while you type).
        let host = UIHostingController(rootView: KeyboardBar(model: model))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        addChild(host)
        view.addSubview(host.view)
        view.addSubview(keysView)                         // above the bar, so the top row's popups can rise over it
        host.view.translatesAutoresizingMaskIntoConstraints = false
        keysView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.heightAnchor.constraint(equalToConstant: Self.barHeight),
            keysView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keysView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keysView.topAnchor.constraint(equalTo: host.view.bottomAnchor),
            keysView.heightAnchor.constraint(equalToConstant: KeysView.height),
            keysView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        // Emoji: the grid takes the keys' place; Search Emoji borrows the letter keys and covers the bar.
        emojiView.isHidden = true
        searchStrip.isHidden = true
        searchStrip.backgroundColor = .clear
        view.addSubview(emojiView)
        view.addSubview(searchStrip)
        emojiView.translatesAutoresizingMaskIntoConstraints = false
        searchStrip.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emojiView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emojiView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emojiView.topAnchor.constraint(equalTo: view.topAnchor),
            emojiView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            searchStrip.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchStrip.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            searchStrip.topAnchor.constraint(equalTo: view.topAnchor),
            searchStrip.heightAnchor.constraint(equalToConstant: Self.barHeight),
        ])
        wireKeys()
        wireEmoji()
        // Load the slide-to-type words and the emoji now, off the main thread, so the first slide isn't slow.
        let mine = TextAssist.myLanguages.first ?? "en"
        DispatchQueue.global(qos: .userInitiated).async { WordRanks.forLanguage(mine).preload(); SwipeDecoder.forLanguage(mine).preload() }
        EmojiData.shared.preload()
        // Your Text Replacements (iPhone Settings → General → Keyboard → Text Replacement).
        requestSupplementaryLexicon { [weak self] lex in
            var map: [String: String] = [:]
            for e in lex.entries where e.userInput.lowercased() != e.documentText.lowercased() { map[e.userInput.lowercased()] = e.documentText }
            DispatchQueue.main.async { self?.assist.replacements = map }
        }
    }

    /// iOS holds touches near the screen's edges for its own gestures; a keyboard's bottom row sits right there,
    /// so taps on it arrived late. Apple's keyboard isn't held back, and neither is Keel's now.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.async { [assist] in assist.warmUp() }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        var v: UIView? = view
        while let x = v { x.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }; v = x.superview }
    }

    private func wireEmoji() {
        let a = assist, m = model
        keysView.onEmoji = { [weak self] in self?.showEmoji(true) }
        keysView.onMic = { m.mic() }
        emojiView.onABC = { [weak self] in self?.showEmoji(false) }
        emojiView.onInsert = { e in a.type(e); m.textEdited() }
        emojiView.onDelete = { a.delete(); m.textEdited() }
        emojiView.onSearch = { [weak self] in self?.emojiSearch(true) }
        searchStrip.onClose = { [weak self] in self?.emojiSearch(false); self?.showEmoji(true) }
        searchStrip.onPick = { [weak self] e in
            a.type(e); m.textEdited(); EmojiData.shared.used(e)
            self?.emojiSearch(false); self?.showEmoji(true)
        }
    }

    private func showEmoji(_ on: Bool) {
        if on { emojiView.reload() }
        emojiView.isHidden = !on
        keysView.isHidden = on
        if !on { keysView.setPage(.letters); keysView.autoShift() }
    }

    private func emojiSearch(_ on: Bool) {
        searchingEmoji = on
        searchStrip.reset()
        searchStrip.isHidden = !on
        emojiView.isHidden = on
        keysView.isHidden = !on
        if on { keysView.setPage(.letters) }
    }

    private func wireKeys() {
        let k = keysView, a = assist, m = model
        k.atSentenceStart = { a.atSentenceStart }
        let strip = searchStrip
        k.atWordStart = { a.currentWord.isEmpty }
        // Touch-aware typing: where each tap lands, and border taps going to the likelier letter.
        a.geometry = TapDecoder.Geometry(centre: { [weak k] c in k?.centre(of: c) }, width: { [weak k] in k?.keyWidth ?? 1 })
        k.onLetterTap = { [weak self] c, p in if self?.searchingEmoji != true { a.recordTap(c, p) } }
        k.hitBias = { [weak self] x, y in self?.searchingEmoji == true ? nil : a.preferredLetter(x, y) }
        // While searching emoji, the keys type into the search instead of the app.
        k.onType = { [weak self] s in if self?.searchingEmoji == true { strip.type(s) } else { a.type(s); m.textEdited() } }
        k.onPunctuation = { [weak self] s in if self?.searchingEmoji == true { strip.type(s) } else { a.punctuation(s); m.textEdited() } }
        k.onSpace = { [weak self] in if self?.searchingEmoji == true { strip.type(" ") } else { a.space(); m.textEdited() } }
        k.onReturn = { [weak self] in if self?.searchingEmoji == true { self?.emojiSearch(false); self?.showEmoji(true) } else { a.newline(); m.textEdited() } }
        k.onDelete = { [weak self] in if self?.searchingEmoji == true { strip.delete() } else { a.delete(); m.textEdited() } }
        k.onDeleteWord = { [weak self] in if self?.searchingEmoji == true { strip.delete() } else { a.deleteWord(); m.textEdited() } }
        k.onMoveCursor = { [weak self] n in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: n) }
        k.onGlobe = { [weak self] view, event in
            guard let self, let event else { return }
            self.handleInputModeList(from: view, with: event)
        }
        k.onSwipe = { path, keys in
            // Slide to type in the language you're writing (Spanish, French, German, Portuguese, Italian or English).
            let words = SwipeDecoder.forLanguage(a.currentLanguage).decode(path: path, centre: { keys.centre(of: $0) }, nearest: { keys.nearestLetters($0, $1) }, keyWidth: keys.keyWidth)
            guard let first = words.first else { return }
            let cap = keys.shift != .off              // follows the field: no capitals in email addresses and links
            a.insertSwiped(first, capitalise: cap)
            m.swiped(first, alternatives: Array(words.dropFirst()), capitalised: cap)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.appeared()
        refreshReturnKey()
        applyFieldSettings()
        keysView.showsGlobe = needsInputModeSwitchKey
        keysView.autoShift(fresh: true)
    }

    /// iOS tells the keyboard when the text or cursor changes (also right after it appears).
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        refreshReturnKey()
        applyFieldSettings()
        keysView.autoShift()
        model.textEdited()                   // coalesced with the key's own update: suggestions are worked out once
    }

    /// What the app's field wants: number pad, email or link keys, capitals, autocorrect, smart quotes, no
    /// suggestions in password fields.
    private func applyFieldSettings() {
        let t = textDocumentProxy
        switch t.keyboardType ?? .default {
        case .numberPad, .asciiCapableNumberPad: keysView.layout = .numberPad
        case .decimalPad: keysView.layout = .decimalPad
        case .phonePad, .namePhonePad: keysView.layout = t.keyboardType == .namePhonePad ? .standard : .phonePad
        case .emailAddress: keysView.layout = .email
        case .URL: keysView.layout = .url
        case .webSearch: keysView.layout = .web
        case .numbersAndPunctuation: keysView.layout = .standard; if keysView.page == .letters { keysView.setPage(.numbers) }
        default: keysView.layout = .standard
        }
        keysView.capsMode = t.autocapitalizationType ?? .sentences
        let secure = t.isSecureTextEntry ?? false
        assist.autocorrects = !secure && t.autocorrectionType != .no && t.keyboardType != .emailAddress && t.keyboardType != .URL
        assist.suggests = !secure
        assist.smartQuotes = t.smartQuotesType != .no && !secure
    }

    /// The return key says what the app wants ("Send", "Search", "Go"…), blue like Apple's when it's an action.
    private func refreshReturnKey() {
        let t = textDocumentProxy.returnKeyType ?? .default
        let titles: [UIReturnKeyType: String] = [.go: "go", .google: "search", .join: "join", .next: "next", .route: "route",
                                                 .search: "search", .send: "send", .yahoo: "search", .done: "done",
                                                 .emergencyCall: "emergency", .continue: "continue"]
        keysView.returnTitle = titles[t]
        keysView.returnIsBlue = [.go, .google, .join, .route, .search, .send, .yahoo, .done, .continue].contains(t)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.disappeared()
        NextWords.shared.save()
    }

    /// Opens the Keel app. Keyboards can't use UIApplication.shared, so this finds the application object in the
    /// responder chain and calls its open-URL method directly (what dictation keyboards like Flow do).
    func openKeel(_ url: URL) {
        let sel = NSSelectorFromString("openURL:options:completionHandler:")
        var r: UIResponder? = self
        while let x = r {
            if x is UIApplication, x.responds(to: sel) {
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                unsafeBitCast(x.method(for: sel), to: Open.self)(x, sel, url as NSURL, NSDictionary(), nil)
                return
            }
            r = x.next
        }
    }
}

/// The keyboard's state, kept in step with the Keel app through VoiceBridge.
@MainActor @Observable
final class KeyboardModel {
    weak var controller: KeyboardViewController?
    var assist: TextAssist?
    /// The bar's three suggestions while you type (or the other words a slide could have meant).
    private(set) var suggestions: [String] = []
    private var lastSwipe: (word: String, alternatives: [String])?
    private(set) var state: VoiceBridge.State = .off
    private(set) var partial = ""
    private(set) var alive = false
    private(set) var note: String?            // "Opening Keel…", "Turn on Allow Full Access…"
    private var poll: Timer?
    private var handled: UUID?
    private var sent: Set<UUID> = []
    private var observing = false
    /// When the mic was tapped and Keel was asked to start (to catch a Keel that iOS has paused).
    private var askedAt: Date?
    /// When Keel started tidying (to stop waiting if the words never come back).
    private var workingSince: Date?
    /// When listening began (shown as a timer while you talk).
    private(set) var listeningSince: Date?
    /// "Added" for a moment after your words go in.
    private(set) var justAdded = false

    var hasFullAccess: Bool { controller?.hasFullAccess ?? false }
    var listening: Bool { alive && state == .listening }
    var working: Bool { alive && state == .working }
    var needsGlobe: Bool { controller?.needsInputModeSwitchKey ?? true }

    func appeared() {
        handled = VoiceBridge.result?.id                 // don't type an old result again
        refresh()
        if !observing {
            observing = true
            VoiceBridge.observe(.result) { [weak self] in self?.refresh() }
            VoiceBridge.observe(.partial) { [weak self] in self?.refresh() }
            VoiceBridge.observe(.state) { [weak self] in self?.refresh() }
        }
        poll?.invalidate()
        // Darwin notifications bring most changes at once; this only catches a missed one and the heartbeat.
        poll = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func disappeared() { poll?.invalidate(); poll = nil }

    private func refresh() {
        // Only assign what changed: every assignment redraws the bar, and this runs several times a second.
        guard hasFullAccess else { if alive { alive = false }; if state != .off { state = .off }; return }
        let a = VoiceBridge.sessionAlive, st = VoiceBridge.state
        if a != alive { alive = a }
        if st != state {
            if st == .listening { listeningSince = Date(); askedAt = nil; if note != nil { note = nil } }
            if st == .working { workingSince = Date() } else { workingSince = nil }
            if st != .listening { listeningSince = nil }
            state = st
        }
        // Asked Keel to listen but nothing happened: iOS paused Keel (or a call took the microphone). Reconnect
        // by opening Keel once, instead of silently doing nothing.
        if let t = askedAt, state != .listening, Date().timeIntervalSince(t) > 2 {
            askedAt = nil
            note = "Reconnecting to Keel…"
            controller?.openKeel(URL(string: "com.keel.app://voice-session?start=1")!)
        }
        // Tidying that never comes back: stop waiting and say so.
        if let w = workingSince, Date().timeIntervalSince(w) > 12 {
            workingSince = nil
            note = "Keel didn't send your words back. Tap the mic to try again."
        }
        let p = st == .listening ? VoiceBridge.partial : ""
        if p != partial { partial = p }
        if alive, note == "Opening Keel…" { note = nil }
        if let r = VoiceBridge.result, r.id != handled, sent.contains(r.request) {
            handled = r.id
            type(r)
        }
    }

    private func type(_ r: VoiceBridge.Result) {
        guard let proxy = controller?.textDocumentProxy else { return }
        guard let e = VoiceBridge.edit(for: r, before: proxy.documentContextBeforeInput ?? "") else { return }
        for _ in 0..<e.delete { proxy.deleteBackward() }
        proxy.insertText(e.insert)
        if note != nil { note = nil }
        justAdded = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.justAdded = false }
    }

    /// Tap: start or finish. Before the session is running, this opens Keel once to turn the microphone on.
    func mic() {
        guard hasFullAccess else {
            note = "Turn on Allow Full Access: Settings → General → Keyboard → Keyboards → Keel."
            return
        }
        if listening { VoiceBridge.post(.stop); return }
        guard !working else { return }
        let req = VoiceBridge.Request(before: String((controller?.textDocumentProxy.documentContextBeforeInput ?? "").suffix(1_500)), kind: fieldKind())
        sent.insert(req.id)
        VoiceBridge.request = req
        if alive {
            VoiceBridge.post(.start)
            askedAt = Date()
            note = nil
        } else {
            note = "Opening Keel…"
            controller?.openKeel(URL(string: "com.keel.app://voice-session?start=1")!)
        }
    }

    func cancel() { VoiceBridge.post(.cancel) }

    /// What the field is, from the keyboard settings the app gave it.
    private func fieldKind() -> String {
        guard let t = controller?.textDocumentProxy else { return "general" }
        switch t.returnKeyType {
        case .send: return "message"
        case .search, .google, .yahoo, .go: return "search"
        default: break
        }
        if t.keyboardType == .emailAddress || t.keyboardType == .URL || t.keyboardType == .webSearch { return "search" }
        return "general"
    }

    // Suggestions
    /// Suggestions wait until the key's letter is on screen and typing pauses for a moment, then run once (they
    /// used to run twice per key, before the letter even appeared, which made fast typing lag). They come from the
    /// word list in a millisecond or two, so the wait is only long enough for the letter to be drawn.
    private var pendingSuggest: DispatchWorkItem?
    func textEdited() {
        pendingSuggest?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateSuggestions() } }
        pendingSuggest = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: work)
    }

    private func updateSuggestions() {
        guard let a = assist else { return }
        let next: [String]
        if let sw = lastSwipe, (controller?.textDocumentProxy.documentContextBeforeInput ?? "").hasSuffix(sw.word) {
            next = Array(([sw.word] + sw.alternatives).prefix(3))
        } else {
            lastSwipe = nil
            next = a.suggestions()
        }
        if next != suggestions { suggestions = next }
        askAIForNextWords()
    }

    /// After a short pause following a space, when neither your history nor the starter table knows the next word,
    /// Apple Intelligence suggests one (on this iPhone). The bar updates only if you haven't typed on.
    private var aiTask: Task<Void, Never>?
    private func askAIForNextWords() {
        guard let a = assist, a.wantsAINext, KeyboardAI.available else { return }
        aiTask?.cancel()
        let context = a.aiContext
        aiTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let words = await KeyboardAI.nextWords(context)
            guard !Task.isCancelled, let self, let a = self.assist, a.aiContext == context, !words.isEmpty else { return }
            a.setAINext(words, for: context)
            let next = a.suggestions()
            if next != self.suggestions { self.suggestions = next }
        }
    }

    func swiped(_ word: String, alternatives: [String], capitalised: Bool) {
        let alts = alternatives.map { capitalised ? $0.prefix(1).uppercased() + $0.dropFirst() : $0 }
        let w = capitalised ? word.prefix(1).uppercased() + word.dropFirst() : word
        lastSwipe = (w, alts)
        suggestions = Array(([w] + alts).prefix(3))
    }

    func choose(_ s: String) {
        guard let a = assist else { return }
        if let sw = lastSwipe {
            a.replaceSwiped(sw.word, with: s)
            lastSwipe = (s, ([sw.word] + sw.alternatives).filter { $0 != s })
        } else {
            a.accept(s.trimmingCharacters(in: CharacterSet(charactersIn: "“”")))
        }
        textEdited()
    }

    func dismissNote() { note = nil }

    // MARK: Writing tools (Apple Intelligence, in the keyboard)

    private(set) var rewriting = false
    /// What was there before a rewrite, so Undo can put it back.
    private var undoRewrite: (original: String, replacement: String)?
    private(set) var canUndoRewrite = false

    func rewrite(_ mode: KeyboardAI.Mode) {
        guard let proxy = controller?.textDocumentProxy, !rewriting else { return }
        guard KeyboardAI.available else { note = "Writing tools need Apple Intelligence (Settings → Apple Intelligence & Siri)."; return }
        let selected = proxy.selectedText ?? ""
        let target = selected.isEmpty ? KeyboardModel.lastParagraph(proxy.documentContextBeforeInput ?? "") : selected
        guard !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { note = "Type or select something first."; return }
        rewriting = true; note = "Rewriting…"
        Task { @MainActor in
            defer { rewriting = false }
            guard let out = await KeyboardAI.rewrite(target, mode) else { note = "Couldn't rewrite that. Try again."; return }
            // You typed on while it was thinking: rewriting now would delete the wrong words.
            if selected.isEmpty, !(proxy.documentContextBeforeInput ?? "").hasSuffix(target) { note = "The text changed. Try again."; return }
            if selected.isEmpty { for _ in 0..<target.count { proxy.deleteBackward() } }
            proxy.insertText(out)                                   // replaces the selection when there is one
            undoRewrite = (target, out); canUndoRewrite = true; note = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.canUndoRewrite = false }
        }
    }

    func undoLastRewrite() {
        guard let u = undoRewrite, let proxy = controller?.textDocumentProxy, (proxy.documentContextBeforeInput ?? "").hasSuffix(u.replacement) else { canUndoRewrite = false; return }
        for _ in 0..<u.replacement.count { proxy.deleteBackward() }
        proxy.insertText(u.original)
        undoRewrite = nil; canUndoRewrite = false
    }

    static func lastParagraph(_ before: String) -> String {
        guard let r = before.range(of: "\n", options: .backwards) else { return before }
        return String(before[r.upperBound...])
    }
    /// Bumped when the text around the cursor changes, so the keys can update the automatic capital.
    private(set) var contextVersion = 0
    func contextChanged() { contextVersion += 1 }
}

/// The system keyboard view with key clicks (Settings → Sounds → Keyboard Clicks).
final class ClickInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

/// The bar above the keys: Keel Voice (status, live words, the mic) and, while you type, three suggestions like
/// Apple's predictive bar.
struct KeyboardBar: View {
    let model: KeyboardModel
    @State private var holdTask: Task<Void, Never>?
    @State private var holding = false

    var body: some View {
        HStack(spacing: 8) {
            if showStatus {
                if model.listening {
                    // Recording: a pulsing red dot and how long you've talked, like Voice Memos.
                    Circle().fill(.red).frame(width: 10, height: 10)
                        .phaseAnimator([1.0, 0.35]) { c, v in c.opacity(v) } animation: { _ in .easeInOut(duration: 0.6) }
                    if let since = model.listeningSince {
                        Text(timerInterval: since...Date.distantFuture, countsDown: false).font(.caption.monospacedDigit()).foregroundStyle(.red)
                            .frame(width: 38, alignment: .leading)
                    }
                }
                else if model.working { ProgressView().controlSize(.small) }
                else if model.justAdded { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                Text(status).font(.subheadline).foregroundStyle(model.listening && !model.partial.isEmpty ? .primary : .secondary)
                    .lineLimit(2).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture { model.dismissNote() }
                if model.listening {
                    Button { model.cancel() } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                        .accessibilityLabel("Cancel dictation")
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(model.suggestions.enumerated()), id: \.offset) { i, s in
                        if i > 0 { Divider().frame(height: 22) }
                        Button { model.choose(s) } label: {
                            Text(s).font(.system(size: 17)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                    }
                    if model.suggestions.isEmpty { Text(status).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
            if model.canUndoRewrite {
                Button("Undo") { model.undoLastRewrite() }.font(.subheadline.weight(.semibold))
            }
            if !model.listening {
                Menu {
                    ForEach([KeyboardAI.Mode.fix, .shorter, .friendlier, .professional], id: \.self) { m in
                        Button(m.title, systemImage: m.icon) { model.rewrite(m) }
                    }
                    Menu("Translate", systemImage: "globe") {
                        ForEach(KeyboardAI.languages, id: \.self) { l in Button(l) { model.rewrite(.translate(l)) } }
                    }
                } label: {
                    Image(systemName: model.rewriting ? "ellipsis" : "lightbulb").font(.system(size: 18, weight: .semibold))
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("Writing tools")
            }
            ZStack {
                Capsule().fill(model.listening ? Color.red : Color.accentColor).frame(width: 56, height: 36)
                // While recording the button finishes (✓ puts your words in); ✕ on the left throws them away.
                Image(systemName: model.listening ? "checkmark" : "mic.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            }
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: 0.3, maximumDistance: 60, perform: {}, onPressingChanged: pressing)
            .accessibilityElement()
            .accessibilityLabel(model.listening ? "Finish dictating" : "Dictate with Keel Voice")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.mic() }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
    }

    private var showStatus: Bool { model.listening || model.working || model.justAdded || model.note != nil || !model.hasFullAccess || model.suggestions.isEmpty }

    private var status: String {
        if let n = model.note { return n }
        if !model.hasFullAccess { return "Turn on Allow Full Access for Keel to dictate." }
        if model.listening { return model.partial.isEmpty ? "Listening…" : model.partial }
        if model.working { return "Tidying up…" }
        if model.justAdded { return "Added" }
        return model.alive ? "Tap the mic and talk · “Keel, …” edits" : "Tap the mic to talk with Keel Voice"
    }

    private func pressing(_ down: Bool) {
        if down {
            guard !model.listening else { return }
            holdTask = Task { try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }; holding = true; model.mic() }
        } else {
            holdTask?.cancel(); holdTask = nil
            if holding { holding = false; if model.listening || model.alive { VoiceBridge.post(.stop) } }
            else { model.mic() }
        }
    }
}
