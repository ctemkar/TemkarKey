import Cocoa
import InputMethodKit

final class MockClient: NSObject, IMKTextInput {
    var text: String
    var bundle: String
    var lying: Bool
    /// "normal", "append" (ignores replacementRange, inserts at caret), "wipe" (replacement clears the field), "ignore" (writes nothing)
    var mode: String
    var writes: [String] = []
    var writesCount = 0
    init(text: String, bundle: String, lying: Bool = false, mode: String = "normal") { self.text = text; self.bundle = bundle; self.lying = lying; self.mode = mode }
    var ns: NSString { text as NSString }
    func insertText(_ string: Any!, replacementRange: NSRange) {
        let s = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        writes.append("insert[\(s)]@\(replacementRange.location),\(replacementRange.length)")
        writesCount += 1
        switch mode {
        case "appendfix" where writesCount > 1:
            if replacementRange.location == NSNotFound { text += s } else { text = ns.replacingCharacters(in: replacementRange, with: s) }
        case "append", "appendfix": text += s
        case "ignore": break
        case "wipe": text = replacementRange.location == NSNotFound ? text + s : s
        case "whole": if replacementRange.location != NSNotFound { text = s } else { text += s }
        default: if replacementRange.location == NSNotFound { text += s } else { text = ns.replacingCharacters(in: replacementRange, with: s) }
        }
    }
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) { writes.append("marked") }
    func selectedRange() -> NSRange {
        if mode == "chromium_nosel" { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: ns.length, length: 0)
    }
    func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        if mode == "chromium_blind" || mode == "chromium_nosel" { return nil }
        if lying { return NSAttributedString(string: ns.substring(with: NSRange(location: 0, length: min(range.length, ns.length)))) }
        guard range.location >= 0, range.location + range.length <= ns.length else { return nil }
        return NSAttributedString(string: ns.substring(with: range))
    }
    func length() -> Int { (mode == "chromium_blind" || mode == "chromium_nosel") ? 0 : ns.length }
    func characterIndex(for point: NSPoint, tracking mappingMode: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { 0 }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable : Any]! { [:] }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { bundle }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "mock" }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { attributedSubstring(from: range)?.string }
    func firstRect(forCharacterRange aRange: NSRange, actualRange: NSRangePointer!) -> NSRect { .zero }
}

