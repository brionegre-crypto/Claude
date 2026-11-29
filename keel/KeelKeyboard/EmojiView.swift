import UIKit

/// The emoji list (Unicode's standard order, the same groups as Apple's keyboard), skin tones, keywords for search and
/// for emoji suggestions while you type, and what you use most. Loaded once, off the main thread.
final class EmojiData: @unchecked Sendable {
    static let shared = EmojiData()

    struct Item { let emoji: String; let variants: [String] }
    struct Category { let id: String; let icon: String; let title: String }

    static let categories: [Category] = [
        .init(id: "recent", icon: "clock", title: "Frequently Used"),
        .init(id: "smileys", icon: "face.smiling", title: "Smileys & People"),
        .init(id: "people", icon: "hand.wave", title: "People & Body"),
        .init(id: "animals", icon: "pawprint", title: "Animals & Nature"),
        .init(id: "food", icon: "fork.knife", title: "Food & Drink"),
        .init(id: "activity", icon: "soccerball", title: "Activity"),
        .init(id: "travel", icon: "car", title: "Travel & Places"),
        .init(id: "objects", icon: "lightbulb", title: "Objects"),
        .init(id: "symbols", icon: "heart", title: "Symbols"),
        .init(id: "flags", icon: "flag", title: "Flags"),
    ]

    private let lock = NSLock()
    private var _sections: [[Item]] = []
    private var _keywords: [(emoji: String, words: [String])] = []
    private var _exact: [String: String] = [:]          // a word → the emoji Apple would suggest for it
    private var loaded = false

    func preload() { DispatchQueue.global(qos: .userInitiated).async { self.load() } }

    private func load() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded else { return }
        loaded = true
        guard let url = Bundle(for: EmojiData.self).url(forResource: "emoji-en", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var byCat: [String: [Item]] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 4 else { continue }
            byCat[f[0], default: []].append(Item(emoji: f[1], variants: f[2].split(separator: " ").map(String.init)))
            let words = f[3].split(separator: "|").map(String.init)
            _keywords.append((f[1], words))
            for w in words where !w.contains(" ") && _exact[w] == nil { _exact[w] = f[1] }
        }
        _sections = Self.categories.map { byCat[$0.id] ?? [] }
    }

    var sections: [[Item]] {
        load()
        lock.lock(); defer { lock.unlock() }
        var s = _sections
        if !s.isEmpty { s[0] = recents.map { Item(emoji: $0, variants: []) } }
        return s
    }

    /// Emoji whose names or keywords start with every word typed ("red heart", "dog").
    func search(_ q: String, limit: Int = 60) -> [String] {
        load()
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        var out: [String] = []
        for k in _keywords where words.allSatisfy({ w in k.words.contains { $0.hasPrefix(w) || $0.contains(" " + w) } }) {
            out.append(tone(k.emoji))
            if out.count >= limit { break }
        }
        return out
    }

    /// The emoji for a whole word you've typed ("love" → ❤️), for the suggestion bar.
    func suggestion(for word: String) -> String? {
        guard word.count >= 3 else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard loaded else { return nil }
        return _exact[word.lowercased()].map(tone)
    }

    // What you use most, newest first.
    private let recentsKey = "emoji.recents"
    var recents: [String] { UserDefaults.standard.stringArray(forKey: recentsKey) ?? ["😂", "❤️", "👍", "😭", "🙏", "😊", "🥰", "🔥", "😍", "✨"] }
    func used(_ e: String) {
        var r = recents.filter { $0 != e }
        r.insert(e, at: 0)
        UserDefaults.standard.set(Array(r.prefix(32)), forKey: recentsKey)
    }

    // The skin tone you picked for each emoji, used from then on (like Apple's).
    func tone(_ base: String) -> String { UserDefaults.standard.string(forKey: "emoji.tone." + base) ?? base }
    func setTone(_ variant: String, for base: String) { UserDefaults.standard.set(variant, forKey: "emoji.tone." + base) }
}

/// The emoji keyboard: a sideways-scrolling grid in Apple's groups, the group bar along the bottom with ABC and
/// delete, Frequently Used first, Search Emoji at the top, and hold an emoji for its skin tones.
final class EmojiView: UIView, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout {
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onABC: (() -> Void)?
    var onSearch: (() -> Void)?

