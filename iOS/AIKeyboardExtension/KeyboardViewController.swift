import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// v1.17: plain-text native suggestion item with a subtle native press highlight.
private final class NativeBarButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            highlightView.isHidden = !isHighlighted
        }
    }
    private let highlightView = UIView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        highlightView.isUserInteractionEnabled = false
        highlightView.isHidden = true
        highlightView.backgroundColor = UIColor { t in
            t.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 0, alpha: 0.08)
        }
        highlightView.layer.cornerRadius = 6
        highlightView.layer.cornerCurve = .continuous
        insertSubview(highlightView, at: 0)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        highlightView.frame = bounds.insetBy(dx: 3, dy: 3)
        sendSubviewToBack(highlightView)
    }
}

final class KeyboardViewController: UIInputViewController, UIGestureRecognizerDelegate {
    private var currentCandidates: [String] = []; private var handledCurrentKeyTouch = false
    private var currentPhrases: [String] = []
    private var currentRankedSentences: [String] = []
    private var rankedListSentences: [Int: String] = [:]
    private var phraseBarWords: [String] = []
    private var phraseBarInput: [String] = []
    private var lastSentenceContext: String = ""
    private var lastWordPrefix: String = ""
    private var activePinContext: String = ""
    private var lastCommittedWord: String?
    private var lastSwipedWord: String?
    /// Last autocorrect applied on space/punctuation, so an immediate backspace can undo it.
    private var lastAutocorrection: (original: String, corrected: String, separator: String)?
    private var isShifted: Bool = false
    private enum KeyboardMode {
        case letters
        case numbers
        case symbols
        case emoji
    }
    private var keyboardMode: KeyboardMode = .letters

    private enum KeyboardSize: String {
        case standard, large, extraLarge

        var keyboardHeight: CGFloat {
            switch self {
            case .standard: return 176
            case .large: return 240
            case .extraLarge: return 310
            }
        }

        var candidateHeight: CGFloat {
            switch self {
            // v1.21: fit 26 pt suggestion text with a small margin.
            case .standard: return 42
            case .large: return 44
            case .extraLarge: return 46
            }
        }

        var letterFontSize: CGFloat {
            switch self {
            // v1.20: letters fill the keycap like Apple's keyboard.
            case .standard: return 25
            case .large: return 27
            case .extraLarge: return 29
            }
        }

        var specialFontSize: CGFloat {
            switch self {
            case .standard: return 17
            case .large: return 17
            case .extraLarge: return 19
            }
        }

        /// v1.18: suggestion text scales gently with keyboard size.
        var suggestionFontSize: CGFloat { max(16, rawSuggestionFontSize * 0.75) } // ~25% smaller, 16pt floor, tap targets unchanged
    var rawSuggestionFontSize: CGFloat {
            switch self {
            // v1.21: match Apple's suggestion text (~26 pt capitals).
            case .standard: return 26
            case .large: return 27
            case .extraLarge: return 28
            }
        }

        var phraseFontSize: CGFloat { max(13, rawPhraseFontSize * 0.65) } // ~25% smaller, 16pt floor
    var rawPhraseFontSize: CGFloat {
            switch self {
            case .standard: return 26
            case .large: return 27
            case .extraLarge: return 28
            }
        }
    }

    private let candidateScrollView = UIScrollView()
    private var candidateButtons: [UIButton] = []
    private var expandedWordMore = false
    private var allWordCandidates: [String] = []
    private let phraseScrollView = UIScrollView()
    private var phrasePillButtons: [UIButton] = []
    private let phraseStack = UIStackView()
    private let personaButton = UIButton(type: .custom)
    private let phraseListButton = UIButton(type: .custom)
    private let candidateMenuButton = UIButton(type: .system)
    private let pasteContextButton = UIButton(type: .custom)
    private let sizeButton = UIButton(type: .custom)
    private var isPhraseListMode: Bool = false
    // v1.17 native look: hairline separators between plain-text suggestions.
    private let rowDivider = UIView()
    private var phraseSeparators: [UIView] = []
    private var wordSeparators: [UIView] = []
    private var literalHighlightViews: [Int: UIView] = [:]

    private static func makeHairline(vertical: Bool) -> UIView {
        let v = UIView()
        v.backgroundColor = .separator
        v.isUserInteractionEnabled = false
        return v
    }
    private var hairlineThickness: CGFloat { 1.0 / max(traitCollection.displayScale, 1) }
    private var phraseStackHeightConstraint: NSLayoutConstraint?
    private var phraseStackWidthConstraint: NSLayoutConstraint?
    private let keyboardStack = UIStackView()
    private var letterKeyButtons: [String: UIButton] = [:]
    private let swipeTrailLayer = CAShapeLayer()
    private var swipePoints: [CGPoint] = []
    private var swipedKeys: [String] = []
    private var debounceTask: Task<Void, Never>?
    private var llmTask: Task<Void, Never>?
    private var lastLLMQueryKey: String = ""
    private var backspaceRepeatTask: Task<Void, Never>?
    private var isBackspaceHeld: Bool = false
    private var keyboardSize: KeyboardSize = KeyboardViewController.loadKeyboardSize()
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var candidateHeightConstraint: NSLayoutConstraint?
    private var phraseHeightConstraint: NSLayoutConstraint?
    private var phraseTopConstraint: NSLayoutConstraint?

    private let sharedStore = PersonalHistoryStore.shared

    override func viewDidLoad() {
        super.viewDidLoad()
        inputView?.allowsSelfSizing = true
        setupUI()
        isShifted = shouldAutoCapitalize()
        rebuildKeyRows()
        schedulePredictions()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        inputView?.allowsSelfSizing = true
        let latestSize = Self.loadKeyboardSize()
        if latestSize != keyboardSize {
            applyKeyboardSize(latestSize)
        } else {
            let phraseExtra: CGFloat = isPhraseListMode ? 132 : 40
            let total = latestSize.candidateHeight + latestSize.keyboardHeight + 14 + phraseExtra
            preferredContentSize = CGSize(width: 0, height: total)
        }
        updateAutoShift()
        schedulePredictions()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        inputView?.allowsSelfSizing = true
        layoutCandidateButtons()
        layoutPhraseButtons()
        // v1.19: no automatic clipboard read when the keyboard opens (it triggered the iOS "Allow Paste" prompt).
        // Copied-message context is only read when he taps the paste-context button.
        showPhraseModelHintIfNeeded()
        showCopiedContextChipIfNeeded()
    }

    /// Phrase pills come from Apple's on-device model. If it is off or failing on this iPhone, say why
    /// once (an info pill that inserts nothing) instead of leaving the phrase row silently empty.
    /// One-tap copied context: only checks whether the pasteboard has strings and whether it
    /// changed since last time; the copied text itself is read only if the user taps the chip.
    /// Dismissing records the change count and does nothing else. Never auto-learns clipboard.
    private func showCopiedContextChipIfNeeded() {
        guard hasFullAccess, textDocumentProxy.isSecureTextEntry != true else { return }
        let before = ctxBefore().trimmingCharacters(in: .whitespacesAndNewlines)
        guard before.isEmpty, !Self.hasFreshPastedContext() else { return }
        let pasteboard = UIPasteboard.general
        guard pasteboard.hasStrings else { return }
        let seen = UserDefaults.standard.integer(forKey: "copiedContextChangeCount")
        guard pasteboard.changeCount != seen else { return }
        updateCandidateBar(words: currentCandidates, phrases: ["Use copied context", "Dismiss copied context"])
    }

    private func showPhraseModelHintIfNeeded() {
        let status = UserDefaults.standard.string(forKey: "phraseModelStatus") ?? ""
        let before = (ctxBefore()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard before.isEmpty, currentPhrases.isEmpty else { return }
        var hint: String?
        if status.hasPrefix("unavailable: ") {
            hint = "ⓘ Phrases off: " + status.dropFirst("unavailable: ".count)
        } else if status.hasPrefix("error") {
            hint = hasFullAccess ? "ⓘ Phrases: Apple model error, retrying" : "ⓘ Phrases need Allow Full Access"
        }
        // Always show which build this is (same stamp on every platform) when there is nothing else to show.
        let stamp = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        let versionPill = "ⓘ TemkarKeys v" + stamp
        updateCandidateBar(words: currentCandidates, phrases: [hint.map { $0 + " · " + stamp } ?? versionPill])
    }

    /// Keeps only phrases that fit: after a space the first word must be one of the top next-word
    /// picks; while typing it must complete the typed letters; at the start of a message there must
    /// be a conversation to reply to. Phrases need 2+ words (single words belong in the word row),
    /// must not repeat the word just typed, and must not contain typos or fragments. At most 3.
    nonisolated static func relevantPhrases(_ phrases: [String], sentence: String, hasTrailingSpace: Bool,
                                            prefix: String, previousWord: String, topWords: [String],
                                            hasConversation: Bool, store: PersonalHistoryStore,
                                            maxWords: Int = 6, contextText: String = "") -> [String] {
        // Shared rules (PersonalHistoryStore.relevantPhrases): no phrases mid-word, short phrases led
        // by a top-3 next word after a space, none at the start without a conversation.
        store.relevantPhrases(phrases, sentence: sentence, hasTrailingSpace: hasTrailingSpace, prefix: prefix,
                              previousWord: previousWord, topWords: topWords, hasConversation: hasConversation,
                              maxWords: maxWords, limit: 3, contextText: contextText)
    }

    /// Learning is off in password / secure fields (nothing typed there is stored).
    private var learningOK: Bool { textDocumentProxy.isSecureTextEntry != true && !isSearchField }
    private func refreshSecureLLMFlag() { RemoteLLM.inSecureField = textDocumentProxy.isSecureTextEntry == true }
    /// A search box (home-screen / app search, address bar): suggestions are app names and past searches, learned separately.
    private var isSearchField: Bool {
        let k = textDocumentProxy.keyboardType, r = textDocumentProxy.returnKeyType
        return k == .webSearch || r == .search || r == .google || r == .yahoo
    }
    private var searchApps = false
    private var searchQuery = ""

    nonisolated static func looksLikeMessage(_ text: String) -> Bool {
        guard text.count >= 6, text.count <= 2000 else { return false }
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 2 else { return false }  // single tokens: passwords, codes, links
        let letters = text.filter { $0.isLetter }.count
        guard Double(letters) / Double(text.count) > 0.5 else { return false }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return false }
        if lower.contains("password") || lower.contains("verification code") || lower.contains("one-time") { return false }
        return true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutCandidateButtons()
        layoutPhraseButtons()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        autoSpaceBefore = nil
        stopBackspaceRepeat()
    }

    private func applyKeyboardSize(_ newSize: KeyboardSize) {
        inputView?.allowsSelfSizing = true
        keyboardSize = newSize
        let phraseExtra: CGFloat = isPhraseListMode ? 132 : 40
        let total = newSize.candidateHeight + newSize.keyboardHeight + 14 + phraseExtra
        candidateHeightConstraint?.constant = newSize.candidateHeight
        keyboardHeightConstraint?.isActive = false
        let hostView: UIView = inputView ?? view
        let newHeight = hostView.heightAnchor.constraint(equalToConstant: total)
        newHeight.priority = UILayoutPriority(999)
        newHeight.isActive = true
        keyboardHeightConstraint = newHeight
        preferredContentSize = CGSize(width: 0, height: total)
        updateSizeButtonTitle()
        rebuildKeyRows()
        hostView.invalidateIntrinsicContentSize()
        hostView.setNeedsUpdateConstraints()
        hostView.setNeedsLayout()
        hostView.layoutIfNeeded()
    }

