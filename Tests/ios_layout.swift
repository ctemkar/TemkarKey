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
        // iOS may grant less than requested (e.g. landscape): bars must not give way.
        for granted in [totalClosed, totalClosed - 60] {
            let container = FlippedView(); container.translatesAutoresizingMaskIntoConstraints = false
            let phrase = NSView(), words = NSView(), keys = NSView()
            for v in [phrase, words, keys] { v.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(v) }
            let vertical = KeyboardLayout.vertical(container: container, phraseBar: phrase, wordBar: words, keys: keys, candidateHeight: candidate, listMode: !listMode)
            KeyboardLayout.setListMode(listMode, vertical)   // exercise the toggle, not only the initial state
            var constraints = [container.widthAnchor.constraint(equalToConstant: 390), container.heightAnchor.constraint(equalToConstant: granted), keys.heightAnchor.constraint(greaterThanOrEqualToConstant: 21)]
            for v in [phrase, words, keys] { constraints += [v.leadingAnchor.constraint(equalTo: container.leadingAnchor), v.trailingAnchor.constraint(equalTo: container.trailingAnchor)] }
            NSLayoutConstraint.activate(constraints)
            container.layoutSubtreeIfNeeded()
            let p = phrase.frame, w = words.frame, k = keys.frame
            let detail = "words=\(w.minY)..\(w.maxY) phrase=\(p.minY)..\(p.maxY) keys=\(k.minY)..\(k.maxY) total=\(totalClosed) granted=\(granted)"
            let tag = "\(size) list=\(listMode) granted=\(Int(granted))"
            check("\(tag) candidate first, full height", abs(w.minY - KeyboardLayout.topInset) < 0.5 && w.height == candidate, detail)
            check("\(tag) phrase below candidate, fully visible", p.minY >= w.maxY && p.maxY <= granted && p.height >= KeyboardLayout.phraseBarHeight, detail)
            if listMode {
                check("\(tag) keys hidden", keys.isHidden, detail)
                check("\(tag) list ends at bottom inset", abs(p.maxY - (granted - KeyboardLayout.bottomInset)) < 0.5, detail)
            } else {
                check("\(tag) keys below phrase, inside", !keys.isHidden && k.minY >= p.maxY && k.maxY <= granted, detail)
                check("\(tag) phrase bar designed height", p.height == KeyboardLayout.phraseBarHeight, detail)
            }
        }
    }
}
if failures > 0 { exit(1) }
print("ios_layout: PASS")
