import Cocoa
import InputMethodKit
import OSLog

private let lifecycleLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.local.AIKeyboard",
    category: "Lifecycle"
)

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var server: IMKServer!
    @MainActor static var candidates: IMKCandidates!
    @MainActor static var statusItem: NSStatusItem?
    @MainActor static var cloudStatusMenuItem: NSMenuItem?

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate

        let bundleID = Bundle.main.bundleIdentifier ?? "com.local.AIKeyboard"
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
        statusItem?.button?.title = "TemkarKey"
        statusItem?.button?.toolTip = "TemkarKey: check mark means window context is captured for replies"
        let menu = NSMenu(title: "TemkarKey")
        cloudStatusMenuItem = NSMenuItem(title: CloudAISettingsWindow.menuStatus, action: nil, keyEquivalent: "")
        cloudStatusMenuItem?.isEnabled = false
        if let cloudStatusMenuItem { menu.addItem(cloudStatusMenuItem) }
        menu.addItem(NSMenuItem.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openCloudAISettings), keyEquivalent: ",")
        settings.target = delegate
        menu.addItem(settings)
        statusItem?.menu = menu
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in
                statusItem?.button?.title = WindowContextReader.shared.hasCapturedContext ? "TemkarKey ✓" : "TemkarKey"
                cloudStatusMenuItem?.title = CloudAISettingsWindow.menuStatus
            }
        }
        app.run()
    }

    @MainActor
    @objc private func openCloudAISettings() {
        CloudAISettingsWindow.show()
    }

    private static func resolveModelPath() -> String? {
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let overrideModel = appSupport
                .appendingPathComponent("AIKeyboard", isDirectory: true)
                .appendingPathComponent("model.gguf")
            if FileManager.default.fileExists(atPath: overrideModel.path) {
                return overrideModel.path
            }
        }
        return Bundle.main.path(forResource: "Qwen2.5-1.5B-Instruct-Q4_K_M", ofType: "gguf") ?? Bundle.main.path(forResource: "smollm2-135m-q4_k_m", ofType: "gguf")
    }
}
