import Cocoa
import InputMethodKit
import ApplicationServices

@MainActor
final class CandidatePanel: NSPanel {
    static let shared = CandidatePanel()

    private let effectView = NSVisualEffectView()
    private let outerStack = NSStackView()
    private var pillViews: [CandidatePillView] = []
    private var candidates: [String] = []
    private var phraseIndices: Set<Int> = []
    private var allPhraseCandidates: [String] = []
    private var allPhraseValues: [String] = []
    private var selectedIndex: Int = 0
    private var onSelect: ((Int) -> Void)?
    private var onPhraseSelect: ((String, String) -> Void)?
    private var expandedMore = false
    private var phraseListExpanded = false
    private var typedLiteral: String = ""
    private var lastShowCandidates: [String] = []
    private var lastShowSelected = 0
    private weak var lastClient: IMKTextInput?
    private var lockedAnchor: NSRect?
    private var lockedFieldId = ""
    private var lastLineRect: NSRect = .zero
    private var lastLineSel: Int = -1
    private var stuckLineRect: NSRect?

    /// 1.67 panel harness: phrase row as rendered (phraseIndices over candidates).
    var renderedPhraseCandidatesForTesting: [String] { phraseIndices.sorted().compactMap { candidates.indices.contains($0) ? candidates[$0] : nil } }
    var renderedAllPhraseCandidatesForTesting: [String] { allPhraseCandidates }
    var isPhraseListExpandedForTesting: Bool { phraseListExpanded }
    func togglePhraseListForTesting() { togglePhraseList() }
    func selectExpandedPhraseForTesting(at index: Int) {
        guard allPhraseCandidates.indices.contains(index) else { return }
        onPhraseSelect?(allPhraseCandidates[index], allPhraseValues[index])
    }

    var isVisiblePanel: Bool { isVisible }

