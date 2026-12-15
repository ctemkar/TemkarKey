import Cocoa
import InputMethodKit

final class MockClient: NSObject, IMKTextInput {
    var text: String
    var bundle: String
    var lying: Bool
    var writes: [String] = []
    init(text: String, bundle: String, lying: Bool = false) { self.text = text; self.bundle = bundle; self.lying = lying }
    var ns: NSString { text as NSString }
    func insertText(_ string: Any!, replacementRange: NSRange) {
        let s = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        writes.append("insert[\(s)]@\(replacementRange.location),\(replacementRange.length)")
        if replacementRange.location == NSNotFound { text += s } else { text = ns.replacingCharacters(in: replacementRange, with: s) }
    }
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) { writes.append("marked") }
    func selectedRange() -> NSRange { NSRange(location: ns.length, length: 0) }
    func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        if lying { return NSAttributedString(string: ns.substring(with: NSRange(location: 0, length: min(range.length, ns.length)))) }
        guard range.location >= 0, range.location + range.length <= ns.length else { return nil }
        return NSAttributedString(string: ns.substring(with: range))
    }
    func length() -> Int { ns.length }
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
        func run(_ name: String, _ text: String, _ bundle: String, lying: Bool = false, sep: String = " ", expect: String?) {
            let c = MockClient(text: text, bundle: bundle, lying: lying)
            let r = AIKeyboardController.performAutocorrect(client: c, separator: sep)
            let ok: Bool
            if let expect { ok = c.text == expect && c.writes.count == 1 } else { ok = c.writes.isEmpty && c.text == text }
            print(ok ? "PASS" : "FAIL", name, "->", c.text.debugDescription, c.writes, r.map { "\($0.original)->\($0.corrected)" } ?? "nil")
        }
        run("TextEdit becasue", "I said becasue", "com.apple.TextEdit", expect: "I said because ")
        run("TextEdit sentence-start Becasue", "Becasue", "com.apple.TextEdit", expect: "Because ")
        run("TextEdit punctuation adn", "this adn", "com.apple.TextEdit", sep: ",", expect: "this and,")
        run("TextEdit valid word quite", "it is quite", "com.apple.TextEdit", expect: nil)
        run("Cursor (Electron) never written", "Long document text\nwith many lines becasue", "com.anysphere.sand", expect: nil)
        run("Chrome never written", "hello becasue", "com.google.Chrome", expect: nil)
        run("Safari never written", "hello becasue", "com.apple.Safari", expect: nil)
        run("Lying client in allow-listed app", "first words then becasue", "com.apple.TextEdit", lying: true, expect: nil)
        run("Mid-word (no space before)", "foo.becasue", "com.apple.TextEdit", expect: nil)
        UserDefaults.standard.set(false, forKey: "AIKeyboardMacAutocorrect")
        run("Kill switch off", "I said becasue", "com.apple.TextEdit", expect: nil)
        UserDefaults.standard.removeObject(forKey: "AIKeyboardMacAutocorrect")
    }
}
