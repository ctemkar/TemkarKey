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
    /// Kept for source compatibility; list height is derived below.
    static let minListHeight: CGFloat = 132
    static let minListKeysHeight: CGFloat = 0
    static let keysBottomPriority = KeyboardLayoutPriority(998)

    struct Vertical {
        let phraseTop: NSLayoutConstraint
        let phraseHeight: NSLayoutConstraint
        let phraseMinHeight: NSLayoutConstraint?
        let wordTop: NSLayoutConstraint
        let wordHeight: NSLayoutConstraint
        let keysTop: NSLayoutConstraint
        let keysMinHeight: NSLayoutConstraint?
        let keysBottom: NSLayoutConstraint
        let keysHeight: CGFloat
        var all: [NSLayoutConstraint] { [wordTop, wordHeight, phraseTop, phraseHeight, keysTop, keysBottom] }
    }

    /// Height of the keys area for a given candidate height is not needed:
    /// callers pass the full keys height via totalHeight's keysHeight.
    static func phraseHeight(listMode: Bool, keysHeight: CGFloat = 240) -> CGFloat {
        listMode ? phraseListHeight(keysHeight: keysHeight) : phraseBarHeight
    }
    static func phraseListHeight(keysHeight: CGFloat) -> CGFloat {
        // List occupies phrase bar + spacing + keys area: same total.
        phraseBarHeight + keysTopSpacing + keysHeight
    }

    static func totalHeight(candidate candidateHeight: CGFloat, keys keysHeight: CGFloat, listMode: Bool) -> CGFloat {
        // Identical in both modes by construction.
        _ = listMode
        return topInset + candidateHeight + barSpacing
            + phraseBarHeight + keysTopSpacing + keysHeight + bottomInset
    }

    static func vertical(container: KeyboardLayoutView, phraseBar: KeyboardLayoutView, wordBar: KeyboardLayoutView,
                         keys: KeyboardLayoutView, candidateHeight: CGFloat, listMode: Bool, keysHeight: CGFloat = 0) -> Vertical {
        let wordTop = wordBar.topAnchor.constraint(equalTo: container.topAnchor, constant: topInset)
        let wordHeight = wordBar.heightAnchor.constraint(equalToConstant: candidateHeight)
        let phraseTop = phraseBar.topAnchor.constraint(equalTo: wordBar.bottomAnchor, constant: barSpacing)
        let phraseHeight = phraseBar.heightAnchor.constraint(equalToConstant: listMode ? phraseListHeight(keysHeight: keysHeight) : phraseBarHeight)
        // In list mode the controller raises phraseHeight to cover the keys
        // area and hides keys; keysTop stays anchored under the phrase bar.
        let keysTop = keys.topAnchor.constraint(equalTo: phraseBar.bottomAnchor, constant: keysTopSpacing)
        let keysBottom = keys.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottomInset)
        keysBottom.priority = keysBottomPriority
        NSLayoutConstraint.activate([wordTop, wordHeight, phraseTop, phraseHeight, keysTop, keysBottom])
        _ = listMode
        return Vertical(phraseTop: phraseTop, phraseHeight: phraseHeight, phraseMinHeight: nil,
                        wordTop: wordTop, wordHeight: wordHeight, keysTop: keysTop,
                        keysMinHeight: nil, keysBottom: keysBottom, keysHeight: keysHeight)
    }

    static func setListMode(_ listMode: Bool, _ v: Vertical) {
        v.phraseHeight.constant = listMode ? phraseListHeight(keysHeight: v.keysHeight) : phraseBarHeight
    }
}