    private init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 42),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        ignoresMouseEvents = false

        effectView.material = .hudWindow
        effectView.state = .active
        effectView.blendingMode = .behindWindow
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 6
        outerStack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        outerStack.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(outerStack)
        NSLayoutConstraint.activate([
            outerStack.topAnchor.constraint(equalTo: effectView.topAnchor),
            outerStack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            outerStack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor)
        ])

        contentView = effectView

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hidePanel()
            }
        }

        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                let mouseLoc = NSEvent.mouseLocation
                if !self.frame.contains(mouseLoc) {
                    self.hidePanel()
                }
            }
        }
    }

    func show(
        candidates: [String],
        selectedIndex: Int,
        client: IMKTextInput?,
        rankedPhrases: [String] = [],
        allRankedPhrases: [String] = [],
        allRankedPhraseValues: [String] = [],
        onPhraseSelect: ((String, String) -> Void)? = nil,
        onSelect: @escaping (Int) -> Void
    ) {
        guard !candidates.isEmpty else {
            hidePanel()
            return
        }
        self.candidates = Array(candidates.prefix(12))
        if !rankedPhrases.isEmpty, self.candidates.count >= rankedPhrases.count,
           let start = (0...(self.candidates.count - rankedPhrases.count)).first(where: {
               Array(self.candidates[$0..<($0 + rankedPhrases.count)]) == rankedPhrases
           }) {
            phraseIndices = Set(start..<(start + rankedPhrases.count))
        } else {
            phraseIndices = []
        }
        self.allPhraseCandidates = allRankedPhrases
        self.allPhraseValues = allRankedPhraseValues.count == allRankedPhrases.count ? allRankedPhraseValues : allRankedPhrases
        if self.allPhraseCandidates.isEmpty { self.phraseListExpanded = false }
        // End-to-end test hook: only while the tester flag file exists (dummy data), mirror the visible pills.
        let flag = NSHomeDirectory() + "/Library/Application Support/TemkarKeys/candidate_dump.on"
        if FileManager.default.fileExists(atPath: flag) {
            let stamp = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "dev"
            let json: [String: Any] = ["build": stamp, "ver": ((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"), "pills": self.candidates, "t": Date().timeIntervalSince1970]
            if let d = try? JSONSerialization.data(withJSONObject: json) {
                // Write to both the classic /tmp path and Application Support (some launches cannot write /tmp).
                var okTmp = true
                do { try d.write(to: URL(fileURLWithPath: "/tmp/aikeyboard_candidates.json"), options: .atomic) } catch { okTmp = false }
                let alt = NSHomeDirectory() + "/Library/Application Support/TemkarKeys/candidates_e2e.json"
                do { try d.write(to: URL(fileURLWithPath: alt), options: .atomic) } catch {
                    if !okTmp { AIKeyboardController.testKeyLog("dump write failed: " + error.localizedDescription) }
                }
            }
        }
        self.selectedIndex = min(max(selectedIndex, 0), self.candidates.count - 1)
        self.onSelect = onSelect
        self.onPhraseSelect = onPhraseSelect
        // expandedMore preserved when toggling chevron; cleared when candidates change
        if self.lastShowCandidates != candidates {
            self.expandedMore = false
        }
        self.lastShowCandidates = candidates
        self.lastShowSelected = self.selectedIndex
        self.lastClient = client
        self.typedLiteral = self.candidates.first(where: { !$0.contains(" ") }) ?? ""
        let (panelWidth, panelHeight) = rebuildSeparatedRows()
        layoutAndPosition(client: client, panelWidth: panelWidth, panelHeight: panelHeight)
        orderFrontRegardless()
    }

    func updateSelection(_ index: Int) {
        guard !candidates.isEmpty else { return }
        selectedIndex = min(max(index, 0), candidates.count - 1)
        lastShowSelected = selectedIndex
        for pill in pillViews {
            pill.setSelected(pill.originalIndex == selectedIndex)
        }
    }

    func hidePanel() {
        candidates = []
        pillViews = []
        allPhraseCandidates = []
        allPhraseValues = []
        selectedIndex = 0
        onSelect = nil
        onPhraseSelect = nil
        phraseListExpanded = false
        lockedAnchor = nil
        orderOut(nil)
    }

    private func refreshPanel() {
        let (panelWidth, panelHeight) = rebuildSeparatedRows()
        layoutAndPosition(client: lastClient, panelWidth: panelWidth, panelHeight: panelHeight)
        orderFrontRegardless()
    }

    private func accessibilityBannerRow() -> NSView {
        let button = NSButton(title: AccessibilityGrant.bannerTitle, target: self, action: #selector(accessibilityBannerClicked))
        button.bezelStyle = .rounded
        button.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let dismiss = NSButton(title: "✕", target: self, action: #selector(accessibilityBannerDismissed))
        dismiss.bezelStyle = .inline
        dismiss.toolTip = "Dismiss for this session"
        let row = NSStackView(views: [button, dismiss])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    @objc private func accessibilityBannerClicked() {
        AccessibilityGrantCoordinator.shared.userInitiatedGrant(trigger: .bannerClick)
    }

    @objc private func accessibilityBannerDismissed() {
        AccessibilityGrantCoordinator.shared.dismissBannerForSession()
        _ = rebuildSeparatedRows()
    }

    private func rebuildSeparatedRows() -> (CGFloat, CGFloat) {
        for view in outerStack.arrangedSubviews {
            outerStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if (Bundle.main.bundleIdentifier == "com.local.inputmethod.TemkarKeys" && AccessibilityGrantCoordinator.shared.shouldShowBanner) { outerStack.addArrangedSubview(accessibilityBannerRow()) }
        pillViews = []

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxContentWidth = min(visible.width - 48, 720)

        let indexed = candidates.enumerated().map { ($0.offset, $0.element) }
        let wordGroup = indexed.filter { !$0.1.contains(" ") && !phraseIndices.contains($0.0) }
        let sentenceGroup = indexed.filter { $0.1.contains(" ") || phraseIndices.contains($0.0) }

        var rows: [[CandidatePillView]] = []
        var rowWidths: [CGFloat] = []
        var rowHeights: [CGFloat] = []

        func appendWrappedGroup(_ group: [(Int, String)]) {
            guard !group.isEmpty else { return }
            var currentRow: [CandidatePillView] = []
            var currentWidth: CGFloat = 0
            var currentHeight: CGFloat = 0

            for (origIdx, text) in group {
                let pill = CandidatePillView(
                    originalIndex: origIdx,
                    text: text,
                    maxWidth: maxContentWidth,
                    isSelected: origIdx == selectedIndex
                ) { [weak self] clickedIdx in
                    self?.onSelect?(clickedIdx)
                }
                pillViews.append(pill)

                let needed = currentRow.isEmpty ? pill.pillWidth : currentWidth + 6 + pill.pillWidth
                if !currentRow.isEmpty && needed > maxContentWidth {
                    rows.append(currentRow)
                    rowWidths.append(currentWidth)
                    rowHeights.append(currentHeight)
                    currentRow = [pill]
                    currentWidth = pill.pillWidth
                    currentHeight = pill.pillHeight
                } else {
                    currentRow.append(pill)
                    currentWidth = needed
                    currentHeight = max(currentHeight, pill.pillHeight)
                }
            }
            if !currentRow.isEmpty {
                rows.append(currentRow)
                rowWidths.append(currentWidth)
                rowHeights.append(currentHeight)
            }
        }

        // 1.8: first word row shows a few options + chevron for the rest (iOS-style).
        // 1.8: keep literal + 3 completions visible (screenshot bar); chevron for the rest.
        let collapsedMax = 5
        let wordsToShow: [(Int, String)]
        let wordsHidden: [(Int, String)]
        if !expandedMore && wordGroup.count > collapsedMax {
            wordsToShow = Array(wordGroup.prefix(collapsedMax))
            wordsHidden = Array(wordGroup.dropFirst(collapsedMax))
        } else {
            wordsToShow = wordGroup
            wordsHidden = []
        }
        appendWrappedGroup(wordsToShow)
        if true { // candidate menu: one button at end, words get full width
            // Chevron pill toggles the extra word grid.
            let chevron = CandidatePillView(originalIndex: -1, text: "\u{2630}", maxWidth: 40, isSelected: false) { [weak self] _ in
                guard let self else { return }
                self.showCandidateMenu()
            }
            if var last = rows.last {
                last.append(chevron)
                rows[rows.count - 1] = last
                rowWidths[rows.count - 1] = (rowWidths.last ?? 0) + 6 + chevron.pillWidth
                rowHeights[rows.count - 1] = max(rowHeights.last ?? 0, chevron.pillHeight)
                pillViews.append(chevron)
            }
            if expandedMore { appendWrappedGroup(wordsHidden) }
        }
        appendWrappedGroup(sentenceGroup)

        for row in rows {
            let rowStack = NSStackView()
            rowStack.orientation = .horizontal
            rowStack.alignment = .centerY
            rowStack.spacing = 6
            for pill in row {
                rowStack.addArrangedSubview(pill)
            }
            outerStack.addArrangedSubview(rowStack)
        }

        var extraContentWidth: CGFloat = 0
        if !allPhraseCandidates.isEmpty {
            let title = phraseListExpanded ? "Close phrase list" : "All phrases (\(allPhraseCandidates.count))"
            // Phrase list lives in the candidate menu.

            if phraseListExpanded {
                let scrollView = NSScrollView()
                scrollView.hasVerticalScroller = true
                scrollView.hasHorizontalScroller = false
                scrollView.borderType = .noBorder
                scrollView.translatesAutoresizingMaskIntoConstraints = false
                let phraseStack = NSStackView()
                phraseStack.orientation = .vertical
                phraseStack.alignment = .leading
                phraseStack.spacing = 4
                for (index, phrase) in allPhraseCandidates.enumerated() {
                    let button = NSButton(title: phrase, target: self, action: #selector(expandedPhraseClicked(_:)))
                    button.tag = index
                    button.bezelStyle = .rounded
                    button.alignment = .left
                    button.font = NSFont.systemFont(ofSize: 11, weight: .medium)
                    button.setAccessibilityIdentifier("temkarkey.phraseList.candidate.\(index)")
                    button.widthAnchor.constraint(equalToConstant: maxContentWidth - 20).isActive = true
                    button.heightAnchor.constraint(equalToConstant: 30).isActive = true
                    phraseStack.addArrangedSubview(button)
                }
                phraseStack.setFrameSize(NSSize(width: maxContentWidth - 16, height: CGFloat(allPhraseCandidates.count) * 34))
                scrollView.documentView = phraseStack
                outerStack.addArrangedSubview(scrollView)
                NSLayoutConstraint.activate([
                    scrollView.widthAnchor.constraint(equalToConstant: maxContentWidth),
                    scrollView.heightAnchor.constraint(equalToConstant: 220)
                ])
            }
        }

        let contentW = max(rowWidths.max() ?? 200, max(extraContentWidth, phraseListExpanded && !allPhraseCandidates.isEmpty ? maxContentWidth : 0))
        let panelWidth = contentW + 16
        let bannerH: CGFloat = (Bundle.main.bundleIdentifier == "com.local.inputmethod.TemkarKeys" && AccessibilityGrantCoordinator.shared.shouldShowBanner) ? 42 : 0
        let totalRowsH = rowHeights.reduce(0, +) + bannerH
        let phraseExtraH: CGFloat = allPhraseCandidates.isEmpty ? 0 : (phraseListExpanded ? 226 : 0)
        let panelHeight = totalRowsH + CGFloat(max(rows.count - 1, 0)) * 6 + phraseExtraH + 12
        return (panelWidth, panelHeight)
    }

    private func showCandidateMenu() {
        let menu = NSMenu()
        let phrases = NSMenuItem(title: "Phrase list", action: #selector(togglePhraseList), keyEquivalent: "")
        phrases.target = self; phrases.state = phraseListExpanded ? .on : .off; menu.addItem(phrases)
        let more = NSMenuItem(title: expandedMore ? "Fewer words" : "More words", action: #selector(toggleExpandedWords), keyEquivalent: "")
        more.target = self; menu.addItem(more)
        let permission = NSMenuItem(title: "Accessibility permission", action: #selector(accessibilityBannerClicked), keyEquivalent: "")
        permission.target = self; menu.addItem(permission)
        if let view = contentView { menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.maxX - 180, y: view.bounds.maxY), in: view) }
    }

    @objc private func toggleExpandedWords() { expandedMore.toggle(); refreshPanel() }

    @objc private func togglePhraseList() {
        phraseListExpanded.toggle()
        refreshPanel()
    }

    @objc private func expandedPhraseClicked(_ sender: NSButton) {
        guard allPhraseCandidates.indices.contains(sender.tag) else { return }
        onPhraseSelect?(allPhraseCandidates[sender.tag], allPhraseValues[sender.tag])
    }

    private static func savedCaret(for bundle: String) -> CGRect? {
        guard !bundle.isEmpty, let str = UserDefaults.standard.dictionary(forKey: "AIKeyboardLastCaretByApp")?[bundle] as? String else { return nil }
        let r = NSRectFromString(str)
        return r == .zero ? nil : r
    }

    private static func saveCaret(_ r: CGRect, for bundle: String) {
        guard !bundle.isEmpty else { return }
        var d = UserDefaults.standard.dictionary(forKey: "AIKeyboardLastCaretByApp") ?? [:]
        d[bundle] = NSStringFromRect(r)
        UserDefaults.standard.set(d, forKey: "AIKeyboardLastCaretByApp")
    }

    private func layoutAndPosition(client: IMKTextInput?, panelWidth: CGFloat, panelHeight: CGFloat) {
        let screens = NSScreen.screens.map { CaretGeometry.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        let window = Self.axFocusedWindowCocoaRect()
        let windowOrNil: CGRect? = window == .zero ? nil : window
        var source = "none"
        var raws: [String] = []
        var caret: CGRect?
        let bundle = client?.bundleIdentifier() ?? ""
        // The last good caret belongs to one text field only; never carry it into another app/field.
        let fieldId = bundle + "|" + (client?.uniqueClientIdentifierString() ?? "")
        if fieldId != lockedFieldId { lockedAnchor = nil; lockedFieldId = fieldId }
        // A caret in the top band of a screen (menu bar / title bars) is never where Jordan types:
        // Cursor alternates real caret rects with a bogus one at y=1084 (top of the screen).
        func inTopBand(_ r: CGRect) -> Bool {
            let mid = CGPoint(x: r.midX, y: r.midY)
            guard let scr = screens.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(mid) }) else { return true }
            return r.maxY > scr.frame.maxY - 80
        }
        func valid(_ r: CGRect) -> CGRect? {
            guard let c = CaretGeometry.normalizedCaret(r, screens: screens, window: windowOrNil) else { return nil }
            if inTopBand(c) { raws.append("topBandRejected=\(NSStringFromRect(c))"); return nil }
            return c
        }

        if let client {
            let sel = client.selectedRange()
            if sel.location != NSNotFound {
                // 1. firstRect at the insertion point (NSTextInputClient-style, screen coordinates).
                var actual = NSRange(location: NSNotFound, length: 0)
                let r1 = client.firstRect(forCharacterRange: NSRange(location: sel.location, length: 0), actualRange: &actual)
                raws.append("firstRect0=\(NSStringFromRect(r1))")
                caret = valid(r1)
                if caret != nil { source = "firstRect" }
                // 2. firstRect of the character before the caret (some clients return zero for an empty range).
                if caret == nil, sel.location > 0 {
                    let r2 = client.firstRect(forCharacterRange: NSRange(location: sel.location - 1, length: 1), actualRange: &actual)
                    raws.append("firstRectPrev=\(NSStringFromRect(r2))")
                    if let c = valid(r2) {
                        caret = CGRect(x: c.maxX, y: c.minY, width: 1, height: c.height)
                        source = "firstRectPrev"
                    }
                }
                // 3. Line-height rectangle from the attributes call.
                if caret == nil {
                    var lineRect = NSRect.zero
                    let idx = sel.location > 0 ? sel.location - 1 : 0
                    _ = client.attributes(forCharacterIndex: idx, lineHeightRectangle: &lineRect)
                    raws.append("lineRect=\(NSStringFromRect(lineRect))")
                    // Some Electron clients (Cursor) report the same line rect no matter where the
                    // caret is. If the rect does not move while the caret does, it is stale.
                    if lineRect == lastLineRect && sel.location != lastLineSel {
                        stuckLineRect = lineRect
                    } else if lineRect != lastLineRect && lineRect != stuckLineRect {
                        stuckLineRect = nil
                    }
                    lastLineRect = lineRect
                    lastLineSel = sel.location
                    // A line rect that lags behind the caret is still the right line; only reject it
                    // when it is unusable (zero, off-screen, or in the top band like Cursor's y=1084).
                    if let c = valid(lineRect) {
                        caret = c
                        source = lineRect == stuckLineRect ? "lineHeightRectLagging" : "lineHeightRect"
                    } else if lineRect == stuckLineRect {
                        source = "staleLineRect"
                    }
                }
            }
        }
        // 4. Accessibility caret bounds (no element-box fallback: a whole text area is not a caret).
        if caret == nil {
            let ax = Self.axCaretCocoaRect()
            raws.append("ax=\(NSStringFromRect(ax))")
            if let c = valid(ax) {
                caret = c
                source = "axCaret"
            }
        }
        // 5. Last good caret for this text field, if the client briefly reports nothing.
        if caret == nil, let locked = lockedAnchor, !inTopBand(locked) {
            caret = locked
            source = "lastCaret"
        }
        // 6. Last real caret seen in this app (kept across launches): chat boxes rarely move.
        if caret == nil, let saved = Self.savedCaret(for: bundle), !inTopBand(saved),
           screens.contains(where: { $0.frame.contains(CGPoint(x: saved.midX, y: saved.midY)) }) {
            caret = saved
            source = "appLastCaret"
        }
        if let caret {
            lockedAnchor = caret
            if ["firstRect", "firstRectPrev", "lineHeightRect", "lineHeightRectLagging", "axCaret"].contains(source) { Self.saveCaret(caret, for: bundle) }
        }

        // 7. Nothing trustworthy: just below the mouse pointer, unless the pointer is parked in the
        // top band, then the bottom centre of that screen (where chat boxes are). Never near the top.
        if caret == nil, windowOrNil == nil {
            let m = NSEvent.mouseLocation
            let mouseRect = CGRect(x: m.x, y: m.y - 10, width: 1, height: 20)
            let scr = screens.first(where: { $0.frame.contains(m) }) ?? screens.first
            if !inTopBand(mouseRect) && m.y < (scr?.frame.maxY ?? 10_000) - 160 {
                caret = mouseRect
                source += "+mouse"
            } else if let scr {
                caret = CGRect(x: scr.visible.midX, y: scr.visible.minY + 70, width: 1, height: 20)
                source += "+screenBottom"
            }
        }
        let frame = CaretGeometry.panelFrame(
            caret: caret,
            panelSize: CGSize(width: panelWidth, height: panelHeight),
            screens: screens,
            window: windowOrNil,
            mouse: NSEvent.mouseLocation
        )
        setFrame(frame, display: true)
        let topGap = (screens.first(where: { $0.frame.intersects(frame) })?.frame.maxY ?? frame.maxY) - frame.maxY
        Self.debugLog("\(topGap < 80 ? "TOPWARN " : "")bundle=\(bundle) field=\(fieldId.suffix(24)) mouse=\(NSStringFromPoint(NSEvent.mouseLocation)) source=\(source) caret=\(caret.map { NSStringFromRect($0) } ?? "nil") panel=\(NSStringFromRect(frame)) window=\(NSStringFromRect(window)) screens=\(screens.map { NSStringFromRect($0.frame) }) \(raws.joined(separator: " "))")
    }

    /// Geometry-only debug log (no typed text), enabled by creating
    /// ~/Library/Application Support/TemkarKeys/caret_debug.on
    private static func debugLog(_ line: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TemkarKeys")
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("caret_debug.on").path) else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        let entry = "\(ISO8601DateFormatter().string(from: Date())) app=\(app) \(line)\n"
        let url = dir.appendingPathComponent("caret_debug.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(entry.data(using: .utf8)!)
            try? h.close()
        } else {
            try? entry.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

private final class CandidatePillView: NSView {
    let originalIndex: Int
    let pillWidth: CGFloat
    let pillHeight: CGFloat
    private let onClick: (Int) -> Void
    private let textLabel = NSTextField(labelWithString: "")

    init(originalIndex: Int, text: String, maxWidth: CGFloat, isSelected: Bool, onClick: @escaping (Int) -> Void) {
        self.originalIndex = originalIndex
        self.onClick = onClick

        textLabel.stringValue = text
        textLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        textLabel.alignment = .center
        textLabel.lineBreakMode = .byWordWrapping
        textLabel.maximumNumberOfLines = 2
        textLabel.preferredMaxLayoutWidth = maxWidth - 24

        let intrinsic = textLabel.intrinsicContentSize
        let measuredW = ceil(intrinsic.width) + 24
        self.pillWidth = min(max(measuredW, 48), maxWidth)
        self.pillHeight = max(30, ceil(intrinsic.height) + 12)

        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        textLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: pillHeight),
            widthAnchor.constraint(equalToConstant: pillWidth),
            textLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            textLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            textLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        setSelected(isSelected)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(text)
        setAccessibilityIdentifier("temkarkey.pill.\(originalIndex)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ selected: Bool) {
        if selected {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            textLabel.textColor = NSColor.white
        } else {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
            textLabel.textColor = NSColor.labelColor
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick(originalIndex)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        onClick(originalIndex)
    }
}



private extension CandidatePanel {
    static func axCaretCocoaRect() -> NSRect {
        guard AXIsProcessTrusted() else { return .zero }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedEl = focusedRef else { return .zero }
        let axEl = focusedEl as! AXUIElement

        let primaryH = NSScreen.screens.first?.frame.height ?? 900
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axEl, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeVal = rangeRef {
            var boundsRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(axEl, kAXBoundsForRangeParameterizedAttribute as CFString, rangeVal, &boundsRef) == .success,
               let boundsVal = boundsRef {
                var qRect = CGRect.zero
                if AXValueGetValue(boundsVal as! AXValue, .cgRect, &qRect), qRect != .zero {
                    return NSRect(x: qRect.origin.x, y: primaryH - qRect.origin.y - qRect.size.height, width: max(qRect.size.width, 4), height: max(qRect.size.height, 20))
                }
            }
        }
        return .zero
    }

    static func axFocusedWindowCocoaRect() -> NSRect {
        guard AXIsProcessTrusted() else { return .zero }
        let systemWide = AXUIElementCreateSystemWide()
        var appRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
              let appEl = appRef else { return .zero }
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl as! AXUIElement, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winEl = winRef else { return .zero }
        let primaryH = NSScreen.screens.first?.frame.height ?? 900
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(winEl as! AXUIElement, kAXPositionAttribute as CFString, &posRef) == .success,
           AXUIElementCopyAttributeValue(winEl as! AXUIElement, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let posVal = posRef, let sizeVal = sizeRef {
            var pt = CGPoint.zero
            var sz = CGSize.zero
            AXValueGetValue(posVal as! AXValue, .cgPoint, &pt)
            AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz)
            if sz != .zero {
                return NSRect(x: pt.x, y: primaryH - pt.y - sz.height, width: sz.width, height: sz.height)
            }
        }
        return .zero
    }
}
