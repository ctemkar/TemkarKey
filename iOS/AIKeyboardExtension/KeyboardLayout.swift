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

    static func totalHeight(candidate: CGFloat, keys: CGFloat, listMode: Bool) -> CGFloat {
        topInset + phraseHeight(listMode: listMode) + barGap + candidate + keysGap + keys + bottomInset
    }

    struct Vertical {
        let phraseHeight: NSLayoutConstraint
        let wordTop: NSLayoutConstraint
        let wordHeight: NSLayoutConstraint
        let all: [NSLayoutConstraint]
    }

    @MainActor static func vertical(container: KeyboardLayoutView, phraseBar: KeyboardLayoutView,
                                    wordBar: KeyboardLayoutView, keys: KeyboardLayoutView,
                                    candidateHeight: CGFloat, listMode: Bool) -> Vertical {
        let phrase = phraseBar.heightAnchor.constraint(equalToConstant: phraseHeight(listMode: listMode))
        let wordTop = wordBar.topAnchor.constraint(equalTo: phraseBar.bottomAnchor, constant: barGap)
        let word = wordBar.heightAnchor.constraint(equalToConstant: candidateHeight)
        let bottom = keys.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottomInset)
        bottom.priority = keysBottomPriority
        return Vertical(phraseHeight: phrase, wordTop: wordTop, wordHeight: word, all: [
            phraseBar.topAnchor.constraint(equalTo: container.topAnchor, constant: topInset),
            phrase,
            wordTop,
            word,
            keys.topAnchor.constraint(equalTo: wordBar.bottomAnchor, constant: keysGap),
            bottom
        ])
    }
}
