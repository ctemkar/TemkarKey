import Cocoa
import InputMethodKit
import OSLog
import ApplicationServices

private let lifecycleLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.local.inputmethod.TemkarKeys",
    category: "Lifecycle"
)

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var server: IMKServer!
    @MainActor static var candidates: IMKCandidates!
    @MainActor static var statusItem: NSStatusItem?
    @MainActor static var cloudStatusMenuItem: NSMenuItem?
    @MainActor static var accessibilityMenuItem: NSMenuItem?

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate

        let bundleID = Bundle.main.bundleIdentifier ?? "com.local.inputmethod.TemkarKeys"
        let connectionName = (Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String)
            ?? "\(bundleID)_Connection"

        server = IMKServer(name: connectionName, bundleIdentifier: bundleID)
        candidates = IMKCandidates(
            server: server,
            panelType: kIMKSingleColumnScrollingCandidatePanel,
            styleType: kIMKMain
        )

        lifecycleLogger.info("IMKServer started: \(connectionName, privacy: .public)")

        // Ensure SQLite store is ready and load optional GGUF model off the main thread
        _ = PersonalHistoryStore.shared
        DispatchQueue.global(qos: .utility).async {
            if let modelPath = resolveModelPath() {
                lifecycleLogger.info("Loading GGUF model at \(modelPath, privacy: .public)")
                PredictorEngine.shared.loadModel(at: modelPath)
            } else {
                lifecycleLogger.info("No GGUF model found; running in Stage 1 SQLite-only mode.")
            }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "TemkarKeys"
        let menu = NSMenu(title: "TemkarKeys")
        accessibilityMenuItem = NSMenuItem(title: "Grant Accessibility Access…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        accessibilityMenuItem?.target = delegate
        if let accessibilityMenuItem { menu.addItem(accessibilityMenuItem) }
        cloudStatusMenuItem = NSMenuItem(title: CloudAISettingsWindow.menuStatus, action: nil, keyEquivalent: "")
        cloudStatusMenuItem?.isEnabled = false
        if let cloudStatusMenuItem { menu.addItem(cloudStatusMenuItem) }
        menu.addItem(NSMenuItem.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openCloudAISettings), keyEquivalent: ",")
        settings.target = delegate
        menu.addItem(settings)
        statusItem?.menu = menu
        // v1.64: no trust prompt here. This runs before NSApplication.run()
        // in an LSBackgroundOnly process with no user gesture, so macOS
        // suppressed it (v1.63 device failure). Trust is requested from
        // activateServer/first keystroke and from the panel banner click.
        refreshStatus()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in
                refreshStatus()
            }
        }
        app.run()
    }

    @MainActor
    private static func refreshStatus() {
        let trusted = AXIsProcessTrusted()
        accessibilityMenuItem?.isHidden = trusted
        statusItem?.button?.title = !trusted ? "TemkarKeys ⚠" : (WindowContextReader.shared.hasCapturedContext ? "TemkarKeys ✓" : "TemkarKeys")
        statusItem?.button?.toolTip = trusted
            ? "TemkarKeys: check mark means window context is captured for replies"
            : "Accessibility access is required to capture window context for replies. Open the menu to grant access."
        cloudStatusMenuItem?.title = CloudAISettingsWindow.menuStatus
    }

    @MainActor
    private static func requestAccessibilityTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    @objc private func openAccessibilitySettings() {
        AccessibilityGrantCoordinator.shared.userInitiatedGrant(trigger: .menu)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    @MainActor
    @objc private func openCloudAISettings() {
        CloudAISettingsWindow.show()
    }

    private static func resolveModelPath() -> String? {
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let overrideModel = appSupport
                .appendingPathComponent("TemkarKeys", isDirectory: true)
                .appendingPathComponent("model.gguf")
            if FileManager.default.fileExists(atPath: overrideModel.path) {
                return overrideModel.path
            }
        }
        return Bundle.main.path(forResource: "Qwen2.5-1.5B-Instruct-Q4_K_M", ofType: "gguf") ?? Bundle.main.path(forResource: "smollm2-135m-q4_k_m", ofType: "gguf")
    }
}
