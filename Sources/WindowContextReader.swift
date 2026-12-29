import Cocoa
import ApplicationServices
import Carbon

final class WindowContextReader: @unchecked Sendable {
    static let shared = WindowContextReader()

    private var lastFetchTime: CFTimeInterval = 0
    private var cachedContext: String = ""
    private var diagnostic = "not captured yet"
    private var captured = false
    private var cachedPID: pid_t?
    private var cachedWindow: AXUIElement?
    private let lock = NSLock()
    private let fetchLock = NSLock()
    private var axEnabledPIDs = Set<pid_t>()

    private init() {}

    /// True when the reader has captured visible window text for reply context.
    var hasCapturedContext: Bool {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    var lastDiagnostic: String {
        lock.lock()
        defer { lock.unlock() }
        return diagnostic
    }

    var captureStatus: (captured: Bool, reason: String, context: String) {
        lock.lock()
        defer { lock.unlock() }
        return (captured, diagnostic, captured ? cachedContext : "")
    }

    private func save(_ summary: String, pid: pid_t?, window: AXUIElement? = nil, captured: Bool, reason: String) {
        lock.lock()
        cachedContext = summary
        cachedPID = pid
        cachedWindow = window
        self.captured = captured
        diagnostic = reason
        lastFetchTime = CFAbsoluteTimeGetCurrent()
        lock.unlock()
    }

    static func captureResult(trusted: Bool, hasWindow: Bool, textCount: Int) -> (captured: Bool, reason: String) {
        if !trusted { return (false, "Accessibility not trusted") }
        if textCount > 0 { return (true, "captured visible text") }
        return (false, hasWindow ? "no visible AX text after retries" : "no focused or unambiguous window")
    }

    private func windowForApp(_ app: AXUIElement) -> AXUIElement? {
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &ref) != .success {
            _ = AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &ref)
        }
        if let ref { return (ref as! AXUIElement) }
        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let windows = windowsRef as? [AXUIElement], windows.count == 1 { return windows[0] }
        return nil
    }

    /// Returns a compact, cached summary of the active app, window title, and (if Accessibility
    /// permission is granted) nearby visible text in the focused window.
    func currentWindowContext(forceRefresh: Bool = false) -> String {
        // Offline replay (HPDB set) must not walk Accessibility: a busy frontmost app can hang past the 4s predict timeout.
        fetchLock.lock()
        defer { fetchLock.unlock() }
        if ProcessInfo.processInfo.environment["HPDB"] != nil {
            save("", pid: nil, captured: false, reason: "disabled for offline replay")
            return ""
        }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            save("", pid: nil, captured: false, reason: "no frontmost application")
            return ""
        }
        if IsSecureEventInputEnabled() {
            save("", pid: frontApp.processIdentifier, captured: false, reason: "secure field")
            return ""
        }
        let trusted = AXIsProcessTrusted()
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        let currentWindow = trusted ? windowForApp(appElement) : nil
        if trusted {
            var focusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
               let focusedRef, stringAttribute(kAXSubroleAttribute, on: focusedRef as! AXUIElement) == (kAXSecureTextFieldSubrole as String) {
                save("", pid: frontApp.processIdentifier, captured: false, reason: "secure field")
                return ""
            }
        }
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        if !forceRefresh, trusted, let currentWindow, let cachedWindow, CFEqual(currentWindow, cachedWindow),
           cachedPID == frontApp.processIdentifier, now - lastFetchTime < (captured ? 1.5 : 0.3) {
            let result = cachedContext
            lock.unlock()
            return result
        }
        lock.unlock()

        var parts: [String] = []
        if let appName = frontApp.localizedName, !appName.isEmpty {
            parts.append("App: \(appName)")
        }

        var foundWindow = false
        var usedWindow: AXUIElement?
        var snippets: [String] = []
        var secure = false
        if trusted {
            // Chromium / Electron apps (Grok Bot, Slack, Discord, Chrome) only build their accessibility tree when asked.
            if !axEnabledPIDs.contains(frontApp.processIdentifier) {
                AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                axEnabledPIDs.insert(frontApp.processIdentifier)
                Thread.sleep(forTimeInterval: 0.15)
            }
            for attempt in 0...2 {
                if attempt > 0 {
                    Thread.sleep(forTimeInterval: 0.15 * Double(attempt))
                    AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                }
                guard let win = windowForApp(appElement) else { continue }
                foundWindow = true
                usedWindow = win
                if attempt == 0, let title = stringAttribute(kAXTitleAttribute, on: win), !title.isEmpty {
                    parts.append("Window: \(String(title.prefix(80)))")
                }

                var focusedRef: CFTypeRef?
                var focusedElement: AXUIElement?
                if AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
                   let focusedEl = focusedRef {
                    let el = focusedEl as! AXUIElement
                    focusedElement = el
                    if stringAttribute(kAXSubroleAttribute, on: el) == (kAXSecureTextFieldSubrole as String) {
                        secure = true
                        break
                    }
                    let focusedHint = stringAttribute(kAXPlaceholderValueAttribute, on: el)
                        ?? stringAttribute(kAXDescriptionAttribute, on: el)
                        ?? stringAttribute(kAXTitleAttribute, on: el)
                    if attempt == 0, let focusedHint, !focusedHint.isEmpty {
                        parts.append("Field: \(String(focusedHint.prefix(60)))")
                    }
                    if attempt == 0, let focusedVal = stringAttribute(kAXValueAttribute, on: el), focusedVal.count >= 4 {
                        let single = focusedVal.replacingOccurrences(of: "\n", with: " ")
                        parts.append("Focused: \(String(single.suffix(120)))")
                    }
                }

                // Collect recent visible text snippets from the window (e.g. recent chat lines)
                // The other person's messages: skip the field being typed in and secure fields.
                var visited = 0
                collectVisibleText(from: win, depth: 0, maxDepth: 70, skip: focusedElement, into: &snippets,
                                   visited: &visited, deadline: CFAbsoluteTimeGetCurrent() + 0.8)
                snippets = Self.cleanWindowTexts(snippets)
                if !snippets.isEmpty { break }
            }
        }

        if secure {
            save("", pid: frontApp.processIdentifier, captured: false, reason: "secure field")
            return ""
        }
        if !snippets.isEmpty {
            let kept = snippets.count <= 20 ? snippets : Array(snippets.prefix(5)) + Array(snippets.suffix(15))
            let joined = kept.joined(separator: " | ")
            parts.append("Visible: \(joined.count <= 1400 ? joined : String(joined.prefix(400)) + " | " + String(joined.suffix(1000)))")
        }
        // 1.7: a notification banner from this same app ("Anna: Are you free at 5?") is the newest incoming message.
        if trusted, let appName = frontApp.localizedName, let banner = latestBanner(forAppNamed: appName) {
            if !parts.contains(where: { $0.hasPrefix("Visible: ") }) { parts.append("Visible: " + banner) } else { parts.append(banner) }
            snippets.append(banner)
        }
        let summary = parts.joined(separator: " | ")
        let result = Self.captureResult(trusted: trusted, hasWindow: foundWindow, textCount: snippets.count)
        save(summary, pid: frontApp.processIdentifier, window: usedWindow, captured: result.captured, reason: result.reason)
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
        var visited = 0
        let deadline = CFAbsoluteTimeGetCurrent() + 0.3
        for w in wins.prefix(3) { collectVisibleText(from: w, depth: 0, maxDepth: 12, skip: nil, into: &texts, visited: &visited, deadline: deadline) }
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
    private func stringAttribute(_ attr: String, on element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func collectVisibleText(from element: AXUIElement, depth: Int, maxDepth: Int, skip: AXUIElement? = nil, into out: inout [String], visited: inout Int, deadline: CFTimeInterval) {
        guard depth <= maxDepth, visited < 5000, CFAbsoluteTimeGetCurrent() < deadline else { return }
        visited += 1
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
                    if out.count > 180 { out.removeFirst() }
                }
            }
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return }

        for child in children {
            if visited >= 5000 || CFAbsoluteTimeGetCurrent() >= deadline { break }
            collectVisibleText(from: child, depth: depth + 1, maxDepth: maxDepth, skip: skip, into: &out, visited: &visited, deadline: deadline)
        }
    }
}

