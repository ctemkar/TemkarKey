#if canImport(UIKit)
import UIKit
typealias KeyboardLayoutView = UIView
typealias KeyboardLayoutPriority = UILayoutPriority
#else
import AppKit
typealias KeyboardLayoutView = NSView
typealias KeyboardLayoutPriority = NSLayoutConstraint.Priority
#endif

/// v1.80 basics layout. One fixed stack, top to bottom, in every mode:
///   candidate (word) bar -> phrase bar/list -> keys
/// The candidate bar is first so nothing can push it off the top or clip it.
/// Phrase-list mode does NOT change the total keyboard height: the list
/// takes the keys' area (keys are hidden by the controller), so iOS never
/// has to re-grant a taller keyboard mid-toggle -- that re-grant is what
/// left the phrase screen below the fold / the candidate bar clipped.
enum KeyboardLayout {
    static let candidateBarHeight: CGFloat = 42
    static let phraseBarHeight: CGFloat = 40
    static let topInset: CGFloat = 3
    static let barSpacing: CGFloat = 3
    static let barGap: CGFloat = 3
    static let keysTopSpacing: CGFloat = 4
    static let bottomInset: CGFloat = 4
    static let keysBottomPriority = KeyboardLayoutPriority(998)

    struct Vertical {
        let wordTop: NSLayoutConstraint
        let wordHeight: NSLayoutConstraint
        let phraseTop: NSLayoutConstraint
        let phraseHeight: NSLayoutConstraint
        /// List mode only: the list ends at the keyboard bottom, whatever height iOS granted.
        let listBottom: NSLayoutConstraint
        let keysTop: NSLayoutConstraint
        let keysBottom: NSLayoutConstraint
        let keys: KeyboardLayoutView
    }

    static func totalHeight(candidate candidateHeight: CGFloat, keys keysHeight: CGFloat, listMode: Bool) -> CGFloat {
        // Identical in both modes by construction.
        _ = listMode
        return topInset + candidateHeight + barSpacing
            + phraseBarHeight + keysTopSpacing + keysHeight + bottomInset
    }

    static func vertical(container: KeyboardLayoutView, phraseBar: KeyboardLayoutView, wordBar: KeyboardLayoutView,
                         keys: KeyboardLayoutView, candidateHeight: CGFloat, listMode: Bool) -> Vertical {
        let wordTop = wordBar.topAnchor.constraint(equalTo: container.topAnchor, constant: topInset)
        let wordHeight = wordBar.heightAnchor.constraint(equalToConstant: candidateHeight)
        let phraseTop = phraseBar.topAnchor.constraint(equalTo: wordBar.bottomAnchor, constant: barSpacing)
        let phraseHeight = phraseBar.heightAnchor.constraint(equalToConstant: phraseBarHeight)
        let listBottom = phraseBar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottomInset)
        listBottom.priority = keysBottomPriority
        let keysTop = keys.topAnchor.constraint(equalTo: phraseBar.bottomAnchor, constant: keysTopSpacing)
        let keysBottom = keys.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottomInset)
        // Only the keys give way if iOS grants less height than requested; the bars never do.
        keysBottom.priority = keysBottomPriority
        NSLayoutConstraint.activate([wordTop, wordHeight, phraseTop, keysBottom])
        let v = Vertical(wordTop: wordTop, wordHeight: wordHeight, phraseTop: phraseTop, phraseHeight: phraseHeight,
                         listBottom: listBottom, keysTop: keysTop, keysBottom: keysBottom, keys: keys)
        setListMode(listMode, v)
        return v
    }

    /// Phrase list mode: the keys are hidden and the list takes their area (same total height).
    static func setListMode(_ listMode: Bool, _ v: Vertical) {
        v.keys.isHidden = listMode
        if listMode {
            NSLayoutConstraint.deactivate([v.phraseHeight, v.keysTop])
            NSLayoutConstraint.activate([v.listBottom])
        } else {
            NSLayoutConstraint.deactivate([v.listBottom])
            NSLayoutConstraint.activate([v.phraseHeight, v.keysTop])
        }
    }
}
