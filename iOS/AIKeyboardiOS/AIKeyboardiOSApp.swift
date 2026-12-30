import SwiftUI
import UIKit

@main
struct AIKeyboardiOSApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-kbTest") {
                KeyboardTestView()
            } else {
                ContentView()
            }
            #else
            ContentView()
            #endif
        }
    }
}

#if DEBUG
/// One empty field so UI tests can show the real keyboard extension over an empty document.
struct KeyboardTestView: View {
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack {
            TextField("Keyboard test", text: $text)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("kbTestField")
                .focused($focused)
                .padding()
            Spacer()
        }
        .onAppear { focused = true }
    }
}
#endif

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("keyboardSize")
    private var keyboardSize: String = "standard"
    @AppStorage("cloudAIOnboardingDismissed")
    private var cloudAIOnboardingDismissed = false
    @AppStorage("permissionOnboardingDismissed")
    private var permissionOnboardingDismissed = false

    @State private var contextNotes: String = ""
    @State private var searchText: String = ""
    @State private var promptText = "I am heading to "
    @State private var noCapText = ""
    @State private var suggestions: [String] = []
    @State private var recentSnippets: [String] = []
    @State private var cloudEnabled = false
    @State private var cloudConsent = false
    @State private var cloudProvider = "gemini"
    @State private var cloudEndpoint = ""
    @State private var cloudModel = ""
    @State private var cloudKey = ""
    @State private var cloudKeySaved = false
    @State private var cloudStatus = ""
    @State private var modelStatus = "Loading local model…"
    @State private var settingsError = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                if !permissionOnboardingDismissed {
                    Section("Set up TemkarKeys") {
                        VStack(alignment: .leading, spacing: 12) { Text("One tap, then add TemkarKeys and turn on Allow Full Access."); Button("Give Permission", action: openPermissionSettings).font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(.borderedProminent) }
                        Text("In Settings, add TemkarKeys and turn on Allow Full Access. Then come back - done.")
                        Text("Done - try typing with TemkarKeys.")
                        if settingsError {
                            Text("Could not open Settings. Open it manually using the paths above.")
                                .foregroundStyle(.red)
                        }
                        EmptyView()
                    }
                }
                if !cloudAIOnboardingDismissed {
                    Section("Optional Cloud AI") {
                        Text("Bring your own free API key for optional reply suggestions. This stays off until you configure it. When enabled with your consent, conversation text and your draft are sent to the chosen provider.")
                            .font(.footnote)
                        Button("Set up Cloud AI") {
                            cloudAIOnboardingDismissed = true
                            withAnimation { proxy.scrollTo("cloud-ai-setup", anchor: .top) }
                        }
                        Button("Skip for now") { cloudAIOnboardingDismissed = true }
                    }
                }
                Section("Settings") {
                    Picker("Keyboard Size", selection: $keyboardSize) {
                        Text("Standard").tag("standard")
                        Text("Large").tag("large")
                        Text("Extra Large").tag("extraLarge")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Cloud AI setup") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Optional BYOK replies. On-device prediction remains the default. When enabled, recent conversation context and your draft are sent to your selected provider; free-tier providers may use submitted content to improve their services. Never used in secure fields. If upgrading from a version that saved a key in preferences, enter it again to save it in Keychain.")
                            .font(.footnote)
                        Toggle("Enable cloud AI replies", isOn: $cloudEnabled)
                        Toggle("I consent to sending conversation context and drafts to this provider", isOn: $cloudConsent)
                        Picker("Provider", selection: $cloudProvider) {
                            Text("Gemini free").tag("gemini")
                            Text("Groq free").tag("groq")
                            Text("OpenRouter free").tag("openrouter")
                            Text("Custom").tag("custom")
                        }
                        .onChange(of: cloudProvider) { _, provider in
                            if inferredCloudProvider(forEndpoint: cloudEndpoint) != provider { applyCloudPreset(provider) }
                        }
                        TextField("Endpoint URL", text: $cloudEndpoint)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Model (OpenRouter: choose a :free model)", text: $cloudModel)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField(cloudKeySaved ? "Enter a new API key (saved key is protected)" : "API key", text: $cloudKey)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        HStack {
                            Button("Get free key") {
                                if let url = URL(string: "https://aistudio.google.com/apikey") {
                                    UIApplication.shared.open(url)
                                }
                            }
                            Button("Paste key") {
                                if let pasted = UIPasteboard.general.string { cloudKey = pasted }
                            }
                        }
                        HStack {
                            Button("Test connection") { testCloudConnection() }
                            Button("Save cloud settings") { saveCloudSettings() }
                        }
                        Text(cloudStatus.isEmpty ? (cloudIsConfigured ? "Cloud AI: on" : "Cloud AI: off — complete setup to enable") : cloudStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .id("cloud-ai-setup")
                Section("Screen / Reply Context") {
                    TextEditor(text: $contextNotes)
                        .frame(minHeight: 80)
                        .onChange(of: contextNotes) { _, newValue in
                            saveContextNotes(newValue)
                        }

                    HStack {
                        Button("Paste Clipboard") {
                            if let clip = UIPasteboard.general.string {
                                contextNotes = clip
                                saveContextNotes(clip)
                            }
                        }
                        Spacer()
                        Button("Clear", role: .destructive) {
                            contextNotes = ""
                            saveContextNotes("")
                        }
                    }
                }

                Section("Screenshot context") {
                    Text("An iOS keyboard cannot screenshot the app you are typing in. Use the share route instead:")
                    Text("1. Take a screenshot of the chat.")
                    Text("2. Tap Share, then TemkarKeys Context. It reads the screenshot on-device and keeps the context for 5 minutes.")
                    Text("3. Return to your chat. Reply suggestions will use that context.")
                    Button("Open Photos") { if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) } }
                    Text("Tip: or copy chat text, open the keyboard, and tap Use copied context.")
                }
                Section("About") {
                    Text("TemkarKeys v\((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev")")
                        .accessibilityIdentifier("buildStamp")
                    Button("Permission setup") { permissionOnboardingDismissed = false }
                }

                Section("Test Local Model + Personal History") {
                    Text(modelStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("Type a sentence prefix…", text: $promptText)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.sentences)
                        .autocorrectionDisabled()
                        .onChange(of: promptText) { _, newValue in
                            runPrediction(for: newValue)
                        }

                    // Notes/Messages-like multi-line UITextView that reports autocapitalizationType = none
                    // (many host apps do); TemkarKeys must still capitalize sentence starts here.
                    TextEditor(text: $noCapText)
                        .frame(minHeight: 60)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("noCapField")

                    if suggestions.isEmpty {
                        Text("Pause typing to see predictions…")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(suggestions, id: \.self) { item in
                            Text(item)
                                .font(.body)
                        }
                    }
                }

                Section("Search (home-screen style)") {
                    TextField("Search apps", text: $searchText)
                        .keyboardType(.webSearch)
                        .submitLabel(.search)
                        .accessibilityIdentifier("searchField")
                }

                Section("Recent Learned Sentences") {
                    if recentSnippets.isEmpty {
                        Text("No sentences recorded yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(recentSnippets, id: \.self) { snippet in
                            Text(snippet)
                        }
                    }
                }
                }
                .navigationTitle("TemkarKeys \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase != .active {
                        PredictorEngine.shared.cancelPendingPredictions()
                    }
                }
                .onAppear {
                    contextNotes = loadContextNotes()
                    loadCloudSettings()
                    recentSnippets = PersonalHistoryStore.shared.recentStyleSnippets(limit: 5)
                    if let modelURL = Bundle.main.url(forResource: "smollm2-135m-q4_k_m", withExtension: "gguf") {
                        PredictorEngine.shared.loadModel(at: modelURL.path) { success in
                            Task { @MainActor in
                                modelStatus = success ? "Local model ready" : "SQLite mode (model failed to load)"
                                if scenePhase == .active {
                                    runPrediction(for: promptText)
                                }
                            }
                        }
                    } else {
                        modelStatus = "SQLite mode (GGUF model not bundled)"
                        runPrediction(for: promptText)
                    }
                }
            }
        }
    }

    private func openPermissionSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            settingsError = true
            return
        }
        UIApplication.shared.open(url) { success in
            settingsError = !success; if success { permissionOnboardingDismissed = true }
        }
    }

    private func inferredCloudProvider(forEndpoint ep: String) -> String {
        let endpoint = ep.lowercased()
        return endpoint.contains("generativelanguage.googleapis.com") ? "gemini"
            : endpoint.contains("api.groq.com") ? "groq"
            : endpoint.contains("openrouter.ai") ? "openrouter" : "custom"
    }

    private func applyCloudPreset(_ provider: String) {
        switch provider {
        case "gemini":
            cloudEndpoint = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
            cloudModel = "gemini-3.5-flash-lite"
        case "groq":
            cloudEndpoint = "https://api.groq.com/openai/v1/chat/completions"
            cloudModel = "openai/gpt-oss-120b"
        case "openrouter":
            cloudEndpoint = "https://openrouter.ai/api/v1/chat/completions"
            cloudModel = ""
        default:
            break
        }
    }

    private var cloudIsConfigured: Bool {
        guard cloudEnabled, cloudConsent, !cloudModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: cloudEndpoint), let host = url.host, !host.isEmpty else { return false }
        let local = ["localhost", "127.0.0.1", "::1"].contains(host)
        return (url.scheme?.lowercased() == "https" || (local && url.scheme?.lowercased() == "http")) && (local || cloudKeySaved)
    }

    private func loadCloudSettings() {
        let defaults = UserDefaults(suiteName: "group.com.local.inputmethod.TemkarKeysiOS")
        cloudEnabled = defaults?.bool(forKey: "TemkarKeyLLMEnabled") ?? false
        cloudConsent = defaults?.bool(forKey: "TemkarKeyLLMConsent") ?? false
        cloudEndpoint = defaults?.string(forKey: "TemkarKeyLLMEndpoint")
            ?? "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        cloudModel = defaults?.string(forKey: "TemkarKeyLLMModel") ?? "gemini-3.5-flash-lite"
        cloudKeySaved = PersonalHistoryStore.SecureCloudKey.load() != nil
        cloudProvider = inferredCloudProvider(forEndpoint: cloudEndpoint)
    }

    private func saveCloudSettings() {
        guard let defaults = UserDefaults(suiteName: "group.com.local.inputmethod.TemkarKeysiOS") else {
            cloudStatus = "Could not access shared settings."
            return
        }
        let key = cloudKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            guard PersonalHistoryStore.SecureCloudKey.save(key) == 0 else {
                defaults.set(false, forKey: "TemkarKeyLLMEnabled")
                cloudEnabled = false
                cloudStatus = "Could not save the key to Keychain; cloud AI remains off."
                return
            }
            defaults.removeObject(forKey: "TemkarKeyLLMKey")
            cloudKeySaved = true
            cloudKey = ""
        }
        defaults.set(cloudEnabled, forKey: "TemkarKeyLLMEnabled")
        defaults.set(cloudConsent, forKey: "TemkarKeyLLMConsent")
        defaults.set(cloudEndpoint.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMEndpoint")
        defaults.set(cloudModel.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMModel")
        cloudAIOnboardingDismissed = true
        cloudStatus = cloudIsConfigured ? "Cloud AI: on" : "Cloud AI: off — complete setup to enable"
    }

    private func testCloudConnection() {
        let key = cloudKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedKey = PersonalHistoryStore.SecureCloudKey.load()
        RemoteLLM.testConnection(
            endpoint: cloudEndpoint,
            model: cloudModel,
            key: key.isEmpty ? (storedKey ?? "") : key,
            enabled: cloudEnabled,
            consented: cloudConsent
        ) { result in
            DispatchQueue.main.async { cloudStatus = result }
        }
    }

    private func contextFileURL() -> URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.local.inputmethod.TemkarKeysiOS") { return group.appendingPathComponent("context.txt") }; let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("TemkarKeys", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("context.txt")
    }

    private func loadContextNotes() -> String {
        (try? String(contentsOf: contextFileURL(), encoding: .utf8)) ?? ""
    }

    private func saveContextNotes(_ text: String) {
        try? text.write(to: contextFileURL(), atomically: true, encoding: .utf8)
    }

    private func runPrediction(for text: String) {
        let words = text.split(separator: " ").map(String.init)
        let prefix = text.hasSuffix(" ") ? "" : (words.last ?? "")
        let prev = text.hasSuffix(" ") ? words.last : (words.count >= 2 ? words[words.count - 2] : nil)

        PredictorEngine.shared.predictSentences(
            sentence: text,
            prefix: prefix,
            previousWord: prev
        ) { results in
            Task { @MainActor in
                suggestions = results
            }
        }
    }
}