    private var sections: [[EmojiData.Item]] = []
    private let layout = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let bar = UIStackView()
    private var catButtons: [UIButton] = []
    private let title = UILabel()
    private let searchPill = UIButton(type: .system)
    private let tones = UIStackView()
    private var deleteTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layout.scrollDirection = .horizontal
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 0
        layout.sectionInset = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 10)
        grid.backgroundColor = .clear
        grid.showsHorizontalScrollIndicator = false
        grid.dataSource = self
        grid.delegate = self
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(hold(_:))))

        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabel

        var cfg = UIButton.Configuration.gray()
        cfg.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13))
        cfg.title = "Search Emoji"
        cfg.imagePadding = 6
        cfg.cornerStyle = .capsule
        cfg.baseForegroundColor = .secondaryLabel
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        searchPill.configuration = cfg
        searchPill.contentHorizontalAlignment = .leading
        searchPill.addAction(UIAction { [weak self] _ in self?.onSearch?() }, for: .touchUpInside)
        searchPill.accessibilityLabel = "Search Emoji"

        bar.axis = .horizontal
        bar.distribution = .fillEqually
        bar.alignment = .center
        let abc = button(text: "ABC") { [weak self] in self?.onABC?() }
        abc.accessibilityLabel = "letters"
        bar.addArrangedSubview(abc)
        for (i, c) in EmojiData.categories.enumerated() {
            let b = button(symbol: c.icon) { [weak self] in self?.jump(to: i) }
            b.accessibilityLabel = c.title
            catButtons.append(b); bar.addArrangedSubview(b)
        }
        let del = button(symbol: "delete.left") { }
        del.accessibilityLabel = "delete"
        del.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        del.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        bar.addArrangedSubview(del)

        tones.axis = .horizontal
        tones.spacing = 2
        tones.isHidden = true
        tones.layer.cornerRadius = 10
        tones.layer.shadowOpacity = 0.25; tones.layer.shadowRadius = 4; tones.layer.shadowOffset = CGSize(width: 0, height: 1)
        tones.isLayoutMarginsRelativeArrangement = true
        tones.layoutMargins = UIEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)

        [searchPill, title, grid, bar, tones].forEach { addSubview($0) }
        EmojiData.shared.preload()
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        sections = EmojiData.shared.sections
        grid.reloadData()
        highlight(0)
        title.text = EmojiData.categories[0].title.uppercased()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let W = bounds.width, H = bounds.height
        searchPill.frame = CGRect(x: 8, y: 6, width: W - 16, height: 30)
        title.frame = CGRect(x: 12, y: 40, width: W - 24, height: 16)
        bar.frame = CGRect(x: 4, y: H - 40, width: W - 8, height: 38)
        grid.frame = CGRect(x: 0, y: 58, width: W, height: H - 58 - 42)
        let rows: CGFloat = 5
        let side = floor(grid.bounds.height / rows)
        if layout.itemSize.height != side { layout.itemSize = CGSize(width: side, height: side); layout.invalidateLayout() }
        tones.backgroundColor = traitCollection.userInterfaceStyle == .dark ? UIColor(white: 0.3, alpha: 1) : .white
    }

    private func button(text: String? = nil, symbol: String? = nil, _ action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        if let text { b.setTitle(text, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium) }
        if let symbol { b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16)), for: .normal) }
        b.tintColor = .secondaryLabel
        b.setTitleColor(.label, for: .normal)
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private func jump(to section: Int) {
        guard section < sections.count, !sections[section].isEmpty else { return }
        grid.scrollToItem(at: IndexPath(item: 0, section: section), at: .left, animated: false)
        highlight(section)
    }

    private func highlight(_ section: Int) {
        for (i, b) in catButtons.enumerated() { b.tintColor = i == section ? .label : .tertiaryLabel }
        title.text = EmojiData.categories[section].title.uppercased()
    }

    func scrollViewDidScroll(_ s: UIScrollView) {
        let x = s.contentOffset.x + 20
        if let ip = grid.indexPathForItem(at: CGPoint(x: x, y: grid.bounds.height / 2)) { highlight(ip.section) }
    }

    // Data
    func numberOfSections(in cv: UICollectionView) -> Int { sections.count }
    func collectionView(_ cv: UICollectionView, numberOfItemsInSection s: Int) -> Int { sections[s].count }
    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let c = cv.dequeueReusableCell(withReuseIdentifier: "e", for: ip) as! EmojiCell
        let item = sections[ip.section][ip.item]
        c.label.text = EmojiData.shared.tone(item.emoji)
        c.accessibilityLabel = c.label.text
        return c
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        let e = EmojiData.shared.tone(sections[ip.section][ip.item].emoji)
        insert(e)
    }

    private func insert(_ e: String) {
        UIDevice.current.playInputClick()
        onInsert?(e)
        EmojiData.shared.used(e)
    }

    // Skin tones: hold an emoji that has them.
    private var toneBase: String?
    @objc private func hold(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let ip = grid.indexPathForItem(at: g.location(in: grid)) else { return }
        let item = sections[ip.section][ip.item]
        guard !item.variants.isEmpty, let cell = grid.cellForItem(at: ip) else { return }
        toneBase = item.emoji
        tones.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for v in [item.emoji] + item.variants {
            let b = UIButton(type: .system)
            b.setTitle(v, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 30)
            b.widthAnchor.constraint(equalToConstant: 40).isActive = true
            b.addAction(UIAction { [weak self] _ in
                guard let self, let base = self.toneBase else { return }
                EmojiData.shared.setTone(v, for: base)
                self.tones.isHidden = true
                self.insert(v)
                self.grid.reloadData()
            }, for: .touchUpInside)
            tones.addArrangedSubview(b)
        }
        let size = tones.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let f = cell.convert(cell.bounds, to: self)
        tones.frame = CGRect(x: max(4, min(bounds.width - size.width - 4, f.midX - size.width / 2)), y: max(0, f.minY - size.height - 2), width: size.width, height: size.height)
        tones.isHidden = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        tones.isHidden = true
        super.touchesBegan(touches, with: event)
    }

    // Delete: tap, or hold to repeat.
    @objc private func deleteDown() {
        UIDevice.current.playInputClick()
        onDelete?()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onDelete?() }
                }
            }
        }
    }
    @objc private func deleteUp() { deleteTimer?.invalidate(); deleteTimer = nil }
}

