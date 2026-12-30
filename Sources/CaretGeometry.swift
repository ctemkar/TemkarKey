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
    static func panelFrame(caret: CGRect?, panelSize: CGSize, screens: [Screen], window: CGRect?, mouse: CGPoint, gap: CGFloat = 6) -> CGRect {
        let w = panelSize.width
        var h = panelSize.height
        var anchor: CGRect
        if let caret {
            anchor = CGRect(x: caret.minX, y: caret.midY - 11, width: max(caret.width, 2), height: 22)
        } else if let window, window.width > 40 {
            anchor = CGRect(x: window.midX - w / 2, y: window.minY + 40, width: 1, height: 20)
        } else {
            let s = screen(for: mouse, screens: screens)?.visible ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            anchor = CGRect(x: s.midX - w / 2, y: s.minY + 80, width: 1, height: 20)
        }
        let scr = screen(for: CGPoint(x: anchor.minX, y: anchor.midY), screens: screens)?.visible
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Never overlap caret/typing: wholly below, or wholly above; cap
        // height to the larger side instead of clamping back over the line.
        let below = anchor.minY - gap - (scr.minY + 4)
        let above = (scr.maxY - 4) - (anchor.maxY + gap)
        var y: CGFloat
        if below >= h { y = anchor.minY - gap - h }
        else if above >= h { y = anchor.maxY + gap }
        else if below >= above { h = max(below, 0); y = anchor.minY - gap - h }
        else { h = max(above, 0); y = anchor.maxY + gap }
        var x = anchor.minX - 10
        x = min(max(x, scr.minX + 4), scr.maxX - w - 4)
        anchor = CGRect(x: x, y: y, width: w, height: h)
        return anchor
    }
}
