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
                    check("\(size) list=\(listMode) bars full height",
                          p.height == phraseHeight && w.height == candidate && p.minY >= 0, detail)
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
        // The bottom pin must yield before the host height (999) or bars, or short layouts conflict.
        check("keys bottom pin is breakable", KeyboardLayout.keysBottomPriority.rawValue < 999, "")
        if failures > 0 { print("FAIL iOS layout: \(failures) failure(s)"); exit(1) }
        print("PASS iOS layout")
    }
}
