import Cocoa
import Carbon
import Foundation
import InputMethodKit

// 1.67 panel-level harness (Mac): drives the ACTUAL AIKeyboardController phrase-row
// computation and the ACTUAL CandidatePanel rendering state with synthetic keystroke
// sequences. Not a device test: no real IMK client/app receives these keystrokes, and IMKInputController init rejects mock clients, so the controller computation is driven via its static entry point (same code path as the instance method).
final class PanelMockClient: NSObject, IMKTextInput {
    var text = ""
    var marked = ""
    func insertText(_ string: Any!, replacementRange: NSRange) { text += "\(string!)" }
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) { marked = "\(string!)" }
    func unmarkText() { marked = "" }
    func selectedRange() -> NSRange { NSRange(location: text.utf16.count, length: 0) }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: text.utf16.count, length: marked.utf16.count) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! { NSAttributedString(string: "") }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func characterIndex(for point: NSPoint) -> Int { 0 }
    func firstRect(forCharacterRange range: NSRange) -> NSRect { NSRect(x: 0, y: 0, width: 1, height: 1) }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle rect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! { [:] }
    func length() -> Int { text.utf16.count }
    func bundleIdentifier() -> String! { "com.temkar.panel-harness" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsUnicode() -> Bool { true }
    func overrideKeyboard(withKeyboardNamed name: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func firstRect(forCharacterRange range: NSRange, actualRange: UnsafeMutablePointer<NSRange>!) -> NSRect { NSRect(x: 0, y: 0, width: 1, height: 1) }
    func characterIndex(for point: NSPoint, tracking: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { 0 }
    func uniqueClientIdentifierString() -> String! { "panel-harness" }
    
}

@main
struct MacPanelHarness {
    static var failures = 0
    static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        FileHandle.standardError.write(Data("\(condition ? "PASS" : "FAIL") Mac panel: \(name) \(detail)\n".utf8))
        if !condition { failures += 1 }
    }
    static func main() {
        FileHandle.standardError.write(Data("Mac panel harness: starting; system secure input=\(IsSecureEventInputEnabled())\n".utf8))
        _ = NSApplication.shared
        FileHandle.standardError.write(Data("Mac panel harness: AppKit initialized; screens=\(NSScreen.screens.count)\n".utf8))
        let mock = PanelMockClient()
        var selectedExpandedPhrase: String?
        check("secure input suppresses compact phrases", AIKeyboardController.rankedPhraseDisplays(sentence: "", prefix: "", secure: true).isEmpty)
        check("secure input suppresses expanded phrases", AIKeyboardController.allRankedPhraseCandidates(sentence: "", prefix: "", secure: true).isEmpty)
        // IMKInputController init rejects mock clients (no real IMK client in CI); static controller entry used below.
        func rendered(sentence: String, prefix: String) -> [String] {
            let row = AIKeyboardController.rankedPhraseDisplays(sentence: sentence, prefix: prefix, secure: false)
            let all = AIKeyboardController.allRankedPhraseCandidates(sentence: sentence, prefix: prefix, secure: false).map(\.display)
            check("expanded phrase prefix for \(sentence.isEmpty ? "empty" : sentence)", Array(all.prefix(row.count)) == row)
            FileHandle.standardError.write(Data("Mac panel harness: rendering \(sentence.isEmpty ? "empty" : sentence)\n".utf8))
            CandidatePanel.shared.show(candidates: row.isEmpty ? ["—"] : row, selectedIndex: 0, client: mock, rankedPhrases: row, allRankedPhrases: all, onPhraseSelect: { display, _ in selectedExpandedPhrase = display }) { _ in }
            return CandidatePanel.shared.renderedPhraseCandidatesForTesting
        }
        // Synthetic keystroke sequence: empty -> type Thank -> mid-sentence -> backspace.
        let empty = rendered(sentence: "", prefix: "")
        check("empty field shows top-5 phrase prompts", empty.count == 5, "\(empty)")
        let expandedEmpty = AIKeyboardController.allRankedPhraseCandidates(sentence: "", prefix: "", secure: false).map(\.display)
        check("expanded list preserves the existing row prefix", Array(expandedEmpty.prefix(empty.count)) == empty, "\(expandedEmpty)")
        check("expanded list includes more ranked phrases", expandedEmpty.count > empty.count, "row=\(empty.count) all=\(expandedEmpty.count)")
        check("panel retains every expanded phrase candidate", CandidatePanel.shared.renderedAllPhraseCandidatesForTesting == expandedEmpty)
        let beyondRowIndex = empty.count
        if expandedEmpty.indices.contains(beyondRowIndex) {
            CandidatePanel.shared.selectExpandedPhraseForTesting(at: beyondRowIndex)
            check("expanded phrase selection preserves its display", selectedExpandedPhrase == expandedEmpty[beyondRowIndex])
        } else {
            check("expanded phrase selection preserves its display", false, "no phrase beyond compact row")
        }
        CandidatePanel.shared.togglePhraseListForTesting()
        check("phrase list expands", CandidatePanel.shared.isPhraseListExpandedForTesting)
        CandidatePanel.shared.togglePhraseListForTesting()
        check("phrase list closes", !CandidatePanel.shared.isPhraseListExpandedForTesting)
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
    extension PanelMockClient {
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func string(from range: NSRange, actualRange: UnsafeMutablePointer<NSRange>!) -> String! { "" }


    }

