import Foundation
import CoreGraphics

/// Pure geometry for placing the Mac suggestion panel at the text caret. Kept free of AppKit/IMK
/// so it can be unit-tested. All rects are Cocoa screen coordinates (origin at the bottom-left of
/// the primary screen, y grows upward).
enum CaretGeometry {
    struct Screen {
        let frame: CGRect
        let visible: CGRect
    }

    /// A caret/line rect is usable if it is finite, non-zero, line-sized and lies on a screen
    /// (and inside the focused window when that is known). If the rect only makes sense with the
    /// y axis flipped (some clients report top-left based coordinates), the flipped rect is returned.
    static func normalizedCaret(_ raw: CGRect, screens: [Screen], window: CGRect? = nil) -> CGRect? {
        guard raw.origin.x.isFinite, raw.origin.y.isFinite, raw.width.isFinite, raw.height.isFinite else { return nil }
        if raw.origin == .zero && raw.size.width <= 1 && raw.size.height <= 1 { return nil }
        // Garbage seen from Electron clients over IMK: denormal numbers (1e-314), negative or zero
        // heights, huge y values. A real caret/line rect is at least a few points tall.
        if raw.width < 0 || raw.height < 4 || raw.height > 160 || raw.width > 4000 { return nil }
        if abs(raw.origin.x) < 0.5 && abs(raw.origin.y) < 0.5 { return nil }
        if abs(raw.origin.x) > 100_000 || abs(raw.origin.y) > 100_000 { return nil }
        var rect = raw
        if rect.height < 4 { rect.size.height = 18 }
        if rect.width < 1 { rect.size.width = 1 }
        if isPlausible(rect, screens: screens, window: window) { return rect }
        if let primary = screens.first?.frame {
            let flipped = CGRect(x: rect.minX, y: primary.maxY - rect.minY - rect.height, width: rect.width, height: rect.height)
            if isPlausible(flipped, screens: screens, window: window) { return flipped }
        }
        return nil
    }

    static func isPlausible(_ r: CGRect, screens: [Screen], window: CGRect?) -> Bool {
        let anchor = CGPoint(x: r.minX, y: r.midY)
        guard screens.contains(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(anchor) }) else { return false }
        if let window, window.width > 40, window.height > 40 {
            return window.insetBy(dx: -24, dy: -24).contains(anchor)
        }
        return true
    }

    static func screen(for point: CGPoint, screens: [Screen]) -> Screen? {
        screens.first(where: { $0.frame.contains(point) })
            ?? screens.min(by: { distance($0.frame, point) < distance($1.frame, point) })
    }

    private static func distance(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return dx * dx + dy * dy
    }

    /// Panel frame: just below the caret line (like the system candidate window), or just above it
    /// when there is no room below. Without a caret, fall back to the mouse if it is inside the
    /// focused window, then to the bottom of the focused window, then the bottom of the screen.
    static func panelFrame(caret: NSRect, size: NSSize, screen: NSRect) -> NSRect {
        // Expand a possibly 1pt-high caret to a full typing line, then place
        // the panel wholly below it, or wholly above it if below does not
        // fit. Clamping must never pull it back over the caret/typing.
        let line = NSRect(x: caret.minX, y: caret.midY - 11, width: max(caret.width, 2), height: 22)
        let gap: CGFloat = 6
        var w = min(size.width, screen.width - 8)
        var h = size.height
        let spaceBelow = line.minY - gap - (screen.minY + 4)
        let spaceAbove = (screen.maxY - 4) - (line.maxY + gap)
        var y: CGFloat
        if spaceBelow >= h { y = line.minY - gap - h }
        else if spaceAbove >= h { y = line.maxY + gap }
        else if spaceBelow >= spaceAbove { h = max(spaceBelow, 0); y = line.minY - gap - h }
        else { h = max(spaceAbove, 0); y = line.maxY + gap }
        var x = line.minX
        x = min(max(x, screen.minX + 4), screen.maxX - w - 4)
        return NSRect(x: x, y: y, width: w, height: h)
    }
}
