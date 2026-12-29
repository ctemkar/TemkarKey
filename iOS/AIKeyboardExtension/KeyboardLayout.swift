#if canImport(UIKit)
import UIKit
typealias KeyboardLayoutView = UIView
typealias KeyboardLayoutPriority = UILayoutPriority
#else
import AppKit
typealias KeyboardLayoutView = NSView
typealias KeyboardLayoutPriority = NSLayoutConstraint.Priority
#endif

/// Vertical layout of the iOS keyboard: phrase bar, word bar, key rows.
/// Also builds on AppKit so CI can solve the same constraints (Tests/ios_layout.swift).
enum KeyboardLayout {
    static let topInset: CGFloat = 3
    static let barGap: CGFloat = 3
    static let keysGap: CGFloat = 4
    static let bottomInset: CGFloat = 4
    /// Below the host height (999) and the required bars: when the system gives the keyboard
    /// less height than requested (or lays it out at zero height first), only the key rows
    /// shrink. With everything required the constraints conflict and a bar gets clipped.
    static var keysBottomPriority: KeyboardLayoutPriority { KeyboardLayoutPriority(998) }

    static func phraseHeight(listMode: Bool) -> CGFloat { listMode ? 132 : 40 }
    /// Phrase list open: iOS may grant less than the taller height we ask for (it caps the
    /// keyboard, e.g. in landscape). The key rows shrink down to `minListKeysHeight`, then the
    /// scrollable list shrinks, but not below `minListHeight` (about two rows).
    static let minListHeight: CGFloat = 66
    static let minListKeysHeight: CGFloat = 141

    static func totalHeight(candidate: CGFloat, keys: CGFloat, listMode: Bool) -> CGFloat {
        topInset + phraseHeight(listMode: listMode) + barGap + candidate + keysGap + keys + bottomInset
    }

    struct Vertical {
        let phraseHeight: NSLayoutConstraint
        let wordTop: NSLayoutConstraint
        let wordHeight: NSLayoutConstraint
        /// Active only while the phrase list is open.
        let listMinimums: [NSLayoutConstraint]
        let all: [NSLayoutConstraint]
    }

    /// Opens or closes the phrase list. Closed, the phrase bar height is required.
    @MainActor static func setListMode(_ listMode: Bool, _ vertical: Vertical) {
        let phrase = vertical.phraseHeight
        let priority = KeyboardLayoutPriority(listMode ? 997 : 1000)
        let wasActive = phrase.isActive
        if phrase.priority != priority {
            // An installed constraint cannot switch between required and optional.
            phrase.isActive = false
            phrase.priority = priority
        }
        phrase.constant = phraseHeight(listMode: listMode)
        phrase.isActive = wasActive
        vertical.listMinimums.forEach { $0.isActive = listMode }
    }

    @MainActor static func vertical(container: KeyboardLayoutView, phraseBar: KeyboardLayoutView,
                                    wordBar: KeyboardLayoutView, keys: KeyboardLayoutView,
                                    candidateHeight: CGFloat, listMode: Bool) -> Vertical {
        let phrase = phraseBar.heightAnchor.constraint(equalToConstant: phraseHeight(listMode: listMode))
        if listMode { phrase.priority = KeyboardLayoutPriority(997) }
        let minList = phraseBar.heightAnchor.constraint(greaterThanOrEqualToConstant: minListHeight)
        // Above the bottom pin (998), so the list never collapses on a short or zero-height pass.
        minList.priority = KeyboardLayoutPriority(998.5)
        let minKeys = keys.heightAnchor.constraint(greaterThanOrEqualToConstant: minListKeysHeight)
        minKeys.priority = KeyboardLayoutPriority(997.4)
        let wordTop = wordBar.topAnchor.constraint(equalTo: phraseBar.bottomAnchor, constant: barGap)
        let word = wordBar.heightAnchor.constraint(equalToConstant: candidateHeight)
        let bottom = keys.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottomInset)
        bottom.priority = keysBottomPriority
        return Vertical(phraseHeight: phrase, wordTop: wordTop, wordHeight: word,
                        listMinimums: [minList, minKeys], all: [
            phraseBar.topAnchor.constraint(equalTo: container.topAnchor, constant: topInset),
            phrase,
            wordTop,
            word,
            keys.topAnchor.constraint(equalTo: wordBar.bottomAnchor, constant: keysGap),
            bottom
        ] + (listMode ? [minList, minKeys] : []))
    }
}