@main
struct MockTest {
    @MainActor static func main() {
        func run(_ name: String, _ text: String, _ bundle: String, lying: Bool = false, sep: String = " ", mode: String = "normal", expect: String?, allowWrites: Bool = false, allowChanged: Bool = false) {
            let c = MockClient(text: text, bundle: bundle, lying: lying, mode: mode)
            let r = AIKeyboardController.performAutocorrect(client: c, separator: sep)
            var ok: Bool
            if let expect { ok = c.text == expect && c.writes.count >= 1 } else { ok = (allowWrites || c.writes.isEmpty) && (allowChanged || c.text == text) && r == nil }
            if allowChanged { ok = ok && AIKeyboardController.autocorrectMisbehavingApps.contains(bundle) }
            print(ok ? "PASS" : "FAIL", name, "->", c.text.debugDescription, c.writes, r.map { "\($0.original)->\($0.corrected)" } ?? "nil")
        }
        run("TextEdit becasue", "I said becasue", "com.apple.TextEdit", expect: "I said because ")
        run("TextEdit sentence-start Becasue", "Becasue", "com.apple.TextEdit", expect: "Because ")
        run("TextEdit punctuation adn", "this adn", "com.apple.TextEdit", sep: ",", expect: "this and,")
        var punctuationFailures = 0
        for mark in ["?", ".", ",", "!", ";", ":", "%", ")", "]"] {
            let c = MockClient(text: "word ", bundle: "com.apple.TextEdit")
            let ok = AIKeyboardController.replaceAutoSpace(client: c, expectedCaret: 5, typed: mark)
            let expected = "word" + mark + (["?", ".", "!"].contains(mark) ? " " : "")
            let passed = ok && c.text == expected
            if !passed { punctuationFailures += 1 }
            print(passed ? "PASS" : "FAIL", "accepted space \(mark)", "->", c.text.debugDescription)
        }
        do {
            let c = MockClient(text: "word ", bundle: "com.apple.TextEdit")
            let unchanged = !AIKeyboardController.replaceAutoSpace(client: c, expectedCaret: 4, typed: "?") &&
                !AIKeyboardController.replaceAutoSpace(client: c, expectedCaret: 5, typed: "x") && c.text == "word "
            if !unchanged { punctuationFailures += 1 }
            print(unchanged ? "PASS" : "FAIL", "changed caret and letter preserve space")
        }
        do {
            let c = MockClient(text: "word ", bundle: "com.google.Chrome", mode: "chromium_blind")
            AIKeyboardController.blindReplaceHook = { count, text in
                c.text = String(c.text.dropLast(count)) + text
                return true
            }
            let ok = AIKeyboardController.replaceAutoSpace(client: c, expectedCaret: 5, typed: "?") && c.text == "word? "
            AIKeyboardController.blindReplaceHook = nil
            if !ok { punctuationFailures += 1 }
            print(ok ? "PASS" : "FAIL", "blind client punctuation", "->", c.text.debugDescription)
        }
        if punctuationFailures > 0 { exit(1) }
        run("TextEdit valid word quite", "it is quite", "com.apple.TextEdit", expect: nil)
        for (name, bundle) in [("Grok Bot Desktop", "com.anysphere.sand"), ("Chrome", "com.google.Chrome"), ("Safari", "com.apple.Safari"),
                               ("WhatsApp", "net.whatsapp.WhatsApp"), ("LINE", "jp.naver.line.mac"), ("Slack", "com.tinyspeck.slackmacgap"),
                               ("TextEdit", "com.apple.TextEdit"), ("Word", "com.microsoft.Word")] {
            run("\(name) iphone->iPhone", "my iphone", bundle, expect: "my iPhone ")
            run("\(name) becasue->because", "I said becasue", bundle, expect: "I said because ")
        }
        for (name, bundle) in [("Terminal", "com.apple.Terminal"), ("iTerm2", "com.googlecode.iterm2"), ("Warp", "dev.warp.Warp-Stable"),
                               ("VS Code", "com.microsoft.VSCode"), ("Cursor", "com.todesktop.230313mzl4w4u92"), ("Xcode", "com.apple.dt.Xcode"),
                               ("IntelliJ", "com.jetbrains.intellij"), ("Sublime", "com.sublimetext.4"), ("Zed", "dev.zed.Zed"),
                               ("1Password", "com.1password.1password"), ("Bitwarden", "com.bitwarden.desktop"), ("Spotlight", "com.apple.Spotlight")] {
            run("\(name) skipped", "my iphone", bundle, expect: nil)
            run("\(name) skipped typo", "I said becasue", bundle, expect: nil)
        }
        run("URL-like token skipped", "https://iphone", "com.google.Chrome", expect: nil)
        run("Domain-like token skipped", "www.iphone", "com.google.Chrome", expect: nil)
        run("Path-like skipped", "src/becasue", "com.anysphere.sand", expect: nil)
        run("Sentence with URL earlier still fixed", "see apple.com for iphone", "com.google.Chrome", expect: "see apple.com for iPhone ")
        run("Append-mode app repaired", "my iphone", "com.google.Chrome", mode: "appendfix", expect: "my iPhone ")
        run("Append-only app detected + disabled", "my iphone", "net.whatsapp.WhatsApp", mode: "append", expect: nil, allowWrites: true, allowChanged: true)
        run("Whole-text replace app detected + disabled", "hello there my iphone", "jp.naver.line.mac", mode: "whole", expect: nil, allowWrites: true, allowChanged: true)
        run("Chrome ignore mode unchanged", "my iphone", "com.google.Chrome", mode: "ignore", expect: nil, allowWrites: true)
        run("Chrome wipe mode detected + app disabled", "my iphone", "com.anysphere.sand", mode: "wipe", expect: nil, allowWrites: true, allowChanged: true)
        run("Disabled app stays skipped", "my iphone", "com.anysphere.sand", expect: nil)
        run("Lying client in allow-listed app", "first words then becasue", "com.apple.TextEdit", lying: true, expect: nil)
        run("Mid-word (no space before)", "foo.becasue", "com.apple.TextEdit", expect: nil)
        AIKeyboardController.autocorrectMisbehavingApps.remove("com.anysphere.sand")
        // v1.30: Electron/Chromium blind client (length()==0, attributedSubstring==nil, selectedRange valid)
        func runRolling(_ name: String, _ text: String, _ word: String, _ bundle: String, sep: String = " ", mode: String = "chromium_blind", expect: String?) {
            let c = MockClient(text: text, bundle: bundle, mode: mode)
            var applied: (original: String, corrected: String, before: String)? = nil
            if AIKeyboardController.autocorrectAllowed(bundleID: bundle),
               let plan = AIKeyboardController.planAutocorrection(word: word, before: text) {
                applied = AIKeyboardController.applyPlannedAutocorrect(client: c, plan: plan, before: text, separator: sep, allowBlindReplace: true)
            }
            let ok: Bool
            if let expect { ok = c.text == expect && applied != nil } else { ok = c.writes.isEmpty && c.text == text && applied == nil }
            print(ok ? "PASS" : "FAIL", name, "->", c.text.debugDescription, c.writes, applied.map { "\($0.original)->\($0.corrected)" } ?? "nil")
        }
        runRolling("Electron blind iphone->iPhone", "my iphone", "iphone", "com.anysphere.sand", expect: "my iPhone ")
        runRolling("Chrome blind iphone->iPhone", "my iphone", "iphone", "com.google.Chrome", expect: "my iPhone ")
        runRolling("Electron blind quicly->quickly", "do it quicly", "quicly", "com.anysphere.sand", expect: "do it quickly ")
        runRolling("Chrome blind becasue->because", "I said becasue", "becasue", "com.google.Chrome", expect: "I said because ")
        runRolling("Electron blind punctuation iphone.", "my iphone", "iphone", "com.anysphere.sand", sep: ".", expect: "my iPhone.")
        // Electron / Chromium where selectedRange() == NSNotFound: exercises FIFO CGEvent backspace+type hook
        do {
            let c = MockClient(text: "my iphone", bundle: "com.anysphere.sand", mode: "chromium_nosel")
            var gotBS = 0, gotText = ""
            AIKeyboardController.blindReplaceHook = { bs, txt in
                gotBS = bs; gotText = txt
                c.text = String(c.text.dropLast(bs)) + txt
                return true
            }
            defer { AIKeyboardController.blindReplaceHook = nil }
            let plan = AIKeyboardController.planAutocorrection(word: "iphone", before: "my iphone")!
            let applied = AIKeyboardController.applyPlannedAutocorrect(client: c, plan: plan, before: "my iphone", separator: " ", allowBlindReplace: true)
            let ok = applied != nil && gotBS == 6 && gotText == "iPhone " && c.text == "my iPhone "
            print(ok ? "PASS" : "FAIL", "Electron no-sel FIFO CGEvent iphone->iPhone ->", c.text.debugDescription, "bs=\(gotBS)")
        }
        do {
            let c = MockClient(text: "do it quicly", bundle: "com.google.Chrome", mode: "chromium_nosel")
            var gotBS = 0, gotText = ""
            AIKeyboardController.blindReplaceHook = { bs, txt in
                gotBS = bs; gotText = txt
                c.text = String(c.text.dropLast(bs)) + txt
                return true
            }
            defer { AIKeyboardController.blindReplaceHook = nil }
            let plan = AIKeyboardController.planAutocorrection(word: "quicly", before: "do it quicly")!
            let applied = AIKeyboardController.applyPlannedAutocorrect(client: c, plan: plan, before: "do it quicly", separator: " ", allowBlindReplace: true)
            let ok = applied != nil && gotBS == 6 && gotText == "quickly " && c.text == "do it quickly "
            print(ok ? "PASS" : "FAIL", "Chrome no-sel FIFO CGEvent quicly->quickly ->", c.text.debugDescription, "bs=\(gotBS)")
        }
        runRolling("Terminal blind skipped", "my iphone", "iphone", "com.apple.Terminal", expect: nil)
        runRolling("VS Code blind skipped", "do it quicly", "quicly", "com.microsoft.VSCode", expect: nil)
        runRolling("URL token blind skipped", "https://iphone", "iphone", "com.google.Chrome", expect: nil)
        runRolling("Path token blind skipped", "src/becasue", "becasue", "com.anysphere.sand", expect: nil)
        UserDefaults.standard.set(false, forKey: "AIKeyboardMacAutocorrect")
        run("Kill switch off", "I said becasue", "com.apple.TextEdit", expect: nil)
        UserDefaults.standard.removeObject(forKey: "AIKeyboardMacAutocorrect")
    }
}
