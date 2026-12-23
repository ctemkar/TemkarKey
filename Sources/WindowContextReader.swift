import Cocoa
import ApplicationServices

final class WindowContextReader: @unchecked Sendable {
    static let shared = WindowContextReader()

    private var lastFetchTime: CFTimeInterval = 0
    private var cachedContext: String = ""
    private let lock = NSLock()
    private var axEnabledPIDs = Set<pid_t>()

    private init() {}

    /// True when the reader has captured visible window text for reply context.
    var hasCapturedContext: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cachedContext.contains("Visible:")
    }

    /// Returns a compact, cached summary of the active app, window title, and (if Accessibility
    /// permission is granted) nearby visible text in the focused window.
    func currentWindowContext() -> String {
        // Offline replay (HPDB set) must not walk Accessibility: a busy frontmost app can hang past the 4s predict timeout.
        if ProcessInfo.processInfo.environment["HPDB"] != nil { return "" }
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
                    let cleaned = Self.cleanWindowTexts(snippets)
                let kept = cleaned.count <= 20 ? cleaned : Array(cleaned.prefix(5)) + Array(cleaned.suffix(15))
                let joined = kept.joined(separator: " | ")
                    parts.append("Visible: \(joined.count <= 1400 ? joined : String(joined.prefix(400)) + " | " + String(joined.suffix(1000)))")
                }
            }
        }

        // 1.7: a notification banner from this same app ("Anna: Are you free at 5?") is the newest incoming message.
        if AXIsProcessTrusted(), let appName = frontApp.localizedName, let banner = latestBanner(forAppNamed: appName) {
            if !parts.contains(where: { $0.hasPrefix("Visible: ") }) { parts.append("Visible: " + banner) } else { parts.append(banner) }
        }
        let summary = parts.joined(separator: " | ")
        Self.lastDiagnostic = summary.isEmpty ? (AXIsProcessTrusted() ? "empty: no visible AX text collected" : "empty: Accessibility not trusted") : "captured (summary.count) chars"
        lock.lock()
        lastFetchTime = now
        cachedContext = summary
        lock.unlock()
        return summary
    }

    /// Text of the newest Notification Center banner, only when it belongs to the frontmost app. Never stored or logged.
    private func latestBanner(forAppNamed appName: String) -> String? {
        guard let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return nil }
        let el = AXUIElementCreateApplication(nc.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.25)
        var winsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &winsRef) == .success,
              let wins = winsRef as? [AXUIElement], !wins.isEmpty else { return nil }
        var texts: [String] = []
        for w in wins.prefix(3) { collectVisibleText(from: w, depth: 0, maxDepth: 12, skip: nil, into: &texts) }
        guard texts.count >= 2 else { return nil }
        let low = appName.lowercased()
        // Banner text order: app name, sender/title, body (optionally a time). Require the app to match.
        guard let ai = texts.lastIndex(where: { $0.lowercased() == low || $0.lowercased().hasPrefix(low + ",") }) else { return nil }
        let rest = texts[(ai + 1)...].filter { $0.count >= 2 && !["now", "just now"].contains($0.lowercased()) }
        guard let body = rest.last else { return nil }
        let sender = rest.count >= 2 ? rest[rest.count - 2] : ""
        let msg = sender.isEmpty ? body : sender + ": " + body
        return String(msg.prefix(300))
    }


    // v1.46: filter UI chrome / chat-list noise (synthetic LINE-like
    // pattern), keep conversation lines, label translator lines.
    static func cleanWindowTexts(_ texts: [String]) -> [String] {
        let chrome: Set<String> = ["search","chats","chat","home","friends","settings","send","type a message","message","more","back","call","video call","voice call","add friend","timeline","wallet","today","yesterday"]
        var seen = Set<String>(); var out: [String] = []
        for raw in texts {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let low = t.lowercased()
            if t.count < 2 || chrome.contains(low) { continue }
            if low.hasPrefix("search") && t.count < 20 { continue }
            // timestamps / unread badges from chat-list rows
            if t.range(of: "^[0-9]{1,2}:[0-9]{2} ?(am|pm)?$", options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if t.range(of: "^[0-9]+$", options: .regularExpression) != nil { continue }
            let labelled = (low.contains("translator") || low.contains("translated")) ? "Translator: " + t : t
            if seen.insert(labelled.lowercased()).inserted { out.append(labelled) }
        }
        return Array(out.suffix(40))
    }
    static private(set) var lastDiagnostic = "not captured yet"
    private func stringAttribute(_ attr: String, on element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func collectVisibleText(from element: AXUIElement, depth: Int, maxDepth: Int, skip: AXUIElement? = nil, into out: inout [String]) {
        guard depth <= maxDepth, out.count < 90 else { return }
        if let skip, CFEqual(skip, element) { return }
        if stringAttribute(kAXSubroleAttribute, on: element) == (kAXSecureTextFieldSubrole as String) { return }

        if let role = stringAttribute(kAXRoleAttribute, on: element),
           role == kAXStaticTextRole as String
            || role == kAXTextAreaRole as String || ["AXWebArea","AXGroup","AXHeading","AXLink","AXCell","AXRow"].contains(role)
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
        let slice = children.count > 40 ? Array(children.suffix(40)) : children
        for child in slice {
            if out.count >= 180 { break }
            collectVisibleText(from: child, depth: depth + 1, maxDepth: maxDepth, skip: skip, into: &out)
        }
    }
}
