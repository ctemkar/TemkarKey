import SwiftUI
import UIKit

@main
struct AIKeyboardiOSApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("keyboardSize")
    private var keyboardSize: String = "standard"

    @State private var contextNotes: String = ""
    @State private var searchText: String = ""
    @State private var promptText = "I am heading to "
    @State private var noCapText = ""
    @State private var suggestions: [String] = []
    @State private var recentSnippets: [String] = []; @State private var cloudEnabled: Bool = false; @State private var cloudProvider: String = "gemini"; @State private var cloudEndpoint: String = ""; @State private var cloudModel: String = ""; @State private var cloudKey: String = ""; @State private var cloudStatus: String = ""; @State private var modelStatus: String = "Loading local model…"

    var body: some View {
        NavigationStack {
            List {
                Section("Settings") {
                    Picker("Keyboard Size", selection: $keyboardSize) {
                        Text("Standard").tag("standard")
                        Text("Large").tag("large")
                        Text("Extra Large").tag("extraLarge")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Cloud AI replies (free, optional)") { Text("Off by default. On-device replies are the default and nothing leaves your phone. If you turn this on and save, your recent conversation context and draft are sent to the provider you choose below to generate reply suggestions. Free tiers may use submitted content to improve their products. Cloud replies are never used in password fields. Bring your own free API key; no key is built into the app.").font(.footnote); Toggle("Enable cloud AI replies", isOn: $cloudEnabled); Picker("Provider", selection: $cloudProvider) { Text("Gemini free").tag("gemini"); Text("Groq free").tag("groq"); Text("OpenRouter free").tag("openrouter"); Text("Custom").tag("custom") }.onChange(of: cloudProvider) { _, p in if inferredCloudProvider(forEndpoint: cloudEndpoint) != p { applyCloudPreset(p) } }; TextField("Endpoint URL", text: $cloudEndpoint).textInputAutocapitalization(.never).autocorrectionDisabled(); TextField("Model (OpenRouter: pick a :free model)", text: $cloudModel).textInputAutocapitalization(.never).autocorrectionDisabled(); SecureField("API key (free key from provider)", text: $cloudKey); Button("Save cloud settings") { saveCloudSettings() }; if !cloudStatus.isEmpty { Text(cloudStatus).font(.footnote) } }; Section("Screen / Reply Context") {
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
                    Text("2. Tap Share, then TemkarKey. It reads the screenshot on-device and keeps the context for 5 minutes.")
                    Text("3. Return to your chat. Reply suggestions will use that context.")
                    Button("Open Photos") { if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) } }
                    Text("Tip: or copy chat text, open the keyboard, and tap Use copied context.")
                }
                Section("About") {
                    Text("TemkarKey v\((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev")")
                        .accessibilityIdentifier("buildStamp")
                }

                Section("Enable Keyboard on iPhone") {
                    Text("1. Open **Settings → General → Keyboard → Keyboards → Add New Keyboard…**")
                    Text("2. Select **TemkarKey**.")
                    Text("3. Tap **TemkarKey → Allow Full Access** (optional, shares `history.sqlite` via App Group).")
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
                    // (many host apps do); TemkarKey must still capitalize sentence starts here.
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
            .navigationTitle("TemkarKey")
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase != .active {
                    PredictorEngine.shared.cancelPendingPredictions()
                }
            }
            .onAppear {
                contextNotes = loadContextNotes(); loadCloudSettings()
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

    private func inferredCloudProvider(forEndpoint ep: String) -> String { let e = ep.lowercased(); return e.contains("generativelanguage.googleapis.com") ? "gemini" : e.contains("api.groq.com") ? "groq" : e.contains("openrouter.ai") ? "openrouter" : "custom" }
    private func applyCloudPreset(_ p: String) { switch p { case "gemini": cloudEndpoint = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"; cloudModel = "gemini-3.5-flash-lite"; case "groq": cloudEndpoint = "https://api.groq.com/openai/v1/chat/completions"; cloudModel = "openai/gpt-oss-120b"; case "openrouter": cloudEndpoint = "https://openrouter.ai/api/v1/chat/completions"; cloudModel = ""; default: break } }; private func loadCloudSettings() { let d = UserDefaults(suiteName: "group.com.local.inputmethod.AIKeyboardiOS"); cloudEnabled = d?.bool(forKey: "TemkarKeyLLMEnabled") ?? false; cloudEndpoint = d?.string(forKey: "TemkarKeyLLMEndpoint") ?? "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"; cloudModel = d?.string(forKey: "TemkarKeyLLMModel") ?? "gemini-3.5-flash-lite"; cloudKey = d?.string(forKey: "TemkarKeyLLMKey") ?? ""; cloudProvider = inferredCloudProvider(forEndpoint: cloudEndpoint) }; private func saveCloudSettings() { let d = UserDefaults(suiteName: "group.com.local.inputmethod.AIKeyboardiOS"); d?.set(cloudEnabled, forKey: "TemkarKeyLLMEnabled"); d?.set(cloudEndpoint.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMEndpoint"); d?.set(cloudModel.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMModel"); d?.set(cloudKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "TemkarKeyLLMKey"); cloudStatus = cloudEnabled ? "Saved. Cloud replies on for the provider above." : "Saved. Cloud replies off." }; private func contextFileURL() -> URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.local.inputmethod.AIKeyboardiOS") { return group.appendingPathComponent("context.txt") }; let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("AIKeyboard", isDirectory: true)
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
