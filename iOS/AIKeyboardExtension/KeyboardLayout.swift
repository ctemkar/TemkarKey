#if canImport(UIKit)
import UIKit
typealias KeyboardLayoutView = UIView
typealias KeyboardLayoutPriority = UILayoutPriority
#else
import AppKit
typealias KeyboardLayoutView = NSView
typealias KeyboardLayoutPriority = NSLayoutConstraint.Priority
#endif

/// One fixed stack, top to bottom:
///   candidate (word) bar -> phrase bar/list -> keys
/// The candidate bar is pinned to the top at its designed height.
/// Phrase-list mode keeps the keys visible below a taller scrollable
/// list; total height grows by the list's extra height. Hiding the keys
/// (v1.81) read as 'the keyboard disappeared' on device.
enum KeyboardLayout {
    static let candidateBarHeight: CGFloat = 42
    static let phraseBarHeight: CGFloat = 40
    static let phraseListHeight: CGFloat = 150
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
        return topInset + candidateHeight + barSpacing
            + (listMode ? phraseListHeight : phraseBarHeight) + keysTopSpacing + keysHeight + bottomInset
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
        // Keep the bars and their separation required; key content compresses before this bottom pin yields.
        keysBottom.priority = keysBottomPriority
        NSLayoutConstraint.activate([wordTop, wordHeight, phraseTop, keysBottom])
        let v = Vertical(wordTop: wordTop, wordHeight: wordHeight, phraseTop: phraseTop, phraseHeight: phraseHeight,
                         listBottom: listBottom, keysTop: keysTop, keysBottom: keysBottom, keys: keys)
        setListMode(listMode, v)
        return v
    }

    /// Phrase list mode: taller scrollable list, keys stay visible below it.
    static func setListMode(_ listMode: Bool, _ v: Vertical) {
        v.keys.isHidden = false
        v.phraseHeight.constant = listMode ? phraseListHeight : phraseBarHeight
        NSLayoutConstraint.deactivate([v.listBottom])
        NSLayoutConstraint.activate([v.phraseHeight, v.keysTop])
    }
}
