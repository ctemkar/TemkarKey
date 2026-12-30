import Cocoa
import InputMethodKit
import Carbon
import OSLog

private let imkLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.local.inputmethod.TemkarKeys",
    category: "Controller"
)

@objc(AIKeyboardController)
@MainActor
final class AIKeyboardController: IMKInputController {
    private var currentCandidates: [String] = []
    private var lastSentenceContext: String = ""
    private var lastWordPrefix: String = ""
    private var rollingBuffer: String = ""
    var suppressNextAutoCapital = false
    var lastLetterWasAutoCapitalized = false
    private var rollingPreviousSentences: String = ""
    private var selectedIndex: Int = 0
    private var hasNavigatedCandidates: Bool = false
    private var predictionGeneration: UInt64 = 0
    private var isServerActive: Bool = false
    /// The last autocorrect, so an immediate Backspace can undo it.
    private var lastAutocorrection: (original: String, corrected: String, separator: String)?
    private var autoSpaceCaret: Int?

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        AppSuggester.shared.refreshInstalledApps()
        isServerActive = true
        CandidatePanel.shared.hidePanel()
        rollingBuffer = ""
                lastWordPrefix = ""
        suppressNextAutoCapital = false
        lastLetterWasAutoCapitalized = false
        rollingPreviousSentences = ""
        autoSpaceCaret = nil
        selectedIndex = 0
        hasNavigatedCandidates = false
        predictionGeneration &+= 1
        imkLogger.info("AIKeyboardController activated.")
    }

    override func deactivateServer(_ sender: Any!) {
        isServerActive = false
        PredictorEngine.shared.cancelPendingPredictions()
        CandidatePanel.shared.hidePanel()
        rollingBuffer = ""
        rollingPreviousSentences = ""
        autoSpaceCaret = nil
        selectedIndex = 0
        hasNavigatedCandidates = false
        predictionGeneration &+= 1
        super.deactivateServer(sender)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown, let client = sender as? IMKTextInput else {
            return false
        }
        if IsSecureEventInputEnabled() {
            autoSpaceCaret = nil
            predictionGeneration &+= 1
            CandidatePanel.shared.hidePanel()
            currentCandidates = []
            return false
        }

        if let cg = event.cgEvent, cg.getIntegerValueField(.eventSourceUserData) == Self.autocorrectEventTag {
            if Self.synthesizingRemaining > 0 { Self.synthesizingRemaining -= 1 }
            return false
        }
        if Self.synthesizingRemaining > 0 {
            if CFAbsoluteTimeGetCurrent() < Self.synthesizingUntil {
                Self.synthesizingRemaining -= 1
                return false
            } else {
                Self.synthesizingRemaining = 0
            }
        }
        let keyCode = event.keyCode
        var chars = event.characters ?? ""
        let isBarVisible = CandidatePanel.shared.isVisiblePanel
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        let pendingSpaceCaret = autoSpaceCaret
        autoSpaceCaret = nil
        Self.testKeyLog("key kc=\(keyCode) mods=\(mods.rawValue) vis=\(isBarVisible) n=\(currentCandidates.count) sel=\(selectedIndex)")
        let pendingUndo = lastAutocorrection
        lastAutocorrection = nil

        // Backspace right after an autocorrect restores what the user typed and stops correcting it.
        if keyCode == 51, mods.isEmpty, let undo = pendingUndo, undoAutocorrect(undo, client: client) {
            CandidatePanel.shared.hidePanel()
            currentCandidates = []
            predictionGeneration &+= 1
            return true
        }

        // Control+1..9 accepts that candidate (arrows often never reach an IMK from synthetic keystrokes).
        if mods == [.control], isBarVisible, !currentCandidates.isEmpty {
            let digitCodes: [UInt16: Int] = [18:1, 19:2, 20:3, 21:4, 23:5, 22:6, 26:7, 28:8, 25:9]
            if let n = digitCodes[keyCode], n <= currentCandidates.count {
                candidateSelected(NSAttributedString(string: currentCandidates[n - 1]))
                return true
            }
        }
        // Test hook: while the e2e dump flag is on, /tmp/aikeyboard_pick holds a 0-based index to accept on Tab.
        if keyCode == 48, isBarVisible, !currentCandidates.isEmpty,
           FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Application Support/TemkarKeys/candidate_dump.on"),
           let raw = try? String(contentsOfFile: "/tmp/aikeyboard_pick", encoding: .utf8),
           let pick = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
           pick >= 0, pick < currentCandidates.count {
            try? FileManager.default.removeItem(atPath: "/tmp/aikeyboard_pick")
            candidateSelected(NSAttributedString(string: currentCandidates[pick]))
            return true
        }
        // Option + Arrow keys step through candidates without affecting normal Arrow keys
        if mods == [.option], isBarVisible, !currentCandidates.isEmpty {
            if keyCode == 123 || keyCode == 126 { // Option + Left / Up
                selectedIndex = (selectedIndex - 1 + currentCandidates.count) % currentCandidates.count
                CandidatePanel.shared.updateSelection(selectedIndex)
                hasNavigatedCandidates = true
                return true
            }
            if keyCode == 124 || keyCode == 125 { // Option + Right / Down
                selectedIndex = (selectedIndex + 1) % currentCandidates.count
                CandidatePanel.shared.updateSelection(selectedIndex)
                hasNavigatedCandidates = true
                return true
            }
            if let num = Int(chars), (1...9).contains(num) {
                let idx = num - 1
                if idx < currentCandidates.count {
                    candidateSelected(NSAttributedString(string: currentCandidates[idx]))
                    return true
                }
            }
        }

        // Ignore other modifier shortcuts (Cmd/Ctrl/Option)
        if !mods.isEmpty {
            CandidatePanel.shared.hidePanel()
            hasNavigatedCandidates = false
            predictionGeneration &+= 1
            return false
        }

        // Up / Down Arrow keys navigate the suggestion list when visible
        if isBarVisible, !currentCandidates.isEmpty {
            if keyCode == 126 { // Up Arrow
                selectedIndex = (selectedIndex - 1 + currentCandidates.count) % currentCandidates.count
                CandidatePanel.shared.updateSelection(selectedIndex)
                hasNavigatedCandidates = true
                return true
            }
            if keyCode == 125 { // Down Arrow
                selectedIndex = (selectedIndex + 1) % currentCandidates.count
                CandidatePanel.shared.updateSelection(selectedIndex)
                hasNavigatedCandidates = true
                return true
            }
        }

        // Left / Right (or Up/Down when bar is hidden) move the text cursor normally
        if keyCode == 123 || keyCode == 124 || keyCode == 125 || keyCode == 126 {
            if isBarVisible {
                CandidatePanel.shared.hidePanel()
                currentCandidates = []
                hasNavigatedCandidates = false
            }
            rollingBuffer = ""
            predictionGeneration &+= 1
            return false
        }

        // Escape dismisses the candidate bar
        if keyCode == 53, isBarVisible {
            CandidatePanel.shared.hidePanel()
            hasNavigatedCandidates = false
            predictionGeneration &+= 1
            return true
        }

        // Tab always accepts the highlighted candidate; Return accepts if navigated with Option+Arrow
        if isBarVisible, !currentCandidates.isEmpty,
           (keyCode == 48 || (keyCode == 36 && hasNavigatedCandidates)) {
            var idx = min(max(selectedIndex, 0), currentCandidates.count - 1)
            // 1.9: the first pill is the literal typed text (Space keeps it); Tab without navigation accepts the first completion.
            if keyCode == 48, !hasNavigatedCandidates, idx == 0, currentCandidates.count > 1,
               !lastWordPrefix.isEmpty, currentCandidates[0] == lastWordPrefix,
               !currentCandidates[1].lowercased().elementsEqual(lastWordPrefix.lowercased()) { idx = 1 }
            candidateSelected(NSAttributedString(string: currentCandidates[idx]))
            return true
        }

        // Tab when bar is hidden: summon context-aware reply / completion suggestions
        if keyCode == 48, !isBarVisible {
            let (prevSentences, currentSentence) = resolveParagraphContext(from: client)
            let (prevWord, currentPrefix) = extractWordContext(from: currentSentence)
            lastSentenceContext = currentSentence
            lastWordPrefix = currentPrefix
            predictionGeneration &+= 1
            let expectedGen = predictionGeneration
            let effectiveContext = prevSentences
            PredictorEngine.shared.predictSentences(
                sentence: currentSentence,
                previousContext: effectiveContext,
                prefix: currentPrefix,
                previousWord: prevWord
            ) { [weak self] suggestions in
                Task { @MainActor [weak self] in
                    guard let self else { return }; guard self.isServerActive, self.predictionGeneration == expectedGen else { return }
                    self.currentCandidates = suggestions
                self.searchApps = false
        Self.panelDiagnosticLog(finalRow: suggestions, context: prevSentences, prefix: self.lastWordPrefix, atStart: self.lastSentenceContext.trimmingCharacters(in: .whitespaces).count <= self.lastWordPrefix.count)
                    let initSel = self.initialTabIndex(for: suggestions)
                    self.selectedIndex = initSel
                    self.hasNavigatedCandidates = false
                    if suggestions.isEmpty {
                        CandidatePanel.shared.hidePanel()
                    } else {
                        let allPhrases = self.allRankedPhraseCandidates()
                        CandidatePanel.shared.show(candidates: suggestions, selectedIndex: initSel, client: self.client(), rankedPhrases: self.rankedPhraseDisplays(), allRankedPhrases: allPhrases.map(\.display), allRankedPhraseValues: allPhrases.map(\.phrase), onPhraseSelect: { [weak self] display, phrase in
                            self?.candidateSelected(NSAttributedString(string: display), rankedPhrase: phrase)
                        }) { [weak self] idx in
                            guard let self, idx >= 0, idx < self.currentCandidates.count else { return }
                            self.candidateSelected(NSAttributedString(string: self.currentCandidates[idx]))
                        }
                    }
                }
            }
            return true
        }

        // Space (49) or Return (36): commit word/sentence to SQLite
        if keyCode == 49 || keyCode == 36 {
            // Autocorrect the finished word. On space we insert the space ourselves (so the event
            // is consumed); on return the app still inserts the newline.
            let autocorrected = applyAutocorrect(client: client, separator: keyCode == 49 ? " " : "")
            if keyCode == 36 { lastAutocorrection = nil }
            predictionGeneration &+= 1
            let expectedGen = predictionGeneration
            let (prevSentences, currentSentence) = resolveParagraphContext(from: client)
            if learningAllowed(), let para = Self.paragraphAroundCaret(client) {
                // Round 10: a word he went back and corrected is unlearned (and the fix learned on commit).
                PersonalHistoryStore.shared.observeFieldText(para)
            }
            recordCommittedText(from: currentSentence, isReturn: keyCode == 36)
            CandidatePanel.shared.hidePanel()
            currentCandidates = []
            selectedIndex = 0
            hasNavigatedCandidates = false

            if keyCode == 36 {
                appendPreviousSentence(currentSentence, fallbackExisting: prevSentences)
                rollingBuffer = ""
            } else {
                let withSpace = (autocorrected && currentSentence.hasSuffix(" ")) ? currentSentence : currentSentence + " "
                rollingBuffer = withSpace
                let (prevWord, _) = extractWordContext(from: withSpace)
                lastSentenceContext = withSpace
                lastWordPrefix = ""
                if showAppSuggestions(query: withSpace) {
                } else if withSpace.count >= 2 {
                    PredictorEngine.shared.predictSentences(
                        sentence: withSpace,
                        previousContext: prevSentences,
                        prefix: "",
                        previousWord: prevWord
                    ) { [weak self] suggestions in
                        Task { @MainActor [weak self] in
                            guard let self else { return }; guard self.isServerActive, self.predictionGeneration == expectedGen, !suggestions.isEmpty else { return }
                            self.currentCandidates = suggestions
                self.searchApps = false
                            Self.panelDiagnosticLog(finalRow: suggestions, context: prevSentences, prefix: self.lastWordPrefix, atStart: self.lastSentenceContext.trimmingCharacters(in: .whitespaces).count <= self.lastWordPrefix.count)            ; Self.testKeyLog("show n=\(suggestions.count) (reset sel)")
                            let initSel = self.initialTabIndex(for: suggestions)
                            self.selectedIndex = initSel
                            self.hasNavigatedCandidates = false
                            let allPhrases = self.allRankedPhraseCandidates()
                            CandidatePanel.shared.show(candidates: suggestions, selectedIndex: initSel, client: self.client(), rankedPhrases: self.rankedPhraseDisplays(), allRankedPhrases: allPhrases.map(\.display), allRankedPhraseValues: allPhrases.map(\.phrase), onPhraseSelect: { [weak self] display, phrase in
                                self?.candidateSelected(NSAttributedString(string: display), rankedPhrase: phrase)
                            }) { [weak self] idx in
                                guard let self, idx >= 0, idx < self.currentCandidates.count else { return }
                                self.candidateSelected(NSAttributedString(string: self.currentCandidates[idx]))
                            }
                        }
                    }
                }
            }
            return autocorrected && keyCode == 49
        }

        // Round 11: auto-capital at the start of a field, after ". " "! " "? " and after a newline (the stock-keyboard way).
        var insertedCapital = false
        if mods.isEmpty, keyCode != 51, chars.count == 1, let f = chars.first, f.isLetter, f.isLowercase,
           UserDefaults.standard.object(forKey: "AIKeyboardAutoCapitalize") as? Bool ?? true,
           !IsSecureEventInputEnabled(), !AppSuggester.isSearchBundle(client.bundleIdentifier()), (lastWordPrefix.isEmpty && atSentenceStart(client)) {
            let up = chars.uppercased()
            client.insertText(up, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
            chars = up
            insertedCapital = true
            lastLetterWasAutoCapitalized = true
            suppressNextAutoCapital = false
        }

        // Punctuation after an accepted suggestion replaces only the space we added.
        let contextBeforePunctuation = pendingSpaceCaret == nil ? nil : resolveParagraphContext(from: client)
        var replacedAutoSpace = false
        if mods.isEmpty, let expectedCaret = pendingSpaceCaret {
            replacedAutoSpace = Self.replaceAutoSpace(client: client, expectedCaret: expectedCaret, typed: chars)
        }

        // Punctuation after a word: autocorrect the word, then insert the mark ourselves.
        var punctuationCorrected = false
        if !replacedAutoSpace, keyCode != 51, chars.count == 1, ".,!?;:".contains(chars) {
            punctuationCorrected = applyAutocorrect(client: client, separator: chars)
        }

        // Backspace (51) or printable character: update predictions
        let (prevSentences, rawExistingSentence) = contextBeforePunctuation.flatMap { replacedAutoSpace ? $0 : nil } ?? resolveParagraphContext(from: client)
        let existingSentence = ((punctuationCorrected || insertedCapital) && rawExistingSentence.hasSuffix(chars))
            ? String(rawExistingSentence.dropLast(chars.count)) : (replacedAutoSpace && rawExistingSentence.hasSuffix(" ") ? String(rawExistingSentence.dropLast()) : rawExistingSentence)
        let updatedSentence: String
        if keyCode == 51 {
            if lastLetterWasAutoCapitalized && lastWordPrefix.count == 1 { suppressNextAutoCapital = true }
            lastLetterWasAutoCapitalized = false
            updatedSentence = String(existingSentence.dropLast())
            rollingBuffer = updatedSentence
        } else if chars.count == 1,
                  let scalar = chars.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar) {
            if chars.first?.isLetter == true && !insertedCapital { suppressNextAutoCapital = false; lastLetterWasAutoCapitalized = false }
            updatedSentence = existingSentence + chars
            if ".!?".contains(chars) {
                if learningAllowed() { PersonalHistoryStore.shared.recordSentence(updatedSentence) }
                appendPreviousSentence(updatedSentence, fallbackExisting: prevSentences)
                rollingBuffer = ""
            } else {
                rollingBuffer = updatedSentence
            }
        } else {
            CandidatePanel.shared.hidePanel()
            hasNavigatedCandidates = false
            predictionGeneration &+= 1
            return false
        }

        let (prevWord, currentPrefix) = extractWordContext(from: updatedSentence)
        lastSentenceContext = updatedSentence
        lastWordPrefix = currentPrefix

        predictionGeneration &+= 1
        let expectedGen = predictionGeneration
        hasNavigatedCandidates = false

        if showAppSuggestions(query: updatedSentence) { return replacedAutoSpace || punctuationCorrected || insertedCapital }
        searchApps = false
        guard CandidatePanelDecision.shouldPredict(prefix: currentPrefix, sentence: updatedSentence) else {
            return replacedAutoSpace || punctuationCorrected || insertedCapital
        }

        PredictorEngine.shared.predictSentences(
            sentence: updatedSentence,
            previousContext: prevSentences,
            prefix: currentPrefix,
            previousWord: prevWord
        ) { [weak self] suggestions in
            Task { @MainActor [weak self] in
                guard let self else { return }; guard self.isServerActive, self.predictionGeneration == expectedGen else { return }
                self.currentCandidates = suggestions
                self.searchApps = false
                Self.panelDiagnosticLog(finalRow: suggestions, context: prevSentences, prefix: self.lastWordPrefix, atStart: self.lastSentenceContext.trimmingCharacters(in: .whitespaces).count <= self.lastWordPrefix.count)            ; Self.testKeyLog("show n=\(suggestions.count) (reset sel)")
                let initSel = self.initialTabIndex(for: suggestions)
                self.selectedIndex = initSel
                self.hasNavigatedCandidates = false
                if !CandidatePanelDecision.shouldShow(candidates: suggestions, prefix: currentPrefix) {
                    CandidatePanel.shared.hidePanel()
                } else {
                    let allPhrases = self.allRankedPhraseCandidates()
                    CandidatePanel.shared.show(candidates: suggestions, selectedIndex: initSel, client: self.client(), rankedPhrases: self.rankedPhraseDisplays(), allRankedPhrases: allPhrases.map(\.display), allRankedPhraseValues: allPhrases.map(\.phrase), onPhraseSelect: { [weak self] display, phrase in
                        self?.candidateSelected(NSAttributedString(string: display), rankedPhrase: phrase)
                    }) { [weak self] idx in
                        guard let self, idx >= 0, idx < self.currentCandidates.count else { return }
                        self.candidateSelected(NSAttributedString(string: self.currentCandidates[idx]))
                    }
                }
            }
        }

        // Let macOS insert the actual keystroke normally (unless autocorrect or the auto-capital already inserted it)
        return replacedAutoSpace || punctuationCorrected || insertedCapital
    }

    static func replaceAutoSpace(client: IMKTextInput, expectedCaret: Int, typed: String) -> Bool {
        let sel = client.selectedRange()
        guard sel.length == 0, sel.location == expectedCaret, sel.location != NSNotFound, sel.location > 0 else { return false }
        let range = NSRange(location: sel.location - 1, length: 1)
        let preceding = client.attributedSubstring(from: range)?.string
        if let preceding, preceding != " " { return false }
        let after = client.attributedSubstring(from: NSRange(location: sel.location, length: 1))?.string ?? ""
        guard let replacement = CandidateAcceptance.punctuationReplacement(typed, hasAutoSpace: true, before: " ", after: after) else { return false }
        if preceding == nil {
            if let hook = blindReplaceHook { return hook(1, replacement) }
            return postBackspaceAndType(backspaces: 1, text: replacement)
        }
        client.insertText(replacement, replacementRange: range)
        return true
    }

    /// Autocorrect on commit, like the phone keyboards: replace the word just typed with a
    /// high-confidence fix plus the separator. Returns true when it replaced the text.
    /// v1.28: autocorrect / brand fixes run in every app (browsers, chat apps, Grok Bot Desktop, Office...),
    /// except terminals, code editors / IDEs and password managers, where a replaced word could change code
    /// or commands, plus search launchers. Secure fields are skipped too (secure event input).
    static let autocorrectExcludedApps: Set<String> = [
        // Terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "org.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper", "com.github.wez.wezterm",
        // Code editors / IDEs (Cursor is com.todesktop.230313mzl4w4u92; Grok Bot Desktop com.anysphere.sand is NOT excluded)
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
        "com.apple.dt.Xcode", "dev.zed.Zed", "dev.zed.Zed-Preview", "com.google.android.studio",
        "com.google.antigravity", "com.exafunction.windsurf", "com.apple.ScriptEditor2",
        "com.panic.Nova", "org.vim.MacVim", "org.gnu.Emacs",
        // Password managers
        "com.apple.Passwords", "com.apple.keychainaccess",
    ]
    static let autocorrectExcludedPrefixes: [String] = [
        "com.jetbrains.", "com.sublimetext.", "com.1password.", "com.agilebits.", "com.bitwarden.",
        "org.keepassxc.", "com.googlecode.iterm2",
    ]
    /// Apps seen mishandling a replacement in this session (see the read-back check below): no more autocorrect there.
    nonisolated(unsafe) static var autocorrectMisbehavingApps: Set<String> = []

    static func autocorrectAllowed(bundleID: String?) -> Bool {
        guard let id = bundleID, !id.isEmpty else { return false }
        if autocorrectExcludedApps.contains(id) { return false }
        if autocorrectExcludedPrefixes.contains(where: { id.hasPrefix($0) }) { return false }
        if AppSuggester.isSearchBundle(id) { return false }
        if autocorrectMisbehavingApps.contains(id) { return false }
        if IsSecureEventInputEnabled() { return false }
        return true
    }

    /// A browser address / search bar or a code-like token: the text before the caret (or the word itself)
    /// looks like a URL, path, email or identifier. Never autocorrect there.
    static func looksLikeURLOrCode(_ before: String) -> Bool {
        let t = before.trimmingCharacters(in: .whitespaces)
        if t.contains("://") || t.hasPrefix("www.") { return true }
        // Single token with URL / code punctuation ("google.com", "user@host", "src/main", "foo_bar")
        if !t.contains(" "), t.contains(where: { "/.@:_#?=&".contains($0) }) { return true }
        return false
    }

    /// The paragraph containing the caret (text before and after it, up to 600 characters each way).
    /// True at the start of a field, after a newline, or after ". " "! " "? " (no selection).
    func atSentenceStart(_ client: IMKTextInput) -> Bool {
        let sel = client.selectedRange()
        if sel.location != NSNotFound && sel.length > 0 { return false }
        if sel.location == 0 { return true }
        var context: String? = nil
        if sel.location != NSNotFound {
            let len = min(64, sel.location)
            context = client.attributedSubstring(from: NSRange(location: sel.location - len, length: len))?.string
        }
        return SentenceCapitalization.shouldCapitalize(context: context, fallbackContext: rollingBuffer, userSuppressed: suppressNextAutoCapital)
    }

    static func paragraphAroundCaret(_ client: IMKTextInput) -> String? {
        let sel = client.selectedRange()
        guard sel.location != NSNotFound, sel.location < 10_000_000 else { return nil }
        let len = client.length()
        guard len >= sel.location else { return nil }
        let start = max(0, sel.location - 600)
        let end = min(len, sel.location + sel.length + 600)
        guard end > start, let s = client.attributedSubstring(from: NSRange(location: start, length: end - start))?.string else { return nil }
        let caret = s.index(s.startIndex, offsetBy: min(s.count, sel.location - start), limitedBy: s.endIndex) ?? s.endIndex
        let before = s[..<caret], after = s[caret...]
        let pStart = before.lastIndex(where: { $0 == "\n" }).map { s.index(after: $0) } ?? s.startIndex
        let pEnd = after.firstIndex(where: { $0 == "\n" }) ?? s.endIndex
        return String(s[pStart..<pEnd])
    }

    private func applyAutocorrect(client: IMKTextInput, separator: String) -> Bool {
        if let r = Self.performAutocorrect(client: client, separator: separator) {
            lastAutocorrection = (original: r.original, corrected: r.corrected, separator: separator)
            rollingBuffer = String(r.before.dropLast(r.original.count)) + r.corrected + separator
            return true
        }
        // Electron / Chromium (Grok Bot Desktop, Chrome, Slack…): IMK often cannot expose
        // attributedSubstring / length, so the verified path returns nil. Suggestions already
        // track the typed word in rollingBuffer / lastWordPrefix — reuse that and the same
        // insertText(replacementRange:) path as candidateSelected.
        return applyAutocorrectUsingRollingWord(client: client, separator: separator)
    }

    /// Autocorrect when the client will not give us the field text. Uses lastWordPrefix /
    /// rollingBuffer for the word, then replaces via selectedRange (preferred) or HID deletes.
    private func applyAutocorrectUsingRollingWord(client: IMKTextInput, separator: String) -> Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "AIKeyboardMacAutocorrect") != nil && !defaults.bool(forKey: "AIKeyboardMacAutocorrect") { return false }
        guard let bundleID = client.bundleIdentifier(), Self.autocorrectAllowed(bundleID: bundleID) else { return false }
        let marked = client.markedRange()
        if marked.location != NSNotFound && marked.length > 0 { return false }

        var word = lastWordPrefix
        var before = rollingBuffer
        if word.isEmpty {
            guard !before.isEmpty, !before.hasSuffix(" ") else { return false }
            word = before.split(separator: " ").map(String.init).last ?? ""
        }
        guard word.count >= 2 else { return false }
        if !before.hasSuffix(word) {
            // Keep the known word only when the rolling sentence clearly ends with it.
            if before.isEmpty || before.hasSuffix(" ") { before += word } else { return false }
        }
        guard let plan = Self.planAutocorrection(word: word, before: before) else { return false }
        guard let applied = Self.applyPlannedAutocorrect(client: client, plan: plan, before: before, separator: separator, allowBlindReplace: true) else {
            return false
        }
        lastAutocorrection = (original: applied.original, corrected: applied.corrected, separator: separator)
        rollingBuffer = String(before.dropLast(applied.original.count)) + applied.corrected + separator
        lastWordPrefix = ""
        Self.testKeyLog("autocorrect-rolling ok")
        return true
    }

    /// Replaces the word just typed with a confident fix plus separator. Returns nil (and writes
    /// nothing) unless the app is allow-listed and the exact word range is verified.
    static func performAutocorrect(client: IMKTextInput, separator: String) -> (original: String, corrected: String, before: String)? {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "AIKeyboardMacAutocorrect") != nil && !defaults.bool(forKey: "AIKeyboardMacAutocorrect") { return nil }
        guard let bundleID = client.bundleIdentifier(), Self.autocorrectAllowed(bundleID: bundleID) else { return nil }
        let marked = client.markedRange()
        if marked.location != NSNotFound && marked.length > 0 { return nil }
        let sel = client.selectedRange()
        guard sel.location != NSNotFound, sel.length == 0, sel.location > 0, sel.location < 10_000_000 else { return nil }
        let docLength = client.length()
        guard docLength >= sel.location else { return nil }
        let look = min(sel.location, 64)
        guard let attr = client.attributedSubstring(from: NSRange(location: sel.location - look, length: look)) else { return nil }
        let before = attr.string
        guard before.utf16.count == look else { return nil }
        var word = ""
        for ch in before.reversed() {
            if ch.isLetter || ch == "'" || ch == "’" { word.insert(ch, at: word.startIndex) } else { break }
        }
        guard let plan = Self.planAutocorrection(word: word, before: before) else { return nil }
        let wordLen = plan.original.utf16.count
        guard wordLen <= 40, sel.location >= wordLen else { return nil }
        let range = NSRange(location: sel.location - wordLen, length: wordLen)
        // Only replace the exact last word, verified against the app's own text right before the
        // caret; if anything does not line up, do nothing.
        guard client.attributedSubstring(from: range)?.string == plan.original else { return nil }
        if range.location > 0 {
            guard let prevChar = client.attributedSubstring(from: NSRange(location: range.location - 1, length: 1))?.string,
                  prevChar.count == 1, prevChar.first.map({ $0.isWhitespace || "\"(“".contains($0) }) == true else { return nil }
        }
        guard client.selectedRange().location == sel.location else { return nil }
        return Self.applyPlannedAutocorrect(client: client, plan: plan, before: before, separator: separator, allowBlindReplace: false)
    }

    /// Shared correction decision for the verified IMK path and the rolling-buffer Electron fallback.
    static func planAutocorrection(word: String, before: String) -> (original: String, corrected: String)? {
        guard word.count >= 2, !word.contains("'"), !word.contains("’"), word.allSatisfy({ $0.isASCII }) else { return nil }
        guard before.hasSuffix(word) else { return nil }
        let head = before.dropLast(word.count)
        if Self.looksLikeURLOrCode(before) { return nil }
        if let prev = head.last, !(prev.isWhitespace || "\"(“".contains(prev)) { return nil }
        if word == word.uppercased() { return nil }
        let store = PersonalHistoryStore.shared
        let brand = store.brandFix(for: word)   // brand before mid-caps bail
        if brand == nil && word.dropFirst().contains(where: { $0.isUppercase }) { return nil }
        let trimmedHead = head.trimmingCharacters(in: .whitespaces)
        let atSentenceStart = trimmedHead.isEmpty || ".!?\n".contains(trimmedHead.last!)
        if brand == nil && word.first?.isUppercase == true && !atSentenceStart { return nil }
        let agreement = brand == nil ? store.agreementCorrection(for: word, context: String(head)) : nil
        guard let fix = brand ?? agreement ?? store.autocorrection(for: word), brand != nil || fix.lowercased() != word.lowercased() else { return nil }
        if brand == nil && !PersonalHistoryStore.numberAgreementOK(context: String(head), phrase: fix) { return nil }
        if brand == nil && agreement == nil && !store.isOverrideCorrection(word) {
            // System dictionary veto: never "fix" a word macOS considers correctly spelled.
            let r = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            if r.location == NSNotFound { return nil }
        }
        var replacement = fix
        if brand == nil, word.first?.isUppercase == true, let first = replacement.first {
            replacement = first.uppercased() + replacement.dropFirst()
        }
        return (original: word, corrected: replacement)
    }

    /// Insert the planned correction. When allowBlindReplace is true (Electron fallback), skip
    /// the post-replacement read-back that needs attributedSubstring — use the candidateSelected
    /// replace-range path, or HID backspaces if selectedRange is unavailable.
    static func applyPlannedAutocorrect(client: IMKTextInput, plan: (original: String, corrected: String), before: String, separator: String, allowBlindReplace: Bool) -> (original: String, corrected: String, before: String)? {
        guard let bundleID = client.bundleIdentifier() else { return nil }
        let wordLen = plan.original.utf16.count
        guard wordLen > 0, wordLen <= 40 else { return nil }
        let sel = client.selectedRange()
        if sel.location != NSNotFound, sel.length == 0, sel.location >= wordLen, sel.location < 10_000_000 {
            let range = NSRange(location: sel.location - wordLen, length: wordLen)
            if allowBlindReplace, let got = client.attributedSubstring(from: range)?.string, got != plan.original {
                // Client can read text and it does not match our rolling word — do not guess.
                return nil
            }
            let native = Self.nativeTextApps.contains(bundleID)
            let docLength = client.length()
            let snapBefore = (!allowBlindReplace && !native && docLength >= sel.location)
                ? Self.snapshotAroundCaret(client, caret: sel.location, docLength: docLength) : nil
            client.insertText(plan.corrected + separator, replacementRange: range)
            if let snap = snapBefore {
                switch Self.verifyReplacement(client: client, snapshot: snap, range: range, inserted: plan.corrected + separator, original: plan.original, docLengthBefore: docLength) {
                case .ok, .unknown:
                    break
                case .unchanged:
                    return nil
                case .damaged:
                    Self.autocorrectMisbehavingApps.insert(bundleID)
                    Self.restoreSnapshot(client: client, snapshot: snap, range: range, inserted: plan.corrected + separator,
                                         separatorLength: (separator as NSString).length)
                    return nil
                }
            }
            return (original: plan.original, corrected: plan.corrected, before: before)
        }

        guard allowBlindReplace else { return nil }
        // Electron / Chromium (Grok Bot Desktop, Chrome, WhatsApp, Slack) report selectedRange() == NSNotFound,
        // length() == 0, attributedSubstring == nil over IMK. Post backspaces + replacement text in one FIFO
        // CGEvent stream so WindowServer delivers them strictly in order (no race with insertText).
        let textToType = plan.corrected + separator
        if let hook = Self.blindReplaceHook {
            guard hook(wordLen, textToType) else { return nil }
            return (original: plan.original, corrected: plan.corrected, before: before)
        }
        guard Self.postBackspaceAndType(backspaces: wordLen, text: textToType) else {
            Self.testKeyLog("autocorrect-rolling cgevent-failed loc=\(sel.location)")
            return nil
        }
        Self.testKeyLog("autocorrect-rolling cgevent-ok bs=\(wordLen)")
        return (original: plan.original, corrected: plan.corrected, before: before)
    }

    static let autocorrectEventTag: Int64 = 0x544B4143  // "TKAC"
    nonisolated(unsafe) static var synthesizingRemaining: Int = 0
    nonisolated(unsafe) static var synthesizingUntil: CFAbsoluteTime = 0
    /// Test hook so mock tests can verify the FIFO backspace+type fallback without posting HID events.
    nonisolated(unsafe) static var blindReplaceHook: ((Int, String) -> Bool)? = nil

    static func postBackspaceAndType(backspaces: Int, text: String) -> Bool {
        guard backspaces > 0, backspaces <= 40, !text.isEmpty, text.utf16.count <= 64 else { return false }
        guard CGPreflightPostEventAccess() else { return false }
        guard let src = CGEventSource(stateID: .hidSystemState) else { return false }
        let units = Array(text.utf16)
        synthesizingRemaining += backspaces + units.count
        synthesizingUntil = CFAbsoluteTimeGetCurrent() + 0.75
        for _ in 0..<backspaces {
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0x33, keyDown: true),
                  let up = CGEvent(keyboardEventSource: src, virtualKey: 0x33, keyDown: false) else { return false }
            down.setIntegerValueField(.eventSourceUserData, value: autocorrectEventTag)
            up.setIntegerValueField(.eventSourceUserData, value: autocorrectEventTag)
            down.post(tap: .cghidEventTap) // tcc-allow: gated by CGPreflightPostEventAccess above, never requests
            up.post(tap: .cghidEventTap) // tcc-allow: same gate
        }
        for u in units {
            var ch = u
            let vk: CGKeyCode = (u == 0x20) ? 0x31 : 0
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: vk, keyDown: true),
                  let up = CGEvent(keyboardEventSource: src, virtualKey: vk, keyDown: false) else { return false }
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
            down.setIntegerValueField(.eventSourceUserData, value: autocorrectEventTag)
            up.setIntegerValueField(.eventSourceUserData, value: autocorrectEventTag)
            down.post(tap: .cghidEventTap) // tcc-allow: gated by CGPreflightPostEventAccess above, never requests
            up.post(tap: .cghidEventTap) // tcc-allow: same gate
        }
        return true
    }

    /// Native Cocoa text apps honour IMK replacement ranges exactly; they skip the read-back check.
    static let nativeTextApps: Set<String> = [
        "com.apple.TextEdit", "com.apple.Notes", "com.apple.mail", "com.apple.MobileSMS",
        "com.apple.iWork.Pages", "com.apple.Stickies"
    ]

    struct CaretSnapshot { let text: String; let start: Int; let caret: Int }

    static func snapshotAroundCaret(_ client: IMKTextInput, caret: Int, docLength: Int) -> CaretSnapshot? {
        let start = max(0, caret - 600)
        let end = min(docLength, caret + 600)
        guard end >= start, let t = client.attributedSubstring(from: NSRange(location: start, length: end - start))?.string,
              t.utf16.count == end - start else { return nil }
        return CaretSnapshot(text: t, start: start, caret: caret)
    }

    enum ReplacementCheck { case ok, unchanged, damaged, unknown }

    /// Reads the app's text back after a replacement and compares it with the expected result.
    static func verifyReplacement(client: IMKTextInput, snapshot: CaretSnapshot, range: NSRange, inserted: String, original: String, docLengthBefore: Int = 0) -> ReplacementCheck {
        let docTailAfterSnapshot = docLengthBefore - (snapshot.start + (snapshot.text as NSString).length)
        let ns = snapshot.text as NSString
        let localRange = NSRange(location: range.location - snapshot.start, length: range.length)
        guard localRange.location >= 0, localRange.location + localRange.length <= ns.length else { return .unknown }
        let expected = ns.replacingCharacters(in: localRange, with: inserted) as NSString
        let expectedCaret = range.location + (inserted as NSString).length
        let sel = client.selectedRange()
        guard sel.location != NSNotFound, sel.location < 10_000_000 else { return .unknown }
        let len = client.length()
        func read(_ start: Int, _ end: Int) -> String? {
            guard start >= 0, end >= start, end <= len else { return nil }
            if end == start { return "" }
            guard let t = client.attributedSubstring(from: NSRange(location: start, length: end - start))?.string,
                  t.utf16.count == end - start else { return nil }
            return t
        }
        let insertedLen = (inserted as NSString).length
        // The text after the caret must be untouched.
        let suffix = ns.substring(from: localRange.location + localRange.length)
        let suffixLen = (suffix as NSString).length
        func suffixIntact(afterCaret: Int) -> Bool {
            guard suffixLen > 0 else { return true }
            guard let got = read(afterCaret, afterCaret + suffixLen) else { return false }
            return got == suffix
        }
        // Nothing inserted, nothing replaced.
        let oldEnd = snapshot.start + ns.length
        if sel.location == snapshot.caret, sel.length == 0, let got = read(snapshot.start, oldEnd), got == snapshot.text {
            return .unchanged
        }
        // Some apps ignore replacementRange and insert at the caret instead: "iphone" + "iPhone " = "iphoneiPhone ".
        // Then the word is still right before the inserted text; remove it.
        let appendedCaret = snapshot.caret + insertedLen
        if sel.location == appendedCaret, sel.length == 0, suffixIntact(afterCaret: appendedCaret),
           read(range.location, snapshot.caret) == original,
           read(snapshot.caret, appendedCaret) == inserted,
           read(snapshot.start, range.location) == ns.substring(to: localRange.location) {
            client.insertText("", replacementRange: NSRange(location: range.location, length: range.length))
            let s2 = client.selectedRange()
            if s2.location == expectedCaret, read(snapshot.start, snapshot.start + expected.length) == expected as String { return .ok }
            return .damaged
        }
        // Replaced correctly?
        if sel.location == expectedCaret, sel.length == 0, suffixIntact(afterCaret: expectedCaret) {
            let newEnd = snapshot.start + expected.length
            if let got = read(snapshot.start, newEnd) {
                return got == expected as String ? .ok : .damaged
            }
            // The app does not let us read its text back: accept only if the length matches.
            let expectedLen = snapshot.start + expected.length + max(0, docTailAfterSnapshot)
            _ = expectedLen
            return .unknown
        }
        return .damaged
    }

    /// Best-effort restore after a damaged replacement. Only when the app reports the caret right after the
    /// inserted text: if the word start still holds the original word, the app appended instead of replacing and
    /// ignored our removal, so delete the inserted text; if it holds the replacement, put the original word back.
    static func restoreSnapshot(client: IMKTextInput, snapshot: CaretSnapshot, range: NSRange, inserted: String, separatorLength: Int) {
        let insertedLen = (inserted as NSString).length
        let sel = client.selectedRange()
        guard sel.length == 0 else { return }
        if sel.location == snapshot.caret + insertedLen,
           client.attributedSubstring(from: range)?.string != nil,
           client.attributedSubstring(from: NSRange(location: snapshot.caret, length: insertedLen))?.string == inserted,
           range.location + range.length == snapshot.caret {
            // appended duplicate: remove the inserted text after the original word
            let original = (snapshot.text as NSString).substring(with: NSRange(location: range.location - snapshot.start, length: range.length))
            if client.attributedSubstring(from: range)?.string == original {
                client.insertText("", replacementRange: NSRange(location: snapshot.caret, length: insertedLen))
                return
            }
        }
        let replLen = insertedLen - separatorLength
        guard replLen > 0 else { return }
        let span = NSRange(location: range.location, length: replLen)
        let original = (snapshot.text as NSString).substring(with: NSRange(location: range.location - snapshot.start, length: range.length))
        let replacement = (inserted as NSString).substring(to: replLen)
        guard sel.location == span.location + insertedLen || sel.location == span.location + replLen,
              client.attributedSubstring(from: span)?.string == replacement else { return }
        client.insertText(original, replacementRange: span)
    }

    private func undoAutocorrect(_ undo: (original: String, corrected: String, separator: String), client: IMKTextInput) -> Bool {
        let tail = undo.corrected + undo.separator
        let len = tail.utf16.count
        guard let bundleID = client.bundleIdentifier(), Self.autocorrectAllowed(bundleID: bundleID), len > 0, len <= 48 else { return false }
        let sel = client.selectedRange()
        if sel.location != NSNotFound, sel.length == 0, sel.location >= len {
            if let got = client.attributedSubstring(from: NSRange(location: sel.location - len, length: len))?.string,
               got != tail { return false }
            client.insertText(undo.original, replacementRange: NSRange(location: sel.location - len, length: len))
            PersonalHistoryStore.shared.rejectAutocorrection(original: undo.original)
            return true
        }
        if sel.location == NSNotFound, Self.postBackspaceAndType(backspaces: len, text: undo.original) {
            PersonalHistoryStore.shared.rejectAutocorrection(original: undo.original)
            return true
        }
        return false
    }

    /// The candidate index that pressing Tab (without arrow navigation) will accept.
    private func initialTabIndex(for suggestions: [String]) -> Int {
        guard suggestions.count > 1, !lastWordPrefix.isEmpty,
              suggestions[0] == lastWordPrefix,
              !suggestions[1].lowercased().elementsEqual(lastWordPrefix.lowercased()) else { return 0 }
        return 1
    }

    override func candidates(_ sender: Any!) -> [Any]! {
        return currentCandidates
    }

    func refreshAfterSelection(sentence: String) {
        lastSentenceContext = sentence; lastWordPrefix = ""
        predictionGeneration &+= 1; let gen = predictionGeneration
        PredictorEngine.shared.predictSentences(sentence: sentence, previousContext: "", prefix: "", previousWord: "") { [weak self] suggestions in
            Task { @MainActor [weak self] in
                guard let self, self.isServerActive, self.predictionGeneration == gen, !suggestions.isEmpty else { CandidatePanel.shared.hidePanel(); return }
                self.currentCandidates = suggestions
                let allPhrases = self.allRankedPhraseCandidates()
                CandidatePanel.shared.show(candidates: suggestions, selectedIndex: self.initialTabIndex(for: suggestions), client: self.client(), rankedPhrases: self.rankedPhraseDisplays(), allRankedPhrases: allPhrases.map(\.display), allRankedPhraseValues: allPhrases.map(\.phrase), onPhraseSelect: { [weak self] display, phrase in self?.candidateSelected(NSAttributedString(string: display), rankedPhrase: phrase) }) { [weak self] idx in
                    guard let self, idx >= 0, idx < self.currentCandidates.count else { return }
                    self.candidateSelected(NSAttributedString(string: self.currentCandidates[idx]))
                }
            }
        }
    }
    override func candidateSelected(_ candidateString: NSAttributedString!) {
        candidateSelected(candidateString, rankedPhrase: nil)
    }

    private func candidateSelected(_ candidateString: NSAttributedString!, rankedPhrase: String?) {
        guard let selected = candidateString?.string,
              let client = self.client() else { return }

        autoSpaceCaret = nil
        predictionGeneration &+= 1

        // One space after an accepted word, never two. Decide it BEFORE inserting (the text field's
        // selection can lag behind the insert) and insert word + space as one string.
        if searchApps {
            // App suggestion in a search box: replace the whole query, no trailing space (Return then opens it).
            let sel = client.selectedRange()
            if sel.location != NSNotFound, sel.location >= searchQueryLen {
                client.insertText(selected, replacementRange: NSRange(location: sel.location - searchQueryLen, length: searchQueryLen))
            } else {
                client.insertText(selected, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
            }
            AppSuggester.shared.recordPick(selected)
            Self.testKeyLog("accepted search app")
            searchApps = false; rollingBuffer = selected; lastWordPrefix = ""; lastSentenceContext = selected
            currentCandidates = []; selectedIndex = 0; hasNavigatedCandidates = false
            refreshAfterSelection(sentence: rollingBuffer)
            return
        }
        let preSel = client.selectedRange()
        var nextIsSpaceBefore = false
        if preSel.location != NSNotFound,
           let nextAttr = client.attributedSubstring(from: NSRange(location: preSel.location + preSel.length, length: 1)),
           CandidateAcceptance.nextIsSeparator(nextAttr.string.first) {
            nextIsSpaceBefore = true
        }
        let anywhere = NSRange(location: NSNotFound, length: NSNotFound)

        let completionContext = !lastWordPrefix.isEmpty && lastSentenceContext.lowercased().hasSuffix(lastWordPrefix.lowercased())
            ? String(lastSentenceContext.dropLast(lastWordPrefix.count)) : lastSentenceContext
        let rankedSentence: String?
        if !IsSecureEventInputEnabled(), let rankedPhrase, PersonalHistoryStore.rankedPhraseDisplay(rankedPhrase, context: completionContext) == selected {
            rankedSentence = rankedPhrase
        } else {
            rankedSentence = PersonalHistoryStore.shared.phrasePromptSentences(sentence: lastSentenceContext, prefix: lastWordPrefix, allowPersonal: !IsSecureEventInputEnabled()).first {
                PersonalHistoryStore.rankedPhraseDisplay($0, context: completionContext) == selected
            }
        }
        let plan = rankedSentence.map {
            CandidateAcceptance.phrasePlan(selected: $0, sentence: lastSentenceContext, nextIsSpace: nextIsSpaceBefore)
        } ?? CandidateAcceptance.plan(selected: selected, sentence: lastSentenceContext, wordPrefix: lastWordPrefix, nextIsSpace: nextIsSpaceBefore)
        if plan.replaceUTF16 > 0, preSel.location != NSNotFound, preSel.location >= plan.replaceUTF16 {
            let replaceRange = NSRange(location: preSel.location - plan.replaceUTF16, length: plan.replaceUTF16)
            client.insertText(plan.insert, replacementRange: replaceRange)
            if rollingBuffer.hasSuffix(lastWordPrefix) {
                rollingBuffer = String(rollingBuffer.dropLast(lastWordPrefix.count)) + plan.insert
            } else {
                rollingBuffer += plan.insert
            }
        } else if !plan.insert.isEmpty {
            client.insertText(plan.insert, replacementRange: anywhere)
            rollingBuffer += plan.insert
        }
        if !selected.hasSuffix(" "), !nextIsSpaceBefore, plan.insert.hasSuffix(" "),
           preSel.location != NSNotFound, preSel.length == 0, preSel.location >= plan.replaceUTF16 {
            autoSpaceCaret = preSel.location - plan.replaceUTF16 + plan.insert.utf16.count
        }

        if !learningAllowed() {
            // Nothing learned in coding/AI apps.
        } else if rankedSentence != nil || selected.contains(" ") {
            PersonalHistoryStore.shared.markGenerated(rankedSentence ?? selected, context: lastSentenceContext)  // not his typed words: never learned as his sentence
        } else {
            let (prevWord, _) = extractWordContext(from: lastSentenceContext)
            // 1.8: accepting the literal typed fragment does not learn it as a word.
            if selected != lastWordPrefix || PersonalHistoryStore.shared.isPresentableWord(selected) {
                PersonalHistoryStore.shared.recordWord(selected, previousWord: prevWord ?? "")
            }
        }

        lastWordPrefix = ""
        currentCandidates = []
        selectedIndex = 0
        hasNavigatedCandidates = false
        CandidatePanel.shared.hidePanel()
    }

    /// 1.67 panel harness: drive the actual Mac IMK phrase row with synthetic keystroke state.
    func rankedPhraseDisplaysForTesting(sentence: String, prefix: String) -> [String] {
        lastSentenceContext = sentence
        lastWordPrefix = prefix
        return rankedPhraseDisplays()
    }

    private func rankedPhraseDisplays() -> [String] {
        Self.rankedPhraseDisplays(sentence: lastSentenceContext, prefix: lastWordPrefix,
                                  secure: IsSecureEventInputEnabled())
    }

    private func allRankedPhraseCandidates() -> [(display: String, phrase: String)] {
        Self.allRankedPhraseCandidates(sentence: lastSentenceContext, prefix: lastWordPrefix,
                                       secure: IsSecureEventInputEnabled())
    }

    private func highlightSelectedCandidate(in candidatesWindow: IMKCandidates?) {
        guard let candidatesWindow, !currentCandidates.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), currentCandidates.count - 1)
        let candidateID = candidatesWindow.candidateIdentifier(atLineNumber: idx)
        if candidateID != NSNotFound {
            candidatesWindow.selectCandidate(withIdentifier: candidateID)
        }
    }

    private func appendPreviousSentence(_ sentence: String, fallbackExisting: String) {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let combined = fallbackExisting.isEmpty ? trimmed : fallbackExisting + " " + trimmed
        rollingPreviousSentences = String(combined.suffix(320))
    }

    static func trimLeadingSpaces(_ s: String) -> String {
        String(s.drop { $0 == " " || $0 == "\t" })
    }

    private func resolveParagraphContext(from client: IMKTextInput) -> (previousSentences: String, currentSentence: String) {
        let sel = client.selectedRange()
        // v1.32: a readable caret at position 0 means there is no text before the cursor (field emptied by
        // Send, or cursor moved to the start). Do not fall back to the rolling buffer, which may still hold
        // the message that was just sent ("Fix it" -> stale prefix "it").
        if sel.location == 0 {
            rollingBuffer = ""
            lastWordPrefix = ""
            return (rollingPreviousSentences, "")
        }
        if sel.location != NSNotFound, sel.location > 0 {
            let lookback = min(sel.location, 400)
            let range = NSRange(location: sel.location - lookback, length: lookback)
            if let attr = client.attributedSubstring(from: range) {
                let raw = attr.string
                let boundaries = CharacterSet(charactersIn: ".!?\n")
                if let lastBreak = raw.rangeOfCharacter(from: boundaries, options: .backwards) {
                    let prev = String(raw[..<lastBreak.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let curr = Self.trimLeadingSpaces(String(raw[lastBreak.upperBound...]))   // 1.5: keep a trailing space ("the A" was read as "theA")
                    rollingPreviousSentences = String(prev.suffix(320))
                    rollingBuffer = curr
                    return (rollingPreviousSentences, curr)
                }
                let curr = Self.trimLeadingSpaces(raw)
                rollingBuffer = curr
                return (rollingPreviousSentences, curr)
            }
        }
        return (rollingPreviousSentences, rollingBuffer)
    }

    private func extractWordContext(from sentence: String) -> (previousWord: String?, prefix: String) {
        if sentence.hasSuffix(" ") {
            let words = sentence.split(separator: " ").map(String.init)
            return (words.last, "")
        }
        let words = sentence.split(separator: " ").map(String.init)
        let prefix = words.last ?? ""
        let prev = words.count >= 2 ? words[words.count - 2] : nil
        return (prev, prefix)
    }

    /// Apps where Jordan talks to coding/AI assistants or runs commands. Text typed there (prompts,
    /// code, commands) is not his messaging style, and editors such as Cursor report half-typed words,
    /// so nothing is learned from them.
    static let noLearningApps: Set<String> = [
        // Code editors and terminals only. Chat apps (Grok Bot / com.anysphere.sand, ChatGPT, Claude) are where he writes prose: learn it.
        "com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "com.google.antigravity", "com.exafunction.windsurf", "com.apple.dt.Xcode"
    ]

    private var searchApps = false
    private var searchQueryLen = 0
    /// In Spotlight / Raycast / Alfred / Launchpad: suggest apps (ranked by use) instead of words. False: not a search box or no app matches.
    private func showAppSuggestions(query: String) -> Bool {
        guard let client = self.client(), AppSuggester.isSearchBundle(client.bundleIdentifier()) else { return false }
        let matches = AppSuggester.shared.suggest(query: query, limit: 6)
        guard !matches.isEmpty else { return false }
        searchApps = true
        searchQueryLen = query.utf16.count
        currentCandidates = matches
        selectedIndex = 0
        hasNavigatedCandidates = false
        Self.panelDiagnosticLog(finalRow: matches, context: "", prefix: query, atStart: false); Self.testKeyLog("show n=\(matches.count) (reset sel) search-apps")
        CandidatePanel.shared.show(candidates: matches, selectedIndex: 0, client: client) { [weak self] idx in
            guard let self, idx >= 0, idx < self.currentCandidates.count else { return }
            self.candidateSelected(NSAttributedString(string: self.currentCandidates[idx]))
        }
        return true
    }

    private func learningAllowed() -> Bool {
        if AppSuggester.isSearchBundle(client()?.bundleIdentifier()) { return false }   // search boxes are learned separately
        // Never learn from password / secure fields: secure event input is on while one has focus.
        if IsSecureEventInputEnabled() { return false }
        guard let bundle = client()?.bundleIdentifier() else { return true }
        return !Self.noLearningApps.contains(bundle)
    }

    /// End-to-end test hook: only while the tester flag file exists, log key handling (key codes, never characters).
    static func testKeyLog(_ line: String) {
        let flag = NSHomeDirectory() + "/Library/Application Support/TemkarKeys/candidate_dump.on"
        guard FileManager.default.fileExists(atPath: flag) else { return }
        let url = URL(fileURLWithPath: "/tmp/aikeyboard_keys.log")
        let data = (line + "\n").data(using: .utf8)!
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() } else { try? data.write(to: url) }
    }

    private func recordCommittedText(from sentence: String, isReturn: Bool) {
        guard learningAllowed() else { return }
        let words = sentence.split(separator: " ").map(String.init)
        if let lastWord = words.last, PersonalHistoryStore.shared.typoCorrection(for: lastWord) == nil {
            let prevWord = words.count >= 2 ? words[words.count - 2] : ""
            PersonalHistoryStore.shared.recordWord(lastWord, previousWord: prevWord)
        }
        if isReturn {
            PersonalHistoryStore.shared.recordSentence(sentence)
        }
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu(title: "TemkarKeys \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
        let personaRoot = NSMenuItem(title: "Persona: \(PersonalHistoryStore.activePersona.label)", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "Persona")
        for p in PersonalHistoryStore.UserPersona.allCases {
            let item = NSMenuItem(title: p.label, action: #selector(selectPersona(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = p.rawValue
            item.state = (PersonalHistoryStore.activePersona == p) ? .on : .off
            sub.addItem(item)
        }
        personaRoot.submenu = sub
        let stampTop = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"; let titleItem = NSMenuItem(title: "TemkarKeys \(stampTop)", action: nil, keyEquivalent: ""); titleItem.isEnabled = false; menu.addItem(titleItem); menu.addItem(NSMenuItem.separator()); menu.addItem(personaRoot)
        menu.addItem(NSMenuItem.separator())
        let cloudStatus = NSMenuItem(title: CloudAISettingsWindow.menuStatus, action: nil, keyEquivalent: "")
        cloudStatus.isEnabled = false
        menu.addItem(cloudStatus)
        let settings = NSMenuItem(title: "Settings…", action: #selector(openCloudAISettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem.separator())
        let stamp = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        let versionItem = NSMenuItem(title: "TemkarKeys v\(stamp)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        return menu
    }

    @objc private func openCloudAISettings() {
        CloudAISettingsWindow.show()
    }

    @objc private func selectPersona(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let p = PersonalHistoryStore.UserPersona(rawValue: raw) {
            PersonalHistoryStore.activePersona = p
        }
    }
}


extension AIKeyboardController {
    /// Support diagnostic, always on (no typed text is recorded): version,
    /// candidate count and whether surrounding context was captured.
    /// Readable at ~/Library/Application Support/TemkarKeys/panel-diagnostic.log
    /// and in the unified log (subsystem com.local.inputmethod.TemkarKeys).
    static func panelDiagnosticLog(finalRow: [String], context: String, prefix: String, atStart: Bool) {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        let status = WindowContextReader.shared.captureStatus
        let scoredContext = [context, status.context].filter { !$0.isEmpty }.joined(separator: "\n")
        let f = PersonalHistoryStore.panelDiagnosticFields(finalRow: finalRow, context: scoredContext, prefix: prefix, atStart: atStart); let line = CandidatePanelDecision.diagnosticLine(version: version, candidateCount: finalRow.count, contextCaptured: status.captured, prefixCount: prefix.count, topCandidate: f.topCandidate, pinned: f.pinned, contextScore: f.contextScore) + " windowCapture=\(status.reason)"
        imkLogger.info("\(line, privacy: .public)")
        let dir = NSHomeDirectory() + "/Library/Application Support/TemkarKeys"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir + "/panel-diagnostic.log")
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 65536 {
            try? FileManager.default.removeItem(at: url)
        }
        let data = (line + "\n").data(using: .utf8)!
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() } else { try? data.write(to: url) }
    }
}

extension AIKeyboardController {
    // Static entry point for the Mac panel harness: IMKInputController init rejects mock clients (no real IMK client in CI), so the harness cannot instantiate a controller. This is the same computation rankedPhraseDisplays() performs per keystroke.
    static func rankedPhraseDisplays(sentence: String, prefix: String, secure: Bool) -> [String] {
        guard !secure else { return [] }
        let context = !prefix.isEmpty && sentence.lowercased().hasSuffix(prefix.lowercased()) ? String(sentence.dropLast(prefix.count)) : sentence
        return PersonalHistoryStore.shared.phrasePromptSentences(sentence: sentence, prefix: prefix, allowPersonal: true).map { PersonalHistoryStore.rankedPhraseDisplay($0, context: context) }
    }

    static func allRankedPhraseCandidates(sentence: String, prefix: String, secure: Bool) -> [(display: String, phrase: String)] {
        guard !secure else { return [] }
        let context = !prefix.isEmpty && sentence.lowercased().hasSuffix(prefix.lowercased()) ? String(sentence.dropLast(prefix.count)) : sentence
        let row = PersonalHistoryStore.shared.phrasePromptSentences(sentence: sentence, prefix: prefix, allowPersonal: true)
        let expanded = PersonalHistoryStore.shared.phrasePromptSentences(sentence: sentence, prefix: prefix, allowPersonal: true, limit: .max)
        let preservedRow = row.map { (display: PersonalHistoryStore.rankedPhraseDisplay($0, context: context), phrase: $0) }
        var seen = Set(preservedRow.map { $0.display.lowercased() })
        let extra = expanded.compactMap { phrase -> (display: String, phrase: String)? in
            let display = PersonalHistoryStore.rankedPhraseDisplay(phrase, context: context)
            return seen.insert(display.lowercased()).inserted ? (display, phrase) : nil
        }
        return preservedRow + extra
    }
}








