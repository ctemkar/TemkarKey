import Cocoa
import Foundation
import InputMethodKit

// 1.67 panel-level harness (Mac): drives the ACTUAL AIKeyboardController phrase-row
// computation and the ACTUAL CandidatePanel rendering state with synthetic keystroke
// sequences. Not a device test: no real IMK client/app receives these keystrokes.
final class PanelMockClient: NSObject, IMKTextInput {
    var text = ""
    func insertText(_ string: Any!, replacementRange: NSRange) { text += "\(string!)" }
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {}
    func unmarkText() {}
    func selectedRange() -> NSRange { NSRange(location: text.utf16.count, length: 0) }
    func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! { NSAttributedString(string: "") }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func characterIndex(for point: NSPoint) -> Int { 0 }
    func firstRect(forCharacterRange range: NSRange) -> NSRect { NSRect(x: 0, y: 0, width: 1, height: 1) }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle rect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! { [:] }
    func length() -> Int { text.utf16.count }
    func bundleIdentifier() -> String! { "com.temkar.panel-harness" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsUnicode() -> Bool { true }
    func uniqueClientIdentifierString() -> String! { "panel-harness" }
}

@main
struct MacPanelHarness {
    static var failures = 0
    static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        print("\(condition ? "PASS" : "FAIL") Mac panel: \(name) \(detail)")
        if !condition { failures += 1 }
    }
    static func main() {
        _ = NSApplication.shared
        let mock = PanelMockClient()
        let controller = AIKeyboardController(server: nil, delegate: nil, client: mock)
        func rendered(sentence: String, prefix: String) -> [String] {
            let row = controller.rankedPhraseDisplaysForTesting(sentence: sentence, prefix: prefix)
            CandidatePanel.shared.show(candidates: row.isEmpty ? ["—"] : row, rankedPhrases: row, correction: nil, showEmojiButton: false, showTranslateButton: false, showProofreadButton: false, client: mock, replacementRange: NSRange(location: NSNotFound, length: 0))
            return CandidatePanel.shared.renderedPhraseCandidatesForTesting
        }
        // Synthetic keystroke sequence: empty -> type Thank -> mid-sentence -> backspace.
        let empty = rendered(sentence: "", prefix: "")
        check("empty field shows top-5 phrase prompts", empty.count == 5, "\(empty)")
        var previous = empty
        for typed in ["T", "Th", "Tha", "Than", "Thank"] {
            let row = rendered(sentence: typed, prefix: typed)
            check("typing \(typed) filters phrase row", !row.isEmpty && row.allSatisfy { $0.lowercased().hasPrefix(typed.lowercased()) }, "\(row)")
            previous = row
        }
        check("Thank row differs from empty top-5", previous != empty)
        let mid = rendered(sentence: "Hi Thank", prefix: "Thank")
        check("mid-sentence continuation changes row", !mid.isEmpty && mid.allSatisfy { $0.lowercased().contains("thank") }, "\(mid)")
        let back = rendered(sentence: "Than", prefix: "Than")
        check("backspace updates row", back.allSatisfy { $0.lowercased().hasPrefix("than") }, "\(back)")
        let cleared = rendered(sentence: "", prefix: "")
        check("backspace to empty restores top-5", cleared == empty, "\(cleared)")
        CandidatePanel.shared.hidePanel()
        if failures > 0 { print("FAIL Mac panel harness: \(failures) failure(s)"); exit(1) }
        print("PASS Mac panel harness: all keystroke sequences")
    }
}
