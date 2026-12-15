import Cocoa
import InputMethodKit

final class RectClient: NSObject, IMKTextInput {
    var bundle: String; var first: NSRect; var line: NSRect; var pos = 10
    init(bundle: String, first: NSRect, line: NSRect) { self.bundle = bundle; self.first = first; self.line = line }
    func insertText(_ string: Any!, replacementRange: NSRange) {}
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {}
    func selectedRange() -> NSRange { NSRange(location: pos, length: 0) }
    func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! { NSAttributedString(string: "") }
    func length() -> Int { pos }
    func characterIndex(for point: NSPoint, tracking mappingMode: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { 0 }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable : Any]! { lineRect?.pointee = line; return [:] }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { bundle }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "mock-" + bundle }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { "" }
    func firstRect(forCharacterRange aRange: NSRange, actualRange: NSRangePointer!) -> NSRect { first }
}

@main
struct CaretMock {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        UserDefaults.standard.removeObject(forKey: "AIKeyboardLastCaretByApp")
        let scr = NSScreen.screens.first!.frame
        print("screen", NSStringFromRect(scr), "mouse", NSStringFromPoint(NSEvent.mouseLocation))
        func step(_ name: String, _ c: RectClient) {
            c.pos += 1
            CandidatePanel.shared.show(candidates: ["because", "before", "being"], selectedIndex: 0, client: c, onSelect: { _ in })
            let f = CandidatePanel.shared.frame
            let topGap = scr.maxY - f.maxY
            print(topGap < 80 ? "FAIL(top)" : "ok      ", name, "panel=", NSStringFromRect(f), "gapFromTop=", Int(topGap))
        }
        let garbage = NSRect(x: 1.6e-314, y: 82733, width: 1.6e-314, height: -1)
        step("TextEdit valid caret", RectClient(bundle: "com.apple.TextEdit", first: NSRect(x: 300, y: 600, width: 1, height: 18), line: .zero))
        step("Notes valid caret near bottom", RectClient(bundle: "com.apple.Notes", first: NSRect(x: 500, y: 30, width: 1, height: 18), line: .zero))
        let cur = RectClient(bundle: "com.anysphere.sand", first: garbage, line: NSRect(x: 858, y: 177, width: 1, height: 20))
        step("Cursor real line rect", cur)
        cur.line = NSRect(x: 456, y: 1084, width: 1, height: 12); step("Cursor bogus top rect #1", cur)
        step("Cursor bogus top rect #2", cur)
        let cur2 = RectClient(bundle: "com.anysphere.sand", first: garbage, line: NSRect(x: 456, y: 1084, width: 1, height: 12))
        step("Cursor new field, bogus only (uses saved app caret)", cur2)
        UserDefaults.standard.removeObject(forKey: "AIKeyboardLastCaretByApp")
        let cur3 = RectClient(bundle: "com.example.fresh", first: garbage, line: NSRect(x: 456, y: 1084, width: 1, height: 12))
        step("Fresh app, bogus only (mouse or screen bottom)", cur3)
        step("WhatsApp all zero", RectClient(bundle: "net.whatsapp.WhatsApp", first: .zero, line: .zero))
        step("Zero caret at origin (0,0)", RectClient(bundle: "com.x.zero", first: NSRect(x: 0, y: 0, width: 0, height: 0), line: .zero))
        step("Caret in menu bar y=1100", RectClient(bundle: "com.x.menu", first: NSRect(x: 600, y: 1100, width: 1, height: 16), line: .zero))
        CandidatePanel.shared.hidePanel()
    }
}
