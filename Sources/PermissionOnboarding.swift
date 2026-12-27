import AppKit
import ApplicationServices
import Carbon

@MainActor
final class PermissionOnboardingWindow: NSWindowController {
    private static var shared: PermissionOnboardingWindow?
    private let inputStatus = NSTextField(labelWithString: "")
    private let accessStatus = NSTextField(labelWithString: "")
    private let doneStatus = NSTextField(labelWithString: "")

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 400),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "TemkarKeys setup"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        window.contentView?.addSubview(stack)
        if let content = window.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24)
            ])
        }
        stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "1. Enable TemkarKeys in Keyboard > Input Sources. Add TemkarKeys if it is not listed."))
        stack.addArrangedSubview(inputStatus)
        stack.addArrangedSubview(NSButton(title: "Open Keyboard Settings", target: self, action: #selector(openKeyboard)))
        stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "2. Allow Accessibility for conversation context and replies."))
        stack.addArrangedSubview(accessStatus)
        stack.addArrangedSubview(NSButton(title: "Ask macOS for Accessibility permission", target: self, action: #selector(requestAccessibility)))
        stack.addArrangedSubview(NSButton(title: "Open Accessibility Settings", target: self, action: #selector(openAccessibility)))
        stack.addArrangedSubview(doneStatus)
        stack.addArrangedSubview(NSButton(title: "Close", target: self, action: #selector(closeSetup)))
        window.center()
        refresh()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    required init?(coder: NSCoder) { nil }

    static func show() {
        if shared == nil { shared = PermissionOnboardingWindow() }
        shared?.refresh()
        shared?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func launchOnFirstUseIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: "permissionOnboardingShown") else { return }
        UserDefaults.standard.set(true, forKey: "permissionOnboardingShown")
        if !PermissionStep.allDone([inputSourceStatus(), AXIsProcessTrusted() ? .done : .pending]) {
            launchSetup()
        }
    }

    static func launchSetup() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--permission-setup"]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                UserDefaults.standard.removeObject(forKey: "permissionOnboardingShown")
                NSLog("Could not open TemkarKeys setup: %@", error.localizedDescription)
            }
        }
    }

    static func requestInitialTrustIfNeeded() {
        guard !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: "permissionOnboardingPrompted") else { return }
        UserDefaults.standard.set(true, forKey: "permissionOnboardingPrompted")
        requestTrust()
    }

    private static func requestTrust() {
        guard !AXIsProcessTrusted() else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func refreshIfVisible() {
        if shared?.window?.isVisible == true { shared?.refresh() }
    }

    private static func inputSourceStatus() -> PermissionStep {
        let filter = [
            kTISPropertyBundleID as String: Bundle.main.bundleIdentifier ?? "com.local.inputmethod.TemkarKeys",
            kTISPropertyInputSourceIsEnabled as String: true
        ] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() else { return .unknown }
        return CFArrayGetCount(sources) > 0 ? .done : .pending
    }

    private func refresh() {
        let input = Self.inputSourceStatus()
        let access: PermissionStep = AXIsProcessTrusted() ? .done : .pending
        inputStatus.stringValue = input == .done ? "✓ Input source enabled" : input == .unknown ? "Unable to check input source; verify in Settings." : "Input source not detected as enabled"
        accessStatus.stringValue = access == .done ? "✓ Accessibility granted" : "Accessibility not yet granted"
        inputStatus.textColor = input == .done ? .systemGreen : .secondaryLabelColor
        accessStatus.textColor = access == .done ? .systemGreen : .secondaryLabelColor
        let complete = PermissionStep.allDone([input, access])
        doneStatus.stringValue = complete ? "✓ 3. Done" : "3. Done when both steps are detected"
        doneStatus.textColor = complete ? .systemGreen : .secondaryLabelColor
    }

    private func openSettings(_ address: String) {
        guard let url = URL(string: address), NSWorkspace.shared.open(url) else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
            return
        }
    }

    @objc private func openKeyboard() { openSettings(PermissionSettings.keyboard) }
    @objc private func requestAccessibility() { Self.requestTrust() }
    @objc private func openAccessibility() { openSettings(PermissionSettings.accessibility) }
    @objc private func closeSetup() { window?.close() }
}
