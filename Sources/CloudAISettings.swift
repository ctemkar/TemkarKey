#if os(macOS)
import AppKit

@MainActor
final class CloudAISettingsWindow: NSWindowController {
    private static var shared: CloudAISettingsWindow?

    private let enabled = NSButton(checkboxWithTitle: "Enable Cloud AI replies", target: nil, action: nil)
    private let consent = NSButton(checkboxWithTitle: "I consent to sending conversation context and drafts to this provider", target: nil, action: nil)
    private let provider = NSPopUpButton(frame: .zero, pullsDown: false)
    private let endpoint = NSTextField()
    private let model = NSTextField()
    private let key = NSSecureTextField()
    private let status = NSTextField(labelWithString: "")
    private let onboarding = NSStackView()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 650),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TemkarKeys Cloud AI Settings"
        super.init(window: window)
        buildContent()
        window.center()
    }

    required init?(coder: NSCoder) {
        return nil
    }

    static func show() {
        if shared == nil { shared = CloudAISettingsWindow() }
        shared?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static var menuStatus: String {
        let defaults = UserDefaults.standard
        if (defaults.string(forKey: "TemkarKeyLLMStatus") ?? "").hasPrefix("Connection failed") {
            return "Cloud AI: Error"
        }
        if defaults.bool(forKey: "TemkarKeyLLMEnabled"),
           defaults.bool(forKey: "TemkarKeyLLMConsent"),
           RemoteLLM.shared.isEnabled {
            return "Cloud AI: On"
        }
        return "Cloud AI: Off"
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20)
        ])

        let heading = NSTextField(labelWithString: "Optional bring-your-own-key replies")
        heading.font = .boldSystemFont(ofSize: 17)
        stack.addArrangedSubview(heading)
        stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "On-device suggestions remain the default. When enabled with your consent, recent conversation context and your draft are sent to the selected provider. Free-tier providers may use submitted content to improve their services. Never used in secure fields. Re-enter keys saved by older versions to protect them in Keychain."))

        onboarding.orientation = .vertical
        onboarding.alignment = .leading
        onboarding.spacing = 6
        onboarding.addArrangedSubview(NSTextField(wrappingLabelWithString: "Cloud AI is optional. Get a free key, configure it below, and dismiss this card to continue offline."))
        onboarding.addArrangedSubview(button("Set up Cloud AI", action: #selector(dismissOnboarding)))
        onboarding.addArrangedSubview(button("Skip for now", action: #selector(dismissOnboarding)))
        if !UserDefaults.standard.bool(forKey: "TemkarKeyMacCloudOnboardingDismissed") {
            stack.addArrangedSubview(onboarding)
        }

        enabled.target = self
        enabled.action = #selector(saveSettings)
        consent.target = self
        consent.action = #selector(saveSettings)
        stack.addArrangedSubview(enabled)
        stack.addArrangedSubview(consent)

        provider.addItems(withTitles: ["Gemini free", "Groq free", "OpenRouter free", "Custom"])
        provider.target = self
        provider.action = #selector(providerChanged)
        stack.addArrangedSubview(row("Provider", control: provider))
        stack.addArrangedSubview(row("Endpoint", control: endpoint))
        stack.addArrangedSubview(row("Model", control: model))
        stack.addArrangedSubview(row("API key", control: key))
        stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "The key is masked and stored in macOS Keychain. It is not written to logs or settings files."))
        let actions = NSStackView(views: [
            button("Get free key", action: #selector(openKeyPage)),
            button("Test connection", action: #selector(testConnection)),
            button("Save settings", action: #selector(saveSettings))
        ])
        actions.orientation = .horizontal
        actions.spacing = 8
        stack.addArrangedSubview(actions)
        status.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(status)
        loadSettings()
    }

    private func row(_ title: String, control: NSView) -> NSStackView {
        let row = NSStackView(views: [NSTextField(labelWithString: title), control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        control.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true
        return row
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func loadSettings() {
        let defaults = UserDefaults.standard
        enabled.state = defaults.bool(forKey: "TemkarKeyLLMEnabled") ? .on : .off
        consent.state = defaults.bool(forKey: "TemkarKeyLLMConsent") ? .on : .off
        endpoint.stringValue = defaults.string(forKey: "TemkarKeyLLMEndpoint")
            ?? "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        model.stringValue = defaults.string(forKey: "TemkarKeyLLMModel") ?? "gemini-3.5-flash-lite"
        provider.selectItem(at: inferredProviderIndex(endpoint.stringValue))
        status.stringValue = Self.menuStatus + (PersonalHistoryStore.SecureCloudKey.load() == nil ? " — no API key saved" : " — key saved in Keychain")
        key.placeholderString = PersonalHistoryStore.SecureCloudKey.load() == nil ? "Enter API key" : "Enter a new key to replace the saved key"
    }

    private func inferredProviderIndex(_ value: String) -> Int {
        let endpoint = value.lowercased()
        if endpoint.contains("generativelanguage.googleapis.com") { return 0 }
        if endpoint.contains("api.groq.com") { return 1 }
        if endpoint.contains("openrouter.ai") { return 2 }
        return 3
    }

    @objc private func providerChanged() {
        switch provider.indexOfSelectedItem {
        case 0:
            endpoint.stringValue = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
            model.stringValue = "gemini-3.5-flash-lite"
        case 1:
            endpoint.stringValue = "https://api.groq.com/openai/v1/chat/completions"
            model.stringValue = "openai/gpt-oss-120b"
        case 2:
            endpoint.stringValue = "https://openrouter.ai/api/v1/chat/completions"
            model.stringValue = ""
        default:
            break
        }
    }

    @objc private func dismissOnboarding() {
        UserDefaults.standard.set(true, forKey: "TemkarKeyMacCloudOnboardingDismissed")
        onboarding.isHidden = true
        if let content = window?.contentView, let stack = content.subviews.first as? NSStackView {
            stack.removeArrangedSubview(onboarding)
            onboarding.removeFromSuperview()
        }
    }

    @objc private func openKeyPage() {
        guard let url = URL(string: "https://aistudio.google.com/apikey") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func saveSettings() {
        let defaults = UserDefaults.standard
        let newKey = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !newKey.isEmpty {
            guard PersonalHistoryStore.SecureCloudKey.save(newKey) == 0 else {
                status.stringValue = "Could not save API key in Keychain. Cloud AI remains off."
                defaults.set(false, forKey: "TemkarKeyLLMEnabled")
                return
            }
            defaults.removeObject(forKey: "TemkarKeyLLMKey")
            key.stringValue = ""
        }
        defaults.set(enabled.state == .on, forKey: "TemkarKeyLLMEnabled")
        defaults.set(consent.state == .on, forKey: "TemkarKeyLLMConsent")
        defaults.set(endpoint.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMEndpoint")
        defaults.set(model.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMModel")
        defaults.set(true, forKey: "TemkarKeyMacCloudOnboardingDismissed")
        status.stringValue = Self.menuStatus
    }

    @objc private func testConnection() {
        let newKey = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedKey = PersonalHistoryStore.SecureCloudKey.load() ?? ""
        RemoteLLM.testConnection(
            endpoint: endpoint.stringValue,
            model: model.stringValue,
            key: newKey.isEmpty ? storedKey : newKey,
            enabled: enabled.state == .on,
            consented: consent.state == .on
        ) { [weak self] result in
            Task { @MainActor in
                self?.status.stringValue = result
                UserDefaults.standard.set(result, forKey: "TemkarKeyLLMStatus")
            }
        }
    }
}
#endif
