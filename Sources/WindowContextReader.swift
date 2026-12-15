import Cocoa
import ApplicationServices

final class WindowContextReader: @unchecked Sendable {
    static let shared = WindowContextReader()

    private var lastFetchTime: CFTimeInterval = 0
    private var cachedContext: String = ""
    private let lock = NSLock()
    private var axEnabledPIDs = Set<pid_t>()

    private init() {}

    /// Returns a compact, cached summary of the active app, window title, and (if Accessibility
    /// permission is granted) nearby visible text in the focused window.
    func currentWindowContext() -> String {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        if now - lastFetchTime < 1.5, !cachedContext.isEmpty {
            let result = cachedContext
            lock.unlock()
            return result
        }
        lock.unlock()

        var parts: [String] = []
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return "" }
        if let appName = frontApp.localizedName, !appName.isEmpty {
            parts.append("App: \(appName)")
        }

        if AXIsProcessTrusted() {
            let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
            // Chromium / Electron apps (Grok Bot, Slack, Discord, Chrome) only build their accessibility tree when asked.
            if !axEnabledPIDs.contains(frontApp.processIdentifier) {
                AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                axEnabledPIDs.insert(frontApp.processIdentifier)
            }
            var focusedWindowRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
               let windowEl = focusedWindowRef {
                let win = windowEl as! AXUIElement
                if let title = stringAttribute(kAXTitleAttribute, on: win), !title.isEmpty {
                    parts.append("Window: \(String(title.prefix(80)))")
                }

                var focusedRef: CFTypeRef?
                var focusedElement: AXUIElement?
                if AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
                   let focusedEl = focusedRef {
                    let el = focusedEl as! AXUIElement
                    focusedElement = el
                    let focusedHint = stringAttribute(kAXPlaceholderValueAttribute, on: el)
                        ?? stringAttribute(kAXDescriptionAttribute, on: el)
                        ?? stringAttribute(kAXTitleAttribute, on: el)
                    if let focusedHint, !focusedHint.isEmpty {
                        parts.append("Field: \(String(focusedHint.prefix(60)))")
                    }
                    if let focusedVal = stringAttribute(kAXValueAttribute, on: el), focusedVal.count >= 4 {
                        let single = focusedVal.replacingOccurrences(of: "\n", with: " ")
                        parts.append("Focused: \(String(single.suffix(120)))")
                    }
                }

                // Collect recent visible text snippets from the window (e.g. recent chat lines)
                var snippets: [String] = []
                // The other person's messages: skip the field being typed in and secure fields.
                collectVisibleText(from: win, depth: 0, maxDepth: 40, skip: focusedElement, into: &snippets)
                if !snippets.isEmpty {
                    let joined = snippets.suffix(14).joined(separator: " | ")
                    parts.append("Visible: \(String(joined.suffix(1400)))")
                }
            }
        }

        let summary = parts.joined(separator: " | ")
        lock.lock()
        lastFetchTime = now
        cachedContext = summary
        lock.unlock()
        return summary
    }

    private func stringAttribute(_ attr: String, on element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func collectVisibleText(from element: AXUIElement, depth: Int, maxDepth: Int, skip: AXUIElement? = nil, into out: inout [String]) {
        guard depth <= maxDepth, out.count < 60 else { return }
        if let skip, CFEqual(skip, element) { return }
        if stringAttribute(kAXSubroleAttribute, on: element) == (kAXSecureTextFieldSubrole as String) { return }

        if let role = stringAttribute(kAXRoleAttribute, on: element),
           role == kAXStaticTextRole as String
            || role == kAXTextAreaRole as String
            || role == kAXTextFieldRole as String {
            if let text = stringAttribute(kAXValueAttribute, on: element)
                ?? stringAttribute(kAXTitleAttribute, on: element)
                ?? stringAttribute(kAXDescriptionAttribute, on: element),
               text.count >= 4 {
                let singleLine = text.replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !singleLine.isEmpty, out.last != singleLine {
                    out.append(String(singleLine.suffix(220)))
                }
            }
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return }

        // Focus on the tail of child lists where recent messages/content usually live
        let slice = children.count > 16 ? Array(children.suffix(16)) : children
        for child in slice {
            if out.count >= 60 { break }
            collectVisibleText(from: child, depth: depth + 1, maxDepth: maxDepth, skip: skip, into: &out)
        }
    }
}