// MARK: - Accessibility grant (v1.64)
// Root cause of the v1.63 device failure: the trust prompt and the status
// item were created in AppDelegate.main() before NSApplication.run(), in an
// LSBackgroundOnly input-method process that is never the active app and
// received no user gesture, so macOS suppressed the prompt (the app never
// even appeared in the Accessibility list) and the status item did not
// surface. The IMK menu() override was wired, but nothing reachable
// triggered it. The grant path below therefore (a) re-requests trust from
// activateServer / the first keystroke, throttled to once per launch and
// once per day, and (b) relies primarily on a user click in the candidate
// panel banner, which surfaces the prompt reliably.

enum AccessibilityGrant {
    static let settingsURLString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let bannerTitle = "Enable Accessibility for replies"
    static let lastRequestDayKey = "accessibilityTrustLastRequestDay"

    enum Trigger: String {
        case activateServer
        case firstKeystroke
        case bannerClick
        case menu
        var isUserInitiated: Bool { self == .bannerClick || self == .menu }
    }

    struct State: Equatable {
        var requestedThisLaunch = false
        var lastRequestDay: String? = nil
        var bannerDismissedThisSession = false
    }

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Automatic triggers: at most once per launch and once per day.
    /// User-initiated triggers (banner/menu click) always prompt.
    static func shouldRequestTrust(trusted: Bool, trigger: Trigger, state: State, today: String) -> Bool {
        if trusted { return false }
        if trigger.isUserInitiated { return true }
        return !state.requestedThisLaunch && state.lastRequestDay != today
    }

