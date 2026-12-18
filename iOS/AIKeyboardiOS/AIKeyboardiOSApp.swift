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
    @State private var recentSnippets: [String] = []
    @State private var modelStatus: String = "Loading local model…"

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
                contextNotes = loadContextNotes()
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

    private func contextFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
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