    private func updateSizeButtonTitle() {
        sizeButton.subviews.forEach { if $0 is UILabel { $0.removeFromSuperview() } }
        let label = UILabel()
        switch keyboardSize {
        case .standard: label.text = "S"
        case .large: label.text = "L"
        case .extraLarge: label.text = "XL"
        }
        label.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        sizeButton.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: sizeButton.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: sizeButton.trailingAnchor),
            label.topAnchor.constraint(equalTo: sizeButton.topAnchor),
            label.bottomAnchor.constraint(equalTo: sizeButton.bottomAnchor)
        ])
    }

    private static func loadKeyboardSize() -> KeyboardSize {
        let localRaw = UserDefaults.standard.string(forKey: "keyboardSize") ?? "standard"
        return KeyboardSize(rawValue: localRaw) ?? .standard
    }

    private nonisolated static func localContextURL() -> URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.local.inputmethod.TemkarKeysiOS") {
            let dir = groupURL.appendingPathComponent("Library/Application Support/TemkarKeys", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("context.txt")
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("TemkarKeys", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("context.txt")
    }

    private nonisolated static func contextWords(matching prefix: String) -> [String] {
        let url = localContextURL()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modDate = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modDate) < 300,
              let raw = try? String(contentsOf: url, encoding: .utf8),
              !raw.isEmpty else {
            return []
        }
        // Captured context ranked by salience (recent/imperative/question/
        // quoted/name), not oldest-first; single-letter prefix included.
        let salient = PersonalHistoryStore.salientContextScores(in: raw).map(\.word)
        if prefix.isEmpty { return Array(salient.prefix(3)) }
        let lower = prefix.lowercased()
        return Array(salient.filter { $0.hasPrefix(lower) && $0 != lower }.prefix(3))
    }

    @objc private func pasteContextFromClipboard() {
        guard hasFullAccess else {
            updateCandidateBar(words: currentCandidates, phrases: ["Enable Allow Full Access in Settings for 📋"])
            return
        }
        guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !clip.isEmpty else {
            try? FileManager.default.removeItem(at: Self.localContextURL())
            pasteContextButton.tintColor = .label
            updateCandidateBar(words: currentCandidates, phrases: ["Copy a message first, then tap 📋"])
            return
        }
        let url = Self.localContextURL()
        if let existing = try? String(contentsOf: url, encoding: .utf8), existing == clip {
            try? FileManager.default.removeItem(at: url)
            pasteContextButton.tintColor = .label
            schedulePredictions()
            return
        }
        try? clip.write(to: url, atomically: true, encoding: .utf8)
        pasteContextButton.tintColor = .systemBlue
        pasteContextButton.alpha = 0.4
        UIView.animate(withDuration: 0.25) { self.pasteContextButton.alpha = 1.0 }
        schedulePredictions()
    }

    @objc private func cyclePersona() {
        let all = PersonalHistoryStore.UserPersona.allCases
        let cur = PersonalHistoryStore.activePersona
        let idx = all.firstIndex(of: cur) ?? 0
        PersonalHistoryStore.activePersona = all[(idx + 1) % all.count]
        updatePersonaButtonTitle()
        schedulePredictions()
    }

    private func refreshCandidateMenu() {
        candidateMenuButton.menu = UIMenu(children: [
            UIAction(title: "Phrase list", image: UIImage(systemName: "list.bullet"), state: isPhraseListMode ? .on : .off) { [weak self] _ in self?.togglePhraseListMode() },
            UIAction(title: "Copied context", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in self?.pasteContextFromClipboard() },
            UIAction(title: "Persona", image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in self?.cyclePersona() },
            UIAction(title: "Keyboard size", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.cycleKeyboardSize() }
        ])
    }

    private func updatePersonaButtonTitle() {
        personaButton.setTitle(PersonalHistoryStore.activePersona.shortLabel, for: .normal)
    }

    @objc private func togglePhraseListMode() {
        isPhraseListMode.toggle()
        updatePhraseListButtonIcon()
        updateCandidateBar(words: phraseBarWords, phrases: phraseBarInput, requestCloud: false)
    }

    private func updatePhraseListButtonIcon() {
        let symbolName = isPhraseListMode ? "rectangle.grid.1x2" : "list.bullet"
        let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        phraseListButton.setImage(UIImage(systemName: symbolName, withConfiguration: cfg), for: .normal)
        phraseListButton.accessibilityLabel = isPhraseListMode ? "Close phrase list" : "Open phrase list"
    }

    @objc private func cycleKeyboardSize() {
        let next: KeyboardSize
        switch keyboardSize {
        case .standard: next = .large
        case .large: next = .extraLarge
        case .extraLarge: next = .standard
        }
        UserDefaults.standard.set(next.rawValue, forKey: "keyboardSize")
        applyKeyboardSize(next)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        refreshSecureLLMFlag()
        super.textDidChange(textInput)
        if (textDocumentProxy.documentContextBeforeInput ?? "").isEmpty {
            // v1.36: some hosts (LINE) call textDidChange before documentContextBeforeInput shows what we just
            // inserted. Dropping a fresh shadow here made the field look empty (starters I / Hi / The and
            // empty-field phrases) while "Oh" was in the box. Keep a fresh shadow; ctxBefore still ignores a
            // shadow older than 0.15 s or one ending in the Return newline.
            if let sh = shadowBefore, sh.text.hasSuffix("\n") || (Date().timeIntervalSince(sh.at) >= 0.15 && !proxyStillHasOurText(sh)) { shadowBefore = nil }
        }
        let currentBefore = ctxBefore()
        if currentBefore.isEmpty, learningOK, Self.isCleanSentence(lastSentenceContext) {
            sharedStore.recordSentence(lastSentenceContext)
            lastSentenceContext = ""
        }
        let latestSize = Self.loadKeyboardSize()
        if latestSize != keyboardSize {
            applyKeyboardSize(latestSize)
        }
        updateAutoShift()
        schedulePredictions()
    }

    private func setupUI() {
        view.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.14, alpha: 1)
                : UIColor(red: 0.82, green: 0.84, blue: 0.87, alpha: 1)
        }

        candidateScrollView.showsHorizontalScrollIndicator = true
        candidateScrollView.alwaysBounceHorizontal = true
        candidateScrollView.contentInsetAdjustmentBehavior = .never
        candidateScrollView.clipsToBounds = true
        candidateScrollView.translatesAutoresizingMaskIntoConstraints = false
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // iOS 26+ scroll views blur/fade content under their edges ("scroll edge effect"),
            // which made the phrase pills at the top of the keyboard look blurred. Turn it off.
            for scroll in [candidateScrollView, phraseScrollView] {
                scroll.topEdgeEffect.isHidden = true
                scroll.bottomEdgeEffect.isHidden = true
                scroll.leftEdgeEffect.isHidden = true
                scroll.rightEdgeEffect.isHidden = true
            }
        }
        #endif

        phraseScrollView.showsHorizontalScrollIndicator = true
        phraseScrollView.alwaysBounceHorizontal = true
        phraseScrollView.contentInsetAdjustmentBehavior = .never
        phraseScrollView.clipsToBounds = true
        phraseScrollView.isHidden = false
        phraseScrollView.translatesAutoresizingMaskIntoConstraints = false

        phraseStack.axis = .horizontal
        phraseStack.distribution = .fill
        phraseScrollView.showsHorizontalScrollIndicator = true
        phraseScrollView.indicatorStyle = .white
        phraseScrollView.canCancelContentTouches = true
        phraseStack.alignment = .fill
        phraseStack.spacing = 6
        phraseStack.translatesAutoresizingMaskIntoConstraints = false

        keyboardStack.axis = .vertical
        keyboardStack.distribution = .fillEqually
        keyboardStack.spacing = 7
        keyboardStack.translatesAutoresizingMaskIntoConstraints = false

        swipeTrailLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.65).cgColor
        swipeTrailLayer.fillColor = UIColor.clear.cgColor
        swipeTrailLayer.lineWidth = 5
        swipeTrailLayer.lineCap = .round
        swipeTrailLayer.lineJoin = .round
        keyboardStack.layer.addSublayer(swipeTrailLayer)

        let swipePan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipePan(_:)))
        swipePan.maximumNumberOfTouches = 1
        swipePan.cancelsTouchesInView = true
        swipePan.delegate = self
        keyboardStack.addGestureRecognizer(swipePan)

        let pasteIcon = UIImage(systemName: "doc.on.clipboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))?.withRenderingMode(.alwaysTemplate)
        pasteContextButton.setImage(pasteIcon, for: .normal)
        // UI tests + VoiceOver: image-only buttons have no label/id unless set (broke reply-clipboard).
        pasteContextButton.accessibilityIdentifier = "paste-context"
        pasteContextButton.accessibilityLabel = "paste"
        let hasPastedContext = ((try? String(contentsOf: Self.localContextURL(), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        pasteContextButton.tintColor = hasPastedContext ? .systemBlue : .secondaryLabel
        pasteContextButton.backgroundColor = .clear
        pasteContextButton.translatesAutoresizingMaskIntoConstraints = false
        pasteContextButton.addTarget(self, action: #selector(pasteContextFromClipboard), for: .touchUpInside)

        sizeButton.backgroundColor = .clear
        phraseListButton.backgroundColor = .clear
        phraseListButton.tintColor = .secondaryLabel
        phraseListButton.accessibilityIdentifier = "phrase-list-toggle"
        phraseListButton.translatesAutoresizingMaskIntoConstraints = false
        phraseListButton.addTarget(self, action: #selector(togglePhraseListMode), for: .touchUpInside)
        updatePhraseListButtonIcon()

        sizeButton.translatesAutoresizingMaskIntoConstraints = false
        sizeButton.addTarget(self, action: #selector(cycleKeyboardSize), for: .touchUpInside)
        candidateMenuButton.setTitle("\u{2630}", for: .normal)
        candidateMenuButton.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
        candidateMenuButton.accessibilityLabel = "Candidate menu"
        candidateMenuButton.accessibilityIdentifier = "candidate-menu"
        candidateMenuButton.showsMenuAsPrimaryAction = true
        refreshCandidateMenu()
        updateSizeButtonTitle()

        view.addSubview(phraseScrollView)
        view.addSubview(candidateScrollView)
        personaButton.backgroundColor = .clear
        personaButton.setTitleColor(.secondaryLabel, for: .normal)
        personaButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        personaButton.translatesAutoresizingMaskIntoConstraints = false
        personaButton.addTarget(self, action: #selector(cyclePersona), for: .touchUpInside)
        updatePersonaButtonTitle()

        view.addSubview(candidateMenuButton)
        rowDivider.backgroundColor = .separator
        rowDivider.isUserInteractionEnabled = false
        rowDivider.translatesAutoresizingMaskIntoConstraints = false
        rowDivider.isHidden = true
        view.addSubview(rowDivider)
        view.addSubview(keyboardStack)

        let candHeight = candidateScrollView.heightAnchor.constraint(equalToConstant: keyboardSize.candidateHeight)
        // Required, so that when the system gives the keyboard less height than requested (real
        // devices), the key rows shrink a little instead of the suggestion rows collapsing to 0.
        candHeight.priority = .required
        let pTop = candidateScrollView.topAnchor.constraint(equalTo: phraseScrollView.bottomAnchor, constant: 3)
        let targetPhraseHeight: CGFloat = isPhraseListMode ? 132 : 40
        let pHeight = phraseScrollView.heightAnchor.constraint(equalToConstant: targetPhraseHeight)
        pHeight.priority = .required
        let totalHeight = keyboardSize.candidateHeight + keyboardSize.keyboardHeight + 14 + targetPhraseHeight
        let hostView: UIView = inputView ?? view
        let hostHeight = hostView.heightAnchor.constraint(equalToConstant: totalHeight)
        hostHeight.priority = UILayoutPriority(999)
        candidateHeightConstraint = candHeight
        phraseTopConstraint = pTop
        phraseHeightConstraint = pHeight
        keyboardHeightConstraint = hostHeight
        preferredContentSize = CGSize(width: 0, height: totalHeight)

        NSLayoutConstraint.activate([
            hostHeight,
            phraseScrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 3),
            phraseScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            phraseScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            pHeight,

            pTop,
            candidateScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            candidateScrollView.trailingAnchor.constraint(equalTo: personaButton.leadingAnchor, constant: -3),

            personaButton.topAnchor.constraint(equalTo: candidateScrollView.topAnchor),
            personaButton.bottomAnchor.constraint(equalTo: candidateScrollView.bottomAnchor),
            personaButton.trailingAnchor.constraint(equalTo: phraseListButton.leadingAnchor, constant: -3),
            personaButton.widthAnchor.constraint(equalToConstant: 36),
            candHeight,

            candidateMenuButton.centerYAnchor.constraint(equalTo: candidateScrollView.centerYAnchor),
            phraseListButton.heightAnchor.constraint(equalToConstant: 44),
            phraseListButton.trailingAnchor.constraint(equalTo: pasteContextButton.leadingAnchor, constant: -3),
            phraseListButton.widthAnchor.constraint(equalToConstant: 44),

            pasteContextButton.topAnchor.constraint(equalTo: candidateScrollView.topAnchor),
            pasteContextButton.bottomAnchor.constraint(equalTo: candidateScrollView.bottomAnchor),
            pasteContextButton.trailingAnchor.constraint(equalTo: sizeButton.leadingAnchor, constant: -3),
            pasteContextButton.widthAnchor.constraint(equalToConstant: 26),

            sizeButton.topAnchor.constraint(equalTo: candidateScrollView.topAnchor),
            sizeButton.bottomAnchor.constraint(equalTo: candidateScrollView.bottomAnchor),
            sizeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            sizeButton.widthAnchor.constraint(equalToConstant: 26),

            keyboardStack.topAnchor.constraint(equalTo: candidateScrollView.bottomAnchor, constant: 4),
            rowDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            rowDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            rowDivider.centerYAnchor.constraint(equalTo: phraseScrollView.bottomAnchor, constant: 2.5),
            rowDivider.heightAnchor.constraint(equalToConstant: 1.0 / max(UIScreen.main.scale, 1)),
            keyboardStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            keyboardStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            keyboardStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4)
        ])
        if isPhraseListMode {
            attachPhraseStackIfNeeded()
        }
    }

    private func rebuildKeyRows() {
        letterKeyButtons.removeAll()
        keyboardStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if keyboardMode == .emoji {
            let emojiGroups: [[String]] = [
                ["😀", "😂", "🤣", "😊", "😍", "🥰", "😘", "😎", "🤔", "😢", "😭", "😡", "🤯", "🥳", "😴", "🙏"],
                ["👍", "👎", "👏", "🙌", "🤝", "✌️", "🤞", "🫶", "❤️", "🩷", "💔", "🔥", "✨", "⭐", "🎉", "💯"],
                ["✅", "❌", "⚠️", "❓", "❗", "💬", "👀", "🚀", "💡", "☕️", "🍕", "🍺", "🚗", "✈️", "🏠", "💻"]
            ]
            for group in emojiGroups {
                let scroll = UIScrollView()
                scroll.showsHorizontalScrollIndicator = true
                scroll.alwaysBounceHorizontal = true
                let stack = UIStackView()
                stack.axis = .horizontal
                stack.distribution = .fillEqually
                stack.spacing = 6
                stack.translatesAutoresizingMaskIntoConstraints = false
                for emoji in group {
                    let btn = UIButton(type: .custom)
                    btn.setTitle(emoji, for: .normal)
                    btn.titleLabel?.font = UIFont.systemFont(ofSize: keyboardSize.letterFontSize + 4)
                    btn.backgroundColor = UIColor { trait in
                        trait.userInterfaceStyle == .dark ? UIColor(white: 0.30, alpha: 1) : .white
                    }
                    btn.layer.cornerRadius = 5.5
                    btn.accessibilityIdentifier = emoji
                    btn.widthAnchor.constraint(equalToConstant: 38).isActive = true
                    btn.addTarget(self, action: #selector(keyTouchDown(_:)), for: .touchDown)
                    btn.addTarget(self, action: #selector(keyTouchUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
                    btn.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
                scroll.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
                    stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
                    stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                    stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
                    stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
                ])
                keyboardStack.addArrangedSubview(scroll)
            }

            let row3 = UIStackView()
            row3.axis = .horizontal
            row3.distribution = .fill
            row3.spacing = 6
            let abcBtn = makeKeyButton(title: "ABC", rawKey: "ABC")
            let globeBtn = makeKeyButton(title: "🌐", rawKey: "🌐")
            let spaceBtn = makeKeyButton(title: "space", rawKey: "space")
            let delBtn = makeKeyButton(title: "⌫", rawKey: "⌫")
            row3.addArrangedSubview(abcBtn)
            row3.addArrangedSubview(globeBtn)
            row3.addArrangedSubview(spaceBtn)
            row3.addArrangedSubview(delBtn)
            NSLayoutConstraint.activate([
                abcBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.16),
                globeBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.12),
                delBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.16)
            ])
            keyboardStack.addArrangedSubview(row3)
            keyboardStack.layer.addSublayer(swipeTrailLayer)
            return
        }

        let row0Keys: [String]
        let row1Keys: [String]
        let row2MidKeys: [String]
        let row2Left: String
        let row3Left: String

        switch keyboardMode {
        case .letters:
            row0Keys = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
            row1Keys = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
            row2MidKeys = ["z", "x", "c", "v", "b", "n", "m"]
            row2Left = "⇧"
            row3Left = "123"
        case .numbers:
            row0Keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
            row1Keys = ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]
            row2MidKeys = [".", ",", "?", "!", "'"]
            row2Left = "#+="
            row3Left = "ABC"
        case .symbols:
            row0Keys = ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]
            row1Keys = ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"]
            row2MidKeys = [".", ",", "?", "!", "'"]
            row2Left = "123"
            row3Left = "ABC"
        case .emoji:
            return
        }

        // Row 0: 10 equal-width keys
        let row0 = UIStackView()
        row0.axis = .horizontal
        row0.distribution = .fillEqually
        row0.spacing = 6
        for key in row0Keys {
            row0.addArrangedSubview(makeKeyButton(title: keyTitle(key), rawKey: key))
        }
        keyboardStack.addArrangedSubview(row0)

        // Row 1: 9 centered keys in letter mode, 10 equal keys in numbers/symbols mode
        let row1 = UIStackView()
        row1.axis = .horizontal
        row1.distribution = .fillEqually
        row1.spacing = 6
        if keyboardMode == .letters {
            row1.isLayoutMarginsRelativeArrangement = true
            row1.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18)
        }
        for key in row1Keys {
            row1.addArrangedSubview(makeKeyButton(title: keyTitle(key), rawKey: key))
        }
        keyboardStack.addArrangedSubview(row1)

        // Row 2: Left modifier + equal-width middle keys + Backspace
        let row2 = UIStackView()
        row2.axis = .horizontal
        row2.distribution = .fill
        row2.spacing = 10
        let leftMod = makeKeyButton(title: keyTitle(row2Left), rawKey: row2Left)
        let delBtn = makeKeyButton(title: keyTitle("⌫"), rawKey: "⌫")
        let midStack = UIStackView()
        midStack.axis = .horizontal
        midStack.distribution = .fillEqually
        midStack.spacing = 6
        for key in row2MidKeys {
            midStack.addArrangedSubview(makeKeyButton(title: keyTitle(key), rawKey: key))
        }
        row2.addArrangedSubview(leftMod)
        row2.addArrangedSubview(midStack)
        row2.addArrangedSubview(delBtn)
        NSLayoutConstraint.activate([
            leftMod.widthAnchor.constraint(equalTo: row2.widthAnchor, multiplier: 0.13),
            delBtn.widthAnchor.constraint(equalTo: row2.widthAnchor, multiplier: 0.13)
        ])
        keyboardStack.addArrangedSubview(row2)

        // Row 3: 123/ABC, Globe, Emoji, flexible Space bar, Return
        let row3 = UIStackView()
        row3.axis = .horizontal
        row3.distribution = .fill
        row3.spacing = 6
        let modeBtn = makeKeyButton(title: row3Left, rawKey: row3Left)
        let globeBtn = makeKeyButton(title: "🌐", rawKey: "🌐")
        let emojiBtn = makeKeyButton(title: "😀", rawKey: "😀")
        let spaceBtn = makeKeyButton(title: "space", rawKey: "space")
        let returnBtn = makeKeyButton(title: "return", rawKey: "return")
        row3.addArrangedSubview(modeBtn)
        row3.addArrangedSubview(globeBtn)
        row3.addArrangedSubview(emojiBtn)
        row3.addArrangedSubview(spaceBtn)
        row3.addArrangedSubview(returnBtn)
        NSLayoutConstraint.activate([
            modeBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.13),
            globeBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.11),
            emojiBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.11),
            returnBtn.widthAnchor.constraint(equalTo: row3.widthAnchor, multiplier: 0.21)
        ])
        keyboardStack.addArrangedSubview(row3)
        keyboardStack.layer.addSublayer(swipeTrailLayer)
    }

    private func keyTitle(_ key: String) -> String {
        (keyboardMode == .letters && isShifted && key.count == 1) ? key.uppercased() : key
    }

    private func makeKeyButton(title: String, rawKey: String) -> UIButton {
        let btn = UIButton(type: .custom)
        let isUtilityKey = ["⇧", "⌫", "🌐", "😀", "123", "ABC", "#+=", "return"].contains(rawKey)
        let isPrimary = !isUtilityKey
        let isShiftActive = (rawKey == "⇧" && isShifted)

        let symbolName: String?
        switch rawKey {
        case "⇧": symbolName = capsLock ? "capslock.fill" : (isShifted ? "shift.fill" : "shift")
        case "⌫": symbolName = "delete.left"
        case "🌐": symbolName = "globe"
        case "😀": symbolName = "face.smiling"
        default: symbolName = nil
        }

        if let symbolName {
            let config = UIImage.SymbolConfiguration(pointSize: keyboardSize.specialFontSize + 2, weight: .medium)
            let img = UIImage(systemName: symbolName, withConfiguration: config)?.withRenderingMode(.alwaysTemplate)
            btn.setImage(img, for: .normal)
            btn.tintColor = isShiftActive ? .black : .label
        } else {
            let fontSize = ["space", "return", "123", "ABC", "#+="].contains(rawKey)
                ? keyboardSize.specialFontSize
                : keyboardSize.letterFontSize
            let label = UILabel()
            label.text = title
            label.font = UIFont.systemFont(ofSize: fontSize, weight: .regular)
            label.textColor = .label
            label.textAlignment = .center
            label.isUserInteractionEnabled = false
            label.translatesAutoresizingMaskIntoConstraints = false
            btn.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: btn.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -2),
                label.topAnchor.constraint(equalTo: btn.topAnchor),
                label.bottomAnchor.constraint(equalTo: btn.bottomAnchor)
            ])
        }

        btn.backgroundColor = UIColor { trait in
            if isShiftActive {
                return .white
            }
            if isPrimary {
                return trait.userInterfaceStyle == .dark ? UIColor(white: 0.36, alpha: 1) : .white
            } else {
                return trait.userInterfaceStyle == .dark
                    ? UIColor(white: 0.23, alpha: 1)
                    : UIColor(red: 0.68, green: 0.70, blue: 0.74, alpha: 1)
            }
        }
        btn.layer.cornerRadius = 5.5
        btn.layer.shadowColor = UIColor.black.cgColor
        btn.layer.shadowOpacity = 0.28
        btn.layer.shadowOffset = CGSize(width: 0, height: 1)
        btn.layer.shadowRadius = 0
        btn.accessibilityIdentifier = rawKey
        if keyboardMode == .letters && rawKey.count == 1 && rawKey.first?.isLetter == true {
            letterKeyButtons[rawKey] = btn
        }
        btn.addTarget(self, action: #selector(keyTouchDown(_:)), for: .touchDown)
        let touchUpEvents: UIControl.Event = (rawKey == "⌫")
            ? [.touchUpInside, .touchUpOutside, .touchCancel]
            : [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit]
        btn.addTarget(self, action: #selector(keyTouchUp(_:)), for: touchUpEvents)
        btn.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return btn
    }

    @objc private func keyTouchDown(_ sender: UIButton) {
        handledCurrentKeyTouch = false
        sender.alpha = 0.65
        if sender.accessibilityIdentifier == "⌫" {
            isBackspaceHeld = true
            performBackspace()
            backspaceRepeatTask?.cancel()
            backspaceRepeatTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 380_000_000)
                while !Task.isCancelled, self?.isBackspaceHeld == true {
                    self?.performBackspace()
                    try? await Task.sleep(nanoseconds: 75_000_000)
                }
            }
        }
    }

    @objc private func keyTouchUp(_ sender: UIButton) {
        sender.alpha = 1.0
        if sender.accessibilityIdentifier == "⌫" {
            stopBackspaceRepeat()
            updateAutoShift()
        }
    }

    private func stopBackspaceRepeat() {
        isBackspaceHeld = false
        backspaceRepeatTask?.cancel()
        backspaceRepeatTask = nil
    }

    private func performBackspace() {
        lastSwipedWord = nil
        if let ac = lastAutocorrection {
            lastAutocorrection = nil
            let before = ctxBefore()
            if before.hasSuffix(ac.corrected + ac.separator) {
                // Undo the autocorrect: restore exactly what the user typed and stop correcting it.
                for _ in 0..<(ac.corrected.count + ac.separator.count) {
                    proxyDelete()
                }
                proxyInsert(ac.original)
                sharedStore.rejectAutocorrection(original: ac.original)
                lastCommittedWord = nil
                schedulePredictions()
                return
            }
        }
        if let committed = lastCommittedWord {
            let before = ctxBefore()
            if before.hasSuffix(committed) || before.hasSuffix(committed + " ") {
                sharedStore.removeWord(committed)
                lastCommittedWord = nil
            }
        }
        proxyDelete()
        updateAutoShift()   // empty field after deletes must re-enable auto-cap (Yest / sentence start)
        schedulePredictions()
    }

    @objc private func keyTapped(_ sender: UIButton) {
        stopBackspaceRepeat()
        if handledCurrentKeyTouch { return }
        handledCurrentKeyTouch = true
        guard let key = sender.accessibilityIdentifier else { return }

        switch key {
        case "🌐":
            advanceToNextInputMode()
        case "⇧":
            let now = Date()
            if capsLock {
                capsLock = false; isShifted = false
            } else if now.timeIntervalSince(lastShiftTap) < 0.4 {
                capsLock = true; isShifted = true
            } else {
                isShifted.toggle()
            }
            lastShiftTap = now
            rebuildKeyRows()
        case "123":
            keyboardMode = .numbers
            rebuildKeyRows()
        case "#+=":
            keyboardMode = .symbols
            rebuildKeyRows()
        case "ABC":
            keyboardMode = .letters
            rebuildKeyRows()
            updateAutoShift()   // v1.25: re-apply sentence-start shift after returning from 123 / #+=
        case "😀":
            keyboardMode = (keyboardMode == .emoji) ? .letters : .emoji
            rebuildKeyRows()
        case "⌫":
            break
        case "space":
            autoSpaceBefore = nil
            let corrected = applyAutocorrectIfNeeded()
            commitCurrentWord(isReturn: false)
            proxyInsert(" ")
            lastAutocorrection = corrected.map { (original: $0.original, corrected: $0.corrected, separator: " ") }
            updateAutoShift()
            schedulePredictions()
        case "return":
            autoSpaceBefore = nil
            if isSearchField, textDocumentProxy.isSecureTextEntry != true { AppSuggester.shared.recordTyped(ctxBefore() + (textDocumentProxy.documentContextAfterInput ?? "")) }
            // v1.32: remember the text being sent when Return acts as Send, so a host that still reports the
            // old text for a moment after clearing the field cannot resurrect it as stale context/prefix.
            let beforeReturn = ctxBefore()
            if textDocumentProxy.returnKeyType == .send, !beforeReturn.isEmpty { pendingSendText = (beforeReturn, Date()) }
            _ = applyAutocorrectIfNeeded()
            lastAutocorrection = nil
            commitCurrentWord(isReturn: true)
            // Remember what was sent in this conversation so the next phrase builds on it.
            let sentText = (ctxBefore()) + (textDocumentProxy.documentContextAfterInput ?? "")
            SentInConversation.shared.record(sentText)
            proxyInsert("\n")
            updateAutoShift()
            clearCandidates()
            // v1.11: refill the bar (starters / reply phrases) instead of leaving it empty after return.
            schedulePredictions()
        default:
            lastCommittedWord = nil
            lastSwipedWord = nil
            lastAutocorrection = nil
            if keyboardMode == .emoji {
                autoSpaceBefore = nil
                proxyInsert(key)
                schedulePredictions()
                return
            }
            var out = (keyboardMode == .letters && isShifted && key.count == 1) ? key.uppercased() : key
            // Product rule: auto-capitalize at field start / after .?! even if the shift key UI lagged (isShifted false).
            if keyboardMode == .letters, key.count == 1, key.first?.isLetter == true, out == key,
               Self.capitalizeNext(before: ctxBefore(), type: effectiveAutocapType) {
                out = key.uppercased()
            }
            var punctuationCorrection: (original: String, corrected: String)?
            let before = ctxBefore()
            let replacement = CandidateAcceptance.punctuationReplacement(
                out, hasAutoSpace: autoSpaceBefore == before && textDocumentProxy.selectedText == nil,
                before: before, after: textDocumentProxy.documentContextAfterInput ?? "")
            autoSpaceBefore = nil
            if replacement == nil, out.count == 1, "?!.,:;".contains(out) {
                punctuationCorrection = applyAutocorrectIfNeeded()
            }
            if replacement != nil { proxyDelete() }
            proxyInsert(replacement ?? out)
            if let pc = punctuationCorrection {
                lastAutocorrection = (original: pc.original, corrected: pc.corrected, separator: out)
            }
            if isShifted && !capsLock {
                isShifted = false
                rebuildKeyRows()
            }
            if ".!?".contains(out) {
                let context = ctxBefore()
                let raw = replacement != nil && context.hasSuffix(" ") ? String(context.dropLast()) : context
                let withoutLast = raw.hasSuffix(out) ? String(raw.dropLast(out.count)) : raw
                let boundaries = CharacterSet(charactersIn: ".!?\n")
                let completedSentence: String
                if let prevBreak = withoutLast.rangeOfCharacter(from: boundaries, options: .backwards) {
                    completedSentence = String(withoutLast[prevBreak.upperBound...]).trimmingCharacters(in: .whitespaces) + out
                } else {
                    completedSentence = withoutLast.trimmingCharacters(in: .whitespaces) + out
                }
                if learningOK && Self.isCleanSentence(completedSentence) {
                    sharedStore.recordSentence(completedSentence)
                }
            }
            schedulePredictions()
        }
    }

    private func schedulePredictions() {
        debounceTask?.cancel()
        llmTask?.cancel()
        llmTask = nil
        lastLLMQueryKey = ""
        activePinContext = ""
        if textDocumentProxy.isSecureTextEntry == true {
            llmTask?.cancel()
            updateCandidateBar(words: [], phrases: [])
            return
        }
        let rawBefore = ctxBefore()
        if isSearchField, textDocumentProxy.isSecureTextEntry != true, rawBefore.count <= 40, !rawBefore.contains("\n") {
            let hits = AppSuggester.shared.suggest(query: rawBefore, limit: 6)
            if !hits.isEmpty {
                searchApps = true
                searchQuery = rawBefore
                lastSentenceContext = rawBefore; lastWordPrefix = ""
                updateCandidateBar(words: hits, phrases: [])
                return
            }
        }
        searchApps = false
        let hasTrailingSpace = rawBefore.last?.isWhitespace == true || rawBefore.last?.isNewline == true
        let (prevSentences, sentence) = readContext()
        let words = sentence.split(separator: " ").map(String.init)
        let prefix = hasTrailingSpace ? "" : (words.last ?? "")
        let prevWord = hasTrailingSpace ? words.last : (words.count >= 2 ? words[words.count - 2] : nil)

        lastSentenceContext = sentence
        lastWordPrefix = prefix
        let llmQueryKey = "\(sentence)|\(prefix)|\(hasTrailingSpace)"
        if llmQueryKey != lastLLMQueryKey {
            llmTask?.cancel()
            llmTask = nil
            lastLLMQueryKey = ""
        }

        let kbType = textDocumentProxy.keyboardType
        let retType = textDocumentProxy.returnKeyType
        let contentType = textDocumentProxy.textContentType
        let enablesReturn = textDocumentProxy.enablesReturnKeyAutomatically ?? false
        let afterInput = String((textDocumentProxy.documentContextAfterInput ?? "").prefix(240)).trimmingCharacters(in: .whitespacesAndNewlines)
        let fieldHint: String
        if kbType == .webSearch || retType == .search || retType == .google || retType == .yahoo {
            fieldHint = "search lookup query"
        } else if kbType == .emailAddress || contentType == .emailAddress {
            fieldHint = "email follow up details"
        } else if kbType == .URL || contentType == .URL {
            fieldHint = "website link url"
        } else if retType == .send || enablesReturn {
            fieldHint = "chat message reply"
        } else {
            fieldHint = "notes writing body"
        }

        let store = sharedStore
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            if Task.isCancelled { return }
            let (checkerCompletions, checkerGuesses): ([String], [String]) = {
                guard prefix.count >= 2 else { return ([], []) }
                let checker = UITextChecker()
                let query = prefix.lowercased()
                let range = NSRange(location: 0, length: query.utf16.count)
                let completions = query.count >= 3
                    ? (checker.completions(forPartialWordRange: range, in: query, language: "en_US") ?? [])
                    : []
                let guesses = checker.guesses(forWordRange: range, in: query, language: "en_US") ?? []
                return (Array(completions.prefix(10)), Array(guesses.prefix(5)))
            }()
            let sentenceForPhrases = (hasTrailingSpace && !sentence.isEmpty) ? (sentence + " ") : sentence
            let sqliteResults = await Task.detached(priority: .userInitiated) {
                let contextWords = Self.contextWords(matching: prefix)
                let ctxURL = Self.localContextURL()
                var pastedContext = ""
                if let attrs = try? FileManager.default.attributesOfItem(atPath: ctxURL.path),
                   let modDate = attrs[.modificationDate] as? Date,
                   Date().timeIntervalSince(modDate) < 300 {
                    pastedContext = (try? String(contentsOf: ctxURL, encoding: .utf8)) ?? ""
                } else {
                    try? FileManager.default.removeItem(at: ctxURL)
                }
                // Jordan's own recent messages ("Me:" lines) let phrases build on what he already said.
                let ownRecent = SentInConversation.shared.recent().map { "Me: " + $0 }.joined(separator: "\n")
                let nl = String(Character(UnicodeScalar(10))); let labeledPasted = PersonalHistoryStore.labeledReplyContext(pastedContext); let labeledPrev = prevSentences.components(separatedBy: .newlines).filter { (s: String) in !s.isEmpty }.map { (l: String) -> String in (l.hasPrefix("Me:") || l.hasPrefix("Them:")) ? l : "Me: " + l }.joined(separator: nl); let fieldLine = fieldHint.isEmpty ? "" : "[field: " + fieldHint + "]"; let conversationCtx = [fieldLine, ownRecent, labeledPrev, afterInput, labeledPasted].filter { !$0.isEmpty }.joined(separator: "\n")
                let effectivePrevWord: String? = {
                    guard prefix.isEmpty, let pw = prevWord, !pw.isEmpty else { return prevWord }
                    if let fixed = store.typoCorrection(for: pw) { return fixed }
                    if !store.isKnownWord(pw), let fuzzy = store.fuzzyWordMatches(for: pw, limit: 1).first {
                        return fuzzy
                    }
                    return pw
                }()
                let typoFix = !prefix.isEmpty ? store.typoCorrection(for: prefix, isPartial: true) : nil
                let isKnown = !prefix.isEmpty && typoFix == nil && store.isKnownWord(prefix)
                // Context with finished typos fixed, so the autocorrected word drives next-word picks
                // even if the text proxy has not caught up with the correction yet.
                let ctxPhrases = store.correctedContext(sentenceForPhrases)
                let multiWordNext = prefix.isEmpty ? PersonalHistoryStore.contextualNextWords(for: ctxPhrases) : []
                let wordMatches = store.prefixMatches(prefix: prefix, previousWord: effectivePrevWord, limit: 6, includeUncensoredFallback: false, contextBefore: ctxPhrases)
                let uncensoredFallback = (!isKnown && prefix.count >= 3) ? PersonalHistoryStore.uncensoredPrefixMatches(prefix: prefix, limit: 4) : []
                let fuzzyMatches = (!isKnown && prefix.count >= 2) ? store.fuzzyWordMatches(for: prefix, limit: 4) : []
                // Generic fillers only at the start of a sentence; after a word, only words that fit.
                let trimmedForFallback = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
                let atSentenceStart = trimmedForFallback.isEmpty || ".!?".contains(trimmedForFallback.last!)
                let fallbackWords = atSentenceStart ? store.topWords(limit: 10) : []
                let sentenceMatches = store.sentenceMatches(startingWith: ctxPhrases, conversationContext: conversationCtx, limit: 6)
                // Echo the typed letters only when they are a finished real word, not a fragment ("th").
                let knownExact = (isKnown && !hasTrailingSpace && store.shouldEchoTypedWord(prefix)) ? [prefix] : []
                let typoList = typoFix.map { [$0] } ?? []
                return (typoList + knownExact + multiWordNext + contextWords, wordMatches, fuzzyMatches, uncensoredFallback, fallbackWords, sentenceMatches, conversationCtx, pastedContext, isKnown, typoFix != nil, !multiWordNext.isEmpty)
            }.value
            if Task.isCancelled { return }
            let contextText = sqliteResults.6
            let keepCapital = prefix.first?.isUppercase == true || (prefix.isEmpty && (self?.isShifted == true)) || (prefix.isEmpty && SentenceCapitalization.shouldCapitalize(context: sentence, requireSeparator: false))
            func matchCase(_ word: String) -> String {
                let lower = word.lowercased()
                // A word he typed before keeps his exact casing (Maple, WhatsApp, +84900, emails).
                if let own = store.casedDisplay(lower) {
                    if own == own.lowercased(), keepCapital, let f = own.first { return f.uppercased() + own.dropFirst() }
                    return own
                }
                if lower == "i" || lower.hasPrefix("i'") {
                    return "I" + lower.dropFirst()
                }
                if SentenceCapitalization.isURLOrEmail(lower) { return lower }
        if keepCapital, let first = lower.first {
                    return first.uppercased() + lower.dropFirst()
                }
                return lower
            }
            let nonHyphenCompletions = checkerCompletions.filter { !$0.contains("-") }
            let filteredCompletions = nonHyphenCompletions.isEmpty ? checkerCompletions : nonHyphenCompletions
            let nonHyphenGuesses = checkerGuesses.filter { !$0.contains("-") }
            let filteredGuesses = nonHyphenGuesses.isEmpty ? checkerGuesses : nonHyphenGuesses
            var primarySeen = Set<String>()
            var primaryPool: [String]
            if sqliteResults.9 {
                primaryPool = (sqliteResults.0 + sqliteResults.2 + filteredGuesses + sqliteResults.1 + filteredCompletions)
                    .map(matchCase)
                    .filter { primarySeen.insert($0.lowercased()).inserted }
            } else {
                primaryPool = (sqliteResults.0 + sqliteResults.1 + filteredCompletions)
                    .map(matchCase)
                    .filter { primarySeen.insert($0.lowercased()).inserted }
            }
            let ultraHighFreq: Set<String> = ["the", "and", "for", "you", "that", "this", "with", "have", "are", "not"]
            if !sqliteResults.8 && prefix.count >= 2 && prefix.count <= 3, let topFuzzy = sqliteResults.2.first {
                let cased = matchCase(topFuzzy)
                if primarySeen.insert(cased.lowercased()).inserted {
                    let insertIdx = ultraHighFreq.contains(cased.lowercased()) ? 0 : min(2, primaryPool.count)
                    primaryPool.insert(cased, at: insertIdx)
                }
            }
            if !sqliteResults.8 && primaryPool.count < 3 {
                let corrections = (sqliteResults.2 + filteredGuesses)
                    .map(matchCase)
                    .filter { primarySeen.insert($0.lowercased()).inserted }
                primaryPool.append(contentsOf: corrections)
            }
            if !sqliteResults.8 && primaryPool.count < 3 {
                let uncensored = sqliteResults.3
                    .map(matchCase)
                    .filter { primarySeen.insert($0.lowercased()).inserted }
                primaryPool.append(contentsOf: uncensored)
            }
            let lowerPrefix = prefix.lowercased()
            let haveSet: Set<String> = ["have", "has", "had", "haven't", "hasn't", "hadn't", "i've", "you've", "we've", "they've"]
            let prevLower = (prevWord ?? "").lowercased()
            primaryPool = primaryPool.enumerated().sorted { a, b in
                func score(_ item: (offset: Int, element: String)) -> Int {
                    let w = item.element.lowercased()
                    var s = max(0, 30 - item.offset * 3)
                    if !lowerPrefix.isEmpty && w == lowerPrefix { s += 24 }
                    if haveSet.contains(prevLower) && (w.hasSuffix("ed") || w == "been" || w == "done" || w == "gone" || w == "seen" || w == "read" || w == "run" || w == "forgotten") { s += 35 }
                    return s
                }
                let sa = score(a), sb = score(b)
                return sa != sb ? sa > sb : a.offset < b.offset
            }.map { $0.element }
            let extraFallback = sqliteResults.4
                .map(matchCase)
                .filter { primarySeen.insert($0.lowercased()).inserted }
            // After a space, never offer the word just typed again, or a look-alike of it
            // ("quiet " -> "quiet"/"quite").
            func echoesPrev(_ w: String) -> Bool {
                guard prefix.isEmpty, !prevLower.isEmpty else { return false }
                let lw = w.lowercased()
                return lw == prevLower || (lw.count == prevLower.count && lw.sorted() == prevLower.sorted())
            }
            // Learn once: words he typed before rank first (prefix completions, or the word he used after this one last time).
            let ownPicks = store.userWordPicks(prefix: prefix, previousWord: prevWord, limit: 3).map(matchCase)
            var ownSeen = Set(ownPicks.map { $0.lowercased() })
            primaryPool = ownPicks + primaryPool.filter { ownSeen.insert($0.lowercased()).inserted }
            // Round 10: what he usually writes after these words (his sentences, 3/2/1 words of context) goes first.
            let ctxPicks = store.contextNextWordsScored(sentence)
                .filter { lowerPrefix.isEmpty ? $0.strong : ($0.word.lowercased().hasPrefix(lowerPrefix) && $0.word.lowercased() != lowerPrefix) }
                .prefix(2).map { matchCase($0.word) }
            if !ctxPicks.isEmpty {
                var ctxSeen = Set(ctxPicks.map { $0.lowercased() })
                primaryPool = ctxPicks + primaryPool.filter { ctxSeen.insert($0.lowercased()).inserted }
            }
            // 1.2: what he typed in the last 3 days (any app): topic words first on a 2+ letter prefix, "the Play store" after to/the.
            let topic = store.recentTopic(prefix: prefix, previousWord: prevWord)
            if !topic.words.isEmpty {
                var tSeen = Set<String>()
                // 1.3: the top pick stays; his recent topic word comes second (same as the Mac).
                primaryPool = (Array(primaryPool.prefix(1)) + topic.words.map { matchCase($0) } + Array(primaryPool.dropFirst(1))).filter { tSeen.insert($0.lowercased()).inserted }
            }
            if let ing = PersonalHistoryStore.ingPick(words: primaryPool, prefix: prefix, previousWord: prevWord) {
                var iSeen = Set<String>()
                let at = PersonalHistoryStore.ingSlot(primaryPool)
                primaryPool = (Array(primaryPool.prefix(at)) + [matchCase(ing)] + Array(primaryPool.dropFirst(at))).filter { iSeen.insert($0.lowercased()).inserted }
            }
            if !prefix.isEmpty { primaryPool = primaryPool.filter { !store.isLearnedSlip($0) } }
            primaryPool = store.numberAgreeHis(primaryPool, context: sentence, prefix: prefix)
            var uniqueWords = Array((primaryPool + extraFallback).filter { !echoesPrev($0) }.prefix(12))
            // Mid-word: only words that complete the typed letters (or the correction of a typo); no
            // look-alikes such as "which" for "quicly", and never a misspelled word.
            if !prefix.isEmpty {
                let lp = prefix.lowercased()
                let fix = (store.typoCorrection(for: lp) ?? store.typoCorrection(for: lp, isPartial: true))?.lowercased()
                uniqueWords = uniqueWords.filter { w in
                    let lw = w.lowercased()
                    if let f = fix, lw == f { return true }
                    if lw == lp { return fix == nil || fix == lp }
                    return lw.hasPrefix(lp) && store.isPresentableWord(lw)
                }
            }
            // Never empty: pad to at least 3 words with a guess (starters, completions, closest matches).
            let trimmedNow = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let beforeTypedWord = prefix.isEmpty ? sentence : String(sentence.dropLast(prefix.count))
            let atStart = beforeTypedWord.trimmingCharacters(in: .whitespaces).isEmpty ||
                ".!?".contains(beforeTypedWord.last ?? " ")
            let guessedWords = store.guessWords(prefix: prefix, previousWord: prevWord ?? "", atStart: trimmedNow.isEmpty || ".!?".contains(trimmedNow.last!),
                                                have: Array(uniqueWords.prefix(3)), count: 3)
            var seenW = Set<String>()
            uniqueWords = (guessedWords.map(matchCase) + uniqueWords).filter { seenW.insert($0.lowercased()).inserted }.prefix(12).map { $0 }
            // Only complete real (or learned) words: never a typed fragment ("qui", "th") or misspelling ("quicly").
            uniqueWords = uniqueWords.filter { store.isShowablePill($0, typedPrefix: prefix) }
            // 1.5: nearby-key slips ("gjr" -> "the"). First when nothing completes the letters exactly; otherwise after the top 3.
            if prefix.count >= 2, !store.isKnownWord(prefix) || prefix.count == 2,
               let nb = store.neighborTypoMatches(typed: prefix, previousWord: prevWord, limit: 1).first,
               store.isShowablePill(nb, typedPrefix: prefix) {
                let lpN = prefix.lowercased()
                // Only common words or his own count as real completions ("oswald" does not); 2 letters that
                // start common words ("bi" -> big, bill) get no correction.
                let hasExact = uniqueWords.contains { $0.lowercased().hasPrefix(lpN) && $0.lowercased() != lpN && store.isStrongWord($0) }
                if !(hasExact && prefix.count == 2) {
                    uniqueWords.removeAll { $0.caseInsensitiveCompare(nb) == .orderedSame }
                    uniqueWords.insert(matchCase(nb), at: hasExact ? min(3, uniqueWords.count) : 0)
                }
            }
            if uniqueWords.isEmpty { uniqueWords = ["the", "a", "to"] }
            uniqueWords = store.refineWordRow(uniqueWords, prefix: prefix, sentence: sentence)   // 1.8: same word-row cleanup as the Mac
            uniqueWords = store.withLiteralAndPossessives(uniqueWords, prefix: prefix)
            uniqueWords = store.preferCommonPrefixOrder(uniqueWords, prefix: prefix)   // 1.10: after literal/'s so quite stays first completion
            // Empty field: lead with starters (I / Hi / Thanks ...), not words learned mid-sentence.
            if trimmedNow.isEmpty {
                var seenS = Set<String>()
                uniqueWords = (PersonalHistoryStore.starterWords + uniqueWords).filter { seenS.insert($0.lowercased()).inserted }.prefix(12).map { $0 }
            }
            let recalled: [String] = ((self?.learningOK ?? false) && !trimmedNow.isEmpty) ? (store.recalledSentence(startingWith: sentence).map { [$0] }?.filter { $0.split(separator: " ").count >= 2 } ?? []) : []
            let hasConversation = !sqliteResults.7.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !prevSentences.isEmpty
            // Phrase pills must fit the context and the word being typed; no generic filler. Showing
            // none is better than showing a bad one.
            let rawPhrases = sqliteResults.5.filter { primarySeen.insert($0.lowercased()).inserted }
            var uniquePhrases = Self.relevantPhrases(
                rawPhrases,
                sentence: sentence, hasTrailingSpace: hasTrailingSpace, prefix: prefix, previousWord: prevLower,
                topWords: Array(uniqueWords.prefix(6)), hasConversation: hasConversation, store: store, contextText: contextText)
            // Round 9: phrases built from the top word pills; his own sentences stay first.
            let extPhrases = store.extendWordsToPhrases(words: Array(uniqueWords.prefix(3)), prefix: prefix,
                                                        exclude: uniquePhrases + recalled, limit: 3, context: sentence)
            if uniquePhrases.isEmpty, extPhrases.isEmpty,
               let g = store.guessPhrase(candidates: rawPhrases, sentence: sentence, hasTrailingSpace: hasTrailingSpace, prefix: prefix,
                                         previousWord: hasTrailingSpace ? prevLower : "", topWords: Array(uniqueWords.prefix(6))) {
                uniquePhrases = [g]
            }
            // Phrase pills are 2+ words (a lone word such as "jordan" belongs in the word row).
            uniquePhrases = recalled + uniquePhrases.filter { store.isShowablePill($0, typedPrefix: prefix) && $0.split(separator: " ").count >= 2 }
            if trimmedNow.isEmpty && !hasConversation {
                // Empty field with nothing to reply to: only his own / starter sentences, no keyword templates
                // such as "Notes on quiet:".
                uniquePhrases = uniquePhrases.filter { store.ownSentenceExists($0) }
            }
            do {
                let historyOwn = uniquePhrases.filter { store.ownSentenceExists($0) }
                let ownSet = Set(historyOwn.map { $0.lowercased() })
                // Round 10: no odd chains ("I live in a lot", "that you") among the non-own phrases.
                let rest = uniquePhrases.filter { !ownSet.contains($0.lowercased()) && !recalled.contains($0) }
                    .compactMap { store.naturalPrefix($0) }
                var seenP = Set<String>()
                func pkey(_ x: String) -> String { x.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }
                var merged = (recalled + topic.phrases + historyOwn + extPhrases + rest).filter { seenP.insert(pkey($0)).inserted }
                merged = merged.filter { p in !merged.contains { q in q.count > p.count && q.lowercased().hasPrefix(p.lowercased() + " ") } }
                do { let fctx = prefix.isEmpty ? sentence : String(sentence.dropLast(prefix.count)); merged = merged.filter { recalled.contains($0) || store.ownFragmentOK(context: fctx, phrase: $0) } }
                uniquePhrases = merged
            }
            do {
                // 1.5: the phrase row extends the words currently suggested.
                let actx = prefix.isEmpty ? sentence : String(sentence.dropLast(prefix.count))
                let al = store.alignPhrases(words: uniqueWords, phrases: uniquePhrases, prefix: prefix, context: actx, recalled: recalled)
                uniqueWords = al.words
                uniquePhrases = Array(al.phrases.prefix(5))
            }
            // Literal + 's must survive alignPhrases (otherwise Yesterday's disappears).
            uniqueWords = store.withLiteralAndPossessives(uniqueWords, prefix: prefix)
            if !prefix.isEmpty { uniqueWords = store.moreCompletions(uniqueWords, prefix: prefix) }
            if !prefix.isEmpty { uniqueWords = store.preferCommonPrefixOrder(uniqueWords, prefix: prefix) }
        if !prefix.isEmpty {
            uniqueWords = PersonalHistoryStore.pinContextPick(uniqueWords, prefix: prefix, context: contextText, atStart: atStart)
        }
            uniqueWords = store.numberAgreeHis(uniqueWords, context: sentence, prefix: prefix)
            let typoCompletions = store.typoPrefixFallback(prefix: prefix, existing: uniqueWords)
            if !typoCompletions.isEmpty { uniqueWords = typoCompletions.map(matchCase) }
            // 1.7: answer the other person's latest message (copied / share-extension context). The extension can't read the chat UI.
            if self?.learningOK == true, let incoming = PersonalHistoryStore.latestIncomingMessage(context: contextText, ownRecent: SentInConversation.shared.recent(), typed: sentence) {
                let replies = store.replySuggestions(to: incoming)
                let replyNow: [String] = trimmedNow.isEmpty ? replies
                    : (prefix.isEmpty ? replies.compactMap { PersonalHistoryStore.replyContinuation($0, typed: sentence) } : [])
                if !replyNow.isEmpty {
                    var seenR = Set<String>()
                    uniquePhrases = Array((replyNow + uniquePhrases).filter { seenR.insert($0.lowercased()).inserted }.prefix(3))
                }
            }
            // v1.25: empty field with nothing to reply to: never show a remembered one-off sentence from his history
            // (it repeated "Where is the coconut oil for the body" in every empty chat). Phrase row keeps only the
            // version pill; the word row still shows starters (I / Hi / The ...).
            if trimmedNow.isEmpty && !hasConversation { uniquePhrases = [] }
            let agreementContext = prefix.isEmpty ? sentence : String(sentence.dropLast(prefix.count))
            let shownPhrases = uniquePhrases.filter { PersonalHistoryStore.numberAgreementOK(context: agreementContext, phrase: $0) }
            if Task.isCancelled { return }
            await MainActor.run {
                // v1.2: drop a stale result (the text changed while this one was computed).
                guard let me = self, me.viewIfLoaded?.window != nil, me.lastSentenceContext == sentence, me.lastWordPrefix == prefix else { return }   // 1.4: keyboard already gone -> touching the text proxy crashes
                me.activePinContext = contextText
                let starters = trimmedNow.isEmpty ? PersonalHistoryStore.greetingStarters(
                    hour: Calendar.current.component(.hour, from: Date()),
                    hasContext: hasConversation || !afterInput.isEmpty,
                    secure: me.textDocumentProxy.isSecureTextEntry == true) : []
                me.updateCandidateBar(words: starters.isEmpty ? uniqueWords : starters, phrases: Array(shownPhrases.prefix(5)))
            }

            #if canImport(FoundationModels)
            if #available(iOS 26.0, *) {
                let convCtx = contextText
                let hasPasted = !sqliteResults.7.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let shouldQueryLLM = (hasTrailingSpace && !sentence.isEmpty) || sentence.count >= 4 || (sentence.isEmpty && (hasPasted || !prevSentences.isEmpty))
                let alreadyRunningSame = await MainActor.run { () -> Bool in
                    guard let me = self else { return true }
                    if me.lastLLMQueryKey == llmQueryKey && me.llmTask != nil { return true }
                    me.lastLLMQueryKey = llmQueryKey
                    return false
                }
                if shouldQueryLLM && !alreadyRunningSame && !(RemoteLLM.shared.isEnabled && sentence.isEmpty && hasPasted) {
                    self?.llmTask = Task.detached(priority: .userInitiated) { [weak self] in
                        try? await Task.sleep(nanoseconds: 140_000_000)
                        if Task.isCancelled { return }
                        let t0 = Date()
                        let llmPhrases = await Self.generateAppleModelCompletions(
                            sentence: sentence,
                            hasTrailingSpace: hasTrailingSpace,
                            prefix: prefix,
                            conversationContext: convCtx
                        )
                        let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)
                        if Task.isCancelled { return }
                        let phraseCtx = prefix.isEmpty ? sentence : String(sentence.dropLast(prefix.count))
                        let gatedPhrases: [String] = llmPhrases.compactMap { rawLine in
                            let line = store.normalizeMidSentenceCasing(context: phraseCtx, phrase: rawLine)
                            if store.llmPhraseIsValid(context: phraseCtx, phrase: line, prefix: prefix) { return line }
                            if let exp = store.expandSingleWordLLM(line, context: phraseCtx, prefix: prefix) {
                                return store.normalizeMidSentenceCasing(context: phraseCtx, phrase: exp)
                            }
                            return nil
                        }
                        if !llmPhrases.isEmpty {
                            UserDefaults.standard.set("ok raw=\(llmPhrases.count) kept=\(gatedPhrases.count) ms=\(elapsedMs)", forKey: "phraseModelStatus")
                        }
                        if gatedPhrases.isEmpty { return }
                        await MainActor.run { [weak self] in
                            guard let self, !Task.isCancelled, self.viewIfLoaded?.window != nil,
                                  self.lastSentenceContext == sentence, self.lastWordPrefix == prefix,
                                  self.activePinContext == convCtx,
                                  (self.textDocumentProxy.documentContextAfterInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == afterInput,
                                  ((try? String(contentsOf: Self.localContextURL(), encoding: .utf8)) ?? "") == sqliteResults.7,
                                  sqliteResults.7.isEmpty || Self.hasFreshPastedContext() else { return }
                            var updatedWords = uniqueWords
                            if hasTrailingSpace, updatedWords.count < 3, let firstWord = gatedPhrases.first?.split(separator: " ").first.map(String.init) {
                                let cleanWord = firstWord.trimmingCharacters(in: .punctuationCharacters)
                                if !cleanWord.isEmpty && store.isShowablePill(cleanWord, typedPrefix: prefix) && !updatedWords.contains(where: { $0.caseInsensitiveCompare(cleanWord) == .orderedSame }) {
                                    updatedWords.append(cleanWord)
                                }
                            }
                            let priority = uniquePhrases.filter { recalled.contains($0) || $0.hasPrefix("ⓘ") }
                            let rulesOK = uniquePhrases.filter {
                                !priority.contains($0) && store.phraseContinuesContext(context: phraseCtx, phrase: $0, trustLead: true)
                            }
                            let mergedPhrases = PersonalHistoryStore.dedupeNearDuplicatePhrases(priority + Array(gatedPhrases.prefix(2)) + rulesOK, limit: 3)
                                .filter { PersonalHistoryStore.numberAgreementOK(context: phraseCtx, phrase: $0) }
                            self.updateCandidateBar(words: Array(updatedWords.prefix(12)), phrases: mergedPhrases)
                        }
                    }
                }
            }
            #endif
        }
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private nonisolated static func generateAppleModelCompletions(
        sentence: String,
        hasTrailingSpace: Bool,
        prefix: String,
        conversationContext: String
    ) async -> [String] {
        switch SystemLanguageModel.default.availability {
        case .available: break
        case .unavailable(let reason):
            let why: String
            switch reason {
            case .appleIntelligenceNotEnabled: why = "turn on Apple Intelligence in Settings"
            case .modelNotReady: why = "Apple model still downloading"
            case .deviceNotEligible: why = "this iPhone has no Apple model"
            @unknown default: why = "Apple model unavailable"
            }
            UserDefaults.standard.set("unavailable: " + why, forKey: "phraseModelStatus")
            return []
        }
        let cleanSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions: String
        let prompt: String
        let style = "Style: short, direct, plain everyday English, no emoji, no assistant talk. Prefer 2-5 words."
        let low = cleanSentence.lowercased()
        let isConfirm = low.hasPrefix("yes, correct") || low.hasPrefix("yes, exactly") || low.hasPrefix("that's what") || low.hasPrefix("thats what")
        let tail = cleanSentence.split(separator: " ").suffix(8).joined(separator: " ")
        if cleanSentence.isEmpty {
            instructions = """
            You write reply suggestions for a messaging keyboard. Given a conversation, answer the last Them: line with exactly 3 distinct short replies, with the most obvious answer first. Never invent amounts, facts, or commitments. Rules: reply in the language and terse style of the Me: lines when present (English when Me: writes English to a Thai-speaking Them:), not necessarily the language of the last incoming message; lines labeled Translator: are a translation bot, not a speaker, so use them only to understand Them: and never copy their style or treat them as the user; include a short terse option such as Ok or Yes, exactly when it fits; never invent commitments, prices, or amounts not in the conversation; sound like a real person texting, casual and warm, matching the user's tone; answer questions directly; make the 3 replies meaningfully different (for example agree, decline politely, ask a follow-up) when that fits; never invent facts, times, prices, places, or commitments that are not in the conversation — if unsure, ask a clarifying question instead; each reply is at most 10 words, usually one complete grammatically correct sentence, but a short acknowledgement like Ok or Yes, exactly is allowed; no numbering, no quotes, no labels, no explanations — one reply per line, nothing else.
            Example conversation:
            Them: Are we still meeting tomorrow?
            Replies:
            Is tomorrow still good?
            Can we choose another time?
            What time were you thinking?
            """
            prompt = "Conversation:" + String(Character(UnicodeScalar(10))) + conversationContext + String(Character(UnicodeScalar(10))) + "My draft so far: \"" + cleanSentence + "\"" + String(Character(UnicodeScalar(10))) + "Write my 3 reply suggestions now."
        } else if isConfirm {
            instructions = "Continue a confirmation. " + style + " Prefer continuations like that's what I meant / that's right. Output ONLY remaining words (2-6), one per line, do not repeat typed text."
            prompt = "Text so far: \(cleanSentence)\nContinue:"
        } else if hasTrailingSpace {
            let incomingLine = conversationContext.split(whereSeparator: { $0.isNewline }).last.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            let incomingPrefix = incomingLine.isEmpty ? "" : "Their message: \(String(incomingLine.prefix(160)))\n"
            instructions = "Continue the user's unfinished English sentence mid-sentence with the next 2 to 5 grammatical words. Start lowercase unless a proper noun or I. Finish a complete natural phrase; never end on a dangling article, preposition, or possessive like 'the', 'a', 'with', 'of', 'at', 'for'. Do not start a new sentence or question, and do not repeat words. Only output the next words, one option per line (up to 3 options). No quotes, no numbering, no markdown, no explanations. " + style + " Do not repeat any words from the prompt."
            prompt = incomingPrefix + "Continue: \"\(tail) \""
        } else {
            let incomingLine = conversationContext.split(whereSeparator: { $0.isNewline }).last.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            let incomingPrefix = incomingLine.isEmpty ? "" : "Their message: \(String(incomingLine.prefix(160)))\n"
            let beforePrefix = tail.lowercased().hasSuffix(prefix.lowercased())
                ? String(tail.dropLast(prefix.count)).trimmingCharacters(in: .whitespaces)
                : tail
            let prevW = beforePrefix.split(separator: " ").last.map(String.init)
            let hints = PersonalHistoryStore.shared.prefixMatches(prefix: prefix, previousWord: prevW, limit: 6)
                .filter { w in
                    let lw = w.lowercased()
                    return lw.hasPrefix(prefix.lowercased()) && lw.count > prefix.count
                        && w.allSatisfy({ $0.isLetter || $0 == "'" })
                }
                .prefix(3)
            let hintStr = hints.isEmpty ? "" : " Likely words starting with '\(prefix)': \(hints.joined(separator: ", "))."
            instructions = "Complete the unfinished word at the end of the sentence (starting with '\(prefix)') into a real English word, then add 1 to 3 more natural words. Each line must start with the full completed word (never the fragment '\(prefix)' alone). Output 3 short options, one per line. No quotes, no numbering, no markdown, no explanations. " + style
            prompt = incomingPrefix + "Unfinished sentence: \(beforePrefix) \(prefix)...\(hintStr)\nComplete from '\(prefix)':"
        }
        do {
            let session = LanguageModelSession(instructions: instructions)
            let options = GenerationOptions(temperature: cleanSentence.isEmpty ? 0.6 : 0.3, maximumResponseTokens: cleanSentence.isEmpty ? 120 : 48)
            let response = try await session.respond(to: prompt, options: options)
            if Task.isCancelled { return [] }
            var results = PersonalHistoryStore.cleanLLMLines(response.content, sentence: sentence, prefix: hasTrailingSpace ? "" : prefix)
            if cleanSentence.isEmpty, !conversationContext.isEmpty {
                let cleaned = results.compactMap { PersonalHistoryStore.cleanModelReply($0, to: conversationContext) }
                if !cleaned.isEmpty { results = cleaned }
            }
            if results.isEmpty {
                UserDefaults.standard.set("ok raw=0 kept=0 ms=0", forKey: "phraseModelStatus")
            }
            return results
        } catch is CancellationError {
            return []
        } catch {
            if !Task.isCancelled {
                UserDefaults.standard.set("error: \(error.localizedDescription)", forKey: "phraseModelStatus")
            }
            return []
        }
    }
    #endif

    private func updateCandidateBar(words wordsIn: [String], phrases phrasesIn: [String], requestCloud: Bool = true) {
        phraseBarWords = wordsIn
        phraseBarInput = phrasesIn
        refreshSecureLLMFlag()
        let typedPrefix: String = {
            let before = (textDocumentProxy.documentContextBeforeInput ?? "")
            if before.hasSuffix(" ") || before.isEmpty { return "" }
            return String(before.split(separator: " ", omittingEmptySubsequences: false).last ?? "")
        }()
        var words = textDocumentProxy.isSecureTextEntry == true ? [] : (typedPrefix.isEmpty ? wordsIn : sharedStore.withLiteralAndPossessives(wordsIn, prefix: typedPrefix))
        if !typedPrefix.isEmpty, textDocumentProxy.isSecureTextEntry != true { words = sharedStore.moreCompletions(words, prefix: typedPrefix) }
        if !typedPrefix.isEmpty, textDocumentProxy.isSecureTextEntry != true { words = sharedStore.preferCommonPrefixOrder(words, prefix: typedPrefix) }
        if !typedPrefix.isEmpty, !searchApps, textDocumentProxy.isSecureTextEntry != true {
            let before = lastSentenceContext.lowercased().hasSuffix(typedPrefix.lowercased())
                ? String(lastSentenceContext.dropLast(typedPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                : lastSentenceContext.trimmingCharacters(in: .whitespacesAndNewlines)
            let atStart = before.isEmpty || before.last.map { ".!?".contains($0) } == true
            words = PersonalHistoryStore.pinContextPick(words, prefix: typedPrefix, context: activePinContext, atStart: atStart)
        }
        let secure = textDocumentProxy.isSecureTextEntry == true
        var phrases = secure ? [] : phrasesIn
        let textBefore = textDocumentProxy.documentContextBeforeInput ?? ""
        let completionContext = typedPrefix.isEmpty || !textBefore.lowercased().hasSuffix(typedPrefix.lowercased())
            ? textBefore : String(textBefore.dropLast(typedPrefix.count))
        phrases = PersonalHistoryStore.dedupeNearDuplicatePhrases(phrases.compactMap { phrase in
            guard phrase.contains(" ") else { return phrase }
            return PersonalHistoryStore.completionPhrase(phrase, context: completionContext)
        }, limit: 3)
        // 1.10: "Yes, correct," -> "that's what I meant" even without a copied message.
        let confEndsPunct = (textDocumentProxy.documentContextBeforeInput ?? "").last.map { ",.;:!?".contains($0) } ?? false
        if typedPrefix.isEmpty || confEndsPunct, textDocumentProxy.isSecureTextEntry != true {
            let conf = PersonalHistoryStore.confirmationContinuations(sentence: readContext().currentSentence + " ")
            if !conf.isEmpty { var sc = Set<String>(); phrases = Array((conf + phrases).filter { sc.insert($0.lowercased()).inserted }.prefix(3)) }
        }
        let isAction = phrasesIn.contains {
            $0.hasPrefix("Enable Allow Full Access") || $0.hasPrefix("Copy a message first") ||
            $0 == "Use copied context" || $0 == "Dismiss copied context"
        }
        currentRankedSentences = []
        rankedListSentences = [:]
        if !secure && !searchApps && !isAction {
            currentRankedSentences = sharedStore.phrasePromptSentences(sentence: lastSentenceContext, prefix: lastWordPrefix, allowPersonal: true)
            let ranked = currentRankedSentences.map {
                PersonalHistoryStore.rankedPhraseDisplay($0, context: completionContext)
            }
            var seen = Set(ranked.map { $0.lowercased() })
            phrases = ranked + phrases.filter { seen.insert($0.lowercased()).inserted }
        }
        // 1.10: optional HTTP LLM endpoint (TemkarKeyLLMEndpoint). Instant local bar first; late answer only if still current.
        // Apple FoundationModels is already queried above; this is for a local/server OpenAI-compatible endpoint.
        if requestCloud, typedPrefix.isEmpty, textDocumentProxy.isSecureTextEntry != true, RemoteLLM.shared.isEnabled {
            let sent = readContext().currentSentence
            let snapshot = lastSentenceContext
            let ctxURL = Self.localContextURL()
            var incoming: String? = nil
            if let attrs = try? FileManager.default.attributesOfItem(atPath: ctxURL.path),
               let mod = attrs[.modificationDate] as? Date, Date().timeIntervalSince(mod) < 300 {
                incoming = (try? String(contentsOf: ctxURL, encoding: .utf8))
            }
            let hadIncoming = PersonalHistoryStore.latestIncomingMessage(context: incoming ?? "") != nil
            let incomingSnapshot = incoming
        let contextSnapshot = activePinContext
            let afterSnapshot = textDocumentProxy.documentContextAfterInput ?? ""
            let basePhrases = phrases
            let baseWords = words
            if !sent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hadIncoming {
              RemoteLLM.shared.suggest(sentence: sent, incoming: incoming) { [weak self] llm in
                guard let self, !llm.isEmpty else { return }
                DispatchQueue.main.async {
                    guard self.viewIfLoaded?.window != nil, self.textDocumentProxy.isSecureTextEntry != true,
                          self.lastSentenceContext == snapshot, self.lastWordPrefix.isEmpty,
                          self.activePinContext == contextSnapshot,
                          (self.textDocumentProxy.documentContextAfterInput ?? "") == afterSnapshot,
                          !hadIncoming || Self.hasFreshPastedContext(),
                          (try? String(contentsOf: ctxURL, encoding: .utf8)) == incomingSnapshot else { return }
                    let ctx = sent
                    // v1.25: an empty field with no copied message gets no generated phrases either.
                    if ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !hadIncoming { return }
                    let ok = llm.map { (p: String) in self.sharedStore.normalizeMidSentenceCasing(context: ctx, phrase: p) }.filter { (p: String) in self.sharedStore.llmPhraseIsValid(context: ctx, phrase: p, prefix: "") && (ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || self.sharedStore.phraseContinuesContext(context: ctx, phrase: p, trustLead: false)) }
                    guard !ok.isEmpty else { return }
                    var sc = Set<String>()
                    let ph = Array((ok + basePhrases).filter { sc.insert($0.lowercased()).inserted }.prefix(3))
                    if ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ok.count < 3 { return }
                    self.updateCandidateBar(words: baseWords, phrases: ph, requestCloud: false)
                  }
                }
            }
        }
        // Empty field: also show which build this is (same stamp on every platform) in a spare phrase slot.
        let beforeText = (ctxBefore()).trimmingCharacters(in: .whitespacesAndNewlines)
        if beforeText.isEmpty, !phrases.contains(where: { $0.hasPrefix("ⓘ") }) {
            phrases.append("ⓘ TemkarKeys v" + ((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"))
        }
        if isPhraseListMode && !secure && !searchApps && !isAction {
            let all = sharedStore.phrasePromptSentences(sentence: lastSentenceContext, prefix: lastWordPrefix, allowPersonal: true, limit: .max)
            var seen = Set(phrases.map { $0.lowercased() })
            for full in all {
                let display = PersonalHistoryStore.rankedPhraseDisplay(full, context: completionContext)
                if seen.insert(display.lowercased()).inserted {
                    rankedListSentences[phrases.count] = full
                    phrases.append(display)
                }
            }
        }
        if allWordCandidates != words { expandedWordMore = false }
        allWordCandidates = words
        // 1.8: literal + 3 completions stay visible before the chevron.
        let typedNowForCollapse: String = {
            let before = (textDocumentProxy.documentContextBeforeInput ?? "")
            if before.hasSuffix(" ") || before.isEmpty { return "" }
            return String(before.split(separator: " ", omittingEmptySubsequences: false).last ?? "")
        }()
        let hasLit = !typedNowForCollapse.isEmpty && words.first == typedNowForCollapse
        let collapseN = 5
        let collapsed = (!expandedWordMore && words.count > collapseN) ? Array(words.prefix(collapseN)) : words
        currentCandidates = collapsed
        currentPhrases = phrases
        candidateButtons.forEach { $0.removeFromSuperview() }
        candidateButtons.removeAll()
        phrasePillButtons.forEach { $0.removeFromSuperview() }
        phrasePillButtons.removeAll()
        phraseStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        candidateScrollView.setContentOffset(.zero, animated: false)
        phraseScrollView.setContentOffset(.zero, animated: false)

        let wordFont = UIFont.systemFont(ofSize: keyboardSize.suggestionFontSize, weight: .regular)
        let typedNow: String = {
            let before = (textDocumentProxy.documentContextBeforeInput ?? "")
            if before.hasSuffix(" ") || before.isEmpty { return "" }
            return String(before.split(separator: " ", omittingEmptySubsequences: false).last ?? "")
        }()
        wordSeparators.forEach { $0.removeFromSuperview() }
        wordSeparators.removeAll()
        literalHighlightViews.removeAll()
        for (idx, item) in collapsed.enumerated() {
            let btn = NativeBarButton(frame: .zero)
            let isLit = !typedNow.isEmpty && item == typedNow
            btn.backgroundColor = .clear
            if isLit {
                // Mobile literal-typed first slot: soft native rounded highlight (like iOS "Yest").
                let hl = UIView()
                hl.isUserInteractionEnabled = false
                hl.backgroundColor = UIColor { trait in
                    trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 1, alpha: 0.92)
                }
                hl.layer.cornerRadius = 6
                hl.layer.cornerCurve = .continuous
                btn.insertSubview(hl, at: 0)
                literalHighlightViews[idx] = hl
            }
            btn.tag = idx
            btn.addTarget(self, action: #selector(candidateTapped(_:)), for: .touchUpInside)
            btn.accessibilityLabel = item  // VoiceOver (and UI tests) read the suggestion
            btn.accessibilityIdentifier = isLit ? "literal-typed" : "word-\(idx)"

            let label = UILabel()
            label.text = item
            label.font = UIFont.systemFont(ofSize: keyboardSize.suggestionFontSize, weight: isLit ? .medium : .regular)
            label.textColor = .label
            label.textAlignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.isUserInteractionEnabled = false
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            btn.addSubview(label)

            candidateScrollView.addSubview(btn)
            candidateButtons.append(btn)
        }
        if collapsed.count > 1 || words.count > collapseN {
            for _ in 0..<max(0, collapsed.count - 1) + (words.count > collapseN ? 1 : 0) {
                let sep = Self.makeHairline(vertical: true)
                candidateScrollView.addSubview(sep)
                wordSeparators.append(sep)
            }
        }
        if words.count > collapseN {
            let chev = UIButton(type: .system)
            let chevCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            chev.setImage(UIImage(systemName: expandedWordMore ? "chevron.left" : "chevron.right", withConfiguration: chevCfg), for: .normal)
            chev.tintColor = .secondaryLabel
            chev.backgroundColor = .clear
            chev.accessibilityLabel = expandedWordMore ? "collapse-words" : "expand-words"
            chev.accessibilityIdentifier = "word-chevron"
            chev.tag = 9001
            chev.addTarget(self, action: #selector(wordChevronTapped), for: .touchUpInside)
            candidateScrollView.addSubview(chev)
            candidateButtons.append(chev)
        }
        layoutCandidateButtons()

        let hasPhrases = !phrases.isEmpty
        phraseScrollView.isHidden = false
        phraseScrollView.alpha = hasPhrases ? 1.0 : 0.0
        phraseScrollView.alwaysBounceHorizontal = !isPhraseListMode
        phraseScrollView.alwaysBounceVertical = isPhraseListMode
        phraseScrollView.showsVerticalScrollIndicator = isPhraseListMode
        if isPhraseListMode {
            attachPhraseStackIfNeeded()
            phraseStack.isHidden = false
            phraseStack.axis = .vertical
            phraseStack.spacing = 2
            phraseStackHeightConstraint?.isActive = false
            phraseStackWidthConstraint?.isActive = true
        } else {
            phraseStackWidthConstraint?.isActive = false
            phraseStackHeightConstraint?.isActive = false
            phraseStack.removeFromSuperview()
        }

        let targetPhraseHeight: CGFloat = isPhraseListMode ? 132 : 40
        phraseTopConstraint?.constant = 3
        phraseHeightConstraint?.constant = targetPhraseHeight
        let total = keyboardSize.candidateHeight + keyboardSize.keyboardHeight + 14 + targetPhraseHeight
        let hostView: UIView = inputView ?? view
        if keyboardHeightConstraint?.constant != total {
            keyboardHeightConstraint?.constant = total
            preferredContentSize = CGSize(width: 0, height: total)
            hostView.invalidateIntrinsicContentSize()
            hostView.setNeedsUpdateConstraints()
        }

        phraseSeparators.forEach { $0.removeFromSuperview() }
        phraseSeparators.removeAll()
        if isPhraseListMode {
            for (idx, phrase) in phrases.enumerated() {
                var config = UIButton.Configuration.plain()
                config.title = phrase
                config.baseForegroundColor = .label
                config.baseBackgroundColor = .clear
                config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
                config.cornerStyle = .fixed
                config.titleLineBreakMode = .byWordWrapping
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                    var outgoing = incoming
                    outgoing.font = UIFont.systemFont(ofSize: self.keyboardSize.phraseFontSize + 0.5, weight: .medium)
                    return outgoing
                }
                let btn = UIButton(configuration: config)
                btn.contentHorizontalAlignment = .leading
                btn.tag = idx
                btn.addTarget(self, action: #selector(phraseTapped(_:)), for: .touchUpInside)
                btn.accessibilityLabel = phrase
                phraseStack.addArrangedSubview(btn)
                if idx < phrases.count - 1 {
                    let sep = Self.makeHairline(vertical: false)
                    sep.heightAnchor.constraint(equalToConstant: hairlineThickness).isActive = true
                    phraseStack.addArrangedSubview(sep)
                }
            }
        } else {
            let phraseFont = UIFont.systemFont(ofSize: keyboardSize.phraseFontSize, weight: .regular)
            for (idx, phrase) in phrases.enumerated() {
                let btn = NativeBarButton(frame: .zero)
                btn.backgroundColor = .clear
                btn.tag = idx
                btn.addTarget(self, action: #selector(phraseTapped(_:)), for: .touchUpInside)
                btn.accessibilityLabel = phrase

                let label = UILabel()
                label.text = phrase
                label.font = phraseFont
                label.textColor = .label
                label.textAlignment = .center
                label.lineBreakMode = .byTruncatingTail
                label.clipsToBounds = true
                label.isUserInteractionEnabled = false
                btn.addSubview(label)

                phraseScrollView.addSubview(btn)
                phrasePillButtons.append(btn)
            }
            for _ in 0..<max(0, phrases.count - 1) {
                let sep = Self.makeHairline(vertical: true)
                phraseScrollView.addSubview(sep)
                phraseSeparators.append(sep)
            }
        }
        rowDivider.isHidden = phrases.isEmpty
        hostView.setNeedsLayout()
        hostView.layoutIfNeeded()
        phraseScrollView.setContentOffset(.zero, animated: false)
        layoutCandidateButtons()
        layoutPhraseButtons()
    }

    private func attachPhraseStackIfNeeded() {
        if phraseStack.superview !== phraseScrollView {
            phraseScrollView.addSubview(phraseStack)
            let w = phraseStack.widthAnchor.constraint(equalTo: phraseScrollView.frameLayoutGuide.widthAnchor)
            let h = phraseStack.heightAnchor.constraint(equalTo: phraseScrollView.frameLayoutGuide.heightAnchor)
            phraseStackWidthConstraint = w
            phraseStackHeightConstraint = h
            NSLayoutConstraint.activate([
                phraseStack.topAnchor.constraint(equalTo: phraseScrollView.contentLayoutGuide.topAnchor),
                phraseStack.bottomAnchor.constraint(equalTo: phraseScrollView.contentLayoutGuide.bottomAnchor),
                phraseStack.leadingAnchor.constraint(equalTo: phraseScrollView.contentLayoutGuide.leadingAnchor),
                phraseStack.trailingAnchor.constraint(equalTo: phraseScrollView.contentLayoutGuide.trailingAnchor)
            ])
        }
    }

    private func layoutPhraseButtons() {
        guard !isPhraseListMode else { return }
        let height = phraseScrollView.bounds.height > 4 ? phraseScrollView.bounds.height : 32
        let phraseFont = UIFont.systemFont(ofSize: keyboardSize.phraseFontSize, weight: .regular)
        let t = hairlineThickness
        let sepH = floor(height * 0.55)
        let sepY = floor((height - sepH) / 2)
        var x: CGFloat = 0
        for (idx, btn) in phrasePillButtons.enumerated() {
            let phrase = idx < currentPhrases.count ? currentPhrases[idx] : ""
            let textWidth = (phrase as NSString).size(withAttributes: [.font: phraseFont]).width
            let itemWidth = min(max(56, ceil(textWidth) + 18), max(120, phraseScrollView.bounds.width * 0.42))
            btn.frame = CGRect(x: x, y: 0, width: itemWidth, height: height)
            if let label = btn.subviews.first(where: { $0 is UILabel }) as? UILabel {
                label.frame = btn.bounds.insetBy(dx: 6, dy: 0)
            }
            x += itemWidth
            if idx < phraseSeparators.count {
                let sep = phraseSeparators[idx]
                sep.frame = CGRect(x: x, y: sepY, width: t, height: sepH)
                phraseScrollView.bringSubviewToFront(sep)
                x += t
            }
        }
        phraseScrollView.contentSize = CGSize(width: max(0, x), height: height)
        phraseScrollView.showsHorizontalScrollIndicator = x > phraseScrollView.bounds.width
        if x > phraseScrollView.bounds.width { phraseScrollView.flashScrollIndicators() }
    }

    private func layoutCandidateButtons() {
        let height = candidateScrollView.bounds.height > 4 ? candidateScrollView.bounds.height : keyboardSize.candidateHeight
        let wordFont = UIFont.systemFont(ofSize: keyboardSize.suggestionFontSize, weight: .regular)
        let t = hairlineThickness
        let sepH = floor(height * 0.55)
        let sepY = floor((height - sepH) / 2)
        let avail = candidateScrollView.bounds.width
        let hasChevron = candidateButtons.contains { $0.tag == 9001 }
        let wordBtns = candidateButtons.filter { $0.tag != 9001 }
        let chevW: CGFloat = hasChevron ? 34 : 0

        // Natural widths
        var natural: [CGFloat] = []
        for (idx, btn) in wordBtns.enumerated() {
            let title = idx < currentCandidates.count ? currentCandidates[idx] : ""
            let f = (btn.subviews.first(where: { $0 is UILabel }) as? UILabel)?.font ?? wordFont
            let textWidth = (title as NSString).size(withAttributes: [.font: f]).width
            // v1.22: slot hugs the word; ~11 pt each side so neighbouring words sit ~22-24 pt apart (Apple-like).
            natural.append(ceil(textWidth) + 22)
        }
        let sepsW = CGFloat(wordSeparators.count) * t
        let naturalTotal = natural.reduce(0, +) + sepsW + chevW
        // v1.22: never stretch slots across the row; lay words left to right with fixed gaps.
        let widths = natural
        _ = (avail, naturalTotal)
        var x: CGFloat = 0
        var sepIdx = 0
        for (idx, btn) in candidateButtons.enumerated() {
            if btn.tag == 9001 {
                if sepIdx < wordSeparators.count {
                    let sep = wordSeparators[sepIdx]; sepIdx += 1
                    sep.frame = CGRect(x: x, y: sepY, width: t, height: sepH)
                    candidateScrollView.bringSubviewToFront(sep)
                    x += t
                }
                btn.frame = CGRect(x: x, y: 0, width: chevW, height: height)
                x += chevW
                continue
            }
            let wIdx = wordBtns.firstIndex(of: btn) ?? 0
            let w = wIdx < widths.count ? widths[wIdx] : 44
            btn.frame = CGRect(x: x, y: 0, width: w, height: height)
            if let label = btn.subviews.first(where: { $0 is UILabel }) as? UILabel {
                label.frame = btn.bounds.insetBy(dx: 3, dy: 0)
            }
            if let hl = literalHighlightViews[btn.tag] {
                let lw = ((hl.superview === btn ? (btn.subviews.first(where: { $0 is UILabel }) as? UILabel)?.text : nil) ?? "") as NSString
                let tw = lw.size(withAttributes: [.font: wordFont]).width
                let hw = min(w, max(tw + 14, 28))
                hl.frame = CGRect(x: floor((w - hw) / 2), y: 3, width: hw, height: height - 6)
            }
            x += w
            let isLastWord = wIdx == wordBtns.count - 1
            if !(isLastWord && !hasChevron), sepIdx < wordSeparators.count {
                let sep = wordSeparators[sepIdx]; sepIdx += 1
                sep.frame = CGRect(x: x, y: sepY, width: t, height: sepH)
                candidateScrollView.bringSubviewToFront(sep)
                x += t
            }
        }
        candidateScrollView.contentSize = CGSize(width: max(x, 0), height: height)
    }

    private func clearCandidates() {
        currentCandidates = []
        currentPhrases = []
        currentRankedSentences = []
        rankedListSentences = [:]
        phraseBarWords = []
        phraseBarInput = []
        candidateButtons.forEach { $0.removeFromSuperview() }
        candidateButtons.removeAll()
        phrasePillButtons.forEach { $0.removeFromSuperview() }
        phrasePillButtons.removeAll()
        wordSeparators.forEach { $0.removeFromSuperview() }
        wordSeparators.removeAll()
        phraseSeparators.forEach { $0.removeFromSuperview() }
        phraseSeparators.removeAll()
        literalHighlightViews.removeAll()
        rowDivider.isHidden = true
        candidateScrollView.contentSize = .zero
        phraseScrollView.contentSize = .zero
        phraseStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        phraseScrollView.isHidden = false
        phraseScrollView.alpha = 0.0
        let targetPhraseHeight: CGFloat = isPhraseListMode ? 132 : 40
        phraseTopConstraint?.constant = 3
        phraseHeightConstraint?.constant = targetPhraseHeight
        let total = keyboardSize.candidateHeight + keyboardSize.keyboardHeight + 14 + targetPhraseHeight
        if keyboardHeightConstraint?.constant != total {
            keyboardHeightConstraint?.constant = total
            preferredContentSize = CGSize(width: 0, height: total)
            (inputView ?? view).invalidateIntrinsicContentSize()
        }
    }

    @objc private func phraseTapped(_ sender: UIButton) {
        guard sender.tag < currentPhrases.count else { return }
        let phrase = currentPhrases[sender.tag]
        if phrase.hasPrefix("Enable Allow Full Access") || phrase.hasPrefix("Copy a message first") || phrase.hasPrefix("ⓘ") {
            return
        }
        if phrase == "Use copied context" { UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: "copiedContextChangeCount"); pasteContextFromClipboard(); return }
        if phrase == "Dismiss copied context" { UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: "copiedContextChangeCount"); schedulePredictions(); return }
        let ranked = sender.tag < currentRankedSentences.count ? currentRankedSentences[sender.tag] : rankedListSentences[sender.tag]
        if let full = ranked {
            let raw = ctxBefore()
            let sentence = !lastSentenceContext.isEmpty && raw.last?.isWhitespace == true
                ? lastSentenceContext + " " : lastSentenceContext
            let after = textDocumentProxy.documentContextAfterInput ?? ""
            let plan = CandidateAcceptance.phrasePlan(selected: full, sentence: sentence, nextIsSpace: CandidateAcceptance.nextIsSeparator(after.first))
            guard !plan.insert.isEmpty else { return }
            proxyInsert(plan.insert)
            if learningOK { sharedStore.markGenerated(full, context: lastSentenceContext) }
            lastWordPrefix = ""
            lastSwipedWord = nil
            lastCommittedWord = nil
            updateAutoShift()
            schedulePredictions()
            return
        }
        insertCandidate(phrase)
    }

    @objc private func wordChevronTapped() {
        expandedWordMore.toggle()
        updateCandidateBar(words: allWordCandidates, phrases: currentPhrases)
    }

    @objc private func candidateTapped(_ sender: UIButton) {
        guard sender.tag < currentCandidates.count else { return }
        insertCandidate(currentCandidates[sender.tag])
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard keyboardMode == .letters else { return false }
        let pt = gestureRecognizer.location(in: keyboardStack)
        return letterKeyButtons.values.contains { btn in
            btn.convert(btn.bounds, to: keyboardStack).contains(pt)
        }
    }

    @objc private func handleSwipePan(_ gesture: UIPanGestureRecognizer) {
        guard keyboardMode == .letters else { return }
        let pt = gesture.location(in: keyboardStack)
        switch gesture.state {
        case .began:
            swipePoints = [pt]
            swipedKeys = []
            recordSwipedKey(at: pt)
            updateSwipeTrail()
        case .changed:
            swipePoints.append(pt)
            recordSwipedKey(at: pt)
            updateSwipeTrail()
        case .ended:
            let keys = swipedKeys.joined()
            resetSwipeVisuals()
            guard keys.count >= 2 else { return }
            let wasShifted = isShifted || shouldAutoCapitalize()   // v1.25: sentence start even if the shift UI lagged
            let matches = sharedStore.swipeMatches(keys: keys, limit: 8)
            guard !matches.isEmpty else { return }
            let formatted = matches.map { word -> String in
                let lower = word.lowercased()
                if lower == "i" || lower.hasPrefix("i'") { return "I" + lower.dropFirst() }
                if wasShifted, let first = lower.first { return first.uppercased() + lower.dropFirst() }
                return lower
            }
            let best = formatted[0]
            let raw = ctxBefore()
            if let last = raw.last, !last.isWhitespace && !last.isNewline {
                proxyInsert(" ")
            }
            proxyInsert(best + " ")
            lastCommittedWord = best
            lastSwipedWord = best
            lastWordPrefix = ""
            if isShifted && !capsLock {
                isShifted = false
                rebuildKeyRows()
            }
            let (_, sentence) = readContext()
            let words = sentence.split(separator: " ").map(String.init)
            let prev = words.count >= 2 ? words[words.count - 2] : ""
            sharedStore.recordWord(best, previousWord: prev)
            updateAutoShift()
            updateCandidateBar(words: formatted, phrases: currentPhrases)
        default:
            resetSwipeVisuals()
        }
    }

    private func recordSwipedKey(at point: CGPoint) {
        for (key, btn) in letterKeyButtons {
            let rect = btn.convert(btn.bounds, to: keyboardStack)
            if rect.contains(point) {
                if swipedKeys.last != key {
                    swipedKeys.append(key)
                    btn.alpha = 0.65
                }
                return
            }
        }
    }

    private func updateSwipeTrail() {
        guard swipePoints.count >= 2 else {
            swipeTrailLayer.path = nil
            return
        }
        let path = UIBezierPath()
        path.move(to: swipePoints[0])
        for p in swipePoints.dropFirst() {
            path.addLine(to: p)
        }
        swipeTrailLayer.path = path.cgPath
    }

    private func resetSwipeVisuals() {
        swipeTrailLayer.path = nil
        swipePoints.removeAll()
        swipedKeys.removeAll()
        for btn in letterKeyButtons.values {
            btn.alpha = 1.0
        }
    }

    private func insertCandidate(_ selected: String) {
        autoSpaceBefore = nil
        lastAutocorrection = nil
        if searchApps {
            for _ in 0..<searchQuery.count { proxyDelete() }
            proxyInsert(selected)
            AppSuggester.shared.recordPick(selected)
            lastCommittedWord = nil; lastWordPrefix = ""; lastSwipedWord = nil
            schedulePredictions()
            return
        }
        let raw = ctxBefore()
        if selected.contains(" ") && (raw.hasSuffix(selected) || raw.hasSuffix(selected + " ")) {
            return
        }

        let typedSentence = lastSentenceContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if PersonalHistoryStore.isVerbFrameRepair(typed: raw, selected: selected) { let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines); let lastTwo = trimmedRaw.split(separator: " ").suffix(2); let deleteCount = (raw.count - trimmedRaw.count) + lastTwo.map { $0.count }.reduce(0, +) + 1; for _ in 0..<deleteCount { textDocumentProxy.deleteBackward() } } else if selected.contains(" "), typedSentence.split(separator: " ").count >= 2,
           selected.count > typedSentence.count, selected.lowercased().hasPrefix(typedSentence.lowercased()) {
            // Full-sentence recall: replace everything typed so far with the remembered sentence.
            let trailing = raw.count - raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression).count
            for _ in 0..<(typedSentence.count + trailing) { proxyDelete() }
        } else if !lastWordPrefix.isEmpty {
            for _ in 0..<lastWordPrefix.count {
                proxyDelete()
            }
        } else if !selected.contains(" "), let swiped = lastSwipedWord, raw.hasSuffix(swiped + " ") {
            for _ in 0..<(swiped.count + 1) {
                proxyDelete()
            }
        }
        let baseBefore = ctxBefore()
        let capSelected = sentenceCased(selected, before: baseBefore)
        proxyInsert(capSelected)

        lastWordPrefix = ""
        lastSwipedWord = nil
        lastCommittedWord = selected.contains(" ") ? nil : selected

        let afterCursor = textDocumentProxy.documentContextAfterInput ?? ""
        let nextIsSpace = afterCursor.first?.isWhitespace == true || afterCursor.first?.isNewline == true
        if !selected.hasSuffix(" ") && !nextIsSpace {
            proxyInsert(" ")
            autoSpaceBefore = ctxBefore()
        }

        if !learningOK {
            // secure field: learn nothing
        } else if selected.contains(" ") {
            sharedStore.markGenerated(selected, context: lastSentenceContext)  // not his typed words: never learned as his sentence
        } else {
            let words = lastSentenceContext.split(separator: " ").map(String.init)
            let prev = words.count >= 2 ? words[words.count - 2] : ""
            // 1.8: accepting the literal typed fragment does not learn it.
            let typedFrag: String = {
                let before = textDocumentProxy.documentContextBeforeInput ?? ""
                if before.isEmpty || before.hasSuffix(" ") { return "" }
                return String(before.split(separator: " ", omittingEmptySubsequences: false).last ?? "")
            }()
            if selected != typedFrag || sharedStore.isPresentableWord(selected) {
                sharedStore.recordWord(selected, previousWord: prev)
            }

        }
        updateAutoShift()
        schedulePredictions()
    }

    // MARK: - Round 11: auto-capitalization like the stock keyboard
    /// What we typed in the last moments, ahead of what the host app reports (documentContextBeforeInput lags
    /// behind our own insertText, so shift was computed from stale text and the capital was missed).
    private var shadowBefore: (text: String, at: Date)?
    private var autoSpaceBefore: String?
    private var capsLock = false
    private var lastShiftTap = Date.distantPast

    /// v1.32: text that was in the field when Return/Send was pressed (chat fields only).
    private var pendingSendText: (text: String, at: Date)?

    private func ctxBefore() -> String {
        var proxy = textDocumentProxy.documentContextBeforeInput ?? ""
        if let ps = pendingSendText {
            let sent = ps.text
            if Date().timeIntervalSince(ps.at) > 3.0 {
                pendingSendText = nil
            } else if proxy.isEmpty {
                pendingSendText = nil
                shadowBefore = nil
            } else if proxy == sent {
                // v1.36: the same short text typed again after Send ("Oh") equals the sent text. If we typed it
                // after the Send (shadow written after the Send, equal to the proxy), it is new typing.
                if let sh = shadowBefore, sh.at > ps.at, sh.text == proxy, !sh.text.hasSuffix("\n") {
                    pendingSendText = nil
                } else {
                    // The host has not cleared the sent message yet: treat the field as empty.
                    return ""
                }
            } else if proxy.hasPrefix(sent), proxy.count > sent.count {
                let rest = String(proxy.dropFirst(sent.count))
                if rest.hasPrefix("\n") {
                    pendingSendText = nil   // Return inserted a newline: same field, keep the text
                } else {
                    return rest             // new typing already appended after the stale sent text
                }
            } else {
                pendingSendText = nil
            }
        }
        if let sh = shadowBefore {
            let age = Date().timeIntervalSince(sh.at)
            if proxy.isEmpty {
                // v1.36: the host reports an empty context but still says the field has text, and nothing follows
                // the cursor: the field was not cleared, so keep what we typed.
                if proxyStillHasOurText(sh) { return sh.text }
                // v1.32: a shadow that ends with the newline Return inserted is never host lag for new typing;
                // an empty proxy then means the field was cleared (Send).
                if sh.text.hasSuffix("\n") { return proxy }
                // v1.25: an empty proxy right after our own insert is host lag, so trust the shadow only briefly.
                // After Send / clearing the field the proxy is empty for good; the old 0.8 s shadow kept the sent
                // text and the next message started lowercase with stale suggestions.
                if age < 0.15, !sh.text.isEmpty { return sh.text }
                return proxy
            }
            if age < 0.8 { return sh.text }
        }
        return proxy
    }
    /// v1.36: empty documentContextBeforeInput while the field still has text and the cursor is at its end.
    private func proxyStillHasOurText(_ sh: (text: String, at: Date)) -> Bool {
        !sh.text.isEmpty && !sh.text.hasSuffix("\n") && textDocumentProxy.hasText
            && (textDocumentProxy.documentContextAfterInput ?? "").isEmpty
    }

    private func proxyInsert(_ text: String) {
        autoSpaceBefore = nil
        let base = ctxBefore()
        pendingSendText = nil   // v1.36: our own edit after Send is new typing (e.g. "Oh" typed again)
        textDocumentProxy.insertText(text)
        shadowBefore = (String((base + text).suffix(600)), Date())
    }
    private func proxyDelete() {
        autoSpaceBefore = nil
        let base = ctxBefore()
        let hadSelection = textDocumentProxy.selectedText != nil
        textDocumentProxy.deleteBackward()
        shadowBefore = hadSelection ? nil : (String(base.dropLast()), Date())
    }

    /// Whether the next typed letter should be a capital, from the text before the cursor and the field's setting.
    /// 1.9: many host apps report autocapitalizationType = .none (or nil) for ordinary message/notes fields, which
    /// left the iPhone typing lowercase at sentence starts. Treat .none/nil as .sentences unless the field is a URL,
    /// email, web search, or secure field, where capitals would be wrong.
    private var effectiveAutocapType: UITextAutocapitalizationType {
        Self.effectiveAutocap(type: textDocumentProxy.autocapitalizationType, keyboardType: textDocumentProxy.keyboardType,
                              secure: textDocumentProxy.isSecureTextEntry == true)
    }
    static func effectiveAutocap(type: UITextAutocapitalizationType?, keyboardType: UIKeyboardType?, secure: Bool) -> UITextAutocapitalizationType {
        if secure { return .none }
        // v1.25: .twitter is used by chat/social message boxes, so it keeps sentence auto-cap.
        if let k = keyboardType, [.URL, .emailAddress, .webSearch].contains(k) { return type == .none || type == nil ? .none : type! }
        guard let t = type, t != .none else { return .sentences }
        return t
    }

    static func capitalizeNext(before raw: String, type: UITextAutocapitalizationType) -> Bool {
        switch type {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return raw.isEmpty || raw.last?.isWhitespace == true || raw.last?.isNewline == true
        default: // .sentences
            if raw.isEmpty || raw.last == "\n" { return true }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return true }
            let hasTrailingSpace = raw.last?.isWhitespace == true || raw.last?.isNewline == true
            if hasTrailingSpace {
                // ". " "! " "? " (also after a closing quote or bracket: '." ')
                let core = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"')]}\u{201D}\u{2019}"))
                if let lastChar = core.last, ".!?".contains(lastChar) { return true }
            }
            return false
        }
    }

    private func shouldAutoCapitalize() -> Bool {
        if capsLock { return true }
        return Self.capitalizeNext(before: ctxBefore(), type: effectiveAutocapType)
    }

    private func updateAutoShift() {
        if capsLock { if !isShifted { isShifted = true; if !isBackspaceHeld { rebuildKeyRows() } }; return }
        let next = shouldAutoCapitalize()
        if next != isShifted {
            isShifted = next
            // While backspace is held, skip rebuild (keys flash); still keep isShifted correct for the next letter.
            if !isBackspaceHeld { rebuildKeyRows() }
        }
    }

    /// A phrase or word inserted at a sentence start gets a capital first letter, unless the first word keeps a learned
    /// casing of its own ("iPhone", "eBay", "WhatsApp").
    private func sentenceCased(_ text: String, before: String) -> String { let finished = Self.finishedSentence(text, before: before, autocap: effectiveAutocapType); if finished != text { return finished }; return sentenceCasedCapitalOnly(text, before: before) }; private static func finishedSentence(_ text: String, before: String, autocap: UITextAutocapitalizationType) -> String { guard autocap != .none else { return text }; let trimmedBefore = before.trimmingCharacters(in: .whitespacesAndNewlines); let atStart = trimmedBefore.isEmpty || ".!?".contains(trimmedBefore.last ?? " "); guard atStart else { return text }; var s = text.trimmingCharacters(in: .whitespacesAndNewlines); guard s.contains(" ") else { return text }; while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }; for p in [".", ",", "!", "?", ";", ":"] { s = s.replacingOccurrences(of: " " + p, with: p) }; s = s.replacingOccurrences(of: " i ", with: " I ").replacingOccurrences(of: " i'", with: " I'"); if s.hasPrefix("i ") { s = "I" + s.dropFirst() }; if let f = s.first, f.isLowercase { s = f.uppercased() + s.dropFirst() }; if let last = s.last, !".!?".contains(last) { let firstWord = s.split(separator: " ").first.map { (w: Substring) in String(w).lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""; let q: Set<String> = ["what", "when", "where", "why", "how", "can", "could", "would", "do", "does", "is", "are", "who", "which", "will", "should", "did", "have", "has"]; s += q.contains(firstWord) ? "?" : "." }; return s }; private func sentenceCasedCapitalOnly(_ text: String, before: String) -> String {
        guard Self.capitalizeNext(before: before, type: effectiveAutocapType),
              let first = text.first, first.isLowercase else { return text }
        let firstWord = text.split(separator: " ").first.map(String.init) ?? text
        let bare = firstWord.trimmingCharacters(in: .punctuationCharacters)
        if let own = sharedStore.casedDisplay(bare.lowercased()), own.dropFirst().contains(where: { $0.isUppercase }), own.first?.isLowercase == true { return text }
        if bare.dropFirst().contains(where: { $0.isUppercase }) { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func hasFreshPastedContext() -> Bool {
        let url = localContextURL()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mod = attrs[.modificationDate] as? Date, Date().timeIntervalSince(mod) < 300 else { return false }
        return !(((try? String(contentsOf: url, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func readContext() -> (previousSentences: String, currentSentence: String) {
        let raw = ctxBefore()
        let boundaries = CharacterSet(charactersIn: ".!?\n")
        if let lastBreak = raw.rangeOfCharacter(from: boundaries, options: .backwards) {
            let prev = String(raw[..<lastBreak.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let curr = String(raw[lastBreak.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (String(prev.suffix(320)), curr)
        }
        return ("", raw.trimmingCharacters(in: .whitespaces))
    }

    private static func isValidWord(_ rawWord: String) -> Bool {
        let clean = rawWord.trimmingCharacters(in: .punctuationCharacters)
        return clean.count >= 2 && clean.allSatisfy { $0.isLetter || $0 == "'" || $0 == "-" }
    }

    private static func isCleanSentence(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(separator: " ").map(String.init)
        // Learn once: whole sentences are kept verbatim (digits, +, emails, addresses included).
        return words.count >= 2 && words.count <= 60 && trimmed.count <= 500
    }

    /// Autocorrect on commit: if the word just typed is a misspelling with a high-confidence fix,
    /// replace it in the text field. Returns what was replaced so backspace can undo it.
    private func applyAutocorrectIfNeeded() -> (original: String, corrected: String)? {
        func dbg(_ c: String) { UserDefaults.standard.set(c, forKey: "acReason") }
        guard !isSearchField else { dbg("S"); return nil }   // never autocorrect app names / searches
        guard keyboardMode == .letters || keyboardMode == .numbers || keyboardMode == .symbols else { dbg("A"); return nil }
        let before = ctxBefore()
        guard let lastChar = before.last, lastChar.isLetter else { dbg("B:" + String(before.count)); return nil }
        var word = ""
        for ch in before.reversed() {
            if ch.isLetter || ch == "'" || ch == "’" { word.insert(ch, at: word.startIndex) } else { break }
        }
        let head = before.dropLast(word.count)
        if let prevChar = head.last, !(prevChar.isWhitespace || "\"(“".contains(prevChar)) { dbg("D"); return nil }
        // v1.25: standalone "i" and lowercase i-contractions ("i'm", "i'll", "i've", "i'd") become "I" / "I'm" ...
        let iLower = word.replacingOccurrences(of: "’", with: "'")
        if word.first == "i", ["i", "i'm", "i'll", "i've", "i'd"].contains(iLower) {
            let replacement = "I" + word.dropFirst()
            for _ in 0..<word.count { proxyDelete() }
            proxyInsert(replacement)
            return (original: word, corrected: replacement)
        }
        guard word.count >= 2, !word.contains("'"), !word.contains("’"), word.allSatisfy({ $0.isASCII }) else { dbg("C"); return nil }
        if word.count > 1 && word == word.uppercased() { dbg("E"); return nil }
        let brand = sharedStore.brandFix(for: word)   // 1.10: brand before mid-caps bail
        if brand == nil && word.dropFirst().contains(where: { $0.isUppercase }) { return nil }
        let trimmedHead = head.trimmingCharacters(in: .whitespaces)
        let atSentenceStart = trimmedHead.isEmpty || ".!?\n".contains(trimmedHead.last!)
        if brand == nil && word.first?.isUppercase == true && !atSentenceStart { dbg("F"); return nil }
        let agreement = brand == nil ? sharedStore.agreementCorrection(for: word, context: String(head)) : nil
        guard let fix = brand ?? agreement ?? sharedStore.autocorrection(for: word), brand != nil || fix.lowercased() != word.lowercased() else { dbg("G"); return nil }
        if brand == nil && !PersonalHistoryStore.numberAgreementOK(context: String(head), phrase: fix) { return nil }
        if brand == nil && agreement == nil && !sharedStore.isOverrideCorrection(word) {
            // System dictionary veto: never "fix" a word iOS itself considers correctly spelled.
            let checker = UITextChecker()
            let range = checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: word.utf16.count),
                                                      startingAt: 0, wrap: false, language: "en_US")
            if range.location == NSNotFound {
                // If the system checker flags nonsense too, it is working and this word is fine. If it flags
                // nothing (e.g. no lexicon in the simulator), trust our own dictionary corrector.
                let probe = "zzqxjvk"
                let pr = checker.rangeOfMisspelledWord(in: probe, range: NSRange(location: 0, length: probe.utf16.count),
                                                       startingAt: 0, wrap: false, language: "en_US")
                if pr.location != NSNotFound { dbg("H"); return nil }
            }
        }
        dbg("OK")
        var replacement = fix
        if brand == nil, word.first?.isUppercase == true, let first = replacement.first {
            replacement = first.uppercased() + replacement.dropFirst()
        }
        for _ in 0..<word.count { proxyDelete() }
        proxyInsert(replacement)
        return (original: word, corrected: replacement)
    }

    private func commitCurrentWord(isReturn: Bool) {
        guard learningOK else { lastCommittedWord = nil; return }
        do {
            // Round 10: a word he went back and corrected (same paragraph) is unlearned.
            let before = ctxBefore(), after = textDocumentProxy.documentContextAfterInput ?? ""
            let pb = before.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            let pa = after.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            sharedStore.observeFieldText(pb + pa)
        }
        let (_, sentence) = readContext()
        let words = sentence.split(separator: " ").map(String.init)
        if let lastWord = words.last {
            let clean = lastWord.trimmingCharacters(in: .punctuationCharacters)
            if clean.count >= 2 && sharedStore.typoCorrection(for: clean) == nil {
                let prevWord = words.count >= 2 ? words[words.count - 2] : ""
                sharedStore.recordWord(clean, previousWord: prevWord)
                lastCommittedWord = clean
            } else {
                lastCommittedWord = nil
            }
        }
        if isReturn && Self.isCleanSentence(sentence) {
            sharedStore.recordSentence(sentence)
        }
    }
}

/// Messages sent from this keyboard in the last 30 minutes (memory only, last 6). iOS doesn't tell a
/// keyboard which app or chat it is in, so this is "the current conversation" by time.
final class SentInConversation: @unchecked Sendable {
    static let shared = SentInConversation()
    private let lock = NSLock()
    private var items: [(Date, String)] = []

    func record(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard clean.count >= 2, clean.count <= 400 else { return }
        lock.lock(); defer { lock.unlock() }
        if items.last?.1 == clean { return }
        items.append((Date(), clean))
        if items.count > 6 { items.removeFirst(items.count - 6) }
    }

    func recent() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let cutoff = Date().addingTimeInterval(-30 * 60)
        items.removeAll { $0.0 < cutoff }
        return items.map { $0.1 }
    }
}
