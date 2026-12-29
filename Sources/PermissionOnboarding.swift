import AppKit
import ApplicationServices
import Carbon

/// v1.72 one-click setup: a single window with ONE big "Give Permission"
/// button. Clicking it only opens the Accessibility pane (no system prompt);
/// the user adds TemkarKeys with "+" if it is not listed, flips the toggle,
/// and this window auto-detects trust, shows Done,
/// and closes. No step cards, no other buttons. The input-source hint is
/// auto-checked and only appears when TemkarKeys is not yet enabled.
@MainActor
final class PermissionOnboardingWindow: NSWindowController {
    private static var shared: PermissionOnboardingWindow?
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let givePermissionButton = NSButton(title: OneClickPermission.buttonTitle, target: nil, action: nil)
    private var clicked = false
    private var finished = false

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "TemkarKeys setup"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let title = NSTextField(labelWithString: "Give TemkarKeys permission")
        title.font = .boldSystemFont(ofSize: 20)
        statusLabel.font = .systemFont(ofSize: 14)
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = .secondaryLabelColor
        givePermissionButton.target = self
        givePermissionButton.action = #selector(givePermission)
        givePermissionButton.bezelStyle = .rounded
        givePermissionButton.font = .boldSystemFont(ofSize: 18)
        givePermissionButton.heightAnchor.constraint(equalToConstant: 52).isActive = true

        let stack = NSStackView(views: [title, statusLabel, givePermissionButton, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        window.contentView?.addSubview(stack)
        if let content = window.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
                statusLabel.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
                givePermissionButton.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
                givePermissionButton.trailingAnchor.constraint(equalTo: stack.trailingAnchor)
            ])
        }
        window.center()
        refresh()
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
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

    static func refreshIfVisible() {
        if shared?.window?.isVisible == true { shared?.refresh() }
    }

    @objc private func givePermission() {
        clicked = true
        AccessibilityGrantCoordinator.shared.givePermissionClicked()
        refresh()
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
        let trusted = AXIsProcessTrusted()
        let inputEnabled = Self.inputSourceStatus() == .done
        hintLabel.isHidden = !OneClickPermission.showsInputSourceHint(inputSourceEnabled: inputEnabled)
        hintLabel.stringValue = "Also add the keyboard once: System Settings \u{2192} Keyboard \u{2192} Input Sources \u{2192} + \u{2192} TemkarKeys."
        switch OneClickPermission.phase(trusted: trusted, clicked: clicked) {
        case .needsPermission:
            statusLabel.stringValue = "Open Accessibility settings, then turn TemkarKeys on."
            givePermissionButton.isHidden = false
        case .waitingForToggle:
            statusLabel.stringValue = "In Accessibility, turn TemkarKeys on. Not listed? Click +, press \u{21E7}\u{2318}G, enter ~/Library/Input Methods/ and open TemkarKeys."
            givePermissionButton.isHidden = true
        case .done:
            statusLabel.stringValue = "\u{2713} Done \u{2014} TemkarKeys has permission."
            givePermissionButton.isHidden = true
            if inputEnabled && !finished {
                finished = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    self?.window?.close()
                }
            }
        }
    }
}