    static func shouldShowBanner(trusted: Bool, state: State) -> Bool {
        !trusted && !state.bannerDismissedThisSession
    }

    /// Diagnostic fields only -- never typed text or window content.
    static func diagnosticFields(trigger: Trigger, trustedBefore: Bool, trustedAfter: Bool, prompted: Bool, bannerVisible: Bool) -> String {
        "accessibilityTrust trigger=\(trigger.rawValue) trustedBefore=\(trustedBefore) trustedAfter=\(trustedAfter) prompt=\(prompted) banner=\(bannerVisible)"
    }

    static func appendDiagnostic(_ fields: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TemkarKeys", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("panel-diagnostic.log")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(fields)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

final class AccessibilityGrantCoordinator {
    static let shared = AccessibilityGrantCoordinator()
    private let lock = NSLock()
    private var state: AccessibilityGrant.State
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        state = AccessibilityGrant.State(lastRequestDay: defaults.string(forKey: AccessibilityGrant.lastRequestDayKey))
    }

    var isTrusted: Bool { AXIsProcessTrusted() }
    // Only the installed input-method bundle may prompt/show the banner;
    // test/mock processes (no bundle id) must never trigger TCC or UI.
    var isRealAppBundle: Bool { Bundle.main.bundleIdentifier == "com.local.inputmethod.TemkarKeys" }

    var shouldShowBanner: Bool {
        lock.lock(); defer { lock.unlock() }
        return isRealAppBundle && AccessibilityGrant.shouldShowBanner(trusted: isTrusted, state: state)
    }

    func dismissBannerForSession() {
        lock.lock(); defer { lock.unlock() }
        state.bannerDismissedThisSession = true
    }

    /// Throttled automatic request (activateServer / first keystroke).
    /// Returns true when a prompt was actually issued.
    @discardableResult
    func requestTrustIfNeeded(trigger: AccessibilityGrant.Trigger) -> Bool {
        guard isRealAppBundle else { return false }
        let trustedBefore = isTrusted
        let today = AccessibilityGrant.dayKey(for: Date())
        lock.lock()
        let allowed = AccessibilityGrant.shouldRequestTrust(trusted: trustedBefore, trigger: trigger, state: state, today: today)
        if allowed {
            state.requestedThisLaunch = true
            state.lastRequestDay = today
        }
        let banner = AccessibilityGrant.shouldShowBanner(trusted: trustedBefore, state: state)
        lock.unlock()
        guard allowed else { return false }
        defaults.set(today, forKey: AccessibilityGrant.lastRequestDayKey)
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary // v1.75 TCC: never auto-prompt; only user-initiated Give Permission prompts, then Accessibility toggle only
        let trustedAfter = AXIsProcessTrustedWithOptions(options)
        AccessibilityGrant.appendDiagnostic(AccessibilityGrant.diagnosticFields(
            trigger: trigger, trustedBefore: trustedBefore, trustedAfter: trustedAfter,
            prompted: false, bannerVisible: banner))
        return true
    }

    /// User clicked the banner (or menu item): prompt from the click, then
    /// open the Accessibility pane so the user can flip the toggle.
    func userInitiatedGrant(trigger: AccessibilityGrant.Trigger) {
        requestTrustIfNeeded(trigger: trigger)
        if let url = URL(string: AccessibilityGrant.settingsURLString) {
            NSWorkspace.shared.open(url)
        }
    }
}
