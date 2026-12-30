import AppKit
// v1.80: candidate bar first (always visible), phrase below it, keys last.
// Phrase-list mode keeps the SAME total height (list takes keys area).
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") { if !ok { failures += 1 }; print("\(ok ? "PASS" : "FAIL") iOS layout: \(name) \(detail)") }
final class FlippedView: NSView { override var isFlipped: Bool { true } }
let sizes: [(String, CGFloat, CGFloat)] = [("S", 42, 176), ("L", 44, 240), ("XL", 46, 310)]
for (size, candidate, keyRows) in sizes {
    let totalClosed = KeyboardLayout.totalHeight(candidate: candidate, keys: keyRows, listMode: false)
    let totalOpen = KeyboardLayout.totalHeight(candidate: candidate, keys: keyRows, listMode: true)
    check("\(size) total same both modes", totalClosed == totalOpen, "\(totalClosed) vs \(totalOpen)")
    for listMode in [false, true] {
        let container = FlippedView(); container.translatesAutoresizingMaskIntoConstraints = false
        let phrase = NSView(), words = NSView(), keys = NSView()
        for v in [phrase, words, keys] { v.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(v) }
        let vertical = KeyboardLayout.vertical(container: container, phraseBar: phrase, wordBar: words, keys: keys, candidateHeight: candidate, listMode: listMode, keysHeight: keyRows)
        var constraints = vertical.all + [container.widthAnchor.constraint(equalToConstant: 390), container.heightAnchor.constraint(equalToConstant: totalClosed), keys.heightAnchor.constraint(greaterThanOrEqualToConstant: 21)]
        for v in [phrase, words, keys] { constraints += [v.leadingAnchor.constraint(equalTo: container.leadingAnchor), v.trailingAnchor.constraint(equalTo: container.trailingAnchor)] }
        NSLayoutConstraint.activate(constraints)
        container.layoutSubtreeIfNeeded()
        let p = phrase.frame, w = words.frame, k = keys.frame
        let detail = "words=\(w.minY)..\(w.maxY) phrase=\(p.minY)..\(p.maxY) keys=\(k.minY)..\(k.maxY) total=\(totalClosed)"
        check("\(size) list=\(listMode) candidate first at top", abs(w.minY - KeyboardLayout.topInset) < 0.5 && w.height == candidate, detail)
        check("\(size) list=\(listMode) phrase below candidate, fully visible", p.minY >= w.maxY && p.maxY <= totalClosed, detail)
        if listMode { check("\(size) phrase list fully visible", p.height > KeyboardLayout.phraseBarHeight && p.maxY <= totalClosed - KeyboardLayout.bottomInset + 0.5, detail) }
        else { check("\(size) keys below phrase inside", k.minY >= p.maxY && k.maxY <= totalClosed, detail) }
    }
}
if failures > 0 { exit(1) }
print("ios_layout: PASS")