private final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 32)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        contentView.addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); label.frame = contentView.bounds.insetBy(dx: 2, dy: 2) }
    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? UIColor.label.withAlphaComponent(0.12) : .clear; contentView.layer.cornerRadius = 8 }
    }
}

/// Search Emoji: the strip that replaces the bar while you type a search with the letter keys.
final class EmojiSearchStrip: UIView {
    var onPick: ((String) -> Void)?
    var onClose: (() -> Void)?
    private(set) var query = ""
    private let field = UILabel()
    private let results = UIScrollView()
    private let stack = UIStackView()
    private let close = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        field.font = .systemFont(ofSize: 15)
        field.textColor = .label
        field.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        field.layer.cornerRadius = 8; field.clipsToBounds = true
        close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        close.tintColor = .secondaryLabel
        close.accessibilityLabel = "Close emoji search"
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        stack.axis = .horizontal
        stack.spacing = 2
        results.showsHorizontalScrollIndicator = false
        results.addSubview(stack)
        [field, results, close].forEach { addSubview($0) }
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let W = bounds.width
        field.frame = CGRect(x: 8, y: 4, width: min(150, W * 0.38), height: bounds.height - 8)
        close.frame = CGRect(x: W - 40, y: 0, width: 36, height: bounds.height)
        results.frame = CGRect(x: field.frame.maxX + 6, y: 0, width: close.frame.minX - field.frame.maxX - 8, height: bounds.height)
        let s = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        stack.frame = CGRect(x: 0, y: 0, width: s.width, height: bounds.height)
        results.contentSize = stack.frame.size
    }

    func type(_ s: String) { query += s; update() }
    func delete() { if !query.isEmpty { query.removeLast() }; update() }
    func reset() { query = ""; update() }

    private func update() {
        field.text = "  " + (query.isEmpty ? "Search Emoji" : query)
        field.textColor = query.isEmpty ? .secondaryLabel : .label
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let found = query.isEmpty ? EmojiData.shared.recents : EmojiData.shared.search(query, limit: 40)
        for e in found {
            let b = UIButton(type: .system)
            b.setTitle(e, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 28)
            b.widthAnchor.constraint(equalToConstant: 40).isActive = true
            b.addAction(UIAction { [weak self] _ in self?.onPick?(e) }, for: .touchUpInside)
            b.accessibilityLabel = e
            stack.addArrangedSubview(b)
        }
        results.contentOffset = .zero
        setNeedsLayout()
    }
}
