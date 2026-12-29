import AppKit

// Solves the iOS keyboard's real vertical constraints (KeyboardLayout.swift) with AppKit
// Auto Layout. Not a device test: UIKit's keyboard hosting is not reproduced.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@main
struct IOSLayoutTest {
    @MainActor static func main() {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL") iOS layout: \(name) \(detail)")
        }
        let sizes: [(String, CGFloat, CGFloat)] = [("S", 42, 176), ("L", 44, 240), ("XL", 46, 310)]
        for (size, candidate, keyRows) in sizes {
            for listMode in [false, true] {
                let total = KeyboardLayout.totalHeight(candidate: candidate, keys: keyRows, listMode: listMode)
                let phraseHeight = KeyboardLayout.phraseHeight(listMode: listMode)
                check("\(size) total = bars + keys + 14", total == phraseHeight + candidate + keyRows + 14, "\(total)")
                // Requested height; less and more than requested; only just bars; zero (first layout pass).
                let barsBottom = KeyboardLayout.topInset + phraseHeight + KeyboardLayout.barGap + candidate
                for height in [total, total - 70, barsBottom + 8, 0, total + 30] {
                    let container = FlippedView()
                    let phrase = NSView(), words = NSView(), keys = NSView()
                    container.translatesAutoresizingMaskIntoConstraints = false
                    for v in [phrase, words, keys] {
                        v.translatesAutoresizingMaskIntoConstraints = false
                        container.addSubview(v)
                    }
                    let vertical = KeyboardLayout.vertical(container: container, phraseBar: phrase, wordBar: words,
                                                           keys: keys, candidateHeight: candidate, listMode: listMode)
                    var constraints = vertical.all + [
                        container.widthAnchor.constraint(equalToConstant: 390),
                        container.heightAnchor.constraint(equalToConstant: height),
                        // The key stack's required row spacing (3 x 7) gives it a minimum height.
                        keys.heightAnchor.constraint(greaterThanOrEqualToConstant: 21)
                    ]
                    for v in [phrase, words, keys] {
                        constraints.append(v.leadingAnchor.constraint(equalTo: container.leadingAnchor))
                        constraints.append(v.trailingAnchor.constraint(equalTo: container.trailingAnchor))
                    }
                    NSLayoutConstraint.activate(constraints)
                    container.layoutSubtreeIfNeeded()
                    let p = phrase.frame, w = words.frame, k = keys.frame
                    let detail = "host=\(height) phrase=\(p.minY)..\(p.maxY) words=\(w.minY)..\(w.maxY) keys=\(k.minY)..\(k.maxY)"
                    // The open list may shrink when the keyboard is short; every other bar is fixed.
                    let phraseOK = listMode && height < total ? p.height <= phraseHeight && p.height > 0
                        : p.height == phraseHeight
                    check("\(size) list=\(listMode) bars full height",
                          phraseOK && w.height == candidate && p.minY >= 0, detail)
                    if height > 0 {
                        check("\(size) list=\(listMode) bars inside keyboard", w.maxY <= height, detail)
                    }
                    check("\(size) list=\(listMode) no overlap", p.maxY <= w.minY && w.maxY <= k.minY, detail)
                    if height >= total - 70 {
                        check("\(size) list=\(listMode) keys end at bottom inset",
                              abs(k.maxY - (height - KeyboardLayout.bottomInset)) < 0.5, detail)
                    }
                }
            }
        }
        // Phrase list OPEN, toggled the way the controller does it, then closed again.
        for (size, candidate, keyRows) in sizes {
            let closed = KeyboardLayout.totalHeight(candidate: candidate, keys: keyRows, listMode: false)
            let open = KeyboardLayout.totalHeight(candidate: candidate, keys: keyRows, listMode: true)
            // Granted in full; not grown at all; partly grown (landscape-style cap).
            for height in [open, closed, closed + 40] {
                let container = FlippedView()
                let phrase = NSView(), words = NSView(), keys = NSView()
                container.translatesAutoresizingMaskIntoConstraints = false
                for v in [phrase, words, keys] {
                    v.translatesAutoresizingMaskIntoConstraints = false
                    container.addSubview(v)
                }
                let vertical = KeyboardLayout.vertical(container: container, phraseBar: phrase, wordBar: words,
                                                       keys: keys, candidateHeight: candidate, listMode: false)
                let host = container.heightAnchor.constraint(equalToConstant: closed)
                var constraints = vertical.all + [
                    host,
                    container.widthAnchor.constraint(equalToConstant: 390),
                    keys.heightAnchor.constraint(greaterThanOrEqualToConstant: 21)
                ]
                for v in [phrase, words, keys] {
                    constraints.append(v.leadingAnchor.constraint(equalTo: container.leadingAnchor))
                    constraints.append(v.trailingAnchor.constraint(equalTo: container.trailingAnchor))
                }
                NSLayoutConstraint.activate(constraints)
                container.layoutSubtreeIfNeeded()

                KeyboardLayout.setListMode(true, vertical)
                host.constant = height
                container.layoutSubtreeIfNeeded()
                var p = phrase.frame, w = words.frame, k = keys.frame
                var detail = "host=\(height) phrase=\(p.minY)..\(p.maxY) words=\(w.minY)..\(w.maxY) keys=\(k.minY)..\(k.maxY)"
                check("\(size) open list fully inside keyboard",
                      p.minY >= 0 && p.maxY <= height && p.height >= KeyboardLayout.minListHeight, detail)
                check("\(size) open list above words and keys", p.maxY <= w.minY && w.maxY <= k.minY, detail)
                check("\(size) open keys usable and inside",
                      k.height >= min(keyRows, KeyboardLayout.minListKeysHeight) && k.maxY <= height, detail)
                if height == open {
                    check("\(size) open full size", p.height == 132 && k.height == keyRows, detail)
                }

                KeyboardLayout.setListMode(false, vertical)
                host.constant = closed
                container.layoutSubtreeIfNeeded()
                p = phrase.frame; w = words.frame; k = keys.frame
                detail = "phrase=\(p.height) words=\(w.height) keys=\(k.height)"
                check("\(size) closed again restores bars and keys",
                      p.height == 40 && w.height == candidate && k.height == keyRows, detail)
            }
        }
        // The bottom pin must yield before the host height (999) or bars, or short layouts conflict.
        check("keys bottom pin is breakable", KeyboardLayout.keysBottomPriority.rawValue < 999, "")
        if failures > 0 { print("FAIL iOS layout: \(failures) failure(s)"); exit(1) }
        print("PASS iOS layout")
    }
}
